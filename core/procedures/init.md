# Init (content project)

`<core>` is the folder that holds this `procedures/` folder. Actions in **bold** and tool names are in `tools.md`,
next to this file. Talk to the user in their language. `<folder>` is the project folder, as a full path.

Rules for the whole run:

- Never open, move or list the contents of `secrets/`, `.env*` or key files.
- Init never spends money, uploads or publishes, and never creates a git repository.
- Write nothing in the project before the user approves the plan table.
- When a command exits non-zero, show its output and stop, unless a step below says what to do.

## Steps

1. **Run a script**:

   ```bash
   bash "<core>/bin/memokit-content-init.sh" inventory "<folder>"
   ```

   - `codeProject` true: this is a code project. Say so, and where code projects are set up (`tools.md`), and stop.
   - `configured` true and work is unfinished (placeholders such as `{{NAME}}` left, `AGENTS.md` or a `docs/` file
     of step 6 is missing, or old files of the table still there): say so. With the user's yes, show the table again as
     in step 3, then go on at step 6. If a `.memokit/backup/init-*` folder exists, it is `<backup folder>`; ask before
     changing a file that differs from its copy by the rule of step 4. Without one, run step 4 first when the table
     changes or removes an existing file; otherwise there is no `<backup folder>` and step 9 is skipped.
   - `configured` true otherwise: it is already set up. Say so and
     offer to change the roles (`roles.md`, next to this file); change nothing without the user's yes.
     Also offer the skill proposal of `skills.md` (propose, install, record; no graphify), unless the config is
     invalid. Commit only if the user asks.
   - Otherwise, unless the kind is already answered:
     `git` true: say in one line that you take a folder with git as a code project and that the user can correct this.
     `git` false: **ask the user** which kind it is, and recommend `recommend`.
     For a code project follow "Code projects" in `tools.md` and stop here.
2. Read the files that `files` lists. **Ask the user** for the project name, a tag (2 to 10 capital letters or
   digits, starting with a letter), the language (`tr` or `en`) and which `parentRules` files to share. Then
   do "Choose" of `roles.md`.
3. Show a plan table (source → target) with one row per existing file and per new file:
   - Rules for every tool move to `AGENTS.md` (at most 24000 bytes; longer material goes to files under `docs/`
     that `AGENTS.md` names).
   - `CLAUDE.md` becomes the line `@AGENTS.md` plus rules that only that one tool needs.
   - State, lessons, decisions and history go to the same names under `docs/`.
   - `docs/STATE.md` always starts with the three fixed lines of step 5 in `handoff.md`, whether it is kept, moved
     or split. Adding them is a row of the table.
   - A STATE over 5120 bytes: the current part is rewritten in `docs/STATE.md`, the full old text goes to
     `docs/HISTORY.md`.
   - An existing regular `AGENTS.md` without the block gets the orchestrator block (about 700 bytes; they count toward the 24000).
   - Every line to drop, with the reason. Every old file to remove.

   **Ask the user** to approve the table. Without a yes, stop.
4. If the table changes or removes an existing file, **run a script** before changing anything, with one quoted
   name for each such file. memokit's own template, still unchanged (the block aside), is no existing file: never back it up.
   Unchanged means equal to the file of the same name in `<core>/templates/`; in doubt back it up.

   ```bash
   bash "<core>/bin/memokit-content-init.sh" backup "<folder>" "<file>"
   ```

   It prints `<backup folder>`. Before you first change or remove a file, compare it with its copy there (`cmp`).
   If it differs, stop and tell the user: another session may be working here.
   In `AGENTS.md` the block between the `memokit:orchestrator` markers, with the line break and empty line before it, is no difference.
5. Write the config to a new file in a temporary folder:

   ```json
   {"version":1,"kind":"content","project":{"name":"<name>","tag":"<TAG>"},"language":"<tr or en>","sharedRules":[]}
   ```

   `sharedRules` holds the paths chosen in step 2. Then **run a script**:

   ```bash
   bash "<core>/bin/memokit-content-init.sh" write-config "<folder>" "<config file>"
   ```
6. **Run a script**. It creates the files that are missing and puts the orchestrator rules into `AGENTS.md`:

   ```bash
   bash "<core>/bin/memokit-content-init.sh" scaffold "<folder>"
   ```

   Then do "Write" of `roles.md` (its point 3 is this step).
7. Carry out the approved table. Copy old lines word for word; do not rephrase them. In `AGENTS.md` keep the block
   between the `memokit:orchestrator` markers as it is.
   If step 6 said that `AGENTS.md` is a link and the table made it a real file, run step 6 again.
8. In every created file replace the placeholders: `{{NAME}}` project name, `{{ABOUT}}` one or two sentences about
   the project, `{{TOOL}}` your tool name, `{{DATE}}` date and time as `YYYY-MM-DD HH:MM`, `{{NEXT_STEP}}` one
   sentence.
9. Only when there is a backup: put the lines the user agreed to drop, as they were, one per line, in
   `.memokit/init-dropped.txt` (never inside `.memokit/backup/`). Then **run a script** (leave out the last
   argument if nothing is dropped):

   ```bash
   bash "<core>/bin/memokit-content-init.sh" check-lines "<folder>" "<backup folder>" "<folder>/.memokit/init-dropped.txt"
   ```

   Show the output to the user; it prints nothing when no line is lost. Exit 6: a line of the form
   `file:line: text` is lost, so put it in its new file, or drop it only with the user's yes. For any other line, fix
   what it says. Then run the check again.
10. Remove an old file only if the approved table says so and the check passed.
11. First do "Propose", "Install" and "Record" of `skills.md`, next to this file; a command that fails there does not
    stop init. Then tell the user what was created, changed, installed and dropped, and where the backup is, if there is
    one.
