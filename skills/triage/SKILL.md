---
name: triage
description: Only in projects that have .claude/memokit.json — triage red and flaky tests. Guidance mode (a question with no source) answers from existing evidence only, running no tests and writing no file. Mode A clusters many failures (CI run, test output) by signature and classifies each cluster as REGRESSION / FLAKY / ENV/DATA / UNKNOWN with evidence; mode B finds one cluster's root cause and hands memokit:coder a red-before-green fix slice. Use when the user says /triage, "triyaj", "flaky", "E2E kırmızı", or a pile of red tests blocks work.
---

# Triage — red and flaky tests

0. **memokit gate.** If `.claude/memokit.json` does not exist in the project root, stop: say memokit is not configured here and do nothing else from this skill.
1. **The flow.** Read `${CLAUDE_PLUGIN_ROOT}/core/procedures/code/triage.md` whole, before anything else, and follow it from step 1 to its end. It is this skill's text: read it again after a context compaction, too, and wherever it says to re-read this skill. `<core>` in it is `${CLAUDE_PLUGIN_ROOT}/core`; tool names stand in `<core>/procedures/tools.md`.
