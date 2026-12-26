---
name: parallel
description: Only in projects that have .claude/memokit.json — run a batch of independent tasks in parallel lanes, with coders side by side and a review of every slice. Use when the user says "paralel", "parallel" or "epic", or asks to run several tasks at once.
---
You are Antigravity. `<core>` is the folder two levels above this file's folder; in tool tables use the Antigravity column.
0. **memokit gate.** If `.claude/memokit.json` does not exist in the project root, stop: say memokit is not configured here and do nothing else.
1. If your context holds no memokit opening (no `Tool:` line), run `bash "<core>/bin/memokit-code-open.sh" --tool antigravity --dir "<folder>"` (`<folder>`: the folder this session works in, as a full path) and use what it prints.
2. Read `../../procedures/code/parallel.md` whole and follow it; read it again after a context compaction.
