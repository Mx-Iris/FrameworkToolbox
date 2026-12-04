# 代码库体检账本

由 `audit-codebase` 维护。每轮体检先读它决定范围，跑完再更新。

## 模块表

按 `Package.swift` 的 target 划分。客户端 target 与测试 target 各合成一行。「未结的严重问题」含待确认的条目，编号指向该轮报告。2026-12-04 一轮的修复在分支 `fix/codebase-audit-20261204` 上，处理结果见该轮报告末尾。

| 模块 | 路径 | 源码行数 | 最近深审 | 深审时的提交 | 未结的严重问题 |
|------|------|---------|---------|-------------|---------------|
| FoundationToolbox | `Sources/FoundationToolbox/` | 6,459 | 2026-12-04 | `cf6acc4` | 0（1、2、5、6、7、9、10 已修；15、22 已裁决不修） |
| ObjCRuntimeToolbox | `Sources/ObjCRuntimeToolbox/` | 4,466 | 2026-12-04 | `cf6acc4` | 0（4、14、16、17、18 已修；21 已裁决不修） |
| SwiftStdlibToolboxMacros | `Sources/SwiftStdlibToolboxMacros/` | 3,832 | 从未（改动集看过 FlagSet、BitField） | — | — |
| ObjCRuntimeToolboxMacros | `Sources/ObjCRuntimeToolboxMacros/` | 3,154 | 从未（改动集看过 RuntimeClassProxy、ObjCMethodFamily） | — | — |
| SwiftStdlibToolbox | `Sources/SwiftStdlibToolbox/` | 2,882 | 从未（改动集看过 `Macros/BitFieldAccess`） | — | — |
| CoreFoundationToolbox | `Sources/CoreFoundationToolbox/` | 2,308 | 2026-12-04 | `cf6acc4` | 0（3、11、12 已修） |
| OSToolboxMacros | `Sources/OSToolboxMacros/` | 1,944 | 从未（改动集看过 LogMacro） | — | — |
| OSToolbox | `Sources/OSToolbox/` | 1,766 | 2026-12-04 | `cf6acc4` | 0（13 已修） |
| MacroToolbox | `Sources/MacroToolbox/` | 1,117 | 从未（改动集看过 LockPropertyParser） | — | — |
| DyldToolbox | `Sources/DyldToolbox/` | 845 | 2026-12-04 | `cf6acc4` | 0（8、19、20 已修） |
| FoundationToolboxMacros | `Sources/FoundationToolboxMacros/` | 805 | 从未（改动集看过 UserDefaultMacro） | — | — |
| DyldToolboxMacros | `Sources/DyldToolboxMacros/` | 242 | 从未 | — | — |
| FrameworkToolbox | `Sources/FrameworkToolbox/` | 188 | 从未 | — | — |
| FrameworkToolboxMacros | `Sources/FrameworkToolboxMacros/` | 179 | 从未 | — | — |
| PointerAuthenticationSupport | `Sources/PointerAuthenticationSupport/` | 82 | 2026-12-04 | `cf6acc4` | 0 |
| 客户端 target（12 个，编译期守卫与演示） | `Sources/*Client/` | 2,986 | 从未 | — | — |
| 测试 target（13 个） | `Tests/` | 23,583 | 从未 | — | — |

**不审**：`.build/`、`.worktrees/`（构建产物与 worktree）、`Examples/`（独立的演示包）、`plugins/` 与 `.claude-plugin/`（随库发布的 agent skill 文档）、`Documentations/`、`LICENSES/`。

**照常审的移植代码**：swift-foundation（`NotificationCenterBackport/`）、lexic（五个枚举宏）、Dynamic（`DynamicInvocation/`）、SwiftCF（`CoreFoundationToolbox`）的移植都改过、由本仓库维护，按自有代码审；与上游一致的问题在报告里注明。

## 规则检查式

在仓库根运行。计数是各文件 `rg -c` 结果之和（R13 是行数）。

| 规则 | 来源 | 检查式 | 2026-12-04 |
|------|------|--------|-----------|
| R01 泛型参数不用单字母 | 全局指令「编码风格」 | `R01`（见下） | 54 |
| R02 局部变量、循环变量不缩写 | 全局指令「编码风格」 | `R02` | 51 |
| R03 不用 `print` 打日志 | 全局指令「编码风格」 | `R03` | 105（库源码 2） |
| R04 不手写 `os.Logger` / `OSSignposter` 构造（OSToolbox 自身实现除外） | 全局指令「编码风格」 | `R04` | 42 |
| R05 代码与注释用英文 | 全局指令「语言设置」 | `R05` | 0 |
| R06 不出现 `Logger.disabled` | 项目 CLAUDE.md「Turning logging and signposting off」 | `R06` | 0 |
| R07 不用 `OSSignposter(subsystem:category:)` | 项目 CLAUDE.md「Signposting」 | `R07` | 0 |
| R08 宏 target 不用 `SwiftStdlib` 可用性宏 | 项目 CLAUDE.md「Availability macros」 | `R08` | 0 |
| R09 `ObjCRuntimeToolbox` 不 import 本包其他 target | 项目 CLAUDE.md `ObjCRuntimeToolbox` 一行 | `R09` | 0 |
| R10 OSToolbox 与 `OSToolboxNoFoundationClient` 不 import Foundation | 项目 CLAUDE.md `OSToolbox` 一行 | `R10` | 0 |
| R11 DynamicInvocation 的 `unsafeBitCast` 只在 `NSInvocationBridge.swift` | 项目 CLAUDE.md「Dynamic invocation」 | `R11` | 0 |
| R12 `canImport` 不当平台守卫（命中后逐条判断） | 项目 CLAUDE.md「`canImport(X)` is not a platform guard」 | `R12` | 2（经判断均不违规） |
| R13 SoleImport 客户端只 import 被测 product | 项目 CLAUDE.md「`*SoleImportClient`」 | `R13` | 0 |
| R14 `ID` 不缩写（含沿用外部 API 的名字） | 全局指令「编码风格」 | `R14` | 115 |
| R15 `canImport` 不当平台守卫，名单扩到 `Carbon` 等（取代 R12 用于以后各轮；R12 漏了 `CFString.swift` 的 `canImport(Carbon)`，它让 Catalyst 构建失败） | 项目 CLAUDE.md「`canImport(X)` is not a platform guard」 | `R15` | 3（`Carbon` 那处已在修复分支改掉） |

只保留最近 6 轮的计数列。规则改了就新增一行；旧行保留到计数归零或规则作废，作废时在「规则」栏注明。

```bash
# R01
rg -c --pcre2 '\b(func|struct|class|enum|actor|typealias|init|subscript)\b[^\n{=]*<([^<>\n]*,\s*)?[A-Z]\s*[:,>]' -g '*.swift' Sources Tests
# R02
rg -c --pcre2 '^(?!\s*(//|\*))[^"]*(\b(let|var)\s+(i|j|k|n|x|y|idx|ptr|obj|val|err|ctx|cfg|tmp|temp|buf|str|num|cnt|len|res|ret|arg|args|param|params|desc|info|id|msg|fn|cb|sel|cls|imp|prop|attr|expr|decl|tok|elem|el|e|s|t|v|p|c|d|m|r|o|a|b)\s*(:|=|,)|\bfor\s+(case\s+let\s+)?(i|j|k|n|x|y|idx|ptr|obj|val|err|ctx|cfg|tmp|temp|buf|str|num|cnt|len|res|ret|arg|args|param|params|desc|info|id|msg|fn|cb|sel|cls|imp|prop|attr|expr|decl|tok|elem|el|e|s|t|v|p|c|d|m|r|o|a|b)\s+in\b)' -g '*.swift' Sources Tests
# R03
rg -c --pcre2 '^(?!\s*//).*\bprint\(' -g '*.swift' Sources Tests
# R04
rg -c --pcre2 '^(?!\s*(//|\*)).*\b(Logger|OSSignposter)\((subsystem|logHandle):' -g '*.swift' Sources Tests
# R05
rg -c '\p{Han}' -g '*.swift' Sources Tests
# R06
rg -c --pcre2 '^(?!\s*(//|\*)).*\bLogger\.disabled' -g '*.swift' Sources
# R07
rg -c --pcre2 '^(?!\s*(//|\*)).*OSSignposter\(subsystem:' -g '*.swift' Sources
# R08
rg -c 'SwiftStdlib [0-9]' Sources/*Macros Sources/MacroToolbox
# R09
rg -c '^\s*(@_exported\s+)?import\s+(FrameworkToolbox|OSToolbox|SwiftStdlibToolbox|FoundationToolbox|CoreFoundationToolbox|DyldToolbox)\b' Sources/ObjCRuntimeToolbox
# R10
rg -c '^\s*(@_exported\s+)?import\s+(Foundation|CoreFoundation)\b' Sources/OSToolbox Sources/OSToolboxNoFoundationClient
# R11
rg -c 'unsafeBitCast' Sources/ObjCRuntimeToolbox/DynamicInvocation -g '!NSInvocationBridge.swift'
# R12
rg -c --pcre2 '^(?!\s*//).*canImport\((AppKit|UIKit|QuartzCore|WatchKit|Cocoa|SwiftUI)\)' Sources
# R13（输出行数）
rg -n '^\s*(@_exported\s+)?import\s+' Sources/FoundationToolboxSoleImportClient Sources/ObjCRuntimeToolboxSoleImportClient Sources/CoreFoundationToolboxSoleImportClient | rg -v ':import (FoundationToolbox|ObjCRuntimeToolbox|CoreFoundationToolbox)$'
# R14
rg -c --pcre2 '\b(let|var|func|case)\s+[a-z]\w*ID\b' -g '*.swift' Sources Tests
# R15（命中后逐条判断守的符号在对应平台是否可用；构建所有平台才能确认）
rg -c --pcre2 '^(?!\s*//).*canImport\((AppKit|UIKit|QuartzCore|WatchKit|Cocoa|SwiftUI|Carbon|CoreServices|ApplicationServices)\)' Sources
```

## 运行记录

| 日期 | 分支 | 提交 | 范围 | 严重 bug | 结构类 | 报告 |
|------|------|------|------|---------|--------|------|
| 2026-12-04 | `main` | `cf6acc4` | 首次；改动集（自 `58b791d` 起 71 个文件）+ 轮转 FoundationToolbox、CoreFoundationToolbox、ObjCRuntimeToolbox、DyldToolbox、PointerAuthenticationSupport、OSToolbox | 22（7 待确认，3 条建议不修） | 13 | [CodebaseAudit20261204.md](CodebaseAudit20261204.md) |
