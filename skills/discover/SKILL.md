---
name: discover
description: 'Only in projects that have .claude/memokit.json — resumable new-project discovery: product (discovery), mockups (design), stack and conventions (tech-decision), then hand over to coding. Use when the user says /discover, /memokit:discover, or when resume finds a STATE phase `discovery`, `design` or `tech-decision`.'
---

# /memokit:discover

Talk to the user in their language. Script: `bash "${CLAUDE_PLUGIN_ROOT}/skills/init/scripts/memokit-init.sh"` (below: `$INIT`). This skill holds only the sequence, the exit conditions and the file locations; each phase uses existing skills. No code is written in any phase before `coding`.

0. If `.claude/memokit.json` does not exist in the project root, stop: say memokit is not configured here (run `/memokit:init`). Change no file.
1. Read the phase from `docs/STATE.md` ("Active phase/slice" / "Aktif faz/dilim"; already injected at session start): the phase is the backticked key on its own (`discovery`, `design`, `tech-decision` or `coding`), not free text that merely contains the word. No phase key (an adopted or pre-0.9.0 project): discover is for new projects started with `/memokit:init`'s start path; say so and stop, changing no file. Continue in that phase; if it is `coding`, say so and stop (discovery is over). The talk-first stamp in "Next step" means "do not code", not "stop": it stays until `coding`.
2. Work one item at a time, one question per message. Move the phase forward only when its exit condition holds, and say so with evidence (the file, the approved screens, the closed list). Write the new phase into `docs/STATE.md` at each transition. Handoff mid-phase works as usual: STATE holds the phase and the single next step. After an installation on entering a phase: when the new skill is not listed in this session, ask the user for a new session before the phase goes on (`docs/STATE.md` holds the phase).
3. Deferred items go to `docs/BACKLOG.md` (one table: date | item | why deferred | until when / trigger | source). Create it if missing.

## Phase `discovery`
- Use `superpowers:brainstorming`, if it is available, item by item: what the project is, who it is for, goals, non-goals, anti-goals, the main features.
- Output: `docs/PRODUCT.md` (what and why; features as a list; list every screen if there is a UI).
- Exit: the user approves `docs/PRODUCT.md`. Next phase `design`; with no UI, `tech-decision`.

## Phase `design`
- On entering this phase: `${CLAUDE_PLUGIN_ROOT}/core/procedures/skills.md` (Propose, Install, Record) for only what the discovery has added since init (a UI nobody had named); nothing new, no question.
- Use the design skills that are available in this session; what each is for stands in `${CLAUDE_PLUGIN_ROOT}/core/procedures/skill-list.md`. None for a need: say so and continue without it.
- Mockups are static HTML: `docs/design/<screen>.html`, plus `docs/design/README.md` listing each screen, its status (`draft` / `approved`) and the date. The approved file is the source of truth; an Artifact copy is optional and never the source.
- Rule: the orchestrator writes the mockups (a design draft, not production code; the design skills run in the main session, the user iterates in conversation). `docs/design/` is never added to `guardedDirs`. The screen's production code is written later by `memokit:coder` against the mockup; plan tasks that touch UI name their mockup file.
- The user opens the files in a browser and approves per screen; set the status to `approved` only on their word.
- Before the user approves a screen, offer `jury` on the served mockup, if it is available (`docs/design/` served locally just for the run, server stopped afterwards) and say in the offer that its first run downloads a headless browser into the user's cache, outside the project. Run it from a dedicated `<scratchpad>/jury-<screen>/` dir (not the project root), so its `.jury/` evidence stays out of the project, and delete that dir afterwards (WORKING-MODEL §7). Only design fixes feed the next draft; production-only items (robots.txt, sitemap, 404, metadata) wait for coding. The status still becomes `approved` only on the user's word; the offer is never a gate.
- Offer to turn Artifact back on for previews (init denies it by default): `$INIT deny-tools` only adds; to re-enable, the user removes `Artifact` from `permissions.deny` in `.claude/settings.local.json`; it takes effect next session. Never required.
- Exit: every screen in `docs/PRODUCT.md` has an approved mockup or a `docs/BACKLOG.md` row deferring it. Next phase `tech-decision`.

## Phase `tech-decision`
- On entering this phase: `${CLAUDE_PLUGIN_ROOT}/core/procedures/skills.md` (Propose, Install, Record) for only what the discovery has added since init (a stack); nothing new, no question; graphify is left to the graph question below.
- Walk `docs/DECISION-LIST.md` (Stack and Conventions sections; the user may add rows) row by row, with a recommendation and rationale each time. Statuses: `decided` (decision and rationale in the decision log, written as `${CLAUDE_PLUGIN_ROOT}/core/procedures/records.md` says; the list links to it), `deferred` (why and until when, plus a `docs/BACKLOG.md` row), `n/a` (one-line reason).
- A row the user is torn on: offer `llm-council`, if it is available (WORKING-MODEL §2); run it only on the user's approval.
- Exit: the decision list is closed (no row without a status).
- Close-out questions: ask exactly the questions under the heading "Questions asked at the end of the tech decision" in `"${CLAUDE_PLUGIN_ROOT}/skills/init/SKILL.md"` (Read it; the wording lives there only, so the two cannot drift). Ask them in one message with stack-based proposals: guarded dirs from the chosen layout (never `docs/design/`), docs at session start, graph, Artifact, markitdown, team. Also fill `.claude/memokit/gates.md` Tier 1/Tier 2 from the test strategy row, only with what the user confirms.
- Apply the answers: edit `.claude/memokit.json` directly in the main session (guarded dirs, docs at session start, graph, convert; change only the answered keys, keep `guardedDirs` non-empty). An invalid config locks this session out of every Edit/Write/Bash call, so validate first: write the new JSON to a temp file outside the project, run `jq -r -f "${CLAUDE_PLUGIN_ROOT}/hooks/lib/config.jq" <temp file>`, and only when jq exits 0 and the first line of its output is exactly `MK_CONFIG_ERR=''` copy the validated temp file (not a re-typed copy) over `.claude/memokit.json`. On a non-zero exit (a parse error) or any other first line (the value names the bad key), show jq's output and do not write. Then delete the temp file in both cases. Then `$INIT`: `settings` (team yes only). Artifact yes: the same re-enable instruction as in the design phase (skip it if already done there); no: nothing, init already denied it. Graph yes: if graphify is missing and the user said yes to installing it, or the project lacks graphify's skill and the user said yes to it, `${CLAUDE_PLUGIN_ROOT}/core/procedures/skills.md` (Install, Record) first; then ignore `graphify-out/`, write `.graphifyignore` and run the first build, as in §2 skip path step 6 of `"${CLAUDE_PLUGIN_ROOT}/skills/init/SKILL.md"`. Show `git diff`; do not commit unless asked.
- Next phase `coding`.

## Transition to `coding`
- In `docs/STATE.md`: phase `coding`, remove the talk-first stamp, set the single next step to "write the implementation plan" (with `superpowers:writing-plans`, if it is available; then `/memokit:parallel`, or one slice at a time). The plan names the mockup file for UI tasks.
- Commit the discovery outputs so lane worktrees (`/memokit:parallel` branches from HEAD) contain the approved mockups: `git add -- <those of docs/PRODUCT.md docs/design/ docs/DECISION-LIST.md docs/DECISIONS.md docs/decisions/ docs/BACKLOG.md docs/STATE.md that exist>`, and, if an installation changed them, `skills-lock.json`, `.gitignore` and what the installed rows say they write outside the ignored folders; then commit only those paths. This is separate from the config edit above, which stays uncommitted unless asked.
- Tell the user the revised guarded dirs apply to the main session at once and to subagents from the next session, and that the next session starts with the plan.
