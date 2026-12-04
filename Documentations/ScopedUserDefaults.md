# 按作用域声明 UserDefaults 的 key —— 用法契约与陷阱

`@UserDefault(key: "AutomaticallyUpdate") var automaticallyUpdate = true` 把 key 的名字、类型和默认值写在每个使用处：
同一个设置在两处声明时，名字拼错、类型或默认值不一致都能编译。按作用域声明的写法把这三样只写一次，写成作用域上
的一个 `UserDefaultKey`，使用处用两段 key path 引用它，写错的 key path 或对不上的类型都是编译错误。设计与取舍见提案
[`@UserDefault` 按命名空间与强类型 key path 引用 key](Evolutions/0019-scoped-user-default-keys.md)。

```swift
// 1. 作用域：key 的名字、类型、默认值只写在这里
public struct GeneralDefaults: UserDefaultScope {
    public init() {}

    public let automaticallyUpdate = UserDefaultKey("AutomaticallyUpdate", defaultValue: true)
    public let lastCheckDate = UserDefaultKey<Date?>("LastCheckDate")      // 默认 nil
}

public struct SharedDefaults: UserDefaultScope {
    public static let suite: String? = "group.com.example.app"            // 整个作用域一个 suite
    public init() {}

    public let refreshToken = UserDefaultKey<String?>("RefreshToken")
}

// 2. 登记到命名空间根
extension UserDefaultScopes {
    public var general: GeneralDefaults.Type { GeneralDefaults.self }
    public var shared: SharedDefaults.Type { SharedDefaults.self }
}

// 3a. 声明属性：带缓存与 $ publisher
final class UpdateController {
    @UserDefault(\.general, key: \.automaticallyUpdate)
    var automaticallyUpdate: Bool
}

// 3b. 不声明属性，直接读写
UserDefaults.scoped.general.automaticallyUpdate = false
let token = UserDefaults.scoped.shared.refreshToken
```

## 契约

**属性必须写类型，不能写初始值。** 默认值来自 key，属性没有初始值可供推断类型，所以类型要写出来（编译器在宏展开之前
就报 `type annotation missing in pattern`）。写了初始值是错误，附一个删掉它的 fix-it。属性的类型与 key 的类型不同时，
错误只有一条，落在属性那一行：`cannot convert value of type 'KeyPath<…, UserDefaultKey<Bool>>' to expected argument type
'KeyPath<…, UserDefaultKey<String>>'`。

**key 的名字原样写进 UserDefaults，作用域不加前缀。** 所以与旧写法 `@UserDefault(key: "AutomaticallyUpdate")` 用同一个
名字，读写的就是同一份数据，从旧写法迁过来不丢已有设置；Settings bundle 与 `defaults read` 看到的也是这个名字。

**suite 定在作用域上，不在 key 上。** 不写 `suite` 就是 `UserDefaults.standard`。同一组设置里要分两个 suite，就拆成两个
作用域。

**作用域只放 key。** 每建一个存储、每做一次直接读写，都会 `Scope()` 构造一次作用域来取 key，所以作用域里不要放有
副作用的初始化或别的存储属性。公开的作用域必须写 `public init() {}`，结构体隐式的构造器是 `internal` 的。

**作用域不能标 `@MainActor`。** `UserDefaultScope` 细化了 `SendableMetatype`，遵循不能是隔离的：存储和直接读写在任何
线程上构造作用域。

**直接读写不缓存、不发布。** `UserDefaults.scoped` 每次都直接读写 `UserDefaults`：key 不存在或存的对象解码不出来时返回
key 的默认值，解码失败**不报告**（属性会经 `errorHandler` 报告）；可选值写 `nil` 就删除这个 key。要观察变化，声明属性
用 `$name`。

**编码不出来的值不写入。** `Codable` 的值里有 `Double.nan` 或无穷大时 `JSONEncoder` 会失败：属性与直接读写都不写入，
存着的值保持原样。属性经 `errorHandler` 报告，直接读写没有 handler，记进日志（subsystem `FoundationToolbox`，
category `Storage`）。

**同一进程里的写入都会传到属性上，别的进程的不会。** 同一个 suite 上的所有属性与直接读写共用一个 `UserDefaults` 实例，
任何一处写入都让读同一个 key 的属性刷新缓存并经 `$name` 发布新值。只有这个 key 的值真的变了才发布，写同一 suite 的
别的 key 不会让它发布。别的进程（另一个 app、扩展）写入不发 `didChangeNotification`，属性看不到，缓存也不会刷新。

## 陷阱

### 两个作用域写了同一个 key 名

编译器和运行时都不报，两处读写的是同一份数据。两处类型不同时，一方存的对象在另一方解码失败，读出的是它自己的默认值。
key 名在整个 suite 里必须唯一，作用域只是代码里的分组。

### 默认 MainActor 隔离的模块：登记要写 `nonisolated`

Xcode 新建的 app target 默认 MainActor 隔离，普通扩展里的属性都是 main-actor 隔离的。登记写成普通扩展时，在
`nonisolated` 代码里用 `UserDefaults.scoped.general` 会报 `cannot form key path to main actor-isolated property`。登记只返回
元类型，写成 `nonisolated extension UserDefaultScopes { … }` 没有代价。作用域本身不用标：协议细化了 `SendableMetatype`，
写了 `init()` 的作用域也不会得到隔离的遵循。两条都钉在 `Sources/DefaultMainActorIsolationClient/ScopedUserDefaults.swift`。

### suite 名被拒绝时退回 `.standard`

没有对应 entitlement 的 app group、或 `NSGlobalDomain` 这类保留名，`UserDefaults(suiteName:)` 会拒绝。这时读写落在
`UserDefaults.standard` 上：属性经 `errorHandler` 报告 `UserDefaultError.unresolvedSuite`（默认打印出来），直接读写不报告。
数据写到了别处，表面上一切正常，所以作用域的 suite 名在开发期就要核对。

## 与旧写法的关系

`@UserDefault(key:suite:)` 照旧可用，展开结果没有变化，两种写法可以混用。迁移一个设置：在作用域上加一个同名的
`UserDefaultKey`，把默认值搬过去，属性改成 `@UserDefault(\.scope, key: \.name) var name: Type`，删掉初始值。

两种写法共用同一个运行时 `UserDefaultStorage`，所以这次同批带来的三处行为变化对旧写法同样生效：同一 suite 上的属性
现在能看到彼此的写入（以前各自读过期的缓存）；别的 key 被写入时不再重复发布；同一 suite 上的属性在多个线程上同时写入
不再可能互相死锁。
