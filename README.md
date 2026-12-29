# memokit

memokit is a Claude Code plugin, also usable from Codex, Antigravity, Copilot CLI, VS Code and Grok Build, that makes your main session an orchestrator of AI agents: it plans, hands the work to subagents, checks the results and talks to you. This holds by default in code projects and in content projects (a folder of videos, writing or research); what runs in which tool is listed below. Which model fills each role is your choice (see "Roles and external models"). In a code project the orchestrator never writes production code: a `memokit:coder` subagent does, and a `memokit:reviewer` gates every slice before it counts as done. Session rituals keep `docs/STATE.md` current, and a context budget triggers a measured, autonomous handoff before a session grows too expensive.

This is personal infrastructure shared as-is. MIT licensed, no support guarantee.

## What's inside

| Kind | Name | What it does |
|---|---|---|
| Hook | `adapter.sh` | In front of every hook: in Copilot, VS Code and Grok Build it turns the tool's payload into the form the hooks know and the answer into the form the tool expects; in Claude Code both pass through unchanged. |
| Hook | `guard-edit.sh` | PreToolUse: blocks the main session from writing under the guarded dirs (Edit/Write and Bash write constructs), in the main checkout and in every git worktree of the repo (including Claude Code worktrees). |
| Hook | `guard-subagent-authority.sh` | PreToolUse: blocks subagents from committing, merging, rewriting history, touching the remote, or delegating. |
| Hook | `guard-destructive.sh` | PreToolUse: denies destructive Bash commands (force push, reset --hard, recursive rm, destructive SQL, kubectl/helm delete, …, plus project patterns) until the user approves with a single-use code (a subagent is denied outright). It also denies writes (Bash write targets and Edit/Write/MultiEdit/NotebookEdit) to memokit's state files: approval grants, pending approvals, the session's config snapshot, the markitdown cache. |
| Hook | `inject-rules.sh` | UserPromptSubmit: re-injects the core rules (plus your `rules.md`) and keyword-gated skill hints. |
| Hook | `session-start.sh` | SessionStart: injects `docs/STATE.md`, tracked docs, the role table, health-script summary and a settings risk scan, and reports leftover worktrees and `mk/*` branches. |
| Hook | `session-start-wm.sh` | SessionStart: injects `WORKING-MODEL.md` in two parts (`1` = §1–§6, `2` = §7 onward), each its own output because Claude Code saves one hook output above 10,000 characters to a file and shows the model only a short preview. |
| Hook | `check-state-stale.sh` | Stop: warns when guarded dirs changed but `docs/STATE.md` did not. |
| Hook | `check-handoff-close.sh` | Stop: blocks a turn that ran `/memokit:handoff` but did not close it (closing sentence or NOT-complete marker, plus a `PushNotification` call or the "unavailable" line); it also blocks once per handoff point when background shells still run and the reply lacks a line starting `kept running at user's request:` for each one the user asked to keep. |
| Hook | `check-push-wait.sh` | Stop: blocks once per turn a turn that ends waiting for the user (a `?` in the last paragraph, or a turn that ran `notify.pushAfterSeconds`) without a `PushNotification` call (seen in the transcript or through the send-time marker `mark-push.sh` writes) or the "unavailable" line; a handoff turn is left to `check-handoff-close.sh`, and a stop while any background task runs (a subagent, or a shell such as a dev server) is not judged at all. Phone pushes need Remote Control in the session. |
| Hook | `mark-push.sh` | PostToolUse (`PushNotification`): records when a push was sent, because the transcript can lag at Stop; `check-push-wait.sh` counts a push sent at or after the turn start. Never blocks, prints nothing. |
| Hook | `check-context-budget.sh` | Stop: when the context passes the budget, tells the AI to hand off on its own. |
| Hook | `check-subagent-background.sh` | SubagentStop: stops a subagent from returning while background work it started is still running. |
| Hook | `check-subagent-scratch.sh` | SubagentStop: blocks (up to 3 times) a subagent that leaves a large temp footprint in the session scratchpad, so it cleans up before returning. |
| Hook | `check-disk.sh` | PreToolUse/PostToolUse/PostToolUseFailure (Bash) and Stop: warns when one command drops free disk space by `disk.dropWarnGB`, warns when free space is below `disk.minFreeGB`, and at Stop points to `/memokit:sweep`. |
| Hook | `check-background-never-exits.sh` | PreToolUse (Bash): warns when a command that never exits (`expo run:ios`, `expo start`, `npm run dev`, `npm start`, `vite`, `next dev`, `dotnet watch`, `tail -f`, plus your `background.neverExits` entries) is started with `run_in_background: true`, directly or through a local `.sh` script it runs (one level), because the completion notice of such a task never comes. A warning only: it never blocks. |
| Hook | `convert-read.sh` | PreToolUse (Read), opt-in (`convert.markitdown`): redirects a Read of a PDF, DOCX, PPTX or XLSX file to a cached Markdown conversion by markitdown. |
| Hook | `content-open.sh` | SessionStart, content projects only: injects who left the state and when, `docs/STATE.md`, the role table and the content working model. |
| Hook | `content-context.sh` | Stop, content projects only: warns to hand off when the context passes the limit. |
| Hook | `precompact-handoff.sh` | PreCompact: steers the compaction summary toward what a handoff needs. |
| Command | `mk-find` | The plugin's `bin/` command that finds a decision or trap record by a few words and prints a short list with the later records that change it. Read-only. |
| Command | `mk-clean` | The plugin's `bin/` command (on the Bash tool's PATH while the plugin is enabled): deletes agent temp inside the current session's scratchpad without an approval code, checking each target at delete time. |
| Agent | `memokit:coder` | Writes production code and tests, one slice at a time, test-first. |
| Agent | `memokit:reviewer` | Adversarial review of each coder slice. Its model is the reviewer role's; the reviewer may also be another company's model. |
| Agent | `memokit:analyst` | Read-only analysis of a task before any code: files it touches, dependencies, risk tag, decision questions with recommendations. |
| Skill | `/memokit:init` | Sets memokit up in a repo (new project, or adoption of an existing AI setup: CLAUDE.md, AGENTS.md, other tools' rules, `.claude/` agents, skills and hooks, legacy per-repo hooks), or in a content folder, and asks which model fills each role; run it again or say "change the roles" to change them. |
| Skill | `/memokit:discover` | For a new project, before any code: discovery (`docs/PRODUCT.md`), design (static HTML mockups under `docs/design/`, approved per screen), tech decision (`docs/DECISION-LIST.md`); resumes from the phase in `docs/STATE.md` and ends by handing over to the implementation plan. |
| Skill | `/memokit:handoff` | Writes the handoff and verifies it by measurement, and ends with the saving line when it can be read. |
| Skill | `/memokit:resume` | Picks up from `docs/STATE.md` in a new session; when two or more tasks remain it starts `/memokit:parallel` and says so. |
| Skill | `/memokit:triage` | Clusters red/flaky tests by signature, classifies them with evidence, then drives one root cause to a red-before-green fix. A question without a source ("is this flaky?") gets a guidance answer from evidence already present: no tests run, no file written. |
| Skill | `/memokit:upkeep` | Checks the rules and skills the project loads and proposes what to delete, change or move; nothing changes without your yes ("Upkeep"). |
| Skill | `/memokit:sweep` | For what the session-start auto-clean keeps: measures the stale temp leftovers earlier sessions left behind, asks, deletes the approved ones one literal `rm -rf` at a time and reports the freed space; also lists leftover worktrees and `mk/*` branches and removes the approved merged-clean ones. |
| Skill | `/memokit:parallel` | Runs a batch of independent tasks in parallel lanes, each in its own git worktree: analysis, plan approval, one batch of decision questions, a review of every slice, merge queue, cleanup, then asks before the heavy gates. |
| Skill | `/memokit:learn` | Mines the current session's transcript for hook denies, tool errors, your corrections and repeated commands, proposes at most 5 short rule lines and writes each one only where you approve it (`rules.md`, kept at most 1.5 KB, or `docs/LESSONS.md`). |
| Doc | `WORKING-MODEL.md` | The shared rules the hooks, agents and skills refer to. |

## Install

Install memokit **once, at user level**:

```
/plugin marketplace add tsrmehmet/memokit
/plugin install memokit@memokit
```

In the `/plugin install` dialog pick the user scope (from a shell: `claude plugin install memokit@memokit --scope user`). The plugin manifest sets `"defaultEnabled": true`, so the install leaves memokit enabled for every project. Then run `/memokit:init` in each git repository or content folder that should use it.

memokit stays out of the way elsewhere: the hooks act only in projects that have `.claude/memokit.json` or, for content projects, `.memokit/config.json`; the agents and skills (`memokit:coder`, `/memokit:resume`, …) are `memokit:`-namespaced and stop on their own when the file they need is missing, and the "run `/memokit:init`" hint is off by default (`MEMOKIT_INIT_HINT=1` turns it on; see "Kill switches and troubleshooting"). `/memokit:init` asks whether everyone who clones the repository should be offered memokit too; only on yes does it write `enabledPlugins["memokit@memokit"] = true` and the marketplace into the project's shared `.claude/settings.json`. The recommended answer is no unless you maintain the repository and the team agreed: the entry offers every contributor a third-party plugin, and your user-scope install already covers you.

In a repository you do not trust, look at `.claude/memokit.json` before the first session: its `sessionStart.healthScript` runs at every session start and `graph.refreshScript` at handoff. That is the same exposure as hooks in the repository's `.claude/settings.json`; memokit only refuses scripts that resolve outside the project root.

Requirements: bash 3.2 or newer and jq; git for code projects (a content project needs none); macOS or Linux. memokit runs with these; the code flow builds on superpowers, which init offers per project; companion skills need Node 22.20 or newer.

## Companion skills

In a code project, `/memokit:init` (and `/memokit:discover`, for what turns up later) proposes a few skills that fit the work, at most five. Nothing is installed without your yes. Skills are switched on in this project only; the superpowers download lies in your user plugin folder, switched off elsewhere, and a program on the machine or a marketplace has a yes of its own. A new kind of work later leads to a search and a question, not every task. The rules and the list are `core/procedures/skills.md` and `skill-list.md`. Content projects get the same offer at init, and a tool that joins a project later is offered the installed skills once.

- Security findings of a skill are shown to you before it is installed.
- `npx skills` runs with `--no-telemetry`.
- `npx skills` needs Node 22.20 or newer; without it init says so and gives the manual way.

## Quick start

1. With memokit installed (see Install), open Claude Code in a git repository and run `/memokit:init`.
2. It detects your stack. In a new or near-empty repo it takes the folder as a code project (and says so), asks only the name, tag, language, what will be made and which model fills each role, then offers `/memokit:discover` (discovery, design, tech decision); the other questions (guarded directories, docs at session start, code graph, …) come at the end of the tech decision, with proposals based on the chosen stack. In a repo that already has code it recommends skipping discovery and asks them all now.
3. It writes `.claude/memokit.json` and overlay skeletons, creates `CLAUDE.md`, `docs/STATE.md` and `docs/DECISIONS.md` (the empty index of the decision records, not written when `docs/decisions/` already holds files) from templates if they are missing (it never overwrites an existing file; if it detects a site generator that publishes `docs/` (mkdocs, Docusaurus, Sphinx with Markdown, VitePress, Jekyll with `docs/_config.yml`), it offers to exclude these files from the site), and, only if you want the team on memokit, registers the marketplace and plugin in `.claude/settings.json`.
4. Start a new session. The code-project hooks are active only in projects that have `.claude/memokit.json`.

## What runs in which tool

| | Claude Code | Codex | Antigravity | Copilot CLI, VS Code | Grok Build |
|---|---|---|---|---|---|
| Content projects | yes | yes | yes | no | no |
| Code projects | yes | yes, set up in Claude Code | yes, set up in Claude Code | yes | yes |
| Guards | yes | no | no | yes | yes |
| Side-by-side work | yes | yes, at most 3 subagents at once | yes | yes | not tried with this version |
| Roles | table `claude` | table `codex` | table `antigravity` | table `copilot` | table `cursor` |
| Effort | asked with the model | asked with the model | part of the model's name | asked with the model (not measured in VS Code) | none |
| Commits | the orchestrator | the orchestrator: an approval each, or the permission profile | the orchestrator, outside the sandbox | the orchestrator | the orchestrator |
| Phone notification | yes | no | no | no | no |
| Context warning | yes | yes | yes | no | no |
| Code graph | at every handoff | not refreshed | not refreshed | at every handoff | at every handoff |

## Copilot CLI

Code projects only. Measured with Copilot CLI 1.0.129 (version 1.0.15 loads memokit and guards nothing). Install from a shell:

```
copilot plugin marketplace add tsrmehmet/memokit
copilot plugin install memokit@memokit
```

Then the agent says: "Open a new session in your project and say 'memokit init'." The init there is the `memokit:init` skill; the project needs git (`git init`). Update with `copilot plugin update memokit@memokit` (an update from 0.15.0 to 0.16.0 was tried). Installing straight from `owner/repo` is deprecated in Copilot.

**Limits**

- These checks do not run: the context warning, the handoff check, the push check, and the background and temp-size checks of subagents. There is no phone notification, no session scratchpad and no `mk-clean`; agents use `mktemp -d` and name what is left.
- `.claude/settings.local.json` does not reach the hooks. For the emergency override start the tool with the variable set: `MEMOKIT_GUARD_OFF=1 copilot`.
- A model per role was measured with a local fake model provider; ids of several vendors were not tried with a paid plan. On an account that offers only Auto every named model is refused: `init` writes `session` for all three roles and says why.
- An external Codex run from Copilot's shell was tried.
- In code projects `/memokit:learn`, the session stats and the saving line are Claude Code only. Content projects are not supported.
- A patch with more than 20 files, or one that cannot be judged in about 3 seconds, is denied: split it.

## VS Code (Copilot)

Code projects only. Measured with VS Code 1.151 (its chat engine is Copilot CLI 1.0.125). Install with the command "Chat: Install Plugin from Source" and `tsrmehmet/memokit`. The install lands in `~/.copilot/installed-plugins/_direct`, which Copilot CLI and all VS Code profiles share, so it is shared with Copilot CLI. Then the agent says: "Open a new session in your project and say 'memokit init'." (the `memokit:init` skill). `copilot plugin list`, `copilot plugin update memokit` and `copilot plugin uninstall memokit` work on this install; an update across a real version change was tried only in Copilot CLI (on an up-to-date install the answer is "already up to date"). `init`, two coders side by side, a follow-up, the reviews, the handoff and "continue" in a new chat were tried in the app.

**Limits**

- The checks that do not run are those of Copilot CLI (above).
- `.claude/settings.local.json` does not reach the Copilot hooks. For the emergency override quit VS Code completely and start it from a terminal: `MEMOKIT_GUARD_OFF=1 code <folder>`. It then holds for every window until you quit. Measured in VS Code's chat engine, not in the app.
- A model per role was measured in VS Code's chat engine with a local fake model provider, not with a paid plan. An account without a choice of models refuses a named one: it gets `session` for all three roles.
- Running an external model from VS Code was not tried.
- A patch with more than 20 files, or one that cannot be judged in about 3 seconds, is denied, as in Copilot CLI.
- In code projects `/memokit:learn`, the session stats and the saving line are Claude Code only. Content projects are not supported.

## Grok Build

Code projects only. Measured with Grok Build 3.36.4 (the app that was Cursor). **Grok Build loads the plugins installed in Claude Code by itself**, so with memokit installed there, there is nothing to install. Do not install it a second time: every hook would run twice. Without Claude Code, a copy of this repository in `~/.cursor/plugins/local/memokit` should work (a folder there was loaded at once in a trial); installing it from a clone and updating it that way were not tried. Then the agent says: "Open a new session in your project and say 'memokit init'." (the `memokit:init` skill). Update: update memokit in Claude Code (see Updates); how Grok Build picks up a new version was not tried.

**Limits**

- The checks that do not run are those of Copilot CLI (above); there is no phone notification.
- The first chat in a newly opened window got no opening: memokit then tells that chat, with its first message, to run `/memokit:resume` or to open a new chat. If that does not reach the model, open a new chat.
- For the emergency override open the project in a new window from a terminal: `MEMOKIT_GUARD_OFF=1 "/Applications/Grok Build.app/Contents/Resources/app/bin/grok-build" --new-window <folder>` (macOS path). It holds for that window.
- A named model per role was not tried. In a trial on a free plan, Grok Build refused a named Claude model and started the subagent on its own model.
- `init`, two subagents side by side, a follow-up to a finished one, the handoff and "continue" were not tried in the app with this version: the free plan's usage limit ended the trial. The guards were measured in the app or with calls recorded there.
- Running an external model from Grok Build was not tried.
- The old Cursor CLI (`cursor-agent`) is not supported for code projects: its payload does not mark a subagent, so the coder cannot write, and it has no event for a message or the end of a turn. The write guard and the destructive-command guard should judge shell commands there (not tried in the CLI with this version); a subagent's commit is not stopped.
- In code projects `/memokit:learn`, the session stats and the saving line are Claude Code only. Content projects are not supported.

## Code projects in Codex and Antigravity

A code project is set up in Claude Code (`/memokit:init`); an init of its own for these two tools comes later. Install the plugin as under "Content projects" ("Codex", "Antigravity"), open the project folder and say "devam et" (or "continue"). In Codex the hooks wait for your approval after the install and after an update; until you give it, start with `$memokit:resume` (in a trial a plain "devam et" did not reach the skill there).

- **Opening.** `docs/STATE.md`, active runs, the tool's role table, a short working model and `.claude/memokit/rules.md`, and the instruction to read `CLAUDE.md`. The other extras of a Claude Code session start are not there: no health script, no tracked docs, no report or auto-clean of leftover worktrees and temp files. `/memokit:learn`, the session stats and the saving line are not there either.
- **Subagents.** The roles are asked once, before the first one. Codex runs at most 3 subagents at once; the rest waits.
- **Commits in Codex.** Codex's default sandbox cannot write in `.git`. Before the first commit memokit asks whether to write a permission profile to the project's `.codex/config.toml` and in the same question asks you to approve local commits in that session. It opens `.git`, keeps `.git/hooks` and `.git/config` read-only, applies to every Codex session in that project and needs the project to be trusted in Codex. Without it each commit, worktree and merge needs an approval. A Codex session that is already running does not read a profile written during it (measured): its commits still need an approval, and the profile counts from the next session.
- **The approval switch.** In Codex, `approvals_reviewer = "user"` in `~/.codex/config.toml` makes Codex ask you, not a reviewer model, before a command leaves the sandbox. The line stands above the first `[table]` line of that file, else Codex ignores it without a word. It applies to all your projects, so only you set it. For Antigravity memokit recommends no switch: no setting asks only before a command that leaves the sandbox, and `toolPermission: strict` asks for every command.

## Moving between tools

Hand off in one tool, open the same folder in another and say "devam et". `docs/STATE.md` carries the state and names the tool that left it; an unfinished parallel run goes on from its ledger (`.claude/memokit/runs/`), with briefs and reports in `.memokit/runs/`. Both are git-ignored, so a run moves with the checkout, not with a fresh clone. An agent cannot be resumed in another tool: a new one gets the same brief and goes on from the worktree. There is one role table per tool, so a choice made in one changes nothing in another. Two sessions at the same time in one code project are caught by git only.

## What nothing protects in Codex and Antigravity

memokit runs no guard in these two tools: nothing under "Destructive commands" and "What these guards are for" happens there. Nothing stops the orchestrator from editing code, or a subagent from committing, pushing, rewriting history or running a command that will delete files; there is no approval code and no check at the end of a turn or of a subagent. Do not count on a question from the tool either: in Codex a reviewer model (`auto_review`) may approve a command outside the sandbox without asking you, and in Antigravity commands with `BypassSandbox` ran without a question, a write outside the project included. A reviewer can write files, because it runs the tests. What stands in place of a guard is text the model is told to follow.

## Not tried

Tried headless only: going on with a run of a code project that Claude Code had started (resume, two tasks side by side, review, merge, handoff), in Antigravity with the installed plugin and the agents `memokit-coder` and `memokit-reviewer`, and in Codex with project hooks and copies of memokit's skills. Not tried:

- **Codex and Antigravity:** a whole run, from its start to its close.
- **Codex:** the installed plugin at all in a code project, its interactive screen, and the commit profile beside an own `sandbox_mode` or `default_permissions`. `$memokit:resume` while the hooks wait for approval was measured only with a stand-in project skill.
- **Antigravity:** the agent `memokit-analyst`, and which commands its interactive screen asks about.
- **Copilot:** models of several vendors in one role table on a paid plan.
- **Grok Build:** what its section names as not tried.

## Updates

- **Claude Code:** auto-update is off by default for this marketplace; turn it on in `/plugin` → Marketplaces → memokit. By hand: `claude plugin marketplace update memokit`, then `claude plugin update memokit@memokit --scope user`, and start a new session.
- **Codex:** by hand `codex plugin marketplace upgrade memokit` (it updates the plugin too; tried from 0.17.1 to 0.18.0), then approve the hooks again (see "Content projects").
- **Antigravity:** `agy plugin` has no update command; run the install command again (see "Content projects").
- **Copilot CLI, VS Code, Grok Build:** see their sections.

## Content projects (Claude Code, Codex and Antigravity)

Use this for a folder of content (a video channel, writing, research) that you work on in Claude Code, Codex, Antigravity or several of them, and want to continue in any. It needs no git, and it has no guards, `memokit:coder`, `memokit:reviewer` or test tiers: the session hands the work to subagents, and to external models if you choose them, by the roles you set (see "Roles and external models"). A folder with `.claude/memokit.json` (there, or at the top of its git repository) is a code project and wins over `.memokit/config.json`.

**Setup.** Run `/memokit:init` (Claude Code), `$memokit:init` (Codex) or `/init` (Antigravity) in the folder (in Codex and Antigravity, install the plugin first, see "Codex" and "Antigravity" below). It asks for the name, tag, language and which parent rule files to share; a folder with git is taken as a code project (init says so and you can correct it), and for a folder without git it asks which kind it is. On a folder that already has rule or state files it shows a plan, writes nothing before your yes, backs up what it touches and checks that no line was lost.

| File | Purpose |
|---|---|
| `.memokit/config.json` | `version` 1, `kind` `"content"`, `project.name`, `project.tag`, `language` (`en` or `tr`), `sharedRules` (rule files Codex and Antigravity are told to read; may be outside the folder), `contextBudget` (`claude` 300000, `codex` 175000, `antigravity` 175000), `roles` (one table per tool). |
| `AGENTS.md` | What the project is and its rules, for every tool (`CLAUDE.md` imports it), with a marked memokit block that tells the session to hand work to subagents. |
| `.memokit/work/` | Job folders of subagents and external models; not in git. |
| `docs/STATE.md` | Where the work stands, at most 5120 bytes. First lines: `# STATE`, `Left by: <Claude Code\|Codex\|Antigravity> · YYYY-MM-DD HH:MM`, `Next step: <one sentence>`. |
| `docs/HISTORY.md`, `docs/DECISIONS.md`, `docs/LESSONS.md` | Older state, the index of durable decisions (see "Records: decisions and traps"), lessons. |
| `.memokit/backup/` | Earlier `STATE.md` versions and unverified handoff drafts (newest 20) and init backups. |

**The three rituals**

| | Claude Code | Codex | Antigravity |
|---|---|---|---|
| Set up | `/memokit:init` | `$memokit:init` | `/init` |
| Hand off | `/memokit:handoff` | `$memokit:handoff` | `/handoff` |
| Continue | `/memokit:resume` | `$memokit:resume`, or plain "devam et" | plain "devam et" or "continue" |

A session opens with the state from a hook. A handoff writes a draft of its own (`.memokit/session/<key>.draft.md`); only its verify step replaces `STATE.md`. When `STATE.md` was changed in the meantime (another session or tool, or a hand edit), the handoff does not overwrite it: it backs up that version and merges. The context warning comes at the configured limit (in Codex also never above 80 % of the window), then every 25,000 tokens; `MEMOKIT_CONTEXT_OFF=1` silences it.

**Codex.** Codex lists plugin skills with `$` (`$memokit:init`), not in its `/` menu. The approval and update behaviour below was measured with Codex CLI 0.179.0. Use 0.145 or newer: 0.140 and older also load the Antigravity skills in `core/skills/`.

1. In a shell, add this repository as a plugin marketplace and install the plugin:

   ```
   codex plugin marketplace add tsrmehmet/memokit
   codex plugin add memokit@memokit
   ```

2. Start Codex. It opens with "Hooks need review": choose "Trust all and continue", or approve them under `/hooks`. Until then no hook runs (and `codex exec` does not say so).

After an update that changes the Codex plugin, the hooks wait for a new approval: the approval covers every file of the plugin. An update also deletes the old version folder, so close Codex first; a session left open loses its scripts.

**Antigravity.** Use agy 1.5.22 or newer: older versions leave a field out of the hook payload, and memokit's hooks then stay silent. In a shell, install or update the plugin, then start a new `agy` session:

```
agy plugin install https://github.com/tsrmehmet/memokit/tree/main/core
```

The hooks and skills were measured with agy 1.6.3, in headless runs and in one interactive session, with the plugin installed from a local folder; install and update from the address above also work with agy 1.6.3. No hook approval was asked for; if `/plugin` shows a `needs review` badge on memokit, review it there, because agy keeps such a plugin off until then. The skills are listed without a prefix, so `/init` in Antigravity is memokit's, for content projects. `/resume` is agy's own conversation picker: to continue a project, write "devam et" or "continue" instead.

**Starting another company's tool.** A Codex sandbox blocks it (in it, the other tools' login check fails and there is no network), so each start needs an approval to leave the sandbox, which Codex may give itself (`auto_review`) without asking you. Starting them from an Antigravity session is not measured. Antigravity's own subagents take `inherit`, `flash`, `pro` or a model's display name as model; a role that names a command-line id runs through the external script.

**Limits.** Codex and Antigravity send no phone notification. An opening is at most 10,000 bytes. A handoff that is interrupted leaves `STATE.md` as it was; two verify steps run in the very same instant are not locked against each other.

## Roles and external models

The session model is the orchestrator and is not a setting. The roles below it are filled per project and per tool: memokit has no built-in models. `init` looks at which tools are installed and logged in, proposes a table with one reason per row, and writes what you confirm. Say "change the roles" (or run init again) to change it. A code project whose tool has no table is asked once, before its first subagent; a missing role is asked on its own. A content project without one for that tool opens with an offer to choose the roles, and an older one gets its `AGENTS.md` block in that step.

| Project | Roles | Who may fill them |
|---|---|---|
| Code | `coder` | A model of the session's own tool, from any vendor that tool offers. It works in its own worktree in a parallel run. |
| Code | `analyst`, `reviewer` | The session's tool, or Claude Code, Codex or Antigravity, which only read. |
| Content | at most 8 roles that you name | The session's own tool or another one. An external model writes only in its job folder; for your own subagents that limit is an instruction, not a lock. |

The suggestion is for the tool you are in, and you decide. Claude Code: `sonnet` as analyst (mostly reading, cheaper) and as coder (enough for a well-described slice), both at medium effort, `opus` at high as reviewer (a strong second look). Codex: the newest Luna, Sol and Astra. Antigravity: Gemini Hydrogen (Medium), Neon (Medium) and Carbon (High). Copilot: families (Haiku or Luna, Sonnet or Sol, Opus, the reviewer from another vendor if there is one); you read the ids in the model picker. Grok Build: `session`, or a stronger reviewer from the picker. An account that offers only Auto gets `session` for all three. The reviewer is the strongest and uses the quota fastest; you may take a cheaper one.

A code project keeps its roles in `.claude/memokit.json`, one table per tool: `claude` (Claude Code), `codex` (Codex), `antigravity` (Antigravity), `copilot` (Copilot CLI and VS Code), `cursor` (Grok Build). Each has exactly the three roles:

```json
"roles": {
  "claude": {
    "analyst":  {"model": "sonnet"},
    "coder":    {"model": "sonnet"},
    "reviewer": {"tool": "codex", "model": "gpt-6.3-astra", "effort": "high", "fallback": "opus"}
  },
  "copilot": {
    "analyst":  {"model": "session"},
    "coder":    {"model": "session"},
    "reviewer": {"model": "session"}
  }
}
```

Role names directly under `roles` (the form of 0.15.0 and older) still count as Claude Code's table; if `claude` exists too, it wins and the opening warns. Writing Claude Code's table moves the flat entries into `roles.claude`; writing another tool's table leaves them where they are. memokit 0.15.0 and older reads the new form as unknown roles, warns and uses its built-in models.

A content project keeps them in `.memokit/config.json`, one table per tool, because each tool settles its own choice with you:

```json
"roles": {
  "claude": {
    "researcher": {"tool": "antigravity", "model": "gemini-4-neon-high", "for": "web research with sources", "web": true},
    "writer":     {"tool": "codex", "model": "gpt-6.2-sol", "for": "scripts and descriptions"},
    "reviewer":   {"tool": "antigravity", "model": "gemini-4-neon-high", "for": "watches drafts", "fallback": false}
  }
}
```

| Field | Meaning | Example |
|---|---|---|
| `tool` | `claude`, `codex` or `antigravity` (in a Copilot or Grok Build table also `copilot` or `cursor`); left out, the session's own. Another tool needs a real model name. | `"tool": "codex"` |
| `model` | The model; `session` is the session's model (outside Claude Code it is left out of the call). | `"model": "sonnet"` |
| `effort` | Optional. None in an Antigravity table (the level is part of the model's name) and in Grok Build. | `"effort": "high"` |
| `for` | One line, at most 80 characters, on what the role is for. | `"for": "scripts and descriptions"` |
| `web` | An external model may search the web; Claude Code and Antigravity may also open any web address. | `"web": true` |
| `fallback` | `false` marks work that no other model can do, such as watching a video. In a code project, for an external role also the stand-in's model name. | `"fallback": false` |

A bad entry never makes the config invalid: the session warns, and in a code project that role is asked again (in a content project the default applies). Content role names are lower case (`a-z`, `0-9`, `-`, a letter first). Work that fits no role goes to a subagent with the coder's model in a code project, and with the session's model in a content project.

**Reviews.** Every review runs on the reviewer's row: each slice, a second reviewer that tries to refute findings, the re-run after a declined Fable review and the whole-batch review. An external reviewer does them too; when its tool cannot run, its stand-in does.

**The stand-in for an external role.** In a code project the role step asks for it and it is written in `fallback`: a model name of your own tool, or `false` for none. Every table but Claude Code's must name it; an older Claude Code entry with `true` or without `fallback` keeps `opus` for a review and `sonnet` for an analysis. A stand-in you write as `fable` (or as `session` in a session on Fable) is your yes for it.

**When an external model cannot run.** Not installed or not logged in, unknown model, usage limit, time limit (default 60 minutes), or a project the script refuses: the job goes to the stand-in (in a content project: the session's model) and you get one line with the reason. A failed or empty answer is tried once more first. If you interrupt a run, memokit asks. With `"fallback": false` there is no stand-in: the job stays open and you are told.

**Fable.** No default, fallback or escalation starts Fable by itself. It runs when you set a role to `fable` (or to `session` in a session on Fable), name it as a stand-in the same way, or say yes to that one move, such as a security-critical review. Outside Claude Code a security escalation asks which model shall look again; no answer or a no means the reviewer's model. In a content project session on Fable, jobs without a role and fallbacks go to `opus`.

### What an external model can read

- **Where the content goes.** To the company of the tool: Claude Code is Anthropic, Codex is OpenAI, Antigravity is Google. This covers what the model reads, the brief it gets and, for a review, the status and diff. With `"web": true` it can also leave to the web: search terms go out, and Claude Code and Antigravity may open any address, which can carry project content to that site. Set it only where the job needs it. The role table is part of the project's config file: in a shared repository, whoever commits an external role chooses it for everyone who has that tool logged in. In a session with an external role, Claude Code (at the opening) and Codex (with the first message) show one line that names the role and the company; `codex exec` does not show it, and in Antigravity the model is told to say it before the first external run.
- **What it reads.** The whole project folder except `.git`, `.env*` files and the `secrets/` folder at the top of the project. A `secrets/` or `.git` folder deeper down (a repository inside the project) is not closed. For Antigravity, `.env*` files inside `node_modules` folders are not closed either. The rules for the model's own file reading name lower-case `.env*` only, so do not count a file named `.ENV` or `.Env.local` as closed; the status and diff of a review leave these out in any case.
- **What else it can open.** System files that the tool needs. Codex gets a permission profile that lists the system basics, its own install folder and the project. The Claude Code worker is closed out of a list of places (your home folder, `/Users`, `/Volumes`, `/home`, `/mnt`, `/media`, `/srv`, `/root`, the temp folders, login folders elsewhere); a file outside those, such as under `/etc`, is not closed. Antigravity gets allow and deny rules with its sandbox on.
- **What it writes.** Only its job folder (in a code project an empty throwaway folder, so the project is read-only), plus a temp folder of its own. The small `cwd-*` files that Claude Code's shell keeps in its temp folder are the one other thing.
- **What it has not.** Your rules, skills, plugins, hooks and connected services are not loaded, and it gets no key from your session: it cannot use an image or video generator, for example. A tool that is logged in only through an environment key counts as not logged in.
- **Login folders.** `~/.codex` (`CODEX_HOME`), `~/.claude` (`CLAUDE_CONFIG_DIR`) and `~/.gemini` are not copied. A project that holds one of them is refused. So is the home folder or a folder above it, a project in a temp folder, and a path with a character that the tool's permission rules would read as a pattern. For Antigravity the temporary home holds a link to your login keychain for the length of the run.
- **How it is confined.** By each tool's own sandbox and permission rules, set by `core/bin/memokit-worker.sh`, with no flag that skips permissions. For Antigravity a check of memokit's own runs before each file read too: its file tool opens a file only by its plain absolute path, without links.
- **What was measured.** These limits were measured with the real tools on macOS only. Linux with the real tools is not measured; Codex and Claude Code can run there as external models, Antigravity as an external model is off on Linux.

### What this saves

Handing work to subagents keeps it out of the main session's context. **It saves context, not tokens in total.** A subagent starts at about 20-30k tokens, so a small job does not pay: in a trial with Codex of two small texts (2026-12-24), the run with subagents cost 216k input tokens and the run without them 57k.

Measured in local session transcripts on 2026-12-24, sessions with at least three subagents:

| | the memokit repository, 18 sessions | a content project, 13 sessions |
|---|---|---|
| Subagents per session | about 11 | about 3 |
| Main context at its peak (median) | 328k tokens | 296k tokens |
| Subagent contexts added up, per session | about 1.1M tokens | about 320k tokens |

In the content project half of the text in the main context was command output: the main session did the work itself.

At a handoff memokit prints the saving line, for example `2 subagents · about 0.2M tokens of context kept out of this session · this session: 210k`. It adds up, per subagent, its largest context minus its first one. External runs are named by number only. When the numbers cannot be read, there is no line: nothing is estimated.

## Configuration

`.claude/memokit.json` (full schema: [`schema/memokit.schema.json`](schema/memokit.schema.json), example: [`examples/memokit.json`](examples/memokit.json)). Add a `$schema` line for editor completion and validation:

```json
{ "$schema": "https://raw.githubusercontent.com/tsrmehmet/memokit/main/schema/memokit.schema.json" }
```

| Field | Required | Default | Purpose |
|---|---|---|---|
| `version` | yes | none | Must be `1`. |
| `project.name` | yes | none | Shown in the session-start header. |
| `project.tag` | yes | none | Message tag, e.g. `ACME` gives `[ACME-...]` prefixes (2-10 chars, `A-Z0-9`, starts with a letter). |
| `language` | no | `en` | `en` or `tr`: language of hook messages and of the assistant's replies to you. |
| `guardedDirs` | no | `["src","tests"]` | Repo-relative directories the main session may not write to. |
| `contextBudget.limitTokens` | no | `300000` | Context size at which the handoff reminder starts in Claude Code (minimum 1000). |
| `stateStale.maxCommitsBehind` | no | `3` | Guarded-dir commits allowed after the last `docs/STATE.md` commit. |
| `sessionStart.docs` | no | `[]` | `"path — description"` lines shown at session start. |
| `sessionStart.healthScript` | no | none | Repo-relative script run with `--fast` at session start. Not run when it resolves outside the project root or is a symlink. |
| `hints.builtin` | no | all | Any of `debugging`, `decision`, `review`, `handoff`, `resume`, `graphify`, `context7` (library, framework or API version questions: look current docs up with context7 when available; memokit embeds no docs). |
| `hints.custom[]` | no | `[]` | `{ "match": "<regex>", "text": "<hint>" }` project-specific keyword hints. |
| `graph.root` | no | none | Enables the code graph (see below): repo-relative directory the graph covers (`.` = whole repo). |
| `graph.maxCommitsBehind` | no | `20` | Commits under `graph.root` since the last refresh before the codebase-question hint says "refresh first". |
| `graph.refreshScript` | no | none | Repo-relative script that replaces the builtin refresh (run from the repo root; exit 0 = refreshed). Not run when it resolves outside the project root or is a symlink. |
| `scratch.agentMaxMB` | no | `1024` | New data (MB) a subagent may leave in the scratchpad before the SubagentStop gate blocks it. |
| `scratch.staleAfterHours` | no | `24` | Age after which a temp entry of an earlier session counts as stale. |
| `scratch.reportMinMB` | no | `500` | Stale temp size (MB) from which SessionStart reports leftovers. |
| `notify.pushOnWait` | no | `true` | `false` turns the push-on-wait Stop check off. |
| `notify.pushAfterSeconds` | no | `120` | A turn that ran this many seconds counts as waiting for the user even without a question; `0` = only a question counts. |
| `disk.minFreeGB` | no | `30` | Free-space floor (GB) that triggers the low-disk warning; `0` turns it off. |
| `disk.dropWarnGB` | no | `10` | Free-space drop (GB) during one Bash command that triggers a warning. |
| `background.neverExits` | no | `[]` | Extra single-line literal substrings (case-sensitive, no regex) that mark a command as never exiting, in addition to the built-in list, for the warning on `run_in_background: true` calls. |
| `roles` | no | none: asked | Model of each role (`analyst`, `coder`, `reviewer`), one table per tool; see "Roles and external models". |
| `parallel.maxCoders` | no | `3` | Coder lanes `/memokit:parallel` runs at once (integer, minimum 1; `1` = sequential). |
| `parallel.maxReviewers` | no | `3` | Reviewers `/memokit:parallel` runs at once (integer, minimum 1). |
| `parallel.auto` | no | `false` | Accepted and ignored: with two or more independent tasks left, the orchestrator starts `/memokit:parallel` itself and says so. You still approve the lane table and the decision questions. |
| `review.validate` | no | `high` | When a `REJECT` review is checked by a second reviewer that tries to refute each finding: `high` (high-risk tasks only), `always` or `never`. |
| `review.model` | no | `auto` | Accepted and ignored: the reviewer's model is `roles.reviewer`. A value other than `opus` gives one session-start notice. |
| `convert.markitdown` | no | `false` | Read PDF, DOCX, PPTX and XLSX files as Markdown through the `markitdown` CLI (see "PDF and Office files"). |
| `careful.patterns[]` | no | `[]` | `{ "match": "<ERE>", "label": "<name>" }` destructive-command patterns added to the builtin set (case-insensitive, whole command). |

Removed in 0.10.0: `remote` (and its `deployBranches`, `hosts`, `readOnlyFirstWords`, `windowMinutes`, `runbooksDir`, `log`) is ignored and session start names it once as an unknown field; `careful.patterns[].target` is accepted and ignored. A project that configured `remote` loses the deploy gate; see "What these guards are for".

## Code graph (graphify)

With `graph` set in `.claude/memokit.json`, memokit keeps a graphify code graph in `graphify-out/` current:

- **At every handoff** (not in Codex and Antigravity: the next one from Claude Code does it) `/memokit:handoff` runs `skills/handoff/scripts/memokit-graph.sh refresh` after its commit. It does nothing when no commit touched `graph.root` since the last refresh; otherwise it runs `graphify update <graph.root>` (code only, AST extraction, no LLM tokens) and moves the marker `graphify-out/.graph_commit` to `HEAD`. A failed refresh keeps the previous graph and is reported as a warning; it does not fail the handoff.
- **On a codebase question** ("where is", "who calls", …) the hint carries the measured staleness: fresh → query directly; more than `maxCommitsBehind` commits behind → refresh before answering.
- `graphify-out/` must be git-ignored; the refresh refuses otherwise. graphify does not read nested `.gitignore` files, so put build output and secrets under the root into a `.graphifyignore` at the repo root.

`/memokit:init` offers the graph with a measured recommendation. In a project without `graph`, the hint tells the AI to ask you before building one rather than building it on its own. `memokit-graph.sh status` prints the staleness (exit 0 fresh, 1 stale, 2 unknown, 3 no graph).

## PDF and Office files (markitdown)

Claude reads a PDF page as an image plus its text, which costs far more tokens than the text alone. With `convert.markitdown` set (`"convert": {"markitdown": true}`) in `.claude/memokit.json`, a Read of a `.pdf`, `.docx`, `.pptx` or `.xlsx` file (any case; main session and subagents) is redirected to a Markdown conversion made by [markitdown](https://github.com/microsoft/markitdown), and one line of context says so.

- **Install** markitdown yourself; memokit adds no Python dependency and stays off while `markitdown` is not on PATH: `uv tool install 'markitdown[pdf,docx,pptx,xlsx]'`. `/memokit:init` offers the setting only when it finds the command.
- **Local only:** markitdown runs on your machine with plugins off and no LLM client; the file path is passed as one argument.
- **Cached** in memokit's temp dir (`memokit-<n>-careful-convert`), one subdirectory per document (named by the SHA-256 and size of its content): an unchanged file is converted once. The cache is protected like memokit's own state: subagents cannot write there, a Bash command that writes to it is refused (`careful-state`), and the cached copy is opened with Read only; a cached copy that is not yours or sits behind a symlink is never used. A cached copy unused for 7 days is removed the next time another document is converted; the whole cache goes 7 days after the last new document. A scanned or timed-out file is not retried for a day.
- **Left alone:** a Read with a `pages` argument (Claude asks for page images), a scanned PDF (under 200 non-blank characters of Markdown per page), an empty result, a failed conversion or one that takes over 45 s; then the original Read runs as before. Images and attachments pasted into the chat are not files on disk and are never converted (an image's content needs a vision model; Claude reads images itself).
- **Permissions:** with any `Read` deny or ask rule in the settings files memokit can see (the project's, the launch directory's, the current directory's, your user settings, managed settings and their `managed-settings.d` drop-ins) it does not redirect, because rules are checked against the redirected path and would let a rule on the original miss. Rules given on the command line (`--settings`, `--disallowedTools`) and MDM/plist policies are not seen: the redirected Read then goes through the normal permission flow for the cached copy. A file inside the directory you started Claude Code in is read without a prompt, like the original; for any other file you are asked, with the original path named, and a "don't ask again" covers only that document's cache directory. Files in directories added with `--add-dir` are asked too, and in headless (`claude -p`) or background-agent sessions, where no prompt can be shown, that ask may end as a denied Read: put such files under the launch directory or turn the setting off there. A path holding a control character is never redirected.

## Handoff notification

The last step of `/memokit:handoff` sends one line through Claude Code's `PushNotification` tool: "handoff ready, next: …" or "handoff not complete: …". The tool skips the push while you are at the terminal and reaches your phone when Remote Control is connected, so an autonomous handoff at the context budget tells you when to open a new session.

## Overlays

Project-specific rules live in `.claude/memokit/`:

| File | Read by |
|---|---|
| `rules.md` | `inject-rules.sh`, on every prompt |
| `coder.md` | `memokit:coder`, as its first step |
| `reviewer.md` | `memokit:reviewer`, as its first step |
| `analyst.md` | `memokit:analyst`, as its first step (project checks, e.g. issue-tracker or design verification) |
| `gates.md` | `memokit:coder` and the orchestrator: the Tier-1 and Tier-2 test commands (see Test tiers) |
| `handoff.md` | `/memokit:handoff`, after the generic steps |
| `resume.md` | `/memokit:resume`, after the generic steps |
| `triage.md` | `/memokit:triage`, as its first step |

Precedence: overlays only add and narrow. They cannot loosen the plugin's invariants: subagents cannot touch git history, the orchestrator cannot write to guarded dirs, and nothing is called done without evidence. Where memokit's guards run, a loosening attempt is ineffective because the hooks block it anyway.

## Test tiers

A general rule (`WORKING-MODEL.md` §9) for sequential and parallel work alike, re-injected on every prompt:

- **Tier 1**, in every slice, run by `memokit:coder`: build, the unit tests of the touched projects, and the slice's new or changed tests (red, then green). No Testcontainers, no integration or E2E suites, and it never starts, builds or recreates a container; in a container-only project a Tier-1 command may exec into an already running dev container (`docker compose exec app …`) when that container sees the files under test (in a parallel run it usually does not see the lane worktrees, so such a project's tasks run sequentially). It must run without secrets.
- **Tier 2**, the heavy gates (integration, coverage, merge gate, E2E): once per batch, run by the orchestrator in the main checkout, one gate at a time, and only after you answer "Tier-2 gates next, or more work first?". Never unasked, never by a subagent.
- A slice with a green Tier 1 is `gate-pending`; it is called done only when Tier 2 is green.

The commands live in `.claude/memokit/gates.md` (`## Tier 1` and `## Tier 2` sections). `/memokit:init` creates the skeleton and offers to fill it with you. When it is missing or has no Tier-1 command, the coder returns `BLOCKED` with `gates.md missing` and the orchestrator asks you once; nobody guesses the commands.

## Parallel runs

`/memokit:parallel` runs a batch of independent tasks (a plan file, a ticket list, a `docs/STATE.md` section) at the same time without giving up any of the single-slice rules: every slice still gets TDD, Tier-1 evidence and an independent review, and you still make every decision. The orchestrator does every git operation; subagents only write code in their own directory.

Each lane works in its own **git worktree**. A worktree is an extra working directory attached to the same repository: it has its own checked-out branch and its own files, but shares the one `.git` history. Two lanes in two worktrees cannot overwrite each other's files, and a finished lane is merged like any branch. Lane worktrees live under `.claude/worktrees/mk-<run>-<lane>` on a branch `mk/<run>/<lane>`, created from the current integration branch when the lane starts. Nothing untracked or ignored is copied in: no `.env`, no local config, no secrets.

The lifecycle:

1. **Analysis.** One read-only `memokit:analyst` per task (or small group) reports the files it touches, its dependencies, a risk tag (`high` or `normal`) and the decision questions it foresees.
2. **Plan approval.** Tasks that share files or depend on each other go into one lane, in order; global hotspots (shared libraries, migrations, cross-service contracts) get a solo lane that runs alone. You approve the lane table, risk tags included, before any code starts.
3. **Batch decision sweep.** Every foreseeable question is asked up front, at most 4 per prompt, each with a recommendation. A lane with an open question does not start.
4. **Rolling lanes in worktrees.** Up to `parallel.maxCoders` lanes run at once; a freed slot starts the next ready lane right away. A decision that comes up at run time pauses only its own lane.
5. **Review by risk.** Each slice is reviewed on its lane's diff, up to `parallel.maxReviewers` at once. The orchestrator first marks the lane's new files intent-to-add (`git add -N`, nothing committed), so the diff includes them.
6. **Merge queue.** Approved lanes merge into the integration branch one at a time, in completion order (`git merge --no-ff --no-edit`), and the orchestrator re-runs Tier 1 after each merge. A conflict or a red Tier 1 goes to a resolution slice; the orchestrator never edits code by hand.
7. **Cleanup.** Right after a green merge: `git worktree remove` and `git branch -d`, verified with `git worktree list` and `git branch --list 'mk/*'`. Never forced: if git refuses, you are asked.
8. **Batch review.** One review of the whole batch diff, on the reviewer's row, the safety net for anything a slice review missed; its findings go through one fix wave.
9. **Tier-2 question.** "Tier-2 gates next, or more work first?" Only your go runs the heavy gates; reds are triaged in one pass.

**Ledger.** The run's state lives in `.claude/memokit/runs/<run-id>/ledger.md`; the lane briefs and reports are in `.memokit/runs/<run-id>/`. Both are git-ignored and stay local (`/memokit:init` and the skill add the ignore lines for them and for `.claude/worktrees/`). Each task moves through `planned` → `decided` → `running` ⇄ `needs-decision` → `in-review` → `approved` → `merging` → `merged` (gate-pending) → `done`; a failed step sends it back to `running` through a fix slice. `merging` marks the merge in progress (merge-start and merge-end are logged), so a resumed run can tell whether it landed. `/memokit:handoff` writes "Resume run <id> with /memokit:parallel" as STATE's next step, and `/memokit:resume` continues the run from its ledger. At the end the run reports each lane's token totals and wall time, with a recommendation on `parallel.maxCoders`.

**Who reviews.** Every review runs on the reviewer's row (see "Roles and external models"), in a parallel run and outside one: each slice, a second reviewer that tries to refute findings, the re-run after you decline a Fable review and the whole-batch review. A reviewer that meets authentication, authorization or tenant isolation, personal data, payments, secrets or cryptography answers `ESCALATE: fable — <reason>` instead of approving, and the orchestrator asks you before a Fable re-run. For a slice whose task names a design file under `docs/design/`, the reviewer checks the result against that mockup. The batch review before the Tier-2 question always runs.

**Review verdicts.** Every finding in a review carries a verdict: `confirmed` (reproduced or proven from the code, with a severity by impact), `needs_validation` (plausible, with the measurement that would confirm it) or `rejected`. The reviewer ends its report with a findings JSON that `core/bin/memokit-findings.sh validate <report>` checks; a malformed report is re-run once. Only a `confirmed` finding rejects a slice. `needs_validation` items put the lane in `validating`: the orchestrator measures them before the lane joins the merge queue. After a `REJECT` (per `review.validate`) a second reviewer tries to refute each finding, and the coder fixes only what survives.

**Leftover worktrees.** At session start memokit counts the worktrees under `.claude/worktrees/` (parallel lanes and Claude Code's own `agent-*` worktrees) of the main checkout and of every other worktree of the repository (a session in a sibling `git worktree add` checkout creates its lanes there), and the `mk/*` branches without a worktree, except the worktree the session runs in, and reports them in one line with their total size (measured within about 2 s; `≥` when some could not be measured). From 0.6.1 it then checks them in a detached background job and removes the `merged-clean` ones that look unused for `scratch.staleAfterHours` (index not rewritten, no Claude Code transcript for that path written, no process with its cwd inside) and still hold no change or ignored file right before the removal (`git worktree remove`, never forced, and `git branch -d` for an `mk/*` branch; git ≥ 2.31) and merged `mk/*` branches without a worktree; everything else (dirty, unmerged, ignored files, fresh) is reported at the next session start for `/memokit:sweep worktrees`. Only Claude Code's transcripts show use, so a clean, merged worktree of an agent of another tool (Codex, Antigravity, Copilot, Grok Build) with no index write for `scratch.staleAfterHours` and no process inside counts as unused and is removed. `MEMOKIT_AUTOCLEAN_OFF=1` turns the removal off and keeps it. Lanes of a run whose ledger says `status: active` are not leftovers: a separate line names the run, which `/memokit:resume` continues. A run you end early gets `status: stopped`; its remaining lanes are then reported like any others. `/memokit:sweep worktrees` lists each one with its status (`active-run`, `merged-clean`, `merged-ignored`, `dirty`, `unmerged`, `orphan-branch`, `detached`, `locked`, `prunable`, `manual`), size, last commit and whether it is merged into the current or the default branch. It offers only `merged-clean` rows; a row with ignored files (a `.env`, `node_modules/`) goes only by an explicit per-row pick after you have seen them, and a branch merged only into the default branch is listed for you to delete from the default branch (git refuses `git branch -d` elsewhere). Unmerged or dirty work is listed for you to decide, never removed.

Limitations: no hook confines a coder to its lane worktree; the brief sets the scope and the orchestrator verifies it by measurement (`git -C <worktree> status`, a clean main checkout). Tier 1 runs without secrets in the lanes; anything that needs them belongs to Tier 2. `parallel.maxCoders` has no upper bound in the config; the skill warns when `maxCoders` + `maxReviewers` exceeds Claude Code's concurrent-subagent limit (`CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS`, default 20).

## Records: decisions and traps

One durable decision is one small file in `docs/decisions/`; one trap of the code is one in `docs/patterns/`. `docs/DECISIONS.md` and `docs/PATTERNS.md` are indexes that a memokit script writes from these files: one line per record that still counts, by topic. To find one, the agent runs `mk-find <word> …`: it gets a short list of the records that fit, with the later records that change them, and opens only those. Codex and Antigravity run the same script by its path. In Copilot CLI, VS Code and Grok Build the command was not tried; where it is missing, the agent searches the index, as does an agent without a shell. The agent never edits the index by hand. An old whole file that was taken apart into records belongs in `docs/archive/`. A new project starts with the empty decision index. Where `docs/DECISIONS.md` or `docs/PATTERNS.md` is something else (a table, headings, prose), or `docs/decisions/` or `docs/patterns/` holds files of its own, that one goes on in its own way and is not converted; the other one is not affected. In a code project, work that a design, a plan or a decision puts off gets its `docs/BACKLOG.md` row in the same commit. The rules: `core/procedures/records.md`.

## Upkeep

Rules and skills only grow. `/memokit:upkeep` (`$memokit:upkeep` in Codex, `/upkeep` in Antigravity, or say "bakım yap") checks what the agent is given in this project, in code projects and content projects. It never starts by itself, and it changes nothing without your yes for that item.

- A script measures: the loaded files and their size, dead references, exact repeats, the skills with their description size and use, and a skill that is there twice. Where a tool keeps no record of use, the answer is "unknown", never "not used".
- You get one short numbered table. Proven findings are shown as they are. A rule that the model may no longer need is removed only on trial, at most five at once in each place of record (the project's and your own), and its text is kept so that it can be put back. Rules on security, approvals and work that is hard to undo are never put on trial. Changes to your user-level files are asked on their own.
- A skill is moved to a backup folder and a plugin is disabled, never deleted. memokit's own texts are not changed from a project.
- Each upkeep writes a record in `docs/upkeep/`; text that git does not track (in a project without git: text outside its folder) is recorded in `~/.memokit/upkeep/`. The next upkeep asks whether an error came back.
- Resume says in one line when an upkeep is due: this project has no record with the current model, or the last one is 60 days old. A project set up less than 14 days ago is not reminded, and "later" silences the line for 14 days.

## Context budget

Every turn re-sends the whole context, so cost grows roughly with its square. When the context passes `contextBudget.limitTokens`, the Stop hook tells the AI to decide by itself, without asking you:

1. Finish the current work, then hand off (if it closes in a few turns), or hand off now (if the remaining work is long or you are at a natural stopping point).
2. Tell you in one line which it chose and why.
3. Run `/memokit:handoff` completely, through its phone notification, then verify the handoff by measurement.
4. Only when every check passes, say the handoff is current and that "continue" is enough next session. If a check fails, fix and re-measure, or report what failed.

Code projects in Codex and Antigravity get a warning of their own at 175,000 tokens (in Codex also never above 80 % of the window), then every 25,000; `contextBudget.limitTokens` is not used there.

The reminder fires once when the budget is crossed and again every step of tokens after that. Environment variables (must be valid non-negative integers, otherwise the default applies; `MEMOKIT_CONTEXT_STEP` must be above zero):

| Variable | Effect |
|---|---|
| `MEMOKIT_CONTEXT_LIMIT` | Overrides `contextBudget.limitTokens`. |
| `MEMOKIT_CONTEXT_STEP` | Tokens between repeat reminders (default `100000`). |
| `MEMOKIT_CONTEXT_OFF=1` | Disables the context-budget reminder, and the context warning of content projects and of Codex and Antigravity. |

## Kill switches and troubleshooting

Hooks read these from their environment. In Claude Code set them in `.claude/settings.local.json` under `env` (one that should apply in every repository, such as `MEMOKIT_INIT_HINT`, under `env` in `~/.claude/settings.json`), or export them before launching `claude`. In Copilot that file does not reach the hooks: start the tool with the variable set (`MEMOKIT_GUARD_OFF=1 copilot`); for VS Code and Grok Build, which need a start from a terminal, see their sections. Exporting inside a Bash tool call does not reach the hooks.

```json
{ "env": { "MEMOKIT_GUARD_OFF": "1" } }
```

| Variable | Effect |
|---|---|
| `MEMOKIT_GUARD_OFF=1` | Emergency override: disables the write guard and the subagent authority guard. |
| `MEMOKIT_SUBAGENT_BG_OFF=1` | Disables the subagent background-work gate, so subagents can return while their background tasks still run. |
| `MEMOKIT_CONTEXT_OFF=1` | Disables the context-budget reminder, and the context warning of content projects and of Codex and Antigravity. |
| `MEMOKIT_CAREFUL_OFF=1` | Disables the destructive-command guard. (`MEMOKIT_GUARD_OFF=1` disables it too.) |
| `MEMOKIT_SCRATCH_OFF=1` | Disables the subagent temp-footprint gate, and the SessionStart temp-leftover line and its cached total. |
| `MEMOKIT_DISK_OFF=1` | Disables the disk watch (drop warning, free-space floor, Stop message). |
| `MEMOKIT_AUTOCLEAN_OFF=1` | Disables the session-start auto-clean of stale temp entries and merged, clean leftover worktrees; they are only reported. |
| `MEMOKIT_TEMP_ROOT=<dir>` | Testing override of the temp root memokit inspects; for tests, do not set it in a real session. |
| `MEMOKIT_INIT_HINT=1` | Turns on the "run `/memokit:init`" hint (off by default since 0.6.2). With it the hint is added on every SessionStart (startup, resume, clear, compact) in a git work tree that has no `.claude/memokit.json`, is not a content project and has no legacy `.claude/hooks/`. The pre-0.6.2 `MEMOKIT_NO_INIT_HINT=1` still silences it and wins over `MEMOKIT_INIT_HINT=1`. |
| `MEMOKIT_HOOK_DEBUG=1` | Each hook dumps the payload it received to `$TMPDIR/memokit-<hash>-hook-<name>.json` (`/tmp` if `TMPDIR` is unset). |

Troubleshooting:
- **Guards deny everything:** `jq` is missing or `.claude/memokit.json` is invalid. The guards fail closed, so the session cannot repair the config itself. Install jq, or fix `.claude/memokit.json` by hand (or, in Claude Code, set `MEMOKIT_GUARD_OFF=1` in `.claude/settings.local.json` `env` and start a new session to fix it there; Copilot CLI, VS Code and Grok Build have their own way, see their sections); the denial message names the cause.
- **No hooks fire:** the project has neither `.claude/memokit.json` nor `.memokit/config.json`, or the plugin is disabled in `settings.json`. In Codex, the hooks also wait for your approval (`/hooks`). In Antigravity, use agy 1.5.22 or newer, start a new `agy` session after installing or updating the plugin, and look in `/plugin` for a `needs review` badge.

## Temp space

Agents leave scratch copies behind and a full disk stops everything. `WORKING-MODEL.md` §7 gives the rules (copy only tracked and untracked-not-ignored files, one dedicated scratchpad directory per task, delete it before returning, end every report with `temp left: <size>`). Three things enforce them:
- a SubagentStop gate blocks a subagent that leaves `scratch.agentMaxMB` or more of new files in the scratchpad (`MEMOKIT_SCRATCH_OFF=1` disables it);
- a disk watch warns when one command eats `disk.dropWarnGB` or free space is below `disk.minFreeGB`, and SessionStart reports stale leftovers of at least `scratch.reportMinMB` and low disk (`MEMOKIT_DISK_OFF=1` disables the watch);
- SessionStart removes stale leftovers of finished sessions by itself in the background (nothing under them holding `.memokit-keep`; `MEMOKIT_AUTOCLEAN_OFF=1` disables it), and reports what it keeps. "Stale" means the session's transcript has been idle longer than `scratch.staleAfterHours` (a loose entry: born that long ago), so a session left open but idle that long counts as finished;
- SessionStart also prunes memokit's own state files (approval codes, config snapshots, markers under the temp dir) older than 7 days, in the background, at most once a day;
- `/memokit:sweep` measures stale leftovers, asks, and deletes the approved ones. Agents delete their own session scratchpad temp with `mk-clean <path>…` (the plugin's `bin/` command, on the Bash tool's PATH while the plugin is enabled): no approval, chaining allowed, the target checked at delete time; a path with a newline or of 1024 bytes or more is refused. The fallback is the destructive-command guard, which lets one plain `rm -rf <literal absolute path>` through without an approval code, for the main session and for a subagent, when it is the whole command and every target is a direct child of the current session scratchpad or a whole stale sibling temp entry. A `*` or `?` is allowed only in the name of that one direct child (`rm -rf <scratchpad>/mut.*`); a `**`, `[`, a trailing `/`, a deeper path, a chained command (`cd … && rm -rf …`), a variable, `~`, a substitution, a redirection or a wrapper (`xargs`, `find -exec`, `sudo`) keeps the code requirement for the main session and is denied for a subagent. The check reads the command text at check time; a background job started by an earlier call can still change the filesystem before the `rm` runs, which is why only direct children of the scratchpad qualify. Removing a lane worktree with `git worktree remove` and a merged `mk/*` branch with `git branch -d` needs no code; the forced forms (`--force`, `-D`) and a recursive `rm` of a worktree ask for one.

## Upgrading from 0.5.x

- **Test commands move to `.claude/memokit/gates.md`.** From 0.6.0 every coder slice, sequential ones too, takes its commands from `gates.md` and returns `BLOCKED` (`gates.md missing`) until it has a Tier-1 command; test commands in `coder.md` are no longer used for that. Move them from `coder.md` into `gates.md`: build and unit tests under `## Tier 1`; integration, container starts, Docker suites/Testcontainers, coverage, merge gate and E2E under `## Tier 2` (an exec into an already running dev container can stay in Tier 1). Or let the next session ask: `/memokit:resume` proposes the move once when `coder.md` has test commands and `gates.md` has no Tier-1 command.
- **Drop per-slice heavy gates from `coder.md`.** An overlay that asks for integration or Docker runs in every slice conflicts with the coder's Tier-1-only rule; the heavy gates now run once per batch, after your go.
- **New overlay skeletons.** On a configured project `/memokit:init` offers to change the roles and the skill proposal, and it does not scaffold; run its scaffold step directly. Ask Claude in the project to run it, or in your own shell (where `CLAUDE_PLUGIN_ROOT` is not set) use the plugin cache: `bash ~/.claude/plugins/cache/memokit/memokit/<version>/skills/init/scripts/memokit-init.sh scaffold <project root> <tr|en>`. It adds the missing `analyst.md` and `gates.md` skeletons without overwriting any existing file; it also creates any other missing scaffold file, so review `git status` afterwards.
- **Ignore lines.** `.claude/memokit/runs/`, `.memokit/runs/` and `.claude/worktrees/` arrive through `/memokit:init` on a new project or through the first `/memokit:parallel` run, which adds them idempotently and commits only `.gitignore`.

## Adopting an existing AI setup

Run `/memokit:init` in a repo that already has an AI setup (a `CLAUDE.md`, an `AGENTS.md`, Cursor/Copilot/Windsurf/Devin/Cline/Roo/Gemini/Kiro/Continue/Junie/Zed/Aider rules, `.claude/` agents, skills, commands, rules or hooks, or legacy per-repo `.claude/hooks/`). Adopt mode refuses to run on a dirty working tree and writes nothing until you approve one table. Every piece of content (a section, a rule, a command) is one row with a target or "kept in place":
- **Moved** (Claude-owned: root `CLAUDE.md`, `.claude/rules|agents|commands|skills`, project and legacy hooks): the content goes into memokit's structure (`CLAUDE.md`, `.claude/rules/<name>.md`, `.claude/memokit/rules.md`, `gates.md`, `coder.md` and the other overlays), then the original is edited or removed as the table says.
- **Copied** (other tools' files): usable content is copied and tagged `(source: <path>)`; the source file stays byte-identical unless you set its row to "remove the source".
- **Memory** (Claude Code's auto-memory folder for the project; init passes the session's path to the inventory): memory files are never edited, moved or removed. Usable content is copied and tagged `(source: memory/<file>)`: rules and preferences go to the rule targets, still-current decisions and work to the decision log (see "Records: decisions and traps") and `docs/STATE.md`, finished progress stays where it is. A row whose target is a tracked file is marked, so you can check it for personal details before approving.
- **Templates**: a `CLAUDE.md` or `AGENTS.md` that holds an unfilled `{{UPPER_CASE}}` placeholder and nothing but headings, blank lines, `>` quote lines and HTML comments does not count as an AI setup; a file with real content is adopted as usual. An unfilled root `CLAUDE.md` is replaced by memokit's own if it is tracked and unchanged and you approve; other templates are kept in place.
- **Kept**: nested `CLAUDE.md`/`AGENTS.md` (checked for conflicts only), personal files (`CLAUDE.local.md`, `.claude/settings.local.json`, except the approved Artifact deny), framework artifacts (`docs/superpowers/`, `.specify/`, `openspec/`, ...), `.mcp.json`, output styles, and project hooks that do not inject context (e.g. a formatter).
- **`AGENTS.md` is never edited.** `CLAUDE.md` imports it with `@AGENTS.md`; Claude reads `AGENTS.md` natively only when no `CLAUDE.md` exists, so the import keeps it read (or starts it being read). Items that contradict memokit's working model go into a short override section right below the import.
- **Scoped rules** become `.claude/rules/<name>.md` with `paths:` frontmatter (from Cursor `globs`, Copilot `applyTo`, and so on). `.claude/memokit/rules.md` is for short, hard rules only and stays small (about 1.5 KB) because it is appended to every prompt.
- **Conflicts** (main session editing code, committing to main, E2E after every change, auto-commit/push hooks, code-writing project agents, superpowers steps that dispatch implementers) are shown with the memokit rule they contradict and are not carried over; you accept or cancel, there is no keep option. Context-injecting project hooks are read, classified and dropped from `settings.json` once their text has a home.
- The table ends with a before/after size summary of what is loaded per prompt and per session. The result is a single commit, only after you approve the diff; roll back with `git revert`.

With legacy per-repo hooks (detected by the memokit-style `inject-rules.sh` signature), adopt mode also extracts the constants (guarded dirs, tag, header, docs, custom hint patterns, rules text) into `memokit.json` and `rules.md`, and removes the old `.claude/hooks/`, `.claude/agents/`, `.claude/skills/handoff|resume` and the `settings.json` hook wiring. A project's own `.claude/hooks/` without that signature is treated as ordinary project hooks.

## Development

```
brew install bats-core shellcheck gitleaks
bats tests/
```

To try a local checkout: `/plugin marketplace add /path/to/memokit`.

Releases: `.claude-plugin/plugin.json` pins `version`, and `/plugin update` delivers nothing until that string changes. Every change to `hooks/`, `skills/`, `agents/`, `core/` or `WORKING-MODEL.md` therefore bumps `version` in `.claude-plugin/plugin.json` and adds a `CHANGELOG.md` entry in the same change.

## Destructive commands

Where memokit's guards run (not in Codex and Antigravity), `guard-destructive.sh` denies a Bash command that matches a builtin pattern, or a project pattern from `careful.patterns`, until you approve it. The builtin labels:

- `git-force-push` (`git push --force`/`-f`/`+ref`), `git-reset-hard`, `git-clean` (`git clean -f`, also with `-n`/`--dry-run`), `git-branch-delete` (`git branch -D`, also `-d -f`, `--delete --force`, `-df`), `git-worktree-force` (`git worktree remove --force`/`-f`: it can discard a worktree's uncommitted work; a plain `git worktree remove` and `git branch -d` are not blocked), `git-discard-all` (`git checkout -- .`, `git restore .`; `git restore --staged` alone is not blocked, nor is `git rm`).
- `rm-recursive`: a recursive `rm` outside `node_modules bin obj dist build .next coverage TestResults __pycache__ .pytest_cache`, and `find … -delete` or `find … -exec rm`.
- `sql-destructive` (`DROP`/`TRUNCATE`/`DELETE FROM` together with a SQL client such as psql, pgcli, mysql, mariadb, sqlite3 or sqlcmd, also inside a heredoc; `dropdb`; `mysqladmin … drop`), `ef-database-drop` (`dotnet ef database drop`), `kubectl-delete`, `helm-uninstall` (`helm uninstall|delete|del|un`), `docker-prune` (`docker system|volume prune`, `docker volume rm|remove`).
- `too-large` (a command over 64 KiB, or with more than 1000 distinct rm commands, is not checked but denied: write long files with the Write tool, or approve it) and `unparsed` (a helper of the check failed; approvable).

Unique abbreviations such as `git push --fo`, `git reset --ha` and `rm --rec` count, and so do the tool names in any letter case and with `.exe`. Every rule also runs on one flattened view of the command with quotes, backslashes and grouping removed, so `"rm" -rf x`, `r''m`, `\rm`, `{rm,-rf,x}` and `(cd x && git reset --hard)` are seen as the command they run. Quoted text is data for the tools that only read it: when a command is built from plain words, quoted strings, `;` `&&` `||` `|`, newlines, the redirections `>` `>>` `2>` `2>>` `2>&1` `>&WORD` `&>` `&>>` and at most one heredoc with a quoted delimiter, and every segment starts with `cd pwd ls cat tee echo printf grep egrep fgrep jq head tail wc uniq cut tr diff cmp mkdir touch date stat true test python python3`, the recursive-delete rule (`rm-recursive`) reads a masked view in which a quoted string that holds a blank, and the body of that heredoc, are replaced by a placeholder, so `grep -n 'rm -rf' f` or a quoted heredoc fed to `python3 -` carries no `rm-recursive` label. Every other rule (SQL, git, kubectl, helm, docker, EF) reads the command as before, so a quoted heredoc fed to `python3 -` that holds a destructive SQL statement is still labelled `sql-destructive`. A one-word string (`"rm"`, `r''m`) and every command outside that list (`ssh`, `bash -c`, `xargs`, `| sh`, `git`, `sed`, `awk`, `rg`, `sort`, a `$X` command word) are read as before. The masked view is not built, and the command is read as before, for any `$` or backquote anywhere in the command (quoted or not; only the body of the quoted heredoc is exempt), any `(`, `)`, `[`, `]`, `{`, `}`, `*`, `?`, `!`, `#`, backslash, `<` or lone `&` outside quotes, a here-string, an unquoted heredoc delimiter, a second heredoc, an unterminated quote or heredoc, a segment that has a redirection or an assignment but no listed command word, `printf -v`, `test -v`, `test -R`, `[ -v` and `[ -R`, and a `PATH=`, `path=` (and the tied names `fpath`, `cdpath`, `manpath`, `module_path`), `IFS=`, `ENV=`, `BASH_ENV=`, `SHELLOPTS=`, `PS4=`, `LD_*=` or `DYLD_*=` prefix. When any segment runs `python` or `python3`, the only text masked is a quoted heredoc body fed directly to it.

The deny message carries a 6-character code. To approve, start your next message with `onay <code>`, `onaylıyorum <code>`, `approve <code>` or `approved <code>` (a bare `onaylıyorum`/`approve` approves the single pending code, and does nothing when there is none or more than one); the AI then re-runs the exact same command once. A code is bound to the project and the exact command text and expires after 10 minutes. A subagent gets no code: a command that matches a pattern is denied outright for it, and the message tells it to report the exact command to the orchestrator.

Agents delete their own scratchpad temp with `mk-clean <path>…` (see "Temp space"), which needs no code. As the fallback, one plain `rm` passes without a code, for the orchestrator and for a subagent: the whole command is a single `rm` with literal absolute targets (no variable, `~`, substitution, separator, redirection or wrapper), and every target is a direct child of the current session scratchpad (a `*` or `?` is allowed in that one name, not `**` or `[`; no trailing `/`) or a whole stale sibling temp entry without any glob (see "Temp space").

memokit's own state files are protected by their literal names: a Bash command that writes to one (a redirection, `tee`, `dd of=`, `sed -i`, `truncate`, `ln`, the last operand of `cp`/`mv`/`install`/`rsync`, an operand of `touch`/`mkdir`/`rm`) with `careful-grants`, `careful-pending`, `careful-config` (the session's config snapshot), `careful-active` (retired, still protected) or `careful-convert` (the markitdown cache) in its name, in any letter case, is denied as `careful-state` and cannot be approved. Edit, Write, MultiEdit and NotebookEdit to such a path (a symlink chain is followed up to 10 hops; every hop is checked) are denied the same way, so the AI cannot grant itself an approval. A name that only appears in a read, a pattern or a message (`grep -rn careful-grants hooks > /tmp/out`) is not a hit.

It denies rather than asks because a hook's "ask" does not reliably prompt in auto mode or `claude -p`. The approval code is derived from the project and the command text, so it is not a secret: it stops accidents, not an agent that deliberately works around it. Project patterns can only add to the builtin set (`careful.patterns[].target` from 0.9.x is ignored). If another memokit guard also blocks the same command (a write to a guarded directory from the main session, git history commands from a subagent), an approval code does not help: that guard's rule applies. Every deny message lists all labels the command matched.

## What these guards are for

These rules prevent accidents: a main session that starts writing code, a subagent that commits or pushes, a force push or a recursive delete typed by habit. They read the command text and nothing else, and the AI runs as your user, so they are not a containment boundary. Containment is Claude Code's sandbox and permissions: use those for anything that must hold against an agent that works around the rules on purpose. A deploy, a server change or a settings edit has no gate of its own in 0.10.0; `WORKING-MODEL.md` §10 asks the orchestrator to present a plan, get your approval in chat and log the change in `docs/DEPLOYS.md`.

What is not judged:
- **Command text that does not exist yet or lives elsewhere.** A command word or option built at run time (`$X push -f`, `$(printf %s r m) -rf x`), anything run from a script file, an alias, a function or an interpreter (`python3 -c "import shutil; …"`, `bash -c "$CMD"`), and SQL spelled `DROP/**/TABLE`. The subagent git ban reads the command word of each segment (and the text of one `sh -c "…"` layer); a wrapper script hides a `git push` from it, and a separator inside quotes can make it over-split (`echo "done; git push later"` is denied).
- **A subagent's other writes.** A single-file `rm` or `mv`, a delete without a destructive label, and an Edit or Write of settings files, plugin files or `.claude/memokit.json` are not judged (the config snapshot below keeps the session's rules fixed).
- **Text read as data, and text still read as a command.** The masked view above also hides what a text tool runs: `python3` is on the list, so a recursive delete such as `os.system("rm …")` inside a quoted heredoc fed to `python3 -` is not seen by the recursive-delete rule (every quoted string of a command that runs python, such as `python3 -c '…'` or `echo '…' | python3`, is read as before; the guards never saw `shutil.rmtree` either). The remaining false positives are the commands outside the list and the shapes the masked view declines: `git commit -m "rm -rf x"`, `sed` and `awk` programs, any `$` or backquote (also inside quotes), a `#` comment or an unterminated quote still read as a recursive delete.
- **Remote changes.** `ssh`, `scp`, `rsync` to a host, `kubectl apply`, `helm install`, a push to a deploy branch and the like are not labelled (a force push is).
- **Write targets the shared extraction misses.** `cp f <state> 2>/dev/null`, `cp -t DIR`, a write inside `$( )`, a heredoc fed to a shell, a python or perl one-liner, a state file as the source of `ln`, a glob or `$X` as the name. An agent that deliberately bypasses the rule can therefore forge an approval grant (signed grants are a backlog candidate).
- **Very long commands.** A command of more than about 700 KiB runs past the guards' time budget and is denied (fail closed), as is any guard that crashes. A `tr` that prints wrong output makes the state-file check fail closed (`careful-state`).
- **Snapshot removal through a missed write target.** A subagent can remove the session snapshot through a write-target shape the extraction misses (a `mv`/`unlink` source operand is not a write target) and then delete `.claude/memokit.json`; after that its hooks are silent (no snapshot plus a deleted live config). This is the same deliberate-bypass family as grant forgery.
- **Subdirectory launch.** When Claude Code is started in a subdirectory of the repository and the live `.claude/memokit.json` is deleted during the session, the root stays that subdirectory, the session snapshot is not found and the subagent hooks stay silent (the same as in 0.9.2).
- **`mk-clean` reach is the agent's own environment.** It takes its reach from `CLAUDE_CODE_SESSION_ID` and `MEMOKIT_TEMP_ROOT` as the agent's shell sees them, so an agent that sets them on purpose reaches another session's scratchpad or a private `<dir>/<a>/<b>/scratchpad` tree (accepted, the deliberate-bypass family).
- **A snapshot is not a tamper-proof copy.** At session start memokit copies the validated `.claude/memokit.json` into the temp dir and every hook judges a subagent by that copy, even when the live file is deleted; a subagent that edits the live file changes nothing for the session. When the file changes or disappears, the next prompt shows one notice, and `/clear` or a new session adopts the change. The copy is a file of your user in a shared temp dir, so a process running as you can still replace it. With no snapshot (or a symlinked one) and the live config deleted, the subagent hooks are silent.
- **`/memokit:learn` matches sentences, not intent.** Pasted blocks (`<pasted_content>`), code fences and image tags are removed before matching; sidechain and meta records, texts starting with `<` and records that carry an origin other than human (automation and notification records) are skipped, and a compact summary is skipped only when its record has no origin. Records without an origin (older transcripts, some SDK and desktop entrypoints) are read by the older rules, so an automation record there can still match. A correction quoted as plain text inside a longer human message can match too. The skill shows every match in a table and you mark the ones that are not corrections; nothing is written without your approval.

## Türkçe

memokit, Claude Code için bir plugin'dir (kod projeleri Codex, Antigravity, Copilot CLI, VS Code ve Grok Build'den de kullanılır): ana oturum bir ajan orkestratörü olur; planlar, işi alt ajanlara dağıtır, sonucu kontrol eder ve sizinle konuşur. Bu, kod projelerinde de içerik projelerinde de (Claude Code, Codex, Antigravity) varsayılandır; her rolü hangi modelin dolduracağını siz seçersiniz ("Roller ve dış modeller"). Kod projesinde orkestratör üretim kodu yazmaz: kodu `memokit:coder` alt ajanı yazar, her dilimi `memokit:reviewer` onaylar. Oturum ritüelleri `docs/STATE.md` dosyasını güncel tutar; bağlam bütçesi aşılınca yapay zekâ kendi kararıyla ölçülü bir handoff yapar.

memokit'i **bir kez, kullanıcı düzeyinde** kurun:

```
/plugin marketplace add tsrmehmet/memokit
/plugin install memokit@memokit
```

`/plugin install` penceresinde kullanıcı kapsamını seçin (kabukta: `claude plugin install memokit@memokit --scope user`). Manifest `"defaultEnabled": true` ayarladığı için kurulumla birlikte memokit her projede etkin olur. `.claude/memokit.json` ya da (içerik projesinde) `.memokit/config.json` olmayan projelerde hook'lar sessiz kalır, `memokit:` önekli ajan ve skill'ler gereken dosya yoksa kendiliğinden durur; "`/memokit:init` çalıştırın" ipucu varsayılan olarak kapalıdır (`MEMOKIT_INIT_HINT=1` açar). `/memokit:init`, depoyu klonlayan herkese de memokit önerilsin mi diye sorar; yalnız evet cevabında projenin paylaşılan `.claude/settings.json` dosyasına `enabledPlugins["memokit@memokit"] = true` ve marketplace kaydını yazar. Önerilen cevap, depoyu siz yönetmiyor ve ekip onaylamadıysa hayırdır: bu kayıt her katkıcıya üçüncü taraf bir eklenti önerir, sizin için kullanıcı kapsamlı kurulum zaten yeterlidir. Güvenmediğiniz bir depoda ilk oturumdan önce `.claude/memokit.json` dosyasına bakın: `sessionStart.healthScript` her oturum başında, `graph.refreshScript` handoff'ta çalışır (deponun `.claude/settings.json` hook'larıyla aynı risk; memokit yalnız proje kökünün dışına çıkan betikleri reddeder).

Gereksinimler: bash 3.2 veya üstü ve jq; kod projeleri için git (içerik projesi gerektirmez); macOS veya Linux. memokit bunlarla çalışır; kod akışı superpowers üzerine kuruludur, init onu proje bazında önerir; yardımcı skill'ler Node 22.20 veya üstünü ister.

**Yardımcı skill'ler.** Kod projesinde `/memokit:init` (sonradan ortaya çıkan iş için `/memokit:discover`) işe uyan birkaç skill önerir, en çok beş. Onayınız olmadan hiçbir şey kurulmaz. Skill'ler yalnız bu projede etkin olur; superpowers indirmesi kullanıcı eklenti klasörünüzde durur ve başka yerde kapalıdır, makineye kurulacak bir program ya da bir marketplace için ayrıca onay istenir. Sonradan yeni bir iş türü çıkınca arama yapılır ve size sorulur, her görevde değil. Kurallar ve liste `core/procedures/skills.md` ile `skill-list.md` dosyalarındadır. İçerik projeleri init sırasında aynı öneriyi alır; projeye sonradan katılan bir araca kurulu skill'ler bir kez önerilir.

- Bir skill'in güvenlik bulguları kurulmadan önce size gösterilir.
- `npx skills` `--no-telemetry` ile çalışır.
- `npx skills` Node 22.20 veya üstünü ister; yoksa init bunu söyler ve elle kurulum yolunu verir.

**Kararlar ve tuzaklar.** Kalıcı her karar `docs/decisions/` altında küçük bir dosyadır, koddaki her tuzak da `docs/patterns/` altında. `docs/DECISIONS.md` ve `docs/PATTERNS.md` memokit'in bir betiğinin bu dosyalardan yazdığı dizinlerdir: hâlâ geçerli her kayıt için, konuya göre bir satır. Bir kaydı bulmak için ajan `mk-find` komutunu birkaç sözcükle çalıştırır (`mk-find <sözcük> …`). Uyan kayıtların kısa listesini alır; onları sonradan değiştiren kayıtlar da listededir. Sonra yalnız uyan dosyaları açar. Codex ve Antigravity aynı betiği yoluyla çalıştırır. Copilot CLI, VS Code ve Grok Build'de bu komut denenmedi; bulunmadığı yerde ajan, kabuğu olmayan ajan gibi dizinde arar. Ajan dizini elle düzenlemez. Kayıtlara ayrılan eski bütün dosya `docs/archive/` altına konur. Yeni proje boş karar diziniyle başlar. `docs/DECISIONS.md` ya da `docs/PATTERNS.md` başka bir şeyse (tablo, başlıklar, düz yazı) veya `docs/decisions/` ya da `docs/patterns/` klasöründe projenin kendi dosyaları varsa o taraf kendi düzeniyle devam eder ve dönüştürülmez; diğeri bundan etkilenmez. Kod projesinde bir tasarım, plan ya da kararın ertelediği iş aynı commit'te `docs/BACKLOG.md` satırını alır. Kurallar: `core/procedures/records.md`.

**Bakım.** Kurallar ve skill'ler zamanla yalnız büyür. `/memokit:upkeep` (Codex'te `$memokit:upkeep`, Antigravity'de `/upkeep`, ya da "bakım yap") bu projede ajana yüklenenleri ölçer: dosyalar ve boyutları, ölü yollar, tekrarlar, skill'ler ve kullanımları. Kullanım kaydı olmayan araçta sonuç "bilinmiyor"dur. Kısa bir tabloyla neyin silineceğini, değişeceğini ya da taşınacağını önerir; o madde için onayınız olmadan hiçbir şey değişmez. Modelin artık gerek duymayabileceği bir kural yalnız deneme süreli çıkarılır (her kayıt yerinde, projeninkinde ve sizinkinde, aynı anda en çok beş) ve geri konabilir; güvenlik, onay ve geri alınması zor işlerin kuralları denemeye konmaz. Kullanıcı düzeyindeki dosyalarınızdaki değişiklikler ayrıca sorulur. Skill silinmez, yedek klasöre taşınır; eklenti silinmez, kapatılır. memokit'in kendi metinleri projeden değiştirilmez. Kayıtlar `docs/upkeep/` altındadır; git'in izlemediği metin (git'siz projede proje klasörünün dışındaki metin) `~/.memokit/upkeep/` altında kalır. Bakım kendiliğinden başlamaz. Bu projede kullandığınız modelle yapılmış bir kayıt yoksa ya da son kayıt 60 günlükse `/memokit:resume` tek satırla hatırlatır; 14 günden yeni kurulan projede hatırlatmaz; "sonra" derseniz 14 gün susar.

**İçerik projeleri (Claude Code, Codex ve Antigravity).** Kod değil içerik üretilen bir klasörde (video kanalı, yazı, araştırma) git gerekmez; kod projesinin korumaları, `memokit:coder` / `memokit:reviewer` ajanları ve test katmanı yoktur; işi seçtiğiniz rollerle alt ajanlar ve dış modeller yapar. Git'li klasör kod projesi sayılır (init bunu söyler, düzeltebilirsiniz), git yoksa sorulur. Kurulum `/memokit:init` (Codex'te `$memokit:init`, Antigravity'de `/init`), devir `/memokit:handoff` / `$memokit:handoff` / `/handoff`, devam `/memokit:resume` / `$memokit:resume` ya da Codex ve Antigravity'de düz "devam et" (Antigravity'de `/resume` memokit'in değil, `agy`'nin kendi konuşma seçicisidir). Durum `docs/STATE.md` dosyasındadır; başka bir oturum yazdıysa handoff üzerine yazmaz, birleştirir. Codex eklenti becerilerini `/` menüsünde değil `$` ile listeler. Codex'te eklenti kurulduktan ve Codex eklentisini değiştiren her güncellemeden sonra hook'ları onaylamanız gerekir ("Hooks need review" ya da `/hooks`). Antigravity'de kurulum ya da güncelleme kabukta `agy plugin install https://github.com/tsrmehmet/memokit/tree/main/core` komutuyla yapılır, ardından yeni bir `agy` oturumu açılır; agy 1.5.22 ya da üstü gerekir (eskisinde hook'lar sessiz kalır). Ölçümlerimiz agy 1.6.3 ile, kullanıcısız (headless) denemelerde ve bir ekran oturumunda, yerel klasörden kurulumla yapıldı: hook onayı istenmedi; bu adresten kurulum ve güncelleme de agy 1.6.3 ile çalışıyor. `/plugin` ekranında memokit'in yanında `needs review` yazıyorsa orada inceleyip onaylayın. Codex ve Antigravity telefona bildirim göndermez. Ayrıntılar: "Content projects".

**Copilot CLI (yalnız kod projeleri; Copilot CLI 1.0.129 ile ölçüldü, 1.0.15 memokit'i yükler ve hiçbir şeyi korumaz).** Kabukta `copilot plugin marketplace add tsrmehmet/memokit`, sonra `copilot plugin install memokit@memokit`. Ajan şunu söyler: "Projende yeni bir oturum aç ve 'memokit init' de." (`memokit:init` becerisi; proje git deposu olmalı). Copilot'ta doğrudan `owner/repo`'dan kurmak kullanımdan kaldırılıyor (deprecated). Güncelleme: `copilot plugin update memokit@memokit` (0.15.0'dan 0.16.0'a geçiş denendi). Sınırlar: bağlam uyarısı, handoff denetimi, bildirim (push) denetimi ve alt ajanların arka plan ve temp boyutu denetimleri çalışmaz; telefon bildirimi, scratchpad ve `mk-clean` yoktur; ajanlar `mktemp -d` kullanır ve geride kalanı adıyla bildirir. `.claude/settings.local.json` hook'lara ulaşmaz; acil durum için `MEMOKIT_GUARD_OFF=1 copilot` ile başlatın. Rol başına model yerel sahte bir model sağlayıcıyla ölçüldü; birkaç şirketin gerçek model adları ücretli planla denenmedi. Yalnız Auto sunan bir hesapta adı verilen her model reddedilir: `init` üç role de `session` yazar. Dış Codex koşusu Copilot'un kabuğundan denendi. Kod projelerinde `/memokit:learn`, oturum istatistikleri ve kazanç satırı yalnız Claude Code'dadır; içerik projeleri desteklenmez. 20'den fazla dosya değiştiren ya da yaklaşık 3 saniyede incelenemeyen yama reddedilir: bölün.

**VS Code (Copilot) (yalnız kod projeleri; VS Code 1.151 ile ölçüldü; sohbet motoru Copilot CLI 1.0.125).** "Chat: Install Plugin from Source" komutuyla `tsrmehmet/memokit` kurulur. Kurulum `~/.copilot/installed-plugins/_direct` klasörüne gider; Copilot CLI ve tüm VS Code profilleriyle paylaşılır. Kurulum sonrası cümle aynıdır. Bu kurulumda `copilot plugin list`, `copilot plugin update memokit` (güncelken "already up to date") ve `copilot plugin uninstall memokit` çalışır; gerçek bir sürüm değişikliği yalnız Copilot CLI'da denendi. `init`, yan yana iki coder, devam mesajı, incelemeler, handoff ve yeni sohbette "continue" uygulamada denendi. Sınırlar: çalışmayan denetimler Copilot CLI ile aynıdır; `.claude/settings.local.json` Copilot hook'larına ulaşmaz; acil durum için VS Code'u tamamen kapatıp terminalden `MEMOKIT_GUARD_OFF=1 code <klasör>` ile başlatın (kapatana kadar her pencerede geçerlidir; uygulamada değil, VS Code'un sohbet motorunda ölçüldü); rol başına model aynı motorda yerel sahte bir sağlayıcıyla ölçüldü, ücretli planla denenmedi: model seçimi olmayan hesap adlı modeli reddeder ve üç role de `session` yazılır; dış model koşusu burada denenmedi; kod projelerinde `/memokit:learn`, oturum istatistikleri ve kazanç satırı yalnız Claude Code'dadır; içerik projeleri desteklenmez; 20'den fazla dosya değiştiren ya da yaklaşık 3 saniyede incelenemeyen yama, Copilot CLI'daki gibi reddedilir.

**Grok Build (Cursor'un yeni adı; yalnız kod projeleri; 3.36.4 ile ölçüldü).** Grok Build, Claude Code'da kurulu eklentileri kendiliğinden yükler: ayrıca kurmayın (her hook iki kez çalışır). Claude Code yoksa `~/.cursor/plugins/local/memokit` içine deponun bir kopyası yeterli olmalı (bir denemede oradaki klasör hemen yüklendi); clone ile kurma ve güncelleme denenmedi. Güncelleme: memokit'i Claude Code'da güncelleyin; Grok Build'in yeni sürümü nasıl aldığı denenmedi. Kurulum sonrası cümle aynıdır. Sınırlar: çalışmayan denetimler Copilot CLI ile aynıdır ve telefon bildirimi yoktur; yeni açılan pencerenin ilk sohbeti açılış almadı; memokit ilk mesajda `/memokit:resume` ya da yeni sohbet önerir; bu modele ulaşmazsa yeni sohbet açın. Rol başına adlı model denenmedi; ücretsiz planda Grok Build reddettiği Claude modeli yerine alt ajanı kendi modeliyle başlattı. `init`, yan yana iki coder, bitmiş ajana devam mesajı, handoff ve "continue" bu sürümle uygulamada denenmedi (ücretsiz planın kullanım sınırı denemeyi bitirdi); guard'lar uygulamada ya da orada kaydedilmiş çağrılarla ölçüldü. Grok Build'den dış model koşusu denenmedi. Acil durum için projeyi terminalden yeni pencerede açın: `MEMOKIT_GUARD_OFF=1 "/Applications/Grok Build.app/Contents/Resources/app/bin/grok-build" --new-window <klasör>` (macOS yolu; o pencerede geçerlidir). Eski Cursor CLI (`cursor-agent`) kod projeleri için desteklenmez (alt ajanı işaretlemez, coder yazamaz, mesaj ve tur sonu olayı yoktur); yazma koruması ve yıkıcı komut koruması orada kabuk komutlarını yargılıyor olmalı (bu sürümle CLI'da denenmedi), alt ajanın commit'i engellenmez. Kod projelerinde `/memokit:learn`, oturum istatistikleri ve kazanç satırı yalnız Claude Code'dadır; içerik projeleri desteklenmez.

**Hangi araçta ne çalışır.**

| | Claude Code | Codex | Antigravity | Copilot CLI, VS Code | Grok Build |
|---|---|---|---|---|---|
| İçerik projeleri | var | var | var | yok | yok |
| Kod projeleri | var | var, kurulum Claude Code'da | var, kurulum Claude Code'da | var | var |
| Korumalar | var | yok | yok | var | var |
| Yan yana çalışma | var | var, aynı anda en çok 3 alt ajan | var | var | bu sürümle denenmedi |
| Roller | `claude` tablosu | `codex` tablosu | `antigravity` tablosu | `copilot` tablosu | `cursor` tablosu |
| Effort | modelle birlikte sorulur | modelle birlikte sorulur | model adının parçası | modelle birlikte sorulur (VS Code'da ölçülmedi) | yok |
| Commit | orkestratör | orkestratör: her biri onayla ya da izin profiliyle | orkestratör, sandbox dışında | orkestratör | orkestratör |
| Telefon bildirimi | var | yok | yok | yok | yok |
| Bağlam uyarısı | var | var | var | yok | yok |
| Kod grafiği | her handoff'ta | tazelenmez | tazelenmez | her handoff'ta | her handoff'ta |

**Codex ve Antigravity'de kod projeleri.** Kod projesi Claude Code'da kurulur (`/memokit:init`); bu iki aracın kendi init'i sonra gelecek. Eklentiyi içerik projelerindeki gibi kurun, proje klasörünü açın ve "devam et" deyin. Codex'te kurulumdan ve güncellemeden sonra hook'lar onayınızı bekler; onaylayana kadar `$memokit:resume` ile başlayın (bir denemede düz "devam et" orada beceriye ulaşmadı). Açılışta `docs/STATE.md`, etkin koşular, aracın rol tablosu, kısa çalışma modeli ve `.claude/memokit/rules.md` gelir, `CLAUDE.md`'nin okunması istenir. Claude Code açılışının öteki ekleri (sağlık betiği, izlenen belgeler, artakalan worktree ve temp raporu ve otomatik temizliği), `/memokit:learn`, oturum istatistikleri ve kazanç satırı yoktur. Bağlam uyarısı bu iki araçtaki kod projelerinde 175.000 token'da (Codex'te pencerenin %80'ini de geçmeden), sonra her 25.000'de bir gelir; `contextBudget.limitTokens` orada kullanılmaz. Roller ilk alt ajandan önce bir kez sorulur; Codex aynı anda en çok 3 alt ajan çalıştırır. Codex'in varsayılan sandbox'ı `.git` içine yazamaz: memokit ilk commit'ten önce projenin `.codex/config.toml` dosyasına bir izin profili yazmayı sorar ve aynı soruda o oturumdaki yerel commit'ler için de onayınızı ister. Profil `.git`'i açar, `.git/hooks` ve `.git/config` salt okunur kalır, o projedeki her Codex oturumu için geçerlidir ve projenin Codex'te güvenilir (trusted) olması gerekir. Profil olmadan her commit, worktree ve birleştirme onay ister. Açık olan bir Codex oturumu, o sırada yazılan profili okumaz (ölçüldü): o oturumdaki commit'ler yine onay ister, profil sonraki oturumdan itibaren geçerlidir. Onay anahtarı: `~/.codex/config.toml` içindeki `approvals_reviewer = "user"` satırıyla, bir komut sandbox dışına çıkmadan önce inceleyici model yerine siz onaylarsınız. Satır o dosyada ilk `[table]` satırının üstünde durmalıdır, yoksa Codex onu sessizce yok sayar; tüm projelerinizi etkiler, bu yüzden yalnız siz eklersiniz. Antigravity için memokit anahtar önermez: yalnız sandbox dışına çıkan komutta soran bir ayar yoktur, `toolPermission: strict` her komutta sorar.

**Araçlar arasında geçiş.** Bir araçta handoff yapın, aynı klasörü ötekinde açın ve "devam et" deyin. Durumu ve onu bırakan aracın adını `docs/STATE.md` taşır; yarım kalan paralel koşu ledger'ından (`.claude/memokit/runs/`) sürer, görev metinleri ve raporlar `.memokit/runs/` altındadır. İkisi de git'e girmez: koşu aynı çalışma klasörüyle taşınır, taze bir clone ile değil. Başka aracın ajanı sürdürülemez; yenisi aynı görev metnini alır ve worktree'den devam eder. Her aracın kendi rol tablosu vardır. Aynı kod projesinde aynı anda iki oturumu yalnız git yakalar.

**Codex ve Antigravity'de neyi hiçbir şey korumaz.** Bu iki araçta memokit hiçbir koruma çalıştırmaz. Orkestratörün kod yazmasını, bir alt ajanın commit atmasını, push etmesini, geçmişi değiştirmesini ya da dosya silecek bir komut çalıştırmasını hiçbir şey durdurmaz; onay kodu da, tur ya da alt ajan sonu denetimi de yoktur. Aracın kendi sorusuna da güvenmeyin: Codex'te bir inceleyici model (`auto_review`) sandbox dışındaki komutu size sormadan onaylayabilir, Antigravity'de `BypassSandbox` ile çalışan komutlar, proje dışına yazma dahil, sorusuz çalıştı. İnceleyici testleri koşturduğu için dosya yazabilir. Korumanın yerinde yalnız modele uyması söylenen metin vardır.

**Denenmeyenler.** Yalnız ekransız (headless) denendi: Claude Code'un başlattığı bir kod projesi koşusunu sürdürmek (devam etme, iki görev yan yana, inceleme, birleştirme, handoff); Antigravity'de kurulu eklenti ve `memokit-coder`, `memokit-reviewer` ajanlarıyla, Codex'te proje hook'ları ve memokit becerilerinin kopyalarıyla. Denenmeyenler: Codex'te ya da Antigravity'de başlangıcından kapanışına kadar bütün bir koşu; Codex'te kurulu eklenti hiç (kod projesinde); Codex'in ekranlı kullanımı ve izin profilinin kendi `sandbox_mode` ya da `default_permissions` ayarınızla birlikte davranışı. Hook'lar onay beklerken `$memokit:resume` yalnız onun yerine duran bir proje becerisiyle ölçüldü. Antigravity'de `memokit-analyst` ajanı ve ekranlı kullanımda hangi komutların sorulduğu. Copilot'ta ücretli planla birkaç şirketin modelleri tek tabloda. Grok Build'de kendi paragrafında denenmedi denenler.

**Güncellemeler.** Claude Code: bu marketplace için otomatik güncelleme varsayılan olarak kapalıdır; `/plugin` → Marketplaces → memokit'ten açın. Elle: `claude plugin marketplace update memokit`, sonra `claude plugin update memokit@memokit --scope user` ve yeni oturum. Codex: elle `codex plugin marketplace upgrade memokit` (eklentiyi de günceller; 0.17.1'den 0.18.0'a denendi), ardından hook'ları yeniden onaylayın. Antigravity: güncelleme komutu yoktur, kurulum komutunu yeniden çalıştırın.

**Roller ve dış modeller.** Orkestratör oturumun modelidir, ayar değildir. memokit'in yerleşik modeli yoktur: roller her araç için ayrı tablodadır (`roles.claude`, `roles.codex`, `roles.antigravity`, `roles.copilot`, `roles.cursor`; `.claude/memokit.json`). Tablosu olmayan araçta ilk alt ajandan önce bir kez sorulur, eksik rol tek başına sorulur. Doğrudan `roles` altındaki eski düz tablo Claude Code'unki sayılır (0.15.0 ve eskisi yeni biçimi okuyamaz). "Rolleri değiştir" demeniz (ya da init'i yeniden çalıştırmanız) yeter. Tablosu olmayan içerik projesi rolleri seçme teklifiyle açılır, eski bir proje `AGENTS.md` bloğunu o adımda alır. Öneri bulunduğunuz araç içindir, karar sizindir. Claude Code: analyst ve coder `sonnet` (orta effort), reviewer `opus` (yüksek). Codex: en yeni Luna, Sol, Astra. Antigravity: Gemini Hydrogen (Medium), Neon (Medium), Carbon (High). Copilot: aileler (Haiku ya da Luna, Sonnet ya da Sol, Opus; varsa reviewer başka şirketten), adları model seçicisinden siz okursunuz. Grok Build: `session` ya da seçiciden daha güçlü bir reviewer. Yalnız Auto sunan hesapta üç rol de `session` olur. En güçlüsü reviewer'dır ve kotayı en hızlı o kullanır; daha ucuzunu seçebilirsiniz. Antigravity ve Grok Build tablosunda `effort` yoktur. `coder` her zaman oturumun aracındaki bir modeldir (o aracın sunduğu herhangi bir şirketin modeli); `analyst` ve `reviewer` Claude Code, Codex ya da Antigravity de olabilir, yalnız okur. İçerik projesinde en çok 8 rol vardır (`.memokit/config.json`), dış model yalnız kendi iş klasörüne yazar. Tüm incelemeler reviewer satırıyla yapılır (dilim, ikinci inceleyici, reddedilen Fable sonrası tekrar, batch incelemesi). Kod projesinde dış rol için rol adımı yedek modeli sorar ve `fallback` alanına yazılır (kendi aracınızın model adı ya da `false`). Claude Code'unki dışındaki her tabloda yazılmalıdır; eski `true` ya da `fallback`'siz Claude Code kaydında inceleme `opus`, analiz `sonnet` olur. Dış model çalışamazsa iş yedeğe geçer ve tek satırla söylenir (başarısız ya da boş cevapta önce bir kez daha denenir); `"fallback": false` olan rolde iş açık kalır. Alanlar: `tool`, `model`, `effort`, `for`, `web`, `fallback`. Fable hiçbir zaman kendiliğinden başlamaz: rolü (ya da yedeği) siz `fable` yaparsınız ya da o işe evet dersiniz. Claude Code dışında güvenlik yükseltmesinde hangi modelin yeniden bakacağı size sorulur.

**Dış model ne okur, içerik nereye gider.** İçerik aracın şirketine gider (Claude Code: Anthropic, Codex: OpenAI, Antigravity: Google). Bu, okuduğu dosyaları, ona yazılan görev metnini ve incelemede durum ile diff'i kapsar. `"web": true` olan rolde içerik web'e de çıkabilir: arama sözcükleri dışarı gider, Claude Code ve Antigravity her adresi açabilir ve adresin içinde proje içeriği taşınabilir. Yalnız iş gerektiriyorsa açın. Rol tablosu projenin ayar dosyasındadır: paylaşılan bir depoda, dış bir rolü kim commit ederse o araçta oturum açmış herkes için seçmiş olur. Dış rolü olan bir oturumda Claude Code (açılışta) ve Codex (ilk mesajla) rolü ve şirketi söyleyen tek satır gösterir; `codex exec` göstermez, Antigravity'de modele bunu ilk dış koşudan önce söylemesi yazılıdır. `.git`, `.env*` dosyaları ve proje kökündeki `secrets/` dışında tüm proje klasörünü okur. Alt klasördeki `secrets/` ve `.git` (projenin içindeki başka bir depo) kapalı değildir; Antigravity'de `node_modules` içindeki `.env*` de kapalı değildir. Modelin kendi dosya okuma kuralları yalnız küçük harfli `.env*` adını anar; bu yüzden `.ENV` ya da `.Env.local` adlı bir dosyayı kapalı saymayın. İncelemeye eklenen durum ve diff bunları her durumda dışarıda bırakır. Aracın ihtiyaç duyduğu sistem dosyaları açıktır; Claude Code işçisinde yalnız sayılı yerler (ev klasörü, `/Users`, `/Volumes`, `/home`, `/mnt`, `/media`, `/srv`, `/root`, geçici ve giriş klasörleri) kapalıdır. Yalnız kendi iş klasörüne (kod projesinde boş bir geçici klasöre) ve kendi geçici klasörüne yazar. Sizin kurallarınız, eklentileriniz ve bağlı servisleriniz yüklenmez, oturum anahtarlarınız geçmez. Giriş klasörleri (`~/.codex`, `~/.claude`, `~/.gemini`) kopyalanmaz; bunlardan birini içeren proje, ev klasörü ve geçici klasördeki proje reddedilir. Antigravity'nin geçici ev klasöründe çalışma süresince giriş anahtarlığınıza bir bağlantı durur. Sınırlar her aracın kendi sandbox'ı ve izin kurallarıyla konur ve **yalnız macOS'ta ölçülmüştür**; Linux'ta gerçek araçlarla ölçülmedi, Antigravity dış model olarak Linux'ta kapalıdır. Antigravity'de her dosya okumasından önce memokit'in kendi denetimi de çalışır: dosya aracı bir dosyayı yalnız düz tam yoluyla, bağlantısız açar. Codex oturumundan başka şirketin aracını başlatmayı sandbox'ı engeller; her başlatma sandbox dışına çıkmak için onay ister, bu onayı Codex size sormadan kendisi de verebilir (`auto_review`).

**Ne kazandırır.** İş alt ajana gidince ana oturumun bağlamı dolmaz. Bu bağlam kazancıdır, toplam token kazancı değildir: alt ajan 20-30k token ile başlar; Codex ile iki küçük metinlik bir denemede (2026-12-24) alt ajanlı yol 216k, alt ajansız yol 57k girdi token'ı harcadı. Aynı gün yerel oturum kayıtlarında ölçülen: memokit deposunda 18 oturumda ana bağlam tepe medyanı 328k iken alt ajan bağlamları toplamı yaklaşık 1,1M; bir içerik projesinde 13 oturumda 296k ve yaklaşık 320k, ana bağlamdaki metnin yarısı komut çıktısıydı. Handoff sonunda okunabiliyorsa "kazanç satırı" yazılır: `2 alt ajan · bu oturuma girmeyen yaklaşık 0,2M token · bu oturum: 210k`; tahmin yapılmaz.

Ardından memokit'i kullanacağınız git deposunda `/memokit:init` çalıştırın. Yeni ya da boşa yakın bir depoda klasörü kod projesi sayar (bunu söyler), yalnız adı, etiketi, dili, ne yapılacağını ve rollerin modellerini sorar, `.claude/memokit.json` dosyasını yazar ve `/memokit:discover`'u önerir (keşif → tasarım → teknoloji kararı; korunan klasörler, kod grafiği (graphify) gibi sorular teknoloji kararının sonunda, seçilen yığına göre önerilerle gelir). Kodu olan bir depoda keşfi atlamayı önerir ve hepsini hemen sorar. `graph` ayarlıysa her handoff kod grafiğini tazeler (yalnız kod, LLM yok; Codex ve Antigravity'den yapılan handoff grafiği tazelemez); handoff'un son adımı telefonuna bildirim gönderir (Remote Control bağlıyken). Türkçe yanıt ve hook mesajları için `memokit.json` içinde `"language": "tr"` ayarlayın. Acil durumda korumaları kapatmak için `MEMOKIT_GUARD_OFF=1` değerini `.claude/settings.local.json` içindeki `env` bölümüne yazın ya da `claude`'u başlatmadan önce dışa aktarın. Kişisel bir altyapıdır, olduğu gibi paylaşılır; destek garantisi yoktur. Yıkıcı komutlar (force push, reset --hard, özyinelemeli rm, yıkıcı SQL, kubectl/helm delete ve projenin `careful.patterns` kalıpları) korumaların çalıştığı araçlarda engellenir; onay için bir sonraki mesajınıza `onay <kod>` ile başlayın. Bu bir kaza önleme korkuluğudur, sandbox değildir: yalnızca komut metnine bakar. 64 KiB'tan uzun (ya da 1000'den fazla rm komutu içeren) bir komut denetlenmez, `too-large` olarak engellenir; uzun dosyaları Write aracıyla yazın ya da onay kodu verin. Kırmızı ve flaky testler için `/memokit:triage`. PDF, DOCX, PPTX ve XLSX dosyaları isteğe bağlı olarak markitdown ile Markdown okunur (`"convert": {"markitdown": true}`; markitdown'ı siz kurarsınız: `uv tool install 'markitdown[pdf,docx,pptx,xlsx]'`); taranmış PDF'ler, görseller ve sohbete yapıştırılan ekler eskisi gibi okunur ("PDF and Office files").

İki ya da daha çok bağımsız görev kaldığında orkestratör `/memokit:parallel`'i sormadan başlatır ve bunu söyler (`parallel.auto` yok sayılır; `review.model` de, inceleyicinin modeli `roles.reviewer`'dan gelir). `/memokit:parallel`: her şerit (lane) kendi git worktree'sinde çalışır (aynı deponun, kendi dalı ve dosyaları olan ayrı bir çalışma klasörü; şeritler birbirinin dosyasının üzerine yazamaz). Akış: analiz → plan onayı → öngörülen tüm kararlar tek seferde sorulur → en fazla `parallel.maxCoders` şerit aynı anda → her dilimin inceleyici rolünün modeliyle gözden geçirilmesi (kimlik doğrulama, yetki, kişisel veri, ödeme, sırlar ya da kriptografi söz konusuysa onayınla Fable) → sırayla birleştirme → worktree ve dalın hemen temizlenmesi → reviewer satırıyla tüm batch'in gözden geçirilmesi → Tier 2 sorusu. Testler iki katmanlıdır (WORKING-MODEL.md §9): Tier 1 (build + birim testleri + dilimin yeni testleri) her dilimde; ağır kapılar (Tier 2) batch başına bir kez ve yalnız kullanıcı onaylarsa. Komutlar `.claude/memokit/gates.md` dosyasındadır. Koşunun durumu git'e girmeyen yerel bir ledger dosyasında tutulur, handoff ve resume onu sürdürür. Artakalan worktree ve `mk/*` dalları oturum başında raporlanır; 0.6.1'den beri birleşmiş, temiz ve `scratch.staleAfterHours` boyunca kullanılmamış olanlar ile önceki oturumların eski temp dosyaları arka planda otomatik silinir; kullanımı yalnız Claude Code'un oturum kayıtları gösterir; bu yüzden başka bir aracın (Codex, Antigravity, Copilot, Grok Build) ajanının temiz, birleşmiş worktree'si, `scratch.staleAfterHours` boyunca index yazılmamışsa ve içinde süreç yoksa kullanılmamış sayılıp silinir; `MEMOKIT_AUTOCLEAN_OFF=1` otomatik silmeyi kapatır ve onu korur; geri kalanları `/memokit:sweep worktrees` onayınla siler, birleşmemiş ya da değişiklik içeren iş hiçbir zaman otomatik silinmez; etkin bir koşunun (ledger `status: active`) şeritleri artakalan sayılmaz, oturum başı o koşuyu adıyla anar. `git worktree remove --force` bir onay kodu ister (`git-worktree-force`).

0.5.x'ten yükseltirken: test komutlarını `coder.md` dosyasından `.claude/memokit/gates.md` dosyasına taşıyın (`## Tier 1`: build + birim testleri, zaten çalışan bir dev container'a exec dahil; `## Tier 2`: entegrasyon, container başlatma, Docker paketleri, E2E) ve `coder.md` içindeki dilim başı ağır kapıları kaldırın; ya da bunu bir sonraki oturuma bırakın, `/memokit:resume` bir kez sorar. Ayrıntılar: "Upgrading from 0.5.x".

0.10.0'dan beri: koruma katmanı küçüldü. Uzak değişiklik pencereleri (`remote`), çalışma anı bütünlük denetimi ve alt ajan silme/taşıma çözümleyicisi kaldırıldı; `remote` ve `careful.patterns[].target` yok sayılır. Kalanlar: ana oturum korunan klasörlere kod yazmaz, alt ajan git yazma komutlarını, uzak push/pull/`gh pr merge` işlemlerini ve başka ajana devri yapamaz, yıkıcı komutlar onay kodu ister (alt ajana hiç verilmez), memokit'in durum dosyaları adlarıyla korunur ve oturumun yapılandırma kopyası alt ajanları yargılar. Deploy ve sunucu değişikliği için kapı yoktur: `WORKING-MODEL.md` §10 planı, sohbette onayınızı ve `docs/DEPLOYS.md` kaydını ister. Bu kurallar kazaları önler; sınır Claude Code'un sandbox'ıdır. Orkestratör de alt ajan da kendi scratchpad geçici dosyalarını `mk-clean <yol>…` ile onaysız siler (zincirleme serbest; 1024 bayt ve üstü ya da satır sonu içeren yol reddedilir); yedek olarak tek düz `rm -rf <scratchpad>/<dizin>` komutu kodsuz çalışır. Zincirli `rm` silme, `git worktree remove --force` ve `git branch -D` ana oturumda onay kodu ister (alt ajana doğrudan reddedilir). Yargılanmayanların listesi: "What these guards are for".

Zaten bir yapay zekâ kurulumu olan projede (CLAUDE.md, AGENTS.md, başka araçların kuralları, `.claude/` ajan/skill/hook'ları, eski per-repo hook'lar) `/memokit:init` benimseme (adopt) kipine girer: temiz çalışma ağacı ister, tek bir tablo gösterir ve onayınıza kadar hiçbir şey yazmaz. Claude'a ait kaynaklar memokit yapısına taşınır; diğer araçların dosyaları bayt bayt aynı kalır (içerik `(source: ...)` etiketiyle kopyalanır); `AGENTS.md` asla düzenlenmez, `CLAUDE.md` onu `@AGENTS.md` ile içe aktarır ve çelişen maddeler hemen altında bir geçersiz kılma bölümünde listelenir. Belirli dosya kalıplarına bağlı kurallar `paths:` ile `.claude/rules/` altına gider; `rules.md` her istemde eklendiği için küçük (yaklaşık 1,5 KB) tutulur. Kişisel dosyalara (`CLAUDE.local.md`, `.claude/settings.local.json`) dokunulmaz; tek istisna onayladığınız Artifact deny kuralıdır. Claude Code'un projeye ait otomatik hafıza (auto-memory) klasörü de okunur: hafıza dosyaları hiç düzenlenmez, taşınmaz ya da silinmez; kullanılabilir içerik `(source: memory/<dosya>)` etiketiyle kopyalanır ve hedefi git'te takip edilen bir dosya olan satır, onaydan önce kişisel bilgi açısından kontrol edebilmeniz için işaretlenir. Doldurulmamış `{{UPPER_CASE}}` yer tutucusu taşıyan ve başlık, boş satır, `>` alıntı satırı ve HTML yorumu dışında bir şey içermeyen bir `CLAUDE.md`/`AGENTS.md` şablonu yapay zekâ kurulumu sayılmaz; böyle bir kök `CLAUDE.md`, git'te takip ediliyor ve değiştirilmemişse onayınızla memokit'in kendi `CLAUDE.md`'siyle değiştirilir. Sonuç tek bir commit'tir; geri almak için `git revert`. Ayrıntılar: "Adopting an existing AI setup".

## License

MIT. See [LICENSE](LICENSE).
