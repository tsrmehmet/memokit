# Delegate (content project)

`<core>` is the folder that holds this `procedures/` folder. Actions in **bold** and tool names are in `tools.md`,
next to this file. Talk to the user in the project's language. `<root>` is the project folder.

## Who does what

1. This session plans, hands out, checks and talks to the user. A job goes to a role of the role table in the
   opening. A job that fits no role goes to a subagent of your own with the session's model, except as "Fable" says.
2. **Do it yourself** only when describing the job takes longer than doing it, when it depends on this
   conversation, or when it is state, handoff or a question to the user.
3. Do not read large output into the session: a worker reads it and returns the finding.
4. Run jobs in parallel when they share no output and neither needs the other's result: at most three at once.
   Decide yourself and say so in one line.
5. A brief holds the goal, why it is needed, what counts as done (a check, a length, a form or a source per claim),
   the inputs as paths, the output folder, the limits, the user's decisions that matter and the form of the answer.
   A worker returns a short summary and paths, never the whole material.
   Every brief tells the worker: do this job yourself, start no subagents.
6. Each job has its own job folder, `<root>/.memokit/work/<date>-<job>/`. The worker writes only there.
   One exception, for your own subagents only: a project script that writes to fixed paths. The brief names those
   paths, files that exist there are copied to `.memokit/backup/` first, and two parallel jobs never name the same
   path. For your own subagents these limits are instructions, not a lock; for an external model the script
   enforces them.
7. **Check, then accept.** A report is a claim: open the file, look at the clip, run the test. Then move the result
   to its place. Keep a copy in `.memokit/backup/` before you overwrite an existing file.
8. Paid generation, publishing, uploading and deleting still need the user's yes; handing the job out is not a yes.

## Which way

- The role's tool is this session's tool: **dispatch a subagent** with the role's model; `tools.md` says how your
  tool names it. A role's model `session` means: name no model.
- The role names another tool, or a model your own subagents cannot take: **run an external model**.

## External run

An external run is one-shot. It reads the project and writes only in the job folder. It cannot open the temp
folders, your home folder outside the project, `.git`, the `secrets/` folder at the top of the project or `.env*`
files (for `antigravity` those in `node_modules` stay open). A deeper `secrets/` or `.git` folder stays readable.

1. Make the job folder. Write the brief beside it, not inside: `<root>/.memokit/work/<date>-<job>.brief.md`, a regular
   file, no link. All paths in it are absolute, without links.
   It says: do not open a `secrets/` folder at any depth, `.env*` or key files; write files
   with your write tool; do scratch work in the job folder.
2. First external run of the session: first write the user one line, before the command: `<role> goes to <tool> of <company>` (Anthropic, OpenAI or Google). Then **run a script**. The report is `<root>/.memokit/work/<date>-<job>.report.md`, a name that does not exist yet:

   ```bash
   bash "<core>/bin/memokit-worker.sh" run --tool <external tool> --model <model> --project "<root>" --brief "<brief>" --report "<report>" --job "<job folder>"
   ```

   Add `--effort` when the role names one, and `--web` when its row says web. A run may take 60 minutes, longer than a
   foreground shell call may last: start it in the background, or pass `--minutes`.
3. The last line it prints is JSON with `message`, `report` and `log`.
4. A correction is a new run with a new `--report` name and a brief that names the earlier report.

| Exit | Meaning | Do |
|---|---|---|
| 0 | the report is written | check it (point 7) |
| 3 | the call or the project is refused | a mistake in the call: correct it and run once more. The project or a path is refused: fallback |
| 4 | the tool or the model cannot be used | fallback |
| 5 | usage limit | fallback |
| 6 | no usable answer | one new run with the same model, then fallback |
| 7 | time limit or interrupted | time limit: fallback. The message says interrupted: no fallback; **ask the user** |

## Fallback

The job goes to a subagent of your own with the session's model. Tell the user in one line, with the reason.
In a Fable session the model is as "Fable" says.
After a refused project (exit 3), exit 4 or exit 5, do not try that tool again in this session.

A role with `"fallback": false` (its row says `no fallback`) has none: the job stays open and you tell the user.
Nobody writes a review of something no one looked at.

## Fable

In a session that runs on Fable, a job without a role and every fallback go to `opus`.
Only a role that the table lists as `fable` or `session` runs on Fable: a listed row is the user's choice.
When the opening says `bad role table`, a `session` row may be a stand-in and no choice: `opus`.
To move any other job to `fable`, **ask the user** every time.
No default, fallback or escalation starts it by itself.
