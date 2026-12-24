# Analyst or reviewer on another tool

For a role whose `tool` column is not `claude`. The coder never is one. The external model reads one folder and writes no file: the script writes its final answer to the report. It runs one time per call; a correction is a new run.

Placeholders: `<plugin>` is the memokit plugin folder, as the skill that sent you here names it, or the part of this file's path before `/skills/`. `<role>` is `analyst` or `reviewer`; `<tool>` and `<model>` come from the role's row. `<wt>` is the folder under review: the lane's worktree; without a run, and always for an analyst, the main project root. `<brief>`, `<external brief>` and `<report>` are files in the run dir `.claude/memokit/runs/<run-id>/` of the main project root, without a run in the session scratchpad.

## Run

1. Write `<brief>` as for an own subagent. The model can read `<wt>` and nothing outside it, so what it must know is in the text: the task, the user's decisions, the untracked overlay texts, the gates text, an earlier report as text. For a review also the coder's latest report as text, with its test output (a bugfix: the red output too), and the Tier-1 numbers you measured.
2. Build the brief it gets (the agent text without its frontmatter, what differs for an external model, your brief):
   ```bash
   { awk 'NR == 1 && $0 == "---" { head = 1; next } head && $0 == "---" { head = 0; next } !head' "<plugin>/agents/<role>.md" && cat "<plugin>/skills/parallel/external-override.md" "<brief>"; } > "<external brief>"
   ```
3. Reviewer only: add the status and the diff, because git does not work for an external model. New files must be in the diff: run `git -C <wt> add -N -- <new files>` first (a lane: already done at the DONE check). `.env*` files and `secrets/` stay out, in every folder:
   ```bash
   { printf '\n## Status and diff of the folder under review\n' && git -C "<wt>" -c color.status=false status --short --untracked-files=all -- . ':(exclude,glob,icase)**/.env*' ':(exclude,glob,icase)**/.env*/**' ':(exclude,glob,icase)**/secrets' ':(exclude,glob,icase)**/secrets/**' && git -C "<wt>" diff --no-color --submodule=short --no-ext-diff --no-textconv HEAD -- . ':(exclude,glob,icase)**/.env*' ':(exclude,glob,icase)**/.env*/**' ':(exclude,glob,icase)**/secrets' ':(exclude,glob,icase)**/secrets/**'; } >> "<external brief>"
   ```
   A failed command: build the brief again, do not send it.
4. First external run of the session: first write the user one line, before the command: `<role> goes to <tool> of <company>` (Anthropic, OpenAI or Google). Then start the run. `--project` is `<wt>`. No `--job`: without it the model can change nothing in the project.
   ```bash
   bash "<plugin>/core/bin/memokit-worker.sh" run --tool <tool> --model <model> --project "<wt>" --brief "<external brief>" --report "<report>"
   ```
   Add `--effort <effort>` when the row has one and `--web` when its web column is 1. Every run takes a new `--report` name (`<lane>-<task>-<role>-r<n>.md`, for an analyst `<task>-analyst-r<n>.md`; an existing report is refused). Start it with Bash `run_in_background: true`, as it may run up to 60 minutes, and only this job waits for it: go on with other work until its end is reported. The last line it prints is one JSON object with `exit` and `message`.

## Result

| Exit | Meaning | What you do |
|---|---|---|
| 0 | the report is written | go on as with an own subagent's report |
| 3 | the call or the project is refused | a mistake in the call: correct it and run once more. The project or a path is refused (a temp folder, a character the tool's rules cannot take, an `.env` file with a star): as 4 |
| 4 | tool or model not usable | fallback |
| 5 | usage limit | fallback |
| 6 | no usable answer | one new run with the same model, then fallback |
| 7 | time limit or interrupted | time limit: fallback. The message says `interrupted` (the user did it): no fallback; ask |

**Fallback:** the job goes to an own subagent, `opus` for a review and `sonnet` for an analysis, and you tell the user in one line, with the reason. After a refused project, exit 4 or exit 5 that tool is not tried again in this session. A role whose fallback column is 0 has none: the job stays open and you tell the user; nobody writes a review of something no one looked at. A fallback never starts Fable.

## Accept

- A reviewer's report passes the same check as any other: `"<plugin>/skills/parallel/scripts/memokit-findings.sh" validate <report>`. An `ESCALATE` has no JSON and is not checked.
- You run the tests: the external reviewer only reads. Run the Tier-1 commands of `gates.md` on `<wt>` before you accept its `APPROVE`.
- `ESCALATE: fable` from an external reviewer follows the same rule as from an own one: ask the user first.
- A correction run gets a new `--report` name and a brief that names the earlier report and holds its text.
