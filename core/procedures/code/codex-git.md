# Commit permission of Codex

Only for Codex. `<core>` is the memokit folder that holds `procedures/`; actions in **bold** are in `<core>/procedures/tools.md`.

Codex's default sandbox cannot write in `.git`, so a commit, a worktree and a merge fail there or ask for an approval. A permission profile in the project's `.codex/config.toml` opens it.

**When:** once, before the first commit, worktree or merge of a code project in Codex. If `.codex/config.toml` of the main project root already holds the profile, skip the profile question. In a session that started with the profile, ask neither question and do steps 2 and 3 of "Yes" once. If the profile is already on disk but this session started without it, ask only for the yes to local git operations. A task that says to commit or merge, and an answer about the user's own approval setting, are no answer to this question: ask it all the same.

## Look first
- The project's `.codex/config.toml`, if there is one.
- The same two keys in the user's config (`~/.codex/config.toml`, or `config.toml` in the folder of `CODEX_HOME`): `grep -nE '^[[:space:]]*(sandbox_mode|default_permissions)[[:space:]]*=' "<file>"`. Read nothing else of that file.
- An own `sandbox_mode` or `default_permissions` in either: it must not be combined with the profile (Codex's documentation; not measured). Write nothing, show the line and **ask the user** how to go on.

## The profile

```toml
default_permissions = "memokit-git"

[permissions.memokit-git]
extends = ":workspace"

[permissions.memokit-git.filesystem.":workspace_roots"]
".git" = "write"
".git/hooks" = "read"
".git/config" = "read"
```

Show it, and say in plain words:
- It opens `.git` of this project: commits, branches, worktrees and merges run without an approval, and so does any other write in `.git`, a change of history included.
- `.git/hooks` and `.git/config` stay read-only (a write to them was refused in a trial).
- Only with submodules (a `.gitmodules` file, or a `.git/modules` folder): the hooks and the config of a submodule stay writable with this profile. The line `".git/modules" = "read"` under the last line of the profile closes them, and then a commit inside a submodule needs an approval; offer that line in the same question. It does not cover a submodule set up inside a worktree.
- It applies to every Codex session in this project, not only to memokit's.
- It counts only in a trusted project: the project must be trusted in Codex, else Codex skips the file (its documentation; not measured).
- `.codex/` is read-only in the sandbox. Writing it needs an approval, which Codex may give itself (`auto_review`) without asking, so this question is the one to count on.
- The file is part of the project and it holds no path of this machine: commit it, and whoever has the project and trusts it in Codex gets the same permission, or keep it out of git with a `.codex/config.toml` line in `.gitignore`.

Then **ask the user**, then wait: write it and commit it, write it and keep it out of git, or no. Recommend yes, committed, for a project that is the user's own. In the same message, ask for the user's yes to local commits, worktrees and merges in this flow for this session. Name the branch and say that there will be no push. Until the profile counts, each of these operations needs an approval. Codex may grant it itself (`auto_review`) or refuse it if the user has not clearly authorized the operation. In a trial it refused a commit once, and all three commits passed after an explicit yes.

A yes to either question answers only that question. If the user answers only one, ask for the other. Go on with local git writes only after the user says yes to them.

## Yes
Write the file only after the yes.
1. An existing `.codex/config.toml` is never overwritten: show the lines to add, and add them after the yes. The `default_permissions` line stands above the first `[table]` line, else Codex ignores it without a word; the two tables go to the end. A `[permissions.memokit-git]` with other values is already there (that one `.git/modules` line more is no other value): show both and ask.
2. A running session does not read a profile written during it (measured), so the commit right after the yes is refused at `.git`. Say so and go on by approvals in this session with the user's yes to local git operations. The profile counts from the next session. There make the first commit that is due without leaving the sandbox (never an empty commit). Refused there too: check that the project is trusted.
3. After that commit in the new session (before it all of `.git` is refused, so a refusal proves nothing), from the main project root: `: > .git/hooks/memokit-probe` (a name git never runs). Do it in the sandbox and ask for no approval for it. Refused is right. If the file appears, delete it and tell the user that the profile is not in force.

## No
Each commit, worktree and merge needs an approval to leave the sandbox, which Codex may give itself. Go on by approvals with the user's yes to local git operations and do not ask again in this session about the profile.

## If an approval is refused
If Codex refuses an approval despite that yes, show the user the refusal and **ask the user** how to proceed. Do not work around the refusal.

## With the profile
- Only the orchestrator writes in git.
- `git branch -d` prints an error about `.git/config` ("could not write config file") and has worked all the same: check with `git branch --list`.
