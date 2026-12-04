# `DynamicSubclass` 与键值观察共存 —— 用法契约与陷阱

`@DynamicSubclassHook`（底层是 `DynamicSubclass`）给单个对象换上一个动态子类来覆写方法；键值观察（KVO，key-value observing）观察自动发通知的属性时，同样靠替换对象的 isa（对象的类指针）工作。两者可以叠在同一个对象上，但一个 isa 只有一个主人，先后顺序决定能不能装上、卸下后发生什么。设计与取舍见提案[让 `DynamicSubclass` 与键值观察在同一个对象上共存](Evolutions/0020-dynamic-subclass-key-value-observing.md)。

```swift
@DynamicSubclassHook(of: NSView.self, suffix: "Paging")
struct PagingHook {
    @DynamicSubclassOverride
    func layout() {
        callSuper()
        // …
    }
}

final class PagingController {
    private var pagingHookInstalled = false

    func attach(to view: NSView) {
        // false: key-value observing owns the isa — try again once the observation has ended
        pagingHookInstalled = PagingHook.install(on: view)
    }

    func detach(from view: NSView) {
        // Only an install that returned true is balanced by an uninstall
        guard pagingHookInstalled else { return }
        PagingHook.uninstall(from: view)
        pagingHookInstalled = false
    }
}
```

## 契约

### 先后顺序

| 情形 | 结果 |
|---|---|
| 先装 hook，再观察 | 两者都生效。KVO 的 `NSKVONotifying_` 子类叠在动态子类上面 |
| 观察的属性由类自己手动发通知（如 `NSView.hidden`），任意先后 | 两者都生效，观察照常移除。这类观察不换 isa |
| 先观察自动发通知的属性，再装 hook | **装不上**：`install(on:)` 返回 `false`，对象原样不动 |
| hook 卸下时，KVO 的子类还叠在上面 | isa 暂时留着，覆写**继续生效**，直到最后一个观察移除，对象回到原始类 |

自动发通知的观察先占了 isa 时装不上，是因为 Foundation 按 isa 找自己的通知类，把它换掉就会在 `_NSSetBoolValueAndNotify` 一类函数里读到它从没建过的类。

### `install(on:)` 的返回值与配平

- `install(on:)`（以及底层的 `DynamicSubclass.retain(_:dynamicSubclass:)`）返回是否装上，带 `@discardableResult`，不用返回值的调用照常编译。
- **只有返回 `true` 的安装需要配一次 `uninstall(from:)`。** 返回 `false` 的什么都没持有；再去卸载，要么在 Debug 下触发「过度卸载」断言，要么——别处恰好装着同一个 hook 时——卸掉别人的那一份。
- 同一个 hook 装 N 次就要卸 N 次，isa 在最后一次卸载时才可能还原。
- 被拒时每个对象只往 unified log 记一条 `.fault`（subsystem `ObjCRuntimeToolbox`，category `DynamicSubclass`），写明原因。要重试的调用方在观察结束后再装即可，日志不会因重试刷屏。

会返回 `false` 的三种情形：

1. KVO 的 `NSKVONotifying_` 子类占着 isa。
2. 对象上留着**另一个** hook 的动态子类：它在对象被观察时卸下，留在了类链上，可能有观察登记在它名下，换掉它会让那些观察再也移除不了。等观察结束、它被清理后再装。
3. 当前系统读不到 Foundation 的观察记录（见下文「退路」），而对象正被观察。

### 卸下时对象仍被观察

卸下最后一份安装时，只有对象**没有被任何东西观察**，isa 才立刻还原；否则动态子类留在类链上（下称「孤儿」）。孤儿的覆写照常执行，`callSuper()` 照常到达原始类的实现。最后一个观察移除时，对象回到原始类。

在孤儿还在的时候再装**同一个** hook，会直接收养它：建立记录、返回 `true`，isa 不动——KVO 的子类叠在上面也一样。

卸下与另一个线程上的 `addObserver(_:forKeyPath:options:context:)` 同时发生时，也按「正被观察」处理，留下孤儿。Foundation 在自己的锁里先按 isa 查出被观察的属性、再把观察登记在它名下，本库拿不到那把锁；如果 isa 恰好在这两步之间还原，观察就登记在动态子类名下、而对象已回到原始类，之后再也移除不了（[代码库体检 2026-12-04](Reviews/CodebaseAudits/CodebaseAudit20261204.md) 第 16 条，循环测试里复现为 `NSRangeException`）。所以每个动态子类都覆写了 `-addObserver:forKeyPath:options:context:`，进入时记一笔「正在加观察」，卸下时看到这一笔就不还原 isa。Foundation 替调用方观察 key path 途经的对象时不经过这个方法，那条路径仍有这个窗口。

## 陷阱

### 动态子类自带的选择器不能再覆写

每个动态子类都先装好六个覆写：`-class`、`-respondsToSelector:`、`-conformsToProtocol:`，以及与 KVO 共存所需的 `-addObserver:forKeyPath:options:context:`、`-removeObserver:forKeyPath:context:`、`-_removeObserver:forProperty:`。hook 再覆写其中任何一个都装不上，运行时也不会提示，所以 `@DynamicSubclassOverride` 在编译期直接报错。

### KVO 叠在 hook 上时，`-class` 报出的是动态子类

先装 hook 再观察自动发通知的属性后，`[object class]` 返回 `_ObjCRuntimeToolbox_…` 动态子类，`isMember(of: 原始类)` 因此是 `false`。报出它的是 Foundation 装在 KVO 子类上的 `-class`，它返回自己包住的那个类，本库改不到。`type(of:)` 与 `isKind(of:)` 仍然正确，判断类型用它们。

### 退路：读不到 Foundation 的观察记录

让换 isa 前后登记的观察都能移除，靠的是读 Foundation 私有的观察记录（几个类的成员变量，按名字和类型编码查找）。某个系统上查不到时，本库不报错，而是退回保守做法：对象正被观察就拒装，手动发通知的属性也一样。表现为 hook 在被观察的对象上装不上（返回 `false`、记一条 `.fault`），不会崩溃。

`KeyValueObservationLayoutGuardTests` 在当前系统上断言这份记录可用，系统升级后布局一变它就变红。

### Foundation 拒绝的移除，异常会穿过本库的 Swift 帧

移除一个从没登记过的观察时，Foundation 照旧抛 `NSRangeException`。现在这个异常会先穿过动态子类覆写里的 Swift 帧再到调用方：异常照常上传，这些帧里持有的引用会泄漏。用 `@try` 接住这个异常的 Objective-C 代码应当仍能接住，但没有测试覆盖。

### 移除最后一个观察的那一刻

Foundation 移除最后一个观察时可能先改 isa，覆写随后再把动态子类装回去或清理掉孤儿。这中间其他线程可能短暂看到原始类或孤儿。

## 怎么排查

- `object_getClass(object)` 看真实的 isa；`-class` 与 `type(of:)` 都会隐藏动态子类。
- `log stream --predicate 'subsystem == "ObjCRuntimeToolbox" AND category == "DynamicSubclass"' --level debug`：拒装是 `.fault`，「移除了登记在另一个类名下的观察」是 `.debug`。
- `DynamicSubclass.isInstalled(on:)` 区分「装着」与「只是孤儿」：孤儿没有记录，返回 `false`。
