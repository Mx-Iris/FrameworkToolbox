# FrameworkToolbox 文档索引

一组分层的 Swift 工具库与宏。**新增或重命名任何文档都必须同步更新这份索引。**

> **项目类型：库（源码分发）**。SPM library product，使用方每次重新编译，
> 无 ABI 约束，但**源码兼容性必须评估** —— 本库被多个项目依赖，且大量能力以宏的形式暴露，
> 宏展开结果的变化同样是源码层面的破坏。提案见 [`Evolutions/README.md`](Evolutions/README.md)。

| 目录 | 用途 |
|------|------|
| [`EvolutionMap.html`](EvolutionMap.html) | **演进地图** —— 走过的路、现在、接下来、决定不做的，以图为主。由 [`EvolutionMap.json`](EvolutionMap.json) 生成，只改后者 |
| [`Evolutions/`](Evolutions/) | **提案** —— 今后所有新功能与架构改动的唯一入口 |
| [`Specs/`](Specs/) | 提案制确立前的设计文档。保留归档，不再新增 |
| [`Plans/`](Plans/) | 与 `Specs/` 配对的实现计划。保留归档，不再新增 |
| [`Reviews/CodebaseAudits/`](Reviews/CodebaseAudits/README.md) | 代码库体检账本与各轮报告，由 `audit-codebase` 维护 |
| [`Reviews/Adjudications.md`](Reviews/Adjudications.md) | 已裁决清单：审查中判定为不修或误报的发现及理由，每次审查前先对照 |

## 提案（Evolutions）

- [0001 —— 把 dyld interposing 抽成独立的 DyldToolbox](Evolutions/0001-dyld-toolbox-extraction.md)（Implemented）
- [0002 —— 仿 `@Loggable` / `#log` 实现 os_signpost](Evolutions/0002-signpost-macros.md)（Implemented）
  新增 `@Signpostable` 与 `#signpost`，三种调用形态；顺带修 `#log` 带插值时依赖调用方 `import Foundation` 的缺陷。
- [0003 —— 把 `ObjCRuntimeToolbox` 恢复为自包含的 `.dynamic` 叶子](Evolutions/0003-objc-runtime-toolbox-self-contained-leaf.md)（Implemented）
  0.10.0 给它加的 `OSToolbox` 运行时依赖让 Xcode 把传递闭包整体建成共享动态 framework，压垮了 RuntimeViewer 无 rpath 的嵌套 daemon；解除依赖并加 dump-package 守卫测试。
- [0004 —— 给 `@Loggable` / `@Signpostable` 加启用开关，并解除泛型类型的限制](Evolutions/0004-logging-enable-switch.md)（Implemented）
  新增 `isEnabled:` 宏参数与 `LoggingControl` / `SignpostingControl` 运行时入口，关闭状态用 `OSLog.disabled` 一族的空句柄表达；
  同批次去掉泛型支的 static 存储属性，泛型类型不必再绕协议。
- [draft —— 给被类型擦除的 NS 集合类补回 Swift 泛型](Evolutions/draft-objective-c-typed-collections.md)（Implemented）
  `NSArray` / `NSDictionary` / `NSSet` 六个类在 Swift 里被 clang importer 主动擦除了轻量泛型参数；本提案用六个引用语义的泛型 struct 把类型套回去，并实现 `_ObjectiveCBridgeable` 保住对象身份。
- [draft —— 用 `@_rawLayout` 把 `Mutex` 的锁与值内联](Evolutions/draft-inline-mutex-raw-layout.md)（Deferred，**暂不采纳**）
  标准库 `Synchronization.Mutex` 靠 `@_rawLayout` 做到零堆分配，本库的 `Mutex` 每个实例一次 `malloc`。
  移植实测可行、布局与标准库逐字节一致，但要绑定三个无 Swift Evolution 提案的实验性编译器特性；
  当前全代码库只有一个 `Mutex` 实例，收益不抵代价。文内留有性能实测数据与翻案条件。
- [draft —— 引入 SwiftStdlib 可用性宏，收掉四平台长写法](Evolutions/draft-availability-macros.md)（Implemented）
  `@available(SwiftStdlib 5.7, *)` 取代四平台长写法，定义表照搬上游以保持同义。
  两个禁区：`@inlinable` 函数体（编译器当场拒绝）与宏展开结果（编译器**不给任何诊断**，炸在下游）。
- [draft —— 把 lexic 的五个枚举宏并入 `SwiftStdlibToolbox`](Evolutions/draft-lexic-enum-macros.md)（Implemented）
  从 [ordo-one/lexic](https://github.com/ordo-one/lexic) 搬入五个枚举宏：`@Bijection`、`@CaseTag`、`@MirroredCases`、`@DefaultedCases`、`@Projection`
  （后三个是上游 `@Discriminated` / `@Discriminant` / `@ambient` 的改名，原名是不可读的类型论术语）。
  顺带把上游那套宏参数解码机制放进 `MacroToolbox`。不新增 target，不改包拓扑。
- [draft —— 让 `@Projection` 支持多关联值的 case，并修掉展开出的 unreachable default](Evolutions/draft-projection-multi-payload.md)（Implemented）
  投影匹配从「恰好一个关联值」放开到任意个数（含零个）；同批次修掉无条件生成 `default: nil` 导致的
  `default will never be executed` —— 那一行在调用方源码里并不存在，上游的测试数据恰好每个都留了一个
  无 payload 的 case，把它盖住了。
- [draft —— 把 `@Projection` 的字符串参数换成标记宏](Evolutions/draft-projection-marker-macro.md)（Implemented）
  `@Projection(through: "id")` 换成 `@Projection` + 贴在函数上的 `@ProjectionFunction`，魔法字符串消失。
  文内留有「为什么不能改成闭包或函数引用」的实测结论：引用宿主成员会 circular reference，泛型函数不能当函数值传，
  且即使传得进去宏也只能拿到名字。
- [draft —— 让序列比较可以指定用哪一套排序定义](Evolutions/draft-sequence-comparison-selection.md)（Implemented）
  `ComparableBuildable` 目前一个类型只有一套排序规则；本提案让调用点选规则 ——
  `sorted(using: \.byAge)` 选类型上的具名定义，`sorted(by: \.age, .descending)` 直接按属性排。
  含一条不写对就慢 5.7 倍、却不产生任何诊断的实现约束：keyPath 必须在比较闭包内部应用。
  顺带修 `FrameworkToolboxCompatible.box` 的空 setter —— 它让所有经 `.box` 的 mutating 方法静默无效。
- [draft —— 把 swift-foundation 的类型化通知 API 搬到老系统：`NotificationCenter.Backport`](Evolutions/draft-notification-center-backport.md)（Implemented）
  苹果的 `MainActorMessage` / `AsyncMessage` 一套要求 26 系统；这里把 swift-foundation 在苹果平台上的那条实现搬进 `FoundationToolbox`，
  类型挪进 `NotificationCenter.Backport`，方法名与语义不变。四个私有入口已反汇编核对并换成公开 API；
  有三处因自身要求新系统而必须偏离（`messages` 的返回类型、投递队列、`Deque`）。
- [draft —— 把 Foundation 预置的系统通知消息搬进 `NotificationCenter.Backport`](Evolutions/draft-notification-center-backport-foundation-messages.md)（Implemented）
  26 SDK 给 `UndoManager`、`ProcessInfo`、`FileHandle` 等 16 个类型预置了 32 个消息；这里照反汇编结论逐个重写，类型放进
  `<主题类型>.Backport`。标识符必须标 `@_disfavoredOverload`，否则在 26 的上下文里连苹果原生的简写都会报歧义。

- [0005 —— 属性宏不再强制写类型注解](Evolutions/0005-property-macros-inferred-types.md)（Implemented）
  `@Mutex` / `@OSAllocatedUnfairLock` / `@Keychain` / `@UserDefault` 的类型改由初始值推断；`$name` 投影靠一个 accessor 宏得到
  推断出的类型。文内记有两条实测的编译器规则：被吸收的初始值按属性初始值的上下文检查，以及推断类型不能是别的声明的 `some` 类型。
- [0006 —— `@Equatable` 让编译器检查每个成员能否比较](Evolutions/0006-equatable-member-check.md)（Implemented）
  每个参与比较的成员挂一个只差 `Equatable` 约束的检查宏，类型不遵循时在成员那一行报错并给出加 `@EquatableIgnored` 的修复。
- [0007 —— `@FrameworkToolboxExtension` 让编译器判断协议是否只能由类遵循](Evolutions/0007-box-extension-reference-semantics.md)（Implemented）
  `box` 的 setter 由一对按 `Self: AnyObject` 重载的 accessor 宏选择，`referenceSemantics:` 废弃；忘写它曾让编译器在 SILGen 崩溃。
- [0008 —— ObjC runtime 宏改由编译器判断 type encoding 与隔离](Evolutions/0008-objc-runtime-compiler-type-facts.md)（Implemented）
  表外拼写（typealias、导入的枚举）的 encoding 与 proxy 返回值读法由重载决议决定；被主线程隔离的 hook 容器在宏属性那一行报错。
- [0009 —— 把宏展开里的类型错误指回调用方源码](Evolutions/0009-macro-diagnostics-at-call-site.md)（Implemented）
  `@DyldInterpose` 与 `@Projection` 用 `#sourceLocation` 把类型错误映射回用户那一行；`@ObjectiveCBridgeable` 的遵循检查因编译器
  不报告隐含遵循而撤回，实测记录在内。
- [0010 —— `@Equatable` 不再弄丢经由细化协议得到的 `Hashable`](Evolutions/0010-equatable-refined-hashable.md)（Implemented）
  把 `Hashable` 列进 `conformances:` 会让编译器丢掉经由细化协议隐含的遵循；改由一对按 `Subject: Hashable` 重载的 peer 宏
  决定要不要生成 `hash(into:)`。
- [0011 —— `@AddCompletionHandler` 可选地把 completion 标成 `@Sendable`](Evolutions/0011-add-completion-handler-sendable.md)（Implemented）
  生成的 `Task` 捕获非 `Sendable` 的 completion，Swift 6 下 `nonisolated` 类型上的用法编不过；新参数 `sendable: true` 修好它，
  默认保持原签名——直接改签名会让在主线程上写 completion 的调用方连 Swift 5 下都编不过，实测在内。
- [0012 —— `CodingCodable`：只遵循 `NSCoding` 的类也能走 Codable，并补全归档错误信息](Evolutions/0012-coding-codable.md)（Implemented）
  初版解码用的 `unarchivedObject(ofClass:from:)` 能编译，运行时却总是开启 secure coding，只遵循 `NSCoding` 的类能编码却永远解不回来；
  改为按协议设置 `requiresSecureCoding`，错误换成带编码路径与 Foundation 原因说明的 `EncodingError` / `DecodingError`。
- [0013 —— `@Loggable` / `@Signpostable` 的 subsystem 与 category 接受任意 `String` 表达式](Evolutions/0013-name-argument-expressions.md)（Implemented）
  参数从只认字面量的 `StaticString?` 改为 `String?`，表达式原样放进生成的 getter，一个模块用一个常量就能统一 subsystem；
  参数若与宏生成的属性同名（`subsystem: subsystem`），getter 会解析成自己，宏在参数上直接报错。
- [0014 —— `@FlagSet`：由嵌套的 `Flag` 枚举生成 OptionSet](Evolutions/0014-flag-set-macro.md)（Implemented）
  嵌套枚举 `Flag` 的原始值即位的位置，宏据此生成 `rawValue`、`init(rawValue:)`、`init(_:)` 与每个 case 对应的 `static let`，
  文档注释与 `@available` 随 case 转到 static 上；越界的位（`1 << 64` 是 0，标志会静默变成空集）在 case 那一行报错。
- [0015 —— `@BitField`：按位的范围生成 flag word 的访问器](Evolutions/0015-bit-field-macro.md)（Implemented）
  C++ `FLAGSET_DEFINE_FLAG_ACCESSORS` / `FLAGSET_DEFINE_FIELD_ACCESSORS` 在 Swift 里的对应物：贴在属性上写 `bits: 2..<8`，移位、掩码和类型转换由宏与重载决议生成；认不得的值要么得到 `nil`、要么取 `default:`，没有崩溃这一档。第一个使用方是 MachOSwiftSection 的 ABI 层。
- [0016 —— 补齐 runtime proxy：init、类方法、block 参数与按对象核对的 proxy](Evolutions/0016-runtime-proxy-coverage.md)（Implemented）
  `@RuntimeClassProxy` 新增 `init?` 与 `static` 要求、block 参数编码为 `@?`，另加按对象自己的类核对的 `@RuntimeObjectProxy`，让类型编码一律由声明推出。
- [0017 —— WindowedRowsToolbox：上百万行的表格按需取行](Evolutions/0017-windowed-rows-toolbox.md)（Implemented）
  把 MachOKitUI 详情表的按需取行机制搬来、按行的类型泛型：行的来源、按窗口的缓存、后台搜索，以及串起它们的控制器。
  新 product 只依赖 `OSToolbox`，不碰界面框架；类型不标 `@available`，因为宏生成的成员会比外层类型更早可用。
  **2026-11-10 起这个模块在 UIFoundation**，改名 `UIFoundationWindowedRows`，本库从 0.20.0 起不再提供。
- [draft —— 让 `ObjCRuntimeToolbox` 的多份副本共用一份运行时状态](Evolutions/draft-objc-runtime-shared-state-across-copies.md)（Deferred，**暂不实现**）
  `ObjCRuntimeToolbox-Static` 要求同一进程只能嵌一份；方案是把动态子类与方法 hook 的共享状态从 Swift 全局变量挪进 ObjC 运行时（关联对象、按名字唯一的 selector 与类）。
  暂缓的原因：声明为 `.static` 后，同一构建内的重复链接会直接编译失败，两份副本只可能来自分开构建的镜像。文内留有方案、实测结果与翻案条件。
- [0018 —— `LogCategory` 可以让 `#log` 在消息开头标出 `[Category]`](Evolutions/0018-log-category-message-prefix.md)（Implemented）
  `LogCategory("EngineMirroring", prefixesMessages: true)` 声明的 category，经 `#log(category:)` 打出的消息以 `[EngineMirroring] ` 开头，
  取代使用方逐条手写的标签。名字要到运行时才知道，前缀只能是插在消息开头、标成 `public` 的一个插值。
- [0019 —— `@UserDefault` 按命名空间与强类型 key path 引用 key](Evolutions/0019-scoped-user-default-keys.md)（Implemented）
  key 定义成带类型与默认值的 `UserDefaultKey`，分组进作用域、登记到 `UserDefaultScopes`；使用处写 `@UserDefault(\.general, key: \.automaticallyUpdate)`，
  另有直接读写 `UserDefaults.scoped.general.automaticallyUpdate`。同 suite 的存储改为共用一个 `UserDefaults` 实例，属性缓存才看得到直接写入。
- [0020 —— 让 `DynamicSubclass` 与键值观察在同一个对象上共存](Evolutions/0020-dynamic-subclass-key-value-observing.md)（Implemented）
  hook 比 KVO 先卸下会无限递归、不换 isa 的观察在装卸 hook 前后无法移除，两处都已复现；照搬 AppKitPlus 的类链回溯与移除改交，
  孤儿子类在最后一个观察移除时还原，`install(on:)` 改为返回是否装上。
- [0021 —— `KeyValueObservable`：把支持 KVO 的对象包成 Observable](Evolutions/0021-key-value-observable.md)（Implemented）
  泛型包装类，经动态成员直接读系统对象的属性，变了界面就刷新，取代手写的副本、观察令牌与回调；
  只在值改完之后通知，避免后台线程改值时丢掉更新。

## 专题说明

- [`LogCategory` 与 `#log(category:)` 多 Category 支持](LoggableCategories.md) —— `@Loggable` / `#log` 从「一个类型一个 category」扩展为支持多 category 的经过；以及让 category 名作为 `[Category]` 前缀进入消息文字的取舍与陷阱。
- [`@Signpostable` 与 `#signpost` 用法契约与实现决策](SignpostMacros.md) —— 三种调用形态怎么选、区间凭据为什么要自带 log handle、为什么防 Foundation 依赖的守卫必须独占一个 target。
- [关掉日志与埋点 —— `isEnabled:` 与运行时开关](LoggingSwitches.md) —— 三层开关怎么用、关掉之后为什么连插值都不求值、泛型限制怎么顺带解除的。
- [让自己的类型参与 Swift ↔ Objective-C 桥接](ObjectiveCBridging.md) —— `ObjectiveCRepresentable` 协议与 `@ObjectiveCBridgeable` 宏；四条契约，以及为什么那四个 witness 必须逐类型生成而不能写进协议扩展。
- [类型化的 NS 集合句柄 —— 用法契约与实现决策](TypedObjectiveCCollections.md) —— 六个泛型 struct 给 `NSArray` / `NSDictionary` / `NSSet` 一族补回元素类型；引用语义、变更方法为什么不是 `mutating`、为什么用 `init(validating:)` 而不是 `as?`。
- [五个枚举宏 —— 用法契约与实现决策](EnumMacros.md) —— `@Bijection` / `@CaseTag` / `@MirroredCases` / `@DefaultedCases` / `@Projection` 各自的契约与陷阱；为什么宏只认 `Int?` 不认 `Optional<Int>`，`@Bijection` 的 `borrowing` 与条件性 `copy` 绕的是哪个编译器崩溃，以及 `.recurring` 在没有期待类型时为什么有歧义。
- [`@FlagSet` —— 用法契约与陷阱](FlagSet.md) —— 由嵌套 `Flag` 枚举生成的选项集合：`Flag` 怎么写、文档注释为什么写在 case 上、持久化的位为什么要显式写值并用测试钉住，以及 `@Test(arguments:)` 里为什么看不到生成的 static。
- [`@BitField` —— 用法契约与陷阱](BitField.md) —— 从 `rawValue` 的某几位读出属性的值：`bits:` 怎么从 C++ 表格或掩码翻写、属性的类型怎么决定读法、为什么非可选的枚举必须写 `default:` 且要写全名、越界的位为什么只在运行时拦下，以及在默认 MainActor 隔离的模块里怎么读。
- [指定排序定义 —— 用法契约与陷阱](ComparisonSelection.md) —— 一个类型怎么带多套排序规则、调用点怎么选；为什么必须是 `static var`、什么时候写裸 keyPath、`by:` 与 `using:` 的分工。
- [`NotificationCenter.Backport` —— 类型化通知消息的用法契约与陷阱](NotificationCenterBackport.md) —— 两种消息怎么选、与 `Notification` 互通的规则、六条签名上看不出的契约（主线程假定、token 即生命周期、序列缓冲与弱持有 subject 等）、Foundation 预置的 32 个系统消息（以及它们的简写为什么在 26 的上下文里会选 Foundation 原生的），以及与原生 API 的差异和迁回步骤。
- [存储层重构与 `@UserDefault` 宏](StorageLayer.md) —— `@Keychain` 宏发布后，运行时与编码协议都是 Keychain 专用的；这篇记录如何把存储层抽象出来以容纳 `@UserDefault`。末尾一节记录按 suite 共享 `UserDefaults` 实例的原因，以及它顺带修掉的重复发布与死锁。
- [按作用域声明 UserDefaults 的 key —— 用法契约与陷阱](ScopedUserDefaults.md) —— `UserDefaultKey` / `UserDefaultScope` / `UserDefaultScopes` 三步定义，`@UserDefault(_:key:)` 与 `UserDefaults.scoped` 两种用法；属性为什么必须写类型、不能写初始值，key 名为什么不加作用域前缀，以及默认 MainActor 隔离下登记要写 `nonisolated`。
- [`KeyValueObservable` —— 用法契约与陷阱](KeyValueObservable.md) —— 把只支持 KVO 的对象接进 SwiftUI 与 `withObservationTracking`：包装为什么必须存起来、哪些属性永远不刷新、多层属性怎么写、什么时候会循环引用、在别的线程改值能保证什么，以及 `AVPlayer` 为什么在 26 系统起不必包。
- [`DynamicSubclass` 与键值观察共存 —— 用法契约与陷阱](DynamicSubclassKeyValueObserving.md) —— hook 与 KVO 叠在同一个对象上时，哪种先后顺序装得上、`install(on:)` 返回 `false` 怎么处理、为什么只配平返回 `true` 的安装、被观察时卸下的 hook 为什么还生效到观察结束，以及 `-class` 报出动态子类、读不到 Foundation 私有记录时的退路。

## 设计文档（Specs，归档）

按时间倒序。有配套实现计划的并列给出。

- **`@DyldDynamicInterpose`**（2026-08-06）—— [设计](Specs/2026-08-06-dyld-dynamic-interpose-design.md)
  复活 dyld4 之后已成空函数的 `dyld_dynamic_interpose`：写入私有的 `__DATA,__dyn_interpose` 段，运行时自行读回并改写符号指针槽。可从主执行文件发起、可撤销。
  **代码位置已变更**：这套东西已由提案 [0001](Evolutions/0001-dyld-toolbox-extraction.md) 从 `SwiftStdlibToolbox` 迁至独立的 `DyldToolbox`；这篇设计文档描述的机制不变，但里面写的文件路径是旧的。
- **Dynamic 移植（DynamicObject）**（2026-08-06）—— [设计](Specs/2026-08-06-dynamic-invocation-design.md)
  基于 `NSInvocation` 的 `@dynamicMemberLookup` + `@dynamicCallable` 调用无头文件的类与方法。**含一条要命的约定**：对象返回值必须写成 `AnyObject?`，写成 `Any?` 能编译但会破坏内存。
  **日志实现已变更**：文中的 `@Loggable` / `#log` 方案（含「`#log` 要写显式 `self.`」一节）已由提案
  [0003](Evolutions/0003-objc-runtime-toolbox-self-contained-leaf.md) 改为共享的手写 `dynamicInvocationLog` 常量 + `os_log` ——
  `ObjCRuntimeToolbox` 不得在运行时依赖 `OSToolbox`。`@Loggable` 与 `@dynamicMemberLookup` 相容性的实测结论仍然成立，只是本模块不再是它的用例。
- **OSToolbox 抽取**（2026-08-06）—— [设计](Specs/2026-08-06-ostoolbox-extraction-design.md)
  分层与 re-export 链的调整。`@_exported import` 会把宏声明及其插件一并带过传递依赖，这是宏能下沉一层而不破坏调用点的原因。
  **守卫位置已变更**：文中的 `Sources/OSToolboxClient/LoggableWithoutFoundation.swift` 已由提案 [0002](Evolutions/0002-signpost-macros.md)
  移入独占的 `OSToolboxNoFoundationClient` target —— 它原先与一个 `import Foundation` 的 `main.swift` 同 target，
  而 Swift 的 conformance 查找是模块级的，那个守卫因此并不成立。
  **拓扑已再次变更**：文中「让 `ObjCRuntimeToolbox` 用上 OSToolbox」的一步已由提案
  [0003](Evolutions/0003-objc-runtime-toolbox-self-contained-leaf.md) 撤销 ——
  `.dynamic` 产品的运行时 target 依赖会被 Xcode 连同传递闭包一起建成共享动态 framework。
- **`@RuntimeClassHook` / `@RuntimeClassProxy`**（2026-08-05）—— [设计](Specs/2026-08-05-runtime-class-hook-design.md)
  **编码推导已变更**：文中「编码映射表是白名单，表外类型落到 `@`、只能手填 `typeEncoding:`」已由提案
  [0008](Evolutions/0008-objc-runtime-compiler-type-facts.md) 改为交给编译器按类型选择 —— typealias、导入的枚举与
  `ObjCTypeEncodable` 结构体都能推出编码，真正推不出的生成 `"?"` 并在调用点给出警告。
- **`ObjCRuntimeToolbox`**（2026-06-26）—— [设计](Specs/2026-06-26-objc-runtime-toolbox-design.md)
- **`@Keychain` 宏**（2026-06-24）—— [设计](Specs/2026-06-24-keychain-macro-design.md)
- **`#Selector` 字符串字面量宏**（2026-04-15）—— [设计](Specs/2026-04-15-selector-string-literal-macro-design.md) · [计划](Plans/2026-04-15-selector-string-literal-macro.md)
- **Available Storage 宏**（2026-04-14）—— 让「后备存储本身无法被 `@available` 门控」的属性也能对外暴露。
  [设计](Specs/2026-04-14-available-storage-macros-design.md) · [计划](Plans/2026-04-14-available-storage-macros.md)
