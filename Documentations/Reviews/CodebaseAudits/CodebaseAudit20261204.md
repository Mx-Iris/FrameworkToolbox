# 代码库体检 2026-12-04

- **分支与提交**: `main` @ `cf6acc4`（工作树干净）
- **范围**: 首次体检。改动集（自 `58b791d` 起的近 30 天，71 个文件，源码新增约 3,700 行）；轮转深审 FoundationToolbox、CoreFoundationToolbox、ObjCRuntimeToolbox、DyldToolbox、PointerAuthenticationSupport、OSToolbox（约 15,900 行）；全仓机械扫描
- **降级**: 项目没有 swiftlint 配置，没跑 lint；本机没装 `jscpd` / `pmd`，重复全靠人工判断；子 agent 预算用满，补漏一轮由主线程做（重读 UserDefault、Keychain、KVO 移除覆写与 `Mutex`），没有补到新问题
- **对照已裁决清单**: 项目还没有已裁决清单。文档里已写明的契约跳过 3 条候选：`MainActorMessage` 假定在主线程投递（`NotificationCenterBackport.md` 第 1 条契约）、`install(on:)` 被拒时不再断言、只有返回 `true` 的安装才配平 `uninstall`（`DynamicSubclassKeyValueObserving.md`）。另有 1 条有界泄漏（async 观察者的 block 持有 center）未达门槛，没有列入

## 总评

首次体检，深审覆盖约一半源码。问题集中在两类：一是 2026-05 从 SwiftCF 移植来、没人用过的 CoreFoundation 包装（3 条确认的 bug 都是复制粘贴级错误）；二是持久化层的错误处理——Codable 编码失败会用空 Data 覆盖旧值，`@Keychain` 写失败调用方无从得知，这两条直接丢数据，最该先修。近 30 天的改动（UserDefaults 作用域、KVO 共存）整体扎实，但各留下一条新缝（第 9、14 条）以及一组待确认的竞态（第 16 条）。结构上，`UserDefaultStorage` 的补丁层和 `@Loggable` / `@Signpostable` 两套平行实现是后续 bug 的主要来源。

## 严重 bug

### 1. Codable 值编码失败时，用空 Data 覆盖原有的持久值

- **位置**: `Sources/FoundationToolbox/Storage/PlistStorable.swift:63`、`Sources/FoundationToolbox/Storage/DataStorable.swift:55`
- **判定**: CONFIRMED
- **失败场景**: `PlistCodableStorable` / `DataCodableStorable` 的值里含 `Double.nan` 或 `.infinity`（`JSONEncoder` 默认策略是 `.throw`）→ `try?` 吞掉错误、回退成 `Data()` → 写进 UserDefaults 或 Keychain，覆盖原值。缓存已先更新（`UserDefaultStorage.swift:148`），本次会话看不出来；下次启动解码失败，回退默认值。
- **能复现吗**: 能。单元测试里给 `@UserDefault` 一个含 `Double` 的 Codable 值、写入 `.nan`，再用新的 storage 读回即可。
- **新的还是旧的**: 引入于 `041bb91`（2026-06-29，introduce shared Storage codec layer）；早已存在，在 `main` 上。
- **值不值得修**: 修。任何 Codable 设置值都可能踩到（例如算出来的比例是 NaN），后果是静默丢数据。修法：编码失败时不写、报告错误、保留旧值，编码入口改成可失败。
- **以前修过吗**: 没有。
- **同类实例**: 无，全仓 `?? Data()` 只有这两处。

### 2. `@Keychain` 写入失败被静默吞掉

- **位置**: `Sources/FoundationToolbox/Keychain/KeychainStorage.swift:127-129, 162`；`Sources/FoundationToolboxMacros/KeychainMacro.swift:72`
- **判定**: CONFIRMED
- **失败场景**: 设备锁定时在后台写（默认 `accessible: .whenUnlocked`，得到 `errSecInteractionNotAllowed`），或缺钥匙串 entitlement 而 `synchronizable` 默认为 `true`（-34018）→ 失败只 `print`；宏生成的存储是 `private`，调用方设不了 `errorHandler`，`set` 也不抛错 → 属性照旧返回旧值，用户以为已经保存。
- **能复现吗**: 能。用测试替身后端（`KeychainBackend`）返回 `.failure` 即可看到静默；真机触发要锁屏后台写。
- **新的还是旧的**: 引入于 `d8673a6`（2026-06-24，add @Keychain macro）；早已存在。
- **值不值得修**: 修。token、凭据写丢就是丢数据。修法：宏给调用方一个拿到错误的入口（`$name` 投影上暴露错误，或宏参数 `errorHandler:`），默认的 `print` 换成 `#log(.error, …)`——顺带消掉库源码里的 `print` 规则违规。
- **以前修过吗**: 没有。`Documentations/StorageLayer.md:165` 把「默认 print」写成了既定行为，修时同步改文档。
- **同类实例**: `UserDefaultStorage.swift:255` 同样以 `print` 兜底，但 UserDefaults 写入本身不报错，那里吞的只是解码错误（未复核）。

### 3. `CFAttributedString.attribute(at:name:)` 在属性不存在时崩溃

- **位置**: `Sources/CoreFoundationToolbox/CFTypeExt/CFAttributedString.swift:54`
- **判定**: CONFIRMED
- **失败场景**: 查询某位置上没有设置的属性（这个 API 最常见的用法）→ `CFAttributedStringGetAttribute` 返回 NULL → 强解包崩溃。同文件 `attributes(at:)` 用了 `?? [:]` 兜底，这里没有。
- **能复现吗**: 能，对没有属性的字符串调用一次即可。
- **新的还是旧的**: 引入于 `b253837`（2026-05-27，从 SwiftCF 移植）；早已存在。
- **值不值得修**: 修。返回值改成可选（源码层面的破坏性改动，要评估使用方；仓库内没有调用）。
- **以前修过吗**: 没有。
- **同类实例**: `Sources/CoreFoundationToolbox/CFTypeExt/CFArray.swift:60` 的 `CFArrayGetValueAtIndex(base, index)!`（未复核；NSArray 不存 NULL，越界本来就由 CF 断言，风险低）。

### 4. `@RuntimeClassHook` 替换的是父类的方法

- **位置**: `Sources/ObjCRuntimeToolbox/RuntimeMethodHook.swift:254-256, 334-336`
- **判定**: CONFIRMED
- **失败场景**: `@RuntimeClassHook("NSButton")` 去 hook 一个只在 `NSView` 上实现的方法 → `class_getInstanceMethod` 返回 `NSView` 的 `Method` → `method_setImplementation` 改掉 `NSView` 的实现，所有 `NSView` 子类都走替换；替换体按 `NSButton` 处理 `self` 时，其他子类的实例一进来就崩或出错。防重按类名记，之后再 hook `NSView` 会链式叠上去。
- **能复现吗**: 能。测试里给子类 hook 一个继承来的方法，再在父类实例上调用，即可看到被替换。
- **新的还是旧的**: 引入于 `8138ea5`（2026-08-06，add @RuntimeClassHook and @RuntimeClassProxy）；早已存在。
- **值不值得修**: 修。「hook 子类、方法实现在父类」是 swizzling 最常见的情形之一。标准修法：先用 `class_addMethod` 给目标类加一个转调父类实现的方法，再替换；或在运行时拒绝继承来的方法并报错。
- **以前修过吗**: 没有。`DynamicSubclass` 那条路径用 `class_addMethod`，没有这个问题。
- **同类实例**: 无，全仓 `method_setImplementation` 只有这一处。

### 5. `messages(of:for:)` 的异步序列在已取消的任务里永远挂起

- **位置**: `Sources/FoundationToolbox/NotificationCenterBackport/AsyncMessage+AsyncSequence.swift:205-218`
- **判定**: CONFIRMED
- **失败场景**: 任务进入 `for await` 时已经被取消 → `withTaskCancellationHandler` 先执行 `onCancel` 里的 `teardown()`，再在 operation 里追加 continuation → 没人 resume，`next()` 永不返回，任务和它持有的一切都泄漏；取消之后再调一次 `next()` 也一样。`:107` 的注释说此后 `next()` 返回 `nil`，与实际不符。
- **能复现吗**: 能。先取消一个 `Task`，再在里面 `for await` 一个 `messages(of:)` 序列，加超时判定。
- **新的还是旧的**: 引入于 `ac16df5`（2026-10-03，back-deploy typed notification messages）；与 swift-foundation 上游逐字相同。
- **值不值得修**: 修（建议）。SwiftUI `.task` 这类很快就被取消的任务里就能踩到，后果是卡死和泄漏。修法：teardown 后置一个终止标志，`next()` 见到标志直接返回 `nil`。这会成为一条新的「偏离上游」，要记进 `draft-notification-center-backport` 提案的偏离清单；也可以顺手给 swift-foundation 报 issue。
- **以前修过吗**: 没有。

### 6. `@Lock` / `@RecursiveLock` / `@ConcurrentBarrier` 的复合赋值会丢更新

- **位置**: `Sources/FoundationToolbox/Lock.swift:9-19, 55`；`Sources/FoundationToolbox/Barrier.swift:67-75`
- **判定**: CONFIRMED
- **失败场景**: 多线程执行 `count += 1` 或 `array.append(x)` → get 与 set 各自加锁，读改写不在同一个临界区 → 丢更新。这几个 property wrapper 都标了 `@unchecked Sendable`，对外看起来是线程安全的。
- **能复现吗**: 能。`DispatchQueue.concurrentPerform` 跑 1 万次 `+= 1`，结果小于 1 万。
- **新的还是旧的**: `Lock` 引入于 `b289219`（2024-03-06）；`ConcurrentBarrier` 引入于 `f49d46e`（2025-10-21）；早已存在。
- **值不值得修**: 修。给 wrapper 加 `_modify`，或把它们标成 deprecated、引导到 `@Mutex`。
- **以前修过吗**: `@Mutex` 宏在 `bfd7aca`（2026-04-04）加过 `_modify` 解决同一问题，这几个 property wrapper 没跟上。
- **同类实例**: 已列全，全仓 `@propertyWrapper` 只有这 4 个。

### 7. 在 `ConcurrentBarrier` 的回调里再访问它会崩溃或死锁

- **位置**: `Sources/FoundationToolbox/Barrier.swift:83, 87-106`
- **判定**: CONFIRMED
- **失败场景**: `mutate {}` 与 `set(_:completion:)` 的回调在本队列的 barrier 块里执行；回调里再调 `get()` 或 `mutateAndReturn` → 对当前线程已占有的队列 `sync` → libdispatch 报 `dispatch_sync called on queue already owned by current thread` 崩溃，检测不到时死锁。
- **能复现吗**: 能，`barrier.set(1) { _ = barrier.get() }`。
- **新的还是旧的**: 引入于 `f49d46e`（2025-10-21）；早已存在。
- **值不值得修**: 修（成本低）：completion 改到 barrier 块之外调用，或在文档注释写明回调内不得重入。
- **以前修过吗**: 没有。

### 8. `DyldDynamicInterpose.revertAll()` 在镜像卸载后崩溃

- **位置**: `Sources/DyldToolbox/DyldInterpose/DyldDynamicInterpose.swift:145, 164`
- **判定**: CONFIRMED
- **失败场景**: `applyAll()`（默认作用于所有镜像）改写了某个纯 C 插件的槽 → 插件被 `dlclose` → `revertAll()` 解引用已取消映射的地址 → `EXC_BAD_ACCESS`；地址若被新镜像复用，则写坏别人的内存。
- **能复现吗**: 能。`dlopen` 一个调用 `puts` 的纯 C dylib → `applyAll()` → `dlclose` → `revertAll()`。dyld 只钉住含 Swift/ObjC、TLV 或 DOF 的镜像（`MachOAnalyzer::neverUnload`），纯 C 镜像可以卸载。
- **新的还是旧的**: 引入于 `f83a7dd`（2026-08-06，add @DyldDynamicInterpose）；早已存在。
- **值不值得修**: 修（低优先）。触发要求卸载纯 C 镜像，罕见，但后果是崩溃或写坏内存。修法：在 `_dyld_register_func_for_remove_image` 回调里丢掉该镜像的记录，或 revert 前用 `dladdr` 确认地址仍属于记录时的镜像。
- **以前修过吗**: 没有。

### 9. 同 key 的两个 `@UserDefault` 存储里，回调中写回会让缓存与持久值永久分叉

- **位置**: `Sources/FoundationToolbox/UserDefault/UserDefaultStorage.swift:146-156, 203`
- **判定**: CONFIRMED
- **失败场景**: S1.set(a) 写入时同步通知同 key 的 S2，S2 的订阅者在回调里写回 b（例如钳位校验）；发给 S1 的那次通知因 `pendingLocalWrites > 0` 被跳过，最终 S1 的 `cachedValue` 是 a、`lastSeenObject` 是 b → 此后 S1 的 `get()` 一直返回 a，持久化的却是 b，去重比较也不会再触发刷新。
- **能复现吗**: 能。两个 storage 用同一个 key，在 S2 的 publisher 订阅里调 `S2.set(b)`，再读 S1。
- **新的还是旧的**: 引入于 `46754c2`（2026-11-29，stop storages on one suite deadlocking and republishing）；近 30 天新出现，在 `main` 上。
- **值不值得修**: 修。修法：`set` 结束时以 store 里的现值为准刷新缓存，让 `cachedValue` 与 `lastSeenObject` 同源。根因见「代码异味」第 1 条。
- **以前修过吗**: 引入它的那次提交本身是在修同 suite 的死锁与重复发布，这条缝是修的时候带进来的。

### 10. `KeychainStorage` 的缓存在多个实例之间不同步

- **位置**: `Sources/FoundationToolbox/Keychain/KeychainStorage.swift:73`
- **判定**: CONFIRMED
- **失败场景**: 同一 key/service 的 `@Keychain` 出现在两个对象实例或两处声明上 → B 加载过缓存后再也看不到 A 的写入，直到进程重启。
- **能复现吗**: 能，两个 `KeychainStorage` 共用一个测试后端即可。
- **新的还是旧的**: 引入于 `d8673a6`（2026-06-24）；早已存在。文件头 `:21-22` 把「缓存到进程重启」写成了语义。
- **值不值得修**: 修（建议与 UserDefault 侧对齐）。`UserDefaultStorage` 为同一个问题做了按 suite 共享（`UserDefaultStores`），Keychain 侧没跟上。修法：按 (service, account) 共享缓存与 subject。
- **以前修过吗**: UserDefault 侧在 `46754c2` 修过同类问题，Keychain 侧没有。

### 11. `CFDictionary.contains(key:)` 查的是值

- **位置**: `Sources/CoreFoundationToolbox/CFTypeExt/CFDictionary.swift:50`
- **判定**: CONFIRMED
- **失败场景**: `{"a": 1}` 上 `contains(key: "a")` 返回 `false`；某个值恰好等于传入的 key 时误报 `true`。代码调用的是 `CFDictionaryContainsValue`，与下面的 `contains(value:)` 一字不差。
- **能复现吗**: 能，一行断言。
- **新的还是旧的**: 引入于 `b253837`（2026-05-27，从 SwiftCF 移植）；早已存在。
- **值不值得修**: 修，改为 `CFDictionaryContainsKey`，一行。
- **以前修过吗**: 没有。
- **同类实例**: `Sources/CoreFoundationToolbox/CFTypeExt/CFRunLoop.swift:84, 99, 114` 三个 `contains(…)` 没写返回类型，`CFRunLoopContains…` 的结果被丢掉，调用方拿不到答案（未复核；编译期就会发现，不会静默出错）。

### 12. `cfCast` 把任意 `NSNumber` 当成 `CFBoolean`

- **位置**: `Sources/CoreFoundationToolbox/Cast/CFCast.swift:22-23`
- **判定**: CONFIRMED
- **失败场景**: `cfCast(NSNumber(value: 42), to: CFBoolean.self)` 与 `CFBoolean.box.cast` 返回非 nil——toll-free 重载只检查 `as? NSNumber`，再 `as! Target`，而 Swift 运行时转成 CF 类型时不比对 CFTypeID（Swift 运行时 `SwiftObject.mm` 里的 FIXME）。用它区分布尔与数字的调用方得到错误结果。
- **能复现吗**: 能，一行断言。
- **新的还是旧的**: 引入于 `b253837`（2026-05-27）；早已存在。
- **值不值得修**: 修，toll-free 重载里再比一次 `CFGetTypeID`。
- **以前修过吗**: 没有。
- **同类实例**: 无。只有 `CFBoolean` 与 `CFNumber` 共用 `NSNumber`（`_CFTollFreeBridgeable.swift:34, 106`），其余 toll-free 类型一一对应。

### 13. 泛型类型同时挂 `@Loggable` 与 `@Signpostable` 时，旧系统上日志与 signpost 串 category

- **位置**: `Sources/OSToolbox/LoggableMacroSupport.swift:60-74`、`Sources/OSToolbox/SignpostableMacroSupport.swift:67-73, 93-102`
- **判定**: CONFIRMED
- **失败场景**: 泛型类型或协议上 `@Loggable(category: "Network")` 加 `@Signpostable(category: .pointsOfInterest)`：两者的 `OSLog` 句柄共用一份只按元类型做键的缓存，谁先取，谁的 category 就定死。macOS 11 / iOS 14 以下 `#log` 走 `_osLog`，macOS 12 / iOS 15 以下 `#signpost` 走 `_signpostLog`，后取的一方落进错误的 category；若先取的是 `.dynamicTracing`，日志在不录制时整类看不见。
- **能复现吗**: 能，单元测试里直接调两个 `_shared…(for:)` 比较返回的句柄，不依赖旧系统。
- **新的还是旧的**: 引入于 `390c833`（2026-08-17，add @Signpostable）；早已存在。
- **值不值得修**: 修（成本低）：缓存键加上 subsystem 与 category，或两个宏各用一份缓存。只影响最低部署目标附近的旧系统分支，以及手写读 `_osLog` 的代码。
- **以前修过吗**: 没有。
- **同类实例**: `_sharedSignposter(for:)`（`SignpostableMacroSupport.swift:93`）同样按元类型做键，随本条一起修。

### 14. 动态子类的基线覆写静默吞掉用户对 KVO 移除方法的覆写

- **位置**: `Sources/ObjCRuntimeToolbox/DynamicSubclass.swift:796-800, 1178`；`Sources/ObjCRuntimeToolboxMacros/DynamicSubclassHookMacro.swift:245-249`
- **判定**: CONFIRMED
- **失败场景**: `@DynamicSubclassOverride` 覆写 `removeObserver(_:forKeyPath:context:)` 或 `_removeObserver:forProperty:` → 能编译；运行时基线覆写已经占了这两个 selector，`class_addMethod` 返回 false，用户实现被丢弃，没有日志也没有断言。
- **能复现吗**: 能。写一个覆写该 selector 的 hook，装上后移除观察，看覆写有没有执行。
- **新的还是旧的**: 引入于 `41eb0e4`（2026-11-30）；近 30 天新出现，在 `main` 上。
- **值不值得修**: 修（成本低）：把这两个 selector 加进宏的保留名单，在编译期报错，与 `class`、`respondsToSelector:` 的处理一致。
- **以前修过吗**: 宏的保留名单建于 `208423d`（2026-06-26），这次新增基线覆写时没同步。

### 15. `messages(of:for:bufferSize:)` 传 0 或负数会崩溃（建议不修）

- **位置**: `Sources/FoundationToolbox/NotificationCenterBackport/AsyncMessage+AsyncSequence.swift:191`
- **判定**: CONFIRMED
- **失败场景**: `bufferSize: 0` → 第一条消息到达时在空缓冲上 `removeFirst()` → precondition 崩溃。
- **能复现吗**: 能。
- **新的还是旧的**: 引入于 `ac16df5`（2026-10-03）；与上游一致。
- **值不值得修**: 不修（建议）。属于调用方传了没有意义的参数，Foundation 26 原生实现行为相同，保持一致便于将来迁回；可在文档注明 `bufferSize` 须不小于 1。
- **以前修过吗**: 没有。

## 待确认（PLAUSIBLE，后果是崩溃或安全问题）

### 16. `DynamicSubclass.release` 跨锁边界的两处竞态

- **位置**: `Sources/ObjCRuntimeToolbox/DynamicSubclass.swift:592, 611`；`:614-622` 与 `:555`
- **判定**: PLAUSIBLE
- **失败场景**: (a) `release` 在取锁之前读 `observationInfo`、取锁之后才用：其间另一线程移除最后一个观察 → 留下再无人还原的孤儿子类；或其间另一线程对手动通知的 key（如 `NSView.hidden`）加观察 → isa 被还原后这个观察移除不掉 → `NSRangeException` 崩溃。(b) `release` 解锁后才在锁外清除哨兵关联对象：与同一对象上并发的 `retain` 交错时，清掉的是新哨兵，新表项随之被删 → Debug 下断言崩溃，Release 下 hook 永远卸不掉。`:618-621` 的注释说哨兵 deinit 对新表项无影响，这个说法不成立。
- **能复现吗**: 还缺证据：要两个线程交替 `release` 与 `retain` / `addObserver` 的循环 exit test。
- **新的还是旧的**: (a) 引入于 `41eb0e4`（2026-11-30），近 30 天新出现；(b) 引入于 `d9d6d03`（2026-06-26），早已存在。
- **值不值得修**: 待确认。多线程同时装卸同一对象的 hook 不常见，但 (a) 的后果正是提案 0020 要消除的那种崩溃。修法方向：观察状态改在 Foundation 注册锁下判定，哨兵清除挪进锁内并按代数校验。
- **以前修过吗**: `208423d`（2026-06-26）加过代数校验，没有覆盖 (b) 这种交错。

### 17. `RuntimeMethodHook` 并发安装同一批 hook 会链式替换

- **位置**: `Sources/ObjCRuntimeToolbox/RuntimeMethodHook.swift:250-265, 323`
- **判定**: PLAUSIBLE
- **失败场景**: 两个线程同时 `install()` 同一个容器，都通过 `isInstalled` 检查 → 后一个记下的「原实现」是前一个的替换 → 调原实现时重入或无限递归。
- **能复现吗**: 还缺证据：两线程同时 install 的循环测试。
- **新的还是旧的**: 引入于 `8138ea5`（2026-08-06）；早已存在。
- **值不值得修**: 修（成本低）：检查、取原实现、替换、标记放进同一把锁。可与第 4 条一起改。
- **以前修过吗**: 没有。

### 18. `DynamicObject` 传 `nil` 实参依赖未定义的内存内容

- **位置**: `Sources/ObjCRuntimeToolbox/DynamicInvocation/RuntimeInvocation.swift:138-140`；`DynamicObject.swift:292`
- **判定**: PLAUSIBLE
- **失败场景**: `obj.delegate = nil` 或 `obj.foo(nil)` 时，传给 `NSInvocation` 的是 `Optional<Any>.none` 存储的地址；Swift 不保证它的首字是 0 → NSInvocation 读到残留指针并在 `retainArguments` 时 retain → 崩溃。现有测试说明常见路径目前碰巧是 0；危险路径是变量先装过一个 `DynamicObject` 再被赋成 nil。
- **能复现吗**: 还缺证据：在 Debug 与 Release 下 dump 这条路径上该变量的字节。
- **新的还是旧的**: 引入于 `e5723f8`（2026-08-07）；早已存在。
- **值不值得修**: 修（成本低）：nil 实参显式传一个置零的指针大小缓冲。
- **以前修过吗**: 没有。

### 19. `DyldDynamicInterpose` 并发 apply / revert 的页保护竞态

- **位置**: `Sources/DyldToolbox/DyldInterpose/DyldDynamicInterpose.swift:265-273`；`MachOImageScanner.swift:147-151`
- **判定**: PLAUSIBLE
- **失败场景**: 两次 `apply`，或 `apply` 与 `revertAll` 并发作用于同一页：B 把页改回只读时 A 还在写 → `EXC_BAD_ACCESS`。类型注释的「Concurrency」一节读起来像是并发安全的。
- **能复现吗**: 还缺证据：两线程循环 apply / revert 同一镜像。
- **新的还是旧的**: 引入于 `f83a7dd`（2026-08-06）；早已存在。
- **值不值得修**: 修（成本低）：写槽也放进记账那把锁。
- **以前修过吗**: 没有。

### 20. 共享缓存镜像的 `__DATA_CONST` 在恢复保护后可能变成可写

- **位置**: `Sources/DyldToolbox/DyldInterpose/MachOImageScanner.swift:84-88`
- **判定**: PLAUSIBLE（范围比最初的说法窄：非共享缓存镜像不成立，那里恢复 `initprot` 与 dyld 留下的状态一致）
- **失败场景**: 共享缓存里的镜像靠缓存映射成只读；若它的 load command 不带 `SG_READ_ONLY`，恢复时按 `initprot` 设成 RW → 该段 GOT 此后一直可写，只读加固失效。
- **能复现吗**: 还缺证据：在进程里读一个缓存 dylib 的 `__DATA_CONST` 段的 `flags` 与 `initprot`。
- **新的还是旧的**: 引入于 `f83a7dd`（2026-08-06）；早已存在。
- **值不值得修**: 待确认，成立就修：改写前用 `mach_vm_region` 记下真实保护，恢复时用它。
- **以前修过吗**: 没有。

### 21. 运行时 proxy 按类地址永久缓存校验结果（建议不修）

- **位置**: `Sources/ObjCRuntimeToolbox/RuntimeClassProxySupport.swift:102-104, 183-206`
- **判定**: PLAUSIBLE
- **失败场景**: 某个组件用 `objc_disposeClassPair` 销毁一个运行时类，新类复用了同一地址 → 命中旧的校验结果 → 按没校验过的签名调 IMP → 内存损坏。
- **新的还是旧的**: 引入于 `ccdec22`（2026-11-09）；近 30 天新出现。
- **值不值得修**: 不修（建议）。需要第三方销毁并重建类、且地址恰好复用，现实中几乎不会发生；`ObjCRuntimeToolbox` 自己从不销毁类。

### 22. `MainBarrier` 在后台线程同步派发到主队列（建议不修）

- **位置**: `Sources/FoundationToolbox/Barrier.swift:24-28`
- **判定**: PLAUSIBLE
- **失败场景**: 主线程正同步等待某个后台线程（semaphore、`queue.sync`），那个线程恰好访问 `MainBarrier` 属性 → 死锁。
- **新的还是旧的**: 引入于 `f49d46e`（2025-10-21）；早已存在。
- **值不值得修**: 不修（建议）。这是所有「同步切到主线程」的包装固有的契约代价，也正是这个类型的用途；在文档注释写明即可。

## 规则

### 新增违规（近 30 天）

| 规则 | 位置 | 说明 |
|------|------|------|
| 标识符不缩写（全局指令「编码风格」：「`ID`、`info`、`temp` 不算，照旧拼全」） | `Sources/MacroToolbox/LockPropertyParser.swift:31`（类型名 `TypedPropertyInfo`）、`Sources/FoundationToolboxMacros/UserDefaultMacro.swift:25`（`let info`） | `8131224`（2026-11-29）引入，沿用了同文件老的 `LockPropertyInfo` 命名；只有命名代价 |

改动集新增行里另有 3 处 `print(`，都在客户端 target（`ObjCRuntimeToolboxClient/main.swift:95`、`ObjCRuntimeToolboxSoleImportClient/main.swift:36, 38`），是演示输出而不是日志，只计数。`fixItID` 是 swift-syntax 协议要求的名字，不算违规。

### 存量计数

首次体检，「上轮」一栏为空。只列计数不为 0 的规则与模块；检查式见账本。

| 规则 | 模块 | 本轮 | 上轮 | 变化 |
|------|------|------|------|------|
| R01 单字母泛型参数 | SwiftStdlibToolbox | 37 | — | — |
| R01 | FoundationToolbox / OSToolbox / CoreFoundationToolbox | 5 / 4 / 3 | — | — |
| R01 | 测试（DyldToolboxMacroTests 4、SwiftStdlibToolboxTests 1） | 5 | — | — |
| R02 缩写的局部 / 循环变量 | 测试（SwiftStdlibToolboxMacroTests 15、SwiftStdlibToolboxTests 15、其余 3） | 33 | — | — |
| R02 | FoundationToolboxMacros 4、SwiftStdlibToolboxClient 4、MacroToolbox 3、ObjCRuntimeToolbox 3、CoreFoundationToolbox 2、SwiftStdlibToolboxMacros 2 | 18 | — | — |
| R03 `print(` | 库源码（`KeychainStorage.swift:162`、`UserDefaultStorage.swift:255`） | 2 | — | — |
| R03 | 客户端 target | 87 | — | — |
| R03 | 测试（SwiftStdlibToolboxTests） | 16 | — | — |
| R04 手写 `Logger` / `OSSignposter` 构造 | OSToolbox 2、OSToolboxMacros 4（本身就是实现）、OSToolboxMacroTests 35、OSToolboxTests 1 | 42 | — | — |
| R12 `canImport` 守平台 | ObjCRuntimeToolbox（`DynamicObject+Unwrapping.swift:139, 149`，经复核守的符号在对应平台可用，不算违规） | 2 | — | — |
| R14 `ID` 缩写 | CoreFoundationToolbox（`typeID`，沿用 CF 命名）45、OSToolboxMacroTests 42、宏 target 与 MacroToolbox 合计 23（多为 swift-syntax 协议要求的 `diagnosticID` / `fixItID`）、OSToolboxTests 4、OSToolbox 1 | 115 | — | — |

R05–R11、R13 均为 0：代码与注释里没有中文；`Logger.disabled`、`OSSignposter(subsystem:)` 只出现在注释里；宏 target 没用 `SwiftStdlib` 可用性宏；`ObjCRuntimeToolbox` 没有 import 本包其他 target；OSToolbox 与 `OSToolboxNoFoundationClient` 没有 import Foundation；DynamicInvocation 的 `unsafeBitCast` 都在 `NSInvocationBridge.swift`；三个 SoleImport 客户端只 import 被测 product。

## 代码异味与层次

1. **`UserDefaultStorage` 在共享基础设施上层层叠特例**（`Sources/FoundationToolbox/UserDefault/UserDefaultStorage.swift:48-68, 146-157, 198-215`）
   - 问题与代价：每个 storage 各注册一个 suite 级通知观察者、各持一份缓存，再叠上 `lastSeenObject` 过滤别的 key、suite 写锁防死锁、`pendingLocalWrites` 认出自己的写。严重 bug 第 9 条就出在这几层状态的缝里；任何新写入路径都得记住先拿 suite 锁。
   - 更简单的形状：`UserDefaultStores` 的共享 store 独占一个观察者和按 key 的缓存，变化只分发给对应 key 的 storage，storage 变成薄视图。通知本身不说哪个 key 变了，按 key 比对旧值仍要保留，能去掉的是 N 个观察者和两把锁的顺序约定。
   - 四问：属实；`5c1ad0b`（2026-06-29）起，`46754c2`（2026-11-29）加深；提案 0019 没记录否决过这个形状；建议在修第 9 条时一起做。
2. **`ObjCRuntimeToolbox` 一个 target 里三种锁写法**（`DynamicSubclass.swift:1001, 1013-1019`、`RuntimeMethodHook.swift:378-389`、`RuntimeClassProxySupport.swift:176-180`）
   - 问题与代价：前两处把 `os_unfair_lock_s` 存在 `static var` 里、经 `withUnsafeMutablePointer` 取地址（语言没有正式承诺地址稳定），第三处用一次性分配的固定地址；`retain` 有 5 处提前返回各自手动解锁，再加一条拒绝分支漏一次 unlock 就是全进程死锁。
   - 更简单的形状：target 内一个 internal 锁类型（照 `RuntimeClassProxySupport` 的分配写法）加 `withLock { … }`，`retain` 返回一个决定枚举、日志放到锁外。
   - 四问：属实，目前都配平了，不是现存 bug；`208423d`（2026-06-26）与 `8138ea5`（2026-08-06）引入；不能用 `OSToolbox.Mutex` 是刻意的（target 不依赖 OSToolbox），但 target 内部统一不受这条限制。
3. **动态子类的类名前缀存了两份**（`DynamicSubclass.swift:1028` 硬编码 `"_ObjCRuntimeToolbox"` 再拼 `_`，`:1053` 另有 `dynamicSubclassNamePrefix = "_ObjCRuntimeToolbox_"`）
   - 代价较低：注释交叉引用了，孤儿测试在只改一处时会变红。更简单的形状：`composeDynamicClassName` 直接从 `dynamicSubclassNamePrefix` 派生。
   - 四问：`61e0b26`（2026-06-26）与 `36bdcbd`（2026-11-30）；顺手可改。
4. **`hasLoadedCache` 与 `cachedValue != nil` 是同一份状态**（`UserDefaultStorage.swift:53`、`KeychainStorage.swift:32`）
   - 所有赋值点都成对出现，`Value` 是 Optional 时也成立（外层多包一层）。代价很小，顺手删掉即可。
   - 四问：`5c1ad0b` / `d8673a6`（2026-06）。

**效率**

5. **`DynamicObject` 的日志参数每次都急切求值**（`Sources/ObjCRuntimeToolbox/DynamicInvocation/DynamicObject.swift:132, 204, 217`、`RuntimeInvocation.swift:113`）
   - 问题与代价：legacy `os_log` 的变参不是 autoclosure，每次包装、取属性、传参都先算一遍 `String(describing:)` / `debugDescription`，debug 日志关着也算。循环里经 `ObjC(x).items` 取大 `NSArray`，每层包装都完整生成一次 `-description`，耗时随集合大小线性增长。
   - 更简单的形状：先判断 `dynamicInvocationLog.isEnabled(type: .debug)` 再求值，或在 macOS 11+ 改用 `os.Logger` 插值（仍手写，不违反「不依赖 OSToolbox」）。
   - 四问：`f9d4f4c`（2026-09-01，解除对 OSToolbox 的运行时依赖时把日志改写成 legacy `os_log`）；可能是那次从惰性求值的 `#log` 改成了急切求值，未核实。

## 重复代码

1. **`@Keychain` 与 `@UserDefault` 的宏实现**：`Sources/FoundationToolboxMacros/KeychainMacro.swift:41-93` 对 `UserDefaultMacro.swift:56-108`（peer 主体约 50 行），以及两文件的 `accessLevelModifiers`（`:96-115` 对 `:111-130`，20 行逐字相同）。只差类型名和错误枚举，改一处要两边同步。合并到 FoundationToolboxMacros 内一个按存储类型名与宏名参数化的 helper，与已经抽出的 `StoragePublisherProjection` 同层。`d8673a6` / `5c1ad0b`（2026-06）。
2. **`@Loggable` 与 `@Signpostable` 两套平行实现**：`Sources/OSToolboxMacros/LoggableMacro.swift` 与 `SignpostableMacro.swift` 各 353 行，私有函数一一对应，剩下的重复在代码模板字符串里。`@Signpostable` 建立后的 3 次修改（`9315928`、`cf2d789`、`3172371`）都同时改了两边，严重 bug 第 13 条也是两边同在。把成员名与可用性做成参数，生成器并入 `DeclarationAttributeSupport.swift`。`390c833`（2026-08-17）。
3. **hook 容器校验**：`Sources/ObjCRuntimeToolboxMacros/RuntimeClassHookMacro.swift:90` 的 `validateRuntimeHookContainer` 与 `DynamicSubclassHookMacro.swift:109` 的 `validateHookContainer` 约 25 行几乎相同，只差诊断 ID 和文案。带上 macroName 参数，并入 `Diagnostics.swift`。`8138ea5` / `208423d`。
4. **基线覆写的安装**：`Sources/ObjCRuntimeToolbox/DynamicSubclass.swift:1127-1172` 三段手写「建 trampoline → `class_addMethod` → 失败则 `imp_removeBlock`」，与同文件 `addOverrides(on:_:)`（`:795-801`）等价；KVO 那组覆写已经是构造 `Override` 交给 `addOverrides` 的写法。改成同样的形状，行为不变。`d9d6d03`（2026-06-26）。
5. **「是否 Optional」的两份判断，判据不一致**：`Sources/ObjCRuntimeToolboxMacros/RuntimeClassProxyMacro.swift:851` 的 `isOptionalTypeSyntax` 按文本前缀认 `Optional<`，`Sources/MacroToolbox/LockPropertyParser.swift:161` 的 `isOptionalType` 按标识符认，都不看 `Swift.` 前缀和括号。可观察的后果：返回类型写成 `Swift.Optional<Int>` 或 `(Int?)` 的 proxy 要求会被误报「must be optional」。收进 `MacroToolbox/SyntaxSupport/TypeSyntax+Optional.swift`，补齐这两种写法。（另外两个改文本的函数一个剥一层、一个剥所有层，不是同一件事，不合并。）`8138ea5` / `245a3fc`。

## 死代码

1. **`MachOImageScanner.loadedImage(withMachHeader:)`**（`Sources/DyldToolbox/DyldInterpose/MachOImageScanner.swift:66`）：`internal static`，不是 `@objc`，全仓（含 `Tests/`、`Documentations/`）`rg 'loadedImage\(withMachHeader'` 只命中定义本身。自 `f83a7dd`（2026-08-06）首个提交起就没被调用过。
2. **`CFCast.swift` 里注释掉的代码**（`Sources/CoreFoundationToolbox/Cast/CFCast.swift:6-12`）：引用全仓不存在的 `_CFTollFreeBridgingNSType`、`_CFMutableType` 和作用域外的 `T`、`v`，取消注释也编不过，是从 SwiftCF 移植时留下的（`b253837`）。测试里对应的 `// FIXME: cast mutable bridgeable type` 指的是同一个没做完的功能，删代码时 FIXME 一并处理。

## 建议不修（用户确认后登记进已裁决清单）

| 发现 | 理由 | 重新判断的条件 |
|------|------|---------------|
| 第 15 条：`bufferSize` 传 0 或负数崩溃 | 调用方传了没有意义的参数；Foundation 26 原生实现行为相同，保持一致便于迁回 | Foundation 上游改为校验或钳位；或出现真实使用方传 0 的情形 |
| 第 21 条：proxy 按类地址永久缓存校验结果 | 需要第三方销毁并重建运行时类且地址复用，本库自身从不销毁类 | 出现会 `objc_disposeClassPair` 的使用方 |
| 第 22 条：`MainBarrier` 的 `main.sync` 死锁 | 同步切到主线程的包装固有的契约代价，正是该类型的用途 | 该类型被用在会让主线程等待后台的场景里 |

## 下一轮

- **轮转**：SwiftStdlibToolboxMacros（3,832）、ObjCRuntimeToolboxMacros（3,154）、SwiftStdlibToolbox（2,882）、OSToolboxMacros（1,944）、MacroToolbox（1,117）、FoundationToolboxMacros（805），约 13,700 行。本轮它们只有改动集里的文件被看过。
- **没覆盖到的**：DyldToolboxMacros、FrameworkToolbox、FrameworkToolboxMacros、客户端 target、测试 target。
- **本轮没复核、留到下轮的**：参数与属性名里的缩写（`DynamicSubclass.swift:1044` 的 `cls`、`OSToolbox/Mutex.swift:35, 46` 的 `_lockPtr` / `_valuePtr`）；`DefaultMainActorIsolationClient` 缺 17 个宏的用例（都是「新宏要加进去」这条规则写进来之前的宏，规则本身不要求补，是否补由用户决定）；宏展开里裸写 `Selector`、`NSSelectorFromString`、`os_log` 会被调用方同名声明遮蔽——机制成立，但项目规则只覆盖 async bridging 宏，要不要把规则推广到所有宏由用户决定。

## 处理结果（2026-12-04）

用户批准修复第 1–14 条，第 15、21、22 条按建议不修并登记进[已裁决清单](../Adjudications.md)，第 16–20 条先写复现测试、变红才修。
修复在分支 `fix/codebase-audit-20261204` 上。每条先写复现测试，看着它在修复前失败，修复后通过；测试永久保留。

| 条目 | 结果 | 复现测试（修复前失败的方式） |
|------|------|------------------------------|
| 1 | 已修 | `KeychainStorageTests.unencodableValueKeepsTheStoredItem`、`unencodableValueIsReported`；`UserDefaultStorageTests.unencodableValueKeepsTheStoredValue`、`unencodableValueIsReportedAndNotPublished`、`unencodableScopedValueKeepsTheStoredValue`（读回默认值、没有报错） |
| 2 | 已修 | `KeychainMacroTests.errorHandlerFollowsDefaultValue`、`errorHandlerFollowsDefaultValueWithInferredType`（宏不认 `errorHandler:`）；`FoundationToolboxClient` 加了编译期用例 |
| 3 | 已修 | `CoreFoundationWrapperRegressionTests.attributeLookupOfAbsentAttributeDoesNotCrash`（`SIGTRAP`） |
| 4 | 已修 | `RuntimeMethodHookTests.testHookOnAnInheritedMethodStaysOnTheHookedClass`（父类被一起替换） |
| 5 | 已修 | `NotificationCenterBackportDeviationTests.iterationStartedInACancelledTaskEnds`、`nextAfterCancellationReturnsNil`（10 秒超时） |
| 6 | 已修 | `LockPropertyWrapperTests` 的三条「一次只有一个线程在读改写」与 `concurrentBarrierKeepsEveryIncrement`（两个线程同时在改、更新丢失）。按次数数自增的写法对 `@Lock` 碰巧通过，改用在读改写中停留的写法才稳定变红 |
| 7 | 已修 | `LockPropertyWrapperTests.completionCanReadTheBarrier`（`SIGTRAP`，libdispatch 检出重入） |
| 8 | 已修 | `DyldDynamicInterposeRobustnessTests.revertingAfterImageUnloadSkipsIt`（`SIGSEGV`） |
| 9 | 已修 | `UserDefaultStorageTests.correctionMadeDuringAWriteIsNotLost`（写入方读到被改写前的值） |
| 10 | 已修 | `KeychainStorageTests.writeReachesAnotherStorageOnTheSameItem`、`writeIsPublishedByAnotherStorageOnTheSameItem` |
| 11 | 已修 | `CoreFoundationWrapperRegressionTests.dictionaryContainsPresentKey`、`dictionaryContainsKeyIgnoresValues`；同类的 `CFRunLoop.contains(…)` 补了返回值，`runLoopContainsAddedTimer` 在旧签名下编译不过 |
| 12 | 已修 | `numberIsNotCastToBoolean`；同类的 `Bundle` → `CFBundle`（并非 toll-free bridged）由 `bundleIsNotCastToCFBundle` 覆盖 |
| 13 | 已修 | `TypeKeyedHandleCacheTests.logAndSignpostHandlesOfOneTypeStayApart` |
| 14 | 已修 | `DynamicSubclassHookDiagnosticsTests.keyValueObservingRemovalSelectorIsRejected`（没有诊断；修复前自动录下的展开里，用户的覆写确实被注册） |
| 16 | 确认并修复 | 两半都复现：`observationAddedDuringUninstallStaysRemovable`（`NSRangeException`，第一版修复只在卸下后重读 `observationInfo`，仍会复现，最终改为覆写 `-addObserver:forKeyPath:options:context:` 计数）；`hookInstalledDuringUninstallCanBeUninstalled`（2,000 轮不复现，20,000 轮复现为断言崩溃） |
| 17 | 确认并修复 | `testConcurrentInstallationsOfOneHookInstallItOnce`（300 轮全部装了两次） |
| 18 | 确认并修复 | `DynamicObjectNilArgumentTests.nilArgumentWithLeftoverPayloadArrivesAsNil`（`SIGSEGV`；构造的是一个合法的 `nil`，载荷字节非零） |
| 19 | 确认并修复 | `DyldDynamicInterposeRobustnessTests.concurrentApplyAndRevertDoNotFault`（`SIGBUS`） |
| 20 | 确认并修复 | `sharedCacheSymbolPointerPageKeepsItsProtection`（共享缓存页恢复后变成可写） |
| 15、21、22 | 不修，已登记 | — |

**留下的窗口**：第 16 条的修复只覆盖经公开的 `-addObserver:forKeyPath:options:context:` 加的观察；Foundation 替调用方观察
途经对象的 key path 时不走这个方法，那条路径的窗口仍在，已写进 `DynamicSubclassKeyValueObserving.md`。第 6 条里
`@ConcurrentBarrier` 的 `wrappedValue` 写入从异步改为同步（用户选定的修法）。

**修复后验证**：本 worktree 专属构建目录清空后全量构建、跑全部测试，972 条通过（基线 933 条，新增 39 条），警告与基线相同
（7 条，均为既有代码）。`FoundationToolbox`、`ObjCRuntimeToolbox`、`CoreFoundationToolbox` 三个 product 在 iOS、tvOS、
watchOS、visionOS、Mac Catalyst 上各编一遍，除下面一处外都通过且无新警告。

**修复时顺带发现（已修）**：`CoreFoundationToolbox` 在 Mac Catalyst 上编不过，`main` 上同样如此。用户批准后已改为 `#if os(macOS)`，Catalyst 构建由失败转为通过；这类问题是编译期的，没有单元测试能覆盖，验证手段就是各平台构建。
`Sources/CoreFoundationToolbox/CFTypeExt/CFString.swift:101` 用 `#if canImport(Carbon)` 守 `import Carbon`，而 Catalyst
下 `canImport(Carbon)` 为真、Carbon 的头文件却解析失败（`HIShapeRef`、`CMProfileRef` 等未定义）——正是项目 `CLAUDE.md`
「`canImport(X)` is not a platform guard」那条规则说的情形，引入于 `b253837`（2026-05-27，从 SwiftCF 移植）。第 1 步的规则
检查式 R12 没把 `Carbon` 列进去，所以没扫到；下一轮应把 R12 的模块名单扩到 `Carbon`、`CoreServices`、`ApplicationServices`。
