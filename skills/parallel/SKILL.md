---
name: parallel
description: Only in projects that have .claude/memokit.json — run a batch of independent tasks (plan file, ticket list, epic, a docs/STATE.md section) in parallel lanes; analyse, plan lanes, ask every foreseeable decision up front, run up to parallel.maxCoders memokit:coder lanes in their own git worktrees, review by risk, merge in completion order, clean up by measurement, then ask before Tier 2. Use when the user says /parallel, /memokit:parallel, "paralel", "toplu ticket", "epic", or asks to run several tasks at once.
---

# Parallel — independent tasks in parallel lanes

0. **memokit gate.** If `.claude/memokit.json` does not exist in the project root, stop: say memokit is not configured here and do nothing else from this skill.
1. **The flow.** Read `${CLAUDE_PLUGIN_ROOT}/core/procedures/code/parallel.md` whole, before anything else, and follow it from step 1 to its end. It is this skill's text: read it again after a context compaction, too, and wherever it says to re-read this skill. `<core>` in it is `${CLAUDE_PLUGIN_ROOT}/core`; tool names stand in `<core>/procedures/tools.md`.
