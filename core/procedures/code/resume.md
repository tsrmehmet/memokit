# Resume — session open ritual

`<core>` is the memokit folder that holds `procedures/`. Actions in **bold** and tool names are in `<core>/procedures/tools.md`; a `/memokit:<skill>` here is started as **start a skill** says.

Talk to the user in the project `language` (`.claude/memokit.json`).

1. **STATE.** If the opening already holds `docs/STATE.md`, do **not** read it again; else read it.
2. **Pick the single next step.** If STATE says "ÖNCE KONUŞ, KOD YAZMA" / "TALK FIRST, NO CODE" or "decision pending", do not start implementing — ask the user with your recommendation and rationale (read only the referenced `docs/HISTORY.md` section). If an unfinished council exists (`.council/<dir>/`), close it first. If STATE's active phase ("Active phase/slice" / "Aktif faz/dilim") is the backticked key on its own, `discovery`, `design` or `tech-decision` (the new-project phases; free text that merely contains the word does not count), the next step is to continue with `/memokit:discover`, which resumes at that phase; the talk-first stamp there means "do not code", not "stop". No other STATE gets this routing, and the stamp keeps its full meaning everywhere else.
   **Active parallel run.** If a `.claude/memokit/runs/*/ledger.md` has `status: active` (a run not yet closed; a `status: stopped` or `status: closed` ledger is not resumed), that run is the next step: confirm with the user in one sentence, then continue with `/memokit:parallel`, which resumes from its ledger (its step 1, "Resume first"). Do not re-plan or re-dispatch by hand.
   **Parallel start.** After the checks above (talk-first, unfinished council, active run — a ledger with `status: active`), and only when no run is active: count the remaining tasks of the work STATE points to (the plan file it references, else its own task list). If two or more remain and `parallel.maxCoders` is greater than 1, you start `/memokit:parallel` without asking. Resume does not dispatch an analyst to judge independence; that is step 2 of the parallel skill, and its plan table is what the user approves. Then the announcement and the start happen at step 6, replacing the one-sentence confirmation: steps 3–5 (docs, health, `resume.md`) run first, say in one sentence that you are starting `/memokit:parallel` and do so; the parallel skill's own gates check replaces step 7; plan approval and the decision sweep inside the parallel skill still happen. `parallel.auto` is accepted and ignored. One remaining task, `maxCoders` 1 or a talk-first stamp: no parallel start.
3. **Read only what you need:** the relevant section of the roadmap/patterns docs the project uses, the slice spec/plan. Never read `docs/HISTORY.md` end to end.
4. **Health.** If `sessionStart.healthScript` is configured, report what the opening holds of it, warnings without blocking; where no hook ran it, say that it was not run.
5. **Project steps.** If `.claude/memokit/resume.md` exists, read it and apply it now.
6. **Confirm the plan with the user in one sentence**, then start. When step 2 found two or more remaining tasks, that sentence says you are starting `/memokit:parallel`. If `docs/BACKLOG.md` exists, the sentence also mentions the rows that touch the next step's area or whose trigger, a date or an event, has come; no other backlog output.
   Before that, **run a script** (`<root>`: the project root, `<model>`: your own model id):

   ```bash
   bash "<core>/bin/memokit-upkeep.sh" due --model "<model>" --dir "<root>"
   ```

   A printed line: say in one more line that an upkeep is due and why (`first`: none yet, `model`: none with this model, `age`: 60 days or more), and that "later" silences it for 14 days. On "later":

   ```bash
   bash "<core>/bin/memokit-upkeep.sh" snooze --dir "<root>"
   ```

   Never start it unasked; it changes neither the next step nor its confirmation. An error of `due` is not reported and stops nothing. When `snooze` fails, tell the user in one line that the reminder could not be silenced.
7. **Gates before the first coder slice.** If `.claude/memokit/gates.md` is missing or has no Tier-1 command (a non-empty, non-comment line under `## Tier 1`), the coder would return `BLOCKED: gates.md missing`, so ask the user once (WORKING-MODEL.md §2 format) before delegating: if `.claude/memokit/coder.md` names test commands (a project set up before 0.6.0), recommend moving them into `gates.md` — build and unit tests under `## Tier 1`, integration, container starts, Docker suites, E2E and coverage under `## Tier 2` (an exec into an already running dev container can be Tier 1) — and removing per-slice heavy gates from `coder.md`; otherwise ask for the commands. Write only what the user approves, never guess; commit `gates.md` with a pathspec only if the project tracks its overlays (`git ls-files .claude/memokit` is non-empty).
8. **Don't write code.** In Codex and Antigravity every brief also carries the text of `<core>/procedures/code/agent-override.md`. Delegate to the coder, review with the reviewer (**dispatch a subagent**), each with its role's model from the role table of the session start (`session`: the model the user picked for this session; outside Claude Code: leave the model out of the call); a role missing there is asked before the first subagent. Without a role table in the context, read it with `bash "<core>/bin/memokit-roles.sh" list --dir "<project root>" --tool <tool>` (`<tool>` is the opening's "Tool:" line, else `claude`); only the roles it reports as missing are asked. No role table for this tool: the role step (`<core>/procedures/roles.md`) first, before the first subagent. A reviewer's `ESCALATE: fable`: ask the user first; yes → the review runs again with `model: fable`; no → again with the reviewer role's model (outside Claude Code, ask which model shall look again instead; no answer or a no means the reviewer role's model). Whatever the answer, the brief of the re-run says "do not escalate". An analyst or reviewer whose tool is not this session's tool: read `<core>/procedures/code/external.md` and follow it. Then **run the tests yourself** (WORKING-MODEL.md §3) — a subagent report is a claim.

## Don't
- Read `docs/HISTORY.md` or trawl archives.
- Pass a decision point without asking the user.
- Treat a "TALK FIRST" item as the next step to implement.
