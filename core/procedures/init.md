# Init (content project)

`<core>` is the folder that holds this `procedures/` folder. Actions in **bold** and tool names are in `tools.md`,
next to this file. Talk to the user in their language. `<folder>` is the project folder, as a full path.

Rules for the whole run:

- Never open, move or list the contents of `secrets/`, `.env*` or key files.
- Init never spends money, uploads, publishes or creates a git repository.
- Write nothing in the project before the user approves the table.
- On a non-zero exit, show the output and stop, unless a step below says what to do.

## Steps

1. **Run a script**:

   ```bash
   bash "<core>/bin/memokit-content-init.sh" inventory "<folder>"
   ```

   - `codeProject` true: a code project. Say so, where those are set up (`tools.md`), and stop.
   - `configured` true and work is unfinished (placeholders such as `{{NAME}}` left, `AGENTS.md` or a `docs/` file
     of step 6 is missing (not `docs/DECISIONS.md` when `docs/decisions/` holds files: `records.md`), or old files of the table still
     there): say so. With the user's yes, show the table again as in step 3, then go on at step 6. If a `.memokit/backup/init-*` folder exists, it is `<backup folder>`; ask before
     changing a file that differs from its copy by the rule of step 4. Without one, run step 4 first when the table
     changes or removes an existing file; otherwise there is no `<backup folder>` and step 9 is skipped.
   - `configured` true otherwise: it is already set up. Say so and
     offer to change the roles (`roles.md`, next to this file); change nothing without the user's yes.
     Also offer the skill proposal of `skills.md` (propose, install, record; no graphify), unless the config is
     invalid. Commit only if the user asks.
   - Otherwise, unless the kind is already answered:
     `git` true: say in one line that you take a folder with git as a code project and that the user can correct this.
     `git` false: **ask the user** which kind it is, and recommend `recommend`.
     For a code project follow "Code projects" in `tools.md` and stop.
2. Read the files in `files`. **Ask the user** for the project name, a tag (2 to 10 capital letters or
   digits, letter first), the language (`tr` or `en`) and which `parentRules` files to share. Then
   do "Choose" of `roles.md`.
3. Show a plan table (source → target) with one row per existing and new file:
   - Rules for every tool move to `AGENTS.md` (at most 24000 bytes; longer material goes to files under `docs/`
     that `AGENTS.md` names).
   - `CLAUDE.md` becomes the line `@AGENTS.md` plus rules that only that tool needs.
   - State, lessons and history go to the same names under `docs/`; decisions as step 7 says.
   - `docs/STATE.md` always starts with the three fixed lines of step 5 in `handoff.md`, whether it is kept, moved
     or split. Adding them is a row of the table.
   - A STATE over 5120 bytes: rewrite the current part in `docs/STATE.md`, move the full old text to
     `docs/HISTORY.md`.
   - An existing regular `AGENTS.md` without the block gets the orchestrator block (about 700 bytes; they count toward the 24000).
   - Every line to drop, with the reason. Every old file to remove.

   **Ask the user** to approve the table. Without a yes, stop.
4. If the table changes or removes an existing file, **run a script** first, with one quoted
   name per such file. memokit's own template, still unchanged (the block aside), is no existing file: never back it up.
   Unchanged means equal to the file of the same name in `<core>/templates/`; in doubt back it up.

   ```bash
   bash "<core>/bin/memokit-content-init.sh" backup "<folder>" "<file>"
   ```

   It prints `<backup folder>`. Before first changing or removing a file, compare it with its copy there (`cmp`).
   If it differs, stop and tell the user: another session may be working here.
   In `AGENTS.md` the block between the `memokit:orchestrator` markers, with the line break and empty line before it, is no difference.
5. Write the config to a new file in a temporary folder:

   ```json
   {"version":1,"kind":"content","project":{"name":"<name>","tag":"<TAG>"},"language":"<tr or en>","sharedRules":[]}
   ```

   `sharedRules`: the paths chosen in step 2. Then **run a script**:

   ```bash
   bash "<core>/bin/memokit-content-init.sh" write-config "<folder>" "<config file>"
   ```
6. **Run a script**. It creates the missing files and puts the orchestrator rules into `AGENTS.md`:

   ```bash
   bash "<core>/bin/memokit-content-init.sh" scaffold "<folder>"
   ```

   Then do "Write" of `roles.md` (point 3 is this step).
7. Carry out the approved table. Copy old lines word for word; do not rephrase them. An old decisions file takes the
   place of the empty index as a whole and goes on in its own way. Other old decision lines are written as `records.md` says. Keep the `memokit:orchestrator`
   block of `AGENTS.md` as it is.
   If step 6 said that `AGENTS.md` is a link and the table made it a real file, run step 6 again.
8. In each created file fill the placeholders: `{{NAME}}` project name, `{{ABOUT}}` the project in one or two
   sentences, `{{TOOL}}` your tool, `{{DATE}}` date and time, `YYYY-MM-DD HH:MM`, `{{NEXT_STEP}}` one
   sentence.
9. Only with a backup: put the lines the user agreed to drop, as they were, one per line, in
   `.memokit/init-dropped.txt` (never inside `.memokit/backup/`). Then **run a script** (without the last
   argument if nothing is dropped):

   ```bash
   bash "<core>/bin/memokit-content-init.sh" check-lines "<folder>" "<backup folder>" "<folder>/.memokit/init-dropped.txt"
   ```

   Show the user the output; it is empty when no line is lost. Exit 6: each `file:line: text` line is
   lost: put it in its new file, or drop it only with the user's yes. Fix what other lines say, then check again.
10. Remove an old file only if the table says so and the check passed.
11. First do "Propose", "Install" and "Record" of `skills.md`, next to this file; a command that fails there does not
    stop init. Then tell the user what was created, changed, installed and dropped, and where any backup is.
