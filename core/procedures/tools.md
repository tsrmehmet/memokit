# Tool actions

`<core>` is the folder that holds this `procedures/` folder.

The other procedures name actions. Find your tool's column here.

| Action | Claude Code | Codex | Antigravity | Copilot | Grok Build |
|---|---|---|---|---|---|
| ask the user | the `AskUserQuestion` tool; without it, ask in plain text and wait | ask in plain text and end your turn | ask in plain text and end your turn | ask in plain text, then wait | ask in plain text, then wait |
| notify the phone | the `PushNotification` tool (load it first if it is not loaded); without it, write the line `PushNotification unavailable` (tr: `PushNotification yok`) | skip | skip | there is none; write the line `PushNotification unavailable` (tr: `PushNotification yok`) | there is none; write the line `PushNotification unavailable` (tr: `PushNotification yok`) |
| list running jobs | subagents this session started that have not reported (the session's task notifications are the primary source; `ListAgents` is optional) and background shells it started (your own `run_in_background` calls and the task list) | the commands and agents this session started that are still running | the commands and agents this session started that are still running | the commands and agents this session started that are still running | the commands and agents this session started that are still running |
| stop a background job | the `TaskStop` tool (load it first) | end the command you started | end the command you started | end the command you started | end the command you started |
| run a script | the Bash tool (in the background: `run_in_background: true`; longest wait: `timeout: 600000`) | the shell tool | the `run_command` tool | the shell tool | the shell tool |
| dispatch a subagent | the Agent tool with `model` and, when the role's row has one, `effort`; type `general-purpose`; in a code project `memokit:coder`, `memokit:reviewer` or `memokit:analyst` | spawn an agent (`spawn_agent`) with `model` and `reasoning_effort`; without one it takes the parent's model; `fork_turns: none`, `task_name` = role and lane; in a code project the brief starts with: read `<core>/agents/<role>.md` and follow it | the `invoke_subagent` tool; its model is `inherit`, `flash`, `pro` or a display name as `agy models` prints it (a command-line id runs through the script with `antigravity` as tool); in a code project `TypeName` `memokit-<role>`, `Workspace` `inherit` | the `task` tool with `model` and `reasoning_effort`; its description allows both only on the user's word, so the call says that the user chose them; for `session` leave the model out | the task call with `model`; it has no effort; for `session` leave the model out |
| run an external model | the Bash tool, in the background (`run_in_background: true`) | the shell tool; each start of another tool needs an approval to leave the sandbox, which Codex may give itself (`auto_review`) without asking the user | the `run_command` tool | the shell tool | the shell tool |
| send a follow-up | the `SendMessage` tool, to the agent id | `followup_task` | `send_message` to its conversation id | if the tool has none: a new subagent with the report file's path | if the tool has none: a new subagent with the report file's path |
| wait for a background job | the `Monitor` tool, or the task's notification | wait until the command or agent reports its end | wait until the command or agent reports its end | wait until the command or agent reports its end | wait until the command or agent reports its end |
| load a deferred tool | `ToolSearch` with `select:SendMessage,PushNotification,Monitor`; in the handoff `select:ListAgents,PushNotification` and `select:TaskStop` | nothing to load | nothing to load | nothing to load | nothing to load |
| git writes | only the orchestrator, with the Bash tool | only the orchestrator; before the first one read `<core>/procedures/code/codex-git.md`; without its permission profile each one needs an approval to leave the sandbox. Codex may grant it itself (`auto_review`) without asking the user, or refuse it. `git branch -d` may print an error about `.git/config` and has worked all the same | only the orchestrator: `run_command` with `BypassSandbox: true`, for `git add`, `commit`, `worktree`, `merge` and `branch` only | only the orchestrator, with the shell tool | only the orchestrator, with the shell tool |
| subagents at once | `CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS`, default 20 | 3 (4 threads, the main one takes one; one more is refused with `agent thread limit reached`; a finished one frees its slot) | 5 were seen running at once | not measured | not measured |
| start a skill | `/memokit:<skill>` | `$memokit:<skill>` | the memokit skill of that name | `/memokit:<skill>` | `/memokit:<skill>` |
| temp folder | the session scratchpad; delete with `mk-clean` | `mktemp -d`, named in the report | `mktemp -d`, named in the report | the temp-folder rule of the opening | the temp-folder rule of the opening |

| Value | Claude Code | Codex | Antigravity | Copilot | Grok Build |
|---|---|---|---|---|---|
| `<tool>` in a command | `claude` | `codex` | `antigravity` | `copilot` | `cursor` |
| tool name in the `Left by:` line of STATE | `Claude Code` | `Codex` | `Antigravity` | `Copilot` | `Grok Build` |

## Code projects

Claude Code, Copilot and Grok Build: their own init, the `memokit:init` skill, sets a code project up. In Codex and Antigravity:
say that code projects are set up in Claude Code, unless the user says that it is a content project.

In Copilot and Grok Build:

- model ids for the role step: you may see no list of models; ask the user for the ids the model picker shows. An
  account that offers only Auto refuses every named model: `session` for all three roles, and say why in one line
