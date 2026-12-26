---
name: handoff
description: Only in projects that have .claude/memokit.json or .memokit/config.json — hand the session over cleanly; rewrite docs/STATE.md, print the handoff table, enforce the STATE ceiling, record durable decisions, commit, then VERIFY BY MEASURING. Use when the user says /handoff or "handoff/devret", and when the context-budget hook fires.
---

# Handoff — session close ritual

**Content project** (`.memokit/config.json` in the project root or above it, and no `.claude/memokit.json`): nothing below applies. Here `<core>` is `${CLAUDE_PLUGIN_ROOT}/core`: read `<core>/procedures/handoff.md` and follow it instead.

0. **memokit gate.** If `.claude/memokit.json` does not exist in the project root, stop: say memokit is not configured here and use the project's own handoff skill/ritual instead. Do nothing else from this skill.
1. **The flow.** Read `${CLAUDE_PLUGIN_ROOT}/core/procedures/code/handoff.md` whole, before anything else, and follow it from step 1 to its end. It is this skill's text: read it again after a context compaction, too, and wherever it says to re-read this skill. `<core>` in it is `${CLAUDE_PLUGIN_ROOT}/core`; tool names stand in `<core>/procedures/tools.md`.

## Commands of this entry

Their scripts stay with this skill; the flow says when to run them and what their exit codes mean.

### The graph command

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/handoff/scripts/memokit-graph.sh" refresh; echo "graph-exit=$?"
```

### The stats command

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/handoff/scripts/memokit-stats.sh"; echo "stats-exit=$?"
```
