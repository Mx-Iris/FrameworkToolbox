# `KeyValueObservable` —— 用法契约与陷阱

很多系统对象只支持 KVO（key-value observing，键值观察），SwiftUI 与 `withObservationTracking` 却只认 `@Observable`。`KeyValueObservable` 把这样的对象包一层：经它读属性，属性变了就会通知，可写的属性还能绑定。设计与取舍见提案[把支持 KVO 的对象包成 Observable](Evolutions/draft-key-value-observable.md)。

要求 macOS 14 / iOS 17 / watchOS 10 / tvOS 17，更早的系统没有 Observation。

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
```

也可以放进自己的模型，由计算属性直接读，不必另存一份值：

```swift
@MainActor
@Observable
final class SystemAppearance {
    private let application = KeyValueObservable(NSApplication.shared)

    var isDark: Bool {
        application.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
```

## 三种读法

| 写法 | 跟踪什么 |
|---|---|
| `player.volume` | 这个属性 |
| `player.value(for: \.currentItem?.status)` | 整条路径：换了 `currentItem`，或当前这个的 `status` 变了 |
| `player.object.volume` | 什么都不跟踪。`object` 是原对象，用来调方法 |

被包的对象自己有名为 `object` 或 `value` 的属性时，会被包装自己的成员遮住，要写 `value(for: \.object)`、`value(for: \.value)`。

写直接写：`player.volume = 0.5`，等于写到原对象上，由对象自己的 KVO 通知报出变化。

## 契约

### 包装对象要存起来

观察的寿命就是包装对象的寿命。存进 `@State`、模型的属性或别的长期持有者。在 `body` 里临时创建的，读完就释放，值能读到，但界面再也不会刷新。

同一个对象可以包多次，各自独立；多包一次只是多挂一份观察。

### 属性必须真的支持 KVO

- **不是 `@objc` 的属性：第一次读就崩溃**，并说明是哪条 key path。key path 里只要有一段不是，就算。
- **是 `@objc`、但不发 KVO 通知的属性：能编译、能读到值，只是永远不刷新。** 运行时分辨不出来。UIKit 的很多属性是这样，Apple 只保证文档里写明支持 KVO 的那些。没把握时先用 `object.observe(_:)` 试一下会不会回调。
- **`value(for:)` 的路径里，除最后一段之外的每一段都必须发通知，否则会崩溃。** 中间的对象被悄悄换掉后，Foundation 会到新对象上找那份观察，找不到就抛异常；释放包装时就会触发。直接用 `object.observe(_:)` 观察同一条路径也是如此。

### 动态成员只跟踪一层

`player.currentItem?.status` 先经包装取出 `currentItem`，之后的 `.status` 是在普通对象上读的，没有跟踪。要跟踪整条路径，用 `value(for:)`。

### 包装强持有对象

对象如果又间接持有包装，就形成循环引用，两边都不释放。窗口最容易中招：窗口 → 工具栏 → 工具栏的状态 → 包装 → 窗口。这种情况要么让包装的持有者活在窗口之外，要么在窗口关闭时把包装置空。

### 线程

- 通知在改值的那个线程上发出，与 `@Observable` 相同。自己写的 `onChange` 里要更新界面，得自己转到主线程。
- **通知到来时，新值已经就位**，在回调里马上重读也不会读到旧值。这一点比原生的 `@Observable` 强，后者在改值之前通知。
- **别的线程恰好在「读完」与「登记」之间改值时，这次变化会漏掉。** 这是 Observation 自己的行为：`withObservationTracking` 先执行读取闭包，返回之后才登记回调，原生的 `@Observable` 也一样。不能容忍漏掉的，直接用 KVO。
- `Object` 是 `Sendable` 时，包装也是 `Sendable`，可以跨线程共用。

### 赋相同的值也会通知

对象给属性赋相同的值时，KVO 照样通知，包装原样转发。`@Observable` 对能比较的类型会跳过相同的值，这里不会。重读的代价高时，自己比较一下再动手。

### 读过之后，对象就处于被观察的状态

KVO 可能会替换对象的 isa（对象的类指针）。此后再给它装 `@DynamicSubclassHook`，`install(on:)` 可能返回 `false`。要两者并用，就先装 hook，再经包装读属性。规则见[`DynamicSubclass` 与键值观察共存](DynamicSubclassKeyValueObserving.md)。

## 什么时候不用它

- **`AVPlayer`、`AVQueuePlayer`、`AVPlayerItem`、`AVPlayerItemTrack`，且最低系统是 26**：在创建任何实例之前设 `AVPlayer.isObservationEnabled = true`，它们自己就能被 Observation 跟踪。
- **自己写的类**：直接标 `@Observable`。
- **只要在值变化时做一件事、不涉及界面**：`object.observe(_:)` 更直接。

## 相关文件

- `Sources/FoundationToolbox/KeyValueObserving/KeyValueObservable.swift`
- `Tests/FoundationToolboxTests/KeyValueObservableTests.swift`
- `Sources/FoundationToolboxClient/KeyValueObservables.swift`：SwiftUI 示例
- `Sources/DefaultMainActorIsolationClient/KeyValueObservables.swift`：Swift 6、默认 MainActor 隔离下的写法
