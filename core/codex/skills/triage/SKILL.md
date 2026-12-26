---
name: triage
description: Only in projects that have .claude/memokit.json — triage red and flaky tests, or answer a question about them from existing evidence. Use when the user says "triage", "triyaj" or "flaky", or a pile of red tests blocks work.
---
You are Codex. `<core>` is the folder three levels above this file's folder; in tool tables use the Codex column.
0. **memokit gate.** If `.claude/memokit.json` does not exist in the project root, stop: say memokit is not configured here and do nothing else.
1. If your context holds no memokit opening (no `Tool:` line), run `bash "<core>/bin/memokit-code-open.sh" --tool codex --dir "<folder>"` (`<folder>`: the folder this session works in, as a full path) and use what it prints.
2. Read `../../../procedures/code/triage.md` whole and follow it; read it again after a context compaction.
