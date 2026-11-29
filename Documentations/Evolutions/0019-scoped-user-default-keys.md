# 0019 - `@UserDefault` 按命名空间与强类型 key path 引用 key

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-11-29
- **最后更新**: 2026-11-29
- **所属愿景**: 无
- **关联提案**: [0005 —— 属性宏不再强制写类型注解](0005-property-macros-inferred-types.md)（`$name` 投影的两种形状）、[0009 —— 把宏展开里的类型错误指回调用方源码](0009-macro-diagnostics-at-call-site.md)（`#sourceLocation` 的用法）
- **实现分支 / PR**: `feature/scoped-user-default-keys`
- **配套文档**: 使用指南 [`Documentations/ScopedUserDefaults.md`](../ScopedUserDefaults.md)；运行时变化补在 [`Documentations/StorageLayer.md`](../StorageLayer.md) 末尾一节
- **网页版**: 同目录同名的 `.html`

## 摘要

现在的 `@UserDefault(key: "AutomaticallyUpdate") var automaticallyUpdate = true` 把 key 的名字、类型、默认值和 suite 写在每个使用处：
key 是裸字符串，没有命名空间，同一个设置在两处声明时名字、类型、默认值可以各写各的，编译器一概不知。本提案让 key 在一处定义成带类型
的值 `UserDefaultKey<Value>`，按功能分组进遵循 `UserDefaultScope` 的作用域类型，再登记到命名空间根 `UserDefaultScopes` 上；使用处只写
两段强类型 key path：`@UserDefault(\.general, key: \.automaticallyUpdate) var automaticallyUpdate: Bool`，写错名字或类型对不上都是编译错误。
同批次提供不声明属性的直接读写 `UserDefaults.scoped.general.automaticallyUpdate`。旧的字符串写法保留，两种并存。为了让直接读写与
属性的缓存对同一个 key 保持一致，`UserDefaultStorage` 改为按 suite 名共用 `UserDefaults` 实例。

## 动机

- **key 是裸字符串，类型和默认值跟着使用处走。** `Sources/FoundationToolbox/Macros/UserDefaultMacro.swift` 声明的宏参数是
  `key: String, suite: String? = nil`，类型取自属性、默认值取自属性的初始值（`Sources/FoundationToolboxMacros/UserDefaultMacro.swift`
  把参数原样转交给 `UserDefaultStorage(key:suite:defaultValue:)`）。同一个设置要在两个类型里用，就得写两遍
  `@UserDefault(key: "AutomaticallyUpdate")`：拼错一个字母就是两个设置，一处 `Bool` 一处 `Int`、一处默认 `true` 一处默认 `false`
  都能编译，运行时才读出意外的值。
- **没有命名空间。** 所有 key 平铺在一个字符串空间里，按功能分组只能靠命名约定（`"general.automaticallyUpdate"`），编译器不参与。
- **要读一个设置就得声明一个属性。** 宏只能贴在属性上，临时读写某个设置（一个命令行开关、一段迁移代码）也得先找个类型声明属性。
- **用户想要的形状有现成的参照**：[cy4n.dev 的「一种优雅处理 UserDefaults 的实践」](https://cy4n.dev/post/my-user-defaults-practice)
  把 key 定义成 `DefaultKey<T>`（名字 + 默认值 + suite），按作用域分组，用 `\.general, key: \.automaticallyUpdate` 两段 key path 引用，
  `@AppStorage` 和直接读写共用同一份定义。用户明确要这种声明方式，用来补上本库「没有命名空间、用字符串而不是强类型 key path」的缺口。

## 前期调研

- **现状代码怎么走的**
  - 宏声明：`Sources/FoundationToolbox/Macros/UserDefaultMacro.swift`，`@attached(accessor) @attached(peer, names: arbitrary)`，
    参数 `key: String, suite: String? = nil`。
  - 宏实现：`Sources/FoundationToolboxMacros/UserDefaultMacro.swift`。accessor 生成 `get { _x.get() }` / `set { _x.set(newValue) }`；
    peer 生成 `private let _x = FoundationToolbox.UserDefaultStorage<T>(<参数原样>, defaultValue: <初始值>)` 和 `$x` 投影
    （`StoragePublisherProjection.declaration`，有类型注解时是 `some Combine.Publisher<T, Never>`）。
  - 属性解析：`Sources/MacroToolbox/LockPropertyParser.swift:33-99`。没有初始值时，非可选类型抛 `requiresInitialValue`（第 84 行），
    可选类型补 `nil`（第 82 行）；没有类型注解又没有初始值时抛 `requiresExplicitType`（第 68 行）。新写法不允许初始值，不能直接复用
    `parse`。
  - 运行时：`Sources/FoundationToolbox/UserDefault/UserDefaultStorage.swift`。`init(key:suite:defaultValue:errorHandler:)` 每次都
    `UserDefaults(suiteName:)` 新建实例，非法 suite 退回 `.standard` 并报 `.unresolvedSuite`；订阅
    `didChangeNotification` 时用 `object: resolvedStore` 只收自己这个实例的通知；读取有缓存，缓存只在收到通知时刷新。
  - 编码：`PlistStorable`（`Sources/FoundationToolbox/Storage/PlistStorable.swift`），`UserDefaultStorable` 是它的 typealias。
- **编译器规则（已查源码）**
  - **同名的宏和属性包装器，宏优先。** `lib/AST/NameLookup.cpp` 的 `CustomAttrNominalRequest::evaluate`（4150 行起）先找同名的
    attached 宏，找到且没有 `shouldPreferPropertyWrapperOverMacro` 就直接返回，不再把属性当成包装器解析。所以属性包装器的方案
    不能也叫 `UserDefault`。
  - **既没有初始值也没有类型注解的属性，编译器在宏展开之前就报错**（`type annotation missing in pattern`）。新写法的属性必须写类型。
- **前人怎么做的**
  - cy4n.dev 的文章（见动机）：`DefaultKey<T: DefaultValue>` 存 `key`、`defaultValue`、`suiteName`；作用域协议 `DefaultScope` 要求
    `static var instance: Self`；空枚举 `DefaultScopes` 作 key path 的根，作用域经 `var general: GeneralSettingsScope.Type` 登记；
    `@dynamicMemberLookup` 的 `Defaults` 与 `ScopedDefaultContainer` 提供 `Defaults.general.automaticallyUpdate`；`AppStorage` 扩展提供
    `init(_:key:)`。文章没有变更通知、缓存、Codable、测试与迁移，作者自称「轻量到算不上一个库」。
  - SwiftUI 的 Key + Values 容器：`EnvironmentKey` / `EnvironmentValues` 与 `@Environment(\.colorScheme)`——值登记成根类型的扩展
    属性，使用处写 key path，是本方案「登记到 `UserDefaultScopes`」的先例。
  - sindresorhus/Defaults：`extension Defaults.Keys { static let quality = Key<Double>("quality", default: 0.8) }`，用静态成员而不是
    key path 引用，没有作用域分组。见替代方案。
- **SDK 事实**
  - `NSUserDefaults.h` 在 `NS_HEADER_AUDIT_BEGIN(nullability, sendability)` 里，且没有标 `NS_SWIFT_SENDABLE`，所以 `UserDefaults`
    在 Swift 里**不是** `Sendable`。按 suite 共享实例的缓存不能直接放进 `Mutex<[String: UserDefaults]>` 而不加 `@unchecked` 包装。
  - `NSUserDefaultsDidChangeNotification` 的头文件注释：「Posted when the current process changes the value of a setting」，
    没说通知的 `object` 是哪个实例，也没说别的实例写入时本实例收不收得到。
- **待实测（推测，落地第 1 步验证）**
  1. 同一个 suite 的两个 `UserDefaults(suiteName:)` 实例：一个写入，另一个用 `object:` 过滤的观察者收不收得到
     `didChangeNotification`。推测**收不到**——这意味着现有的 `@UserDefault(key:suite:)` 在两个对象里声明同一个 key 时，一方的缓存
     看不到另一方的写入，直接读写也会让属性缓存过期。不论结果如何都改成共享实例（见方案），结果只决定要不要在指南里把它写成已修复的缺陷。
  2. 宏参数 `KeyPath<UserDefaultScopes, Scope.Type>` 里的 `\.general` 能否由宏声明的形参类型推断出根类型；转交给
     `UserDefaultStorage<Bool>(\.general, key: \.automaticallyUpdate)` 时同样能否推断。
  3. 一个只含 `#sourceLocation` 包着的单行 `private let` 的 peer 展开能否通过编译，并把类型不匹配的错误报在属性那一行。
  4. Swift 6 加默认 MainActor 隔离（`DefaultMainActorIsolationClient`）下，作用域类型、`UserDefaultScopes` 扩展和 key 要怎么写才编得过；
     让 `UserDefaultScope` 细化 `SendableMetatype` 能否省掉调用方的 `nonisolated`。

## 提议方案

三个调用点：

```swift
// 1. 定义：key 的名字、类型、默认值只写在这里；suite 按作用域定
public struct GeneralDefaults: UserDefaultScope {
    public init() {}
    public let automaticallyUpdate = UserDefaultKey("AutomaticallyUpdate", defaultValue: true)
    public let lastCheckDate = UserDefaultKey<Date?>("LastCheckDate")
}

public struct SharedDefaults: UserDefaultScope {
    public static let suite: String? = "group.com.example.app"
    public init() {}
    public let refreshToken = UserDefaultKey<String?>("RefreshToken")
}

// 2. 登记到命名空间根
extension UserDefaultScopes {
    public var general: GeneralDefaults.Type { GeneralDefaults.self }
    public var shared: SharedDefaults.Type { SharedDefaults.self }
}

// 3a. 属性：带缓存、$ publisher、外部写入通知，与旧写法同一套运行时
final class UpdateController {
    @UserDefault(\.general, key: \.automaticallyUpdate)
    var automaticallyUpdate: Bool
}

// 3b. 直接读写：不声明属性
UserDefaults.scoped.general.automaticallyUpdate = false
let token = UserDefaults.scoped.shared.refreshToken
```

- **`UserDefaultKey<Value>`**：`Sendable` 的值类型，存 UserDefaults 里的名字与默认值。可选类型另有只写名字、默认值为 `nil` 的构造器。
- **`UserDefaultScope`**：作用域协议，要求 `init()`（key 是实例属性，取 key 要一个实例）和 `static var suite: String?`（默认 `nil`，即
  `.standard`）。一个作用域对应一个存储位置。
- **`UserDefaultScopes`**：无 case 的枚举，只作 key path 的根；作用域登记成它的扩展属性，返回作用域的元类型。
- **`@UserDefault(_:key:)`**：现有宏的重载，同一个宏实现按第一个参数有没有标签分两支。属性必须写类型、不能写初始值（默认值来自 key）；
  生成的存储与 `$` 投影与旧写法同形，类型和 key 对不上时错误报在属性那一行。
- **`UserDefaultStorage.init(_:key:errorHandler:)`**：新的便利构造器，从 key path 取出 key 与作用域的 suite，转交现有构造器。
- **`UserDefaults.scoped`**：直接读写的入口。两层 `@dynamicMemberLookup`：`UserDefaultScopeAccess` 把 `\.general` 解析成
  `UserDefaultScopeValues<GeneralDefaults>`，后者把 `\.automaticallyUpdate` 解析成 `Bool`，setter 是 `nonmutating`。每次都直接读写
  `UserDefaults`，不缓存、不发布。
- **按 suite 共用 `UserDefaults` 实例**：新增内部的 `UserDefaultStores`，按 suite 名缓存 `UserDefaults(suiteName:)`；`UserDefaultStorage`
  的现有构造器与直接读写都从它取实例，于是同一个 suite 上的任何写入都由同一个实例发出通知，所有属性缓存都能收到。
  共享带来两个副作用，同批修掉（实现中发现，见决策日志）：存储只在本 key 的原始对象变化时才发布；每个 suite 配一把递归写锁，
  `set(_:)` 先取它再取自身锁，避免两个存储在两个线程上同时写时死锁。
- **读写的编解码逻辑抽成内部的 `UserDefaultValueAccess`**，`UserDefaultStorage` 与 `UserDefaultScopeValues` 共用：缺失或解码失败取
  默认值，可选值写 `nil` 即删除 key。
- **`UserDefaultScope` 细化 `SendableMetatype`**（实现中加的）：默认 MainActor 隔离的模块里，写了 `init()` 的作用域否则会得到隔离的
  遵循，`nonisolated` 代码用不了。

### 非目标

- **SwiftUI `@AppStorage` 桥接**：本包没有任何 SwiftUI 依赖，要做得新开 target，另写提案。
- **废弃字符串写法**：两种并存，不加 `deprecated`。
- **检测重复的 key 名**：两个作用域里写了同一个名字字符串，编译器与运行时都不报。key 名原样写进 UserDefaults，不自动加作用域前缀
  （否则已有数据和 Settings bundle 都对不上）。
- **自动生成登记代码**：`extension UserDefaultScopes { var general … }` 由调用方手写。宏只能给被贴的类型加扩展，不能替别的类型
  （`UserDefaultScopes`）生成成员。
- **按 key 指定 suite**：suite 只在作用域上定；同一命名空间里要分 suite 就拆成两个作用域。
- **直接读写的 publisher、缓存、重置**：直接读写只做读与写；要观察就声明属性用 `$name`。
- **`@Keychain` 的同类写法**：形状可以照搬，本提案不做。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/FoundationToolbox/UserDefault/UserDefaultStores.swift` · `UserDefaultStores` | 新增 | 内部枚举，`static func store(forSuite:) -> Resolution`（`store`、`writeLock`、`error`），按 suite 名缓存实例与它的写锁 | 同一 suite 的写入由同一个实例发出通知；写锁见下一行 | 1、6 |
| `Sources/FoundationToolbox/UserDefault/UserDefaultStorage.swift` · `UserDefaultStorage` | 修改 | 现有构造器改从 `UserDefaultStores` 取实例；`get()` / `set(_:)` / `handleExternalChange()` 改调 `UserDefaultValueAccess`；`set(_:)` 先取 suite 的写锁再取自身锁；记住本 key 上次看到的对象，未变就不发布 | 跨实例通知；共用编解码；共享实例带来的死锁与重复发布 | 1、6 |
| `Sources/FoundationToolbox/UserDefault/UserDefaultValueAccess.swift` · `UserDefaultValueAccess` | 新增 | 内部枚举：`read(_:forKey:from:) -> StoredValue<Value>`（`absent` / `decoded` / `undecodable`）与 `write(_:forKey:to:)`（`nil` 即删除） | 存储与直接读写共用一份编解码 | 1 |
| `Sources/FoundationToolbox/UserDefault/UserDefaultKey.swift` · `UserDefaultKey<Value>` | 新增 | `public struct`，`name`、`defaultValue`，`init(_:defaultValue:)` 与可选类型的 `init(_:)` | key 的类型化定义 | 2 |
| 同上 · `UserDefaultScope` | 新增 | `public protocol UserDefaultScope: SendableMetatype`，`init()`、`static var suite: String? { get }`，扩展给 `suite` 默认 `nil`（`SendableMetatype` 是第 5 步实测后加的） | 作用域 | 2、5 |
| 同上 · `UserDefaultScopes` | 新增 | `public enum UserDefaultScopes {}` | key path 的根 | 2 |
| `Sources/FoundationToolbox/UserDefault/UserDefaultStorage.swift` · `UserDefaultStorage.init(_:key:errorHandler:)` | 新增 | `convenience init<Scope: UserDefaultScope>(_ scope: KeyPath<UserDefaultScopes, Scope.Type>, key: KeyPath<Scope, UserDefaultKey<Value>>, errorHandler: …= nil)` | 宏展开与手写组合的入口 | 2 |
| `Sources/FoundationToolbox/UserDefault/UserDefaultScopeValues.swift` · `UserDefaultScopeAccess`、`UserDefaultScopeValues<Scope>`、`UserDefaults.scoped` | 新增 | 两层 `@dynamicMemberLookup` struct；`extension UserDefaults { public static var scoped: UserDefaultScopeAccess }` | 直接读写 | 3 |
| `Sources/FoundationToolbox/Macros/UserDefaultMacro.swift` · `macro UserDefault(_:key:)` | 新增 | 第二个宏声明，泛型 `Scope: UserDefaultScope, Value: UserDefaultStorable`，同一个 `#externalMacro` 类型；文档注释写两种形态 | 新写法的入口 | 4 |
| `Sources/FoundationToolboxMacros/UserDefaultMacro.swift` · `UserDefaultMacro` | 修改 | 按第一个参数有无标签分支；新分支校验「必须有类型、不能有初始值」，生成类型为 `UserDefaultStorage<T>` 的存储，初始化放进闭包、由 `#sourceLocation` 包住其中的 `UserDefaultStorage(<两段 key path 原样>)`；`$x` 走 `StoragePublisherProjection` 的有类型分支 | 新写法的展开 | 4 |
| 同上 · `UserDefaultMacroError` | 修改 | 新增 `initialValueNotAllowed`（附删除初始值的 fix-it）与 key path 形态下缺类型的报错文字 | 诊断 | 4 |
| `Sources/MacroToolbox/LockPropertyParser.swift` · `LockPropertyParser`、`TypedPropertyInfo` | 修改 | 与初始值无关的校验（`declaration` 是 `var`、单个标识符绑定、无现成 accessor）抽成私有的 `validatedBinding`；新增 `parseTypedProperty` 返回 `TypedPropertyInfo`（要求类型注解，初始值留给调用方报告）；`parse` 行为不变 | 新分支不允许初始值，现有 `parse` 会抛 `requiresInitialValue` | 4 |
| `Tests/FoundationToolboxTests/UserDefaultStoresTests.swift` | 新增 | 共享实例、`nil` 与被拒绝的 suite | 第 1 步行为 | 1 |
| `Tests/FoundationToolboxTests/UserDefaultStorageTests.swift` | 修改 | 新增回归测试 `storageSeesAWriteMadeByAnotherStorageOnTheSameSuite` | 跨实例写入；放这里是为了用该文件已有的 `ReceivedValues` | 1 |
| `Tests/FoundationToolboxTests/ScopedUserDefaultTests.swift` | 新增 | key、作用域、便利构造器、直接读写、属性与直接读写互通 | 第 2、3、4 步行为 | 2–4 |
| `Tests/FoundationToolboxMacroTests/UserDefaultMacroTests.swift` | 修改 | 新写法的快照与诊断用例 | 第 4 步行为 | 4 |
| `Sources/FoundationToolboxClient/ScopedUserDefaults.swift`、`main.swift` | 新增、修改 | 新写法与直接读写的示例放进独立文件，`main.swift` 引用一次 | 示例进 Client target | 5 |
| `Sources/FoundationToolboxSoleImportClient/ScopedUserDefaults.swift` | 新增 | 只 import `FoundationToolbox` 时新写法与直接读写都能编译 | 守卫展开不依赖调用方没 import 的模块 | 5 |
| `Sources/DefaultMainActorIsolationClient/ScopedUserDefaults.swift` | 新增 | 单独一个文件放作用域、登记与两种用法 | 默认 MainActor 隔离下的写法必须单独钉住（`main.swift` 的顶层声明会掩盖问题） | 5 |
| `Documentations/ScopedUserDefaults.md` | 新增 | 使用指南 | 调用方契约与陷阱 | 6 |
| `Documentations/StorageLayer.md` | 修改 | 加一节指向新写法与共享实例 | 存储层说明完整 | 6 |
| `Documentations/README.md`、`Documentations/Evolutions/README.md` | 修改 | 登记提案与指南 | 索引 | 0、6 |
| `CLAUDE.md` · 「UserDefault macro」一条 | 修改 | 写入新写法、共享实例与两条编译器规则 | 下次维护的 agent 要知道 | 6 |

## 架构图

改了什么：

```text
FoundationToolbox
├── Macros/UserDefaultMacro.swift
│   ├── macro UserDefault(key:suite:)                       (kept)
│   └── + macro UserDefault<Scope, Value>(_:key:)
└── UserDefault/
    ├── + UserDefaultKey.swift
    │   ├── + struct UserDefaultKey<Value: UserDefaultStorable>   name, defaultValue
    │   ├── + protocol UserDefaultScope                          init(), static suite
    │   └── + enum UserDefaultScopes                             key-path root
    ├── + UserDefaultScopeValues.swift
    │   ├── + extension UserDefaults { static var scoped }
    │   ├── + struct UserDefaultScopeAccess        @dynamicMemberLookup over KeyPath<UserDefaultScopes, Scope.Type>
    │   └── + struct UserDefaultScopeValues<Scope> @dynamicMemberLookup over KeyPath<Scope, UserDefaultKey<Value>>
    ├── + UserDefaultStores.swift                  internal, one UserDefaults per suite name
    └── ~ UserDefaultStorage.swift
        ├── ~ init(key:suite:defaultValue:errorHandler:)   store now from UserDefaultStores
        ├── + convenience init(_:key:errorHandler:)
        └── + internal static read/write helpers           shared with UserDefaultScopeValues

FoundationToolboxMacros
└── ~ UserDefaultMacro.swift          branch on first argument label

MacroToolbox
└── ~ LockPropertyParser.swift        + initializer-agnostic parse entry
```

数据流——同一个 key 的两条读写路径汇到同一个实例：

```text
@UserDefault(\.general, key: \.automaticallyUpdate) var automaticallyUpdate: Bool
  └── expands to
      private let _automaticallyUpdate = UserDefaultStorage<Bool>(\.general, key: \.automaticallyUpdate)
          └── convenience init
              ├── GeneralDefaults()[keyPath: key]  -> UserDefaultKey<Bool>(name, defaultValue)
              ├── GeneralDefaults.suite            -> String?
              └── init(key:suite:defaultValue:)
                  └── UserDefaultStores.store(forSuite:) ──┐
                                                          ├──> one UserDefaults per suite
UserDefaults.scoped.general.automaticallyUpdate = false   │      │
  └── UserDefaultScopeValues<GeneralDefaults>.subscript   │      └── didChangeNotification(object: that instance)
      └── UserDefaultStores.store(forSuite:) ─────────────┘             └──> every UserDefaultStorage on the suite
                                                                              refreshes its cache and publishes
```

## 详细设计

### 公开类型

```swift
/// A setting stored in `UserDefaults`, declared once with its type and default value.
public struct UserDefaultKey<Value: UserDefaultStorable>: Sendable {
    /// The key under which `UserDefaults` stores the value.
    public let name: String
    /// The value read when the key is absent or its stored object does not decode.
    public let defaultValue: Value

    public init(_ name: String, defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

extension UserDefaultKey {
    /// An optional setting that reads as `nil` until it is written.
    public init<Wrapped>(_ name: String) where Value == Wrapped? {
        self.init(name, defaultValue: nil)
    }
}

/// A group of settings sharing one `UserDefaults` suite.
public protocol UserDefaultScope: SendableMetatype {
    init()
    /// The suite the scope's keys live in; `nil` is `UserDefaults.standard`.
    static var suite: String? { get }
}

extension UserDefaultScope {
    public static var suite: String? { nil }
}

/// The root that scopes are registered on, as computed properties returning
/// the scope's metatype. Never instantiated; it exists to be the root of key paths.
public enum UserDefaultScopes {}
```

- `Optional` 满足 `UserDefaultStorable` 的条件遵循已有（`Wrapped: PlistStorable`），所以 `init(_:) where Value == Wrapped?` 不需要另加约束。
- `UserDefaultScope` 不要求 `Sendable`：作用域实例只在构造器与下标里临时创建，不跨隔离域传递。它细化 `SendableMetatype`，让遵循永远不是隔离的：
  默认 MainActor 隔离的模块里，写了 `init() {}` 的作用域（公开的作用域都得写）否则会得到 main-actor 隔离的遵循，从 `nonisolated`
  代码使用时报 `main actor-isolated conformance … cannot be used in nonisolated context`。副作用是显式标 `@MainActor` 的作用域不能遵循。
- 作用域登记返回元类型而不是实例（`var general: GeneralDefaults.Type`），与文章一致：根类型是空枚举，key path 永远不会被应用，
  只用来携带 `Scope` 这个类型。

### 宏的第二个声明

```swift
@attached(accessor)
@attached(peer, names: arbitrary)
public macro UserDefault<Scope: UserDefaultScope, Value: UserDefaultStorable>(
    _ scope: KeyPath<UserDefaultScopes, Scope.Type>,
    key: KeyPath<Scope, UserDefaultKey<Value>>
) = #externalMacro(module: "FoundationToolboxMacros", type: "UserDefaultMacro")
```

宏参数按函数签名做类型检查，所以 `\.general` 写错、`\.automaticallyUpdate` 不在 `GeneralDefaults` 上，都在属性的 attribute 上报错（待实测 2）。

展开（`@UserDefault(\.general, key: \.automaticallyUpdate) var automaticallyUpdate: Bool`）：

```swift
var automaticallyUpdate: Bool {
    get {
        _automaticallyUpdate.get()
    }
    set {
        _automaticallyUpdate.set(newValue)
    }
}

private let _automaticallyUpdate: FoundationToolbox.UserDefaultStorage<Bool> = {
    #sourceLocation(file: "<caller file>", line: <property line>)
    return FoundationToolbox.UserDefaultStorage(\.general, key: \.automaticallyUpdate)
    #sourceLocation()
}()

var $automaticallyUpdate: some Combine.Publisher<Bool, Never> {
    _automaticallyUpdate.publisher
}
```

- 两段 key path 原样转交（与旧写法原样转交 `key:` / `suite:` 一样），宏不需要知道它们指向什么。
- 存储属性的类型写属性的类型：`var automaticallyUpdate: String` 配一个 `Bool` 的 key，错误落在存储的构造器上；`#sourceLocation`
  把它映射到属性那一行（0009 的做法）。指令只能出现在语句之间，而编译器在 peer 声明之间插一个空行（swift-syntax
  `collapse(expansions:for:attachedTo:)` 对 peer 用 `"\n\n"` 拼接），`#sourceLocation` 只设它下一行的行号，单独作为 peer 会偏一行；
  所以构造放进立即执行的闭包，指令包住闭包里唯一的那条语句。`context.location` 取不到位置时直接写
  `private let _x: UserDefaultStorage<T> = UserDefaultStorage(…)`。实测：错误只有一条，落在属性那一行，消息为
  `cannot convert value of type 'KeyPath<…, UserDefaultKey<Bool>>' to expected argument type 'KeyPath<…, UserDefaultKey<String>>'`。
- `static var` 生成 `private static let`；`$` 投影沿用属性的读访问级别，与旧写法相同。
- 诊断：
  - 有初始值：`@UserDefault(_:key:) takes its default value from the key; remove the initial value`，附删除初始值的 fix-it。
  - 没有类型注解：沿用 `LockPropertyError.requiresExplicitType`，但编译器多半已在宏展开前报 `type annotation missing in pattern`。
  - `weak`、`let`、已有 accessor、多个绑定：与旧写法同样的错误。

### `UserDefaultStorage` 的改动

```swift
extension UserDefaultStorage {
    public convenience init<Scope: UserDefaultScope>(
        _ scope: KeyPath<UserDefaultScopes, Scope.Type>,
        key keyPath: KeyPath<Scope, UserDefaultKey<Value>>,
        errorHandler: (@Sendable (Error) -> Void)? = nil
    ) {
        let key = Scope()[keyPath: keyPath]
        self.init(key: key.name, suite: Scope.suite, defaultValue: key.defaultValue, errorHandler: errorHandler)
    }
}
```

`UserDefaultStorage` 是 `final class`，便利构造器必须写在类体内或扩展里转交指定构造器；放在扩展里即可。`scope` 参数的值不使用，
只用来推断 `Scope`。

现有指定构造器的 store 解析改为 `UserDefaultStores.store(forSuite: suite)`，非法 suite 的处理（退回 `.standard` 并报 `.unresolvedSuite`）
不变。

### `UserDefaultStores`

```swift
enum UserDefaultStores {
    struct Resolution {
        let store: UserDefaults
        /// Taken by UserDefaultStorage.set(_:) around its own lock.
        let writeLock: NSRecursiveLock
        /// Set when the suite name was rejected and `store` is `.standard`.
        let error: UserDefaultError?
    }

    /// The shared `UserDefaults` for a suite, created on first use.
    static func store(forSuite suite: String?) -> Resolution
}
```

- `nil` 返回 `.standard` 与它专属的写锁，不进缓存。
- 缓存是 `OSToolbox.Mutex<[String: SharedStore]>`，`SharedStore` 是装着实例与写锁的 `@unchecked Sendable` 类（`UserDefaults` 不是
  `Sendable`，见前期调研）；取值用 `withLockUnchecked`，因为返回的实例不是 `sending` 的。
- 写锁是递归的：订阅者在写入还在栈上时被调用，可能再写同一个 suite。
- 被拒绝的 suite 名不缓存，每次都返回错误，让每个使用方都能报告。
- 实例一经创建永不释放：suite 的数量由代码里写死的字符串决定，有上限。

### 直接读写

```swift
extension UserDefaults {
    /// Typed access to the settings registered on ``UserDefaultScopes``.
    public static var scoped: UserDefaultScopeAccess { UserDefaultScopeAccess() }
}

@dynamicMemberLookup
public struct UserDefaultScopeAccess: Sendable {
    public subscript<Scope: UserDefaultScope>(
        dynamicMember scope: KeyPath<UserDefaultScopes, Scope.Type>
    ) -> UserDefaultScopeValues<Scope> {
        UserDefaultScopeValues()
    }
}

@dynamicMemberLookup
public struct UserDefaultScopeValues<Scope: UserDefaultScope>: Sendable {
    public subscript<Value>(
        dynamicMember keyPath: KeyPath<Scope, UserDefaultKey<Value>>
    ) -> Value {
        get { /* shared read helper over UserDefaultStores.store(forSuite: Scope.suite) */ }
        nonmutating set { /* shared write helper */ }
    }
}
```

- `UserDefaults.scoped.general.automaticallyUpdate = false` 的基是右值，赋值能成立全靠最后一层 setter 是 `nonmutating`。
- 第一层不能就是 `UserDefaultScopes` 自己：它真实的 `general` 属性会先于动态成员查找被选中，`.general` 得到的是元类型。
- 读：取 key 与 store，`object(forKey:)` 缺失或 `_decodeStorablePlist` 失败时返回默认值；解码失败不报告（没有 handler 可交，
  与属性的 `errorHandler` 不同，写进指南）。非法 suite 退回 `.standard`，与 `UserDefaultStorage` 一致。
- 写：可选值为 `nil` 时 `removeObject(forKey:)`，否则 `set(_encodeStorablePlist(), forKey:)`。写入经共享实例发出
  `didChangeNotification`，同 suite 上的 `UserDefaultStorage` 刷新缓存并发布。
- 不做缓存：`UserDefaults` 自己有进程内缓存，再加一层就要处理失效。

### 编解码共用

`UserDefaultStorage.get()` / `set(_:)` / `handleExternalChange()` 里的「缺失 → 默认值、解码失败 → 默认值并报错、`nil` → 删除」
抽成内部静态函数，`UserDefaultScopeValues` 调同一组函数，避免两处各写一份后语义漂移。

## 替代方案考量

- **属性包装器 `@Defaults(\.general, key: \.automaticallyUpdate) var automaticallyUpdate`**：像 `@Environment` 一样能省掉类型注解。
  否：不能叫 `UserDefault`（同名时宏优先，见前期调研），本库就会有两个名字表达同一件事；`$` 要变成 `projectedValue`，缓存与
  publisher 要另包一层。用户选了宏重载。
- **一段 key path `@UserDefault(\.general.automaticallyUpdate)`**：作用域登记返回实例，key path 就能一路走到 key。否：用户要的是
  `\.general, key: \.automaticallyUpdate` 两段的形状；而且根类型就得能实例化，空枚举不行。
- **sindresorhus/Defaults 的静态成员 `@UserDefault(.automaticallyUpdate)`**：`extension UserDefaultKey { static let … }`，靠 leading-dot
  引用。否：所有 key 仍平铺在一个类型上，没有作用域分组，不是用户要的命名空间。
- **suite 写在每个 key 上（文章的做法）**：否：app group 的作用域里每个 key 都要重复同一个 suite 字符串，正是要消除的字符串重复；
  按作用域定 suite 对应 SwiftUI `.defaultAppStorage(_:)` 那种「一组设置一个存储」的用法。需要时可以将来给 `UserDefaultKey` 加可选
  的 `suite:` 覆盖，不破坏现有写法。
- **作用域要求 `static var instance: Self`（文章的做法）**：否：`static var` 存储属性在 Swift 6 下是非 `Sendable` 的全局可变状态；
  `init()` 更简单，作用域只是一组 `let`，每次构造的代价可以忽略。
- **直接读写也走缓存，复用 `UserDefaultStorage`**：按 key 缓存 storage 实例。否：要一张以「作用域类型 + key path」为键的全局表，
  且 storage 会永远订阅通知；直接读写本就是低频的临时用法。
- **不共享 `UserDefaults` 实例**：否：直接读写与属性用不同实例时，属性缓存可能看不到直接写入（待实测 1），新 API 会把这个隐患
  变成一行代码就能踩到。

## 影响

### 源码兼容性（source compatibility）

**纯新增。** 旧写法 `@UserDefault(key:suite:)` 的声明与展开逐字不变；新增的宏声明靠第一个参数没有标签与旧声明区分，不产生歧义。
`UserDefaultStorage` 新增一个便利构造器，现有构造器签名不变。

行为变化一处：同一 suite 的多个 `UserDefaultStorage` 现在共用一个 `UserDefaults` 实例。若待实测 1 证实以前收不到彼此的通知，
这是修复（它们以前读的是各自过期的缓存）；`underlyingStore` 返回的实例在同 suite 的 storage 之间变成同一个对象。

### ABI 兼容性（条件项）

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

- 本仓库：`FoundationToolbox`、`FoundationToolboxMacros`、`MacroToolbox`（`LockPropertyParser` 的改动同时被 `@Mutex`、
  `@OSAllocatedUnfairLock`、`@Keychain` 使用，抽出的入口不得改变 `parse` 的现有行为）。
- re-export 链：新类型在 `FoundationToolbox`，只有 `import FoundationToolbox` 的调用方能看到，链上没有更下游的库。
- 下游仓库：只新增不破坏，已有 `@UserDefault` 用法的仓库不必改。共享实例的行为变化对它们是透明的。

### 文档与示例

- 宏声明的文档注释写两种形态；`UserDefaultKey`、`UserDefaultScope`、`UserDefaultScopes`、`UserDefaults.scoped` 各有文档注释。
- 新增使用指南 `Documentations/ScopedUserDefaults.md`；`StorageLayer.md` 加一节；`FoundationToolboxClient` 加示例；项目 `CLAUDE.md` 更新。

## API 演进与废弃策略

- 旧写法不废弃，长期并存。
- 发布前要定死的：`UserDefaultScope` 的协议要求（`init()`、`suite`）——以后再加要求必须带默认实现；`UserDefaultKey` 的存储属性
  是公开 `let`，以后加 `suite:` 覆盖时以新增可选属性的方式加。
- 不需要 semver major。

## 落地步骤

0. **登记提案** —— `Documentations/README.md`、`Documentations/Evolutions/README.md`
1. **按 suite 共用 `UserDefaults` 实例，并验证跨实例通知**（已完成） —— `UserDefaultStores`、`UserDefaultStorage` 的 store 解析与编解码抽取、
   `UserDefaultStoresTests`
   - 先写探针测试回答待实测 1，结论写进决策日志。
   - 行为：`storesForTheSameSuiteAreTheSameInstance`
   - 行为：`standardIsReturnedForNilSuite`
   - 行为：`rejectedSuiteFallsBackToStandardAndReportsEveryTime`
   - 行为：`storageSeesAWriteMadeByAnotherStorageOnTheSameSuite`（修复前失败：读取方仍得 `"first"`，publisher 一个值也没收到）
   - 行为：`storagesOnTheSameSuiteShareTheirUserDefaults`
   - 行为：现有 `UserDefaultStorageTests` 全部通过
2. **key、作用域与便利构造器**（已完成） —— `UserDefaultKey.swift`、`UserDefaultStorage.init(_:key:errorHandler:)`、`ScopedUserDefaultTests`
   - 行为：`keyCarriesNameAndDefaultValue`
   - 行为：`optionalKeyDefaultsToNil`
   - 行为：`scopeWithoutSuiteUsesStandard`
   - 行为：`storageFromKeyPathReadsTheKeysDefaultWhenAbsent`
   - 行为：`storageFromKeyPathUsesTheScopesSuite`
   - 行为：`storageFromKeyPathRoundTripsAndRemovesOnNil`
3. **直接读写**（已完成） —— `UserDefaultScopeValues.swift`、`ScopedUserDefaultTests`
   - 行为：`scopedReadReturnsDefaultWhenAbsent`
   - 行为：`scopedWriteIsVisibleToUserDefaults`
   - 行为：`scopedWriteOfNilRemovesTheKey`
   - 行为：`scopedReadFallsBackToDefaultOnUndecodableObject`
   - 行为：`scopedWriteRefreshesAndPublishesThroughStorageOnTheSameScope`
4. **宏的第二个声明与展开**（已完成） —— 宏声明、`UserDefaultMacro`、`UserDefaultMacroError`、`LockPropertyParser`、`UserDefaultMacroTests`
   - 行为：快照 `keyPathFormExpandsToScopedStorage`（含 `#sourceLocation` 两行）
   - 行为：快照 `keyPathFormOnStaticProperty`
   - 行为：快照 `keyPathFormProjectsPublisherAtPropertyAccessLevel`
   - 行为：快照 `keyPathFormOnOptionalWithoutInitialValue`
   - 行为：诊断 `keyPathFormRejectsInitialValueWithFixIt`
   - 行为：诊断 `keyPathFormRequiresTypeAnnotation`
   - 行为：现有 `UserDefaultMacroTests`、`@Mutex` / `@Keychain` 的宏测试逐字不变
   - 行为：运行时 `macroPropertyReadsAndWritesThroughScope`（`ScopedUserDefaultTests` 里贴宏的真实属性）
   - 手工核对：属性类型与 key 不符时，错误报在属性那一行（待实测 3，已证实，见决策日志）。
5. **编译守卫与示例**（已完成） —— 三个 Client target
   - `FoundationToolboxClient`：定义作用域、登记、两种用法、带 suite 的作用域。
   - `FoundationToolboxSoleImportClient`：只 import `FoundationToolbox`，新写法与直接读写都编得过。
   - `DefaultMainActorIsolationClient/ScopedUserDefaults.swift`：找出 Swift 6 + 默认 MainActor 隔离下能编过的最少写法（待实测 4），
     并确认去掉其中的 `nonisolated` 时确实编不过；若细化 `SendableMetatype` 能省掉调用方的 `nonisolated`，回到第 2 步改协议。
   - 干净构建（清 agent 自己的 scratch path）确认零警告，宏的增量构建不重编调用方文件。
6. **共享实例的两个副作用，与文档**（已完成） —— 使用指南、`StorageLayer.md`、`CLAUDE.md`、索引
   - 行为：`storageDoesNotPublishWhenAnotherKeyOnTheSuiteChanges`（修复前收到 `["kept", "kept"]`）
   - 行为：`concurrentWritersOnOneSuiteDoNotDeadlock`（修复前 20 秒超时）
   - 指南写：三步定义、两种用法、必须写类型且不能写初始值、suite 按作用域、重复 key 名不检测、直接读写不报解码错误、默认 MainActor
     隔离下的写法、共享实例。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 计划写使用指南 `Documentations/ScopedUserDefaults.md`：「必须写类型、不能写初始值」「suite 在作用域上」
  「默认 MainActor 隔离下要怎么写」都是签名上看不出的契约。
- **有没有引入新术语** —— 「作用域（`UserDefaultScope`）」是本库新概念，落地时判断是否登记术语表（本库目前没有 `Glossary.md`）。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-29 | Created as Draft | 用户读了 cy4n.dev 的 UserDefaults 实践，要本库的 `@UserDefault` 也能按命名空间、用强类型 key path 引用 key，补上「没有命名空间、用字符串」的缺口 |
| 2026-11-29 | 使用处做成 `@UserDefault` 的重载 | 用户在宏重载与新属性包装器之间选了前者：沿用现有缓存、`$` publisher 与外部写入通知，代价是属性必须写类型；属性包装器不能与宏同名 |
| 2026-11-29 | 同批次做直接读写 | 用户选择一起做 `UserDefaults.scoped.general.automaticallyUpdate`，临时读写不必声明属性 |
| 2026-11-29 | 不做 `@AppStorage` 桥接 | 本包没有 SwiftUI 依赖，要新开 target，留给以后的提案 |
| 2026-11-29 | 字符串写法保留，不废弃 | 用户选择两种并存，旧代码不必改 |
| 2026-11-29 | suite 定在作用域上、`init()` 而非 `static var instance`、按 suite 共享实例 | 未询问即采用的假设，见替代方案；用户可推翻 |
| 2026-11-29 | Accepted | 用户批准，开始实现 |
| 2026-11-29 | In Progress | 在功能分支 `feature/scoped-user-default-keys` 上开始实现 |
| 2026-11-29 | 待实测 1 证实：不同实例收不到彼此的写入 | 回归测试在改动前失败：同一 suite 上的两个 `UserDefaultStorage`，一个写入后另一个 `get()` 仍返回缓存里的旧值，publisher 也不发布。这是旧写法 `@UserDefault(key:suite:)` 就有的缺陷，共享实例后修复 |
| 2026-11-29 | 编解码函数放进独立的 `UserDefaultValueAccess` | 原计划写成 `UserDefaultStorage` 上的静态函数；放在泛型类上要写 `UserDefaultStorage<Value>.read…` 才能调用，独立的内部枚举更直接。读取结果用三态枚举表达，存储与直接读写各自决定是否报告解码失败 |
| 2026-11-29 | 回归测试放进 `UserDefaultStorageTests` | 它测的是存储的行为，且要用该文件私有的 `ReceivedValues`；`UserDefaultStoresTests` 只测共享实例本身 |
| 2026-11-29 | 待实测 2 证实 | 宏参数与 `UserDefaultStorage(_:key:)` 里的 `\.general`、`\.automaticallyUpdate` 都能由形参类型推断出根类型，`ScopedUserDefaultTests` 的宏属性照常编译 |
| 2026-11-29 | 待实测 3：存储的初始化改放进闭包 | 原计划让 `#sourceLocation` 与存储声明各自作为 peer；swift-syntax 在 peer 之间插空行，指令只管下一行，会偏一行。改成在闭包语句里放指令后实测：类型不符只报一条错误，落在属性那一行 |
| 2026-11-29 | 初始值诊断只由 peer 角色报告 | accessor 角色遇到初始值时不生成访问器、也不报错，避免同一条诊断出现两次；其余与旧写法共用的错误（`let`、`weak`、缺类型）仍由两个角色各报一次，与旧写法的快照一致 |
| 2026-11-29 | 待实测 4：默认 MainActor 隔离下的写法 | 实测两条：登记必须写成 `nonisolated extension UserDefaultScopes`（否则 `cannot form key path to main actor-isolated property`）；作用域本身只在写了 `init()` 时出问题（隔离的遵循），隐式 `init()` 的作用域两种都编得过 |
| 2026-11-29 | `UserDefaultScope` 细化 `SendableMetatype` | 实测它让写了 `init()` 的作用域在默认隔离下免写 `nonisolated`；登记扩展上的 `nonisolated` 与协议无关，仍要写。两条都在 `DefaultMainActorIsolationClient/ScopedUserDefaults.swift` 钉住，去掉时都已看到编译失败 |
| 2026-11-29 | 示例与只 import 一个模块的守卫放进独立文件 | 按 Client target 的惯例，示例写成独立文件（类型加一个使用函数），不堆进 `main.swift` |
| 2026-11-29 | 共享实例引入重复发布，已修 | `didChangeNotification` 只说 suite 里有东西变了、不说哪个 key；共享实例后同一 suite 上每个存储都会听到所有写入，并把自己未变的值再发布一次（测试实测收到 `["kept", "kept"]`）。存储改为记住本 key 上次看到的原始对象，用 `isEqual` 比较，没变就不发布。`.standard` 上的存储以前就这样，同批修好 |
| 2026-11-29 | 共享实例引入死锁，已修 | `set(_:)` 持自身锁写入，通知在写入线程同步送到同一实例上的其他存储，它们再取各自的锁；两个存储在两个线程同时写时互相等待（测试 20 秒超时）。改为每个 suite 一把递归写锁，`set(_:)` 先取它再取自身锁，加锁顺序处处一致。`.standard` 上的存储原本就有这个风险（按加锁顺序推断，未在 main 上实测），同批修好。直接读写不持有任何存储的锁，不需要这把写锁 |
| 2026-11-29 | 后续项：`KeychainStorage` 的同类缓存过期 | 横向排查发现：两个属性用同一个 Keychain key 时，一方写入后另一方的缓存不会更新（Keychain 没有变更通知）。原本就有，与本提案无关，不在这条分支上修 |
| 2026-11-29 | 配套文档 | 写了使用指南 `ScopedUserDefaults.md`（签名上看不出的契约：必须写类型、不能写初始值、key 名不加前缀、suite 在作用域上、默认隔离下的写法）；`StorageLayer.md` 末尾补一节运行时变化，并指出上文「另一个进程的写入也能发布」不成立；项目 `CLAUDE.md` 新增一条。公开 README 没有介绍 `@UserDefault`，不改 |
| 2026-11-29 | 术语表 | 「作用域（`UserDefaultScope`）」在指南与 API 文档里有定义；本库没有 `Glossary.md`，不为一个术语新建 |
| 2026-11-29 | 实现完成，待用户看过后收尾 | 完整测试与全部客户端守卫通过 |
| 2026-11-29 | 落地，编号 0019，状态改为 Implemented | 用户看过后收尾。配套文档与术语表的判断同上两行，不变；后续项 `KeychainStorage` 的缓存过期照旧留着 |
