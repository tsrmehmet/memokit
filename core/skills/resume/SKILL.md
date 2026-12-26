---
name: resume
description: Only in projects that have .claude/memokit.json or .memokit/config.json — continue where the last session stopped, in a code project or a content project, in Antigravity, Codex or Claude Code. Use when the user says "devam et", "continue" or "resume".
---
You are Antigravity. `<core>` is the folder two levels above this file's folder; in tool tables use the Antigravity column.
Paths below are relative to the folder of this SKILL.md file.
- Content project (`.memokit/config.json` in the project root or above it, and no `.claude/memokit.json`): follow `../../procedures/resume.md`.
- Code project (`.claude/memokit.json` there): if your context holds no memokit opening (no `Tool:` line), run `bash "<core>/bin/memokit-code-open.sh" --tool antigravity --dir "<folder>"` (`<folder>`: the folder this session works in, as a full path) and use what it prints; then follow `../../procedures/code/resume.md`.
- Neither: say memokit is not configured here and stop.
Your session id, if the procedure needs it, is in the shell variable `ANTIGRAVITY_CONVERSATION_ID`.
