---
name: upkeep
description: Only in projects that have .claude/memokit.json or .memokit/config.json — check the rules and skills this project loads, propose what to delete, change or move, and apply only what the user approves. Use when the user says /upkeep, "upkeep" or "bakım yap".
---

# Upkeep of rules and skills

0. **memokit gate.** If the project root holds no `.claude/memokit.json` and no `.memokit/config.json` (here or above), stop: say memokit is not configured here and do nothing else.
1. **The flow.** Read `${CLAUDE_PLUGIN_ROOT}/core/procedures/upkeep.md` whole, before anything else, and follow it to its end; read it again after a context compaction. `<core>` in it is `${CLAUDE_PLUGIN_ROOT}/core`.
