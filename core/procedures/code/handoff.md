# Handoff — session close ritual

`<core>` is the memokit folder that holds `procedures/`. Actions in **bold** and tool names are in `<core>/procedures/tools.md`; a `/memokit:<skill>` here is started as **start a skill** says.

Goal: the next session reads `docs/STATE.md` and, when the user only says "devam et"/"continue", continues **without asking anything and without dropping any work**. Talk to the user in the project `language` (`.claude/memokit.json`).

## Steps

1. **Live background work.** Before anything else, list what is still running and show the list to the user: subagents this session started that have not reported (**list running jobs**) and background shells this session started (the same row; **load a deferred tool** first, and skip what does not exist).
   - A running agent is waited for, never stopped. Do not stop it and do not send it a "stop" message. Waiting means waiting until the agent reports its end by itself (Claude Code: the task's notification); do not poll. While waiting, dispatch nothing new.
   - Every finished agent's report is folded into STATE before the commit, as a handoff-table row (step 4) — including agents that finished earlier in the session whose result was never acted on.
   - A background shell that ends by itself (tests, a build) is waited for and its result recorded. A long-running one (dev server, watcher) is closed by the handoff: STATE gets the line "restart next session: <command> (in <dir>)", then **stop a background job** (**load a deferred tool** first). A shell the user asked to keep stays running; the reply carries one line per such shell that starts with `kept running at user's request: <command>` (a list dash or backticks before it are fine; the phrase mid-sentence does not count), and STATE lists it as `kept running at user's request: <command> (in <dir>)`. If unsure which kind a shell is, or whether the user wants one kept, ask the user once for all shells together. Agents are unchanged: waited for, never stopped. A process started detached (`nohup`; Claude Code: WORKING-MODEL.md §7) is not a background task of the session and is left alone.
   - An agent still unfinished after 30 minutes of waiting (counted from the start of the wait): ask the user (Claude Code: the push-on-wait rule of WORKING-MODEL.md §2 applies) and keep waiting. Never stop it yourself.
   - An agent that returns `NEEDS_DECISION` or `BLOCKED` during the wait is not answered on the user's behalf: it becomes a talk-first row ("TALK FIRST, NO CODE" / "ÖNCE KONUŞ, KOD YAZMA", step 4).

2. **Collect what changed.**
   ```bash
   git log --oneline -10
   git status --short
   ```
   Also sweep the **conversation**: decisions, preferences, scope changes, "later" items agreed with the user but not yet written anywhere. They exist only in this context — unwritten, they are lost. Anything deferred this session ("deferred"/"ertelendi") gets a row in `docs/BACKLOG.md` (date | item | why deferred | until when / trigger | source; what counts as deferred: `<core>/procedures/records.md`); a row whose work was done this session is removed, and the commit says so.

   **Active parallel run.** If any `.claude/memokit/runs/*/ledger.md` has `status: active` (a run not yet closed; a `status: stopped` or `status: closed` ledger is not routed to — its lanes are ordinary leftovers): wait for the agents that are running (step 1), dispatch nothing new, run no queued merge, then update the ledger with each lane's real state — before the STATE commit. The ledger is git-ignored and local: leave it on disk, never `git add -f` it; STATE.md is what the commit carries. STATE.md names the run id and each lane's state, and its single next step is "Resume run <id> with /memokit:parallel" (`/memokit:parallel` resumes from the ledger). During handoff never remove a worktree or branch and never run Tier 2.

3. **Rewrite `docs/STATE.md`**, keeping its template and order: last updated date (its "last updated" line also names the tool that wrote it: the name in the value table row "tool name in the `Left by:` line of STATE" of `<core>/procedures/tools.md`, for the opening's "Tool:" line, else `claude`) · active phase/slice · **the single next step** (one sentence; if unclear write "decision pending: …") · open questions/blockers · recent work commits · environment (test counts from a real run, branch) · where things are (short). No narrative history — that goes to `docs/HISTORY.md` (create it if missing). Rule: while the phase is `discovery`, `design` or `tech-decision`, keep the backticked phase key under "Active phase/slice" / "Aktif faz/dilim" and the talk-first stamp in "Next step": resume and `/memokit:discover` route on them.

4. **PRINT THE HANDOFF TABLE** in the reply, before trimming and committing.

   | # | Work item | Next session can start without asking? | Written where |
   |---|---|---|---|

   One row per handed-over item: unfinished work, uncommitted changes, pending subagent results, pending council syntheses, unwritten decisions from step 2, `docs/BACKLOG.md` rows added/closed this session (a backlog row is answered by its trigger, not stamped). A row is NO when the next session would have to ask, an option is unchosen, or the user did not approve its cost/time. Stamp every NO row **"TALK FIRST, NO CODE" / "ÖNCE KONUŞ, KOD YAZMA"** in STATE; its options, with costs and your recommendation, go to `docs/HISTORY.md`, referenced from STATE. With nothing to hand over, one row says so.

5. **Enforce the ceiling.** `docs/STATE.md` ≤ 150 lines and ≤ 5 KB (`wc -l -c docs/STATE.md`). Move overflow to the end of `docs/HISTORY.md`; no handoff-table row may lose its trace. If `sessionStart.healthScript` is set in `.claude/memokit.json`, also run it with `--full`, unless the session start reported it outside the project root (then tell the user instead).

6. **Durable records.** Decisions (`docs/DECISIONS.md`) and new code traps (`docs/PATTERNS.md`) are written as `<core>/procedures/records.md` says. Same correction from the user twice → `docs/LESSONS.md`; a third time → promote to a CLAUDE.md rule or hook. Create `docs/LESSONS.md` only if the project already uses it; `docs/BACKLOG.md` is created on first need. Progress never goes to Claude memory — that is STATE's job; memory is for durable, project-wide facts only. In Claude Code only (no "Tool:" line in the opening, or it says `claude`): run `/memokit:learn` when the session had corrections or repeated denies.

7. **Project steps.** If `.claude/memokit/handoff.md` exists, read it and apply its steps now (e.g. ticket transitions, roadmap updates).

8. **Commit.**
   ```bash
   git add docs/ && { [ ! -d .council ] || git add .council/; }
   git commit -m "docs(state): <active work> — next: <single step>"
   ```

9. **Refresh the code graph** — only if `.claude/memokit.json` has `graph`, and only in Claude Code, Copilot and Grok Build: **run a script**, the graph command of the entry (the skill that sent you here). In Codex and Antigravity it is not refreshed: one line of the reply says that the next handoff from Claude Code does it.
   It runs after the commit so the graph and its marker describe the committed code. When no commit touched `graph.root` since the last refresh it does nothing; otherwise it re-extracts code only (AST, no LLM). A non-zero exit does not fail the handoff — the graph is derived data and can be rebuilt — but show its output as a warning in step 10 and flag it in step 11. Never pass `--force` or edit `graphify-out/` by hand to make it pass.

10. **VERIFY BY MEASURING** (WORKING-MODEL.md §3) and show the output to the user:
   ```bash
   git status --short                               # must be empty
   wc -l -c docs/STATE.md                           # within the ceiling
   git log --oneline -5                             # STATE's commit list is not stale
   git log -3 --format='%an %s' -- docs/STATE.md    # no unexpected author
   ```
   plus the health script with `--full` and `echo "exit=$?"` if configured, and the `graph-exit` line from step 9 if it ran (a warning, not a failed check). Then answer YES/NO for each: live background agents or shells left? (must be NO; only shells the user asked to keep, each with its `kept running at user's request` reply line, do not count). Every deferred item has a backlog row? (must be YES: every "deferred"/"ertelendi" in this session's decisions and every `deferred` decision-list row is in `docs/BACKLOG.md`; count them, do not recall. Go through the designs, plans and decisions committed since the "last updated" date that STATE had at the opening, not only through the conversation.); every NO row stamped and its options in HISTORY? every unwritten decision from step 2 now in a file? next step unambiguous when read with fresh eyes? test numbers from a real run, not an agent claim? any red test / half-done work / unexplained finding hidden? (must be NO).

   **Stats and saving line are Claude Code only:** both read Claude Code's transcripts. When the opening's "Tool:" line names another tool, leave out both (the stats script would print another session's numbers).

   **Session stats.** Print one line for the user — context at the end, output tokens, tool calls (top 5), hook denies, subagent dispatches; no currency (**run a script**, the stats command of the entry).

   Without an argument it reads this session's transcript, `~/.claude/projects/<slug>/$CLAUDE_CODE_SESSION_ID.jsonl` (the script's shell environment carries `CLAUDE_CODE_SESSION_ID`; the script looks the id up in every project folder), and falls back to the newest `.jsonl` in the project's own folder (`<slug>` = the project path with every character outside `A-Za-z0-9` turned into `-`). If that picks the wrong file, pass the path as the argument of the same command. Show the line as printed; STATE.md gets none of it (nor HISTORY or the commit). A stats failure does not fail the handoff: show its message and go on — it is not one of the measurements above.

   **Saving line.** For the final text, before the closing sentence (`<lang>`: `tr` for Turkish, else `en`; `<n>`: the external model runs this session started):
   ```bash
   bash "<core>/bin/memokit-saving.sh" --tool claude --session "$CLAUDE_CODE_SESSION_ID" --lang <lang> --external <n>
   ```
   The line is context kept out of the session, never tokens saved. Show it as printed; STATE.md gets none of it. When it prints nothing, say nothing about it; it is not one of the measurements above.

   **Order of the final turn.** When the measurements and the stats line are done, do step 11 first (the push, or the no-tool line), then write the final text: it begins with the handoff table of step 4, updated (copied there again), then the summary of the outputs, the closing summary, and the closing sentence below as the very last line of the reply. Nothing follows it.

   **Only if every measurement passes**, say exactly (project language): tr — *"Handoff güncel, sonraki oturumda 'devam et' demen yeterli."*; en — *"Handoff is up to date — just say 'continue' in the next session."* It is the last line of the reply, after the closing summary. No hedging ("probably", "I think"). If anything fails, do **not** say it is up to date: state what is missing, fix it, re-measure; a handoff that stays incomplete ends the final text with `Handoff TAMAMLANAMADI: <what failed>` (tr) / `Handoff NOT complete: <what failed>` (en) instead of the sentence.

   Closing summary (before that sentence): what finished, what remains, the single next step, open blockers.

11. **Notify the user's phone.** The user may have walked away — always assume so when the context-budget hook started this handoff. Do this before the final text of step 10: **notify the phone** (**load a deferred tool** first). With such a tool, send ONE line, under 200 characters, no markdown, with `status: "proactive"`, reflecting the final outcome of step 10 (`<TAG>` = `project.tag`):
    - passed — tr: `[<TAG>] Handoff hazır — yeni oturum aç, 'devam et' de. Sıradaki: <single next step>` · en: `[<TAG>] Handoff ready — open a new session and say 'continue'. Next: <single next step>`
    - failed — tr: `[<TAG>] Handoff TAMAMLANAMADI: <what failed>` · en: `[<TAG>] Handoff NOT complete: <what failed>`
    - append ` · grafik uyarısı` / ` · graph warning` when step 9 exited non-zero.

    Without such a tool: write the line of that row in the project language instead, before the final text; the Stop hook accepts that line in place of the push. Where the row says `skip`, write nothing for this step.

    The tool itself skips the push when the user is at the terminal and pushes to the phone when Remote Control is connected. A "not sent" result is expected — do not retry and do not mention it to the user.

## Don't
- Embed derived numbers (line/byte counts, "N×") in documents — write the threshold and the command instead.
- Grow STATE. The ceiling is not negotiable.
- Mark unfinished work as finished; hide red tests.
- Skip the handoff table.
- Write anything from secret folders into STATE/HISTORY/commit messages.
