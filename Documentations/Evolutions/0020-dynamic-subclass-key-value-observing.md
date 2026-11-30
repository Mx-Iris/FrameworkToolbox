# 0020 - 让 DynamicSubclass 与键值观察在同一个对象上共存

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-11-30
- **最后更新**: 2026-11-30
- **所属愿景**: 无
- **关联提案**: [draft-objc-runtime-shared-state-across-copies](draft-objc-runtime-shared-state-across-copies.md)（Deferred，同样改 `DynamicSubclass` 的内部状态；本提案的孤儿识别按类名前缀做，与它的跨副本方向一致）
- **实现分支 / PR**: `feature/dynamic-subclass-key-value-observing`，快进合进 `main`
- **配套文档**: 使用指南 [`DynamicSubclassKeyValueObserving.md`](../DynamicSubclassKeyValueObserving.md)
- **网页版**: 同目录同名的 `.html`

## 摘要

`ObjCRuntimeToolbox` 的 `DynamicSubclass`（按实例换 isa 的 hook，`@DynamicSubclassHook` 的运行时）和键值观察（KVO，key-value observing）都靠替换对象的 isa 工作。两者叠在同一个对象上时有两类崩溃，已用测试复现：一是 hook 比 KVO 先卸下，之后调用被 hook 的方法或 `-respondsToSelector:` 无限递归；二是被观察的键不换 isa（类自己手动发通知，如 `NSView.hidden`）时，在装或卸 hook 前后登记的观察，移除时抛 `NSRangeException`。本提案照搬 AppKitPlus 的 `_NSDynamicSubclass` 已经验证过的两次修复——沿类链找回原始类、覆写 Foundation 私有的移除原语并把登记时的属性交给它——再补一处 AppKitPlus 没做的清理：无人持有的动态子类在最后一个观察移除时还原 isa。另外 `install(on:)` 与 `DynamicSubclass.retain` 改为返回是否装上，被拒时只记日志、不再断言。

## 动机

- **两类崩溃都已复现**，见 `Tests/ObjCRuntimeToolboxTests/DynamicSubclassKeyValueObservingTests.swift`（随本提案提交，现在 4 条全红）：
  - 先装 hook、再观察一个自动通知的属性、然后卸下 hook：调用被 hook 的方法，子进程死于 `SIGBUS`；对任意不存在的选择子调用 `responds(to:)`，同样 `SIGBUS`。都是栈溢出。
  - 观察一个手动通知的属性（`automaticallyNotifiesObservers(forKey:)` 返回 `false`），在观察之后装 hook、或在观察期间卸 hook，再移除观察：子进程死于 `SIGABRT`，stderr 为 `*** Terminating app due to uncaught exception 'NSRangeException', reason: 'Cannot remove an observer <…KeyValueObservationSink…> for the key path "mood" from <DynamicSubclassManuallyNotifyingGreeter …> because it is not registered as an observer.'`
- **这不是假想场景。** AppKitPlus 的同构实现在真实使用中踩过同样两处：`-[NSStackView dealloc]` 移除它对每个 arranged subview 的 `hidden` 观察时抛 `NSRangeException`（AppKitPlus 提案 0115）；查找交互（find interaction）的测试在观察仍在时卸下功能，视图的 `layout` 等覆写互相调用直到栈耗尽（AppKitPlus 提交 `6e30a8a7`）。AppKit 自己大量观察视图，任何对视图使用 `@DynamicSubclassHook` 的调用方都会遇到。
- **拒装时调用方无从得知。** 对象的 isa 已被 KVO 换掉时 `retain` 拒绝安装（`Sources/ObjCRuntimeToolbox/DynamicSubclass.swift:441`），Debug 下 `assertionFailure` 直接崩溃（`:450`），Release 下静默不生效；`install(on:)` 没有返回值（`Sources/ObjCRuntimeToolboxMacros/DynamicSubclassHookMacro.swift:55`），调用方不知道该不该稍后重试。
- **原设计明确放弃了这部分。** `Documentations/Specs/2026-06-26-objc-runtime-toolbox-design.md:32` 写的是「不做 KVO 互操作的复杂保护……KVO 在外、hook 在内才有保障」，但即使按这个顺序，只要卸载顺序反过来（hook 先卸）就会崩溃，那条保障并不成立。

## 前期调研

- **现状代码怎么走的**
  - `DynamicSubclass.originalClass(of:)`（`DynamicSubclass.swift:575`）：有边表记录就返回记录里的原始类，否则退回 `object_getClass(object)`。`-class`、`-respondsToSelector:`、`-conformsToProtocol:` 三个基线覆写（`:920` 起）、`resolveSuperImplementation`（`:815`，即宏生成的 `callSuper()`）、宏生成的 `dynamicSubclass(for:)`（`DynamicSubclassHookMacro.swift:69`，用它的结果当 `getOrCreate` 的基类）全都依赖它。
  - `release(_:)`（`:507`）计数归零时，只在 isa 仍是动态子类时还原（`:525`），否则留下 isa、删掉边表记录。于是 KVO 叠在上面时卸下 hook，对象的类链里留着一个**无人持有的动态子类**（下称「孤儿」），而 `originalClass(of:)` 退回到 `NSKVONotifying_…` 或孤儿本身，沿它查到的「父类实现」就是覆写自己。
  - `retain(_:dynamicSubclass:)`（`:413`）按类名前缀 `NSKVONotifying_` 判断 KVO 占着 isa（`:441`）；只看前缀，不看对象是否被观察。
- **实测（本机 macOS 27.2，Swift 6.4.2）**：在复现测试的子进程里临时打印，卸下 hook 后 `originalClass(of:)` 返回 `NSKVONotifying__ObjCRuntimeToolbox_DynamicSubclassKeyValueObservedGreeter_KeyValueObservingLoud`，在这个类上查到的 `greet` 实现与动态子类上的覆写是同一个 IMP。探针已删除，结论记在这里。
- **Foundation 的行为**（AppKitPlus 对照 macOS 12.0.1 与 27.2 的 Foundation 反汇编得出，并在 27.2 上实测，详见 AppKitPlus `AppKitPlus/SPI/NSKeyValueObservingSPI.h` 与其提案 0115）：
  - 登记观察时按 `(object_getClass(self), keyPath)` 查出一个 `NSKeyValueProperty` 存进观察记录；它只把自己的 `NSKVONotifying_` 子类看穿成原类（比较 `_isKVOA` 的实现），别人的动态子类不在此列。
  - `-removeObserver:forKeyPath:` 持注册锁、按当时的 isa 重新查属性，再**发消息** `-_removeObserver:forProperty:`；`-removeObserver:forKeyPath:context:` 把 context 存进线程私有数据再转发前者；`NSArray` 的批量移除与穿过对象的 key path 也都走这条消息。
  - `-_removeObserver:forProperty:` 从最新一条往前按属性指针、observer、（给了的话）context 匹配，找不到就抛异常；移除最后一条观察时，若 isa 不是登记时的类，就把 isa 设回那个类。
  - 私有成员：`NSKeyValueObservationInfo._observances`、`NSKeyValueObservance._observer` / `_originalObservableOrUnownedObserver`（27.x 有、12.x 无）/ `_property` / `_context`、`NSKeyValueProperty._containerClass` / `_keyPath`、`NSKeyValueContainerClass._originalClass`。
- **前人怎么做的**：AppKitPlus `AppKitPlus/Runtime/_NSDynamicSubclass.m`
  - 提交 `6e30a8a7`：无记录时沿类链找到 `_AppKitPlus_` 开头的类，返回它的父类；同一子类的孤儿再次安装时直接收养。
  - 提交 `82b1aecb`（提案 0115）：动态子类覆写 `-_removeObserver:forProperty:` 与 `-removeObserver:forKeyPath:context:`，在 Foundation 的锁内读观察记录，按当前 isa 找不到时改交「同一 observer、同一 key path、登记在对象类链上某个类之下的最新一条」的属性；Foundation 移除最后一条观察而把 isa 设回原类时，子类仍被持有就装回去；卸下时对象仍被观察就不还原 isa。私有结构读不到时退回「对象被观察就不装」。
  - `_NSDynamicSubclassRetain` 返回 `BOOL`，拒装只记一次日志，调用方等观察结束再装。
- **下游使用方**：仓库外只有 UIFoundation 的 `Sources/UIFoundationAppleInternal/Tooltip/CustomToolTipManagerHook.swift`（`@DynamicSubclassHook(of: NSToolTipManager.self, …)`），在 `CustomToolTipManager.swift:74` / `:91` 以语句形式调用 `install(on:)` / `uninstall(from:)`。
- **宏快照**：`Tests/ObjCRuntimeToolboxMacroTests/` 没有 `@DynamicSubclassHook` 成员展开的快照，改 `install(on:)` 的签名不会改动现有快照。
- **实测：KVO 叠在 hook 之上时 `-class` 报出动态子类**（落地第 1 步，本机 macOS 27.2）。先装 hook 再观察自动通知的属性后：isa 为 `NSKVONotifying__ObjCRuntimeToolbox_DynamicSubclassKeyValueObservedGreeter_KeyValueObservingLoud`，`-class` 返回 `_ObjCRuntimeToolbox_DynamicSubclassKeyValueObservedGreeter_KeyValueObservingLoud`，`isMember(of: KeyValueObservedGreeter.self)` 为 `false`；`type(of:)` 仍是 `KeyValueObservedGreeter`，`isKind(of:)` 仍为 `true`。原因是 KVO 子类自己覆写了 `-class`，返回它包住的类，而它包住的正是动态子类；这个覆写在 KVO 子类上，盖过了动态子类的 `-class`。
- **实测：本机 Foundation 的私有布局全部查得到**（落地第 1 步）。`NSKeyValueObservationInfo._observances` `@"NSArray"` @8；`NSKeyValueObservance._observer` `@"NSObject"` @8、`_originalObservableOrUnownedObserver` 联合体 @32、`_property` `@"NSKeyValueProperty"` @16、`_context` `^v` @24；`NSKeyValueProperty._containerClass` `@"NSKeyValueContainerClass"` @8、`_keyPath` `@"NSString"` @16；`NSKeyValueContainerClass._originalClass` `#` @8；`NSObject` 实现 `-_removeObserver:forProperty:`。与 AppKitPlus 头文件记录的名字和类型一致。

## 提议方案

总体照搬 AppKitPlus 已验证的修法，按 Swift 实现，外加三处差异：孤儿在最后一个观察移除时还原 isa；拒装通过返回值告诉调用方；识别「别人占着 isa」仍沿用现有的 `NSKVONotifying_` 前缀判断。

1. **孤儿找得回原始类。** `originalClass(of:)` 无记录时，沿 `object_getClass(object)` 的类链找第一个名字以 `_ObjCRuntimeToolbox_` 开头的类，返回它的父类；找不到再退回 `object_getClass(object)`。三个基线覆写、`callSuper()` 与宏的 `dynamicSubclass(for:)` 随之都拿到原始类。
2. **再次安装时收养孤儿。** `retain` 发现类链上就是要装的这个动态子类、却没有记录时，直接建记录（原始类取它的父类），不再 `object_setClass`——KVO 的子类还叠在它上面时也一样，isa 原样不动。类链上是另一个 `_ObjCRuntimeToolbox_` 子类的孤儿时拒装：换掉它会让登记在它之下的观察再也找不到。
3. **移除观察时交给 Foundation 登记时的属性。** 每个动态子类在创建时加装两个覆写（与基线覆写放在一起）：
   - `-_removeObserver:forProperty:`：在 Foundation 的注册锁内读观察记录，要求的属性有匹配就原样交回；没有时，挑同一 observer、同一 key path、登记在对象当前类链上某个类之下的最新一条，交它的属性。再调原始类的实现。
   - `-removeObserver:forKeyPath:context:`：只把这次要求的 context 记进线程私有的槽位，供上一条在「同一 observer 以不同 context 登记了两次」时挑对，然后转发。
4. **isa 跟着观察走。**
   - `-_removeObserver:forProperty:` 覆写在原实现返回之后检查：仍有记录、而 Foundation 把 isa 设回了原始类时，装回动态子类；**没有记录、isa 是本库的孤儿、对象已不再被观察（`observationInfo == nil`）时，把 isa 还原成孤儿的父类**——这一条 AppKitPlus 没有，它的孤儿会一直留着。
   - `release` 计数归零时，只有 isa 仍是动态子类**且对象没有被观察**才还原 isa；否则留下孤儿，由上一条在观察结束时清理。
   - 结果：卸下 hook 时若 KVO 还叠着，覆写在观察结束前照常生效（父类调用不再递归），最后一个观察移除时对象回到原始类。
5. **读不到私有结构时的退路。** 私有成员按名字与类型编码查找，任何一项缺失或类型不符，就不做第 3 条的改交，并且 `retain` 在对象被观察时拒装——不会抛异常，只是 hook 在那个对象上装不上。`NSObject` 连 `-_removeObserver:forProperty:` 都不实现时，第 4 条的清理也一并不装，孤儿留着但行为正确（第 1 条）。
6. **拒装告诉调用方。** `DynamicSubclass.retain` 与宏生成的 `install(on:)` 返回 `@discardableResult Bool`：装上（或给已装的加一次计数）为 `true`；KVO 占着 isa、退路模式下对象被观察、isa 链上是别的子类的孤儿时为 `false`。去掉 `assertionFailure`，每个对象只记一次 `.fault` 日志。只有返回 `true` 的安装需要配一次 `uninstall(from:)`。

### 非目标

- **不支持在 KVO 已换掉 isa 的对象上装 hook。** Foundation 按 isa 找自己的通知类，换掉它就会在 `_NSSetBoolValueAndNotify` 一类函数里读到野指针（AppKitPlus 实测）。仍然拒装，只是改成返回 `false`。
- **不让卸下的 hook 立刻失效。** 卸下时 KVO 叠在上面的，覆写到观察结束前照常执行。改成立刻失效要在每次调用里加锁查表，并改宏展开；原始类没有实现的协议方法也没法转发。用户已选定现方案。
- **不自动重试被拒的安装。** 调用方拿到 `false` 后自己决定何时再装。
- **不改「别人占着 isa」的判断方式。** 仍只认 `NSKVONotifying_` 前缀，见替代方案。
- **不修 KVO 叠在 hook 之上时 `-class` 报出动态子类。** 报出它的是 Foundation 给 KVO 子类装的 `-class`，要改就得改 Foundation 运行时建的类，超出本提案；`type(of:)` 与 `isKind(of:)` 不受影响。写进使用指南的已知限制。
- **不碰 `RuntimeMethodHook`、`RuntimeClassHook`**：它们改的是类上的方法，不换 isa。
- **不实现跨副本共享状态**：见关联提案，仍 Deferred。
- **退路路径不加测试钩子**：要模拟「Foundation 布局变了」得往生产代码里加全局开关，代价大于收益；改为加一条守卫测试，在当前系统上断言改交可用，系统升级后布局一变就变红（见落地第 4 步）。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Tests/ObjCRuntimeToolboxTests/DynamicSubclassKeyValueObservingTests.swift` | 新增 | 已有 4 条复现；各步补上本步行为的用例 | 先红后绿，永久保留 | 1–4 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclass.swift` · `DynamicSubclass.retain(_:dynamicSubclass:)` | 修改 | 返回 `@discardableResult Bool`；去掉 `assertionFailure`，拒装日志每对象一次；收养同一子类的孤儿；拒绝别的子类的孤儿；退路模式下对象被观察则拒装 | 拒装要让调用方知道；孤儿要能再装 | 2、3、4 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclass.swift` · `DynamicSubclass.originalClass(of:)` | 修改 | 无记录时沿类链越过 `_ObjCRuntimeToolbox_` 子类找原始类 | 孤儿让父类调用找回覆写自身 | 3 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclass.swift` · `DynamicSubclass.release(_:)` | 修改 | 计数归零时对象仍被观察就不还原 isa | 登记在动态子类下的观察只有它的覆写找得到 | 4 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclass.swift` · `installBaselineOverrides(on:)` | 修改 | 加装两个移除观察的覆写（布局可用、选择子存在时） | 每个动态子类都要能处理换 isa 前后的观察 | 4 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclass.swift` · 内部辅助 | 新增 | 给 KVO 文件用的 internal 入口：按对象读记录、装回动态子类、清理孤儿、孤儿识别 | 边表与锁保持 `private`，只开放需要的操作 | 3、4 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclassKeyValueObserving.swift` · `KeyValueObservationLayout`（internal） | 新增 | 一次性按名字与类型编码查四个私有类的 ivar 偏移，得出 `isKnown` | 隔离对 Foundation 私有布局的依赖 | 4 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclassKeyValueObserving.swift` · 两个覆写与线程私有 context 槽位 | 新增 | 改交登记时的属性；装回 / 清理 isa；记录 context | 见方案第 3、4 条 | 4 |
| `Sources/ObjCRuntimeToolboxMacros/DynamicSubclassHookMacro.swift` · 生成的 `install(on:)` | 修改 | 加 `@discardableResult`，返回 `Bool`，转发 `retain` 的结果 | 方案第 6 条 | 2 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclassHookMacro.swift` · 宏声明的文档注释 | 修改 | Generated members 写明返回值与「只配平 `true`」；加 KVO 共存规则 | 调用方契约 | 5 |
| `Sources/ObjCRuntimeToolbox/DynamicSubclass.swift` · 类型与方法的文档注释 | 修改 | 改写「Install the hook BEFORE adding KVO observers」「small leak window」等已不成立的说法 | 文档与行为一致 | 5 |
| `Sources/ObjCRuntimeToolboxClient/main.swift` | 修改 | 用到 `install(on:)` 的返回值 | 普通 `import` 下钉住公开签名 | 2 |
| `Documentations/DynamicSubclassKeyValueObserving.md` | 新增 | 使用指南：可以 / 不可以的先后顺序、返回值与配平、卸下后仍生效的窗口、退路 | 签名看不出的调用方契约 | 5 |
| `CLAUDE.md` · Key Patterns | 修改 | 加一条：动态子类与 KVO 共存的机制、私有依赖与退路、守卫测试 | 维护者下次会踩 | 5 |
| `Documentations/Evolutions/README.md`、`Documentations/README.md` | 修改 | 登记本提案 | 索引 | 0 |

## 架构图

改了什么：

```text
ObjCRuntimeToolbox/
  DynamicSubclass.swift
    ~ DynamicSubclass.retain(_:dynamicSubclass:) -> Bool    @discardableResult; adopt own orphan;
                                                            refuse KVO isa / other orphan / observed (fallback);
                                                            - assertionFailure
    ~ DynamicSubclass.originalClass(of:)                    no entry -> walk class chain past _ObjCRuntimeToolbox_*
    ~ DynamicSubclass.release(_:)                           keep isa while observationInfo != nil
    ~ installBaselineOverrides(on:)                         + -_removeObserver:forProperty:
                                                            + -removeObserver:forKeyPath:context:
  + DynamicSubclassKeyValueObserving.swift
    + KeyValueObservationLayout                             ivar offsets by name + type encoding, isKnown
    + filed-property lookup                                 redirect a removal to the property it was filed under
    + context-removal slot (pthread-specific)
ObjCRuntimeToolboxMacros/
  ~ DynamicSubclassHookMacro                                install(on:) -> @discardableResult Bool
```

isa 的一生（hook 先装、自动通知的 KVO 叠上、hook 先卸）：

```text
            install              observe(\.mood)                               uninstall
Base ─────────────────► _OCRT_Base_Loud ─────────────────► NSKVONotifying__OCRT_Base_Loud ──────────► (same isa, entry dropped)
                                                                                                         │ last observation removed
                                                                                                         ▼
                                                          Foundation sets isa = _OCRT_Base_Loud (the class it found)
                                                        + override: no entry && isa is ours && observationInfo == nil
                                                        +           -> isa = Base
(_OCRT_ = _ObjCRuntimeToolbox_)
```

一次移除观察的调用链：

```text
removeObserver(_:forKeyPath:context:)
  + override on dynamic subclass: remember (object, observer, keyPath, context) in a thread-specific slot
  └─ -removeObserver:forKeyPath:                     Foundation: registration lock held,
       │                                             property = lookup(object_getClass(self), keyPath)
       └─ -_removeObserver:forProperty:              + override on dynamic subclass
            + if no observation matches `property`:
            +     property = newest match (same observer, key path, context) filed under a class in the chain
            └─ original class's implementation       may throw (unchanged) / may set isa to the filed class
            + entry exists && isa == originalClass            -> isa = dynamicSubclass   (reinstate)
            + no entry && isa is ours && observationInfo nil  -> isa = superclass        (orphan cleanup)
```

## 详细设计

### 公开签名

```swift
extension DynamicSubclass {
    /// Install `dynamicSubclass` as the runtime class of `object`, or add a
    /// retain when it is already installed.
    ///
    /// - Returns: `true` when `object` now holds this retain. `false` when the
    ///   isa belongs to another party — key-value observing's own subclass,
    ///   another dynamic subclass left behind by an earlier uninstall, or (when
    ///   Foundation's private record cannot be read) any registered
    ///   observation. Only a `true` is balanced by ``release(_:)``.
    @discardableResult
    public static func retain(_ object: AnyObject, dynamicSubclass: AnyClass) -> Bool
}

// Generated by @DynamicSubclassHook
@discardableResult
public static func install(on instance: Base) -> Bool {
    guard let dynamicSubclassValue = dynamicSubclass(for: instance) else { return false }
    return ObjCRuntimeToolbox.DynamicSubclass.retain(instance, dynamicSubclass: dynamicSubclassValue)
}
```

调用点：

```swift
LoudGreeterHook.install(on: greeter)                 // unchanged, result discarded

if !ScrollPagingHook.install(on: view) {             // caller decides when to try again
    pendingInstallations.insert(ObjectIdentifier(view))
}

let didInstall = DynamicSubclass.retain(object, dynamicSubclass: dynamicClass)
defer { if didInstall { DynamicSubclass.release(object) } }
```

先例：`NSWindow.makeFirstResponder(_:) -> Bool`、`NSResponder.becomeFirstResponder() -> Bool` 都是 `@discardableResult` 的「是否做成了」；`class_addMethod` 同样以 `Bool` 报告成败。名字不变：`install` / `retain` 仍是对的动词，返回值只补上结果。

### 孤儿识别

```swift
// DynamicSubclass.swift
static let dynamicSubclassNamePrefix = "_ObjCRuntimeToolbox_"

/// The class below the first dynamic subclass of this module in `objectClass`'s
/// chain, or `nil` when there is none.
static func classBelowDynamicSubclass(inChainOf objectClass: AnyClass) -> AnyClass?
```

按名字识别而不是查缓存：类名在进程内唯一，旧版本或另一份副本建的子类也认得出（与关联提案的方向一致）。`composeDynamicClassName` 已保证每个动态子类都带这个前缀。

`originalClass(of:)`：有记录 → 记录里的原始类；无记录 → `classBelowDynamicSubclass(inChainOf: object_getClass(object))` ?? `object_getClass(object)`。

`retain` 的判断顺序（全部在拿锁之前读 isa 与 `observationInfo`，见并发一节）：

1. 已有记录 → 同一子类加计数，返回 `true`；不同子类仍 `precondition` 失败（不变）。
2. 类链上有本库的动态子类（孤儿）：就是这个 `dynamicSubclass` 本身 → 收养（原始类 = 它的父类，不 `object_setClass`），KVO 子类叠在上面也收养；否则 → 拒装。
3. isa 名字以 `NSKVONotifying_` 开头 → 拒装。
4. 退路模式（`KeyValueObservationLayout.isKnown == false`）且 `observationInfo != nil` → 拒装。
5. 其余 → 现有逻辑，`object_setClass`，返回 `true`。

拒装时用关联对象标记「已记过日志」，每个对象只打一条 `.fault`，内容含对象、当前 isa 与拒装原因。

### 私有布局

```swift
// DynamicSubclassKeyValueObserving.swift
struct KeyValueObservationLayout {
    let observanceClass: AnyClass
    let observancesOffset: Int          // NSKeyValueObservationInfo._observances   @"NSArray"
    let observerOffset: Int             // NSKeyValueObservance._observer           @
    let unownedObserverOffset: Int?     // NSKeyValueObservance._originalObservableOrUnownedObserver  ( — absent before 27.x
    let propertyOffset: Int             // NSKeyValueObservance._property           @
    let contextOffset: Int              // NSKeyValueObservance._context            ^v
    let containerClassOffset: Int       // NSKeyValueProperty._containerClass       @
    let keyPathOffset: Int              // NSKeyValueProperty._keyPath              @"NSString"
    let filedClassOffset: Int           // NSKeyValueContainerClass._originalClass  #

    /// `nil` when any member is missing, has another type encoding, or
    /// `NSObject` no longer implements `-_removeObserver:forProperty:`.
    static let current: KeyValueObservationLayout?
}
```

`ivar_getOffset` 取偏移，经 `Unmanaged.passUnretained(_:).toOpaque().load(fromByteOffset:as:)` 读指针，只读不写。observer 的比较照 AppKitPlus：有 unowned 槽位时，普通 observer 比较 unowned 槽位，observer 本身是 `NSKeyValueObservance`（穿过对象的 key path）时比较强引用槽位；没有 unowned 槽位时一律比较强引用槽位。

### 改交属性的算法

照搬 `_NSKeyValuePropertyToRemove`：

1. 布局不可用、`observationInfo` 为空或要求的属性为空 → 原样返回。
2. 从最新一条往前，若有观察的属性就是要求的属性且 observer（与 context，见下）匹配 → 原样返回（Foundation 自己找得到）。
3. 再从最新一条往前，找属性不同但 observer 与 context 匹配、key path 相等（`CFEqual`）、登记的类在对象当前类链上的那一条 → 返回它的属性。
4. 都没有 → 原样返回，让 Foundation 照常报错。

context 只在线程私有槽位里记的 (object, observer, keyPath) 与这次一致时才参与比较。槽位用 `pthread_key_t` 持有一个堆上的小结构：`-removeObserver:forKeyPath:context:` 覆写进入时保存旧值、离开时恢复（可重入）；`-_removeObserver:forProperty:` 覆写一进入就把它取走并清空。取走是因为 Objective-C 异常穿过 Swift 帧时不执行 `defer`，若 Foundation 在中途抛出，槽位里不会留下过期的 context 被后来的移除误用。

### 并发

- `-_removeObserver:forProperty:` 的所有调用方都持有 Foundation 的注册锁；覆写读观察记录只在这个上下文里发生。
- 锁顺序固定为「Foundation 的注册锁 → 本模块的 `os_unfair_lock`」：覆写里只在调原实现之后短暂拿本模块的锁；`retain` / `release` 读 `observationInfo`、对象描述等一律在拿锁之前完成，**持有本模块的锁时不调任何 KVO API**。
- 本模块的锁不可重入，而 `-class` 覆写会拿它：持锁期间不格式化对象、不调 `-class`（现有约束，AppKitPlus 同样写明）。
- 移除最后一条观察时，Foundation 先改 isa、覆写再装回或清理，中间其他线程可能短暂看到原始类或孤儿（AppKitPlus 0115 同样存在，记为已知限制）。
- 已知限制：Foundation 拒绝一次移除（确实没登记过）时抛出的 `NSRangeException` 现在会穿过这两个覆写的 Swift 帧。Swift 帧没有清理代码，异常照常往上传给调用方，帧里持有的引用会泄漏；在外层用 `@try` 接住这个异常的 Objective-C 调用方仍能接住，但这一点没有测试（测试 target 里没有 Objective-C 代码）。

## 替代方案考量

- **对象被观察就不装 hook。** 不碰私有 API，但 hook 在被观察的对象上悄悄不生效；AppKit 观察大量视图（`NSStackView` 观察每个 arranged subview 的 `hidden`），这条退路会让 hook 在很多视图上装不上。AppKitPlus 2026-11-13 否掉了它；用户本次同样选择照搬改交方案。它保留为私有布局不可用时的退路。
- **卸下后立刻失效（覆写先查是否仍装着，没装就转给原实现）。** 语义最干净，但每次调用要加锁查表、要改宏展开，且原始类没有实现的协议方法（`adopts:`）无从转发。用户选择「照常生效、观察结束时还原」。
- **注销时临时换回 isa、装卸 hook 时迁移已有观察、伪装成 KVO 自己的子类（伪造 `_isKVOA`）。** AppKitPlus 0115 比较过并否掉：前者会让其他线程看到错误的类且仍要读私有记录；迁移会丢掉 `Initial` 选项与弱 observer 的语义并漏通知；伪装要伪造 indexed ivars，之后仍会被 `NSKVONotifying_原类` 顶掉。
- **像 AppKitPlus 那样按持有者（owner）计数。** 能让「被拒的安装配一次卸载」安全地什么都不做；但要给 `retain` / `release` / `install` / `uninstall` 全部加参数，是更大的 API 改动。本提案用「只配平返回 `true` 的安装」的约定代替，`release` 的过度释放断言保留，违反约定在 Debug 下立即暴露。
- **用 `object_getClass(object) != [object class]` 判断「别人占着 isa」**（AppKitPlus 的做法）。能认出任何谎报 `-class` 的换 isa 方，但也会开始拒绝那些合法覆写 `-class`、今天能正常安装的类，是没有证据支持的行为变化。保留现有的前缀判断。
- **孤儿一直留着（AppKitPlus 现状）。** 行为正确，但对象永久多一层类、hook 的覆写永久生效；观察结束时清理只多一次判断。

## 影响

### 源码兼容性（source compatibility）

- **签名变化**：`DynamicSubclass.retain(_:dynamicSubclass:)` 与宏生成的 `install(on:)` 从无返回值变为 `@discardableResult -> Bool`。以语句形式调用的现有代码（本仓库全部调用点、UIFoundation 的 `CustomToolTipManager`）原样编译、不产生警告。把它们当函数值、并标注成 `(Base) -> Void` 类型使用的代码会编译失败，需改成闭包：

  ```swift
  // Before
  let installer: (NSView) -> Void = ScrollPagingHook.install(on:)
  // After
  let installer: (NSView) -> Void = { ScrollPagingHook.install(on: $0) }
  ```

  本仓库与已知下游都没有这种用法。
- **宏展开变化**（本库视同源码兼容性问题）：生成的 `install(on:)` 多了 `@discardableResult` 与返回语句，调用点不变。
- **行为变化**：
  - Debug 下在 KVO 占着 isa 的对象上安装不再断言崩溃，改为返回 `false`。
  - 卸下 hook 时对象仍被观察，isa 不再立刻还原，最后一个观察移除时才还原。
  - 观察登记之后装上的 hook、装着时登记的观察，现在都能正常移除（以前抛异常）。

### ABI 兼容性

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

- 本仓库：`ObjCRuntimeToolbox`（实现）、`ObjCRuntimeToolboxMacros`（宏展开）、`ObjCRuntimeToolboxClient`、`ObjCRuntimeToolboxSoleImportClient`、`ObjCRuntimeToolboxTests`。`ObjCRuntimeToolbox` 不在 re-export 链上，影响不向 `FoundationToolbox` 等传导。
- UIFoundation：`CustomToolTipManagerHook` 源码不用改；`NSToolTipManager` 单例若被观察，行为按上文「行为变化」。
- AppKitPlus：自有 Objective-C 实现，不受影响。孤儿清理这一条它可以反向借鉴，不在本提案范围。

### 文档与示例

- 新增使用指南 `Documentations/DynamicSubclassKeyValueObserving.md`。
- `DynamicSubclass.swift` 与 `DynamicSubclassHookMacro.swift`（宏声明）的文档注释改写。
- `CLAUDE.md` Key Patterns 加一条。
- `ObjCRuntimeToolboxClient` 演示返回值。
- `Documentations/Specs/2026-06-26-objc-runtime-toolbox-design.md` 是提案制之前的历史文档，保持原样；它「不做 KVO 互操作」的决定由本提案取代，在本提案中记录。

## API 演进与废弃策略

- 没有被替代的旧 API，不需要废弃标注。
- 版本号：返回值属新增能力，Debug 下拒装不再崩溃属行为变化，按 minor 版本发布，release note 写明「行为变化」三条。

## 落地步骤

1. **复现测试入库，补两项实测** —— 改动地图第 1 行 ✅ 已完成
   - 行为：已有 4 条复现测试原样保留，此时全红。
   - 实测并记入本提案：KVO 叠在 hook 上时 `type(of:)` / `[object class]` 报出什么（前期调研里的推测）。结果见前期调研的「实测」。
   - 实测并记入本提案：本机 Foundation 的私有布局能否全部按名字与类型编码查到。结果见前期调研的「实测」。
2. **安装返回是否装上** —— 第 2 行的返回值部分、第 9、12 行 ✅ 已完成
   - `installReturnsTrueOnAnUnobservedObject`
   - `installReturnsFalseWhenKeyValueObservingOwnsTheIsa`（以前 Debug 下断言崩溃）
   - `refusedInstallLeavesTheObjectUntouched`
   - `installOnAnInstalledObjectReturnsTrueAndAddsARetain`
3. **孤儿找得回原始类，可以被收养** —— 第 2 行的收养与拒绝部分、第 3、6 行 ✅ 已完成
   - `hookedMethodStaysCallableAfterUninstallingUnderObservation`（复现 1 转绿）
   - `respondsToSelectorAnswersAfterUninstallingUnderObservation`（复现 2 转绿）
   - `uninstalledHookStillRunsUntilTheObservationEnds`
   - `orphanedObjectReportsItsOriginalClass`
   - `reinstallingOnAnOrphanUnderObservationAdoptsIt`
4. **移除观察跟着登记时的类走，isa 跟着观察走** —— 第 2 行的退路部分、第 4、5、7、8 行 ✅ 已完成
   - `observationMadeBeforeInstallCanBeRemovedWhileInstalled`（复现 3 转绿）
   - `observationMadeWhileInstalledCanBeRemovedAfterUninstall`（复现 4 转绿）
   - `hookSurvivesFoundationRestoringTheFiledClass`：观察先于 hook、移除最后一条时 Foundation 把 isa 设回原类，hook 仍生效。
   - `orphanIsRestoredToTheOriginalClassWhenTheLastObservationEnds`
   - `removingByContextFindsTheObservationFiledUnderEitherClass`
   - `keyPathThroughTheObjectCanBeRemovedAcrossAnInstall`
   - `reinstallingOnAnOrphanLeftByAManualObservationAdoptsIt`
   - `installingADifferentHookOnAnOrphanIsRefused`
   - `uninstallingWhileObservedKeepsTheIsaUntilTheObservationEnds`
   - `observationRedirectionIsAvailableOnThisSystem`：守卫测试，在当前系统上断言 `KeyValueObservationLayout.current != nil`，系统升级后布局一变就变红。
5. **文档与全平台构建** —— 第 10、11、13、14 行 ✅ 已完成
   - 使用指南、`CLAUDE.md`、文档注释与本提案一致。
   - 干净构建无新警告；`ObjCRuntimeToolboxTests` 全部通过；按 `Documentations/Specs/2026-08-06-dynamic-invocation-design.md` 里的循环构建所有声明的平台。

**收尾时必须判断两件事**（判断结果写进决策日志）：

- **配套专题文章**：计划写使用指南（先后顺序、返回值与配平、卸下后仍生效的窗口都是签名看不出的契约）；实现说明的内容（私有布局、锁顺序）写在 `CLAUDE.md` 与源码注释里，落地时再判断是否单独成文。
- **新术语**：「孤儿动态子类」（无人持有、仍留在对象类链上的动态子类）落地时判断是否登记进术语表。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-30 | Created as Draft | 用户问 `DynamicSubclass` 能否与 KVO 共存；对照 AppKitPlus 读代码推出两类崩溃，复现测试全部变红，用户要求写修复提案 |
| 2026-11-30 | 走轻量档 | 修的是已复现的崩溃，公开 API 只加返回值；依赖 Foundation 私有实现，不属于显而易见的 bug 修复，所以写提案 |
| 2026-11-30 | 移除观察照搬 AppKitPlus 的改交方案，「被观察就不装」只作退路 | 用户选定；后者会让 hook 在 AppKit 大量被观察的视图上装不上 |
| 2026-11-30 | 卸下时 KVO 仍叠着，覆写照常生效到观察结束，结束时还原 isa | 用户选定；立刻失效要改宏展开、每次调用加锁，且无法转发原始类没有的方法 |
| 2026-11-30 | `install(on:)` / `retain` 改为返回 `Bool`，拒装不再断言 | 用户选定；调用方需要知道拒装以便稍后重试 |
| 2026-11-30 | 用户批准，开始实现 | 实现放在 `feature/dynamic-subclass-key-value-observing`，worktree 为 `.worktrees/FrameworkToolbox-DynamicSubclassKeyValueObserving` |
| 2026-11-30 | 第 1 步完成：复现测试入库（4 条全红），两项实测记入前期调研 | 私有布局本机全部可用；KVO 叠在 hook 之上时 `-class` 报出动态子类 |
| 2026-11-30 | KVO 叠在 hook 之上时 `-class` 报出动态子类，列为非目标与已知限制 | 报出它的是 Foundation 装在 KVO 子类上的 `-class`，本库改不到；`type(of:)` 与 `isKind(of:)` 不受影响，不改变方案方向 |
| 2026-11-30 | 收养孤儿改为先于 `NSKVONotifying_` 判断，KVO 子类叠在孤儿上面时也收养 | 偏离原方案的判断顺序。孤儿就在类链上，收养只建记录、不动 isa，对 KVO 毫无影响；按原顺序，KVO 还在时卸下再装会被拒，直到观察结束 |
| 2026-11-30 | `installingADifferentHookOnAnOrphanIsRefused` 挪到第 4 步，另加 `reinstallingOnAnOrphanLeftByAManualObservationAdoptsIt` | isa 就是孤儿本身（没有 KVO 子类在上面）的状态要靠第 4 步「被观察时卸下不还原 isa」才造得出来；KVO 子类在上面时别的 hook 会先被 KVO 判断拒掉，测不到这条分支 |
| 2026-11-30 | 第 3 步完成 | 复现 1、2 转绿；`originalClass(of:)` 沿类链越过孤儿，`retain` 收养同一子类的孤儿、拒绝别的子类的孤儿 |
| 2026-11-30 | context 槽位由 `-_removeObserver:forProperty:` 覆写一进入就取走 | 补充详细设计：Swift 没有 `@finally`，Foundation 抛出异常时 `defer` 不执行，取走能避免过期的 context 留在槽位里 |
| 2026-11-30 | 记下已知限制：Foundation 拒绝移除时的异常会穿过覆写的 Swift 帧 | `ObjCRuntimeToolbox` 只能是纯 Swift（不得依赖运行时 target），没法像 AppKitPlus 那样用 Objective-C 的 `@try` 包住；异常照常上传，帧内引用泄漏，未测试 |
| 2026-11-30 | 第 4 步完成 | 复现 3、4 转绿，新增 7 条行为测试与守卫测试；模块 98 条 Swift Testing 测试与 XCTest 全部通过，相关测试连跑三轮稳定 |
| 2026-11-30 | 第 5 步完成 | 使用指南 `Documentations/DynamicSubclassKeyValueObserving.md`、`CLAUDE.md` 一条 Key Pattern、`DynamicSubclass` 与宏声明的文档注释。最终验证用预编译 swift-syntax 的 workspace、全新构建目录：13 个测试 target 共 933 条测试全部通过，12 个 Client 编过，新增代码没有警告（出现的警告都是原有的）；`ObjCRuntimeToolbox` 在 macOS、Mac Catalyst、iOS、tvOS、watchOS、visionOS 六个平台都编过 |
| 2026-11-30 | 文档判断：写使用指南，不单独写实现说明，不建术语表 | 调用方契约（先后顺序、返回值与配平、卸下后仍生效的窗口、退路）签名看不出，写成使用指南；维护者要知道的（私有布局、锁顺序、context 槽位、守卫测试）已写进 `CLAUDE.md` 与源码注释，不再另起一份。「孤儿」在指南、`CLAUDE.md` 与源码里就地定义；项目没有术语表，不为一个词新建 |
| 2026-11-30 | 实现完成，待用户看过后收尾 | 状态保持 In Progress，编号留给正式收尾 |
| 2026-11-30 | 落地：编号 0020，状态改 Implemented | 用户看过后要求收尾。相对方案的偏离已在上面逐条记录（收养孤儿的判断顺序、一条测试挪到第 4 步、context 槽位由移除原语的覆写取走）；没有未做的项。验证沿用第 5 步在最终代码上的那次（之后只改了提案与索引）。文档判断不变：使用指南已写，不另写实现说明，不建术语表 |
