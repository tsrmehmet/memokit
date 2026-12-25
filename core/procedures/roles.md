# Role step (both inits)

`<core>` is the folder that holds this `procedures/` folder. Actions in **bold** and tool names are in `tools.md`,
next to this file. Talk to the user in their language. `<root>` is the project folder, as a full path.

The user chooses which model fills each role. "Choose" writes nothing; "Write" follows the user's yes.

## When

- Init: "Choose" before the config is written, "Write" right after it.
- A configured project (the user says "change the roles", or ran init again): offer the step, and
  change nothing without the user's yes. A config that the opening calls invalid: stop.
  Run "Write" point 1 first and show that table, then do "Choose" for the roles the user wants to change.
  Every other role stays as it is, an external one too.
- Code project with no table for its tool, or a role missing from it: before the first subagent, do "Choose",
  for one missing role only that role, then "Write" the whole table: it needs all three.

## Choose

1. **Run a script**:

   ```bash
   bash "<core>/bin/memokit-worker.sh" detect
   ```

   One JSON object per tool: `installed`, `loggedIn`, `models`, `external`, `why`. A sandbox around your shell makes
   the other tools look logged out: run it outside the sandbox, which the user approves. When it prints no JSON, go on
   with your own models only and say so.
2. Show what is installed and logged in. Name an installed tool that is not logged in, and go on without it. Offer
   another tool only when `loggedIn` and `external` are true; say what `why` says.
3. Propose a table, one row per role with one reason per role. A code project has exactly `analyst`, `coder` and
   `reviewer`, and the coder stays with this session's tool. Start from the proposal /memokit:init names;
   without a list of models see `tools.md`.
   A content project has at most 8 roles, chosen from its work, such as researcher, writer, producer and reviewer
   (names: `a-z`, `0-9` and `-`, a letter first, at most 31 characters). Go by principles:
   - reading-heavy work goes to a cheaper model;
   - review goes to a strong one; a reviewer from another company brings a different eye and its own quota;
   - watching and listening need a model that can do it;
   - say what a choice costs in quota: a stronger model uses this session's quota faster; another tool uses that
     subscription's quota instead.
4. For each external role say which company gets the project's content
   (`claude` is Anthropic, `codex` is OpenAI, `antigravity` is Google), and that it can read the whole project folder except `.git`, `.env*` files and `secrets/` at its top.
   A `secrets/` or `.git` folder deeper down stays readable, for `antigravity` also `.env*` files in `node_modules`. With `web`
   say too that content can leave to the web: search terms, and with `claude` and `antigravity` any address it opens.
   It has no connected services (image or video generators and the like) and no temp folder.
5. **Ask the user** to confirm or change the table.
   Without a yes to an external role, that role stays with the session's own tool.
   In a configured project a role without a yes stays as it was.
   For each external role of a code project **ask the user** for its stand-in, your own tool's model name in
   `fallback` (`false`: none). A `fable` stand-in, or `session` in a session on `fable`, is their yes for it.

## What a row means

- `tool`: `claude`, `codex` or `antigravity`; left out, the session's own. Another tool needs a real model name.
- `model`: `session` is the session's model.
  A role listed as `fable` or `session` is the user's yes for it, also in a session that runs on `fable`.
- A role of your own tool needs a model your subagents can start. In a content project, an exact model they cannot
  start is written with that tool's own name as `tool` (when `external` is true); it then runs through the script.
- `effort` is optional. `for` is one line, at most 80 characters. `web` only where the job needs it: project content can then leave to the web too.
- `"fallback": false` where the session's own model cannot do the work (watching, listening): the job then stays
  open. Ask yourself this for each external role.

## Write

Without a confirmed table, do "Choose" first. `<tool>` is this session's tool.

1. **Run a script**:

   ```bash
   bash "<core>/bin/memokit-roles.sh" list --dir "<root>" --tool <tool>
   ```

   Columns: role, tool, model, effort, web, fallback, for (`-`: empty; web and fallback: 1 yes, 0 no, or the
   stand-in). Exit 1: content project, never chosen; code project, ask for the roles named after `missing:`.
   Other errors: show and stop. Tell the user about each entry it calls bad: its row, if any, is a
   stand-in and not what the user chose.
2. `set` replaces the whole table: keep every listed role that the user did not change, and
   an unchanged default is written too. Copy an entry that the config has from there, not from its row:
   `.roles.<tool>` in `.memokit/config.json` (content project) or `.claude/memokit.json` (code project; an old
   `claude` table is `.roles` itself). In a code project an external entry with `fallback` true or left out gets
   its row's stand-in.
   For a bad entry **ask the user** what it shall be; never write its stand-in or leave it out without their yes.
   Write the table as one JSON object, role to `{"tool", "model", "effort", "for", "web", "fallback"}` (web and
   fallback: `true` or `false`; external in a code project: `fallback` a model name or `false`), into a new file in
   a temporary folder (`{}`, content project only: the user wants no roles). Then **run a script**:

   ```bash
   bash "<core>/bin/memokit-roles.sh" set --dir "<root>" --tool <tool> "<table file>"
   ```

   Exit 4: correct what it names and run again. From now on use the new table, not the opening's.
3. Content project only. It adds the orchestrator block to `AGENTS.md` and
   creates the missing rule and docs files: tell the user which, and fill their placeholders as step 8 of `init.md` says.

   ```bash
   bash "<core>/bin/memokit-content-init.sh" scaffold "<root>"
   ```
