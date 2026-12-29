# Evolution 提案索引

- **项目类型**: 库（源码分发）

SPM library product，使用方以源码依赖并重新编译，未开启 library evolution，
也不以 `binaryTarget` 分发。

**「ABI 兼容性」一节填「不适用 —— 本库以 SPM 源码分发，使用方每次重新编译」即可；
「源码兼容性」一节必填。**

本库有两条特有的注意事项：

- **宏展开结果的变化也是源码破坏。** 调用点代码没改，但展开后的代码变了，同样会让下游编译不过
  或行为改变。提案里要按源码兼容性对待。
- **re-export 链会放大影响面。** `OSToolbox` re-export `FrameworkToolbox` 与 `os`，
  `SwiftStdlibToolbox` re-export `OSToolbox`，`FoundationToolbox` 再 re-export 上一层。
  改动一层的可见符号会沿链条传导到所有下游，「下游影响」一节要把链条走完。

提案格式与流程见全局 `CLAUDE.md` 的「Evolution 提案制」一节，用 `/evolution <描述>` 创建。

## 提案

| 编号 | 标题 | 状态 |
|------|------|------|
| [0001](0001-dyld-toolbox-extraction.md) | 把 dyld interposing 抽成独立的 DyldToolbox | Implemented |
| [0002](0002-signpost-macros.md) | 仿 @Loggable / #log 实现 os_signpost：@Signpostable 与 #signpost | Implemented |
| [0003](0003-objc-runtime-toolbox-self-contained-leaf.md) | 把 ObjCRuntimeToolbox 恢复为自包含的 .dynamic 叶子 | Implemented |
| [0004](0004-logging-enable-switch.md) | 给 @Loggable / @Signpostable 加启用开关，并解除泛型类型的限制 | Implemented |
| [draft](draft-objective-c-typed-collections.md) | 给被类型擦除的 NS 集合类补回 Swift 泛型 | Implemented |
| [draft](draft-inline-mutex-raw-layout.md) | 用 `@_rawLayout` 把 Mutex 的锁与值内联（暂不采纳） | Deferred |
| [draft](draft-availability-macros.md) | 引入 SwiftStdlib 可用性宏，收掉四平台长写法 | Implemented |
| [draft](draft-lexic-enum-macros.md) | 把 lexic 的五个枚举宏并入 SwiftStdlibToolbox | Implemented |
| [draft](draft-projection-multi-payload.md) | 让 @Projection 支持多关联值的 case，并修掉展开出的 unreachable default | Implemented |
| [draft](draft-projection-marker-macro.md) | 把 @Projection 的字符串参数换成标记宏 | Implemented |
| [draft](draft-sequence-comparison-selection.md) | 让序列比较可以指定用哪一套排序定义 | Implemented |
| [draft](draft-notification-center-backport.md) | 把 swift-foundation 的类型化通知 API 搬到老系统：`NotificationCenter.Backport` | Implemented |
| [draft](draft-notification-center-backport-foundation-messages.md) | 把 Foundation 预置的系统通知消息搬进 `NotificationCenter.Backport` | Implemented |
| [0005](0005-property-macros-inferred-types.md) | 属性宏不再强制写类型注解 | Implemented |
| [0006](0006-equatable-member-check.md) | `@Equatable` 让编译器检查每个成员能否比较 | Implemented |
| [0007](0007-box-extension-reference-semantics.md) | `@FrameworkToolboxExtension` 让编译器判断协议是否只能由类遵循 | Implemented |
| [0008](0008-objc-runtime-compiler-type-facts.md) | ObjC runtime 宏改由编译器判断 type encoding 与隔离 | Implemented |
| [0009](0009-macro-diagnostics-at-call-site.md) | 把宏展开里的类型错误指回调用方源码 | Implemented |
| [0010](0010-equatable-refined-hashable.md) | `@Equatable` 不再弄丢经由细化协议得到的 `Hashable` | Implemented |
| [0011](0011-add-completion-handler-sendable.md) | `@AddCompletionHandler` 可选地把 completion 标成 `@Sendable` | Implemented |
| [0012](0012-coding-codable.md) | `CodingCodable`：只遵循 `NSCoding` 的类也能走 Codable，并补全归档错误信息 | Implemented |
| [0013](0013-name-argument-expressions.md) | `@Loggable` / `@Signpostable` 的 subsystem 与 category 接受任意 `String` 表达式 | Implemented |
| [0014](0014-flag-set-macro.md) | `@FlagSet`：由嵌套的 `Flag` 枚举生成 OptionSet | Implemented |
| [0015](0015-bit-field-macro.md) | `@BitField`：按位的范围生成 flag word 的访问器 | Implemented |
| [0016](0016-runtime-proxy-coverage.md) | 补齐 runtime proxy：init、类方法、block 参数与按对象核对的 proxy | Implemented |
| [0017](0017-windowed-rows-toolbox.md) | WindowedRowsToolbox：上百万行的表格按需取行 | Implemented |
| [draft](draft-objc-runtime-shared-state-across-copies.md) | 让 ObjCRuntimeToolbox 的多份副本共用一份运行时状态（暂不实现） | Deferred |
| [0018](0018-log-category-message-prefix.md) | `LogCategory` 可以让 `#log` 在消息开头标出 `[Category]` | Implemented |
| [0019](0019-scoped-user-default-keys.md) | `@UserDefault` 按命名空间与强类型 key path 引用 key | Implemented |
| [0020](0020-dynamic-subclass-key-value-observing.md) | 让 `DynamicSubclass` 与键值观察在同一个对象上共存 | Implemented |
| [draft](draft-key-value-observable.md) | `KeyValueObservable`：把支持 KVO 的对象包成 Observable | In Progress |

`Specs/` 与 `Plans/` 是提案制确立前的产物，见[上级索引](../README.md)，保持原样不迁移。
