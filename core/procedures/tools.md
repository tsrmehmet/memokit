# Tool actions

`<core>` is the folder that holds this `procedures/` folder.

The other procedures name actions. Find your tool's column here.

| Action | Claude Code | Codex | Antigravity |
|---|---|---|---|
| ask the user | the `AskUserQuestion` tool; without it, ask in plain text and wait | ask in plain text and end your turn | ask in plain text and end your turn |
| notify the phone | the `PushNotification` tool (load it first if it is not loaded); without it, say in one line that it is unavailable | skip | skip |
| list running jobs | the subagents and background shells this session started (your task list) | the commands and agents this session started that are still running | the commands and agents this session started that are still running |
| run a script | the Bash tool | the shell tool | the `run_command` tool |
| dispatch a subagent | the Agent tool | a subagent tool if your session has one; otherwise do the work yourself | the `invoke_subagent` tool |

| Value | Claude Code | Codex | Antigravity |
|---|---|---|---|
| `<tool>` in a command | `claude` | `codex` | `antigravity` |
| tool name in the `Left by:` line of STATE | `Claude Code` | `Codex` | `Antigravity` |
