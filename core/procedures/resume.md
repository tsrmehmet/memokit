# Resume (content project)

`<core>` is the folder that holds this `procedures/` folder. Actions in **bold** and `<tool>` are in `tools.md`,
next to this file. Talk to the user in the project's language.

## Steps

`<root>` is the nearest folder at or above `<folder>` that holds `.memokit/config.json`; `docs/` is under it.

1. **Run a script** and use what it prints, even when your context already holds an opening text: another tool may have
   handed off since. Never do this between `begin-write` and `verify` of a handoff (finish the handoff first): it voids
   the `begin-write`.

   ```bash
   bash "<core>/bin/memokit-state.sh" open --tool <tool> --dir "<folder>" --session "<session id>"
   ```

   - `<folder>`: the folder this session works in.
   - `<session id>`: if your context has a `Session key:` line, in the newest one the part after `claude-`, `codex-` or `antigravity-`. Otherwise your
     session id; if you do not know it, the current date and time as digits.
   - Exit 3: this is not a content project. Say so and stop.
   - Exit 4: `.memokit/config.json` is invalid. Tell the user the line it printed and stop.
2. If it lists files under "Read these before working", or names an `AGENTS.md` to read, read them.
3. If it says the STATE was cut, read `docs/STATE.md`.
4. If it says there is no recorded state, or the STATE could not be read, tell the user and **ask the user** what to
   work on. Stop here.
5. Tell the user in one or two sentences who left the state, when, and what the next step is. Then **run a script**,
   with your own model id as `<model>`:

   ```bash
   bash "<core>/bin/memokit-upkeep.sh" due --model "<model>" --dir "<root>"
   ```

   A printed line: tell the user in one line that an upkeep is due and why (`first`: none yet, `model`: none with this
   model, `age`: 60 days or more), and that "later" silences it for 14 days. On "later":

   ```bash
   bash "<core>/bin/memokit-upkeep.sh" snooze --dir "<root>"
   ```

   Never start it unasked. It changes neither the next step nor its confirmation. An error of `due` is not reported and stops nothing. When `snooze` fails, tell the user in one line that the reminder could not be silenced.
6. If the next step needs the user's yes, **ask the user**. Do not do it. A yes that STATE reports from another
   session does not count; spending money or credits, publishing and uploading always need a new one.
7. Otherwise start the next step; its jobs are handed out as `delegate.md`, next to this file, says. But if the printed `Left by:` line is the same as in the opening this session already
   had and you have worked since, go on with that work instead of starting that step again.
