---
name: resume
description: Only in projects that have .claude/memokit.json or .memokit/config.json — continue where the last session stopped; use the injected docs/STATE.md, pick the single next step, check health, confirm with the user in one sentence, then delegate. Use when the user says /resume, "devam et" or "continue".
---

# Resume — session open ritual

**Content project** (`.memokit/config.json` in the project root or above it, and no `.claude/memokit.json`): nothing below applies. Here `<core>` is `${CLAUDE_PLUGIN_ROOT}/core`: read `<core>/procedures/resume.md` and follow it instead.

0. **memokit gate.** If `.claude/memokit.json` does not exist in the project root, stop: say memokit is not configured here and use the project's own resume skill/ritual instead. Do nothing else from this skill.
1. **The flow.** Read `${CLAUDE_PLUGIN_ROOT}/core/procedures/code/resume.md` whole, before anything else, and follow it from step 1 to its end. It is this skill's text: read it again after a context compaction, too, and wherever it says to re-read this skill. `<core>` in it is `${CLAUDE_PLUGIN_ROOT}/core`; tool names stand in `<core>/procedures/tools.md`.
