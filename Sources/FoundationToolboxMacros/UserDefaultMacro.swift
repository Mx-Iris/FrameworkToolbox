import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftDiagnostics
import MacroToolbox

public enum UserDefaultMacro {}

extension UserDefaultMacro: AccessorMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingAccessorsOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AccessorDeclSyntax] {
        let storageName: String
        if isScopedForm(node) {
            let property = try parseScopedProperty(declaration)
            // The peer role reports the initial value, once, with a fix-it.
            guard property.binding.initializer == nil else {
                return []
            }
            storageName = property.storageName
        } else {
            let info = try LockPropertyParser.parse(declaration, macroName: "UserDefault")
            if info.isWeak {
                throw LockPropertyError.weakNotSupported("UserDefault")
            }
            storageName = info.storageName
        }
        return [
            """
            get {
                \(raw: storageName).get()
            }
            """,
            """
            set {
                \(raw: storageName).set(newValue)
            }
            """,
        ]
    }
}

extension UserDefaultMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        if isScopedForm(node) {
            return try scopedPeers(of: node, providingPeersOf: declaration, in: context)
        }

        let info = try LockPropertyParser.parse(declaration, macroName: "UserDefault")
        if info.isWeak {
            throw LockPropertyError.weakNotSupported("UserDefault")
        }

        guard let argumentList = node.arguments?.as(LabeledExprListSyntax.self),
              !argumentList.isEmpty
        else {
            throw UserDefaultMacroError.missingArguments
        }

        let staticKeyword = info.isStatic ? "static " : ""

        // Splice the user-supplied arguments verbatim; the macro's parameter
        // labels match `UserDefaultStorage`'s initializer one-to-one, so this
        // preserves any defaults the user omitted. Each element already
        // carries its own trailing comma in `description`, so we use the
        // list's description directly rather than rejoining.
        let argumentsText = argumentList.description.trimmingCharacters(in: .whitespacesAndNewlines)

        // Trim trivia so the generated text doesn't carry trailing whitespace
        // between the type and the closing `>`. Without a type annotation the
        // storage infers its generic argument from `defaultValue`.
        let genericArgumentClause = info.type.map { "<\($0.trimmedDescription)>" } ?? ""

        // Reference types via their owning modules so user code that already
        // declares a same-named type doesn't accidentally shadow the macro's
        // expansion. `FoundationToolbox` re-exports Combine via @_exported
        // import, so `Combine.Publisher` is resolvable wherever the macro is
        // usable.
        let storageDecl: DeclSyntax = """
            private \(raw: staticKeyword)let \(raw: info.storageName) = FoundationToolbox.UserDefaultStorage\(raw: genericArgumentClause)(
                \(raw: argumentsText),
                defaultValue: \(info.initialValue)
            )
            """

        // Match the access level of the original property so the publisher
        // is reachable from anywhere the property itself is reachable.
        let accessModifiers = Self.accessLevelModifiers(of: declaration)

        return [
            storageDecl,
            StoragePublisherProjection.declaration(
                accessModifiers: accessModifiers + staticKeyword,
                propertyName: info.propertyName,
                storageName: info.storageName,
                valueType: info.type,
                prototypeStorageExpression: """
                    FoundationToolbox.UserDefaultStorage(\(argumentsText), defaultValue: \(info.initialValue.trimmedDescription))
                    """
            ),
        ]
    }

    private static func accessLevelModifiers(of declaration: some DeclSyntaxProtocol) -> String {
        guard let varDecl = declaration.as(VariableDeclSyntax.self) else { return "" }
        let accessKeywords: Set<TokenKind> = [
            .keyword(.public),
            .keyword(.internal),
            .keyword(.fileprivate),
            .keyword(.private),
            .keyword(.open),
            .keyword(.package),
        ]
        // Drop modifiers that carry a `(set)` detail (e.g. `private(set)`);
        // the projection is read-only so only the read access level matters,
        // and projecting `private(set)` would emit two access modifiers on a
        // single declaration which Swift rejects.
        let modifiers = varDecl.modifiers
            .filter { $0.detail == nil && accessKeywords.contains($0.name.tokenKind) }
            .map { "\($0.name.text) " }
            .joined()
        return modifiers
    }
}

// MARK: - Scoped form

extension UserDefaultMacro {
    /// `@UserDefault(\.general, key: \.automaticallyUpdate)`: the first
    /// argument has no label, where the string form's is `key:`.
    static func isScopedForm(_ node: AttributeSyntax) -> Bool {
        guard let firstArgument = node.arguments?.as(LabeledExprListSyntax.self)?.first else {
            return false
        }
        return firstArgument.label == nil
    }

    static func parseScopedProperty(_ declaration: some DeclSyntaxProtocol) throws -> TypedPropertyInfo {
        let property = try LockPropertyParser.parseTypedProperty(declaration, macroName: "UserDefault")
        if property.isWeak {
            throw LockPropertyError.weakNotSupported("UserDefault")
        }
        return property
    }

    /// The storage and `$` projection for the scoped form.
    ///
    /// The two key paths are handed to `UserDefaultStorage.init(_:key:)` as
    /// written; the macro never learns what they point at. The storage spells
    /// the property's type, so a key whose type differs fails on the storage's
    /// initializer — code the caller never wrote — and `#sourceLocation` maps
    /// that line to the property's own.
    static func scopedPeers(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let property = try parseScopedProperty(declaration)

        if let initializer = property.binding.initializer {
            var bindingWithoutInitialValue = property.binding.with(\.initializer, nil)
            bindingWithoutInitialValue.typeAnnotation?.type.trailingTrivia = []
            context.diagnose(
                Diagnostic(
                    node: initializer,
                    message: UserDefaultMacroError.initialValueNotAllowed,
                    fixIt: FixIt(
                        message: UserDefaultMacroFixItMessage.removeInitialValue,
                        changes: [.replace(oldNode: Syntax(property.binding), newNode: Syntax(bindingWithoutInitialValue))]
                    )
                )
            )
            return []
        }

        guard let argumentList = node.arguments?.as(LabeledExprListSyntax.self) else {
            throw UserDefaultMacroError.missingArguments
        }
        let argumentsText = argumentList.trimmedDescription
        let staticKeyword = property.isStatic ? "static " : ""
        let storageType = "FoundationToolbox.UserDefaultStorage<\(property.type.trimmedDescription)>"
        let storageInitializer = "FoundationToolbox.UserDefaultStorage(\(argumentsText))"

        // The directive only works between statements, and the compiler puts a
        // blank line between peer declarations, so it cannot be a peer of its
        // own. The initializer therefore runs in a closure whose single
        // statement the directive maps to the property's line; the directive
        // sets the line of the line after it.
        let storageDeclaration: DeclSyntax
        if let location = context.location(of: property.binding.pattern, at: .afterLeadingTrivia, filePathMode: .filePath) {
            storageDeclaration = """
                private \(raw: staticKeyword)let \(raw: property.storageName): \(raw: storageType) = {
                #sourceLocation(file: \(location.file), line: \(location.line))
                return \(raw: storageInitializer)
                #sourceLocation()
                }()
                """
        } else {
            storageDeclaration = "private \(raw: staticKeyword)let \(raw: property.storageName): \(raw: storageType) = \(raw: storageInitializer)"
        }

        return [
            storageDeclaration,
            StoragePublisherProjection.declaration(
                accessModifiers: accessLevelModifiers(of: declaration) + staticKeyword,
                propertyName: property.propertyName,
                storageName: property.storageName,
                valueType: property.type,
                prototypeStorageExpression: storageInitializer
            ),
        ]
    }
}

public enum UserDefaultMacroError: Error, CustomStringConvertible, DiagnosticMessage {
    case missingArguments
    case initialValueNotAllowed

    public var description: String {
        switch self {
        case .missingArguments:
            return "@UserDefault requires a `key:` argument."
        case .initialValueNotAllowed:
            return "@UserDefault(_:key:) takes its default value from the key, so the property cannot have an initial value."
        }
    }

    public var message: String { description }

    public var diagnosticID: MessageID {
        switch self {
        case .missingArguments:
            MessageID(domain: "UserDefaultMacro", id: "missingArguments")
        case .initialValueNotAllowed:
            MessageID(domain: "UserDefaultMacro", id: "initialValueNotAllowed")
        }
    }

    public var severity: DiagnosticSeverity { .error }
}

enum UserDefaultMacroFixItMessage: FixItMessage {
    case removeInitialValue

    var message: String {
        switch self {
        case .removeInitialValue:
            "remove the initial value"
        }
    }

    var fixItID: MessageID {
        MessageID(domain: "UserDefaultMacro", id: "removeInitialValue")
    }
}
