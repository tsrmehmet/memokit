# Suggested models (the role step)

For "Choose" of `roles.md`. memokit suggests, the user chooses; never replace a model by itself.
Suggest only the row of this session's tool. Another tool as reviewer or analyst: only when the user asks for it.

| `<tool>` | analyst | coder | reviewer | Where the names come from |
|---|---|---|---|---|
| `claude` | `sonnet`, medium | `sonnet`, medium | `opus`, high | fixed; equal to what runs today |
| `codex` | newest Luna, medium | newest Sol, medium | newest Astra, high | `detect` |
| `antigravity` | Gemini Hydrogen (Medium) | Gemini Neon (Medium) | Gemini Carbon (High) | `agy models`, the display name |
| `copilot` | a small model (Haiku or Luna), medium | a middle one (Sonnet or Sol), medium | a strong one (Opus), high, of another vendor if there is one | the user reads the ids in the model picker |
| `cursor` (Grok Build) | `session` | `session` | `session`, or a stronger one from the picker | the user reads the ids in the model picker |

Reasons, one per role: the analyst is mostly reading, so a cheaper model;
the coder's is enough for a well-described slice; the reviewer is a strong second look. Say what it costs:
the reviewer is the strongest and uses the quota fastest, and the user may take a cheaper one.

Effort levels: `claude`, `codex` and `copilot`; ask it with the model. `cursor`: its subagent call takes no effort, ask none.

## Content projects

The same question with effort, for the project's own roles: reading takes the analyst's column, making the coder's,
review the reviewer's. Principles:

- reading-heavy work goes to a cheaper model;
- review goes to a strong one; a reviewer from another company brings a different eye and its own quota;
- watching and listening need a model that can do it;
- say what a choice costs in quota: a stronger model uses this session's quota faster; another tool uses its own
  subscription's quota.

## Names

- "Newest Luna" (Sol, Astra): the highest version of that family that `detect` lists. A family it does not list: say so
  and show what it lists.
- `antigravity`: `detect` lists ids only. `agy models` prints per line the id, a tab, the display name; no rule turns
  one into the other. The level is part of the display name, so such a row has no `effort`.
  In an `antigravity` session `agy models` fails inside the sandbox (it writes its log under `~/.gemini`):
  run it outside the sandbox (`BypassSandbox: true`).
  A command-line id runs through the script, not as an own subagent.
  A Claude model cannot be an own subagent there: say so.
- `copilot`: name the families.
- `cursor` (Grok Build): `session`, or a stronger one that the user reads from the picker.
- For both, the ids are what the model picker shows. An account that offers only Auto
  gets `session` for all three roles, with the reason.

## The approval switch

The tool's own setting, not memokit's. Name it with what it changes; only the user sets it, because it
applies to all their projects.

- `codex`: the line is `approvals_reviewer = "user"` in `~/.codex/config.toml` (`config.toml` in the folder of `CODEX_HOME`, if that is set):
  you are then asked before a command leaves the sandbox, instead of a reviewer model deciding.
  The line stands above the first `[table]` line of that file, else it is ignored without a word.
- `antigravity`: recommend no switch, and say why: no setting asks only before a command that leaves the sandbox (`BypassSandbox`), and `toolPermission: strict` asks for every command.
