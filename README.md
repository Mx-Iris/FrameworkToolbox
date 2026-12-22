# FrameworkToolbox

A description of this package.

## Agent Plugin

This repository ships agent skills for [Claude Code](https://docs.claude.com/en/docs/claude-code/overview) and Antigravity, teaching coding agents how to use the macros in this package (currently `@Loggable` and `#log`).

### Install via Claude Code marketplace

Inside Claude Code, run:

```text
/plugin marketplace add Mx-Iris/FrameworkToolbox
/plugin install framework-toolbox@framework-toolbox
```

The first command registers this repository as a marketplace by reading `.claude-plugin/marketplace.json`. The second command installs the `framework-toolbox` plugin from the `framework-toolbox` marketplace, which mounts every skill under `plugins/framework-toolbox/skills/`.

To update the marketplace listing later:

```text
/plugin marketplace update framework-toolbox
```

### Install in Antigravity

```bash
agy plugin install https://github.com/Mx-Iris/FrameworkToolbox/tree/main/plugins/framework-toolbox
```

Antigravity reads `plugins/framework-toolbox/.antigravity-plugin/plugin.json` directly. Re-run the command above to update.

### Available skills

| Skill | Triggers on |
|-------|-------------|
| `loggable-and-log` | Working with `@Loggable` / `#log`, configuring `subsystem`/`category`/access level, choosing privacy levels, or debugging the pre-macOS 11 `os_log` fallback. |

### Repository layout

```
.claude-plugin/marketplace.json         # Claude Code marketplace manifest
plugins/framework-toolbox/              # plugin root
  .claude-plugin/plugin.json            # Claude Code plugin manifest
  .antigravity-plugin/plugin.json       # Antigravity plugin manifest
  skills/                               # auto-discovered skills
    loggable-and-log/SKILL.md
```
