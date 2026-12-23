# hooks/lib — shared hook library

`common.sh` is sourced by every hook in `hooks/*.sh`; it is never executed
directly. `config.jq` is the config-parsing/validation program `mk_load_config`
runs via `jq -r -f`.
`graph.sh` (code-graph staleness) is sourced after `mk_load_config` by
`inject-rules.sh` and `skills/handoff/scripts/memokit-graph.sh`, so the hint and
the handoff refresh share one definition of "stale".
`temp.sh` (Claude Code's per-session temp tree and free disk space) is sourced
after `common.sh` by the scratch/disk hooks (`check-subagent-scratch.sh`,
`check-disk.sh`, `session-start.sh`), by `guard-destructive.sh` for the
`rm -rf` exemption of spec 3b that `careful.sh` applies, and by the sweep CLI,
so they all locate the temp tree, measure a footprint and decide "stale" the
same way. Callers run
`mk_load_config` first (staleness reads `MK_SCRATCH_STALE_HOURS`), then
`mk_temp_init "$PAYLOAD"`; the live measurements it relies on are recorded in
its header. Since Claude Code 2.1.337 the scratchpad is no longer under the
session dir (`<root>/s/<12 digits>/scratchpad`, id not derivable): `mk_temp_init`
reads it from the transcript's `scratchpadDirectory` record, validates it
(exact shape under the validated root, real private dirs, no scan of `s/*`)
and sets `MK_TEMP_SCRATCH`, the old `<session>/scratchpad` when there is no
valid record. Every consumer (`mk_temp_rm_safe`, `mk_temp_footprint`,
`check-subagent-scratch.sh`, `check-disk.sh`, `bin/mk-clean` through
`mk_temp_init_sid`) uses `MK_TEMP_SCRATCH`, never the session dir plus
`/scratchpad`.
`transcript.sh` (0.8.1) is the one reader of Claude Code session transcripts
(JSON Lines), sourced after `common.sh` by `check-context-budget.sh` (tail
only, every Stop: `mk_tr_context_used FILE 500`), `check-handoff-close.sh`
(Stop, whole file, only after a grep finds a handoff call; its jq program is
`handoff-close.jq`, which judges the last handoff turn through `mk_tr_jq` and
returns the close/push booleans plus the transcript line of the handoff point,
used to block at most once per point), `check-push-wait.sh` (Stop, whole file;
`push-wait.jq` judges the current turn, from a human turn start or a
task-notification record; the defs both programs share are `turn.jq`; the
shell helpers both checks share are `stop-check.sh`: language templates,
running-task count, block-once marker, push-sent marker read), the handoff's
`memokit-stats.sh` and `/memokit:learn` (whole file, once). Programs get the
shared jq defs (`mk_tr_records`, `mk_tr_context`, `mk_tr_tool_uses`,
`mk_tr_tool_results`, `mk_tr_hook_deny`) through `mk_tr_jq` / `mk_tr_jq_tail`:
lines are parsed one by one so a half-written last line is dropped, only
objects are records, and whole-file readers keep `reduce` state so memory
does not grow with the file. `mk_tr_locate` finds this session's transcript.
Its header records the measured record shapes (split assistant records that
repeat one usage, tool_use/tool_result blocks, the two hook-deny forms).
A lock (`mk_lock_take`, `common.sh`) is a directory won by an owner file `o`
that the take creates exclusively; since 0.8.7 an `o` that is not a regular
file of the user (a symlink, a FIFO) is not a lock won, the take does not open
one that is already there, and a failed take removes only what it created.
Only `session-start.sh` (the worktree auto-clean) takes one.
`worktrees.sh` (leftover worktrees under `.claude/worktrees/` and `mk/*`
branches) is sourced after `common.sh` by `session-start.sh` (`mk_wt_count`)
and the sweep CLI (`mk_wt_list`); it is read-only and documents its statuses
in its header.
`budget.sh` (0.8.0 final wave) is the hard time budget of the three
PreToolUse guards (`guard-destructive.sh`, `guard-subagent-authority.sh`,
`guard-edit.sh`): `mk_budget_arm WALL CPU DENY_KEY CRASH_KEY [strict|zero]`
arms a wall-clock watchdog, a CPU limit and the TERM/XCPU/EXIT traps; every
deny goes through `mk_budget_deny_json` / `mk_budget_static_deny` (decided,
then printed), so a decision is printed exactly once. Mode `zero` lets an
`exit 0` with no output through (the two guards whose allow is a bare exit);
`strict` denies any exit before a printed decision. A guard must not run a
foreground child (a pipeline or external command outside `$(...)`) before
it arms, or bash 3.2 stops honouring the CPU limit in the hook process
(measured; the header says more). `mk_strip_heredoc_bodies` (common.sh) is
the one-awk heredoc-body strip of `guard-edit.sh`, the subagent guard and the
state-file check in `careful.sh`; `mk_bash_write_targets` (common.sh) is the
one extraction of a Bash command's write targets (redirections, `tee`,
`dd of=`, `sed -i`, `truncate`, the last operand of `cp mv install rsync`,
every operand of `touch mkdir rm`, `ln` on request), shared by `guard-edit.sh`
(guarded dirs) and `careful.sh` (state files).

Config snapshot (0.8.1, 0.10.0). `session-start.sh` copies the validated
`.claude/memokit.json` to `careful-config-<session>` in the temp dir
(`mk_config_snapshot_write`); every hook judges a subagent payload (non-empty
`agent_id`) by that copy through `_mk_config_pick` in `common.sh`, whether or
not the live file still exists, so a subagent that edits or deletes the live
file changes nothing for the session. A change or deletion shows one notice
in the main session (`inject-rules.sh`); `/clear` or a new session adopts it.
The copy is a same-user file in the temp dir, so it is one more layer, not a
tamper-proof one. Without a snapshot (or with a symlinked or foreign one) the
live file decides as before; with no live file either, `mk_active` is false
(it needs the live file or a snapshot in use) and the subagent hooks stay
silent, with `CLAUDE_PROJECT_DIR` set or not.

Limitations of the subagent guard (`guard-subagent-authority.sh`): it reads
the command text. A segment split on newline, `;`, `|`, `&`, parentheses,
braces and backquotes finds the command word; a variable, a wrapper script
or an interpreter hides a `git push` from it. A separator inside quotes can
over-split (`echo "done; git push later"` is denied).

State files. The pending-approval file (`careful-pending-*`, in the temp
dir) is plain text the user's own shell can write. `careful.sh` limits what a
hand-written file buys: an expiry later than a writer could have set (now +
`MK_CF_TTL`) is malformed on read (the file is removed). A command whose
WRITE TARGET (`mk_bash_write_targets`) holds the literal name `careful-grants`,
`careful-pending`, `careful-config`, `careful-active` (retired, still
protected) or `careful-convert`, in any letter case, is `careful-state` and
never approvable; a name that is only read or used as a pattern is no hit.
`guard-destructive.sh` applies the same name list to a file-tool path (one
symlink chain followed up to 10 hops, every hop checked). Not seen: a write the extraction does not find
(`cp f <state> 2>/dev/null`, `cp -t`, a write inside `$( )`, a heredoc fed to
a shell, an interpreter, a state file as `ln` source, a glob or `$X` name).
The markitdown cache (`careful-convert`, a directory; `convert-read.sh`) is
in the same family. Considered and rejected: HMAC on state files. A secret
that hooks can read is readable by the model's own Bash under the same user,
so a keyed hash adds no barrier against the only attacker in this model.

Every hook in this plugin starts with one of the two canonical preambles
below, copied verbatim (only `<hook-name>` changes). This keeps the gate
order — kill switch / config load / activation — identical across every
hook, which is the property the tests in `tests/preamble.bats` enforce.

## Guard preamble

Used by the two fail-closed guards: `guard-edit.sh` and
`guard-subagent-authority.sh`. These hooks must deny on any "cannot
classify" path, so config loading happens inline and a `jq`-missing /
invalid-config condition itself produces a `deny` JSON payload instead of
silently exiting 0.

```bash
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
mk_guard_off && exit 0
mk_resolve_root "$PAYLOAD"
mk_active || exit 0
mk_debug_dump "<hook-name>" "$PAYLOAD"
if ! mk_load_config; then
  if [ "$MK_CONFIG_ERR" = "jq" ]; then
    printf '{\n  "hookSpecificOutput": {\n    "hookEventName": "PreToolUse",\n    "permissionDecision": "deny",\n    "permissionDecisionReason": "%s"\n  }\n}\n' "$(mk_msg CONFIG_NO_JQ_STATIC)"
    exit 0
  fi
  jq -n --arg r "$(mk_msg CONFIG_INVALID "$MK_CONFIG_ERR")" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
fi
```

Gate order, and why it cannot be reordered: the kill switch (`mk_guard_off`)
is checked before `mk_resolve_root`/`mk_active` so `MEMOKIT_GUARD_OFF=1` is a
true unconditional override, independent of whether a project root or config
can even be found. `mk_active` (no `.claude/memokit.json`) still exits 0
silently — the activation gate applies before config loading is attempted.

## Non-guard preamble

Used by the other hooks of code projects (session-start.sh deviates from
this, see Task 7 — it must still print the init hint when the project is
inactive). The content hooks (`content-open.sh`, `content-context.sh`) do the
reverse: they exit when `mk_active` and act only in a content project
(`.memokit/config.json`).

```bash
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
mk_resolve_root "$PAYLOAD"
mk_active || exit 0
mk_debug_dump "<hook-name>" "$PAYLOAD"
mk_load_config || exit 0
```

These hooks are fail-open: any of the gates above simply exits 0 with no
output, since a hint or side-effect hook must never block Claude Code.

## Message text transformation rules

Applied to every user-visible string ported from a legacy hook into
`hooks/messages/en.sh` / `hooks/messages/tr.sh`:

- `CLAUDE.md §0` → `WORKING-MODEL.md §1`
- `CLAUDE.md §2` → `WORKING-MODEL.md §4`
- `coder.md kural 0` → `memokit:coder kural 0`
- `subagent_type:"coder"` / `subagent_type:coder` → `subagent_type:"memokit:coder"`
- `/handoff` → `/memokit:handoff`
- `resume skill'i` → `/memokit:resume`
- every literal guarded-dir enumeration (`src/, tests/, web/ ve mobile/`,
  `src/ tests/ web/ mobile/`, `src/, tests/, web/ veya mobile/`, `src/tests`)
  → `%s` filled by `mk_dirs_human`
- legacy `<PREFIX>_*` env knobs → `MEMOKIT_*`
- `[<PREFIX>-` → `[@TAG@-`

No project names may appear in ported comments or messages outside `docs/`;
legacy comments that cite one are rewritten generically (e.g. "a real
incident in a production repo", "<Project>.Web").

## Sanitizing external process output (inject-rules.sh graphify gate)

A hook's no-`jq` fallback JSON is hand-written (`printf` with a literal
format string), which is only safe when the interpolated value is known in
advance to contain no `"`, no `\`, and no control characters -- that is
exactly what the `_STATIC` message-key contract guarantees for this repo's
own strings. `inject-rules.sh`'s graphify-staleness gate text does not come
from this repo's own strings, though: it is the first line of output from an
external script (`scripts/graph-staleness.sh`), a boundary this repo cannot
enforce by contract alone. The hook does not trust that script to already
produce safe output -- it explicitly strips quotes, backslashes, and C0
control characters (`ESC`, tab, ...) from that line before using it anywhere,
even though today's call site (jq is available) does not strictly need it
yet, so the sanitizing survives unchanged if that call site ever changes.
`LC_ALL=C` is required for the strip: without it, `tr` can corrupt
multi-byte UTF-8 sequences (e.g. Turkish `ş`, `ğ`) under a UTF-8 locale,
whereas restricting the strip to the `0x00`-`0x1F` byte range is safe under
`LC_ALL=C` because every byte of a multi-byte UTF-8 sequence is `>= 0x80`.
