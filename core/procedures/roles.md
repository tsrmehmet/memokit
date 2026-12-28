# Role step (both inits)

`<core>` is the folder that holds this `procedures/` folder. Actions in **bold** and tool names are in `tools.md`,
next to this file. Talk to the user in their language. `<root>` is the project folder's full path.

The user chooses each role's model. "Choose" writes nothing; "Write" follows the user's yes.

## When

- Init: "Choose" before the config is written, "Write" right after.
- A configured project (the user says "change the roles" or reruns init): offer the step;
  change nothing without the user's yes. A config that the opening calls invalid: stop.
  Show "Write" point 1's table first, then do "Choose" for the roles the user wants to change.
  Every other role stays as it is, an external one too.
- Code project with no table for its tool, or a role missing from it: before the first subagent, do "Choose",
  for one missing role only that role, then "Write" the whole table: it needs all three.

## Choose

1. **Run a script**:

   ```bash
   bash "<core>/bin/memokit-worker.sh" detect
   ```

   One JSON object per tool: `installed`, `loggedIn`, `models`, `external`, `why`. A sandbox around your shell makes
   the other tools look logged out: run it outside the sandbox. That needs an approval, which the tool may give
   itself without asking the user. When it prints no JSON, use only your own models and say so.
2. Show what is installed and logged in. Name an installed tool that is not logged in, and go on without it.
   Offer another tool only when the user asks for one, and only when `loggedIn` and `external` are true; say what `why` says.
3. Propose a table with one reason per role. A code project has exactly `analyst`, `coder` and
   `reviewer`, and the coder stays with this session's tool. Start from `role-suggestions.md`, next to this file;
   without a list of models see `tools.md`. Show one table and one recommendation, short;
   where the tool has levels, ask the effort with the model.
   With `<tool>` `codex` or `antigravity`, say once in this step what "The approval switch" there says.
   A content project has at most 8 roles, from its work, such as researcher, writer, producer and reviewer
   (names: `a-z`, `0-9` and `-`, a letter first, at most 31 characters). Its principles stand in
   `role-suggestions.md`. Say what a choice costs in quota.
4. For each external role say which company gets the project's content
   (`claude` is Anthropic, `codex` is OpenAI, `antigravity` is Google), and that it can read the whole project folder except `.git`, `.env*` files and `secrets/` at its top.
   A `secrets/` or `.git` folder deeper down stays readable, for `antigravity` also `.env*` files in `node_modules`. With `web`
   say too that content can leave to the web: search terms, and with `claude` and `antigravity` any address it opens.
   It has no connected services (image, video generators etc.) and no temp folder.
5. **Ask the user** to confirm or change the table.
   Without a yes to an external role, that role stays with the session's own tool.
   In a configured project a role without a yes stays as it was.
   For each external role of a code project **ask the user** for its stand-in, your own tool's model name in
   `fallback` (`false`: none). A `fable` stand-in, or `session` in a session on `fable`, is their yes for it.

## What a row means

- `tool`: `claude`, `codex` or `antigravity`; left out, the session's own. Another tool needs a real model name.
- `model`: `session`: the session's model.
  A role listed as `fable` or `session` is the user's yes for it, also in a session that runs on `fable`.
- A role of your own tool needs a model your subagents can start. In a content project, an exact model they cannot
  start is written with that tool's own name as `tool` (when `external` is true) and runs through the script.
- `effort` is optional. `for` is one line, at most 80 characters. `web` only where the job needs it: project content can then leave to the web too.
- `"fallback": false` where the session's own model cannot do the work (watching, listening): the job stays
  open. Check this for each external role.

## Write

Without a confirmed table, do "Choose" first. `<tool>` is this session's tool.

1. **Run a script**:

   ```bash
   bash "<core>/bin/memokit-roles.sh" list --dir "<root>" --tool <tool>
   ```

   Columns: role, tool, model, effort, web, fallback, for (`-`: empty; web and fallback: 1 yes, 0 no, or the
   stand-in). Exit 1: content project, never chosen; code project, ask for those named after `missing:`.
   Other errors: show and stop. Tell the user each entry it calls bad: its row, if any, is a
   stand-in, not the user's choice.
2. `set` replaces the whole table: keep every listed role that the user did not change, and
   an unchanged default is written too. Copy an entry that the config has from there, not from its row:
   `.roles.<tool>` in `.memokit/config.json` (content project) or `.claude/memokit.json` (code project; an old
   `claude` table is `.roles` itself). In a code project an external entry with `fallback` true or left out gets
   its row's stand-in.
   For a bad entry **ask the user** what it shall be; never write its stand-in or leave it out without their yes.
   Write the table as one JSON object, role to `{"tool", "model", "effort", "for", "web", "fallback"}` (web and
   fallback: `true` or `false`; external in a code project: `fallback` a model name or `false`), into a new file
   in a temporary folder (`{}`, content project only: no roles wanted). Then **run a script**:

   ```bash
   bash "<core>/bin/memokit-roles.sh" set --dir "<root>" --tool <tool> "<table file>"
   ```

   Exit 4: fix what it names, run again. Use the new table, not the opening's.
3. Content project only: adds the orchestrator block to `AGENTS.md` and
   creates the missing rule and docs files: tell the user which; fill their placeholders per step 8 of `init.md`.

   ```bash
   bash "<core>/bin/memokit-content-init.sh" scaffold "<root>"
   ```
4. Project set up earlier, `<tool>` had no table: offer it once the installed skills `docs/DECISIONS.md` names (`skills.md`, "Install").
