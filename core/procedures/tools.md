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

Claude Code: its own init, `/memokit:init`, sets a code project up. In the other tools:
say that code projects are set up in Claude Code, unless the user says that it is a content project.
