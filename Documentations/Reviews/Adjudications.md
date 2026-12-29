# 已裁决清单

代码审查与代码库体检中判定为「不修」或「误报」的发现，连同理由留在这里。每次审查、体检开始前先对照它：理由仍成立的条目直接跳过，新证据推翻了理由的，更新本条并重新裁决。已修的发现不登记在这里，它们的复现测试留在测试套件里。

| 发现 | 位置 | 裁决 | 理由 | 重新判断的条件 | 裁决日期 | 出处 |
|------|------|------|------|---------------|---------|------|
| `messages(of:for:bufferSize:)` 传 0 或负数时，第一条消息到达即在空缓冲上 `removeFirst()` 崩溃 | `Sources/FoundationToolbox/NotificationCenterBackport/AsyncMessage+AsyncSequence.swift:191` | 不修 | 调用方传了没有意义的参数；swift-foundation 上游与 Foundation 26 原生实现行为相同，保持一致便于将来迁回原生 API | 上游改为校验或钳位；或出现真实使用方需要传 0 的情形 | 2026-12-04 | [体检 2026-12-04 第 15 条](CodebaseAudits/CodebaseAudit20261204.md) |
| 运行时 proxy 以 `ObjectIdentifier(hostClass)` 永久缓存签名校验结果，类被 `objc_disposeClassPair` 销毁、新类复用同一地址时会命中旧结果 | `Sources/ObjCRuntimeToolbox/RuntimeClassProxySupport.swift:102-104, 183-206` | 不修 | 需要第三方销毁并重建运行时类、且地址恰好复用，现实中几乎不会发生；`ObjCRuntimeToolbox` 自身从不销毁类 | 出现会销毁运行时类的使用方 | 2026-12-04 | [体检 2026-12-04 第 21 条](CodebaseAudits/CodebaseAudit20261204.md) |
| `MainBarrier` 在后台线程 `DispatchQueue.main.sync`，主线程同步等待该后台线程时死锁 | `Sources/FoundationToolbox/Barrier.swift:24-28` | 不修 | 同步切到主线程的包装固有的契约代价，正是这个类型的用途 | 该类型被用在会让主线程同步等待后台的场景里 | 2026-12-04 | [体检 2026-12-04 第 22 条](CodebaseAudits/CodebaseAudit20261204.md) |
| `KeyValueObservable.value(for:)` 的路径上，中间对象被换掉却没发 KVO 通知时，释放包装会因 Foundation 抛异常而终止进程 | `Sources/FoundationToolbox/KeyValueObserving/KeyValueObservable.swift` · `value(for:)` | 不修 | 异常由 Foundation 抛出，Swift 接不住，也无法提前分辨哪些属性不发通知；直接用 `observe(_:)` 观察同一条路径同样会崩。已写进文档注释与使用指南，并由 `replacingAnObjectAlongAKeyPathWithoutANotificationStopsTheProcess` 固定 | Foundation 改为不抛异常（那条测试会变红）；或本库有了能接住 Objective-C 异常的手段 | 2026-12-29 | `key-value-observable` 提案的自审 |
