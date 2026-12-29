# 0021 - `KeyValueObservable`：把支持 KVO 的对象包成 Observable

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-29
- **最后更新**: 2026-12-29
- **所属愿景**: 无
- **关联提案**: [0020](0020-dynamic-subclass-key-value-observing.md)（Implemented。包装对象读过属性之后，对象就处于被 KVO 观察的状态，能不能再装 `@DynamicSubclassHook` 按那份提案的规则）
- **实现分支 / PR**: `feature/key-value-observable`，已合进 `main`
- **配套文档**: 使用指南 [`KeyValueObservable.md`](../KeyValueObservable.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

系统框架里的大多数对象（`NSApplication`、`NSWindow`、`NSSplitViewItem`、第三方的 `SPUUpdater` 等）只支持 KVO（key-value observing，键值观察），SwiftUI 与 `withObservationTracking` 却只认 `@Observable`。本提案在 `FoundationToolbox` 里加一个泛型包装类：把对象包一层，直接读它的属性，属性变了界面就刷新；可写的属性还能用 `$` 绑定。调用方不再为每个属性多存一份值、多存一个观察令牌。

## 动机

现在要让 `@Observable` 模型跟上一个 KVO 属性，只能手写同一套搬运：声明一份副本、存一个 `NSKeyValueObservation`、在回调里 `MainActor.assumeIsolated` 再赋值。自己的项目里已经有三处一模一样的写法：

- Kelpie `Kelpie/Appearance/SystemAppearance.swift:16`：观察 `NSApp.effectiveAppearance`，写进 `isDark`。
- LaunchpadAwakener `LaunchpadAwakenerUpdating/ApplicationUpdater.swift:100`：观察 Sparkle 的 `SPUUpdater.canCheckForUpdates`，写进同名属性；`start()` 里还要先手工赋一次初值。
- swift-disassembler `DisassemblerAppKitUI/WorkspaceToolbarItems.swift:101`、`:110`：观察 `NSWindow.title` 与 `NSSplitViewItem.isCollapsed`，写进工具栏的 `State`。

这套写法有三个毛病：

- 同一个值存了两份。漏写 `.initial` 或漏赋初值，副本就从错误的值开始。
- 每多一个属性，就要多一份副本、一个令牌、一段回调。
- 回调里的 `MainActor.assumeIsolated` 假定通知一定来自主线程，不成立时直接崩溃。

## 前期调研

- **Observation 需要什么**（`swift/stdlib/public/Observation`，6.4.3）
  - `ObservationRegistrar`（登记谁读过哪个属性的对象）是公开类型，只要求两件事：读之前调 `access`，变化时调 `willSet` / `didSet`。`Observable` 协议没有任何要求。`@Observable` 宏只能处理自己类型里的存储属性，管不到系统类。
  - `withObservationTracking` 的 `onChange` 与 `Observations`（26 系统起的异步序列）都由 `willSet` 触发，并且只触发一次，之后要重新读、重新登记。
- **Observation 自己有一个漏通知的窗口**：`withObservationTracking` 先执行读取闭包，返回之后才登记回调（`ObservationTracking.swift` 的 `generateAccessList` 与 `_installTracking`）。别的线程恰好在这两步之间改值，就没有回调可触发。原生 `@Observable` 同样如此，包装无法弥补。
- **SwiftUI 的要求**：`Bindable` 的动态成员下标收 `ReferenceWritableKeyPath<Value, Subject>`，`Value` 必须是遵循 `Observable` 的类。所以包装必须是类，不能是结构体。
- **动态成员给出的 key path 能用于 KVO**
  - KVO 要字符串形式的 key path。编译器给动态成员隐式生成的 key path 时，也会附上这个字符串（`lib/Sema/CSApply.cpp:2600`）。
  - 可选链不影响它：`\.contentView?.isHidden` 得到 `contentView.hidden`（同文件 `:340`）。路径里只要有一段不是 `@objc` 属性，就没有字符串。
  - Foundation 自己的 `observe(_:)` 遇到没有字符串的 key path 是 `fatalError("Could not extract a String from KeyPath …")`。
- **`NSKeyValueObservation` 的寿命**：令牌销毁时自动移除观察；真正的观察者挂在被观察对象上，不会让对象多活（`stdlib/public/Darwin/Foundation/NSObject.swift` 移出仓库前的最后一版）。所以**必须先移除观察、再放掉对象**，反过来有两种后果（macOS 27.2 的 Foundation 反汇编）：
  - 类自己实现 `observationInfo` 的（如 `Operation`），令牌只存一个不持有的指针，移除时会访问已释放的内存。
  - 其余的类，令牌用弱引用，对象没了就什么都不做，key path 上仍然活着的内层对象会一直带着这份观察。
- **import**：Foundation 转出（`@_exported import`）Observation，Xcode 26.6 与 27.2 的 macOS、iOS SDK 都是，所以调用方只写 `import FoundationToolbox` 就够。
- **先例**
  - SwiftUI `Bindable(model)`：泛型包装加动态成员，构造器不带标签。
  - Combine `publisher(for: \.rate)`、Foundation `willChangeValue(for:)`：KVO 的 key path 参数，标签都是 `for`。
  - SwiftData 的 `ResultsObserver`、`HistoryObserver`（27 系统）：同样是把外部变化转成 Observable 的 `final class`。
- **AVFoundation 已经自带**：26 系统起，创建任何实例之前设 `AVPlayer.isObservationEnabled = true`，`AVPlayer`、`AVQueuePlayer`、`AVPlayerItem`、`AVPlayerItemTrack` 就能直接被 Observation 跟踪（`AVPlayer.h`）。其余框架没有这样的开关。
- **类型检查过、没有运行过**：详细设计里的代码按本库的配置（Swift 5、部署目标 macOS 10.15）编成模块，再由调用方用 Swift 5、Swift 6、Swift 6 加默认 MainActor 隔离三种配置各检查一遍，全部通过，没有警告。运行时的行为由第 1、2 步的测试验证。

## 提议方案

新增 `KeyValueObservable<Object>`，`Object` 是任意 `NSObject` 子类。规则如下：

1. **读就是登记。** 经包装读一个属性时，第一次先挂上对它的 KVO，再向 Observation 登记，最后读值。KVO 在读值之前就挂好，所以读到值之后的变化都会报给 Observation。同一个属性只挂一次，之后一直挂着，直到包装对象释放。释放时先移除观察、再放掉对象，理由见前期调研「`NSKeyValueObservation` 的寿命」。
2. **改完才通知。** KVO 的回调到来时值已经改好，这时才一并调 `willSet` 与 `didSet`。不用 KVO 的 `.prior` 选项（改之前先回调一次）：属性在后台线程被改时，界面可能抢在新值写入之前重读，拿到旧值并重新登记；随后写入的新值只触发 `didSet`，而 `onChange` 只听 `willSet`，这次更新就永久丢失。
3. **写直接落到对象上。** 可写属性的 setter 只改对象，通知由 KVO 自己发出，不重复通知。
4. **多层属性用 `value(for:)`。** 动态成员一次只跟踪一层：`player.currentItem?.status` 跟踪 `currentItem`，不跟踪 `status`。写 `player.value(for: \.currentItem?.status)`，两层都跟踪。
5. **看不见的属性当场报错。** key path 里有一段不是 `@objc` 属性时，`fatalError` 并说明原因，与 Foundation 的 `observe(_:)` 一致；`preconditionFailure` 在 Release 里不输出说明。
6. **线程**：通知在哪个线程改就在哪个线程发，与 `@Observable` 相同。包装自己的状态用锁保护；`Object` 是 `Sendable` 时包装也是 `Sendable`。挂 KVO 时不持锁：它会调用对象自己的 getter，持锁调用外部代码可能死锁。两个线程同时第一次读同一个属性时，各自挂好再登记，后到的丢掉自己那份、用先到的。

没有询问就采用的假设：

- 名字用 `KeyValueObservable`，与 `Bindable(model)` 同一种读法。
- 取回原对象的属性叫 `object`，调方法写 `player.object.play()`。被包的对象自己也有名为 `object` 或 `value` 的属性时，会被包装自己的成员遮住，用 `value(for: \.object)`、`value(for: \.value)` 读。
- 包装强持有对象，不提供弱持有的版本。

### 非目标

- **低于 macOS 14 / iOS 17 的系统**：系统里没有 Observation，要支持得引入第三方移植。
- **识别「`@objc` 但不发 KVO 通知」的属性**：运行时没有办法判断，写进使用指南。
- **过滤相同的值**：对象给属性赋相同的值时 KVO 照样通知，这里照转。要过滤就得每次比较新旧值，而读取方本来就会比对结果。
- **弱持有对象**：那样每个属性都得变成可选值，常见用法全要解包。
- **`.box` 上的快捷入口**（如 `player.box.observable`）：每次访问都会新建包装，用完即释放，观察随之结束，界面不会刷新。
- **支持 `ObservationTracking.Event.matches(_:)`**（27 系统）：两个动态成员下标会产生不同的 key path，对不上号。
- **迁移 Kelpie 等下游**：各自的仓库各自改，见后续项。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/FoundationToolbox/KeyValueObserving/KeyValueObservable.swift` · `KeyValueObservable` | 新增 | 公开的包装类：`object`、两个动态成员下标、`value(for:)`、有条件的 `Sendable` | 本提案的主体 | 1、2 |
| 同上 · `ChangeSignal` | 新增 | 私有类，每个被跟踪的属性一个，持有 `ObservationRegistrar` | KVO 回调要有一个 `Sendable` 的目标；回调不引用包装对象，才不会形成循环引用 | 1 |
| `Tests/FoundationToolboxTests/KeyValueObservableTests.swift` | 新增 | 落地步骤里列出的全部行为 | 验证运行时行为 | 1、2 |
| `Sources/FoundationToolboxClient/KeyValueObservables.swift` | 新增 | SwiftUI 视图与 `@Bindable` 的示例 | 示例放在 Client target；顺带检查公开接口够不够用 | 3 |
| `Sources/DefaultMainActorIsolationClient/KeyValueObservables.swift` | 新增 | Swift 6、默认 MainActor 隔离下包 `NSApplication`，以及在 `nonisolated` 函数里跟踪 `Progress` | 新 App 工程的默认配置，隔离问题只在这里暴露 | 3 |
| `Sources/FoundationToolboxSoleImportClient/KeyValueObservables.swift` | 新增 | 只 `import FoundationToolbox` 时包装并跟踪一个对象 | 守住「一个 import 就够」 | 3 |
| `Documentations/KeyValueObservable.md` | 新增 | 使用指南：下面「必须写进指南的契约」 | 这些契约从签名上看不出来 | 4 |
| `Documentations/README.md`、`Documentations/Evolutions/README.md` | 修改 | 登记指南与提案 | 索引 | 4 |
| `CLAUDE.md` | 修改 | `FoundationToolbox` 一行加上它；Key Patterns 加一条，记「不用 `.prior`」与「挂 KVO 时不持锁」 | 两处都是看起来可以简化、改了会出问题的地方 | 4 |

`Package.swift` 不用改：没有新 target，也没有新依赖。

## 架构图

类型与持有关系：

```text
FoundationToolbox
+ KeyValueObservable<Object> : Observable        @dynamicMemberLookup, class
+   object ----------------------------- strong --> Object : NSObject
+   trackedKeys : Mutex<[String: TrackedKey]>
+     TrackedKey
+       changes ------------------------ strong --> ChangeSignal : Observable
+                                                     registrar : ObservationRegistrar
+       observation : NSKeyValueObservation
+         change handler ---------------- strong --> ChangeSignal   (never the wrapper)
```

读一次、变一次：

```text
READ    view body reads player.volume
          -> subscript(dynamicMember: \.volume)
             -> value(for: \.volume)
                1. attach KVO for "volume"        first read only
                2. ChangeSignal.access()          -> ObservationRegistrar.access
                3. object[keyPath: \.volume]      -> value returned to the view

CHANGE  object.volume is set, on any thread
          -> KVO change handler                   the new value is already in place
             -> ChangeSignal.send()               -> ObservationRegistrar.willSet + didSet
                -> onChange                       -> the view reads again
```

## 界面原型图

无。这是库里的一个类型，不涉及界面。

## 详细设计

```swift
@available(SwiftStdlib 5.9, *)
@dynamicMemberLookup
public final class KeyValueObservable<Object: NSObject>: Observable {
    public let object: Object

    private let trackedKeys = Mutex<[String: TrackedKey]>([:])

    public init(_ object: Object) {
        self.object = object
    }

    deinit {
        // Before the stored properties go: `object` would be released first.
        trackedKeys.withLock { $0.removeAll() }
    }

    public subscript<Value>(dynamicMember keyPath: KeyPath<Object, Value>) -> Value {
        value(for: keyPath)
    }

    public subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<Object, Value>) -> Value {
        get { value(for: keyPath) }
        set { object[keyPath: keyPath] = newValue }
    }

    public func value<Value>(for keyPath: KeyPath<Object, Value>) -> Value {
        changes(for: keyPath).access()
        return object[keyPath: keyPath]
    }

    private func changes<Value>(for keyPath: KeyPath<Object, Value>) -> ChangeSignal {
        guard let key = keyPath._kvcKeyPathString else {
            fatalError("\(keyPath) is not visible to Objective-C, so key-value observing cannot follow it")
        }
        if let changes = trackedKeys.withLock({ $0[key]?.changes }) { return changes }

        // Attached outside the lock: it calls the object's own getters.
        let changes = ChangeSignal()
        let observation = object.observe(keyPath) { _, _ in changes.send() }
        let candidate = TrackedKey(changes: changes, observation: observation)
        return trackedKeys.withLock { trackedKeys in
            if let registered = trackedKeys[key] { return registered.changes }
            trackedKeys[key] = candidate
            return candidate.changes
        }
    }

    private struct TrackedKey {
        let changes: ChangeSignal
        let observation: NSKeyValueObservation
    }
}

@available(SwiftStdlib 5.9, *)
extension KeyValueObservable: @unchecked Sendable where Object: Sendable {}

@available(SwiftStdlib 5.9, *)
private final class ChangeSignal: Observable, Sendable {
    private let registrar = ObservationRegistrar()
    private var change: Void { () }

    func access() { registrar.access(self, keyPath: \.change) }
    func send() { registrar.withMutation(of: self, keyPath: \.change) {} }
}
```

调用点：

```swift
struct PlayerControls: View {
    @State private var player = KeyValueObservable(AVPlayer())

    var body: some View {
        @Bindable var player = player
        Text(player.timeControlStatus == .playing ? "Playing" : "Paused")
        Slider(value: $player.volume)
        Button("Play") { player.object.play() }
    }
}

// What Kelpie's SystemAppearance becomes: no copy, no token, no callback.
@MainActor
@Observable
final class SystemAppearance {
    private let application = KeyValueObservable(NSApplication.shared)

    var isDark: Bool {
        application.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
```

必须写进指南的契约：

- **包装对象要存起来**（`@State`、属性）。在 `body` 里临时创建，读完就释放，观察随之结束，界面不会再刷新。
- **属性必须真的支持 KVO。** UIKit 的很多属性不支持：能编译、能读到值，只是永远不刷新。`value(for:)` 的路径里，除最后一段之外的每一段不发通知则会崩溃：Foundation 会到换上来的新对象上找那份观察。
- **动态成员只跟踪一层**，多层用 `value(for:)`。
- **值会在别的线程改变时，恰好落在「读完」与「登记」之间的变化会漏掉**，与 `@Observable` 相同（见前期调研）。
- **包装强持有对象。** 对象若又间接持有包装（窗口 → 工具栏 → 模型 → 包装 → 窗口），就形成循环引用。
- **读过之后对象就被观察着。** 此后再对它 `install(on:)` 一个 `@DynamicSubclassHook`，可能返回 `false`。
- **`AVPlayer` 一族在 26 系统起用自带的开关**，不必包。

## 影响

### 源码兼容性（source compatibility）

纯新增，不改动任何现有声明。`import FoundationToolbox` 的文件里多出一个名字 `KeyValueObservable`，自己的项目里没有同名类型。

### 下游影响

本仓库内只有 `FoundationToolbox` 与三个 Client target。没有下游必须跟着改；想换用的三个仓库见后续项。

## 落地步骤

1. [x] **跟踪单个属性** —— `KeyValueObservable.swift` 的 `KeyValueObservable`、`ChangeSignal`，以及对应的测试
   - 行为：读过的属性变化时触发 `onChange`
   - 行为：`onChange` 触发时，从对象读到的已经是新值
   - 行为：没读过的属性变化时不触发
   - 行为：经包装写属性会改到对象，并且触发
   - 行为：依赖别的键的属性（`keyPathsForValuesAffectingValue(forKey:)`），在所依赖的键变化时触发
   - 行为：读取不是 `@objc` 的属性时进程终止并说明原因，Release 构建也一样（exit test）
2. [x] **多层属性、寿命与并发** —— 同一个文件的 `value(for:)` 与有条件的 `Sendable`，以及对应的测试
   - 行为：`value(for: \.child?.name)` 在换掉 `child`、改 `child.name` 时都触发
   - 行为：同一个属性读多少次，只向对象登记一个观察者
   - 行为：释放包装后，对象上不再有观察（`observationInfo` 为 `nil`）
   - 行为：释放外部引用后，包装与对象都能释放
   - 行为：包装是对象的最后一个持有者时，对象被释放的那一刻已经没有观察
   - 行为：包装是最外层对象的最后一个持有者时，释放包装也会移除路径上其余对象的观察
   - 行为：动态成员只跟踪第一层，下一层的属性变化时不触发
   - 行为：路径中间的对象被悄悄换掉（没有通知）后，释放包装会终止进程（exit test，固定写进指南的契约）
   - 行为：对象的 getter 里可以经同一个包装读别的属性，不会死锁（exit test）
   - 行为：在别的线程改值也会触发，触发时读到的已经是新值
   - 行为：多个线程同时第一次读同一个属性，之后的变化每个线程都收得到
   - 行为：`Observations` 依次给出变化后的值（26 系统以下跳过）
3. [x] **示例与编译守卫** —— 三个 Client target
   - 行为：SwiftUI 视图里 `$player.volume` 能绑定
   - 行为：Swift 6 加默认 MainActor 隔离的模块能包 `NSApplication`，也能在 `nonisolated` 函数里跟踪 `Progress`
   - 行为：只 `import FoundationToolbox` 就能包装并跟踪
4. [x] **文档** —— 使用指南、两份索引、`CLAUDE.md`，以及 `KeyValueObservable` 的文档注释

## 实测结果

- 全部测试（macOS 27.2，Xcode 27.2）：13 个测试 target 通过，退出码 0，其中 swift-testing 938 条；`KeyValueObservableTests` 的 19 条在 Release 构建下也通过。
- 平台编译：iOS、tvOS、watchOS、visionOS、Mac Catalyst 都编过，示例 target 在 tvOS 上也编过。
- 没做的：没有在真实的 SwiftUI 界面里看刷新效果；没有在 macOS 26 及更早的系统上运行；没有测性能。
- 逐一改坏实现，对应的测试都会变红：

| 改坏的地方 | 变红的测试 |
|---|---|
| 给 `observe` 加上 `.prior` | `theNewValueIsInPlaceWhenAChangeIsReported`、`aChangeOnAnotherThreadIsReportedWithItsValueInPlace` |
| 同时首次读取时，后到的线程用自己那份信号 | `everyThreadRacingOnTheFirstReadHearsTheChange` |
| KVO 回调引用包装对象 | `releasingTheWrapperEndsTheObservation`、`theWrapperAndTheObjectAreReleased` |
| 持锁挂 KVO | `aGetterCanReadThroughTheWrapperThatIsStartingToObserveIt` |
| `fatalError` 换成 `preconditionFailure`（Release） | `readingAPropertyObjectiveCCannotSeeStopsTheProcessAndSaysWhy` |
| 去掉 `deinit` | `theObservationEndsBeforeTheObjectIsReleased`、`releasingTheLastOwnerEndsTheObservationOfAnObjectAlongAKeyPath` |

## 后续项

- **Kelpie、LaunchpadAwakener、swift-disassembler 换用它**：各自的仓库里单独改，等本库发版之后。swift-disassembler 包的是 `NSWindow`，换用前要先确认不会形成循环引用。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-29 | Created as Draft | 系统对象只支持 KVO，每次接进 `@Observable` 模型都要手写副本、令牌与回调；用户同意做进 `FoundationToolbox` |
| 2026-12-29 | 可选工序：没用带验收、独立方案对比、做小实验 | 用户选定。改动只有一个类型，运行时行为由前两步的测试验证 |
| 2026-12-29 | 做成包装类，不做成宏 | 宏要求调用方把想用的属性再声明一遍，类型写错只能靠运行时发现；动态成员直接用系统类自己的声明 |
| 2026-12-29 | 读取方法叫 `value(for:)`，不叫 `value(at:)` | KVO 的先例（`publisher(for:)`、`willChangeValue(for:)`）标签都是 `for` |
| 2026-12-29 | 挂 KVO 时不持锁，不用递归锁 | 初稿用递归锁包住整个过程；挂 KVO 会调用对象的 getter，别的线程若正持有对象内部的锁来读包装，就会死锁 |
| 2026-12-29 | 不是 `@objc` 的属性直接终止，不用只在 Debug 生效的断言 | 这是第一次读就必然出现的写法错误；只在 Debug 报的话，Release 里界面悄悄不刷新 |
| 2026-12-29 | 用户批准，开始实现 | 状态改为 Accepted。在当前会话里实现，不逐步交给 subagent |
| 2026-12-29 | 收回「后台线程怎么改都不会漏」的说法，换掉对应的测试 | Observation 在读完与登记之间本来就有漏通知的窗口，这样的测试会偶发失败；改为验证「通知到来时新值已经就位」，这才是不用 `.prior` 换来的保证 |
| 2026-12-29 | `deinit` 里主动移除观察 | 自审发现：存储属性按声明顺序释放，对象会先于观察被放掉，后果见前期调研。不靠调整声明顺序，是因为顺序的含义在代码里看不出来 |
| 2026-12-29 | 路径中间不发通知的属性只写进契约，不拦截 | 自审发现：Foundation 此时抛的是 Objective-C 异常，Swift 接不住，也没有办法提前分辨这类属性；直接用 KVO 观察同一条路径同样会崩 |
| 2026-12-29 | 实现完成，待用户看过后收尾 | 契约从签名上看不出来，所以配了使用指南；维护者要知道的写进 `CLAUDE.md`，不另写实现说明；没有新术语 |
| 2026-12-29 | Implemented，取号 0021 | 用户确认后落地。使用指南已配，不另写实现说明，没有新术语；第一次写了演进地图 `EvolutionMap` |
