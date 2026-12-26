---
name: handoff
description: Only in projects that have .claude/memokit.json or .memokit/config.json — hand the session over to the next one, in a code project or a content project, in Antigravity, Codex or Claude Code. Use when the user says "handoff" or "devret", or when memokit warns about the context size.
---
You are Antigravity. `<core>` is the folder two levels above this file's folder; in tool tables use the Antigravity column.
Paths below are relative to the folder of this SKILL.md file.
- Content project (`.memokit/config.json` in the project root or above it, and no `.claude/memokit.json`): follow `../../procedures/handoff.md`.
- Code project (`.claude/memokit.json` there): if your context holds no memokit opening (no `Tool:` line), run `bash "<core>/bin/memokit-code-open.sh" --tool antigravity --dir "<folder>"` (`<folder>`: the folder this session works in, as a full path) and use what it prints; then follow `../../procedures/code/handoff.md`.
- Neither: say memokit is not configured here and stop.
