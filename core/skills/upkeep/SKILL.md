---
name: upkeep
description: Only in projects that have .claude/memokit.json or .memokit/config.json — check the rules and skills this project loads and apply only what the user approves. Use when the user says "upkeep" or "bakım yap".
---
You are Antigravity. `<core>` is the folder two levels above this file's folder; in tool tables use the Antigravity column.
0. **memokit gate.** If the project root holds no `.claude/memokit.json` and no `.memokit/config.json` (here or above), stop: say memokit is not configured here and do nothing else.
1. Read `../../procedures/upkeep.md` (relative to the folder of this file) whole and follow it; read it again after a context compaction.
