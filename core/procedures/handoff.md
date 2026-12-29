# Handoff (content project)

`<core>` is the folder that holds this `procedures/` folder. Actions in **bold**, `<tool>` and tool names are in
`tools.md`, next to this file. Talk to the user in the project's language.

- `<folder>`: the folder this session works in.
- `<root>`: the nearest folder at or above `<folder>` that holds `.memokit/config.json`. Every `docs/` path below
  is under `<root>`.
- `<key>`: the value of the `Session key:` line in the newest opening text. If your context has none, do not run
  `open` now; make `<tool>-` plus the date and time as 12 digits once, and use it in every command of this handoff.

A handoff never writes `docs/STATE.md` itself: it writes the draft whose path step 3 prints, and only step 8 turns
the draft into `docs/STATE.md`. Do not write the draft before step 3 has succeeded. Never open `secrets/`, `.env*` or key files.

## Steps

1. **List running jobs** and show them to the user. Wait for the ones that end by themselves and keep their results.
   For one that does not end by itself, **ask the user** whether it keeps running.
   List the job folders left in `<root>/.memokit/work/` to the user. Remove one only with the user's yes; what stays goes
   into STATE with its path.
   The brief, report and log files beside a job folder belong to it: list and remove them together, only with the user's yes.
2. Go through the conversation and collect what is not written down yet: decisions, lessons, preferences, things put
   off, approvals, exact paths and ids.
3. **Run a script**:

   ```bash
   bash "<core>/bin/memokit-state.sh" begin-write --dir "<folder>" --key <key>
   ```

   - Exit 0: go on; it printed the path of this session's draft. If it printed `last verified STATE kept as`, read
     that file and carry over what STATE lacks.
   - `this session's earlier draft is kept as` (whenever step 3 runs): read that backup and `docs/STATE.md`, which may
     be newer, and carry over what is still true into the new draft. Never copy the old draft back unread.
   - Exit 5 with a command that ends in `--merged`: this session has not seen what is in STATE now. Read
     `docs/STATE.md` if it exists and work out the merge in your head; do not write yet. Run the printed command
     exactly. Go on only if it exits 0: do steps 4 and 5, writing the merged content to the draft, and show the user
     the merged STATE before step 8. Otherwise write nothing and go to step 10 with its reason.
   - Exit 5 without a command, or exit 3, 4 or 6: write nothing. The handoff is not complete: go to step 10 with the
     reason it printed.
4. Append to the end of `docs/HISTORY.md`, under a dated heading, the older text that will not fit in STATE.
5. Write STATE to the draft, at the path step 3 printed, never to `docs/STATE.md`: at most 5120 bytes. The first
   three lines are exactly:

   ```
   # STATE
   Left by: <tool name> · YYYY-MM-DD HH:MM
   Next step: <one sentence>
   ```

   - Take the date and time from the computer's clock (**run a script**: `date '+%Y-%m-%d %H:%M'`).
   - Then these headings: Waiting for the user, Work in progress (exact paths and ids), Running jobs, Where things are.
   - If the next step needs the user's yes, say so in the `Next step:` line.
   - Write an approval with its date and scope. Write that an approval to spend money, publish or upload must be
     asked again.
6. Write each new durable decision (`docs/DECISIONS.md`) as `records.md`, next to this file, says. Add a row for each
   lesson of this project to `docs/LESSONS.md` (date, lesson).
7. If the opening named a brain folder and a lesson would help other projects too, **ask the user** whether it
   belongs there. On yes, follow the rules in the brain folder's `AGENTS.md`. Write no secrets there.
8. **Run a script**:

   ```bash
   bash "<core>/bin/memokit-state.sh" verify --dir "<folder>" --key <key>
   ```

   - Exit 0: the handoff is complete.
   - `docs/STATE.md changed since this session's begin-write`: another session, tool or person wrote it; do not
     write yet. Read `docs/STATE.md` and run the printed `--merged` command (it moves your draft to the backup it
     names). Only if it exits 0, write the merge of the two versions to the draft, show it to the user, then verify again. Otherwise write nothing and go to
     step 10 with its reason.
   - `docs/STATE.md does not exist any more`: tell the user, run the printed `--merged` command, write the draft
     again with the time of now (your earlier text is in the backup it names), then verify again.
   - `there is no draft at`: write STATE to the path it names, then verify again.
   - Other exit 6 lines: fix what each line says (in the draft), then verify again. If it says the backup is
     missing, run step 3 again and write the draft anew.
   - If you cannot fix it, the handoff is not complete.
9. Commit `docs/` only if the project is a git repository and the user's rules allow it. Never create a repository.
10. **Notify the phone** with one short line: handoff ready and the next step, or what failed.
11. **Run a script** for the saving line:

    ```bash
    bash "<core>/bin/memokit-saving.sh" --tool <tool> --session <session id> --lang <lang> --external <n>
    ```

    `<session id>`: `<key>` without its `<tool>-`. `<lang>`: `tr` for Turkish, else `en`. `<n>`: the external
    model runs this session started. The line is context kept out of the session, never tokens saved. Show it as
    printed before the closing sentence. When it prints nothing, say nothing about it.
12. Tell the user what is done, what is left and the next step. Then end the reply with one sentence, in the
    project's language. Only when verify exited 0:

    - tr: `Handoff güncel, sonraki oturumda 'devam et' demen yeterli.`
    - en: `Handoff is up to date — just say 'continue' in the next session.`

    Otherwise, with what failed:

    - tr: `Handoff TAMAMLANAMADI: <reason>`
    - en: `Handoff NOT complete: <reason>`
