# Tool actions

`<core>` is the folder that holds this `procedures/` folder.

The other procedures name actions. Find your tool's column here.

| Action | Claude Code | Codex | Antigravity |
|---|---|---|---|
| ask the user | the `AskUserQuestion` tool; without it, ask in plain text and wait | ask in plain text and end your turn | ask in plain text and end your turn |
| notify the phone | the `PushNotification` tool (load it first if it is not loaded); without it, say in one line that it is unavailable | skip | skip |
| list running jobs | the subagents and background shells this session started (your task list) | the commands and agents this session started that are still running | the commands and agents this session started that are still running |
| run a script | the Bash tool | the shell tool | the `run_command` tool |
| dispatch a subagent | the Agent tool with `model`; type `general-purpose` | spawn an agent with `model`; without one it takes the parent's model | the `invoke_subagent` tool; its model is `inherit`, `flash` or `pro`, an exact model runs through the script with `antigravity` as tool |
| run an external model | the Bash tool, in the background | the shell tool; the user approves each start of another tool | the `run_command` tool |

| Value | Claude Code | Codex | Antigravity |
|---|---|---|---|
| `<tool>` in a command | `claude` | `codex` | `antigravity` |
| tool name in the `Left by:` line of STATE | `Claude Code` | `Codex` | `Antigravity` |

## Code projects

Claude Code, Copilot and Grok Build: their own init, the `memokit:init` skill, sets a code project up. In Codex and Antigravity:
say that code projects are set up in Claude Code, unless the user says that it is a content project.

Copilot and Grok Build have no column above. In a code project there:

- ask the user: in plain text, then wait
- notify the phone: there is none; write the line `PushNotification unavailable`
- list running jobs: the commands and agents this session started that are still running
- run a script, run an external model: the shell tool
- dispatch a subagent: name the role's model in the call; for `session`, as a role or a stand-in, leave the model out
- model ids for the role step: you may see no list of models; ask the user for the ids the model picker shows. An
  account that offers only Auto refuses every named model: `session` for all three roles, and say why in one line
- `<tool>` in a command: `copilot` or `cursor`
