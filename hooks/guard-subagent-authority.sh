#!/usr/bin/env bash
# PreToolUse hook: block subagents from exceeding their authority.
#
# Subagents may NOT commit, merge, delete branches, rewrite history, touch the
# remote, or delegate work to another agent (WORKING-MODEL.md §1,
# agents/coder.md rule 0 (memokit:coder)). Those rules were written as TEXT
# first and violated 7 times anyway -- twice AFTER the rules were in place
# (a real incident in a production repo: one agent committed + merged to
# master + deleted its branch without permission, another delegated and
# returned early). Text did not hold; this is the mechanism. Sibling of
# guard-edit.sh, which enforces the inverse rule (main session may not write
# src/ or tests/).
#
# The orchestrator (main session) is unaffected -- it is the one that IS
# supposed to commit and to spawn agents.
set -u
# No pathname expansion anywhere (final review): the command is split into
# words unquoted (set -- $SEG, the cd and config loops), and each * in it
# was globbed against the hook's cwd (20 000 directories: ls */* took 1 s,
# 40 segments of it 3.5 s and a budget deny). The libraries that glob on
# purpose turn it on locally (careful.sh runs mk_temp_rm_safe under set +f).
set -f
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
# shellcheck source-path=SCRIPTDIR source=lib/budget.sh
. "$(dirname "$0")/lib/budget.sh"
PAYLOAD="$(cat)"
# Hard kill-switch for emergencies, same lever as guard-edit.sh. Hooks run as
# a process separate from the Claude Code session, so this variable must be
# in the environment Claude Code itself passes to hooks -- e.g. "env":
# {"MEMOKIT_GUARD_OFF": "1"} in .claude/settings.local.json, or exported
# before launching `claude`; exporting it inside a Bash tool call does not
# reach hooks. Checked before anything else, including the empty-payload
# branch right below, so the kill switch is a true unconditional override.
mk_guard_off && exit 0

# Hard budget (0.8.0 final wave; lib/budget.sh, as guard-destructive.sh),
# armed before the first jq call (re-review N1: a jq that stalled in
# mk_load_config kept this hook past the 5 s timeout): a command or a tool
# that keeps the checks below busy past MK_GS_BUDGET_WALL s (or
# MK_GS_BUDGET_CPU s of CPU) is denied with GS_BUDGET_STATIC before Claude
# Code's 5 s hook timeout would let it run unchecked. Mode "zero": an
# "exit 0" with no output still lets a command through; a crash (a non-zero
# exit before a decision) denies with GS_CRASH_STATIC. Every deny below is
# printed through the helper (once).
MK_GS_BUDGET_WALL=3.3
MK_GS_BUDGET_CPU=4
mk_budget_arm "$MK_GS_BUDGET_WALL" "$MK_GS_BUDGET_CPU" GS_BUDGET_STATIC GS_CRASH_STATIC zero
# _gs_jq_deny REASON -- the deny JSON for REASON, printed once; a jq that
# fails gives the static jq-failure deny.
_gs_jq_deny() {
  local out
  if out="$(jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}' 2>/dev/null)" && [ -n "$out" ]; then
    mk_budget_deny_json "$out"
  else
    mk_budget_static_deny GS_JQ_FAILED_STATIC
  fi
  exit 0
}

mk_resolve_root "$PAYLOAD"
if ! mk_active; then
  # A config that vanished mid-session (marker from session-start.sh) denies
  # a subagent; any other inactive project stays silent.
  mk_config_vanished "$PAYLOAD" || exit 0
  mk_load_messages "$(mk_lang_guess)"
  _gs_jq_deny "$(mk_msg GS_CONFIG_MISSING)"
fi
mk_debug_dump "guard-subagent" "$PAYLOAD"
if ! mk_load_config; then
  if [ "$MK_CONFIG_ERR" = "jq" ]; then
    mk_budget_static_deny CONFIG_NO_JQ_STATIC
    exit 0
  fi
  _gs_jq_deny "$(mk_config_invalid_msg)"
fi

# Empty stdin used to be treated as "the knowledge-health smoke test, nothing
# to classify". That premise was checked and is false: knowledge-health-style
# fallback fixtures for hooks without a dedicated case send `{}`, not empty
# stdin, and this hook has no dedicated case of its own either way. So this
# branch protected nothing and only ever fired when stdin genuinely could not
# be read (a broken pipe, `cat` missing from PATH, ...) -- the same failure
# mode guard-edit.sh had, confirmed live there. Empty stdin now denies. The
# only sanctioned way to get the old "stay silent" behaviour is the explicit
# MEMOKIT_KH_SMOKE=1 escape hatch, kept as a documented, explicit-opt-in
# escape rather than an implicit one.
# This message is fixed text with nothing interpolated, so a hand-escaped
# static JSON literal is safe here -- deny() is not defined yet at this point
# and itself depends on jq, which is exactly the kind of dependency an
# "stdin could not be read" path should not add.
if [ -z "$PAYLOAD" ]; then
  if [ "${MEMOKIT_KH_SMOKE:-0}" = "1" ]; then
    exit 0
  fi
  mk_budget_static_deny GS_EMPTY_STDIN_STATIC
  exit 0
fi

deny() {
  # $1: localized (mk_msg-rendered) reason shown to the operator. May embed
  # the offending command, which is model-controlled text, so it MUST be
  # JSON-escaped by jq rather than interpolated with printf %s -- an embedded
  # double quote would produce unparseable JSON, and Claude Code silently
  # ignores unparseable hook output, which would lose the deny and let the
  # action through. Same reasoning and same fallback as guard-edit.sh's
  # deny().
  DENY_JSON="$(jq -n --arg reason "$1" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}' 2>/dev/null)"
  # shellcheck disable=SC2181  # $? here is jq's, from the command
  # substitution just above -- checking it directly would require
  # restructuring this into `if DENY_JSON=$(jq ...); then`, losing the
  # ability to also check `[ -n "$DENY_JSON" ]` in the same condition.
  # Printed once through lib/budget.sh (decided, then printed), so the
  # budget trap never adds a second deny.
  if [ $? -eq 0 ] && [ -n "$DENY_JSON" ]; then
    mk_budget_deny_json "$DENY_JSON"
  else
    mk_budget_static_deny GS_JQ_FAILED_STATIC
  fi
  exit 0
}

# Fail-closed: non-empty stdin that is not valid JSON -- cannot classify, so
# cannot allow. (Inside $(...): see lib/budget.sh on foreground children.)
# shellcheck disable=SC2034  # only the exit status counts
if ! _mk_gs_v="$(printf '%s' "$PAYLOAD" | jq -e 'if . then 1 else null end' 2>/dev/null)"; then
  deny "$(mk_msg GS_INVALID_JSON)"
fi

# Subagent detection. Identical discriminator to guard-edit.sh: the main-thread
# payload carries no agent_id, a subagent payload carries the id the Agent tool
# returned. agent_type is deliberately NOT used -- a subagent could name itself
# anything, while agent_id is assigned by the harness.
IS_SUB="$(printf '%s' "$PAYLOAD" | jq -r 'if (.agent_id // "") != "" then "sub" else "main" end' 2>/dev/null)" || \
  deny "$(mk_msg GS_SUBAGENT_CHECK_FAILED)"

# The orchestrator is allowed to do all of this -- that is its job.
[ "$IS_SUB" = "main" ] && exit 0

# Test-only (MEMOKIT_TEST_BURN, lib/budget.sh; the budget is armed above).
mk_budget_test_burn

TOOL="$(printf '%s' "$PAYLOAD" | jq -r '.tool_name // ""' 2>/dev/null)" || \
  deny "$(mk_msg GS_TOOL_NAME_EXTRACT_FAILED)"

# 0.8.7: two non-ASCII letters that a case-insensitive file system folds to an
# ASCII one (U+212A KELVIN SIGN -> k, U+017F LONG S -> s) name a guarded file
# the byte-wise name tests below never see. A bash `case` prefilter on the held
# payload (no process) looks for the two raw byte sequences and for the JSON
# escapes of the two code points (hex letter in either case). Only a hit costs
# one jq call, which decodes the fields; a command or a path (command,
# file_path, notebook_path, whatever the tool) holding a fold letter is denied
# before any gate judges it. A hit that decodes to no fold letter passes on.
case "$PAYLOAD" in
  *$'\xe2\x84\xaa'*|*$'\xc5\xbf'*|*'\u212'[aA]*|*'\u017'[fF]*)
    _mk_gs_fold="$(printf '%s' "$PAYLOAD" | jq -r '[(.tool_input | objects | .command, .file_path, .notebook_path) | strings] | join("\n")' 2>/dev/null)" || \
      deny "$(mk_msg GS_CMD_EXTRACT_FAILED)"
    case "$_mk_gs_fold" in
      *$'\xe2\x84\xaa'*|*$'\xc5\xbf'*) deny "$(mk_msg GS_FOLD_LETTER)" ;;
    esac
    ;;
esac

# --- Rule 1: no delegation. A subagent must do its own work. -----------------
# Observed failure: agent spawns a child, reports "started in the background",
# returns with an empty working tree. Worse, the parent then re-does the work
# -- a real incident: two writers raced on the same files.
# SendMessage is included alongside Agent/Task: it resumes an EXISTING agent
# with its full context intact, which is the same "hand my work to another
# agent" action this rule blocks -- only the entry point differs (spawning a
# new one vs. continuing one that already exists).
case "$TOOL" in
  Agent|Task|SendMessage)
    deny "$(mk_msg GS_NO_DELEGATION)"
    ;;
esac

# The payload cwd anchors relative paths (Rule 2a and the Bash config gate).
_MK_GS_CWD="$(printf '%s' "$PAYLOAD" | jq -r '.cwd // empty' 2>/dev/null)"
case "$_MK_GS_CWD" in /*) ;; *) _MK_GS_CWD="$MK_ROOT" ;; esac
# Lexical normalisation, as the file tools resolve a path: relative paths join
# the payload cwd, empty and . components drop, .. folds its parent.
_mk_gs_abs() {
  local p="$1" out="" c
  case "$p" in /*) ;; *) p="$_MK_GS_CWD/$p" ;; esac
  p="$p/"
  while [ -n "$p" ]; do
    c="${p%%/*}"; p="${p#*/}"
    case "$c" in ''|.) ;; ..) out="${out%/*}" ;; *) out="$out/$c" ;; esac
  done
  printf '%s' "${out:-/}"
}
_MK_GS_NL='
'
# A failing tr, sort or grep denies (0.8.7 A4); two checks, neither starts a
# process:
# _mk_gs_trok IN OUT -- 1 when a tr turned IN into an empty OUT that IN does
# not explain: IN holds a byte other than blanks, quotes, backslashes and the
# separators the trs of this hook delete or split on (; | & < > ( ) { } = and
# a backquote), as _mk_cf_empty (lib/careful.sh) tests its stages.
_mk_gs_trok() {
  [ -z "$2" ] || return 0
  local LC_ALL=C
  case "$1" in *[!\\\"\'\;\|\&\<\>\(\)\{\}=\`[:space:]]*) return 1 ;; esac
  return 0
}
# _mk_gs_pipe OUT OK -- OUT is a word-list pipeline's output followed by
# printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}" (the pipeline ends in sort or
# grep: its own output ends in a newline). Sets _MK_GS_PO to OUT without that
# last line and _MK_GS_PS to the statuses. 1 (the caller fails closed) when
# the line is missing, the statuses do not match the case pattern OK (0 per
# stage, [01] for a grep: 1 is no match, [0] for a grep that must match), or
# OK has a grep stage, every status is 0 and nothing was printed (a grep that
# matched printed its line).
_mk_gs_pipe() {
  local LC_ALL=C
  _MK_GS_PS=""
  _MK_GS_PO="${1%"${_MK_GS_NL}MKPIPERC"*}"
  if [ "${#_MK_GS_PO}" != "${#1}" ]; then
    _MK_GS_PS="${1:${#_MK_GS_PO}+9}"
  else
    _MK_GS_PO=""
    case "$1" in MKPIPERC*) _MK_GS_PS="${1#MKPIPERC}" ;; *) return 1 ;; esac
  fi
  # shellcheck disable=SC2254  # OK is a pattern on purpose
  case "$_MK_GS_PS" in $2) ;; *) return 1 ;; esac
  case "$2" in *'[0'*) case "$_MK_GS_PS" in *[!0\ ]*) ;; *) [ -n "$_MK_GS_PO" ] || return 1 ;; esac ;; esac
  return 0
}
# _mk_gs_has TEXT ERE -- 0 when TEXT matches ERE (byte-wise, one regex, no
# process): a grep that must match TEXT's words exited 1 only by failing.
_mk_gs_has() { local LC_ALL=C; [[ $1 =~ $2 ]]; }
# _mk_gs_hasline TEXT LINE -- 0 when LINE is a whole line of TEXT (as grep
# -qxF, without a process).
_mk_gs_hasline() {
  local LC_ALL=C
  case "$_MK_GS_NL$1$_MK_GS_NL" in *"$_MK_GS_NL$2$_MK_GS_NL"*) return 0 ;; esac
  return 1
}
# _mk_gs_lc TEXT -- sets _MK_GS_LCO to TEXT lower-cased; 1 when tr failed.
# ASCII only (LC_ALL=C, p18): no locale may map I to a dotless i.
_mk_gs_lc() {
  _MK_GS_LCO="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')" && _mk_gs_trok "$1" "$_MK_GS_LCO"
}
# Claude Code's settings files (0.8.1): settings.json and settings.local.json
# of the project, of the user, and of $CLAUDE_CONFIG_DIR when it is set, by
# EXACT path. No basename rule (any other settings.json, a lane's
# .claude/settings.json among them, is ordinary) and the directories
# themselves are not protected. _mk_gs_set_init (once, only on the Edit/Write
# and Bash paths) sets _MK_GS_SET_FILES: the paths, one per line, and
# _MK_GS_SET_LC: every lower-cased spelling of them (each directory as named,
# physically resolved, and below its physical parent).
# 1 when a tr or sort failed (_MK_GS_SET_BAD=1): the callers fail closed.
_MK_GS_SET_DONE=0; _MK_GS_SET_BAD=0; _MK_GS_SET_FILES=""; _MK_GS_SET_LC=""; _MK_GS_CCD_LC=""
# _MK_GS_SDIR_P / _MK_GS_SDIR_U: lower-cased spellings of the directories
# that hold them, <root>/.claude and ~/.claude plus $CLAUDE_CONFIG_DIR;
# _MK_GS_SDIR_PD / _MK_GS_SDIR_UA: the same directories as named (absolute),
# for the device:inode test of _mk_gs_dir_phys.
_MK_GS_SDIR_P=""; _MK_GS_SDIR_U=""; _MK_GS_SDIR_PD=""; _MK_GS_SDIR_UA=()
_mk_gs_set_init() {
  local d s e sep first=1
  [ "$_MK_GS_SET_DONE" = 1 ] && return "$_MK_GS_SET_BAD"
  _MK_GS_SET_DONE=1
  while IFS= read -r d; do
    [ -n "$d" ] || { first=0; continue; }
    d="$(_mk_gs_abs "$d")"
    s="$d"
    e="$(cd -P "$d" 2>/dev/null && pwd -P)" && s="$s$_MK_GS_NL$e"
    e="$(cd -P "$(dirname "$d")" 2>/dev/null && pwd -P)" && s="$s$_MK_GS_NL${e%/}/$(basename "$d")"
    _MK_GS_SET_FILES="$_MK_GS_SET_FILES$d/settings.json$_MK_GS_NL$d/settings.local.json$_MK_GS_NL"
    # $CLAUDE_CONFIG_DIR's own spellings (it is the last line read):
    # naming one of them enables the expansion/glob trigger of _mk_gs_set_hit.
    [ -n "${CLAUDE_CONFIG_DIR:-}" ] && [ "$d" = "$(_mk_gs_abs "$CLAUDE_CONFIG_DIR")" ] && _MK_GS_CCD_LC="$s"
    if [ "$first" = 1 ]; then _MK_GS_SDIR_P="$s"; _MK_GS_SDIR_PD="$d"
    else _MK_GS_SDIR_U="$_MK_GS_SDIR_U$s$_MK_GS_NL"; _MK_GS_SDIR_UA+=("$d"); fi
    first=0
    while IFS= read -r e; do
      _MK_GS_SET_LC="$_MK_GS_SET_LC$e/settings.json$_MK_GS_NL$e/settings.local.json$_MK_GS_NL"
    done <<EOF
$s
EOF
  done <<EOF
$MK_ROOT/.claude
${HOME:+$HOME/.claude}
${CLAUDE_CONFIG_DIR:-}
EOF
  s="$_MK_GS_SET_LC"
  _MK_GS_SET_LC="$(printf '%s' "$s" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
  if _mk_gs_pipe "$_MK_GS_SET_LC" '0 0 0' && _mk_gs_trok "$s" "$_MK_GS_PO"; then _MK_GS_SET_LC="$_MK_GS_PO"; else _MK_GS_SET_BAD=1; fi
  # The three spellings collected above (still as named) are lower-cased in
  # one call, joined by \001 and split again. A path may hold \001 (POSIX
  # allows any byte but NUL and /): then the split could not tell where one
  # spelling ends, and each is lower-cased by its own call.
  sep=$'\001'
  case "$_MK_GS_SDIR_P$_MK_GS_SDIR_U$_MK_GS_CCD_LC" in
    *"$sep"*)
      _mk_gs_lc "$_MK_GS_SDIR_P" || _MK_GS_SET_BAD=1; _MK_GS_SDIR_P="$_MK_GS_LCO"
      if [ -n "$_MK_GS_SDIR_U" ]; then _mk_gs_lc "$_MK_GS_SDIR_U" || _MK_GS_SET_BAD=1; _MK_GS_SDIR_U="$_MK_GS_LCO$_MK_GS_NL"; fi
      _mk_gs_lc "$_MK_GS_CCD_LC" || _MK_GS_SET_BAD=1; _MK_GS_CCD_LC="$_MK_GS_LCO" ;;
    *)
      _mk_gs_lc "$_MK_GS_SDIR_P$sep$_MK_GS_SDIR_U$sep$_MK_GS_CCD_LC" || _MK_GS_SET_BAD=1; s="$_MK_GS_LCO"
      _MK_GS_SDIR_P="${s%%"$sep"*}"; s="${s#*"$sep"}"
      _MK_GS_SDIR_U="${s%%"$sep"*}"; _MK_GS_CCD_LC="${s#*"$sep"}" ;;
  esac
  return "$_MK_GS_SET_BAD"
}
# _mk_gs_set_deny PATH -- denies (GS_SETTINGS_EDIT, naming FPATH) when PATH
# spells a settings file or is one by device:inode (a hard link, or a
# symlink: test -ef follows it).
_mk_gs_set_deny() {
  local l f
  _mk_gs_lc "$1" || deny "$(mk_msg GS_SETTINGS_EDIT "$FPATH")"
  l="$_MK_GS_LCO"
  while IFS= read -r f; do
    [ -n "$f" ] && [ "$l" = "$f" ] && deny "$(mk_msg GS_SETTINGS_EDIT "$FPATH")"
  done <<EOF
$_MK_GS_SET_LC
EOF
  while IFS= read -r f; do
    [ -n "$f" ] && [ -e "$f" ] && [ "$1" -ef "$f" ] && deny "$(mk_msg GS_SETTINGS_EDIT "$FPATH")"
  done <<EOF
$_MK_GS_SET_FILES
EOF
  return 0
}

# _mk_gs_snap_deny PATH -- denies (GS_SNAPSHOT_EDIT) when PATH's last
# component names careful-config (any case: every session's config snapshot,
# existing or not, lib/common.sh) or PATH is this session's snapshot by
# device:inode (a hard link, or a symlink: test -ef follows it).
# Accepted trade-off: a project file whose name holds careful-config is denied too.
# Task 23: any other memokit state file too (GS_STATE_EDIT): a last
# component (any case) memokit-<digits>-careful-..., the whole careful-
# family under the temp dir (integrity records, armed stamps, permission
# records, markers, active stamps, windows). One anchored regex on the
# basename; Bash writes to them are careful-state already (lib/careful.sh).
# Release fix d: also anything below a directory of that family (the markitdown
# cache memokit-<n>-careful-convert/<key>/<name>.md, which the orchestrator's
# next Read of that document returns). Matched by _mk_gs_state_at (below): a
# component memokit-<digits>-careful-... (any case) whose parent directory IS
# the temp dir (-ef), not any component anywhere.
_MK_GS_SNAP=""
# A word made only of blank/empty quote pairs becomes the placeholder MKQ.
_MK_GS_MKQ_SED="s/(^|[[:space:]<>])((\"[[:space:]]*\"|'[[:space:]]*')+)([[:space:]]|\$)/\\1MKQ\\4/g"
# _mk_gs_state_at PATH -- 0 when PATH is a memokit state path: a component
# memokit-<digits>-careful-<x> (any case) whose parent directory IS the temp
# dir, compared by device:inode (-ef), so a symlinked TMPDIR, the macOS
# /System/Volumes/Data firmlink and Linux bind mounts all match. A project that
# merely lives in a directory named like that, elsewhere, is ordinary. The
# regex is a pre-filter; only a hit walks the components (a path, not command
# text). An unresolvable parent fails closed (the old any-component rule).
_mk_gs_state_at() {
  local LC_ALL=C pre='[Mm][Ee][Mm][Oo][Kk][Ii][Tt]-[0-9]+-[Cc][Aa][Rr][Ee][Ff][Uu][Ll]-' d="${TMPDIR:-/tmp}" p q="" c
  [[ $1 =~ $pre ]] || return 1
  p="$(_mk_gs_abs "$1")/"; p="${p#/}"
  while [ -n "$p" ]; do
    c="${p%%/*}"; p="${p#*/}"
    if [[ $c =~ ^$pre ]]; then
      [ -e "${q:-/}" ] || return 0
      [ "${q:-/}" -ef "$d" ] && return 0
    fi
    q="$q/$c"
  done
  return 1
}
_mk_gs_snap_deny() {
  local b
  # (basename prints a name for any path: an empty one is a failed tr)
  { b="$(basename "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')" && [ -n "$b" ]; } || deny "$(mk_msg GS_SNAPSHOT_EDIT "$FPATH")"
  case "$b" in
    *careful-config*) deny "$(mk_msg GS_SNAPSHOT_EDIT "$FPATH")" ;;
  esac
  _mk_gs_state_at "$1" && deny "$(mk_msg GS_STATE_EDIT "$FPATH")"
  if [ -n "$_MK_GS_SNAP" ] && [ -e "$_MK_GS_SNAP" ] && [ "$1" -ef "$_MK_GS_SNAP" ]; then
    deny "$(mk_msg GS_SNAPSHOT_EDIT "$FPATH")"
  fi
  return 0
}
# _mk_gs_state_hard PATH -- denies (GS_STATE_EDIT) when PATH is a file with
# more than one link and ANY name with its inode directly under
# ${TMPDIR:-/tmp} starts with memokit- (a hard link made elsewhere, src/x, to
# a record or marker). One find (-maxdepth 1, by inode); no cap and no
# second filter, so decoy names cannot crowd a state file out. A find that
# fails denies too. Release fix d: also any name one or two levels inside a
# memokit-<digits>-careful-* directory there (the markitdown cache entries):
# a second find runs one more find in each such directory (the hook runs
# under set -f: no glob); an inner find that fails prints the directory,
# which denies.
_mk_gs_state_hard() {
  local n i out d="${TMPDIR:-/tmp}"
  [ -f "$1" ] || return 0
  if stat -c %h / >/dev/null 2>&1; then n="$(stat -c '%h %i' "$1" 2>/dev/null)"
  else n="$(stat -f '%l %i' "$1" 2>/dev/null)"; fi
  i="${n#* }"; n="${n%% *}"
  case "$n" in ''|*[!0-9]*|0|1) return 0 ;; esac
  case "$i" in ''|*[!0-9]*) return 0 ;; esac
  out="$(find -H "$d" -maxdepth 1 -name 'memokit-*' -inum "$i" 2>/dev/null)" || deny "$(mk_msg GS_STATE_EDIT "$FPATH")"
  [ -z "$out" ] || deny "$(mk_msg GS_STATE_EDIT "$FPATH")"
  out="$(find -H "$d" -mindepth 1 -maxdepth 1 -type d -name 'memokit-[0-9]*-careful-*' \
    \( -exec find {} -mindepth 1 -maxdepth 2 -inum "$i" \; -o -print \) 2>/dev/null)" || deny "$(mk_msg GS_STATE_EDIT "$FPATH")"
  [ -z "$out" ] || deny "$(mk_msg GS_STATE_EDIT "$FPATH")"
  return 0
}

# Installed plugin files (0.8.1): the plugin root this hook runs from
# ($MK_HOOKS_DIR/..), $CLAUDE_PLUGIN_ROOT when set, ~/.claude/plugins (every
# installed plugin and the marketplace clones) and $CLAUDE_CONFIG_DIR/plugins
# when set are protected DIRECTORY prefixes: a target that is one of them or
# lies below one (any case). A root that is the harness project or lies
# above it (by device:inode, from the project's named and physical spelling)
# does not cover the project tree: memokit run with --plugin-dir on its own
# checkout, or a project that is a worktree inside a plugin checkout, keeps
# its own files, and the root still protects everything outside the project.
# The project tree is matched by EXACT spelling (as named and physically
# resolved; no case folding). There is no exemption at all when
# CLAUDE_PROJECT_DIR is unset or does not resolve to <root>, or when <root>
# lies in ~/.claude/plugins or $CLAUDE_CONFIG_DIR/plugins; a root strictly
# inside the project tree (the project is $HOME, a vendored plugin dir) is
# never exempt.
# _mk_gs_plug_init (once, only on the Edit/Write and Bash paths) sets
# _MK_GS_PLUG_LCX / _MK_GS_PLUG_LCN: every lower-cased spelling of the
# exempt-capable roots and of the others (as named and folded, physically
# resolved, and below the physical parent), one per line; _MK_GS_PLUG_PX:
# the project's spellings as given (empty: no exemption); _MK_GS_PLUG_DA and
# _MK_GS_PLUG_DX: the roots as named and their exempt-capable flags, for the
# device:inode tests. A root or project spelling that is / is skipped.
# _mk_gs_plug_init returns 1 when a tr or sort failed (_MK_GS_PLUG_BAD=1): the
# callers fail closed.
_MK_GS_PLUG_DONE=0; _MK_GS_PLUG_BAD=0; _MK_GS_PLUG_LCX=""; _MK_GS_PLUG_LCN=""; _MK_GS_PLUG_PX=""
_MK_GS_PLUG_DA=(); _MK_GS_PLUG_DX=()
# _mk_gs_plug_spell DIR -- DIR folded, physically resolved and below its
# physical parent, one per line (/ left out).
_mk_gs_plug_spell() {
  local d e p
  d="$(_mk_gs_abs "$1")"
  [ "$d" = / ] && return 0
  printf '%s\n' "$d"
  if e="$(cd -P "$d" 2>/dev/null && pwd -P)" && [ "$e" != / ]; then printf '%s\n' "$e"; fi
  p="${d%/*}"
  if e="$(cd -P "${p:-/}" 2>/dev/null && pwd -P)"; then printf '%s\n' "${e%/}/${d##*/}"; fi
}
# _mk_gs_plug_above DIR PATH... -- 0 when one of the PATHs or one of their
# ancestors is DIR (device:inode).
_mk_gs_plug_above() {
  local d="$1" a
  shift
  for a in "$@"; do
    while [ -n "$a" ]; do
      [ "$a" -ef "$d" ] && return 0
      [ "$a" = / ] && break
      a="${a%/*}"; a="${a:-/}"
    done
  done
  return 1
}
_mk_gs_plug_init() {
  local d s mp="" cl cp x=0 i lr lm
  [ "$_MK_GS_PLUG_DONE" = 1 ] && return "$_MK_GS_PLUG_BAD"
  _MK_GS_PLUG_DONE=1
  # mk_resolve_root falls back to the payload cwd or the git top level when
  # CLAUDE_PROJECT_DIR is unset or holds no config: such a root is not the
  # harness project and gets no exemption.
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -n "$MK_ROOT" ] && mp="$(cd -P "$MK_ROOT" 2>/dev/null && pwd -P)"; then
    cl="$(cd "$CLAUDE_PROJECT_DIR" 2>/dev/null && pwd)" || cl=""
    cp="$(cd -P "$CLAUDE_PROJECT_DIR" 2>/dev/null && pwd -P)" || cp=""
    if [ "$cl" = "$MK_ROOT" ] || [ "$cp" = "$mp" ]; then x=1; fi
  fi
  if [ "$x" = 1 ]; then
    _mk_gs_lc "$MK_ROOT" || _MK_GS_PLUG_BAD=1; lr="$_MK_GS_LCO"
    _mk_gs_lc "$mp" || _MK_GS_PLUG_BAD=1; lm="$_MK_GS_LCO"
    # Never inside an installed cache or marketplace clone.
    while IFS= read -r d; do
      [ -n "$d" ] || continue
      if _mk_gs_plug_above "$d" "$MK_ROOT" "$mp"; then x=0; continue; fi
      # (a directory other than / has a spelling: an empty one is a failed tr)
      { s="$(_mk_gs_plug_spell "$d" | LC_ALL=C tr '[:upper:]' '[:lower:]')" && [ -n "$s" ]; } || _MK_GS_PLUG_BAD=1
      while IFS= read -r cl; do
        [ -n "$cl" ] || continue
        case "$lr/" in "$cl"/*) x=0 ;; esac
        case "$lm/" in "$cl"/*) x=0 ;; esac
      done <<EOF2
$s
EOF2
    done <<EOF
${HOME:+$HOME/.claude/plugins}
${CLAUDE_CONFIG_DIR:+$CLAUDE_CONFIG_DIR/plugins}
EOF
  fi
  [ "$x" = 1 ] && _MK_GS_PLUG_PX="$(_mk_gs_plug_spell "$MK_ROOT"; printf '%s\n' "$mp")"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    d="$(_mk_gs_abs "$d")"
    [ "$d" = / ] && continue
    i=0
    if [ "$x" = 1 ] && _mk_gs_plug_above "$d" "$MK_ROOT" "$mp"; then i=1; fi
    s="$(_mk_gs_plug_spell "$d")"
    if [ "$i" = 1 ]; then _MK_GS_PLUG_LCX="$_MK_GS_PLUG_LCX$s$_MK_GS_NL"
    else _MK_GS_PLUG_LCN="$_MK_GS_PLUG_LCN$s$_MK_GS_NL"; fi
    _MK_GS_PLUG_DA+=("$d"); _MK_GS_PLUG_DX+=("$i")
  done <<EOF
$MK_HOOKS_DIR/..
${CLAUDE_PLUGIN_ROOT:-}
${HOME:+$HOME/.claude/plugins}
${CLAUDE_CONFIG_DIR:+$CLAUDE_CONFIG_DIR/plugins}
EOF
  s="$(printf '%s' "$_MK_GS_PLUG_LCX" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
  if _mk_gs_pipe "$s" '0 0 0' && _mk_gs_trok "$_MK_GS_PLUG_LCX" "$_MK_GS_PO"; then _MK_GS_PLUG_LCX="$_MK_GS_PO"; else _MK_GS_PLUG_BAD=1; fi
  s="$(printf '%s' "$_MK_GS_PLUG_LCN" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
  if _mk_gs_pipe "$s" '0 0 0' && _mk_gs_trok "$_MK_GS_PLUG_LCN" "$_MK_GS_PO"; then _MK_GS_PLUG_LCN="$_MK_GS_PO"; else _MK_GS_PLUG_BAD=1; fi
  return "$_MK_GS_PLUG_BAD"
}
# _mk_gs_plug_inpx PATH -- 0 when PATH, as spelled, is a project spelling or
# lies below one (case-exact; never when there is no exemption).
_mk_gs_plug_inpx() {
  local p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$1" in "$p"|"$p"/*) return 0 ;; esac
  done <<EOF
$_MK_GS_PLUG_PX
EOF
  return 1
}
# _mk_gs_plug_deny PATH -- denies (GS_PLUGIN_EDIT, naming FPATH) when PATH
# (absolute) is a plugin root or lies below one by lower-cased spelling, or
# one of its existing ancestors is a root by device:inode (test -ef: another
# spelling of the same directory), unless that root is exempt-capable and
# PATH lies in the project tree by exact spelling (_mk_gs_plug_inpx). Every
# test runs; each hit is judged by its own root.
_mk_gs_plug_deny() {
  local l r a i
  _mk_gs_lc "$1" || deny "$(mk_msg GS_PLUGIN_EDIT "$FPATH")"
  l="$_MK_GS_LCO"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    case "$l" in "$r"|"$r"/*) deny "$(mk_msg GS_PLUGIN_EDIT "$FPATH")" ;; esac
  done <<EOF
$_MK_GS_PLUG_LCN
EOF
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    case "$l" in
      "$r"|"$r"/*) _mk_gs_plug_inpx "$1" || deny "$(mk_msg GS_PLUGIN_EDIT "$FPATH")" ;;
    esac
  done <<EOF
$_MK_GS_PLUG_LCX
EOF
  a="$1"
  while [ -n "$a" ] && [ "$a" != / ]; do
    if [ -d "$a" ]; then
      for ((i = 0; i < ${#_MK_GS_PLUG_DA[@]}; i++)); do
        [ "$a" -ef "${_MK_GS_PLUG_DA[i]}" ] || continue
        if [ "${_MK_GS_PLUG_DX[i]}" != 1 ] || ! _mk_gs_plug_inpx "$1"; then deny "$(mk_msg GS_PLUGIN_EDIT "$FPATH")"; fi
      done
    fi
    a="${a%/*}"
  done
  return 0
}
# _mk_gs_plug_hard PATH -- denies (GS_PLUGIN_EDIT) when PATH is a file with
# more than one link and one of them lies below a plugin root and is not
# exempt from it: one stat per call; only for a hard link one find -inum per
# root, each match confirmed by test -ef (same device).
_mk_gs_plug_hard() {
  local n i f k
  { [ "${#_MK_GS_PLUG_DA[@]}" -gt 0 ] && [ -f "$1" ]; } || return 0
  if stat -c %h / >/dev/null 2>&1; then n="$(stat -c '%h %i' "$1" 2>/dev/null)"
  else n="$(stat -f '%l %i' "$1" 2>/dev/null)"; fi
  i="${n#* }"; n="${n%% *}"
  case "$n" in ''|*[!0-9]*|0|1) return 0 ;; esac
  case "$i" in ''|*[!0-9]*) return 0 ;; esac
  for ((k = 0; k < ${#_MK_GS_PLUG_DA[@]}; k++)); do
    while IFS= read -r f; do
      { [ -n "$f" ] && [ "$f" -ef "$1" ]; } || continue
      if [ "${_MK_GS_PLUG_DX[k]}" != 1 ] || ! _mk_gs_plug_inpx "$f"; then deny "$(mk_msg GS_PLUGIN_EDIT "$FPATH")"; fi
    done <<EOF
$(find -H "${_MK_GS_PLUG_DA[k]}" -xdev -inum "$i" 2>/dev/null | head -n 64)
EOF
  done
  return 0
}

# --- Rule 2: no commit / merge / branch deletion / history rewrite / remote
#     mutation / stash. --------------------------------------------------------
# --- Rule 2a: no edit of the project config (the remote block lives there). ---
# The path is normalised first; naming <root>/.claude or its memokit.json
# denies. Symlink chains are followed (max 10 hops, as guard-destructive.sh
# does for the grant file); any hop naming memokit.json, or a link that cannot
# be resolved, denies. Other paths are untouched.
# The settings files (0.8.1) are checked at the same points by exact path
# (_mk_gs_set_deny): the physical resolution, every hop of the symlink walk,
# the device:inode test and the existing prefix of a missing parent; the
# config snapshot (0.8.1, _mk_gs_snap_deny) at the same points.
# The plugin roots (0.8.1, _mk_gs_plug_deny) at the same points, by prefix;
# the resolved file also by its other links (_mk_gs_plug_hard).
case "$TOOL" in
  Edit|Write|MultiEdit|NotebookEdit)
    FPATH="$(printf '%s' "$PAYLOAD" | jq -r '(.tool_input.file_path // .tool_input.notebook_path // empty)' 2>/dev/null)" || \
      deny "$(mk_msg GS_CMD_EXTRACT_FAILED)"
    [ -n "$FPATH" ] || exit 0
    _mk_gs_set_init || deny "$(mk_msg GS_SETTINGS_EDIT "$FPATH")"
    _mk_gs_plug_init || deny "$(mk_msg GS_PLUGIN_EDIT "$FPATH")"
    _MK_GS_SNAP="$(mk_config_snapshot_file "$PAYLOAD")"
    # A leading ~ names the home directory, as the file tools read it.
    if [ -n "${HOME:-}" ]; then
      case "$FPATH" in \~|\~/*) FPATH="$HOME${FPATH#"~"}" ;; esac
    fi
    _mk_gs_lc "$(cd -P "$MK_ROOT" 2>/dev/null && pwd -P)" || deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
    _mk_gs_pr="$_MK_GS_LCO"
    # (1 is no match; a grep that fails denies)
    printf '%s' "$FPATH" 2>/dev/null | grep -qiE '\.claude.*/\.\.(/|$)' 2>/dev/null
    [ $? -eq 1 ] || deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
    # Physical resolution of the UNFOLDED path (the kernel walks .. after a
    # symlink physically, the lexical fold does not): cd -P on its parent plus
    # the basename. Either resolution landing on the config or the .claude dir
    # denies. A .. after a symlink component denies unless both resolutions
    # name the same directory.
    case "$FPATH" in /*) _mk_gs_raw="$FPATH" ;; *) _mk_gs_raw="$_MK_GS_CWD/$FPATH" ;; esac
    _mk_gs_cfgf="$MK_ROOT/.claude/memokit.json"
    _mk_gs_pdir="$(cd -P "$(dirname "$_mk_gs_raw")" 2>/dev/null && pwd -P)" || _mk_gs_pdir=""
    if [ -n "$_mk_gs_pdir" ]; then
      _mk_gs_phys="$_mk_gs_pdir/$(basename "$_mk_gs_raw")"
      _mk_gs_set_deny "$_mk_gs_phys"
      _mk_gs_snap_deny "$_mk_gs_phys"
      _mk_gs_plug_deny "$_mk_gs_phys"
      if [ "$_mk_gs_phys" -ef "$_mk_gs_cfgf" ] || [ "$_mk_gs_phys" -ef "$MK_ROOT/.claude" ]; then
        deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      fi
      _mk_gs_lc "$_mk_gs_phys" || deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      case "$_MK_GS_LCO" in
        "$_mk_gs_pr/.claude"|"$_mk_gs_pr/.claude/memokit.json"|"$_mk_gs_pr/.claude/."|"$_mk_gs_pr/.claude/memokit.json/.") deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")" ;;
      esac
    fi
    _mk_gs_pre=""; _mk_gs_sl=0; _mk_gs_rest="$_mk_gs_raw/"
    while [ -n "$_mk_gs_rest" ]; do
      _mk_gs_c="${_mk_gs_rest%%/*}"; _mk_gs_rest="${_mk_gs_rest#*/}"
      case "$_mk_gs_c" in ''|.) continue ;; esac
      if [ "$_mk_gs_c" = .. ] && [ "$_mk_gs_sl" = 1 ]; then
        # A .. after a directory that does not exist: no kernel walk can
        # pass it, only the lexical fold (checked below, with its longest
        # existing prefix resolved physically; I7, p19).
        [ -d "$_mk_gs_pre" ] || break
        _mk_gs_ldir="$(dirname "$(_mk_gs_abs "$_mk_gs_raw")")"
        [ -n "$_mk_gs_pdir" ] && [ "$_mk_gs_pdir" -ef "$_mk_gs_ldir" ] && break
        deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      fi
      _mk_gs_pre="$_mk_gs_pre/$_mk_gs_c"
      [ -L "$_mk_gs_pre" ] && _mk_gs_sl=1
    done
    FPATH="$(_mk_gs_abs "$FPATH")"
    _mk_gs_lc "$MK_ROOT" || deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
    _mk_gs_roots="$_MK_GS_LCO$_MK_GS_NL$_mk_gs_pr"
    hops=0
    while :; do
      _mk_gs_lc "$FPATH" || deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      _mk_gs_lp="$_MK_GS_LCO"
      while IFS= read -r _mk_gs_r; do
        [ -n "$_mk_gs_r" ] || continue
        case "$_mk_gs_lp" in
          "$_mk_gs_r/.claude"|"$_mk_gs_r/.claude/memokit.json") deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")" ;;
        esac
      done <<EOF
$_mk_gs_roots
EOF
      { _mk_gs_b="$(basename "$FPATH" | LC_ALL=C tr '[:upper:]' '[:lower:]')" && [ -n "$_mk_gs_b" ]; } || deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      case "$_mk_gs_b" in
        memokit.json) deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")" ;;
      esac
      _mk_gs_set_deny "$FPATH"
      _mk_gs_snap_deny "$FPATH"
      _mk_gs_plug_deny "$FPATH"
      [ -L "$FPATH" ] || break
      hops=$((hops + 1))
      if [ "$hops" -gt 10 ] || ! LNK="$(readlink "$FPATH" 2>/dev/null)" || [ -z "$LNK" ]; then
        deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      fi
      case "$LNK" in
        /*) FPATH="$(_mk_gs_abs "$LNK")" ;;
        *) FPATH="$(_mk_gs_abs "$(dirname "$FPATH")/$LNK")" ;;
      esac
    done
    # Second trigger: the same device:inode as the config (hard links,
    # directory symlinks). The directory is resolved with cd -P (no readlink
    # -f); GNU stat is probed first because BSD's -f means something else.
    _mk_gs_stat() {
      if stat -c %d:%i / >/dev/null 2>&1; then stat -c %d:%i "$1" 2>/dev/null
      else stat -f %d:%i "$1" 2>/dev/null; fi
    }
    _mk_gs_dir="$(dirname "$FPATH")"
    if _mk_gs_real="$(cd -P "$_mk_gs_dir" 2>/dev/null && pwd -P)"; then
      _mk_gs_set_deny "$_mk_gs_real/$(basename "$FPATH")"
      _mk_gs_snap_deny "$_mk_gs_real/$(basename "$FPATH")"
      _mk_gs_plug_deny "$_mk_gs_real/$(basename "$FPATH")"
      _mk_gs_plug_hard "$_mk_gs_real/$(basename "$FPATH")"
      _mk_gs_state_hard "$_mk_gs_real/$(basename "$FPATH")"
      _mk_gs_tgt="$(_mk_gs_stat "$_mk_gs_real/$(basename "$FPATH")")" || _mk_gs_tgt=""
      _mk_gs_cfg="$(_mk_gs_stat "$MK_ROOT/.claude/memokit.json")" || _mk_gs_cfg=""
      if [ -n "$_mk_gs_tgt" ] && [ -n "$_mk_gs_cfg" ] && [ "$_mk_gs_tgt" = "$_mk_gs_cfg" ]; then
        deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      fi
    else
      # An unresolvable parent (a directory not created yet). FPATH is the
      # lexical fold (a .. after a symlink was denied above unless both
      # resolutions agree), so the fold comes first (I7, p19: a missing
      # parent plus .. used to deny every such path); then its longest
      # existing prefix is resolved physically and the rest appended. Either
      # spelling holding a .claude component outside a .claude/<sub>/ lane
      # denies; a new subdirectory below a lane is ordinary.
      _mk_gs_e="$(dirname "$FPATH")"
      while [ -n "$_mk_gs_e" ] && [ ! -d "$_mk_gs_e" ]; do _mk_gs_e="${_mk_gs_e%/*}"; done
      # (an existing directory that cannot be entered, chmod 000: the plugin
      # text; the file may be a link into the plugin tree)
      _mk_gs_ep="$(cd -P "${_mk_gs_e:-/}" 2>/dev/null && pwd -P)" || deny "$(mk_msg GS_PLUGIN_EDIT "$FPATH")"
      _mk_gs_ep="${_mk_gs_ep%/}${FPATH#"$_mk_gs_e"}"
      _mk_gs_set_deny "$_mk_gs_ep"
      _mk_gs_snap_deny "$_mk_gs_ep"
      _mk_gs_plug_deny "$_mk_gs_ep"
      _mk_gs_lc "$FPATH" || deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      _mk_gs_lf="$_MK_GS_LCO"
      _mk_gs_lc "$_mk_gs_ep" || deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")"
      for _mk_gs_lp in "$_mk_gs_lf" "$_MK_GS_LCO"; do
        case "$_mk_gs_lp" in
          "$_mk_gs_pr/.claude"|"$_mk_gs_pr/.claude/memokit.json") deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")" ;;
          */.claude/*/*) ;;
          */.claude|*/.claude/*) deny "$(mk_msg GS_CONFIG_EDIT "$FPATH")" ;;
        esac
      done
    fi
    exit 0
    ;;
esac

[ "$TOOL" = "Bash" ] || exit 0

CMD="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // ""' 2>/dev/null)" || \
  deny "$(mk_msg GS_CMD_EXTRACT_FAILED)"
[ -z "$CMD" ] && exit 0

# Heredoc BODY lines are DATA, not commands -- a subagent writing a doc or a
# test fixture via `cat > docs/x.md <<'EOF' ... EOF` can legitimately contain
# example text such as "git commit -m x" inside the body purely as
# illustration. Without stripping heredoc bodies first, the segment-based
# scan below would treat that documentation text as a real command and
# false-positive deny it. Detects `<<MARKER`, `<<-MARKER`, `<<'MARKER'`, `<<"MARKER"`,
# `<<\MARKER` and drops every line from the one after the opener up to (and
# re-including) the line that is exactly the bare marker (leading tabs
# stripped first when the `<<-` form was used, matching real shell
# semantics). Heuristic gap, accepted: a marker containing shell
# metacharacters beyond the ones stripped here, or two heredocs opened on the
# same line, are not specially handled -- under-detection only (a body line
# that happens to look exactly like a real ban-worthy command would then
# still be scanned), never an over-denial.
strip_heredoc_bodies() { mk_strip_heredoc_bodies "$1"; }
CMD_ORIG="$CMD"
CMD="$(strip_heredoc_bodies "$CMD")"

# `bash -c "..."` / `sh -c "..."` / `zsh -c "..."` / `dash -c "..."` run their
# argument as a nested command line -- `bash -c "git commit -m x"` must be
# caught exactly like a bare `git commit -m x`. Extracted here (once, on the
# whole command) rather than during segment tokenization below, because the
# inner command's own internal spaces would otherwise be destroyed by the
# same whitespace-only tokenization used to find it. The extracted text is
# appended as extra lines so it goes through the exact same segment/tokenize/
# git-detect pass as everything else, INCLUDING its own `;`/`&&`/heredocs.
# Heuristic, not a parser: only the first `-c ` occurrence on the whole
# command is honoured, and only one layer of surrounding quote is stripped
# (an escaped same-type quote INSIDE the inner command, e.g.
# `bash -c "git \"commit\""`, is not specially unescaped). Under-detection
# only -- a form this misses simply is not scanned, it is never wrongly
# flagged as a result of this step.
extract_dash_c_inner() {
  c="$1"
  # `bash`, `zsh`, and `dash` all happen to END in "sh", so a single
  # substring check for "sh -c " already covers `bash -c `, `zsh -c `,
  # `dash -c ` and plain `sh -c ` -- listing them separately would be dead
  # pattern duplication (shellcheck SC2221/SC2222 flagged exactly this).
  # Trade-off: any OTHER command ending in "sh" followed by " -c " (a custom
  # script literally named "*sh") would also match; harmless false-trigger,
  # since it only leads to scanning some extra text that will not contain a
  # `git` invocation.
  case "$c" in
    *'sh -c '*) : ;;
    *) printf '%s' ""; return ;;
  esac
  # The text after the first "-c "; when it opens with a quote, up to the
  # next same quote. One awk (0.8.0 final wave: ${c#*-c } took 5.8 s on
  # 100 KB under a UTF-8 locale, past the hook timeout).
  printf '%s\n' "$c" 2>/dev/null | LC_ALL=C awk '
    { if (!f) {
        i = index($0, "-c "); if (!i) next
        f = 1; s = substr($0, i + 3); q = substr(s, 1, 1)
        if (q == "\"" || q == "\047") s = substr(s, 2); else q = ""
      } else s = $0
      if (q != "" && (j = index(s, q))) { printf "%s%s", sep, substr(s, 1, j - 1); exit }
      printf "%s%s", sep, s; sep = "\n" }'
}
INNER_CMD="$(extract_dash_c_inner "$CMD")"
[ -n "$INNER_CMD" ] && CMD="$CMD
$INNER_CMD"

# --- Rule 3 (0.8.0): no remote target, no change-window request. -------------
# Remote targets (a configured host, a deploy branch, a cluster, a runbook, a
# project pattern with a target) and the window request script belong to the
# orchestrator, which asks the user (WORKING-MODEL.md section 10). A subagent
# gets no read-only/download/dry-run exemption: MK_REMOTE_NO_EXEMPT=1 for the
# scan. Identity is the verified payload agent_id (IS_SUB above), never the
# environment. The rule runs on the ORIGINAL command (heredoc bodies included:
# `bash <<EOF ... ssh host ... EOF` runs its body) and on the stripped one;
# either view hitting denies (fail closed; a doc body naming a remote command
# is an accepted false positive).
# A subagent has no business with the installed plugin: deny the request
# script under any spelling, any reference to the plugin root or its install
# location, and a glob/expansion inside a word that names the request script.
# A memokit checkout (its hooks/, tests/) is ordinary.
# The request name, CLAUDE_PLUGIN_ROOT and the install locations (the plugin
# cache, .claude/plugins, memokit/<version>), any case: one bash regex over
# the whole text, byte-wise. None of them can span a line (a line end is a
# newline or the text end, both of which close the name), so this is exactly
# the per-line match the grep made, with no process and no failure mode.
_mk_gs_rx_fix='[mM][eE][mM][oO][kK][iI][tT]-[wW][iI][nN][dD][oO][wW]([.][sS][hH])?([^[:alnum:]_.-]|$)'
_mk_gs_rx_fix="$_mk_gs_rx_fix|[cC][lL][aA][uU][dD][eE]_[pP][lL][uU][gG][iI][nN]_[rR][oO][oO][tT]"
_mk_gs_rx_fix="$_mk_gs_rx_fix|[pP][lL][uU][gG][iI][nN][sS]/[cC][aA][cC][hH][eE]|[.][cC][lL][aA][uU][dD][eE]/[pP][lL][uU][gG][iI][nN][sS]|[mM][eE][mM][oO][kK][iI][tT]/[0-9]+[.][0-9]+"
# Writing position on the project config (the remote block lives there).
_mk_gs_rx_wr='>|(^|[^[:alnum:]_-])(tee|cp|mv|rm|ln|truncate|install)([^[:alnum:]_-]|$)|(sed|perl)[[:space:]]+-[^[:space:]]*i|--in-place'
# A command substitution (which can hold spaces) followed by such a name later
# on the line counts too.
# shellcheck disable=SC2016  # regex, not an expansion
_mk_gs_rx_glob='(^|[[:space:]])[^[:space:]]*([*?[$`{][^[:space:]]*kit-w|kit-w[^[:space:]]*[*?[$`{])|(\$\(|`).*kit-w'
_mk_gs_win_hit() {
  _mk_gs_has "$1" "$_mk_gs_rx_fix" && return 0
  # The glob rule's .* is per line: one grep. 1 is no match; a grep that
  # fails is a hit. (A grep that fails by printing nothing with status 1
  # cannot be told from no match here.)
  printf '%s' "$1" 2>/dev/null | grep -qiE -e "$_mk_gs_rx_glob" 2>/dev/null
  [ $? -eq 1 ] && return 1
  return 0
}
# A subagent may not run memokit's session-start.sh (0.8.1): it rewrites,
# or with an invalid config removes, this session's config snapshot. No
# filesystem resolution (copies sit in old plugin caches and checkouts, and
# cd/find/xargs make the base unknowable): only the text. A hit:
# - session-start.sh anywhere in the text (any case; the flat view undoes
#   quoting);
# - a $( or a backquote together with start.sh or session anywhere in the
#   text (any case);
# - a word (quotes and backslashes dropped; split on blanks, ; | & < > ( )
#   and =) whose last component (after the final /) holds a glob or an
#   expansion and could match session-start.sh with each construct read as a
#   wildcard ($NAME, ${...}, a backquote run and {...} as .*, * as .*, ? and
#   [...] as one character). A component made of wildcards only ($D, *, {}),
#   or of wildcards and then only a tail of .sh (*.sh, $name.sh, ${n}.sh),
#   says nothing about the name and is no hit. One awk.
# A hit passes when the whole command is a plain read: one read verb
# (shellcheck counts: it never runs the script; sed and git do not: sed e
# and git's diff/filter drivers can run commands), optionally piped into
# read filters, holding no ; & < > $ ` ( ) \ or newline. Byte-wise
# (LC_ALL=C); a grep or awk error is a hit.
_mk_gs_ss_hit() {
  local LC_ALL=C rc=0 w ro nl='
'
  # (Fixed strings, any case: bash regexes with letter brackets, byte-wise,
  # exactly the per-line greps they replace; no process, no failure mode.)
  _mk_gs_has "$1" '[sS][eE][sS][sS][iI][oO][nN]-[sS][tT][aA][rR][tT][.][sS][hH]' || rc=1
  if [ "$rc" -eq 1 ]; then
    # A command substitution can assemble the name (hooks/$(echo
    # session)-start.sh): a text holding $( or a backquote that also names
    # start.sh or session is a hit (no grammar).
    # shellcheck disable=SC2016  # regex, not an expansion
    if _mk_gs_has "$1" '[$][(]|`' && _mk_gs_has "$1" '[sS][tT][aA][rR][tT][.][sS][hH]|[sS][eE][sS][sS][iI][oO][nN]'; then
      rc=0
    else
      # Linear: whole-component substitutions only (W = a .* wildcard, Q =
      # one character; the component is lower-cased first, so neither occurs
      # in it), at most 16 fixed characters reach the regex.
      # Only a word holding a glob character or an expansion reaches the awk:
      # without one anywhere in the text its input is empty and it finds none.
      # With one, the grep matches at least one word. The status line
      # MKPIPERC<statuses> comes last (the main rule skips it: it holds
      # blanks); unless it reads all 0 after a word, a stage failed: a hit.
      case "$1" in *['*?[$`{']*)
      # shellcheck disable=SC2016  # awk program, not an expansion
      { printf '%s\n' "$1" | LC_ALL=C tr -d "\"'\\\\" | LC_ALL=C tr ';|&<>()=[:space:]' '\n' |
        LC_ALL=C grep -E '[*?[$`{]'; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}"; } 2>/dev/null | LC_ALL=C awk '
      { last = $0 }
      { l = $0; sub(/^.*\//, "", l); l = tolower(l)
        gsub(/\$\{[^}]*\}?/, "W", l); gsub(/\$[a-z0-9_]*/, "W", l); gsub(/`[^`]*`?/, "W", l)
        gsub(/\{[^}]*\}?/, "W", l); gsub(/\[[^]]*\]?/, "Q", l); gsub(/\*/, "W", l); gsub(/\?/, "Q", l)
        if (l ~ /[^a-z0-9_.WQ-]/ || l !~ /[a-z0-9_.-]/) next
        # wildcards then only a tail of .sh (*.sh, ${n}.sh): any script
        if (l ~ /^[WQ]+(\.sh|sh|h)$/) next
        gsub(/W+/, "W", l); t = l; gsub(/W/, "", t)
        if (length(t) > 16) next
        gsub(/\./, "[.]", l); gsub(/W/, ".*", l); gsub(/Q/, ".", l)
        if ("session-start.sh" ~ ("^" l "$")) { f = 1; exit } }
      END { if (f) exit 0; if (NR < 2 || last != "MKPIPERC0 0 0 0") exit 2; exit 1 }'
      [ $? -eq 1 ] || rc=0 ;;
      esac
    fi
  fi
  [ "$rc" -eq 1 ] && return 1
  [ "$rc" -eq 0 ] || return 0
  w="[^|;&<>\$\`()\\\\${nl}]"
  ro="^[[:space:]]*(cat|grep|egrep|fgrep|head|tail|wc|ls|diff|stat|file|shellcheck)[ 	]${w}*([|][ 	]*(grep|egrep|fgrep|head|tail|wc|sort|uniq|cat|nl)([ 	]${w}*)?)*\$"
  [[ $1 =~ $ro ]] && return 1
  return 0
}
# Is the payload cwd physically under <root>/.claude (a worktree lane)?
_MK_GS_INCL=0
_MK_GS_PROOT="$(cd -P "$MK_ROOT" 2>/dev/null && pwd -P)" || _MK_GS_PROOT="$MK_ROOT"
if _mk_gs_pcwd="$(cd -P "$_MK_GS_CWD" 2>/dev/null && pwd -P)"; then
  case "$_mk_gs_pcwd/" in "$_MK_GS_PROOT/.claude/"*) _MK_GS_INCL=1 ;; esac
fi
# _mk_gs_ef WORD TARGET... -- 0 when WORD names one of the TARGETs by
# device:inode (a symlink or a hard link). Relative words resolve against the
# payload cwd and every literal cd target. `test -ef` is a builtin: no fork
# per word.
_mk_gs_ef() {
  local w="$1" b t
  shift
  case "$w" in
    /*) for t in "$@"; do [ "$w" -ef "$t" ] && return 0; done; return 1 ;;
  esac
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    for t in "$@"; do [ "$b/$w" -ef "$t" ] && return 0; done
  done <<EOF
$_mk_gs_bases
EOF
  return 1
}
# _mk_gs_ef_any TARGET... -- stdin: words, one per line; 0 when a literal
# one (no $, backtick or glob character; a glued short option -Xpath also as
# path) names one of the TARGETs by device:inode, as _mk_gs_ef does per
# word. 0.8.0 final wave: one awk builds every path (each relative word
# against every base in _mk_gs_bases); the per-word loop took 4 s for 9 000
# words and 9 cd targets. 0.8.1 CI fix: the paths are then tested by one
# builtin loop ([[ -e ]], then -ef: device:inode, links followed as stat -L
# follows them), not one xargs stat (7 800 missing paths: ~110 ms against
# ~45 ms). When the targets' ids cannot all be read (no stat), the per-word
# builtin loop runs instead.
_mk_gs_ef_any() {
  local fmt ids w n=0 paths p t
  if stat -L -c %d:%i / >/dev/null 2>&1; then fmt="-c"; else fmt="-f"; fi
  ids="$(stat -L "$fmt" %d:%i "$@" 2>/dev/null)" || ids=""
  while IFS= read -r w; do case "$w" in *:*) n=$((n + 1)) ;; esac; done <<EOF
$ids
EOF
  if [ "$n" != "$#" ]; then
    while IFS= read -r w; do
      [ -n "$w" ] || continue
      case "$w" in *'$'*|*'`'*|*'*'*|*'?'*|*'['*) continue ;; esac
      n=""
      case "$w" in -[!-]?*) n="${w#-?}" ;; esac
      if _mk_gs_ef "$w" "$@" || { [ -n "$n" ] && _mk_gs_ef "$n" "$@"; }; then return 0; fi
    done
    return 1
  fi
  # More than MK_GS_MAX_PATHS distinct paths: 2 (too large to check).
  paths="$(MK_GS_BASES="$_mk_gs_bases" LC_ALL=C awk -v m="$MK_GS_MAX_PATHS" '
    BEGIN { nb = split(ENVIRON["MK_GS_BASES"], b, "\n") }
    function emit(x,   i) {
      if (substr(x, 1, 1) == "/") { out(x); return }
      for (i = 1; i <= nb; i++) if (b[i] != "") out(b[i] "/" x) }
    function out(p) { if (seen[p]++) return; if (++n > m) exit 3; print p }
    $0 == "" || /[$`*?[]/ { next }
    { emit($0); if ($0 ~ /^-[^-]./) emit(substr($0, 3)) }')"
  case $? in 0) ;; 3) return 2 ;; *) return 0 ;; esac
  [ -n "$paths" ] || return 1
  # (the hook runs under set -f: no glob)
  local IFS="$_MK_GS_NL"
  for p in $paths; do
    [[ -e $p ]] || continue
    for t in "$@"; do [[ $p -ef $t ]] && return 0; done
  done
  return 1
}
# _mk_gs_ef_memo SLOT WORDS TARGET... -- _mk_gs_ef_any on WORDS (the exact
# bytes it would read; status 0, 1 or 2), memoised per SLOT (cfg or set) on
# WORDS, the bases and the TARGETs: the flat view of a quoted command often
# yields the same words, and stat-ing every joined path was the costliest
# part of running the config and settings gates twice (0.8.1 CI fix).
_MK_GS_EFK_cfg=""; _MK_GS_EFR_cfg=""; _MK_GS_EFK_set=""; _MK_GS_EFR_set=""
_mk_gs_ef_memo() {
  local s="$1" w="$2" k rc
  shift 2
  k="$w$_MK_GS_NL$_mk_gs_bases$_MK_GS_NL$*"
  case "$s" in
    cfg) if [ -n "$_MK_GS_EFR_cfg" ] && [ "$k" = "$_MK_GS_EFK_cfg" ]; then return "$_MK_GS_EFR_cfg"; fi ;;
    *) if [ -n "$_MK_GS_EFR_set" ] && [ "$k" = "$_MK_GS_EFK_set" ]; then return "$_MK_GS_EFR_set"; fi ;;
  esac
  printf '%s' "$w" 2>/dev/null | _mk_gs_ef_any "$@"; rc=$?
  case "$s" in
    cfg) _MK_GS_EFK_cfg="$k"; _MK_GS_EFR_cfg="$rc" ;;
    *) _MK_GS_EFK_set="$k"; _MK_GS_EFR_set="$rc" ;;
  esac
  return "$rc"
}
# Bounds of the config gate (0.8.0 final wave, C1: every per-word loop below
# forked per word, and a cheap command of a few thousand such words kept the
# hook past the 5 s timeout, after which Claude Code ran it unchecked).
# Every word list is de-duplicated and filtered by one pipeline before a
# bash loop sees it, .. paths are folded by one awk for all words, and no
# loop forks per word. Past a bound the command is too large to check
# (GS_TOO_LARGE, fail closed): more than MK_GS_MAX_CHARS bytes, or more
# than MK_GS_MAX_SPECIAL words holding .., words holding $ or a backtick,
# or words holding a brace group with a comma or a range (counted before
# de-duplication). A brace word longer than MK_GS_MAX_BRACE_LEN bytes, or
# whose expansion would pass MK_GS_MAX_BRACE_ALTS alternatives, is not
# expanded: it is a config reference (fail closed), and so are more than
# MK_GS_MAX_ALTS alternatives over all words and more than MK_GS_MAX_BASES
# literal cd/pushd targets. More than MK_GS_MAX_PATHS distinct paths for the
# device:inode test (words times cd targets): too large.
MK_GS_MAX_CHARS=65536
MK_GS_MAX_SPECIAL=512
MK_GS_MAX_BRACE_LEN=256
MK_GS_MAX_BRACE_ALTS=64
MK_GS_MAX_ALTS=1024
MK_GS_MAX_PATHS=16384
MK_GS_MAX_BASES=8
# _mk_gs_fold BASES -- stdin: one path per line; stdout: each joined to every
# base of BASES (one per line) when relative and folded lexically (empty and
# . components dropped, .. folds its parent), as _mk_gs_abs does for one
# path; one awk, linear.
_mk_gs_fold() {
  MK_GS_FOLD_BASE="$1" LC_ALL=C awk '
    BEGIN { nb = split(ENVIRON["MK_GS_FOLD_BASE"], b, "\n") }
    function fold(p,   n, c, i, k, st, o) {
      n = split(p, c, "/"); k = 0
      for (i = 1; i <= n; i++) {
        if (c[i] == "" || c[i] == ".") continue
        if (c[i] == "..") { if (k > 0) k--; continue }
        st[++k] = c[i] }
      o = ""; for (i = 1; i <= k; i++) o = o "/" st[i]
      print (o == "" ? "/" : o) }
    { if (substr($0, 1, 1) == "/") { fold($0); next }
      for (j = 1; j <= nb; j++) if (b[j] != "") fold(b[j] "/" $0) }'
}
# _mk_gs_brace W -- sets _MK_GS_ALTS to the brace expansion of W ({a,b},
# {x..y}), one alternative per line, without running anything (pure bash,
# no eval). A numeric range keeps its first number (digits cannot spell
# .claude or memokit); a {body} with neither a comma nor a range stays
# literal. Returns 1 (the caller fails closed: a config reference) for a
# word longer than MK_GS_MAX_BRACE_LEN, more than 8 groups, a product above
# MK_GS_MAX_BRACE_ALTS, a letter range, or a brace group left unexpanded (a
# nested one).
_mk_gs_brace() {
  local w="$1" pre body rest="$1" a l g=0 n=1 i
  local re='^([^{]*)\{([^{}]*)\}(.*)$' rx='\{[^{}]*(,|\.\.)[^{}]*\}'
  local rnum='^-?[0-9]+\.\.-?[0-9]+(\.\.-?[0-9]+)?$'
  local -a cur nxt parts
  _MK_GS_ALTS=""; _MK_GS_NALT=0
  [ "${#w}" -le "$MK_GS_MAX_BRACE_LEN" ] || return 1
  cur=("")
  while [[ $rest =~ $re ]]; do
    pre="${BASH_REMATCH[1]}"; body="${BASH_REMATCH[2]}"; rest="${BASH_REMATCH[3]}"
    parts=()
    case "$body" in
      *,*)
        g=$((g + 1)); [ "$g" -le 8 ] || return 1
        while :; do
          case "$body" in
            *,*) parts[${#parts[@]}]="${body%%,*}"; body="${body#*,}" ;;
            *) parts[${#parts[@]}]="$body"; break ;;
          esac
        done ;;
      *..*)
        [[ $body =~ $rnum ]] || return 1
        parts=("${body%%..*}") ;;
      *) parts=("{$body}") ;;
    esac
    n=$((n * ${#parts[@]})); [ "$n" -le "$MK_GS_MAX_BRACE_ALTS" ] || return 1
    nxt=()
    for l in "${cur[@]}"; do
      for a in "${parts[@]}"; do nxt[${#nxt[@]}]="$l$pre$a"; done
    done
    cur=("${nxt[@]}")
  done
  [[ $rest =~ $rx ]] && return 1
  _MK_GS_NALT=${#cur[@]}
  for ((i = 0; i < ${#cur[@]}; i++)); do
    _MK_GS_ALTS="$_MK_GS_ALTS${cur[i]}$rest
"
  done
  return 0
}
# _mk_gs_alts VIEW -- sets _MK_GS_ALTLIST to the brace alternatives of every
# brace word of VIEW (_mk_gs_brace, in the word's own case); 1 (a reference
# for the caller) when a word cannot be expanded, the total passes
# MK_GS_MAX_ALTS, or a brace word in a lane globs. Memoised on VIEW: the
# config and the settings checks read the same view.
_MK_GS_ALTS_V=""; _MK_GS_ALTS_RC=""; _MK_GS_ALTLIST=""
_mk_gs_alts() {
  local view="$1" w wl talt=0 rc=0 re_x='\{[^{}]*(,|\.\.)[^{}]*\}'
  if [ -n "$_MK_GS_ALTS_RC" ] && [ "$view" = "$_MK_GS_ALTS_V" ]; then return "$_MK_GS_ALTS_RC"; fi
  _MK_GS_ALTLIST=""
  # No { in the text: no brace word, nothing to expand (_mk_gs_feat).
  _mk_gs_feat "$view"
  if [ "$_MK_GS_F_BR" = 0 ]; then _MK_GS_ALTS_V="$view"; _MK_GS_ALTS_RC=0; return 0; fi
  # The words holding a { (quotes dropped; split on separators and blanks).
  # Every { of the text stays in a word: with one in the text, a grep that
  # does not match, a stage that fails or no word is a failure (a reference).
  wl=""
  if _mk_gs_has "$view" '[{]'; then
    wl="$(printf '%s' "$view" | LC_ALL=C tr -d "\"'\\\\" | LC_ALL=C tr ';|&<>[:space:]' '\n' | LC_ALL=C grep -F '{' | LC_ALL=C sort -u
      printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
    if _mk_gs_pipe "$wl" '0 0 0 [0] 0'; then wl="$_MK_GS_PO"; else wl=""; rc=1; fi
  fi
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    [[ "$w" =~ $re_x ]] || continue
    if ! _mk_gs_brace "$w"; then rc=1; continue; fi
    talt=$((talt + _MK_GS_NALT))
    [ "$talt" -le "$MK_GS_MAX_ALTS" ] || { rc=1; break; }
    _MK_GS_ALTLIST="$_MK_GS_ALTLIST$_MK_GS_ALTS"
    # In a lane, a brace glob is an expansion glob.
    [ "$_MK_GS_INCL" = 1 ] && case "$w" in *[*?[]*) rc=1 ;; esac
  done <<EOF
$wl
EOF
  _MK_GS_ALTS_V="$view"; _MK_GS_ALTS_RC=$rc
  return "$rc"
}
# _mk_gs_glob1 WORD [BASES] -- the hook runs with set -f; this expands one
# glob word on purpose (compgen -G does its own matching; a relative word
# against each of BASES, one per line, default the payload cwd; a leading ~/
# is the home directory). Sets _MK_GS_GLOB to the matches, one per line
# (empty: none); 1 when there are more than MK_GS_MAX_GLOB (the caller fails
# closed).
MK_GS_MAX_GLOB=64
_mk_gs_glob1() {
  local w="$1" bs="${2:-$_MK_GS_CWD}" b ps=""
  case "$w" in
    /*) bs="/"; w="${w#/}" ;;
    \~/*) bs="${HOME:-}"; w="${w#\~/}" ;;
  esac
  # The patterns are built out here: a case inside $(...) does not parse in
  # bash 3.2 (its ) closes the substitution).
  while IFS= read -r b; do
    [ -n "$b" ] && ps="$ps${b%/}/$w$_MK_GS_NL"
  done <<EOF
$bs
EOF
  _MK_GS_GLOB="$(printf '%s' "$ps" | while IFS= read -r b; do compgen -G "$b"; done 2>/dev/null |
    head -n "$((MK_GS_MAX_GLOB + 1))")"
  [ "$(printf '%s' "$_MK_GS_GLOB" | grep -c '^')" -le "$MK_GS_MAX_GLOB" ]
}
# _mk_gs_blank_words VIEW -- prints, one per line, each shell word of VIEW
# that holds a blank inside quotes ("a b", 'a b', src/"sp ace"/x: quotes
# removed) or an escaped blank (sp\ ace: backslashes removed). One grep -oE
# and one sed; at most MK_GS_MAX_SPECIAL lines: the last line of a full list
# is the sentinel MKBLANKOVER (more words than the bound: the callers fail
# closed). Words are cut at blanks, separators and redirections outside
# quotes; a quoted word that spans lines is not seen (grep is per line).
# (A: pieces without a blank, so S, the first piece with one, is found
# without backtracking; P: any piece)
_MK_GS_BW_A='([^[:space:]"'\''\;|&<>()`]|\\[^[:blank:]]|"[^"[:blank:]]*"|'\''[^'\''[:blank:]]*'\'')*'
_MK_GS_BW_P='([^[:space:]"'\''\;|&<>()`]|\\.|"[^"]*"|'\''[^'\'']*'\'')*'
_MK_GS_BW_S='("[^"]*[[:blank:]][^"]*"|'\''[^'\'']*[[:blank:]][^'\'']*'\''|\\[[:blank:]])'
# D: a word starts at the line start or after a blank or separator, so a
# closing quote is never taken for an opening one (`"w1" "w2"` is no word).
_MK_GS_BW_D='(^|[[:space:];|&<>(`])'
_MK_GS_BW_RE="$_MK_GS_BW_D$_MK_GS_BW_A$_MK_GS_BW_S$_MK_GS_BW_P"
_mk_gs_blank_words() {
  printf '%s\n' "$1" 2>/dev/null | { LC_ALL=C grep -oE "$_MK_GS_BW_RE" 2>/dev/null; printf 'MKGREPRC%s\n' "$?"; } |
    LC_ALL=C sed -e "$((MK_GS_MAX_SPECIAL + 1)){s/.*/MKBLANKOVER/;q;}" -e 's/^[[:space:];|&<>(`]//' -e "s/[\"']//g" -e 's/\\//g'
}
# _mk_gs_sed TEXT SED-ARG... -- sets _MK_GS_SO to TEXT run through sed -E with
# the given arguments (LC_ALL=C). 1 when sed failed or did not read to the end:
# a per-call sentinel line goes through the same pipe and must come out last,
# so a sed that dies or prints nothing is never taken for an empty result.
_mk_gs_sed() {
  local t="$1" tok="MKSENT$$X$RANDOM$RANDOM" o
  shift
  o="$(printf '%s\n%s\n' "$t" "$tok" | LC_ALL=C sed -E "$@")" || return 1
  case "$o" in
    "$tok") _MK_GS_SO="" ;;
    *"$_MK_GS_NL$tok") _MK_GS_SO="${o%"$_MK_GS_NL$tok"}" ;;
    *) return 1 ;;
  esac
}
# _mk_gs_feat VIEW -- facts about VIEW that let a gate skip a stage that
# cannot find anything in it (one awk, memoised on VIEW). A flag is 1 when
# VIEW MAY hold what the stage looks for and 0 only when it surely holds none
# of it, so a skipped stage is one that would have read nothing. The word
# tests read the text with its quotes and backslashes dropped, as the stages
# tokenise it, so a name split by them ("r"m) still sets its flag. Flags:
#   DD  a ..                      DL  a $ or a backtick     BR  a {
#   GL  a * ? or [                RP  a ( or )              CM  a comma
#   CD  cd or pushd               ST  settings (any case)
#   LT  .claude, memokit.json, a .. or a glob with a dot, in any case
#   CO  a $ ` * ? [ ( ) or ..     QB  a quote or a backslash
# An awk that fails or prints anything else sets every flag (nothing skipped).
_MK_GS_FK=""; _MK_GS_FD=0
_MK_GS_F_DD=1; _MK_GS_F_DL=1; _MK_GS_F_BR=1; _MK_GS_F_GL=1; _MK_GS_F_RP=1; _MK_GS_F_CM=1
_MK_GS_F_CD=1; _MK_GS_F_ST=1; _MK_GS_F_LT=1; _MK_GS_F_CO=1; _MK_GS_F_QB=1
_mk_gs_feat() {
  local o
  if [ "$_MK_GS_FD" = 1 ] && [ "$1" = "$_MK_GS_FK" ]; then return 0; fi
  # shellcheck disable=SC2016  # awk program, not an expansion
  o="$(printf '%s\n' "$1" 2>/dev/null | LC_ALL=C awk '
    { l = $0
      if (index(l, "$") || index(l, "`")) dl = 1
      if (index(l, "{")) br = 1
      if (l ~ /[*?[]/) gl = 1
      if (index(l, ")") || index(l, "(")) rp = 1
      if (index(l, ",")) cm = 1
      if (l ~ /["\047\\]/) qb = 1
      s = l; gsub(/["\047\\]/, "", s)
      if (index(s, "..")) dd = 1
      if (s ~ /cd|pushd/) cd = 1
      if (index(tolower(s), "settings")) st = 1
      k = tolower(l)
      if (index(k, ".claude") || index(k, "memokit.json")) cl = 1
      if (index(k, ".") && gl) dg = 1 }
    END { lt = (dd || cl || dg) ? 1 : 0; co = (dl || gl || rp || dd) ? 1 : 0
      printf "F%d%d%d%d%d%d%d%d%d%d%d\n", dd, dl, br, gl, rp, cm, cd, st, lt, co, qb }' 2>/dev/null)"
  case "$o" in
    F[01][01][01][01][01][01][01][01][01][01][01])
      _MK_GS_F_DD="${o:1:1}"; _MK_GS_F_DL="${o:2:1}"; _MK_GS_F_BR="${o:3:1}"; _MK_GS_F_GL="${o:4:1}"
      _MK_GS_F_RP="${o:5:1}"; _MK_GS_F_CM="${o:6:1}"; _MK_GS_F_CD="${o:7:1}"
      _MK_GS_F_ST="${o:8:1}"; _MK_GS_F_LT="${o:9:1}"; _MK_GS_F_CO="${o:10:1}"; _MK_GS_F_QB="${o:11:1}" ;;
    *)
      _MK_GS_F_DD=1; _MK_GS_F_DL=1; _MK_GS_F_BR=1; _MK_GS_F_GL=1; _MK_GS_F_RP=1; _MK_GS_F_CM=1
      _MK_GS_F_CD=1; _MK_GS_F_ST=1; _MK_GS_F_LT=1; _MK_GS_F_CO=1; _MK_GS_F_QB=1 ;;
  esac
  _MK_GS_FK="$1"; _MK_GS_FD=1
  return 0
}
# _mk_gs_linkview VIEW -- sets _MK_GS_LV to VIEW as the link checks read it:
# $'...' and $"..." become '...' and "..." (judged as their literal text; \t
# becomes a tab), and a cwd spelling that starts a word and is followed by a
# / ($PWD, ${PWD}, $OLDPWD, ~+, $(pwd), `pwd`, ~-, any quotes or a backslash between) becomes ./
# (project-relative, joined to the cwd and cd bases like any relative word).
# 1 (the callers fail closed) when a $'...' holds an escape that can spell a
# path byte (\x \u \U \c \0-\7), or the view has ${PWD:...}/${OLDPWD:...} or
# assigns PWD/OLDPWD (its value is then unknown). One grep and one sed, only
# when the view has a $' $" or PWD or pwd or ~+.
# Memoised on VIEW when it succeeded (the four gates read the same view; the
# four-pattern case alone is ~4 ms on 60 KB under a UTF-8 locale).
_MK_GS_LVK=""; _MK_GS_LVO=""; _MK_GS_LVD=0
_mk_gs_linkview() {
  if [ "$_MK_GS_LVD" = 1 ] && [ "$1" = "$_MK_GS_LVK" ]; then _MK_GS_LV="$_MK_GS_LVO"; return 0; fi
  if _mk_gs_linkview_run "$1"; then _MK_GS_LVK="$1"; _MK_GS_LVO="$_MK_GS_LV"; _MK_GS_LVD=1; return 0; fi
  return 1
}
_mk_gs_linkview_run() {
  _MK_GS_LV="$1"
  local tab=$'\t'
  # shellcheck disable=SC2016  # literal $' and sed programs
  case "$1" in
    *'$'[\'\"]*|*[Pp][Ww][Dd]*|*'~+'*|*'~-'*)
      # A nameref declaration anywhere in a view that names PWD: the binding may be
      # on another line (set -- PWD; for r; do ...), so test the whole view, not a line.
      local _nl=$'\n'
      local _nr="(^|[^[:alnum:]_])(declare|typeset|local)[[:blank:]]([^;|&${_nl}]*[[:blank:]])?-[[:alpha:]]*n"
      local _pw='(^|[^[:alnum:]_])(OLD)?PWD([^[:alnum:]_]|$)'
      local LC_ALL=C
      if [[ $1 =~ $_nr && $1 =~ $_pw ]]; then return 1; fi
      # (a grep that fails, status 2, is a match: PWD may be assigned)
      printf '%s' "$1" 2>/dev/null | LC_ALL=C grep -qE "[\$]'[^']*\\\\[xuUc0-7]|[\$][{](OLD)?PWD:|(^|[^[:alnum:]_])(OLD)?PWD\+?=|=(OLD)?PWD([^[:alnum:]_]|\$)|(^|[^[:alnum:]_])(export|declare|typeset|local|readonly|read|unset|mapfile|readarray|getopts|printf[[:blank:]]+-v)([[:blank:]][^;|&]*)?[[:blank:]](OLD)?PWD([^[:alnum:]_]|\$)|(^|[^[:alnum:]_])(for|select)[[:blank:]]+(OLD)?PWD([^[:alnum:]_]|\$)|(^|[^[:alnum:]_])for[[:blank:]]*[(][(][^)]*(OLD)?PWD|(^|[^[:alnum:]_])(for|select)[[:blank:]]+[[:alnum:]_]+[[:blank:]]+in[[:blank:]]([^;]*[[:blank:]])?[\"']?(OLD)?PWD[\"']?([^[:alnum:]_]|\$)"
      [ $? -eq 1 ] || return 1
      _mk_gs_sed "$1" -e "s/[\$]'/'/g" -e 's/[$]"/"/g' -e "s/\\\\t/$tab/g" \
        -e "s#(^|[[:space:];|&<>(\`\"'])([\$][{]?(OLD)?PWD[}]?|~[+-]|[\$][(] *pwd( +-[PL])? *[)]|\`pwd( +-[PL])?\`)[\"'\\\\]*/#\\1./#g" || return 1
      _MK_GS_LV="$_MK_GS_SO" ;;
  esac
  return 0
}
# _mk_gs_bw_get VIEW -- sets _MK_GS_BW (the blank words of VIEW, memoised);
# 1 when the list overflowed (the callers treat that as a reference).
_MK_GS_BW_V=""; _MK_GS_BW=""; _MK_GS_BW_RC=""
_mk_gs_bw_get() {
  if [ -z "$_MK_GS_BW_RC" ] || [ "$1" != "$_MK_GS_BW_V" ]; then
    _MK_GS_BW_V="$1"; _MK_GS_BW_RC=0
    # A blank word is quoted or escaped (a " ' or \ in the text): without
    # one the grep finds none (_mk_gs_feat).
    _mk_gs_feat "$1"
    case "$1" in
      *[[:blank:]]*)
        if [ "$_MK_GS_F_QB" = 0 ]; then
          _MK_GS_BW=""
        else
          _MK_GS_BW="$(_mk_gs_blank_words "$1")" || _MK_GS_BW_RC=1
          # The last line proves grep ran (MKGREPRC0/1; rc 2 or none is a
          # failure; rc 0 with no word before it is one too) and sed read to
          # the end (a full list ends in MKBLANKOVER).
          case "$_MK_GS_NL$_MK_GS_BW" in
            *"${_MK_GS_NL}MKBLANKOVER") ;;
            "${_MK_GS_NL}MKGREPRC1") _MK_GS_BW="" ;;
            "${_MK_GS_NL}MKGREPRC0") _MK_GS_BW_RC=1 ;;
            *"${_MK_GS_NL}MKGREPRC"[01]) _MK_GS_BW="${_MK_GS_BW%"${_MK_GS_NL}MKGREPRC"[01]}" ;;
            *) _MK_GS_BW_RC=1 ;;
          esac
          case "$_MK_GS_NL$_MK_GS_BW$_MK_GS_NL" in *"${_MK_GS_NL}MKBLANKOVER${_MK_GS_NL}"*) _MK_GS_BW_RC=1 ;; esac
        fi ;;
      *) _MK_GS_BW="" ;;
    esac
  fi
  return "$_MK_GS_BW_RC"
}
# _mk_gs_cd_bases VIEW -- sets _mk_gs_bases to the payload cwd plus every
# literal cd/pushd target of VIEW (options -P -L -e -@ -- skipped; a leading
# ~ is the home directory) and every directory a glob target (*, ?, [)
# matches (_mk_gs_glob1); 1 (a reference for the caller) when there are
# more than MK_GS_MAX_BASES targets or MK_GS_MAX_GLOB matches, or, in a
# lane, a target climbs or holds an expansion ($, backtick, brace).
# Memoised on VIEW.
_MK_GS_CDB_V=""; _MK_GS_CDB_RC=""
_mk_gs_cd_bases() {
  local view="$1" seg segs="" a m nb=0 rc=0 ov=0 re_u='(^|/)\.\.(/|$)'
  if [ -n "$_MK_GS_CDB_RC" ] && [ "$view" = "$_MK_GS_CDB_V" ]; then return "$_MK_GS_CDB_RC"; fi
  _mk_gs_bases="$_MK_GS_CWD"
  local hascd=0
  # (No cd or pushd in the text, quotes dropped: the list is empty; _mk_gs_feat.)
  # A stage that fails is a reference.
  _mk_gs_feat "$view"
  if [ "$_MK_GS_F_CD" != 0 ]; then
    segs="$(printf '%s' "$view" | LC_ALL=C tr -d "\"'" | LC_ALL=C tr ';|&' '\n' | LC_ALL=C grep -E '(^|[^[:alnum:]_-])(cd|pushd)([^[:alnum:]_-]|$)' | LC_ALL=C sort -u
      printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
    if _mk_gs_pipe "$segs" '0 0 0 [01] 0'; then segs="$_MK_GS_PO"; else segs=""; rc=1; fi
  fi
  while IFS= read -r seg; do
    # shellcheck disable=SC2086  # intentional word splitting
    set -- $seg
    while [ $# -gt 0 ]; do case "$1" in *=*|'('|'{'|'!'|then|do|else) shift ;; *) break ;; esac; done
    case "${1:-}" in '('*) set -- "${1#(}" "${@:2}" ;; esac
    case "${1:-}" in cd|pushd) shift; hascd=1 ;; *) continue ;; esac
    while [ $# -gt 0 ]; do case "$1" in --) shift; break ;; -[PLe@]*) shift ;; *) break ;; esac; done
    a="${1:-}"; a="${a%%)*}"
    [ -n "$a" ] || continue
    # $CLAUDE_PROJECT_DIR is the harness-set project root: not a climb.
    case "$a" in
      "\$CLAUDE_PROJECT_DIR"*) a="$MK_ROOT${a#\$CLAUDE_PROJECT_DIR}" ;;
      "\${CLAUDE_PROJECT_DIR}"*) a="$MK_ROOT${a#\$\{CLAUDE_PROJECT_DIR\}}" ;;
      \~|\~/*) [ -n "${HOME:-}" ] && a="$HOME${a#"~"}" ;;
    esac
    [[ "$a" =~ $re_u ]] && [ "$_MK_GS_INCL" = 1 ] && rc=1
    case "$a" in
      *'$'*|*'`'*|*'{'*) [ "$_MK_GS_INCL" = 1 ] && rc=1; continue ;;
      *'*'*|*'?'*|*'['*)
        _mk_gs_glob1 "$a" || { rc=1; ov=1; break; }
        while IFS= read -r m; do
          { [ -n "$m" ] && [ -d "$m" ]; } || continue
          nb=$((nb + 1))
          [ "$nb" -le "$MK_GS_MAX_BASES" ] || { rc=1; ov=1; break; }
          _mk_gs_bases="$_mk_gs_bases
$m"
        done <<EOF2
$_MK_GS_GLOB
EOF2
        [ "$ov" = 0 ] || break
        continue ;;
      /*) ;;
      *) a="$_MK_GS_CWD/$a" ;;
    esac
    nb=$((nb + 1))
    [ "$nb" -le "$MK_GS_MAX_BASES" ] || { rc=1; break; }
    _mk_gs_bases="$_mk_gs_bases
$a"
  done <<EOF
$segs
EOF
  # A directory whose name holds a blank (cd "src/sp ace", cd src/sp\ ace)
  # is split by the word splitting above: when the command has a cd or
  # pushd, each blank word that is an existing directory is a base too.
  # (A fail-closed over-approximation: the blank word need not be the cd
  # target, any existing directory named by a blank word becomes a base.)
  if [ "$hascd" = 1 ]; then
    _mk_gs_bw_get "$view" || rc=1
    while IFS= read -r a; do
      case "$a" in ''|MKBLANKOVER) continue ;; esac
      [[ "$a" =~ $re_u ]] && [ "$_MK_GS_INCL" = 1 ] && rc=1
      case "$a" in *'$'*|*'`'*|*'{'*|*'*'*|*'?'*|*'['*) [ "$_MK_GS_INCL" = 1 ] && rc=1; continue ;; /*) ;; *) a="$_MK_GS_CWD/$a" ;; esac
      [ -d "$a" ] || continue
      nb=$((nb + 1))
      [ "$nb" -le "$MK_GS_MAX_BASES" ] || { rc=1; break; }
      _mk_gs_bases="$_mk_gs_bases
$a"
    done <<EOF3
$_MK_GS_BW
EOF3
  fi
  _MK_GS_CDB_V="$view"; _MK_GS_CDB_RC=$rc
  return "$rc"
}
# _mk_gs_ro VIEW -- 0 when VIEW only reads: no redirection other than
# 2>/dev/null and 2>&1 (whole words, dropped), no expansion, and every
# command (after VAR= words) one of the plain read commands below. git is
# not one: it runs repo-configured programs (diff.external, textconv,
# core.pager, --ext-diff). A command that names the config or a settings
# file passes only so. One awk, linear (no line is rebuilt): segments end at
# a newline or at ; | & ( ) { }.
_mk_gs_ro() {
  # shellcheck disable=SC2016  # awk program, not an expansion
  printf '%s\n' "$1" 2>/dev/null | LC_ALL=C awk '
    BEGIN { split("cat less head tail jq grep diff wc ls stat file", r, " ")
      for (i in r) ok[r[i]] = 1 }
    function seg() { st = 0 }
    function word(x) {
      if (st == 0) {
        if (index(x, "=")) return
        if (x in ok) st = 1; else bad = 1 } }
    { seg(); n = split($0, f, /[ \t]+/)
      for (i = 1; i <= n && !bad; i++) {
        w = f[i]
        if (match(w, /^2>(\/dev\/null|&1)/)) {
          t = substr(w, RLENGTH + 1); if (t == "" || t ~ /^[;|&)]/) w = t }
        if (w ~ /[>$`]/) { bad = 1; break }
        k = split(w, pc, /[;|&(){}]/)
        for (q = 1; q <= k && !bad; q++) { if (q > 1) seg(); if (pc[q] != "") word(pc[q]) } }
      if (!bad) seg()
      if (bad) exit }
    END { exit bad }'
}
# _mk_gs_set_map -- stdin: words, one per line; stdout: each word with a
# leading ~, $HOME, ${HOME}, $CLAUDE_PROJECT_DIR, $CLAUDE_CONFIG_DIR or
# $CLAUDE_PLUGIN_ROOT (any case; the last also as a whole word) spelled out,
# and a glued short option -Xpath also as path; one awk.
_mk_gs_set_map() {
  MK_GS_H="${HOME:-}" MK_GS_R="$MK_ROOT" MK_GS_C="${CLAUDE_CONFIG_DIR:-}" MK_GS_P="${CLAUDE_PLUGIN_ROOT:-}" LC_ALL=C awk '
    BEGIN { h = ENVIRON["MK_GS_H"]; r = ENVIRON["MK_GS_R"]; c = ENVIRON["MK_GS_C"]; pr = ENVIRON["MK_GS_P"] }
    function pre(w, p, v) {
      if (v != "" && tolower(substr(w, 1, length(p))) == p) { o = v substr(w, length(p)); return 1 }
      return 0 }
    function m(w,   f) {
      f = substr(w, 1, 1); if (f != "~" && f != "$") return w
      if (h != "" && (w == "~" || substr(w, 1, 2) == "~/")) return h substr(w, 2)
      if (pre(w, "$home/", h) || pre(w, "${home}/", h) || pre(w, "$claude_project_dir/", r) \
        || pre(w, "${claude_project_dir}/", r) || pre(w, "$claude_config_dir/", c) \
        || pre(w, "${claude_config_dir}/", c) || pre(w, "$claude_plugin_root/", pr) \
        || pre(w, "${claude_plugin_root}/", pr)) return o
      if (pr != "" && (tolower(w) == "$claude_plugin_root" || tolower(w) == "${claude_plugin_root}")) return pr
      return w }
    { print m($0); if ($0 ~ /^-[^-]./) print m(substr($0, 3)) }'
}
# _mk_gs_dir_phys DIRS PDIR UDIR... -- DIRS: absolute directories, one per
# line, NOT folded (a .. after a symlink is the link target's parent, as the
# kernel resolves it). Changes directory and turns globbing off: run it only
# in $(...). For each one that exists, prints its physical spelling when it
# differs (builtin cd -P; no fork and no read per line), then "=u" when it
# is the same directory as a UDIR and "=p" when it is PDIR (device:inode,
# test -ef; a link to one of them included); "=x" for one that cannot be
# resolved. A line marked with a leading ! (the word itself climbs with ..)
# that cannot be resolved also prints "=n" when the part before its last ..
# is not on disk: once the command makes that directory, the .. lands where
# neither the folded nor the unfolded spelling can tell (a .. after a
# symlink).
_mk_gs_dir_phys() {
  local d s q k l="$1" p="$2" IFS="$_MK_GS_NL"
  shift 2
  set -f
  for d in $l; do
    k=0
    case "$d" in '!'*) d="${d#!}"; k=1 ;; esac
    if ! cd -P -- "$d" 2>/dev/null; then
      printf '=x\n'
      if [ "$k" = 1 ]; then q="$d/"; q="${q%/../*}"; [ -d "$q" ] || printf '=n\n'; fi
      continue
    fi
    [ "$PWD" = "$d" ] || printf '%s\n' "$PWD"
    for s in "$@"; do
      if [ "$d" -ef "$s" ]; then printf '=u\n'; fi
    done
    if [ -n "$p" ] && [ "$d" -ef "$p" ]; then printf '=p\n'; fi
  done
}
# _mk_gs_makes_link VIEW -- 0 when VIEW may make a symlink itself (one not
# on disk while the hook checks): ln or gln as a whole word anywhere (env
# ln, sudo ln, xargs ln, busybox ln, /bin/ln), cp with a -s or
# --symbolic-link option word in the same segment, or symlink (os.symlink,
# fs.symlinkSync); any case, quotes and backslashes dropped first. One
# regex over the text. mkdir, mv and cd do not count.
_mk_gs_makes_link() {
  # shellcheck disable=SC2016  # regex, not an expansion
  printf '%s\n' "$1" 2>/dev/null | LC_ALL=C tr -d "\"'\\\\" 2>/dev/null | LC_ALL=C grep -qiE \
    '(^|[^[:alnum:]_.-])g?ln([^[:alnum:]_.-]|$)|symlink|(^|[^[:alnum:]_.-])g?cp[[:space:]]+([^;&|]*[[:space:]])?(-[[:alnum:]]*s[[:alnum:]]*|--symbolic-link)([[:space:]]|$)'
  # No link only when grep read every line and matched none; a stage that
  # failed may hide one (fail closed).
  case "${PIPESTATUS[*]}" in "0 0 1") return 1 ;; esac
  return 0
}
# _mk_gs_set_hit VIEW -- 0: VIEW writes a settings file (it names one and
# does not only read, _mk_gs_ro); 1: it does not; 2: too large to check; 3:
# VIEW does not only read and may write one: a glob that matches a settings
# file and memokit.json alike (second rule below), or a bound of
# _mk_gs_alts or _mk_gs_cd_bases was hit (a reference, as in
# _mk_gs_cfg_hit). 3 yields to the config gate's message (rm -rf .claude/*
# stays a config edit). A word names a settings file when:
# - mapped (_mk_gs_set_map), folded against the cwd and each literal cd
#   target, it is one of the exact spellings in _MK_GS_SET_LC (brace
#   alternatives too), or it is ~user/.claude/settings[.local].json;
# - it holds an expansion or a glob ($, backtick, ), *, ?, [) and either
#   contains "setting" and "json" or its last component is a glob that matches
#   settings.json or settings.local.json, while the command also names claude
#   or a home spelling (~, $HOME, ${HOME}; $CLAUDE_CONFIG_DIR names claude);
#   a glob that matches memokit.json too needs more than a bare claude
#   (.claude, a home spelling, $CLAUDE_CONFIG_DIR, a cwd or cd target in a
#   settings directory);
# - mapped, it is one of the existing files by device:inode (_mk_gs_ef_any).
_mk_gs_set_hit() {
  local view="$1" vq words lw ew cw bl dirs raw jd b hit=0 bnd=0 f rc st=0 ss=0 lt=0 ok g o orig="$1"
  # (settings paths not known: a tr or sort failed; a reference)
  if ! _mk_gs_set_init; then _mk_gs_ro "$orig" && return 1; return 3; fi
  [ -n "$_MK_GS_SET_LC" ] || return 1
  # $'...' and $PWD/ words as the link checks read them; an escape inside
  # $'...' could spell anything: a reference (fail closed).
  _mk_gs_linkview "$view" || bnd=1
  view="$_MK_GS_LV"
  _mk_gs_alts "$view" || bnd=1
  _mk_gs_cd_bases "$view" || bnd=1
  # Split as the config gate splits words, but not on braces (${HOME} stays
  # whole; brace expansions come from _MK_GS_ALTLIST). The name checks split
  # them on commas too (an interpreter's open(".claude/settings.json","w"));
  # the device:inode pass reads both forms (a link named /abs/a,b, and
  # open("src/link.json","w")).
  _mk_gs_bw_get "$view" || bnd=1
  # The view without quotes and backslashes: the source of both word lists.
  # A tr or sort that fails is a reference (the tr of the view last in the
  # group, so the group's status is its own).
  if ! vq="$(printf '%s' "$view" | LC_ALL=C tr -d "\"'\\\\")" || ! _mk_gs_trok "$view" "$vq"; then bnd=1; fi
  words="$({ printf '\n%s\n' "$_MK_GS_BW"
    printf '%s' "$_MK_GS_ALTLIST"
    printf '%s' "$vq" | LC_ALL=C tr "\`;|&()<>=[:space:]" '\n'; } | LC_ALL=C sort -u; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
  if _mk_gs_pipe "$words" '0 0' && _mk_gs_trok "$vq" "$_MK_GS_PO"; then words="$_MK_GS_PO"; else words=""; bnd=1; fi
  # (A word names settings only when the text, quotes and backslashes dropped,
  # spells it, or a brace expansion can: _mk_gs_feat ST, BR. Words that spell
  # settings in any case are matched by both greps: no line from them, or a
  # stage that failed, is a reference.)
  _mk_gs_feat "$view"
  lw=""
  if [ "$_MK_GS_F_ST$_MK_GS_F_BR" != 00 ] && _mk_gs_has "$words" '[sS][eE][tT][tT][iI][nN][gG][sS]'; then
    lw="$(printf '%s\n' "$words" | LC_ALL=C grep -iF settings | LC_ALL=C tr ',' '\n' | LC_ALL=C grep -iF settings
      printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
    if _mk_gs_pipe "$lw" '0 [0] 0 [0]'; then lw="$_MK_GS_PO"; else lw=""; bnd=1; fi
  fi
  if [ -n "$lw" ]; then
    # ~user/... folded first (empty and . components dropped, .. pops).
    # grep 0 is a hit; 1 (no match) only after every stage read all.
    printf '%s\n' "$lw" 2>/dev/null | LC_ALL=C awk '
      substr($0, 1, 1) == "~" { n = split($0, c, "/"); k = 1; st[1] = c[1]
        for (i = 2; i <= n; i++) {
          if (c[i] == "" || c[i] == ".") continue
          if (c[i] == "..") { if (k > 1) k--; continue }
          st[++k] = c[i] }
        o = st[1]; for (i = 2; i <= k; i++) o = o "/" st[i]; print o }' 2>/dev/null |
      LC_ALL=C grep -qiE '^~[^/]*/\.claude/settings(\.local)?\.json$'
    case "${PIPESTATUS[*]}" in *" 0") hit=1 ;; "0 0 1") ;; *) bnd=1 ;; esac
    if [ "$hit" = 0 ]; then
      _mk_gs_lc "$_mk_gs_bases" || bnd=1
      printf '%s\n' "$lw" 2>/dev/null | _mk_gs_set_map 2>/dev/null | LC_ALL=C tr '[:upper:]' '[:lower:]' 2>/dev/null |
        _mk_gs_fold "$_MK_GS_LCO" 2>/dev/null | LC_ALL=C grep -qxF -e "$_MK_GS_SET_LC"
      case "${PIPESTATUS[*]}" in *" 0") hit=1 ;; "0 0 0 0 1") ;; *) bnd=1 ;; esac
    fi
  fi
  # Expansion and glob words: coarse words (quotes dropped; split on
  # separators, redirections, whitespace and =) holding $, a backtick, ),
  # *, ? or [, and brace alternatives.
  # shellcheck disable=SC2016  # regex, not an expansion
  # (Only a word holding a $, a backtick, ), * ? or [ is read: none in the text,
  # none in a brace expansion of it either: _mk_gs_feat DL, GL, RP.)
  # (Each $ ` ) * ? [ of vq stays in a word, so the grep matches when vq
  # holds one; a stage that fails is a reference.)
  cw=""
  if [ "$_MK_GS_F_DL$_MK_GS_F_GL$_MK_GS_F_RP" != 000 ]; then
    cw="$({ printf '\n%s\n' "$_MK_GS_BW"
      printf '%s' "$_MK_GS_ALTLIST"
      printf '%s' "$vq" | LC_ALL=C tr ';|&<>=[:space:]' '\n'; } | LC_ALL=C grep -E '[$`)*?[]' | LC_ALL=C sort -u
      printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
    ok='0 [01] 0'; _mk_gs_has "$vq" '[$`)*?[]' && ok='0 [0] 0'
    if _mk_gs_pipe "$cw" "$ok"; then cw="$_MK_GS_PO"; else cw=""; bnd=1; fi
  fi
  if [ "$hit" = 0 ] && [ -n "$cw" ]; then
    # The trigger (st): the command names claude, a home spelling, or
    # $CLAUDE_CONFIG_DIR by any spelling (any case; // and /./ folded on
    # both sides), or the cwd or a cd target (folded, and physically
    # resolved) lies in ~/.claude or $CLAUDE_CONFIG_DIR, or is <root>/.claude
    # itself. Below <root>/.claude/<sub>/ (a lane) only a word that climbs
    # with .. is triggered (lt). Every source but a bare "claude" is strong
    # (ss); a glob that matches settings.json and memokit.json alike needs a
    # strong one (the scratchpad, /private/tmp/claude-501/..., names claude:
    # cp dist/*.json there is ordinary). (Bash regexes with letter brackets,
    # byte-wise: the per-line greps they replace, with no process.)
    # shellcheck disable=SC2016  # regex, not an expansion
    if _mk_gs_has "$view" '[.][cC][lL][aA][uU][dD][eE]|~|[$][{]?([hH][oO][mM][eE]|[cC][lL][aA][uU][dD][eE]_[cC][oO][nN][fF][iI][gG]_[dD][iI][rR])[}]?([^[:alnum:]_]|$)'; then st=1; ss=1
    elif [ -n "$_MK_GS_CCD_LC" ] && printf '%s\n' "$view" 2>/dev/null | MK_GS_CCD="$_MK_GS_CCD_LC" LC_ALL=C awk '
      BEGIN { n = split(ENVIRON["MK_GS_CCD"], d, "\n") }
      { l = tolower($0); while (gsub(/\/\.\//, "/", l)) ; gsub(/\/\/+/, "/", l)
        for (i = 1; i <= n; i++) if (d[i] != "" && index(l, d[i])) { f = 1; exit } }
      END { exit !f }'; then st=1; ss=1
    fi
    if [ "$ss" = 0 ]; then
      bl="$(printf '%s\n' "$_mk_gs_bases" | _mk_gs_fold /)"
      while IFS= read -r b; do
        [ -n "$b" ] || continue
        f="$(cd -P "$b" 2>/dev/null && pwd -P)" && bl="$bl$_MK_GS_NL$f"
      done <<EOF
$_mk_gs_bases
$bl
EOF
      # (bl holds the cwd at least: no line read, or a stage that failed, is
      # a reference)
      o="$(printf '%s\n' "$bl" | LC_ALL=C tr '[:upper:]' '[:lower:]' | MK_GS_P="$_MK_GS_SDIR_P" MK_GS_U="$_MK_GS_SDIR_U" LC_ALL=C awk '
        BEGIN { np = split(ENVIRON["MK_GS_P"], p, "\n"); nu = split(ENVIRON["MK_GS_U"], u, "\n") }
        { for (i = 1; i <= nu; i++) if (u[i] != "" && ($0 == u[i] || index($0, u[i] "/") == 1)) { s = 1 }
          for (i = 1; i <= np; i++) if (p[i] != "") {
            if ($0 == p[i]) s = 1; else if (index($0, p[i] "/") == 1) l = 1 } }
        END { print (!NR ? "" : (s ? "st" : (l ? "lt" : "no"))) }'; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
      _mk_gs_pipe "$o" '0 0 0' || _MK_GS_PO=""
      case "$_MK_GS_PO" in
        st) st=1; ss=1 ;; lt) lt=1 ;; no) ;; *) bnd=1 ;;
      esac
      # A bare "claude" (weak): only a word that spells setting and json,
      # or a glob that matches a settings name but not memokit.json.
      if [ "$st" = 0 ] && _mk_gs_has "$view" '[cC][lL][aA][uU][dD][eE]'; then st=1; fi
    fi
    printf '%s\n' "$cw" 2>/dev/null | LC_ALL=C awk -v st="$st" -v ss="$ss" -v lt="$lt" '
      # g2re: the glob as an anchored regex, or "" when it cannot be built.
      function g2re(x,   i, ch, out, j) {
        out = ""
        for (i = 1; i <= length(x); i++) {
          ch = substr(x, i, 1)
          if (ch == "*") out = out ".*"
          else if (ch == "?") out = out "."
          else if (ch == "[") {
            j = index(substr(x, i + 1), "]")
            if (j < 2) return ""
            b = substr(x, i + 1, j - 1); if (substr(b, 1, 1) == "!") b = "^" substr(b, 2)
            out = out "[" b "]"; i += j }
          else if (ch == ".") out = out "[.]"
          else if (ch ~ /[a-z0-9_-]/) out = out ch
          else return "" }
        return "^" out "$" }
      { w = tolower($0); n = split(w, p, "/"); last = p[n]
        # An expansion word whose literal last component is a settings
        # name: a hit whatever the trigger.
        if (w ~ /[$`)]/ && (last == "settings.json" || last == "settings.local.json")) { f = 2; exit }
        cl = lt && w ~ /(^|\/)\.\.(\/|$)/
        if (!st && !cl) next
        # A glob that matches memokit.json too: only on a strong trigger.
        sw = ss || cl
        if (index(w, "setting") && index(w, "json")) { f = 2; exit }
        if (last !~ /[*?[]/) next
        re = g2re(last)
        if (re == "") {
          # Untranslatable ([[:alpha:]], []x]): settings-shaped when the
          # literal tail after the last glob character can end a settings
          # name; then a hit (fail closed), yielding to the config gate
          # when it can also end memokit.json.
          t = last; sub(/^.*[]*?]/, "", t)
          if (t == "" || substr("settings.json", 14 - length(t)) == t || substr("settings.local.json", 20 - length(t)) == t) {
            if (t == "" || substr("memokit.json", 13 - length(t)) == t) { if (sw) f = 1 } else { f = 2; exit } }
          next }
        if ("settings.json" ~ re || "settings.local.json" ~ re) {
          if ("memokit.json" ~ re) { if (sw) f = 1 } else { f = 2; exit } } }
      END { exit (f == 2 ? 0 : (f == 1 ? 3 : 1)) }'
    # 0: a word naming settings (a hit); 3: a glob that also matches
    # memokit.json (its message yields to the config gate's); 1: none;
    # anything else (an awk that failed) is a reference (fail closed).
    case $? in 0) hit=1 ;; 1) ;; *) bnd=1 ;; esac
    # A computed name that can end in .json directly in a settings
    # directory: the word's directory part, mapped (_mk_gs_set_map), is one
    # of them. Folded against the cwd and each cd target it is compared as
    # spelled (lower-cased); joined to them unfolded it is resolved by
    # _mk_gs_dir_phys (physical spelling, device:inode: a symlinked
    # directory, a .. after a link), and so is the folded form of a part
    # holding .. (a directory the command makes first: mkdir nope && cp x
    # nope/../link/$F.json); a .. after a directory not on disk is a hit
    # (=n). A directory part that still holds an
    # expansion or a glob is not resolved; one that does not exist is no
    # hit, unless the command may make a symlink (_mk_gs_makes_link: a link
    # made by the command itself is not on disk yet; fail closed). More
    # than MK_GS_MAX_PATHS distinct directories: too large (2). Under
    # <root>/.claude it may be memokit.json too (yields to the config gate).
    if [ "$hit" = 0 ]; then
      # shellcheck disable=SC2016  # awk program, not an expansion
      raw="$(printf '%s\n' "$cw" | _mk_gs_set_map | LC_ALL=C awk '
        { w = $0; n = split(w, p, "/"); x = tolower(p[n])
          gsub(/\$\{[^}]*\}/, "*", x); gsub(/\$[a-z0-9_]+/, "*", x); gsub(/[$`(){}]/, "*", x)
          t = x; sub(/^.*[]*?]/, "", t)
          if (!(t ~ /\.json$/ || substr(".json", 6 - length(t)) == t)) next
          if (n == 1) d = "."; else { d = substr(w, 1, length(w) - length(p[n]) - 1); if (d == "") d = "/" }
          if (d ~ /[$`*?[(){}]/) next
          print d }' | LC_ALL=C sort -u; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
      if _mk_gs_pipe "$raw" '0 0 0 0'; then raw="$_MK_GS_PO"; else raw=""; bnd=1; fi
      if [ -n "$raw" ]; then
        # (raw is not empty: the fold prints a line for each base)
        dirs="$(printf '%s\n' "$raw" 2>/dev/null | _mk_gs_fold "$_mk_gs_bases" 2>/dev/null | LC_ALL=C sort -u 2>/dev/null |
          LC_ALL=C awk -v m="$MK_GS_MAX_PATHS" 'NR > m { exit 3 } { print }'; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
        if ! _mk_gs_pipe "$dirs" '0 0 0 0'; then
          case "$_MK_GS_PS" in *" 3") return 2 ;; esac
          bnd=1
        fi
        dirs="$_MK_GS_PO"
        [ -n "$dirs" ] || bnd=1
        jd="$(printf '%s\n' "$raw" 2>/dev/null | MK_GS_BASES="$_mk_gs_bases" LC_ALL=C awk -v m="$MK_GS_MAX_PATHS" '
          BEGIN { nb = split(ENVIRON["MK_GS_BASES"], b, "\n") }
          function out(x) { if (seen[x]++) return; if (++n > m) exit 3; print x }
          function fold(p,   q, c, i, k, st, o) {
            q = split(p, c, "/"); k = 0
            for (i = 1; i <= q; i++) {
              if (c[i] == "" || c[i] == ".") continue
              if (c[i] == "..") { if (k > 0) k--; continue }
              st[++k] = c[i] }
            o = ""; for (i = 1; i <= k; i++) o = o "/" st[i]
            return (o == "" ? "/" : o) }
          # A joined path holding .. (in the word or in the cd target) is
          # marked with ! (=n, _mk_gs_dir_phys) and also resolved folded:
          # after mkdir nope, nope/../link is link, while the unfolded
          # spelling does not resolve while the hook checks.
          function emit(x) {
            if (x ~ /(^|\/)\.\.(\/|$)/) { out("!" x); out(fold(x)) } else out(x) }
          substr($0, 1, 1) == "/" { emit($0); next }
          { for (j = 1; j <= nb; j++) if (b[j] != "") emit(b[j] "/" $0) }')"
        [ $? = 3 ] && return 2
        f="$(_mk_gs_dir_phys "$jd" "$_MK_GS_SDIR_PD" ${_MK_GS_SDIR_UA[@]+"${_MK_GS_SDIR_UA[@]}"})"
        o="$dirs$_MK_GS_NL$f"
        if ! dirs="$(printf '%s\n' "$o" | LC_ALL=C tr '[:upper:]' '[:lower:]')" || ! _mk_gs_trok "$o" "$dirs"; then bnd=1; fi
        # =n (a .. after a directory not on disk) is a reference: it denies,
        # with the config gate's message when that gate also hits. (=u and =x
        # are whole lines of f, tested without a process; a grep that fails
        # is a reference.)
        if _mk_gs_hasline "$f" '=u'; then hit=1
        else
          g=1
          if [ -n "$_MK_GS_SDIR_U" ]; then printf '%s\n' "$dirs" 2>/dev/null | LC_ALL=C grep -qxF -e "$_MK_GS_SDIR_U"; g=$?; fi
          if [ "$g" = 0 ]; then hit=1
          else
            [ "$g" = 1 ] || bnd=1
            if _mk_gs_hasline "$f" '=x' && _mk_gs_makes_link "$view"; then hit=1
            else
              printf '%s\n' "$dirs" 2>/dev/null | LC_ALL=C grep -qxF -e "$_MK_GS_SDIR_P" -e '=p' -e '=n'
              [ $? = 1 ] || bnd=1
            fi
          fi
        fi
      fi
    fi
  fi
  if [ "$hit" = 0 ] && [ "$bnd" = 0 ]; then
    set --
    while IFS= read -r f; do
      [ -n "$f" ] && [ -e "$f" ] && set -- "$@" "$f"
    done <<EOF
$_MK_GS_SET_FILES
EOF
    if [ $# -gt 0 ]; then
      # A word holding .. is also read folded (mkdir nope && cp x
      # nope/../link/settings.json: nope is not on disk while the hook
      # checks, so only the folded spelling reaches the file).
      # (A tr, sort or grep that fails is a reference; the tr last in the
      # group, so the group's status is its own.)
      ew="$({ printf '%s\n' "$words"; printf '%s\n' "$words" | LC_ALL=C tr ',' '\n'; } | LC_ALL=C sort -u | _mk_gs_set_map
        printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
      if _mk_gs_pipe "$ew" '0 0 0' && _mk_gs_trok "$words" "$_MK_GS_PO"; then ew="$_MK_GS_PO"; else bnd=1; fi
      # (.. words are folded only when the mapped list holds a ..: the mapping
      # above can bring one in from HOME, CLAUDE_PROJECT_DIR and the like, so
      # the decision is made on the list itself, not on the text. The first
      # grep must match when a line has a .. component.)
      o="$ew$_MK_GS_NL"
      if [ "$bnd" = 0 ] && [[ $ew == *..* ]]; then
        ok='0 [01] [01] 0'; _mk_gs_has "$ew" "(^|[/$_MK_GS_NL])[.][.]([/$_MK_GS_NL]|\$)" && ok='0 [0] [01] 0'
        g="$(printf '%s\n' "$ew" 2>/dev/null | LC_ALL=C grep -E '(^|/)\.\.(/|$)' 2>/dev/null | LC_ALL=C grep -v '[$`*?[]' 2>/dev/null |
          _mk_gs_fold "$_mk_gs_bases" 2>/dev/null; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
        if _mk_gs_pipe "$g" "$ok"; then [ -z "$_MK_GS_PO" ] || o="$o$_MK_GS_PO$_MK_GS_NL"; else bnd=1; fi
      fi
      if [ "$bnd" = 0 ]; then
        _mk_gs_ef_memo set "$o" "$@"
        rc=$?
        [ "$rc" = 2 ] && return 2
        [ "$rc" = 0 ] && hit=1
      fi
    fi
  fi
  if [ "$hit" = 1 ]; then
    _mk_gs_ro "$orig" && return 1
    return 0
  fi
  if [ "$bnd" = 1 ]; then
    _mk_gs_ro "$orig" && return 1
    return 3
  fi
  return 1
}
# _mk_gs_cfg_hit VIEW -- 0: VIEW references the project config (or
# <root>/.claude) outside the read-only allowlist; 1: it does not; 2: it is
# too large to check (the bounds above). Config references only: removing or
# moving the root or an ancestor is judged by the delete gate (_mk_gs_del_hit).
_MK_GS_CWDL=""; _MK_GS_CWDL_DONE=0
_mk_gs_cfg_hit() {
  local view="$1" lview ltok w a n ref=0 cand=0 hascl=0 hasup=0 up
  local re_a re_b re_c re_d re_f re_o re_g re_u upw="" altlist="" cnt
  local cwdl wl ok
  [ "${#view}" -le "$MK_GS_MAX_CHARS" ] || return 2
  # Counts of the costly word classes (words split as the brace loop splits
  # them, before de-duplication; one awk, and an awk that fails counts as
  # too large).
  # (Without a .., a $, a backtick or a { in the text no count can pass the
  # bound: _mk_gs_feat.)
  _mk_gs_feat "$view"
  cnt=ok
  if [ "$_MK_GS_F_DD$_MK_GS_F_DL$_MK_GS_F_BR" != 000 ]; then
    cnt="$(printf '%s\n' "$view" | LC_ALL=C awk -v m="$MK_GS_MAX_SPECIAL" '
      { gsub(/["\047\\]/, ""); k = split($0, w, /[;|&<>[:space:]]+/)
        for (i = 1; i <= k; i++) {
          if (index(w[i], "..")) u++
          if (w[i] ~ /[$`]/) d++
          if (w[i] ~ /\{[^{}]*(,|\.\.)[^{}]*\}/) b++ } }
      END { print ((u > m || d > m || b > m) ? "big" : "ok") }')"
  fi
  [ "$cnt" = ok ] || return 2
  # One lower-cased copy (ASCII only: LC_ALL=C, so no locale maps I to a
  # dotless i), and the lower-cased cwd for folding lower-cased words. Only
  # the word lists below read it. A tr, sort or grep that fails below is a
  # reference.
  lview=""
  if [ "$_MK_GS_F_LT$_MK_GS_F_CO" != 00 ]; then
    if ! lview="$(printf '%s' "$view" | LC_ALL=C tr '[:upper:]' '[:lower:]')" || ! _mk_gs_trok "$view" "$lview"; then ref=1; fi
  fi
  # _MK_GS_CWD never changes after start-up: lower-cased once per hook run.
  if [ "$_MK_GS_CWDL_DONE" = 0 ]; then
    if _MK_GS_CWDL="$(printf '%s' "$_MK_GS_CWD" | LC_ALL=C tr '[:upper:]' '[:lower:]')" && _mk_gs_trok "$_MK_GS_CWD" "$_MK_GS_CWDL"; then
      _MK_GS_CWDL_DONE=1
    else
      ref=1
    fi
  fi
  cwdl="$_MK_GS_CWDL"
  # A config reference is a WORD (split on quotes, separators and =; a glued
  # short option such as -C.claude counts) that is the directory itself
  # (.claude, or a path ending in /.claude), the config (memokit.json, any
  # case), a name starting .claude/memokit with no further slash (also
  # globs), a glob directly under .claude, a .claude path that climbs with
  # /.., a glob in a dot component (.c*, .*), or a literal path that lands on
  # one of those once its .. components are folded against the cwd.
  # A FULLY LITERAL path below .claude/<sub>/ (a worktree lane) is ordinary.
  re_a='(^|/|^-[[:alnum:]]+)\.claude/?$'
  re_b='(^|/|^-[[:alnum:]]+)memokit\.json$'
  re_c='\.claude/memokit[^/]*$'
  re_d='\.claude.*/\.\.(/|$)'
  re_f='\.claude/[^/]*[*?[][^/]*$'
  re_o='\.claude/[^/]+/'
  re_g='(^|/)\.[^/]*[*?[]'
  re_u='(^|/)\.\.(/|$)'
  # A word holding a brace expansion is NON-LITERAL, like one holding $: each
  # alternative is judged; naming .claude makes a reference, naming memokit
  # denies, a .. component climbs. Alternatives are expanded in the word's
  # own case (they are also tested by device:inode below, p17) and judged
  # lower-cased; the .. ones are folded together after the loop.
  upw=""
  _mk_gs_alts "$view" || ref=1
  altlist="$_MK_GS_ALTLIST"
  if [ -n "$altlist" ]; then
    wl="$(printf '%s' "$altlist" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
    if _mk_gs_pipe "$wl" '0 0 0' && _mk_gs_trok "$altlist" "$_MK_GS_PO"; then wl="$_MK_GS_PO"; else wl=""; ref=1; fi
    while IFS= read -r a; do
      [ -n "$a" ] || continue
      case "$a" in *memokit*) return 0 ;; *.claude*) ref=1 ;; esac
      if [[ "$a" =~ $re_a ]] || [[ "$a" =~ $re_f ]] || [[ "$a" =~ $re_g ]]; then ref=1; fi
      if [[ "$a" =~ $re_u ]]; then
        hasup=1
        [ "$_MK_GS_INCL" = 1 ] && ref=1
        case "$a" in *'$'*|*'`'*) ;; *) upw="$upw$a
" ;; esac
      fi
    done <<EOF
$wl
EOF
  fi
  # The lower-cased view split into words once: the climbing words and the
  # config words below are filters of the same split. Each of their filters
  # needs .claude, memokit.json, a .. or a glob with a dot in the text
  # (_mk_gs_feat LT): without one the word lists are empty and not built.
  ltok=""
  _mk_gs_feat "$view"
  if [ "$_MK_GS_F_LT" != 0 ]; then
    if ! ltok="$(printf '%s' "$lview" | LC_ALL=C tr "\"'\`;|&(){}<>=[:space:]" '\n')" || ! _mk_gs_trok "$lview" "$ltok"; then ref=1; fi
  fi
  # The literal words with a .. component (brace alternatives above and the
  # words of the next loop), folded against the lower-cased cwd at once.
  # (Every .. of ltok stays in a word: the grep then matches.)
  wl=""
  if [ "$_MK_GS_F_LT" != 0 ] && _mk_gs_has "$ltok" '[.][.]'; then
    wl="$(printf '%s' "$ltok" | LC_ALL=C grep -F '..' | LC_ALL=C sort -u; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
    if _mk_gs_pipe "$wl" '0 [0] 0'; then wl="$_MK_GS_PO"; else wl=""; ref=1; fi
  fi
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    [[ "$w" =~ $re_u ]] || continue
    case "$w" in *'$'*|*'`'*) ;; *) upw="$upw$w
" ;; esac
  done <<EOF
$wl
EOF
  if [ -n "$upw" ]; then
    wl="$(printf '%s' "$upw" | _mk_gs_fold "$cwdl" | LC_ALL=C sort -u; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
    if _mk_gs_pipe "$wl" '0 0 0' && _mk_gs_trok "$upw" "$_MK_GS_PO"; then wl="$_MK_GS_PO"; else wl=""; ref=1; fi
    while IFS= read -r n; do
      [ -n "$n" ] || continue
      if [[ "$n" =~ $re_a ]] || [[ "$n" =~ $re_b ]] || [[ "$n" =~ $re_c ]] \
        || [[ "$n" =~ $re_f ]]; then ref=1; break; fi
    done <<EOF
$wl
EOF
  fi
  # Every test below needs .claude, memokit.json, a .. or a dot before a glob
  # character in the word: only such words are read. (A .claude, memokit.json
  # or .. in ltok stays in a word: the grep then matches.)
  wl=""
  if [ "$ref" = 0 ] && [ "$_MK_GS_F_LT" != 0 ]; then
    ok='0 [01] 0'; _mk_gs_has "$ltok" '[.]claude|memokit[.]json|[.][.]' && ok='0 [0] 0'
    wl="$(printf '%s' "$ltok" | LC_ALL=C grep -E '\.claude|memokit\.json|\.\.|\.[^/]*[*?[]' | LC_ALL=C sort -u
      printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
    if _mk_gs_pipe "$wl" "$ok"; then wl="$_MK_GS_PO"; else wl=""; ref=1; fi
  fi
  [ "$ref" = 0 ] && while IFS= read -r w; do
    [ -n "$w" ] || continue
    if [[ "$w" =~ $re_a ]] || [[ "$w" =~ $re_b ]] || [[ "$w" =~ $re_c ]] \
      || [[ "$w" =~ $re_d ]] || [[ "$w" =~ $re_f ]] || [[ "$w" =~ $re_g ]]; then ref=1; break; fi
    up=0
    [[ "$w" =~ $re_u ]] && { up=1; hasup=1; }
    case "$w" in *.claude*) hascl=1 ;; esac
    case "$w" in
      *.claude*|*memokit.json*) [[ "$w" =~ $re_o ]] || cand=1 ;;
    esac
    # Inside a lane (cwd under <root>/.claude) a climb may reach the config.
    [ "$_MK_GS_INCL" = 1 ] && [ "$up" = 1 ] && { ref=1; break; }
  done <<EOF
$wl
EOF
  # A climb split across words: a .claude word and a separate .. word.
  [ "$hascl" = 1 ] && [ "$hasup" = 1 ] && ref=1
  # Coarse words keep expansions whole (quotes dropped, split on whitespace
  # and separators). A .claude word is lane-exempt only when FULLY LITERAL: an
  # expansion, a glob or a .. component makes it a config reference. An
  # expansion in a word that also names .claude or memokit denies (a bare
  # "claude", as in a scratchpad path, does not). An expansion word that
  # climbs with .. and globs is a reference too; in a lane, so is any glob
  # holding an expansion. (Read lower-cased: every test below is on special
  # characters or on lower-case names.)
  if [ "$ref" = 0 ]; then
    _mk_gs_feat "$view"
    # (A $ ` * ? [ ) or .. of lview stays in a word: the grep then matches.)
    wl=""
    if [ "$_MK_GS_F_CO" != 0 ]; then
      ok='0 0 0 [01] 0'; _mk_gs_has "$lview" '[$`*?[)]|[.][.]' && ok='0 0 0 [0] 0'
      wl="$(printf '%s' "$lview" | LC_ALL=C tr -d "\"'\\\\" | LC_ALL=C tr ';|&<>[:space:]' '\n' | LC_ALL=C grep -E '[$`*?[)]|\.\.' | LC_ALL=C sort -u
        printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
      if _mk_gs_pipe "$wl" "$ok"; then wl="$_MK_GS_PO"; else wl=""; ref=1; fi
    fi
    while IFS= read -r w; do
      [ -n "$w" ] || continue
      # A ) before .claude closes a command substitution that held a space.
      case "$w" in *')'*.claude*) ref=1; break ;; *')'*) ;; *.claude*) ref=1; break ;; esac
      case "$w" in *'$'*|*'`'*) ;; *) continue ;; esac
      case "$w" in *memokit*) return 0 ;; esac
      case "$w" in
        *'*'*|*'?'*|*'['*)
          [ "$_MK_GS_INCL" = 1 ] && { ref=1; break; }
          [[ "$w" =~ $re_u ]] && { ref=1; break; } ;;
      esac
    done <<EOF
$wl
EOF
  fi
  # A literal word that IS the config or <root>/.claude by device:inode (a
  # lane symlink or hard link) is a reference; relative words resolve against
  # the cwd and each literal cd/pushd target.
  if [ "$ref" = 0 ]; then
    # cd/pushd targets (_mk_gs_cd_bases).
    _mk_gs_cd_bases "$view" || ref=1
    if [ "$ref" = 0 ]; then
      # (the link checks read $'...' and $PWD/ words as their literal path)
      _mk_gs_linkview "$view" || ref=1
      _mk_gs_bw_get "$_MK_GS_LV" || ref=1
      w="$(printf '%s' "$_MK_GS_LV" 2>/dev/null | LC_ALL=C tr -d "\"'" 2>/dev/null | LC_ALL=C tr "\`;|&(){}<>=[:space:]" '\n' 2>/dev/null |
        LC_ALL=C sort -u 2>/dev/null; printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
      if _mk_gs_pipe "$w" '0 0 0 0' && _mk_gs_trok "$_MK_GS_LV" "$_MK_GS_PO"; then
        # The exact bytes of the list: the sorted words (each line ended), a
        # blank line, the blank words, then the brace alternatives.
        w="$_MK_GS_PO"; [ -z "$w" ] || w="$w$_MK_GS_NL"
        _mk_gs_ef_memo cfg "$w$_MK_GS_NL$_MK_GS_BW$_MK_GS_NL$altlist" "$MK_ROOT/.claude/memokit.json" "$MK_ROOT/.claude"
        case $? in 0) ref=1 ;; 2) return 2 ;; esac
      else
        ref=1
      fi
    fi
  fi
  if [ "$ref" = 0 ]; then
    # A word that names .claude or the config next to an expansion (d=.claude;
    # cd $d) is a reference too. (One regex, no process.)
    # shellcheck disable=SC2016  # regex, not an expansion
    [ "$cand" = 1 ] && _mk_gs_has "$view" '[$`]' && return 0
    return 1
  fi
  # Allowlist: only plain read commands, no redirection, no expansion.
  if _mk_gs_ro "$view"; then return 1; fi
  return 0
}
# _MK_GS_PLUG_AWK -- awk program over lines of paths, testing each against
# the roots (lower-cased spellings, one per line, at or below one, any case;
# folded first: empty and . components dropped, .. pops) of ENVIRON
# MK_GS_ROOTN (never exempt) and MK_GS_ROOTX (exempt when the path, as
# spelled, lies in the project: at or below a spelling of ENVIRON
# MK_GS_PROJ, case-exact; _mk_gs_plug_deny):
# - mode "lex": a relative line is joined to every base of ENVIRON
#   MK_GS_BASES (an absolute one stands alone); exits 4 on a hit (a word
#   holding $, a backtick, a glob, a paren or a brace is never exempt: its
#   target is unknown; nor is one spelling CLAUDE_PLUGIN_ROOT); prints every
#   joined LITERAL path, unfolded, plus its folded form when it holds ..;
#   exits 3 past m of them. Then "=d" and the directory part of each
#   printed path, once per directory.
# - mode "phys": a line PATH<SOH>PHYS (_mk_gs_plug_phys) records PHYS for
#   PATH and is tested; any other line is a path, tested as the PHYS of its
#   directory part joined to its last component (a directory whose PHYS
#   neither lies at or below a root nor holds one is decided once for all
#   its plain names); "=d" lines are skipped. Exits 4 on a hit, 3 on a
#   =big line (too many links to follow) and 4 on a =hit line.
# shellcheck disable=SC2016  # awk program, not an expansion
_MK_GS_PLUG_AWK='
  BEGIN { nb = split(ENVIRON["MK_GS_BASES"], b, "\n"); nn = split(ENVIRON["MK_GS_ROOTN"], rn, "\n")
    nx = split(ENVIRON["MK_GS_ROOTX"], rx, "\n"); np = split(ENVIRON["MK_GS_PROJ"], px, "\n")
    # pre: one regex for "at or below any root" (a dot bracketed); none
    # when a root holds another regex character (then every root is tried).
    for (i = 1; i <= nn + nx; i++) {
      r = (i <= nn ? rn[i] : rx[i - nn]); if (r == "") continue
      if (r ~ /[]\\^$[|()*+?{}]/) { pre = ""; bad = 1; break }
      gsub(/\./, "[.]", r); pre = pre (pre == "" ? "" : "|") r }
    if (bad || pre == "") pre = ""; else pre = "^(" pre ")(/|$)"
    # anc: every spelling a root lies strictly below (its prefixes ending
    # before a slash), for clear().
    for (i = 1; i <= nn + nx; i++) {
      r = (i <= nn ? rn[i] : rx[i - nn])
      for (j = 2; j <= length(r); j++) if (substr(r, j, 1) == "/") anc[substr(r, 1, j - 1)] = 1 } }
  function fold(p,   q, c, i, k, st, o) {
    if (substr(p, 1, 1) == "/" && p !~ /\/\/|\/\.\.?(\/|$)|.\/$/) return p
    q = split(p, c, "/"); k = 0
    for (i = 1; i <= q; i++) {
      if (c[i] == "" || c[i] == ".") continue
      if (c[i] == "..") { if (k > 0) k--; continue }
      st[++k] = c[i] }
    o = ""; for (i = 1; i <= k; i++) o = o "/" st[i]
    return (o == "" ? "/" : o) }
  function at(x, y) { return (x == y || index(x, y "/") == 1) }
  function under(p, strict,   i, j, f, l, ok) {
    f = fold(p); l = tolower(f)
    if (pre != "" && l !~ pre) return 0
    for (i = 1; i <= nn; i++) if (rn[i] != "" && at(l, rn[i])) return 1
    for (i = 1; i <= nx; i++) {
      if (rx[i] == "" || !at(l, rx[i])) continue
      if (strict) return 1
      ok = 0
      for (j = 1; j <= np; j++) if (px[j] != "" && at(f, px[j])) { ok = 1; break }
      if (!ok) return 1 }
    return 0 }
  # dir(p): p without trailing slashes and without its last slash and what
  # follows (p itself when it holds no other slash); "/" for "".
  function dir(p) {
    sub(/\/+$/, "", p)
    if (match(p, /\/[^\/]*$/)) p = substr(p, 1, RSTART - 1)
    return (p == "" ? "/" : p) }
  # clear(P): no root is at or above P, nor below it (P is not /).
  function clear(p,   l, i, r) {
    l = tolower(fold(p)); if (l == "/") return 0
    if (pre != "") return (l !~ pre && !(l in anc))
    for (i = 1; i <= nn + nx; i++) {
      r = (i <= nn ? rn[i] : rx[i - nn])
      if (r != "" && (at(l, r) || index(r, l "/") == 1)) return 0 }
    return 1 }
  function out(x,   d) {
    if (seen[x]++) return; if (++n > m) exit 3; print x
    d = dir(x); if (!(d in dd)) { dd[d]; dl[++nd] = d } }
  function one(p,   s) {
    s = (p ~ /[$`*?[(){}]/)
    if ((index(p, "_") && index(tolower(p), "claude_plugin_root")) || under(p, s)) exit 4
    if (s) return
    out(p); if (p ~ /(^|\/)\.\.(\/|$)/) out(fold(p)) }
  $0 == "" { next }
  mode == "phys" {
    if ($0 == "=big") exit 3
    if ($0 == "=hit") exit 4
    if (substr($0, 1, 2) == "=d") next
    t = index($0, "\001")
    if (t) { ph[substr($0, 1, t - 1)] = substr($0, t + 1); if (under(substr($0, t + 1), 0)) exit 4; next }
    q = $0; sub(/\/+$/, "", q); d = dir(q)
    if (!(d in ph) || ph[d] == d) next
    x = substr(q, length(d) + (d == "/" ? 1 : 2))
    if (x != "" && x != "." && x != "..") { if (!(d in cl)) cl[d] = clear(ph[d]); if (cl[d]) next }
    if (under((ph[d] == "/" ? "" : ph[d]) substr(q, length(d) + (d == "/" ? 0 : 1)), 0)) exit 4
    next }
  substr($0, 1, 1) == "/" { one($0); next }
  { for (j = 1; j <= nb; j++) if (b[j] != "") one(b[j] "/" $0) }
  END { if (mode == "lex") for (i = 1; i <= nd; i++) print "=d" dl[i] }'
# MK_GS_MAX_LINKS -- readlink calls the Bash plugin gate may make for one
# command (file symlinks named in it); past it the command is too large.
MK_GS_MAX_LINKS=64
# _mk_gs_plug_phys LINES -- the lex output: absolute PATHS, then "=d" DIRS,
# one per line. Changes directory and turns globbing off: run it only in a
# subshell. Prints PATH<SOH>PHYS for each of DIRS, and for each of PATHS
# that is a symlink
# (builtin test; a plain directory is its parent joined to its name), whose
# link chain is followed first (readlink, at most 10 hops, a relative target
# against the link's own directory; more hops or an unreadable link: =hit;
# past MK_GS_MAX_LINKS readlink calls: =big): PHYS is the path's longest
# existing directory prefix resolved physically (builtin cd -P: a symlinked
# directory, a .. after a link) joined to the rest of the path. No fork and
# no read per line but the readlink of a symlink.
_mk_gs_plug_phys() {
  local o p r l h b q n=0 lp="" lq="" lu="" IFS="$_MK_GS_NL" LC_ALL=C
  set -f
  # One [[ ]] per plain path: the loop runs over every joined path (10 000
  # and more in a 64 KiB command). A directory that is not a link, next to
  # the last one resolved (same parent spelling, lp), is its parent's PHYS
  # (lq) joined to its name: one test instead of a cd -P per directory.
  for o in $1; do
    if [[ $o == /* && ! -L $o ]]; then
      # lstat fails with EACCES below a directory that cannot be searched, so
      # -L is false there too: a path that does not exist whose nearest
      # existing ancestor is a directory without x cannot be judged (it may
      # be a link into a plugin): a hit.
      # (An existing path needs nothing; nor does a parent that is the
      # directory judged last: it exists and was judged.)
      [[ -e $o || ${o%/*} == "$lu" ]] && continue
      q="${o%/*}"
      while [ -n "$q" ] && [[ ! -e $q ]]; do q="${q%/*}"; done
      if [ -n "$q" ] && [ "$q" != "$lu" ]; then
        [[ -d $q && ! -x $q ]] && { printf '=hit\n'; return 0; }
        lu="$q"
      fi
      continue
    fi
    case "$o" in
      =d/*)
        o="${o#=d}"; p="$o"; b="${o##*/}"
        case "$b" in ''|.|..) ;; *)
          if [ -n "$lp" ] && [ "${o%/*}" = "$lp" ] && [[ -d $o && ! -L $o ]]; then
            printf '%s\001%s/%s\n' "$o" "$lq" "$b"; continue
          fi ;;
        esac ;;
      /*)
        p="$o"; h=0
        while [ -L "$p" ]; do
          h=$((h + 1)); n=$((n + 1))
          [ "$n" -le "$MK_GS_MAX_LINKS" ] || { printf '=big\n'; return 0; }
          { [ "$h" -le 10 ] && l="$(readlink "$p" 2>/dev/null)" && [ -n "$l" ]; } || { printf '=hit\n'; return 0; }
          case "$l" in /*) p="$l" ;; *) p="${p%/*}/$l" ;; esac
        done ;;
      *) continue ;;
    esac
    r=""
    until cd -P -- "$p" 2>/dev/null; do
      r="/${p##*/}$r"; p="${p%/*}"; p="${p:-/}"
    done
    printf '%s\001%s%s\n' "$o" "${PWD%/}" "$r"
    # A directory resolved whole, not a link, with a plain name: its parent
    # spelling resolves to the parent of its PHYS.
    if [ "$p" = "$o" ] && [ -z "$r" ]; then
      case "${o##*/}" in ''|.|..) ;; *) [[ -L $o ]] || { lp="${o%/*}"; lq="${PWD%/*}"; } ;; esac
    fi
  done
}
# _mk_gs_plug_hit VIEW -- 0: VIEW does not only read (_mk_gs_ro) and names a
# path at or below a plugin root (_mk_gs_plug_init) that is not exempt; 1:
# it does not; 2: too large to check (more than MK_GS_MAX_PATHS joined
# literal paths or MK_GS_MAX_LINKS readlink calls). Words are split as
# _mk_gs_set_hit splits them (whole and on commas, brace alternatives
# included) and mapped (_mk_gs_set_map); each is judged joined to the cwd
# and every cd target and folded (_MK_GS_PLUG_AWK lex) and, when literal,
# physically (_mk_gs_plug_phys): its directory part resolved and joined to
# its last component, and the path itself, when it is a symlink, by the
# target of its link chain. A hard link named in a command is not followed
# here; the file tools follow it (_mk_gs_plug_hard).
_MK_GS_PLUG_K=""; _MK_GS_PLUG_RC=1
_mk_gs_plug_hit() {
  local view="$1" ws
  # (plugin roots not known: a tr or sort failed; a hit unless it only reads)
  if ! _mk_gs_plug_init; then _mk_gs_ro "$view" 2>/dev/null && return 1; return 0; fi
  [ "${#_MK_GS_PLUG_DA[@]}" -gt 0 ] || return 1
  _mk_gs_ro "$view" 2>/dev/null && return 1
  # $'...' and $PWD/ words as the link checks read them (an escape inside
  # $'...' could spell anything: a hit).
  _mk_gs_linkview "$view" || return 0
  view="$_MK_GS_LV"
  # A SOH byte is the PATH/PHYS separator of _mk_gs_plug_phys: too large.
  case "$view" in *$'\001'*) return 2 ;; esac
  # Bounds of both are the settings gate's (it runs first on the same view).
  _mk_gs_alts "$view" || :
  _mk_gs_cd_bases "$view" || :
  # Plus the coarse words that keep an expansion whole (split on blanks,
  # separators, redirections and = only), as _mk_gs_set_hit reads them.
  # shellcheck disable=SC2016  # regex, not an expansion
  _mk_gs_bw_get "$view" || return 2
  # (The second list holds only words with a $, a backtick or a parenthesis,
  # none in the text, none in a brace expansion of it. Each one in the text
  # stays in a word, so its grep matches. A failing stage of that list exits
  # the group; the group's last test is the plain split's statuses. Any
  # failure is too large to check.)
  _mk_gs_feat "$view"
  ws="$({ printf '\n%s\n' "$_MK_GS_BW"
    printf '%s' "$_MK_GS_ALTLIST"
    if _mk_gs_has "$view" '[$`()]'; then
      printf '%s' "$view" | LC_ALL=C tr -d "\"'\\\\" | LC_ALL=C tr ';|&<>=[:space:]' '\n' | LC_ALL=C grep -E '[$`()]'
      [ "${PIPESTATUS[*]}" = "0 0 0 0" ] || exit 1
    fi
    printf '%s' "$view" | LC_ALL=C tr -d "\"'\\\\" | LC_ALL=C tr "\`;|&()<>=[:space:]" '\n'
    [ "${PIPESTATUS[*]}" = "0 0 0" ]; } | LC_ALL=C sort -u
    printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
  { _mk_gs_pipe "$ws" '0 0' && _mk_gs_trok "$view" "$_MK_GS_PO"; } || return 2
  ws="$_MK_GS_PO"
  # Memoised on the words and the bases: the flat view of a quoted command
  # (quotes dropped above) has the same ones.
  if [ "$ws$_MK_GS_NL$_mk_gs_bases" != "$_MK_GS_PLUG_K" ]; then
    _MK_GS_PLUG_K="$ws$_MK_GS_NL$_mk_gs_bases"
    _mk_gs_plug_words "$ws" "$_MK_GS_F_CM"; _MK_GS_PLUG_RC=$?
  fi
  return "$_MK_GS_PLUG_RC"
}
# _mk_gs_plug_words WORDS CM -- _mk_gs_plug_hit's test of its words (0, 1, 2);
# CM is 0 when the text holds no comma (nor then do its words).
_mk_gs_plug_words() {
  local js
  # (A word holding a comma makes the grep match; a stage that fails exits
  # the group: a hit, as an awk that fails.)
  js="$({ printf '%s\n' "$1"
      if [ "$2" != 0 ] && _mk_gs_has "$1" ','; then
        printf '%s\n' "$1" | LC_ALL=C grep -F ',' | LC_ALL=C tr ',' '\n'
        [ "${PIPESTATUS[*]}" = "0 0 0" ] || exit 1
      fi; } 2>/dev/null |
    _mk_gs_set_map 2>/dev/null | MK_GS_BASES="$_mk_gs_bases" MK_GS_ROOTN="$_MK_GS_PLUG_LCN" MK_GS_ROOTX="$_MK_GS_PLUG_LCX" \
    MK_GS_PROJ="$_MK_GS_PLUG_PX" LC_ALL=C awk -v mode=lex -v m="$MK_GS_MAX_PATHS" "$_MK_GS_PLUG_AWK"
    printf 'MKPIPERC%s\n' "${PIPESTATUS[*]}")"
  if ! _mk_gs_pipe "$js" '0 0 0'; then
    case "$_MK_GS_PS" in *" 3") return 2 ;; esac
    return 0
  fi
  js="$_MK_GS_PO"
  [ -n "$js" ] || return 1
  { _mk_gs_plug_phys "$js"; printf '%s\n' "$js"; } 2>/dev/null |
    MK_GS_ROOTN="$_MK_GS_PLUG_LCN" MK_GS_ROOTX="$_MK_GS_PLUG_LCX" MK_GS_PROJ="$_MK_GS_PLUG_PX" LC_ALL=C \
    awk -v mode=phys "$_MK_GS_PLUG_AWK"
  case $? in 0) return 1 ;; 3) return 2 ;; *) return 0 ;; esac
}
# --- DEL-GATE BEGIN ---------------------------------------------------------
# The coarse delete/move gate (0.8.5; spec "The rule"). _mk_gs_del_hit VIEW:
# a view that holds a delete/move trigger word (rm mv rsync rmdir unlink
# shred, each also with a leading g as GNU coreutils name it; find or gfind
# only with the word -delete) passes only when EVERY word of it is
# provably harmless. No word has a role: the rule never asks which word is the
# command, a source or a destination. Every view, trigger or not, is also
# judged by the literal command word rule (0.8.7, NAME: a word in command
# position whose name is built at run time). Returns 1 (no trigger and a
# literal command word, or all words harmless), 0 (a word is not harmless:
# _MK_GS_DEL_WHY is EXPANSION OUTSIDE BARE CWD PIPE or NAME, _MK_GS_DEL_WORD
# the word) or 2 (could not judge: deny). One awk per judged view, run only
# when the bash prefilter sees a trigger substring or a byte a non-literal
# word needs, so any other command spends no process. Every match is
# byte-wise (LC_ALL=C). The scratchpad is looked up lazily, only when the
# first pass finds a word that its trees could excuse.
# shellcheck disable=SC2016  # an awk program
_MK_GS_DEL_AWK='
# One word, as one piece (judge splits a colon word and calls this per piece).
function judgeone(w,   t, a, n, c, i, p, k, k2, first, gd, lc, pre, cc, d, n2, isV) {
  # A comment marker (a # at a shell word start, marked on the raw line) is
  # not a glob; any other # is.
  if (substr(w, 1, 1) == "\002") w = "_" substr(w, 2)
  # A word-start = (marked on the raw line as \004) is zsh =cmd: it expands
  # to the full path of the command.
  if (index(w, "\004") > 0) return "EXPANSION"
  # The exact words $? and $# always expand to at least one digit, never to a
  # path. They end in a character after which a glued ( is caught by the
  # glued-parenthesis mark; that is why $$ is not exempt ($$( hides a command
  # substitution or a zsh glob qualifier) and neither is $! (empty with no job).
  if (w == "$?" || w == "$#") return ""
  if (w ~ /[$`]/) return "EXPANSION"
  if (substr(w, 1, 1) == "~") return "EXPANSION"
  t = w; gsub(/[{][}]/, "", t)
  if (t ~ /[{}]/) return "EXPANSION"
  if (("/" w "/") ~ /\/\.\.\//) return "OUTSIDE"
  # An option with its value glued on (-C.. -C/ -D..) names a directory.
  if (substr(w, 1, 1) == "-" && (index(w, "/") > 0 || index(w, "..") > 0)) return "OUTSIDE"
  a = (substr(w, 1, 1) == "/")
  # A URL (s3://b, http://h) and a word that starts with a letter and a colon
  # (C:, C:x, c:/x: a drive) are never a path of this tree. A relative word
  # with a colon is outside at once only when the view holds a remote tool
  # (host:path) or the word begins with a colon (a git pathspec; the lone : is
  # the shell no-op). Any other (HEAD:src/a, tcp:3911, test:unit) goes on, and
  # judge then judges each piece around the colons.
  if (w ~ /^[A-Za-z][A-Za-z0-9+.-]*:\/\// || w ~ /^[A-Za-z]:/) return "OUTSIDE"
  if (!a && w != ":" && index(w, ":") > 0 && (remote || substr(w, 1, 1) == ":")) return "OUTSIDE"
  n = split(w, c, "/"); p = ""; k = 0; gd = 0
  for (i = 1; i <= n; i++) {
    if (c[i] == "" || c[i] == ".") continue
    k++; if (k == 1) first = c[i]
    cc[k] = c[i]
    p = p "/" c[i]
    # A glob in a dot component can match .. or .claude.
    if (substr(c[i], 1, 1) == "." && gpos(c[i]) > 0) gd = 1
  }
  if (gd) return "BARE"
  if (a) {
    if (k == 0) return "OUTSIDE"
    if (p == "/dev/null" || p == "/dev/stdout" || p == "/dev/stderr") return ""
    # Below the root: the first component after it, as a relative word.
    for (i = 1; i <= nR; i++) if (index(p, R[i] "/") == 1) {
      n2 = split(substr(p, length(R[i]) + 2), d, "/")
      if (n2 == 3 && d[1] == ".claude" && d[2] == "worktrees" && gpos(w) == 0) return "OUTSIDE"
      return below(d, n2, w)
    }
    # A root, or an ancestor of one (a project that lies inside the
    # scratchpad or a temp tree), is never harmless.
    for (i = 1; i <= nR; i++) if (under(R[i], p)) return "OUTSIDE"
    # The session scratchpad and everything below it (0.8.6: the scratchpad
    # itself too, `rm -rf <sp>/x; ls <sp>`).
    for (i = 1; i <= nS; i++) if (under(p, S[i])) return ""
    # Below a temp tree only. First a Claude tree (another session or a
    # TMPDIR-based one): a component that starts with claude- or that holds a
    # glob whose literal prefix can start it, at any depth, is OUTSIDE. This
    # comes before the top-level glob test, so a scratchpad word that is not
    # yet known is OUTSIDE (the lookup then decides) and never BARE.
    for (i = 1; i <= nT; i++) if (index(p, T[i] "/") == 1) {
      n = split(substr(p, length(T[i]) + 2), c, "/")
      for (k = 1; k <= n; k++) {
        lc = tolower(c[k])
        if (index(lc, "claude-") == 1) return "OUTSIDE"
        k2 = gpos(lc)
        if (k2 > 0) {
          pre = substr(lc, 1, k2 - 1)
          if (pre == "" || substr("claude-", 1, length(pre)) == pre) return "OUTSIDE"
        }
      }
      isV = (T[i] ~ /\/var\/folders$/)
      gd = isV ? 4 : 1
      for (k = 1; k <= n && k <= gd; k++) if (gpos(c[k]) > 0) return "BARE"
      # Under /var/folders (either spelling) a literal word needs at least
      # four components (xx/hash/T/name): fewer is an ancestor of a Claude tree.
      if (isV && n < 4) return "OUTSIDE"
      usedT = 1
      return ""
    }
    return "OUTSIDE"
  }
  if (k == 0) return "BARE"
  # The lane root (three literal components): outside, as the project root.
  if (k == 3 && cc[1] == ".claude" && cc[2] == "worktrees" && gpos(w) == 0) return "OUTSIDE"
  if (cl) {
    # Only when the view holds an absolute word that is harmless through a
    # temp tree (usedT, switched on in END): a relative word is judged by the
    # Claude-tree tests too.
    for (i = 1; i <= k; i++) {
      lc = tolower(cc[i])
      if (index(lc, "claude-") == 1) return "OUTSIDE"
      k2 = gpos(lc)
      if (k2 > 0) {
        pre = substr(lc, 1, k2 - 1)
        if (pre == "" || substr("claude-", 1, length(pre)) == pre) return "OUTSIDE"
      }
    }
  }
  return below(cc, k, w)
}
# One word: the whole word first, then every non-empty piece around its
# colons (a colon word can be a list or a mapping of real paths: CDPATH=a:b,
# docker -v ..:/w). Each piece is judged as a standalone word; a piece holds no
# colon, so judgeone never recurses.
function judge(w,   r, pn, pi, pc) {
  r = judgeone(w)
  if (r != "" || w == ":" || index(w, ":") == 0) return r
  pn = split(w, pc, ":")
  for (pi = 1; pi <= pn; pi++) {
    if (pc[pi] == "") continue
    r = judgeone(pc[pi])
    if (r != "") return r
  }
  return ""
}
# The first component below a root (or of a relative word): .claude or a glob
# that can match it is BARE, except a lane path: the literal components
# .claude, worktrees, a lane name and at least one more, with no glob
# character anywhere in the word. The component after the lane name is then
# judged by the same rule; the lane root itself (three components) is not
# harmless.
function below(d, n, w) {
  if (n < 1) return ""
  if (!gm(tolower(d[1]), ".claude")) return ""
  if (d[1] == ".claude" && d[2] == "worktrees" && n >= 4 && gpos(w) == 0) {
    if (gm(tolower(d[4]), ".claude")) return "BARE"
    return ""
  }
  return "BARE"
}
# The position of the first glob character (* ? [ ^ # ~) of s, 0 if none; plain
# index() tests, so every awk reads the set the same way.
function gpos(s,   m, x) {
  m = 0
  x = index(s, "*"); if (x > 0 && (m == 0 || x < m)) m = x
  x = index(s, "?"); if (x > 0 && (m == 0 || x < m)) m = x
  x = index(s, "["); if (x > 0 && (m == 0 || x < m)) m = x
  x = index(s, "^"); if (x > 0 && (m == 0 || x < m)) m = x
  x = index(s, "#"); if (x > 0 && (m == 0 || x < m)) m = x
  x = index(s, "~"); if (x > 0 && (m == 0 || x < m)) m = x
  return m
}
function under(p, d) { return (p == d || index(p, d "/") == 1) }
# Word j ends a simple command: a separator (not a redirection, not a line
# that a backslash continues), a comment or the end of the words. A
# redirection does not end one: in a set-family or find command it fails
# closed, as the gate does not re-parse it (a zsh fd number is one digit, so
# 12>f is the word 12 and >f; an option word can follow a target: setopt >f -T).
function stop(j) { return (j > nw || (W[j] == MK && !CT[j] && !RD[j]) || substr(W[j], 1, 1) == "\002") }
# Word j is a separator word: not a redirection, not a continued line end.
function msep(j) { return (W[j] == MK && !CT[j] && !RD[j]) }
function clean(s,   t) {
  t = s
  while (index(t, "//") > 0) gsub(/\/\/+/, "/", t)
  while (length(t) > 1 && substr(t, length(t), 1) == "/") t = substr(t, 1, length(t) - 1)
  return t
}
function load(env, arr,   n, v, i, m, c) {
  n = split(ENVIRON[env], v, "\n"); m = 0
  for (i = 1; i <= n; i++) { c = clean(v[i]); if (c != "" && c != "/") arr[++m] = c }
  return m
}
# A glob (* and ? only) against a name; a [ class (a [ with a ] after it)
# cannot be judged here and counts as a match (fail closed). A lone [ or ] is
# a literal, as in `[ -d x ]`.
function gm(p, s,   pi, si, np, ns, star, ss, pc, b) {
  if (index(p, "^") > 0 || index(p, "#") > 0 || index(p, "~") > 0) return 1
  b = index(p, "[")
  if (b > 0 && index(substr(p, b + 1), "]") > 0) return 1
  np = length(p); ns = length(s); pi = 1; si = 1; star = 0; ss = 0
  while (si <= ns) {
    pc = substr(p, pi, 1)
    if (pi <= np && pc == "*") { star = pi; ss = si; pi++ }
    else if (pi <= np && (pc == "?" || pc == substr(s, si, 1))) { pi++; si++ }
    else if (star) { pi = star + 1; ss++; si = ss }
    else return 0
  }
  while (pi <= np && substr(p, pi, 1) == "*") pi++
  return pi > np
}
# The literal command word rule (0.8.7 Task 10c). A word in command position
# whose name is built at run time is denied (NAME), with or without a
# trigger: the gate cannot know what it runs. Read on V (the per-line copy).
# nonlit W S: S (W without the marks of quotes, backslashes and
# continuations) holds $ or a backquote (\022), * ? or [ (W not the word [
# or [[), a ( glued to the byte before it (\007), a brace pair with , or ..
# inside (either half of one split at a quoted blank), a { at its start (zsh
# {cmd is a group), a word-start = (\004), begins with = or holds ~ ^ or a
# # after its first byte (zsh EXTENDED_GLOB, which the user shell may set).
function nonlit(w, s) {
  if (s ~ /[$\004\007\022~^]/) return 1
  if (w == "[" || w == "[[") return 0
  if (s ~ /[*?[]/ || s ~ /.#/) return 1
  if (s ~ /[{].*(,|[.][.])/ || s ~ /(,|[.][.]).*[}]/) return 1
  if (substr(s, 1, 1) == "{" && length(s) > 1 && substr(s, 2, 1) != "}") return 1
  return (substr(s, 1, 1) == "=")
}
# lx W: read W on from the quote state LS (0 none, 1 quote, 2 ", 3 $quote,
# where a backslash escapes) and the ${ depth LD. LE: W ends in a backslash
# (it escapes the blank after it). LNEST: W ends in $( (a substitution that
# V goes on with after its next separator; ND counts the open ones). LA: the
# reading is not sure (a backquote inside " ${ or $(, or a $[).
function lx(w,   n, i, c) {
  LE = 0; LNEST = 0
  if (!LS && !LD && w !~ /[\016\017\020$]/) return
  n = length(w)
  for (i = 1; i <= n; i++) {
    c = substr(w, i, 1)
    if (LS == 1) { if (c == "\017") LS = 0; continue }
    if (c == "\022" || c == "\023") { if (LS || LD || ND) LA = 1; continue }
    if (c == "\007" || c == "\021") continue
    if (LS == 3) { if (c == "\020") { if (++i > n) LE = 1 } else if (c == "\017") LS = 0; continue }
    if (c == "\020") { if (++i > n) LE = 1; continue }
    if (c == "$") {
      c = substr(w, i + 1, 1)
      if (c == "[") LA = 1
      else if (c == "\007") { LNEST = 1; i++ }
      else if (c == "{") { LD++; i++ }
      else if (!LS && c == "\017") { LS = 3; i++ }
      else if (!LS && c == "\016") { LS = 2; i++ }
      continue
    }
    if (c == "}" && LD > 0) { LD--; continue }
    if (LS == 2) { if (c == "\016") LS = 0; continue }
    if (c == "\016") LS = 2
    else if (c == "\017") LS = 1
  }
}
# opn W: W starts a word in the normal state; a quote, ${ or escape still
# open at its end means the word goes on past a blank or separator of V
# (NSP: it is read on until it closes), an unsure reading taints (NT).
function opn(w) {
  LS = 0; LD = 0; LA = 0; ND = 0; lx(w)
  if (LA) NT = 1; else if (LS || LD || LE) NSP = 1
}
# nmscan: the index in V of the first non-literal word in command position,
# 0 if none. Command positions, over-approximated: the first word of the
# view, after a separator, a newline, a { } or ]] (zsh: if [[ x ]] cmd),
# a keyword or precommand (KW) or a run of assignments; after a redirection
# the word after its target (a target names a file, never a command: it is
# not judged); in the simple command of a wrapper (WR,
# or after -exec -execdir -ok -okdir) every later word. The command word is
# found (the rest are arguments) only when it is none of those, and is not
# a redirection target or a continuation (\021 \023). A ( opened among the
# arguments of a found command (echo $(date) $X) gives them back at its ),
# unless a separator came between (a ( in a string; case a) cmd); the name
# after for select foreach and the word after case give nothing back (zsh
# runs cmd in for i (a) cmd, case a in (a) cmd). A word read in the
# search for it (an assignment, a target or the command word) that is still
# open at its end (A="x;y z" cmd: the split of V cuts it) is read on, every
# part in command position (those of a $( inside it too), until it closes;
# after an unsure reading (NT: also a heredoc, case or esac inside such a
# $(, or a ) that closes nothing) or a raw mark byte in the view, no word is
# found again.
function nmscan(   i, w, s, b, f, gen, cpn, tg, istg, cp, fk, sp, sb, r, SF, SG) {
  f = 0; gen = 0; cpn = 0; tg = 0; NT = NMRAW; NSP = 0; fk = 0; sp = 0; sb = 0
  for (i = 1; i <= nv2; i++) {
    w = V[i]
    if (NSP) {
      if (w == MK) {
        if (VR[i]) { if (VH[i] && ND) LA = 1 }
        else if (VO[i] == 1) { if (LNEST) { ND++; NQ[ND] = LS; NL[ND] = LD; NK[ND] = 1; LS = 0; LD = 0 } else if (!LS) { ND++; NK[ND] = 0 } }
        else if (VO[i] == 2 && !LS) { if (!ND) LA = 1; else { if (NK[ND]) { LS = NQ[ND]; LD = NL[ND] }; ND-- } }
        LNEST = 0
        if (LA) { NSP = 0; NT = 1 }
        continue
      }
      s = w; gsub(/[\006\016\017\020\021\023]/, "", s)
      if (nonlit(w, s)) return i
      if (ND && tolower(s) ~ /^(case|esac)$/) LA = 1
      lx(w)
      if (LA) { NSP = 0; NT = 1 }
      else if (!LS && !LD && !LE && !ND && !LNEST) { NSP = 0; f = 0; gen = 0; cpn = 0; tg = 0 }
      continue
    }
    if (w == MK) {
      if (VR[i]) { cpn = 2; tg = 1; continue }
      r = 0
      if (VO[i] == 1) { sp++; SF[sp] = (f == 1 && !NT); SG[sp] = gen }
      else if (VO[i] == 2) { if (sp > sb) { r = SF[sp]; b = SG[sp] }; if (sp > 0) sp--; if (sb > sp) sb = sp }
      else sb = sp
      f = r; gen = r ? b : 0; cpn = 0; tg = 0; fk = 0; continue
    }
    cp = (!f || gen || cpn > 0)
    if (cpn > 0) cpn--
    istg = tg; tg = 0
    s = w; gsub(/[\006\016\017\020\021\023]/, "", s)
    if (!f && !istg && w ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?[+]?=/) {
      # An entry of an alias, function or command table is a command: its
      # value is judged.
      if (tolower(w) ~ /^(dis_)?(aliases|galiases|saliases|functions)[[+=]|^(bash_aliases|bash_cmds|commands)[[+=]/) {
        b = substr(s, index(s, "=") + 1); if (nonlit("", b)) return i
      }
      opn(w); continue
    }
    if (cp && !istg && nonlit(w, s)) return i
    b = tolower(s)
    if (b == "{" || b == "}" || b == "]]") { f = 0; continue }
    if (b ~ /^-(exec|execdir|ok|okdir)$/) gen = 1
    if (istg) { opn(w); continue }
    if (f) continue
    opn(w)
    if (b in KW) { fk = (b ~ /^(for|select|foreach|case)$/); continue }
    sub(/^.*\//, "", b)
    if (b in WR) { f = 1; gen = 1; continue }
    if (!NT && !NSP && substr(w, 1, 1) != "\021" && substr(w, 1, 1) != "\023") { f = fk ? 2 : 1; fk = 0 }
  }
  return 0
}
# nmfb: the reading of the fallback for the rules of fix round 4 (0.8.7 Task
# 10c; zsh judges them on the main path), quote-blind, per simple command of
# V: the index of a command that changes the lexing (FB6, as the first word,
# after a precommand or a wrapper (wch) or after a -c option; set with a
# flag off e u x v f a t, or an -o name off the short list), print -P, an
# assignment to a prompt variable or options, {} glued to other bytes or
# right after -exec -execdir -ok -okdir, source or . of a stdin path, a shell
# with -s, a shell with no later word that is no option (no script, no -c)
# and no heredoc, or an xargs, parallel or -exec whose words after it are
# only options, numbers, assignments and wrappers (with a wrapper; parallel
# and -exec: always);
# fix round 5: a tmux command (tmx) with a global option off the table
# (-C, -f other than /dev/null), a subcommand off the table (TXK), a word
# with #(, a send-keys option off -l -R -c -t, a send-keys key that edits
# or moves, two text words of send-keys in a row (tlit; a word starts an
# argument when the quote marks before it are even: quote-blind), a later
# word of the subcommand that is not literal; a ; that is escaped or
# quoted keeps the tmux state (the next subcommand); screen -X or -Q;
# fix round 6: in a chain of data up to its command word, a word that holds
# {} or the replace string of xargs (-I -i -J --replace; its value options
# take the next word; rsx); a lone \; or + after -exec, or ::: after
# parallel, with no command word; a word that starts with {} or a replace
# string inside the code of a shell or eval run by such a chain (dsh: the
# quote marks before the word are odd, or the word opens a quote), or in
# the command words of parallel; {} as a first word or opening a quote;
# parallel options off its table; sudo -s -i --shell --login and doas -s
# (sush) and a shell with no script, unless a heredoc or here-string is its
# one redirection and no pipe feeds it (pip, nrd); a shell option off the
# short list (sho); a shell or source with a stdin path; the alias,
# function and command tables (a subscript, an assignment, ${...=...}, an
# argument of typeset and its kin, read, print -v); hash -p or name=value;
# send-keys text with ! ^ # or the words r fc history;
# 0 if none. (The state of fix round 6 is global, set here: an awk function
# takes at most 50 parameters.)
function nmfb(   i, w, s, b, x, pb, tgt, n1, ins, so, dcs, wrs, cmd, shw, shs, hd, li, tmx, tsk, tsa, tv, tf, tlit, qd, qs, bnd, kt, scr, s2, k, c, o) {
  n1 = 1; ins = 0; so = 0; dcs = 0; wrs = 0; cmd = 0; shw = 0; shs = 0; hd = 0; pb = ""; tgt = 0; li = 0
  tmx = 0; tsk = 0; tsa = 0; tv = 0; tf = 0; tlit = 0; qd = 0; qs = 0; scr = 0
  wch = 0; pip = 0; nrd = 0; sud = 0; sush = 0; sva = 0; xa = 0; xv = 0; xvr = 0; rsx = ""; dfx = 0; dpx = 0
  sho = 0; sov = 0; dsh = 0; drs = ""; dqd = 0; dqs = 0; vnc = 0; prv = 0; hsh = 0; fsn = 0; fsb = 0; trf = 0; dcp = 0; dwr = 0
  for (i = 1; i <= nv2 + 1; i++) {
    w = (i <= nv2) ? V[i] : MK
    if (w == MK) {
      if (i <= nv2 && VR[i]) { tgt = 1; if (VH[i] || V0[i]) nrd++; if (VH[i]) hd = 1; continue }
      if (trf) return trf
      if (dcs && !cmd && (wrs || dcs == 2)) return li
      # A heredoc or here-string is the input of a shell only when it is the
      # one redirection of its command that touches fd 0 and no pipe feeds
      # it.
      if (((shw && !shs && !(fsn && !fsb)) || sush) && !(hd && nrd == 1 && !pip)) return li
      kt = (tmx && i <= nv2 && !VO[i] && (V[i - 1] ~ /[\016\017\020]$/ || (i < nv2 && V[i + 1] ~ /^[\016\017]/)))
      # The code of a shell run by a chain of data goes on past a separator
      # inside its quotes.
      if (dsh && dqd % 2 == 0 && dqs % 2 == 0) dsh = 0
      dcp = 1; dwr = 0
      pip = (i <= nv2 && VP[i]) ? 1 : ((i <= nv2 && VO[i] == 1) ? pip : 0)
      n1 = 1; ins = 0; so = 0; dcs = 0; wrs = 0; cmd = 0; shw = 0; shs = 0; hd = 0; pb = ""; tgt = 0
      tsk = 0; tsa = 0; tv = 0; tf = 0; tlit = 0; scr = 0
      wch = 0; nrd = 0; sud = 0; sush = 0; sva = 0; xa = 0; xv = 0; xvr = 0; rsx = ""; dfx = 0; dpx = 0
      sho = 0; sov = 0; vnc = 0; prv = 0; hsh = 0; fsn = 0; fsb = 0
      if (kt) { tmx = 2; n1 = 0 } else { tmx = 0; qd = 0; qs = 0 }
      continue
    }
    if (tgt) { tgt = 0; continue }
    s = w; gsub(/[\006\016\017\020\021\022\023]/, "", s); gsub(/\007/, "(", s); gsub(/\004/, "=", s)
    b = tolower(s); sub(/^.*\//, "", b)
    if (dsh) {
      # Only at a command position of the code (round 6d): its start (a
      # word that opens a quote), after a separator, a keyword, or after a
      # wrapper word in the same simple command (dcp, dwr).
      if (dqd % 2 == 0 && dqs % 2 == 0 && w ~ /^[\016\017]/) dcp = 1
      inc = (dqd % 2 || dqs % 2 || w ~ /^[\016\017]/ || dsh == 2)
      x = w; dqd += gsub(/\016/, "", x); dqs += gsub(/\017/, "", x)
      x = w; sub(/^[\016\017\020]+/, "", x)
      if (inc && (dcp || dwr) && (substr(x, 1, 2) == "{}" || (drs != "" && index(x, drs) == 1))) return i
      if (inc) { if (b in WR) dwr = 1; dcp = (b in KW) || (b in WR) }
      if (dsh == 2 && s ~ /^::::?\+?$/) dsh = 0
    }
    if (s == "{}" && (n1 || (w ~ /^[\016\017]/ && w !~ /[\016\017]$/))) return i
    if ((b in FB6) && (n1 || (pb in WR) || (pb in KW) || wch || pb ~ /^-[a-z]*c[a-z]*$/)) return i
    if ((n1 || (pb in KW) || (pb in WR)) && b == "set") ins = 1
    else if (ins) {
      if (so) { so = 0; x = tolower(s); gsub(/_/, "", x); if (!(x in OKO) && !(substr(x, 1, 2) == "no" && (substr(x, 3) in OKO))) return i }
      else if (s == "--") ins = 0
      else if (s ~ /^[-+][euxvfat]*o$/) so = 1
      else if (s !~ /^[-+][euxvfat]+$/) return i
    }
    if (pb == "print" && s ~ /^-[A-Za-z]*P/) return i
    if (s ~ /^(PS[0-4]|PROMPT[2-4]?|RPROMPT2?|RPS[12]|SPROMPT|PROMPT_COMMAND|PROMPT_EOL_MARK|options)(\[[^]]*\])?[+]?=/) return i
    # The alias, function and command tables (a plain functions[n]=body is
    # judged as an assignment by nmscan).
    x = tolower(s)
    if (x ~ /(^|[^a-z0-9_.\/])((dis_)?(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands)\[/ && x !~ /^functions\[[^]]*\]\+?=/) return i
    if (x ~ /\$\{[^}]*((dis_)?(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands)(\[[^]]*\])?:?:?=/) return i
    if (x ~ /^((dis_)?(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands)\+?=/) return i
    if (vnc && x ~ /^((dis_)?(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands)(\[|=|\+|$)/) return i
    if (prv && s ~ /^-[A-Za-z]*v/) vnc = 1
    if (hsh && (s ~ /^-[A-Za-z]*p/ || s ~ /^[^-][^=]*=/)) return i
    if (n1 || (pb in KW) || (pb in WR)) {
      if (b ~ /^(typeset|declare|local|export|readonly|integer|float|read|vared|getopts|zparseopts)$/) vnc = 1
      else if (b == "print" || b == "printf") prv = 1
      else if (b == "hash") hsh = 1
    }
    if (s == "{}" && pb ~ /^-(exec|execdir|ok|okdir)$/) return i
    if (s ~ /[{][}]/ && s != "{}" && s !~ /^-/) return i
    # A shell script or sourced file that is its stdin.
    if (((shw && !shs) || pb == "source" || pb == ".") && s ~ /^(\/dev\/stdin|\/dev\/fd\/[0-9]+|\/proc\/[^\/]+\/fd\/[0-9]+|-)$/) return i
    # A shell option off the short list. (-n with option words of n v x
    # only, and -o names of the list, runs nothing: fsn, fsb.)
    if (sho) {
      if (s ~ /^[-+]/ && !sov) { if (s ~ /^-[nvx]*n[nvx]*$/) fsn = 1; else if (s !~ /^-[nvx]+$/ && s !~ /^[-+][nvx]*o$/) fsb = 1 }
      if (sov) { sov = 0; x = tolower(s); gsub(/_/, "", x); if (!(x in OKO) && !(substr(x, 1, 2) == "no" && (substr(x, 3) in OKO))) return i }
      else if (s ~ /^--./) {
        o = substr(s, 3); sub(/=.*/, "", o); x = tolower(o); gsub(/_/, "", x)
        if (o !~ /^(norc|noprofile|login|noediting|verbose|version|help|rcfile|init-file)$/ && !(x in OKO) && !(substr(x, 1, 2) == "no" && (substr(x, 3) in OKO))) return i
      }
      else if (s ~ /^[-+][A-Za-z]*[oO]$/) sov = 1
      else if (s ~ /^[-+][A-Za-z]*[oO]./) return i
      else if (s !~ /^[-+]/) sho = 0
    }
    if (shw && s ~ /^-[A-Za-z]*s/) return i
    if (shw && (s !~ /^[-+]/ || s ~ /^-[A-Za-z]*c/)) shs = 1
    if (b in FBS) { shw = 1; shs = 0; li = i; sho = (b != "su" && b != "runuser"); sov = 0; if (dcs) { dsh = 1; drs = rsx; dqd = 0; dqs = 0; dcp = 0; dwr = 0 } }
    # sudo -s -i --shell --login, doas -s: a shell that reads its stdin (up
    # to the command word; a value of sudo is no command word).
    if (sud) {
      if (sva) sva = 0
      else if (s ~ /^--./) {
        o = substr(s, 3)
        if (sud == 1 && (index("shell", o) == 1 || index("login", o) == 1)) { sush = 1; li = i }
        # A long value option of sudo (any prefix) takes the next word (6b S3).
        else if (sud == 1 && index(o, "=") == 0 && suv(o)) sva = 1
      }
      else if (s ~ /^-./) {
        if ((sud == 1 && s ~ /^-[A-Za-z]*[si]/) || (sud == 2 && s ~ /^-[A-Za-z]*s/)) { sush = 1; li = i }
        if ((sud == 1 && s ~ /^-[A-Za-z]*[uUgChpTDrRt]$/) || (sud == 2 && s ~ /^-[A-Za-z]*[uC]$/)) sva = 1
      }
      else sud = 0
    }
    else if ((b == "sudo" || b == "doas") && (n1 || (pb in WR) || (pb in KW))) sud = (b == "sudo") ? 1 : 2
    if (xv) { xv = 0; if (xvr) rsx = s; xvr = 0 }
    else if (b ~ /^g?xargs$/ || b == "parallel") {
      dcs = (b == "parallel") ? 2 : 1; dpx = (b == "parallel"); xa = !dpx; dfx = 0; wrs = 0; cmd = 0; li = i; rsx = ""
      if (dpx) { dsh = 2; drs = "{"; dqd = 0; dqs = 0; dcp = 1; dwr = 0 }
    }
    else if (b ~ /^-(exec|execdir|ok|okdir)$/) { dcs = 2; dfx = 1; xa = 0; dpx = 0; wrs = 0; cmd = 0; li = i; rsx = "" }
    else if (dcs && !cmd) {
      if (xa && s ~ /^-./) {
        if (s ~ /^--./) {
          o = substr(s, 3); x = ""
          if (index(o, "=") > 0) { x = substr(o, index(o, "=") + 1); o = substr(o, 1, index(o, "=") - 1) }
          if (o != "" && index("replace", o) == 1) rsx = (index(s, "=") > 0) ? x : "{}"
          else if (index(s, "=") == 0 && xlv(o)) xv = 1
        }
        else for (k = 2; k <= length(s); k++) {
          c = substr(s, k, 1)
          if (c == "i") { rsx = (k < length(s)) ? substr(s, k + 1) : "{}"; break }
          if (index("EIJLnPRSsad", c) > 0) {
            if (k == length(s)) { xv = 1; xvr = (c == "I" || c == "J") }
            else if (c == "I" || c == "J") rsx = substr(s, k + 1)
            break
          }
        }
      }
      else if (dpx && s ~ /^-./) {
        if (s ~ /^--./) {
          o = substr(s, 3); sub(/=.*/, "", o)
          if (o == "version" || o == "help") cmd = 1
          else if (o ~ /^(jobs|halt|arg-file|delimiter|sshlogin|max-args|max-replace-args)$/) { if (index(s, "=") == 0) xv = 1 }
          else if (o !~ /^(keep-order|tag|line-buffer|dry-run|null|ungroup|group|verbose|bar|eta|progress)$/) return i
        }
        else for (k = 2; k <= length(s); k++) {
          c = substr(s, k, 1)
          if (index("jNnadS", c) > 0) { if (k == length(s)) xv = 1; break }
          if (index("kq0vu", c) == 0) return i
        }
      }
      else if (dpx && s ~ /^::::?\+?$/) return li
      else if (dfx && (s == "" || s == "+")) return li
      else if (s ~ /[{][}]/ || (rsx != "" && index(s, rsx) > 0)) return i
      else if (b in WR) { wrs = 1; li = i; if (b == "eval") { dsh = 1; drs = rsx; dqd = 0; dqs = 0; dcp = 1; dwr = 0 } }
      else if (s !~ /^[-+]/ && s !~ /^[0-9]+$/ && s !~ /^[A-Za-z_][A-Za-z0-9_]*=/) cmd = 1
    }
    if (scr && s ~ /^-[A-Za-z]*[XQ]/) return i
    if (b == "screen" && (n1 || (pb in WR))) scr = 1
    if (tmx) {
      bnd = (qd % 2 == 0 && qs % 2 == 0)
      x = w; qd += gsub(/\016/, "", x); qs += gsub(/\017/, "", x)
      s2 = w; gsub(/[\006\016\017\020\021\023]/, "", s2)
      if (s ~ /#\(/) return i
      if (tv) { tv = 0; if (tf && s != "/dev/null") return i; tf = 0 }
      else if (tmx == 1 && s ~ /^-./) {
        if (s !~ /^-[2DlNuVv]*([cfLST].*)?$/) return i
        tf = (s ~ /^-[2DlNuVv]*f/); tv = (s ~ /[cfLST]$/)
        if (tf && !tv && s != "-f/dev/null") return i
      }
      else if (tmx <= 2) { if (!(s in TXK)) return i; tmx = 3; tsk = (s == "send-keys" || s == "send"); tsa = 0; tlit = 0 }
      else if (nonlit(w, s2)) return i
      else if (tsk && !tsa && s ~ /^-./) { if (s !~ /^-[lRct]+$/) return i; tv = (s ~ /[ct]$/) }
      else if (tsk) {
        tsa = 1; x = tolower(s)
        if (bnd && qd % 2 == 0 && qs % 2 == 0) {
          if (x ~ /^(enter|c-m|c-j|kpenter|c-c|c-u|c-d|c-l|\^[mjcudl]|space)$/) { tlit = 0; x = "" }
          else if (x ~ /^([cms]-.|\^.|f[0-9]+$|(ic|insert|dc|delete|home|end|npage|pagedown|pgdn|ppage|pageup|pgup|btab|bspace|escape|up|down|left|right|tab|any)$|kp|.*mouse|wheel|user[0-9]+$|u\+|0x)/) return i
        }
        # Typed text an interactive shell reads as history (! ^) or as no
        # comment (#); r fc history run an earlier line again (denied at
        # the end of the command: trf).
        if (x != "" && s ~ /[!^#]/) return i
        if (x ~ /^(r|fc|history)$/ && !trf) trf = i
        if (x != "") { if (tlit && bnd) return i; tlit = 1 }
      }
    }
    if (b == "tmux" && !tmx && (n1 || (pb in WR))) { tmx = 1; qd = 0; qs = 0 }
    if (b in WR) wch = 1
    n1 = 0; pb = b
  }
  return 0
}
# suv O: O is a prefix of a long option of sudo that takes a value (the
# table of the zsh path).
function suv(o,   n, a, j) {
  n = split("user other-user group host prompt close-from chdir role type command-timeout", a, " ")
  for (j = 1; j <= n; j++) if (index(a[j], o) == 1) return 1
  return 0
}
# xlv O: O is a prefix of a long option of xargs that takes a value.
function xlv(o,   n, a, j) {
  n = split("arg-file delimiter max-lines max-args max-procs max-chars process-slot-var", a, " ")
  for (j = 1; j <= n; j++) if (index(a[j], o) == 1) return 1
  return 0
}
# fbq S NA: the broad glob qualifier shape of fix rounds 5 and 6 on the raw
# line S, quote-blind: at a ( that is not the opener of $( (or, at a word
# start, of <( >( =(), not an array assignment name=( at a word start, and
# not inside an arithmetic $(( or a (( at a word start
# (NA 1: no arithmetic skipped; FBA: a span did not close, read again with
# NA 1), #q, or a run of qualifier bytes and then + followed by no ), or an
# e in that run whose next byte D (any byte) occurs again before the paren
# that closes the ( (its closing pair for { [ < (), or e at the end (fbqs).
# The text from the ( up to D; "" if none.
function fbq(s, na,   n, i, c, pb, ad, r) {
  n = length(s); ad = 0; FBA = 0
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (ad) { if (c == "(") ad++; else if (c == ")") ad--; continue }
    if (c != "(") continue
    pb = (i > 1) ? substr(s, i - 1, 1) : ""
    if (!na && substr(s, i + 1, 1) == "(" && (pb == "" || pb == "$" || pb ~ /[ \t;|&(]/)) { ad = 1; continue }
    if (pb == "$") continue
    if (pb ~ /[<>=]/ && (i == 2 || substr(s, i - 2, 1) ~ /[ \t;|&("\047]/)) continue
    # An array assignment (name=( name+=( at a word start).
    if (pb == "=" && substr(s, (i > 201) ? i - 200 : 1, (i > 201) ? 200 : i - 1) ~ /(^|[ \t;|&(])[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=$/) continue
    r = substr(s, i + 1, 300)
    if (substr(r, 1, 2) == "#q") return "(#q"
    if (fbqs(r, n > i + 300)) return substr(s, i, FQL + 1)
  }
  if (ad) FBA = 1
  return ""
}
# fbqs R CUT: R (the text after a () opens a qualifier list that runs code
# (fix round 6, V4); FQL the length of its spelling up to the delimiter.
# CUT: R is a window of a text that runs on past it; when the paren that
# closes the ( is not in R either, a D not found counts (6b S1).
function fbqs(r, cut,   n, k, d, c, e, j, dp, x, sc) {
  match(r, /^[]A-Za-z0-9.\/@=*%^:,#[-]*/); n = RLENGTH
  if (substr(r, n + 1, 1) == "+" && substr(r, n + 2, 1) != ")") { FQL = n + 2; return 1 }
  if (index(substr(r, 1, n), "e") == 0) return 0
  # The span up to the paren that closes the ( (quote-blind), else all of R.
  e = length(r); dp = 1; sc = cut
  for (j = 1; j <= length(r); j++) {
    x = substr(r, j, 1)
    if (x == "(") dp++
    else if (x == ")" && --dp == 0) { e = j - 1; sc = 0; break }
  }
  for (k = 1; k <= n; k++) {
    if (substr(r, k, 1) != "e") continue
    d = substr(r, k + 1, 1)
    if (d == "") { FQL = k; return 1 }
    c = (d == "{") ? "}" : (d == "[") ? "]" : (d == "<") ? ">" : (d == "(") ? ")" : d
    if (k + 2 <= e && index(substr(r, k + 2, e - k - 1), c) > 0) { FQL = k + 1; return 1 }
    if (sc) { FQL = k + 1; return 1 }
  }
  return 0
}
# The word V[i] as the deny names it (quotes dropped, as in every class).
function nmd(i,   d, e) {
  d = V[i]; gsub(/[\006\016\017\020\021]/, "", d); gsub(/[\022\023]/, "`", d)
  gsub(/\007/, "(", d); gsub(/\004/, "=", d)
  if (d == "`" && i < nv2 && V[i + 1] == MK && i + 2 <= nv2 && V[i + 2] != MK) {
    e = V[i + 2]; gsub(/[\006\016\017\020\021\022\023]/, "", e); gsub(/\007/, "(", e); gsub(/\004/, "=", e); d = d e
  }
  return d
}
BEGIN {
  MK = "\001"
  n = split("if then else elif fi do done while until case in esac coproc function select for foreach ! noglob nocorrect -", a, " ")
  for (i = 1; i <= n; i++) KW[a[i]] = 1
  n = split("env sudo nice ionice timeout stdbuf caffeinate chrt taskset xargs parallel watch exec command builtin nohup eval source . sh bash zsh dash ksh time repeat trap alias busybox doas su setsid chroot flock fish csh tcsh mksh ash yash genv gnice gnohup gtimeout gstdbuf gchroot gxargs emulate zpty arch script mapfile readarray sched zargs unbuffer systemd-run unshare nsenter runuser strace ltrace valgrind faketime fakeroot numactl prlimit sandbox-exec hyperfine entr tmux screen rbash ksh93 pdksh oksh loksh posh", a, " ")
  for (i = 1; i <= n; i++) WR[a[i]] = 1
  # The fallback words of fix round 4 (nmfb).
  n = split("setopt unsetopt emulate shopt alias unalias enable disable zmodload autoload bindkey", a, " ")
  for (i = 1; i <= n; i++) FB6[a[i]] = 1
  n = split("sh bash zsh dash ksh fish csh tcsh mksh ash yash su runuser rbash ksh93 pdksh oksh loksh posh", a, " ")
  for (i = 1; i <= n; i++) FBS[a[i]] = 1
  n = split("nomatch nullglob errexit nounset pipefail xtrace verbose clobber errreturn glob", a, " ")
  for (i = 1; i <= n; i++) OKO[a[i]] = 1
  n = split("new-session new new-window neww split-window splitw respawn-pane respawnp respawn-window respawnw run-shell run if-shell if send-keys send ls list-sessions list-windows lsw list-panes lsp list-clients lsc has-session has kill-session kill-server kill-window killw kill-pane killp capture-pane capturep attach-session attach select-window selectw select-pane selectp list-buffers lsb show-buffer showb wait-for wait start-server start show-options show list-keys lsk list-commands lscm", a, " ")
  for (i = 1; i <= n; i++) TXK[a[i]] = 1
  nR = load("MK_D_ROOTS", R); nS = load("MK_D_SCR", S); nC = load("MK_D_CWDS", C)
  LEAD = ENVIRON["MK_D_LEAD"]
  # A temp tree stays out of the harmless set when the root or the cwd lies
  # at or below it (either spelling of /tmp and of /var/folders).
  skA = 0; skB = 0
  for (i = 1; i <= nR + nC; i++) {
    x = (i <= nR) ? R[i] : C[i - nR]
    if (under(x, "/tmp") || under(x, "/private/tmp")) skA = 1
    if (under(x, "/var/folders") || under(x, "/private/var/folders")) skB = 1
  }
  nT = 0
  if (!skA) { T[++nT] = "/tmp"; T[++nT] = "/private/tmp" }
  if (!skB) { T[++nT] = "/var/folders"; T[++nT] = "/private/var/folders" }
}
{
  line = $0
  # A # is a comment marker only at the line start or after a blank that is
  # not backslash-escaped: mark it on the raw line, before quotes and
  # backslashes go. The marker bytes are private: a view that holds one is
  # denied (never cleaned: the shell would keep the byte).
  if (index(line, "\001") > 0 || index(line, "\002") > 0 || index(line, "\003") > 0 || index(line, "\004") > 0 || index(line, "\006") > 0) cb = 1
  # Strict cd: a cd, pushd, popd or chdir passes only when it stands on the
  # raw line as: a line start or ; && || ( , blanks, the bare word, blanks,
  # one plain word (no quote, backslash, glob, expansion or redirection; not
  # an option or a stack entry), blanks, then ; && || ) or the line end. The
  # gate does not count operands: zsh cd OLD NEW replaces OLD by NEW in $PWD,
  # and quotes, escapes, = and comments hide operands from the split (cd x
  # ""; is a replace by nothing). Each such cd word is marked here (\006)
  # and flagged SC in the split, so a strict occurrence excuses only its own
  # word, never one elsewhere in the view. The scan goes on from the
  # terminator, which can open the next occurrence. The first line after a
  # line that a backslash continues has no line start (the "x").
  s = (pc ? "x" : "") line; o = ""
  while (match(s, /(^|[;(]|&&|\|\|)[ \t]*(cd|pushd|popd|chdir)[ \t]+[A-Za-z0-9._\/@%,:][A-Za-z0-9._\/@%+,:-]*[ \t]*([;)]|&&|\|\||$)/)) {
    sa = RSTART; sb = RLENGTH; se = substr(s, sa + sb - 1, 1)
    se = (se == ";" || se == ")") ? 1 : ((se == "&" || se == "|") ? 2 : 0)
    match(substr(s, sa, sb), /[a-z]/); sc = sa + RSTART - 1
    o = o substr(s, 1, sc - 1) "\006" substr(s, sc, sa + sb - se - sc)
    s = substr(s, sa + sb - se)
  }
  line = substr(o s, pc ? 2 : 1)
  # A = at a shell word start is zsh =cmd expansion (=ls, ="ls", =\ls, ''=ls,
  # x>=ls): mark it (\004) so the split at = keeps it. Found on a copy where
  # every backslash pair (\x, \\) is two \005 bytes, so the positions match
  # the line and an escaped =, blank or separator is no word start. A word
  # start is the line start, a blank, a separator or a redirection (with the
  # zsh clobber and disown operators >! >>! &>! >&! &!, all ending in >! or
  # &!; a bare ! is none: x!=y), then any number of empty quote pairs; the =
  # must be followed by a byte that is no blank and no =. No quote awareness:
  # a word-start = inside a quoted string ("a =b") is marked too, an accepted
  # false deny.
  e = line; gsub(/\\./, "\005\005", e)
  while (match(e, /(^|[ \t;|&()`<>]|[>&]!)(\047\047|"")*=[^ \t=]/)) {
    p = RSTART + RLENGTH - 2
    e = substr(e, 1, p - 1) "\004" substr(e, p + 1); line = substr(line, 1, p - 1) "\004" substr(line, p + 1)
  }
  # The zsh clobber and disown operators (>! >>! &>! &>>! N>! >&! >>&! &!) are
  # read as their !-less forms: the ! goes, so the split below makes the
  # target (>!/bin/ls) or the next command (&!rm) a word of its own. Only a !
  # glued to > or &: > !x, >"!"x and >\!x write to the file !x. A !( stays,
  # so the glued-parenthesis mark still sees it.
  while (match(line, /[>&]!([^(]|$)/)) line = substr(line, 1, RSTART) substr(line, RSTART + 2)
  # The literal command word rule (0.8.7 Task 10c) reads its own copy of
  # the line: whole shell words (no split at =), quote-blind, with marks:
  # " -> \016, quote -> \017, backslash -> \020 (the word is touched: its
  # quoted or escaped blanks may hide where it ends); a redirection (an fd
  # number, & and the operator) -> \001\001 (a heredoc << -> \001\026, VH);
  # ( -> \007 glued to the byte
  # before it, then a separator (VO 1); ) -> a separator (VO 2), then \021
  # glued to the byte after it (a word that goes on after it); a backquote
  # -> \022 glued before, a separator, \023 glued after (open or close is
  # not known: the word before it is marked, the word after it goes on);
  # ; | & -> a separator (a | flagged VP, fix round 6: the next command reads
  # a pipe; a here-string <<< is flagged VR and VH, like a heredoc). Split at
  # blanks only (a CR is no shell blank). A raw byte of these marks (or of
  # \001-\006) could fake one: NMRAW.
  if ($0 ~ /[\001-\007\016-\031]/) NMRAW = 1
  # Code held in a value (fix round 4), on the raw line: a glob qualifier
  # that runs code ((e: (+ (#q, quoted too), ${...@P}, ${(%...)}.
  if (FBQ == "" && match($0, /\((#q|\+|[.\/@=*%^-]*e[:\047"\/|])|\$\{[^}]*@P|\$\{\([^)]*%/)) FBQ = substr($0, RSTART, RLENGTH)
  # Fix round 5: the broad qualifier shape, quote-blind (fbq).
  if (FBQ == "" && $0 ~ /\(([]A-Za-z0-9.\/@=*%^:,#[-]*[e+]|#q)/) { FBQ = fbq($0, 0); if (FBQ == "" && FBA) FBQ = fbq($0, 1) }
  # Fix round 6: a shell or source that reads a process substitution.
  if (FBSRC == "" && match($0, /(^|[ \t;|&(])(source|\.|sh|bash|zsh|dash|ksh|mksh|ash|yash|rbash|ksh93|pdksh|oksh|loksh|posh)([ \t]+[-+][^ \t]*)*[ \t]+[<=]\(/)) { FBSRC = substr($0, RSTART, RLENGTH); sub(/^[ \t;|&(]/, "", FBSRC) }
  v = line
  gsub(/"/, "\016", v); gsub(/\047/, "\017", v); gsub(/\\/, "\020", v)
  gsub(/[0-9]*<<</, " \001\030 ", v); gsub(/[0-9]*<</, " \001\026 ", v)
  # Every other redirection, by its own text: one that may touch fd 0 (an
  # fd number of zeros, or any < in it: bash reads 1>&2<f as 1>&2 <f) is
  # VR and V0 (fix rounds 6b and 6c), any other VR.
  rdo = ""
  while (match(v, /[0-9]*&?[<>]+[&|!]*/)) {
    rdm = substr(v, RSTART, RLENGTH); rdf = rdm; sub(/[^0-9].*/, "", rdf)
    rdo = rdo substr(v, 1, RSTART - 1) ((index(rdm, "<") > 0 || (rdf != "" && rdf ~ /^0+$/)) ? " \001\031 " : " \001\001 ")
    v = substr(v, RSTART + RLENGTH)
  }
  v = rdo v
  gsub(/\(/, "\007 \024 ", v); gsub(/\)/, " \025 \021", v); gsub(/`/, "\022 \001 \023", v)
  gsub(/\|/, " \001\027 ", v); gsub(/[;&]/, " \001 ", v)
  k = split(v, parts, /[ \t]+/)
  for (j = 1; j <= k; j++) {
    if (parts[j] == "" || parts[j] == "\007" || parts[j] == "\021" || parts[j] == "\023") continue
    if (parts[j] == MK MK) { V[++nv2] = MK; VR[nv2] = 1; continue }
    if (parts[j] == MK "\026" || parts[j] == MK "\030") { V[++nv2] = MK; VR[nv2] = 1; VH[nv2] = 1; continue }
    if (parts[j] == MK "\027") { V[++nv2] = MK; VP[nv2] = 1; continue }
    if (parts[j] == MK "\031") { V[++nv2] = MK; VR[nv2] = 1; V0[nv2] = 1; continue }
    if (parts[j] == "\024") { V[++nv2] = MK; VO[nv2] = 1; continue }
    if (parts[j] == "\025") { V[++nv2] = MK; VO[nv2] = 2; continue }
    V[++nv2] = parts[j]
  }
  V[++nv2] = MK
  gsub(/\\[ \t]/, "\003", line)
  gsub(/^#/, "\002", line)
  gsub(/[ \t]#/, " \002", line)
  gsub(/\003/, " ", line)
  if (index(line, "$\047") > 0 || index(line, "$\"") > 0) dq = 1
  gsub(/["\047\\]/, "", line)
  # A backquote ends and starts a command: it is a separator, and a triggered
  # view that holds one anywhere is an expansion (bq: its first word).
  if (bq == "" && (bi = index(line, "`")) > 0) { bq = substr(line, bi); sub(/[[:space:];|&<>()].*/, "", bq) }
  # A ( glued to the byte before it is grouping or extended glob syntax
  # (c@(x) !(x) claude(-) f()): BARE, whatever else the view holds. $( stays
  # an expansion.
  if (gp == "" && match(line, /[^[:space:];|&<>($]\(/)) {
    gp = substr(line, 1, RSTART); sub(/.*[[:space:]]/, "", gp); gp = gp "("
  }
  # A ) glued to the byte after it ((.c|x)laude): the same, kept for after
  # the word pass so $(…)/x stays an expansion.
  if (gc == "" && match(line, /\)[^[:space:];|&<>)]/)) {
    gc = substr(line, 1, RSTART - 1); sub(/.*[[:space:]]/, "", gc)
    gr = substr(line, RSTART); sub(/[[:space:]].*/, "", gr); gc = gc gr
  }
  # A redirection (< or >, with a & glued before it: &> &>>) is a separator
  # mark too, flagged RD (written \001\001 here; a raw \001 is a control byte).
  gsub(/&?[<>]/, " \001\001 ", line)
  gsub(/[;|&()`]/, " \001 ", line)
  k = split(line, parts, /[[:space:]]+/)
  for (j = 1; j <= k; j++) {
    if (parts[j] == "") continue
    if (parts[j] == MK MK) { W[++nw] = MK; RD[nw] = 1; continue }
    if (parts[j] == MK) { W[++nw] = MK; continue }
    if (substr(parts[j], 1, 1) == "\006") { W[++nw] = substr(parts[j], 2); SC[nw] = 1; continue }
    m = split(parts[j], sub_, "=")
    for (q = 1; q <= m; q++) if (sub_[q] != "") W[++nw] = sub_[q]
  }
  W[++nw] = MK
  # A line that ends in an odd number of backslashes goes on in the next one.
  pc = (match($0, /\\+$/) && RLENGTH % 2 == 1)
  if (pc) CT[nw] = 1
}
END {
  for (i = 1; i <= nw; i++) {
    if (W[i] == MK) continue
    x = tolower(W[i]); gsub(/\004/, "", x); sub(/^.*\//, "", x); L[i] = x
    # A name with an expansion glued on (rm${IFS}-rf) is a trigger word too.
    # Cut first, then strip the directory: rm$x/abs and /bin/rm$x/abs are rm
    # (the strip alone leaves the last component of the glued tail).
    y = x; if (match(y, /[$`{]/)) y = substr(y, 1, RSTART - 1)
    z = tolower(W[i]); gsub(/\004/, "", z); if (match(z, /[$`{]/)) z = substr(z, 1, RSTART - 1)
    sub(/^.*\//, "", z)
    if (y ~ /^g?(rm|mv|rsync|rmdir|unlink|shred)$/ || z ~ /^g?(rm|mv|rsync|rmdir|unlink|shred)$/) trig = 1
    if (y ~ /^g?(rsync|scp|sftp|ssh|rcp|rclone)$/ || z ~ /^g?(rsync|scp|sftp|ssh|rcp|rclone)$/) remote = 1
    if (x ~ /^g?find$/ || z ~ /^g?find$/) { anyfind = 1; L[i] = "find" }
    if (W[i] == "-delete") hasdel = 1
  }
  if (anyfind && hasdel) trig = 1
  # A dollar-quote (dollar, quote, text, quote) loses its dollar in the shell:
  # r$'"'"'m'"'"' is rm. With one in the view, a word that equals a trigger name or
  # -delete once every dollar is removed is read as that name (the word still
  # holds a dollar, so it is judged an expansion).
  if (dq) for (i = 1; i <= nw; i++) {
    if (W[i] == MK) continue
    u = W[i]; gsub(/[$\004]/, "", u)
    x = tolower(u); sub(/^.*\//, "", x)
    if (x ~ /^g?(rm|mv|rsync|rmdir|unlink|shred)$/) trig = 1
    if (x ~ /^g?(rsync|scp|sftp|ssh|rcp|rclone)$/) remote = 1
    if (x ~ /^g?find$/) { anyfind = 1; L[i] = "find" }
    if (u == "-delete") hasdel = 1
  }
  if (anyfind && hasdel) trig = 1
  # A non-literal command word denies with or without a trigger (NAME).
  # With one, the classes below come first, so every earlier deny keeps its
  # class and word; NAME is the last before CWD. Only in the fallback
  # (MK_D_NM=1); the main path judges NAME with zsh (_MK_GS_NM_ZSH).
  nmi = (ENVIRON["MK_D_NM"] == "1") ? nmscan() : 0
  nmw = nmi ? nmd(nmi) : ""
  if (nmw == "" && ENVIRON["MK_D_NM"] == "1") { fbi = nmfb(); if (fbi) nmw = nmd(fbi); else if (FBQ != "") nmw = FBQ; else if (FBSRC != "") nmw = FBSRC }
  if (!trig) { if (nmw != "") print "HIT\tNAME\t" nmw; else print "OK"; exit 0 }
  if (cb) { print "HIT\tBARE\t(control byte)"; exit 0 }
  if (gp != "") { gsub(/\002/, "", gp); gsub(/\004/, "=", gp); print "HIT\tBARE\t" gp; exit 0 }
  why = ""; word = ""
  # The lead word (0.8.6, _mk_gs_del_lead): the target of a cd that opens the
  # command is excused, only as the second word of this view, after the word
  # cd and before a separator. A view that reads otherwise excuses nothing.
  sk = (LEAD != "" && nw >= 3 && W[1] == "cd" && W[2] == LEAD && W[3] == MK) ? 2 : 0
  # A cd in the middle (0.8.7 R2, _mk_gs_del_mid): the e-th run of a
  # separator, the strict cd word (SC), T one of the listed targets and a
  # separator (none a redirection or a continued line end) excuses its T only
  # when it is the e-th listed line, the same T after the same number of
  # separator words. Only the first MK_D_MIDN runs are read. The excuse
  # only drops T from judgement; it never assumes the cd ran (see
  # _mk_gs_del_mid): no rule may treat the cwd as the root after it.
  mn = ENVIRON["MK_D_MIDN"]; nmq = split(ENVIRON["MK_D_MID"], MI, "\n")
  mn = (mn ~ /^[0-9]+$/ && mn + 0 <= nmq) ? mn + 0 : 0
  for (i = 1; i <= mn; i++) { x = MI[i]; sub(/^[0-9]+ /, "", x); MT[x] = 1 }
  me = 0; km = 0
  for (i = 1; i <= nw && me < mn; i++) {
    if (W[i] == MK) { km++; continue }
    if (i > 1 && i + 2 <= nw && W[i] == "cd" && SC[i] && msep(i - 1) && msep(i + 2) && (W[i + 1] in MT)) {
      me++
      if (MI[me] == km " " W[i + 1]) MX[i + 1] = 1
    }
  }
  # HR[i]: a redirection lies at or after word i in its simple command (one
  # backward pass).
  h = 0
  for (i = nw; i >= 1; i--) { if (RD[i]) h = 1; else if (stop(i)) h = 0; HR[i] = h }
  fs = 0
  for (i = 1; i <= nw && why == ""; i++) {
    if (W[i] == MK) { fs = 0; continue }
    if (i == sk || MX[i]) continue
    c = judge(W[i])
    # A glob in a find start directory (before its first option) is BARE.
    if (c == "" && fs && gpos(W[i]) > 0) c = "BARE"
    if (L[i] == "find") fs = 1
    else if (substr(W[i], 1, 1) ~ /[-!(]/) fs = 0
    # A find word needs a start directory: GNU find reads none as ".".
    if (c == "" && L[i] == "find" && (i == nw || W[i + 1] == MK)) c = "BARE"
    if (c == "" && i > 1 && L[i - 1] == "find" && substr(W[i], 1, 1) ~ /[-!]/) c = "BARE"
    # A redirection in a find command fails closed: the gate would take its
    # fd number for the start directory (find 2>/dev/null -delete).
    if (c == "" && L[i] == "find" && HR[i]) c = "BARE"
    if (c != "") { why = c; word = W[i] }
  }
  if (why == "" && bq != "") { why = "EXPANSION"; word = bq }
  if (why == "" && gc != "") { why = "BARE"; word = gc }
  # An absolute word that is harmless only through a temp tree (a cd, pushd or
  # -C target or any other): every relative word is judged by the Claude-tree
  # tests too. A directory change into the project or the scratchpad does not
  # switch them on.
  if (why == "" && usedT) {
    cl = 1
    for (i = 1; i <= nw && why == ""; i++) {
      if (W[i] == MK || (substr(W[i], 1, 1) == "/" && index(W[i], ":") == 0)) continue
      c = judge(W[i])
      if (c != "") { why = c; word = W[i] }
    }
    cl = 0
  }
  # Paths that are not words: a pipe that feeds operands, a cd that is not in
  # the strict form (SC, marked on the raw line; its one operand was judged
  # as a path above) and cdable_vars (cd NAME goes to $NAME): zsh CDABLE_VARS
  # in any letter case with any _ (also --cdable-vars, no prefix), bash shopt,
  # or, in the simple command of set setopt unsetopt emulate zsh bash sh, the
  # zsh letter T in an option word, a glob word (it expands to a file name
  # before the option is read: cdabl?vars) or a redirection (the gate does not
  # re-parse it, and an option word after its target, setopt >f -T, would go
  # unscanned). After them, as a backstop that names the builtin, any setopt
  # unsetopt shopt or emulate word (setopt -m takes a pattern of names).
  # (sg: inside the simple command of such a word, sw; one pass over the words.)
  sg = 0
  for (i = 1; i <= nw && why == ""; i++) {
    if (stop(i)) sg = 0
    if (W[i] == MK) { if (sg && RD[i]) { why = "PIPE"; word = sw }; continue }
    if (sg && ((W[i] ~ /^[-+]/ && index(W[i], "T") > 0) || W[i] ~ /[*?[]/)) { why = "PIPE"; word = W[i] }
    else if (L[i] == "xargs" || L[i] == "parallel") { why = "PIPE"; word = W[i] }
    else if (L[i] ~ /^(cd|pushd|popd|chdir)$/) { if (!SC[i]) { why = "PIPE"; word = W[i] } }
    else if (L[i] ~ /^(set|setopt|unsetopt|emulate|zsh|bash|sh)$/) { sg = 1; sw = W[i] }
    if (why == "") { x = tolower(W[i]); gsub(/[_-]/, "", x); if (index(x, "cdablevars") > 0) { why = "PIPE"; word = W[i] } }
  }
  for (i = 1; i <= nw && why == ""; i++) if (L[i] ~ /^(setopt|unsetopt|shopt|emulate)$/) { why = "PIPE"; word = W[i] }
  if (why == "" && nmw != "") { why = "NAME"; word = nmw }
  if (why == "") {
    ok = 0
    for (i = 1; i <= nC && !ok; i++) {
      for (j = 1; j <= nR && !ok; j++) if (under(C[i], R[j])) ok = 1
      for (j = 1; j <= nS && !ok; j++) if (under(C[i], S[j])) ok = 1
    }
    if (!ok) { why = "CWD"; word = (nC > 0 ? C[1] : "(none)") }
  }
  if (why == "") print "OK"
  else { gsub(/[\002\006]/, "", word); gsub(/\004/, "=", word); print "HIT\t" why "\t" word }
  exit 0
}'
# The literal command word rule (0.8.7 Task 10c, fix rounds 3 and 4), main
# path: the words and their command positions as zsh's own lexer reads them.
# zsh -f runs the program below; the view goes in by the environment
# (MK_NM_V), never into the program text, and zsh only splits it into tokens
# (${(z)}) and unquotes a token (${(Q)}): nothing in the view is ever
# evaluated. The program prints OK, NAME<TAB>word, or BIG when it cannot
# judge (past its work budget, a count the same on every machine, or a
# heredoc it is not sure of; the caller then falls back to the awk scan). In
# order:
# - heredoc bodies are cut out first (zsh's lexer does not know them), only
#   when the cut is exact: an opener line that ends at command level, holds
#   exactly one << with a tag, and has an end line. Two operators on a line,
#   <<-, no end line, a << inside a word with code ($( or a backquote) or in
#   a text that is not line-exact (a shell string, a substitution), or an
#   operator the cut did not account for: BIG;
# - command positions: the first token, after a separator ; && || | |& & &|
#   &! ( ) { } ;; ;& ;| () ]] (a newline is a ;), after assignments, after
#   a keyword or precommand, after a redirection and its target (the
#   target itself is not a command word). A keyword is one only unquoted and
#   first in a simple command (or after a keyword that opens a list); one
#   after an assignment, a redirection or a precommand is judged as a
#   command word whose later words are all judged. The case, for, select
#   and foreach states read the shell grammar and end, giving back a
#   command position, at any separator they do not read;
# - a wrapper (WR) starts a chain: its options (and their values, by a small
#   table), positional words and further wrappers lead to the command word;
#   every later word of the simple command is judged as a word, read with
#   its quotes; the code positions are judged as command lists: the string
#   after a shell -c, the words of eval watch sched zpty (joined), every word
#   of trap hyperfine mapfile readarray emulate, the value of env -S and
#   flock -c, an alias value;
# - a command word is non-literal (the v2 test, quotes dropped) -> NAME;
# - every token: from each $( <( >( =( on, the text is judged as a command
#   list up to its closing paren (an arithmetic $(( excepted, by zsh's own
#   rule); the text between two unescaped backquotes is judged as a command
#   list (escapes undone); an opener inside single quotes, $'...', after a
#   backslash, or (but $( and a backquote) inside double quotes is no code,
#   when the quotes are read exactly up to it; ${(e)...} and $~ / ${~ (code
#   held in a value) -> NAME;
# - a heredoc body (and a here-string) is judged as a command list when its
#   top-level pipeline has a wrapper or shell, or calls a function or alias
#   defined before it; else, with an unquoted tag, its $( and backquotes
#   only; else it is skipped.
# The rules of fix round 4 deny a whole shape; their deny (NAME, the word)
# waits until the end of the view (or instead of BIG), so a word another
# rule names comes first:
# - code held in a value: ${(%)...} ${...@P}, print -P, an assignment to a
#   prompt variable or to options, a glob qualifier that runs code ((e: (+
#   (#q ..., quoted too);
# - a command name from data: {} (or an xargs or parallel replace string)
#   in a command word; a chain of xargs, parallel or find -exec with no
#   command word (or ending in code: eval, sh -c without its string); a
#   shell with no -c string and no script, with -s, or source /dev/stdin,
#   whose stdin is not a heredoc or here-string of its own command;
# - a command that changes how later text is lexed: setopt unsetopt set
#   (but the options and flags of a short list) emulate shopt alias unalias
#   enable disable zmodload autoload bindkey, a shell started with an option
#   off that list.
# Fix round 5 (the same pending deny): a glob qualifier with any flags
# before e (any delimiter) or + at a ( zsh reads unquoted, in every judged
# word (gqb); the code value of a wrapper option in its long or clustered
# form (CV, CL); tmux (its code subcommands judged, any shape off its table
# denied as tmux) and screen (a wrapper; -X -Q denied); a shell that reads
# its input with -n passes only when its option words are n v x clusters.
# Fix round 6 (the same pending deny, also in the awk fallback): a replace
# string at a word start of a code string run by a chain of data, and {} in
# command position (rsw); a heredoc tag that is not a plain name, or an
# unquoted body line ending in a backslash: BIG; any qualifier delimiter
# (gqs); long options by unique prefix (lopt); after an option off the
# tables, later quoted words are code and a later wrapper starts a chain
# (wq); parallel by its own table (pltok); send-keys text with ! ^ # or r
# fc history; the alias, function and command tables (vnw, vnarg); hash -p
# or name=value; a heredoc or here-string clears the stdin-shell deny only
# with no pipe and no other input redirection; sudo --shell --login and
# doas -s; more shells; f ( ) defines f; tmux detach is no safe command.
# shellcheck disable=SC2016  # a zsh program
_MK_GS_NM_ZSH='emulate -R zsh
setopt no_glob extended_glob no_multibyte no_nomatch no_unset
typeset -g NL=${(#):-10} TAB=${(#):-9} SQ=${(#):-39} BQ=${(#):-96} SENT=MKZSENT7q3x PEND="" QM="" BR="{}"
IFS=" ${TAB}${NL}"
typeset -gi BUD=0 MAXBUD=3000000 MAXD=24 FX=0 QX=0 HC=0
typeset -gA WR SH KW C6 OKO WA CV CL CF FNS
typeset -ga RS RSI
for w in env sudo nice ionice timeout stdbuf caffeinate chrt taskset xargs parallel watch exec command builtin nohup eval source . sh bash zsh dash ksh time repeat trap alias busybox doas su setsid chroot flock fish csh tcsh mksh ash yash genv gnice gnohup gtimeout gstdbuf gchroot gxargs emulate zpty arch script mapfile readarray sched zargs unbuffer systemd-run unshare nsenter runuser strace ltrace valgrind faketime fakeroot numactl prlimit sandbox-exec hyperfine entr tmux screen rbash ksh93 pdksh oksh loksh posh; do WR[$w]=1; done
for w in sh bash zsh dash ksh fish csh tcsh mksh ash yash su runuser rbash ksh93 pdksh oksh loksh posh; do SH[$w]=1; done
for w in if then else elif fi do done while until case in esac coproc function select for foreach end ! noglob nocorrect -; do KW[$w]=1; done
for w in setopt unsetopt set emulate shopt alias unalias enable disable zmodload autoload bindkey; do C6[$w]=1; done
for w in nomatch nullglob errexit nounset pipefail xtrace verbose clobber errreturn glob; do OKO[$w]=1; done
# WA[w]: POSITIONALS:LETTERS:LONGS -- the words before the command word, the
# short options that take a value, the long ones that take one. CV[w]: the
# short options whose value is code (also inside a cluster: -qc).
WA=( env "0:uCSP:unset chdir split-string" genv "0:uCSP:unset chdir split-string"
  sudo "0:uUgChpTDrRt:user other-user group host prompt close-from chdir role type command-timeout"
  doas "0:uC:" nice "0:n:adjustment" gnice "0:n:adjustment" ionice "0:cnpPu:class classdata pid pgid uid"
  timeout "1:ks:kill-after signal" gtimeout "1:ks:kill-after signal"
  stdbuf "0:ioe:input output error" gstdbuf "0:ioe:input output error" caffeinate "0:tw:"
  chrt "1::" taskset "1::" repeat "1::" chroot "1::" gchroot "1::" flock "1:wEc:timeout conflict-exit-code command"
  xargs "0:EIJLnPRSsad:arg-file delimiter max-lines max-args max-procs max-chars process-slot-var"
  gxargs "0:EIJLnPRSsad:arg-file delimiter max-lines max-args max-procs max-chars process-slot-var"
  exec "0:a:" command "0::" builtin "0::" nohup "0::" gnohup "0::" time "0:fo:format output" busybox "0::" setsid "0::"
  source "0::" . "0::" arch "0:ed:-arch" script "1:tTcBIOmEF:command log-in log-out log-io log-timing logging-format echo output-limit" screen "0:cSehpTt:" unbuffer "0::" strace "0:oepsuEabIPX:" ltrace "0:oepsunaAD:"
  valgrind "0::" faketime "1::" fakeroot "0:sibl:faked" numactl "0:NmCpiPl:" prlimit "0:p:pid" sandbox-exec "0:fnpD:" entr "0::"
  sh "0:oO:rcfile init-file" bash "0:oO:rcfile init-file" rbash "0:oO:rcfile init-file" zsh "0:oO:" dash "0:oO:" ksh "0:oO:"
  mksh "0:oO:" ash "0:oO:" yash "0:oO:" ksh93 "0:oO:" pdksh "0:oO:" oksh "0:oO:" loksh "0:oO:" posh "0:oO:"
  fish "0:cC:command init-command" csh "0::" tcsh "0::" su "0:sgGwc:shell group supp-group whitelist-environment" runuser "0:ugGswc:user group supp-group shell" )
CV=( env S genv S flock c fish cC script c su c runuser c )
# CL[w]: the long options whose value is code.
CL=( env " split-string " genv " split-string " flock " command " script " command " fish " command init-command "
  su " command session-command " runuser " command session-command " valgrind " db-command " )
# CF[w]: long options known to take no value (fix round 6: any other long
# option off the tables may shift the chain, wq).
CF=( timeout " foreground preserve-status verbose " gtimeout " foreground preserve-status verbose "
  env " ignore-environment null debug " genv " ignore-environment null debug "
  xargs " null no-run-if-empty verbose interactive show-limits open-tty exit "
  gxargs " null no-run-if-empty verbose interactive show-limits open-tty exit "
  sudo " preserve-env non-interactive background preserve-groups set-home stdin askpass bell edit list validate remove-timestamp reset-timestamp login shell " )
# BIG: the caller falls back to the awk scan; a deny of round 4 already seen
# is given instead.
big() { [[ -n $PEND ]] && hit "$PEND"; print -r -- BIG; exit 0 }
# hit W: the deny, naming W as every class of the gate does (quotes dropped).
hit() {
  local w=${1//[\"\\]/}; w=${w//$SQ/}; w=${w//$NL/ }
  print -r -- "NAME${TAB}${w[1,200]}"; exit 0
}
# pend W: a deny of round 4, given at the end of the view (or instead of
# BIG) unless another word is denied first.
pend() { [[ -n $PEND ]] || PEND=$1; return 0 }
# The budget, in units of about 0.1 microsecond: past it, BIG (the caller
# falls back to the awk scan).
spend() { (( BUD += $1 )); (( BUD > MAXBUD )) && big; return 0 }
# nonlit W: W (a raw token: quoted text counts) is not literal text.
nonlit() {
  local s=${1//[\"\\]/}; s=${s//$SQ/}
  [[ $s == *[\$\`~^\<\>\(]* ]] && return 0
  [[ $s == (\[|\[\[) ]] && return 1
  [[ $s == *[*?\[]* || $s == ?*\#* ]] && return 0
  [[ $s == *[\{\}]* ]] && [[ $s == *(,|..)* ]] && return 0
  [[ $s == \{[^\}]* || $s == =* ]] && return 0
  return 1
}
# qmask T: QM, one byte for each byte of the token T: u unquoted, s inside
# (or a quote of) single quotes or $quote, d inside (or a quote of) double
# quotes, e a backslash and the byte it escapes; from the first byte this
# reading cannot follow exactly ($( ${ but a plain name, $[, a backquote,
# <( >( =() on: ? (QX is its index; past the end when there is none).
# qmask T 1 (the qualifier rule only): a $( (or <( >( =( at the start of
# T) is followed up to the paren where the zsh lexer closes it (subend): the
# substitution is c (its text is judged as a command list on its own), and
# the reading goes on after it; when the lexer gives no end, ? from there.
qmask() {
  local t=$1 c n2 st=U pad=""; local -i i=1 L=${#1} j xm=${2:-0}
  spend $(( L * 20 + 100 ))
  QM=""
  while (( i <= L )); do
    c=${t[i]}
    case $st in
      (U)
        case $c in
          (\\) QM+=e; (( i < L )) && QM+=e; (( i += 2 )); continue ;;
          ($SQ) QM+=s; st=S ;;
          (\") QM+=d; st=D ;;
          (\$)
            n2=${t[i+1]-}
            if [[ $n2 == $SQ ]]; then QM+=ss; st=E; (( i += 2 )); continue; fi
            if (( xm )) && [[ $n2 == \( ]] && subend "$t" $i; then
              j=$(( SE - i + 1 )); QM+=${(l:j::c:)pad}; i=$(( SE + 1 )); continue
            fi
            [[ $n2 == [\(\[] ]] && break
            if [[ $n2 == \{ ]]; then
              [[ ${t[i,i+200]} == (#b)(\$\{[\#\!]#[A-Za-z0-9_@*?\#-]##\})* ]] || break
              j=${#match[1]}; QM+=${(l:j::u:)pad}; (( i += j )); continue
            fi
            QM+=u ;;
          (\`) break ;;
          ([\<\>=])
            if [[ ${t[i+1]-} == \( ]]; then
              if (( xm )) && (( i == 1 )) && subend "$t" $i; then
                j=$(( SE - i + 1 )); QM+=${(l:j::c:)pad}; i=$(( SE + 1 )); continue
              fi
              (( xm && i > 1 )) || break
            fi
            QM+=u ;;
          (*) QM+=u ;;
        esac ;;
      (S) QM+=s; [[ $c == $SQ ]] && st=U ;;
      (E)
        if [[ $c == \\ ]]; then QM+=s; (( i < L )) && QM+=s; (( i += 2 )); continue; fi
        QM+=s; [[ $c == $SQ ]] && st=U ;;
      (D)
        case $c in
          (\\) QM+=e; (( i < L )) && QM+=e; (( i += 2 )); continue ;;
          (\") QM+=d; st=U ;;
          (\$)
            n2=${t[i+1]-}
            if (( xm )) && [[ $n2 == \( ]] && subend "$t" $i; then
              j=$(( SE - i + 1 )); QM+=${(l:j::c:)pad}; i=$(( SE + 1 )); continue
            fi
            [[ $n2 == [\(\[] ]] && break
            if [[ $n2 == \{ ]]; then
              [[ ${t[i,i+200]} == (#b)(\$\{[\#\!]#[A-Za-z0-9_@*?\#-]##\})* ]] || break
              j=${#match[1]}; QM+=${(l:j::d:)pad}; (( i += j )); continue
            fi
            QM+=d ;;
          (\`) break ;;
          (*) QM+=d ;;
        esac ;;
    esac
    (( i++ ))
  done
  QX=$(( ${#QM} + 1 ))
  j=$(( L - ${#QM} )); (( j > 0 )) && QM+=${(l:j::?:)pad}
  return 0
}
# subend T P: SE, the index of the paren that closes the substitution opened
# at P of T ($( <( >( =(), as the zsh lexer reads it: the first ) after
# which the text from P lexes as exactly one word and then a sentinel word.
subend() {
  local t=$1 w; local -i p=$2 c=$(( $2 + 1 )) n=${#1}
  local -a Z
  SE=0
  while :; do
    c=${t[(ib:c+1:)\)]}
    (( c > n )) && return 1
    w=${t[p,c]}
    spend $(( ${#w} * 4 + 300 ))
    Z=( ${(Z+C+):-"$w $SENT"} )
    if (( ${#Z} == 2 )) && [[ $Z[1] == "$w" && $Z[2] == "$SENT" ]]; then SE=$c; return 0; fi
  done
}
# nonlitw W: the word W (a raw token, not the command word) is not literal,
# read with its quotes: a quoted byte is literal, but a $ or backquote in
# double quotes; a ~ only as the first byte (Claude Code runs without
# EXTENDED_GLOB); after a byte qmask cannot follow, quote-blind.
nonlitw() {
  local s=$1 c m; local -i i n
  if [[ $s == *[\"\\$SQ\$]* ]]; then
    qmask "$1"; s=""; n=${#1}
    for (( i = 1; i <= n; i++ )); do
      c=${1[i]}; m=${QM[i]}
      # A $ that starts no expansion (at the end, before a quote, a blank or
      # a sign) is a literal byte.
      [[ $c == \$ && $m == [ud] && ${1[i+1]-} != [A-Za-z0-9_\{\(\[\#?@*\!\$-] ]] && c=x
      case $m in
        (u) s+=$c ;;
        (d) if [[ $c == [\$\`] ]]; then s+=$c; elif [[ $c != \" ]]; then s+=x; fi ;;
        (\?) [[ $c == [\"\\$SQ] ]] || s+=$c ;;
        (*) [[ $c == [\"\\$SQ] ]] || s+=x ;;
      esac
    done
  fi
  [[ $s == *[\$\`^\<\>\(]* || $s == \~* ]] && return 0
  [[ $s == *[*?\[]* || $s == ?*\#* ]] && return 0
  [[ $s == *[\{\}]* ]] && [[ $s == *(,|..)* ]] && return 0
  [[ $s == \{[^\}]* || $s == =* ]] && return 0
  return 1
}
# evx S: S runs code held in a value: an expansion flag set with e, or a
# $~ / ${~ (the glob qualifiers of the value run code). evp S: a flag set
# with % (prompt expansion).
# (Read piece by piece after each $: no pattern with two stars, which is
# quadratic on a long word.)
evx() {
  local p
  [[ $1 == *\$* ]] || return 1
  for p in "${(@)${(@ps:$:)1}[2,-1]}"; do
    [[ $p == \{[\^=~+#]#\([^\)]#e* || $p == (\{|)[\^=+#]#\~* ]] && return 0
  done
  return 1
}
evp() {
  local p
  for p in "${(@)${(@ps:$:)1}[2,-1]}"; do
    [[ $p == \{[\^=~+#]#\([^\)]#%* ]] && return 0
  done
  return 1
}
# gq T: T holds a glob qualifier that runs code: (+, (#q, or (e (after any
# flag bytes . / @ = * % ^ -) followed by : quote " / or | (quoted too); or
# (gqb) at a ( that zsh reads unquoted, any run of qualifier bytes (letters,
# digits, . / @ = * % ^ - : [ ] , #) and then e followed by no letter,
# digit, _ or ) (zsh takes any delimiter, also the pairs {} [] <> ()), or
# + followed by no ), or #q.
gq() {
  [[ $1 == *\((\#q|+|[./@=*%^-]#e[:\"/|$SQ])* ]] && return 0
  [[ $1 == *\([^\(]#[e+\#]* ]] || return 1
  local QM="" QX SE
  # Quote-blind first (a superset); a word with a quote or backslash is then
  # read again with its quotes.
  gqb "$1" || return 1
  [[ $1 == *[\"\\$SQ]* ]] || return 0
  qmask "$1" 1
  gqb "$1"
}
# gqb T: the broad qualifier shape at a ( of T that is not the opener of a
# substitution ($( and, at the start, <( >( =() and not inside an
# arithmetic $(( or a leading ((; the quotes after that ( are dropped. With
# a mask QM (qmask T 1): only at a ( the mask reads unquoted (u); a ( in a
# substitution (c) is judged with the text of that substitution, as a
# command list; past a byte the mask cannot follow (?), a ( glued to a
# byte that is no blank: BIG (the awk judges).
gqb() {
  local t=$1 r pp="[()]"; local -i p=1 n=${#1} d e
  spend $(( n * 4 + 100 ))
  while :; do
    p=${t[(ib:p:)\(]}
    (( p > n )) && return 1
    if [[ ${t[p+1]-} == \( ]] && { (( p == 1 )) || [[ ${t[p-1]} == \$ ]] }; then
      d=0; e=p
      while :; do
        e=${t[(ib:e:)$~pp]}
        (( e > n )) && break
        if [[ ${t[e]} == \( ]]; then (( d++ )); else (( d-- )); (( d == 0 )) && break; fi
        (( e++ ))
      done
      if (( e <= n )); then p=$(( e + 1 )); continue; fi
    fi
    if { (( p > 1 )) && [[ ${t[p-1]} == \$ && ${QM[p-1]-} != e ]] } || { (( p == 2 )) && [[ ${t[1]} == [\<\>=] ]] }; then
      (( p++ )); continue
    fi
    if [[ -n $QM ]]; then
      case ${QM[p]} in
        (u|\?) ;;
        (*) (( p++ )); continue ;;
      esac
    fi
    r=${${t[p+1,p+300]}//[\"\\$SQ]/}
    if gqs "$r" $(( n > p + 300 )); then
      [[ ${QM[p]-} == \? ]] || return 0
      # (A blank after a backslash is glued: fix round 6, M1.)
      (( p > 1 )) && { [[ ${t[p-1]} != [\ $TAB$NL] ]] || { (( p > 2 )) && [[ ${t[p-2]} == \\ ]] } } && big
    fi
    (( p++ ))
  done
}
# gqs R [CUT]: R (the text after a (, quotes dropped) opens a qualifier list
# that runs code: #q; a run of qualifier bytes and then + with no ) after
# it; or an e in that run whose next byte D (any byte: zsh takes any
# delimiter, a letter or digit too) occurs again later in R (its closing
# pair for { [ < (), or an e at the end of R (fix round 6, V4); CUT 1: R is
# a window and the text runs on past it, so a D not found in R counts too
# (6b S1, fail closed).
gqs() {
  local r=$1 run c; local -i k n cut=${2:-0}
  [[ $r == \#q* ]] && return 0
  run=${r%%[^A-Za-z0-9./@=*%^:,\#\[\]-]*}
  n=${#run}
  [[ ${r[n+1]-} == + && ${r[n+2]-} != \) ]] && return 0
  [[ $run == *e* ]] || return 1
  spend $(( n * 30 + 50 ))
  for (( k = 1; k <= n; k++ )); do
    [[ $run[k] == e ]] || continue
    c=${r[k+1]-}
    [[ -z $c ]] && return 0
    case $c in (\{) c=\} ;; (\[) c=\] ;; (\<) c=\> ;; (\() c=\) ;; esac
    [[ ${r[k+2,-1]} == *$c* ]] && return 0
    (( cut )) && return 0
  done
  return 1
}
isq() { [[ $1 == *[\"\\$SQ]* ]] }
# issep T: T is a separator or a redirection operator.
issep() { [[ $1 == (\||\|\&|\;|\&\&|\|\||\&|\&\||\&\!|\;\;|\;\&|\;\||\(|\)|\{|\}|\(\)|\([\ $TAB$NL]##\)|\]\]|\(\(|\)\)|[0-9]#(\<|\>|\&\<|\&\>)[\<\>\&\|\!-]#) ]] }
# okopt T: T names an option of the short list (case and _ folded, an
# optional no prefix).
okopt() {
  local n=${(L)${(Q)1}}; n=${n//_/}
  [[ $1 == *[\$\`]* ]] && return 1
  [[ -n ${OKO[$n]-} ]] && return 0
  [[ $n == no?* && -n ${OKO[${n#no}]-} ]]
}
# closed TEXT: TEXT ends at command level (no open quote, substitution,
# expansion, continuation or pipe); its tokens are left in ZT (the last two:
# a ; and the sentinel).
closed() {
  spend $(( ${#1} * 4 + 300 ))
  ZT=( ${(Z+C+):-"$1${NL}${SENT}"} )
  [[ ${ZT[-1]-} == "$SENT" && ${ZT[-2]-} == \; ]]
}
# hdtok: HC, the heredoc operators among the tokens ZT; BIG for a << inside
# a word that holds code (a heredoc in a substitution).
hdtok() {
  local z
  HC=0
  spend $(( ${#ZT} * 20 ))
  for z in "${ZT[@]}"; do
    if [[ $z == [0-9]#\<\<(-|) ]]; then (( HC++ ))
    elif [[ $z == *\<\<* && $z != [0-9]#\<\<\< && $z == *([\$\<\>=]\(|\`)* ]]; then big
    fi
  done
  return 0
}
# hdstrip TEXT HX: OUT (TEXT without its heredoc bodies), HB and HQ by the
# ordinal of the heredoc operator in the tokens of OUT (the body; 1 if the
# tag is quoted). A text that is not line-exact (HX 0: a shell string, a
# substitution, a joined eval) with a heredoc: BIG. Else a body is cut only
# for an opener line that ends at command level and holds exactly one <<
# operator with a tag, and whose end line exists; any other heredoc: BIG.
hdstrip() {
  OUT=$1
  local -a O B ZT
  local ln pre="" txt tag tq
  local -i inb=0 nops=0 k kk uq=0
  if (( ! $2 )); then
    spend $(( ${#1} * 4 + 300 ))
    ZT=( ${(Z+C+)1} ); hdtok; (( HC )) && big
    return 0
  fi
  for ln in "${(@f)1}"; do
    if (( inb )); then
      if [[ "$ln" == "$tq" ]]; then HB[$kk]=${(F)B}; inb=0; B=(); continue; fi
      # Unquoted tag: a line that ends in an odd run of backslashes is joined
      # with the next before the end line is looked for (fix round 6, V2).
      (( uq )) && [[ $ln == (*[^\\]|)\\(\\\\)# ]] && big
      B+=( "$ln" )
      continue
    fi
    O+=( "$ln" )
    txt=${pre:+$pre$NL}$ln
    if [[ $ln != *\<\<* ]]; then pre=$txt; continue; fi
    if ! closed "$txt"; then hdtok; (( HC )) && big; pre=$txt; continue; fi
    ZT[-2,-1]=()
    hdtok
    if (( HC == 0 )); then pre=""; continue; fi
    k=${ZT[(i)[0-9]#\<\<]}
    (( HC == 1 && k < ${#ZT} )) || big
    tag=$ZT[k+1]; tq=${(Q)tag}
    [[ -n $tq && $tag != [\;\&\|\(\)\<\>]* ]] || big
    # A tag that is not a plain name (optionally in one pair of quotes or
    # after a backslash): bash and zsh may end the body on different lines
    # (fix round 6, V3).
    [[ $tag == ([A-Za-z0-9_]##|${SQ}[A-Za-z0-9_]##${SQ}|\"[A-Za-z0-9_]##\"|\\[A-Za-z0-9_]##) ]] || big
    (( nops++ )); kk=nops; inb=1; B=(); pre=""
    if isq "$tag"; then HQ[$kk]=1; uq=0; else HQ[$kk]=0; uq=1; fi
  done
  # A body with no end line.
  (( inb )) && big
  OUT=${(F)O}
  return 0
}
# ismath S P: the $(( at P of S is arithmetic (zsh: the paren that closes the
# inner one is followed by a paren); a quote, backslash or backquote: no.
ismath() {
  local s=${1[$2+2,$2+513]} ch; local -i d=0 i=0
  [[ $s == \([^\(\)\"\\\`$SQ]#\)\)* ]] && return 0
  spend $(( ${#s} * 20 ))
  for ch in ${(s::)s}; do
    (( i++ ))
    case $ch in
      (\() (( d++ )) ;;
      (\)) (( d-- )); if (( d == 0 )); then [[ ${s[i+1]-} == \) ]]; return; fi ;;
      ([\"\\\`]|$SQ) return 1 ;;
    esac
  done
  return 1
}
# scan S D [body]: rule 3 on S. From every $( <( >( =( (a heredoc body: $(
# only) on, the text is judged as a command list up to its closing paren
# (an arithmetic $(( excepted); the text between two backquotes that no
# backslash escapes is judged as a command list. In a token, an opener the
# quote reading (qmask) places inside single quotes, $quote or after a
# backslash, or (but $() inside double quotes, is no code; so is a
# backquote before the first byte that reading cannot follow.
scan() {
  local s=$1 b ph c QM; local -i d=$2 p=1 L=${#1} q m nb ex QX bs=1
  local -a B
  ex=$(( L + 1 ))
  if [[ -z ${3-} ]] && [[ $s == *[\"\\$SQ]* ]]; then qmask "$s"; ex=$QX; bs=$QX; fi
  if [[ -n ${3-} ]]; then ph="[\$]\\("; [[ $s == *\$\(* ]] || ph=""
  else ph="[\\\$<>=]\\("; [[ $s == *[\$\<\>=]\(* ]] || ph=""; fi
  if [[ -n $ph ]]; then
    while :; do
      p=${s[(ib:p:)${~ph}]}
      (( p > L )) && break
      if (( p < ex )); then
        case ${QM[p]} in
          ([se]) (( p++ )); continue ;;
          (d) [[ $s[p] == \$ ]] || { (( p++ )); continue } ;;
        esac
      fi
      if [[ $s[p] == \$ && ${s[p+2]-} == \( ]] && ismath "$s" $p; then (( p++ )); continue; fi
      jl "${s[p+2,-1]}" s $(( d + 1 ))
      (( p++ ))
    done
  fi
  if [[ ${s[bs,-1]} == *\`* ]]; then
    # The pieces between backquotes; a backquote after a piece that ends in
    # an odd run of backslashes is escaped (a byte of the text).
    B=( "${(@ps:$BQ:)${s[bs,-1]}}" ); m=${#B}; q=0; nb=0; c=""
    for b in "${B[@]}"; do
      (( q++ ))
      (( nb )) && c+=$b
      (( q == m )) && break
      if [[ $b == (*[^\\]|)\\(\\\\)# ]]; then (( nb )) && c+=$BQ; continue; fi
      (( nb )) && jlbq "$c" $d
      nb=1; c=""
    done
  fi
  return 0
}
# jlbq C D: judge the text C of a backquote substitution (its escapes undone).
jlbq() {
  local c=$1 b ph=""
  if [[ $c == *\\* ]]; then
    for b in ${(#):-1} ${(#):-2} ${(#):-3} ${(#):-4} ${(#):-5} ${(#):-6}; do [[ $c == *$b* ]] || { ph=$b; break }; done
    [[ -n $ph ]] || big
    c=${c//\\\\/$ph}; c=${c//\\\`/\`}; c=${c//\\\$/\$}; c=${c//$ph/\\}
  fi
  jl "$c" l $(( $2 + 1 ))
}
# evw: the words of eval or watch, joined, judged as a command list from the
# first one and from every one after a leading option or option value (where
# the options end is not known); of sched and zpty, from every word.
evw() {
  local -i e
  for (( e = 1; e <= ${#EV}; e++ )); do
    jl "${(j: :)EV[e,-1]}" l $(( dp + 1 ))
    (( ev == 2 )) && continue
    [[ $EV[e] != -* ]] && { (( e == 1 )) || [[ $EV[e-1] != -* ]] } && break
  done
  EV=()
}
# rsc Q: Q is a command word that holds {} or a replace string of an xargs
# or parallel around it (the name comes from data).
rsc() {
  local r
  [[ $1 == *\{\}* ]] && pend "$1"
  for r in "${RS[@]}" "${RSI[@]}"; do [[ -n $r && $1 == *$r* ]] && pend "$1"; done
  return 0
}
# rsw TEXT: TEXT is a code string run by a chain of data (find -exec, xargs,
# parallel: RSI): a replace string at a command position of the raw text
# (before lexing, which reads {} as a group) names a command from data (fix
# round 6, V1; round 6d: an argument passes). A command position, read on
# the raw text: the text start, or after ; & | ( ) { } ! a backquote or a
# newline (blanks between), after a keyword, or anywhere after a wrapper
# word in the same simple command (fail closed). The word from that string
# to the next blank or separator.
rsw() {
  local r a w seg sp="[;&|(){}!${BQ}${NL}]"; local -a P W; local -i k
  for r in "${RSI[@]}"; do
    [[ -n $r && $1 == *$r* ]] || continue
    spend $(( ${#1} * 8 + 100 ))
    P=( "${(@ps:$r:)1}" )
    seg=""
    for (( k = 1; k < ${#P}; k++ )); do
      a=${P[k]}
      if [[ $a == *${~sp}* ]]; then seg=${a##*${~sp}}; elif (( k == 1 )); then seg=$a; else seg+=$r$a; fi
      W=( ${=seg} )
      if (( ${#W} == 0 )) || [[ ${${W[-1]//[\"\\$SQ]/}:l} == (if|then|else|elif|while|until|do|time|coproc|exec) ]] || rswr; then
        w=${P[k+1]}; w=${w%%[\;\&\|\(\)\<\>\ $TAB$NL]*}
        pend "$r$w"; return 0
      fi
    done
  done
  return 0
}
# rswr: a word of W (the simple command before a replace string) is a
# wrapper.
rswr() {
  local x k
  for x in "${W[@]}"; do
    k=${${x//[\"\\$SQ]/}:t:l}
    [[ $k == [a-z0-9._-]## && -n ${WR[$k]-} ]] && return 0
  done
  return 1
}
# lopt O: the long option --O of the wrapper cw, read as getopt_long reads
# it (any unique prefix, fix round 6, V5): LOK c (a code option, or a prefix
# of one, or of several options: fail closed), v (a value option), f (a
# known option with no value), or empty (an option the tables do not know).
lopt() {
  local n; local -a M
  LOK=""
  [[ " ${CL[$cw]-} " == *" $1 "* ]] && { LOK=c; return 0 }
  [[ $VLL == *" $1 "* ]] && { LOK=v; return 0 }
  [[ " ${CF[$cw]-} " == *" $1 "* ]] && { LOK=f; return 0 }
  for n in ${=CL[$cw]-}; do [[ $n == "$1"* ]] && { LOK=c; return 0 }; done
  for n in ${=VLL} ${=CF[$cw]-}; do [[ $n == "$1"* ]] && M+=( "$n" ); done
  if (( ${#M} == 1 )); then
    if [[ $VLL == *" $M[1] "* ]]; then LOK=v; else LOK=f; fi
  fi
  (( ${#M} > 1 )) && LOK=c
  return 0
}
# vnw T: T names a table that decides what a word runs (the zsh alias,
# function and command tables, BASH_ALIASES and BASH_CMDS of bash) with a
# subscript, or assigns one inside ${...=...} (fix round 6, V9, M4, V11).
# A plain functions[NAME]=BODY keeps its reading (an assignment: its body is
# judged as code); after a . or / the name is no parameter (jq .commands[0],
# a path).
vnw() {
  local s=${1//[\"\\]/}; s=${s//$SQ/}
  [[ $s == (#i)functions\[[^\]]#\](|+)=* ]] && return 0
  [[ $s == (#i)(*[^A-Za-z0-9_./]|)((dis_|)(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands)\[* ]] && pend "$1"
  [[ $s == (#i)*\$\{(\([^\)]#\)|[^\}A-Za-z_])#((dis_|)(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands)(\[[^\]]#\]|)(|:|::)=* ]] && pend "$1"
  return 0
}
# vnarg: an argument (t, q) of a command vn that sets a variable named by
# its argument (typeset and its kin, read, vared, getopts, zparseopts, print
# -v, printf -v): one of the tables of vnw -> NAME; of hash: -p (a cluster
# that holds p) or a name=value word -> NAME hash (fix round 6, V9, V11).
vnarg() {
  local s=${q%%[\[=+]*}
  case $vn in
    (hash) [[ $q == -[A-Za-z]#p* || $q == [^-]*=* ]] && pend hash ;;
    (print|printf)
      (( vnv )) && [[ $s == (#i)((dis_|)(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands) ]] && pend "$t"
      [[ $q == -[A-Za-z]#v* ]] && vnv=1 ;;
    (*) [[ $s == (#i)((dis_|)(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands) ]] && pend "$t" ;;
  esac
  return 0
}
# pltok: a token of GNU parallel (t, q), by its option table (fix round 6,
# V6). pl: 1 options, 2 the command words, 3 the arguments (after ::: or
# ::::). An option off the table -> NAME parallel; the command words are
# judged as one command list, quote-blind (plend).
pltok() {
  local l o; local -i i
  if (( plv )); then plv=0; nonlitw "$t" && hit "$t"; return 0; fi
  case $pl in
    (1)
      if [[ $q == ::::#(+|) ]]; then plend; return 0; fi
      if [[ $q == --?* ]]; then
        nonlitw "$t" && hit "$t"
        o=${${q#--}%%=*}
        case $o in
          (version|help) plx=1 ;;
          (keep-order|tag|line-buffer|dry-run|null|ungroup|group|verbose|bar|eta|progress) ;;
          (jobs|halt|arg-file|delimiter|sshlogin|max-args|max-replace-args) [[ $q == *=* ]] || plv=1 ;;
          (*) pend parallel ;;
        esac
        return 0
      fi
      if [[ $q == -?* ]]; then
        nonlitw "$t" && hit "$t"
        l=${q#-}
        for (( i = 1; i <= ${#l}; i++ )); do
          case $l[i] in
            ([kq0vu]) ;;
            ([jNnadS]) [[ -n ${l[i+1,-1]} ]] || plv=1; break ;;
            (*) pend parallel; break ;;
          esac
        done
        return 0
      fi
      pl=2; PLA=( "$q" ) ;;
    (2) if [[ $q == ::::#(+|) ]]; then plend; else PLA+=( "$q" ); fi ;;
    (*) nonlitw "$t" && hit "$t" ;;
  esac
  return 0
}
# plend: the end of the command part of parallel: none (the input names the
# command) -> NAME parallel, unless it only prints its version or help; else
# its words, joined, are judged as a command list (RS: { at a word start of
# it is a replace string, rsw).
plend() {
  if (( pl == 1 )); then (( plx )) || pend parallel
  elif (( pl == 2 )); then jl "${(j: :)PLA}" l $(( dp + 1 ))
  fi
  pl=3; PLA=()
  return 0
}
# c6judge: the command that changes how later text is lexed (C6w, its words
# in C6A): setopt and unsetopt pass with options of the short list only, set
# with the flags e u x v f (and a t: allexport and onecmd, measured in use),
# -o or +o and a listed name, and words after --.
c6judge() {
  local w=$c6w a u; local -i i n=${#C6A} dd=0
  c6w=""
  case $w in
    (setopt|unsetopt) for a in "${C6A[@]}"; do okopt "$a" || { pend "$w"; return 0 }; done ;;
    (set)
      for (( i = 1; i <= n; i++ )); do
        (( dd )) && continue
        a=$C6A[i]; u=${(Q)a}
        [[ $a == *[\$\`]* ]] && { pend "$w"; return 0 }
        case $u in
          (--) dd=1 ;;
          ([-+][euxvfat]#o) if (( i < n )); then (( i++ )); okopt "$C6A[i]" || { pend "$w"; return 0 }; fi ;;
          ([-+][euxvfat]##) ;;
          (*) pend "$w"; return 0 ;;
        esac
      done ;;
    (*) pend "$w" ;;
  esac
  return 0
}
# wrstart B: the wrapper B starts (or goes on with) the chain to the command
# word.
wrstart() {
  local s=${WA[$1]-}
  cw=$1; eoo=0; nv=0; pv=0; VL=""; VLL=""; wun=0; chn=1
  if [[ -n $s ]]; then pv=${s%%:*}; s=${s#*:}; VL=${s%%:*}; VLL=" ${s#*:} "; else wun=1; (( dc )) && unk=1; fi
  [[ -n ${SH[$1]-} ]] && { shw=$1; shc=1; snn=0; snb=0 }
  case $1 in
    (xargs|gxargs) dc=1 ;;
    (parallel) dc=1; RS+=( "{" ); pl=1; plx=0; plv=0; chn=0; PLA=() ;;
    (eval|watch) ev=1; chn=0 ;;
    (sched|zpty) ev=2; chn=0 ;;
    (trap|hyperfine|mapfile|readarray) trl=1; chn=0 ;;
    (emulate) trl=1; chn=0; pend emulate ;;
    (alias) al=1; chn=0; pend alias ;;
    (source|.) src=1 ;;
    (tmux) tx=1; chn=0; TXA=() ;;
  esac
  return 0
}
# txtok: a token of a tmux command (t, q). tx: 1 its global options, 2 a
# subcommand comes next, 3 the options and arguments of the subcommand. TXS: c
# (the arguments, joined, are shell code), C (run-shell -C: a tmux
# command), i (if-shell: shell code, then tmux commands), k (send-keys: the
# typed text), s (no code). A subcommand or an option the table does not
# know, a format that runs a shell command (#(), a config file, control
# mode, or keys that edit or repeat text -> NAME tmux (fail closed). An
# argument ending in an unescaped ; (also the word \;) ends the subcommand.
txtok() {
  local l v; local -i e=0 i
  [[ $q == *\#\(* ]] && pend tmux
  if [[ $q == *\; && $q != *\\\; ]]; then e=1; q=${q%\;}; fi
  if (( e )) && [[ -z $q ]]; then txend; return 0; fi
  if (( txv )); then
    txv=0; txval "$q"
  elif (( tx == 1 )) && [[ $q == -?* ]]; then
    l=${q#-}
    for (( i = 1; i <= ${#l}; i++ )); do
      case $l[i] in
        ([2DlNuVv]) ;;
        ([cfLST])
          case $l[i] in (c) txk=x ;; (f) txk=f ;; (*) txk=n ;; esac
          v=${l[i+1,-1]}
          if [[ -n $v ]]; then txval "$v"; else txv=1; fi
          break ;;
        (*) pend tmux; break ;;
      esac
    done
  elif (( tx <= 2 )); then
    tx=3; TXA=(); txe=0; txl=0
    case $q in
      (new-session|new) TXS=c; TXF=AdDEPX; TXV=cefFnstxy ;;
      (new-window|neww) TXS=c; TXF=abdkPS; TXV=ceFnt ;;
      (split-window|splitw) TXS=c; TXF=bdfhIvPZ; TXV=celtFp ;;
      (respawn-pane|respawnp|respawn-window|respawnw) TXS=c; TXF=k; TXV=cet ;;
      (run-shell|run) TXS=c; TXF=b; TXV=cdt ;;
      (if-shell|if) TXS=i; TXF=bF; TXV=t ;;
      (send-keys|send) TXS=k; TXF=lR; TXV=ct ;;
      (ls|list-sessions|list-windows|lsw|list-panes|lsp|list-clients|lsc|has-session|has|kill-session|kill-server|kill-window|killw|kill-pane|killp|capture-pane|capturep|attach-session|attach|select-window|selectw|select-pane|selectp|list-buffers|lsb|show-buffer|showb|wait-for|wait|start-server|start|show-options|show|list-keys|lsk|list-commands|lscm) TXS=s ;;
      (*) TXS=s; pend tmux ;;
    esac
  elif [[ $TXS == s ]]; then
    :
  elif (( !txe )) && [[ $q == -?* ]]; then
    if [[ $q == -- ]]; then txe=1
    else
      l=${q#-}
      for (( i = 1; i <= ${#l}; i++ )); do
        if [[ $TXF == *$l[i]* ]]; then
          [[ $l[i] == l ]] && txl=1
        elif [[ $TXV == *$l[i]* ]]; then
          [[ $l[i] == e ]] && txk=e || txk=n
          v=${l[i+1,-1]}
          if [[ -n $v ]]; then txval "$v"; else txv=1; fi
          break
        elif [[ $TXS == c && $l[i] == C && $TXV == cdt ]]; then
          TXS=C
        else
          pend tmux; break
        fi
      done
    fi
  else
    TXA+=( "$q" ); txe=1
  fi
  (( e )) && txend
  return 0
}
# txval V: the value of a tmux option: tmux -c (x) is shell code, tmux -f
# (f) a config file (only /dev/null), -e (e) a variable of the new shell.
txval() {
  case $txk in
    (x) jl "$1" l $(( dp + 1 )) ;;
    (f) [[ $1 == /dev/null ]] || pend tmux ;;
    (e) [[ $1 == (PS[0-4]|PROMPT*|RPROMPT*|RPS[12]|SPROMPT|PROMPT_COMMAND|PROMPT_EOL_MARK|BASH_ENV|ENV|ZDOTDIR)=* ]] && pend tmux ;;
  esac
  return 0
}
# txend: the end of a tmux subcommand: its code judged as a command list.
# send-keys: the typed text, a newline for Enter (C-m C-j KPEnter) and for
# C-c C-u C-d C-l, a blank for Space; any other key name (keys that edit,
# move or complete) or two text words in a row (tmux glues them) -> NAME
# tmux.
txend() {
  local a s=""; local -i b=0
  if (( tx == 3 )) && (( ${#TXA} )); then
    case $TXS in
      (c) jl "${(j: :)TXA}" l $(( dp + 1 )) ;;
      (C) jl "tmux ${(j: :)TXA}" l $(( dp + 1 )) ;;
      (i)
        jl "$TXA[1]" l $(( dp + 1 ))
        for a in "${(@)TXA[2,-1]}"; do jl "tmux $a" l $(( dp + 1 )); done ;;
      (k)
        for a in "${TXA[@]}"; do
          # An interactive shell reads ! and ^ (history) and # (no comment)
          # in typed text (fix round 6, V7).
          if (( txl )); then (( b )) && pend tmux; [[ $a == *[\!\^\#]* ]] && pend tmux; s+=$a; b=1; continue; fi
          case ${(L)a} in
            (enter|c-m|c-j|kpenter|c-c|c-u|c-d|c-l|\^[mjcudl]) s+=$NL; b=0 ;;
            (space) s+=" "; b=0 ;;
            ([cms]-?*|\^?*|f[0-9]##|ic|insert|dc|delete|home|end|npage|pagedown|pgdn|ppage|pageup|pgup|btab|bspace|escape|up|down|left|right|tab|kp*|any|*mouse*|wheel*|user[0-9]##|u+*|0x*) pend tmux ;;
            (*) (( b )) && pend tmux; [[ $a == *[\!\^\#]* ]] && pend tmux; s+=$a; b=1 ;;
          esac
        done
        # r, fc and history run an earlier line again (V7).
        for a in ${(Z+C+)s}; do [[ ${${(Q)a}:t} == (r|fc|history) ]] && pend tmux; done
        jl "$s" l $(( dp + 1 )) ;;
    esac
  fi
  tx=2; TXA=(); txv=0
  return 0
}
# fexstart: a find -exec (-execdir -ok -okdir) starts a chain of data.
fexstart() { wr=1; chn=1; dc=1; fex=1; cw=-exec; VL=""; VLL=""; pv=0; eoo=0; wun=0; lwt=$t; RS+=( "{}" ) }
# chstep: one token of a chain (t, q): an option of the current wrapper, its
# value, a positional word, an assignment of env or sudo, a further wrapper,
# or the command word.
chstep() {
  local o l r; local -i k
  if (( nv )); then
    nv=0
    case $nvk in
      (r) RS+=( "$q" ); return 0 ;;
      (c) jl "$q" l $(( dp + 1 )); chn=0; shw=""; return 0 ;;
      (o) okopt "$t" || pend "$t" ;;
    esac
    nonlitw "$t" && hit "$t"
    return 0
  fi
  if (( !eoo )) && [[ $q == -?* || ( $q == +?* && -n ${SH[$cw]-} ) ]]; then
    nonlitw "$t" && hit "$t"
    [[ $q == -- ]] && { eoo=1; return 0 }
    if [[ $q == --* ]]; then
      o=${${q#--}%%=*}
      # A shell long option: -n no longer stops it (rule 4 of round 5).
      [[ -n ${SH[$cw]-} ]] && snb=1
      # sudo --shell, --login (any prefix): a shell that reads its stdin.
      [[ $cw == sudo && -n $o ]] && [[ shell == $o* || login == $o* ]] && { shw=sudo; sinw=sudo }
      # A long option by any unique prefix (lopt). Its value is code (CL),
      # glued with = or the next word.
      lopt "$o"
      if [[ $LOK == c ]]; then
        if [[ $q == *=* ]]; then jl "${q#*=}" l $(( dp + 1 )); chn=0; shw=""; else nv=1; nvk=c; fi
        return 0
      fi
      if [[ $q == *=* ]]; then
        r=${q#*=}
        [[ $cw == (xargs|gxargs) && -n $o && replace == $o* ]] && RS+=( "$r" )
        [[ -n ${SH[$cw]-} && $cw != (su|runuser) ]] && ! okopt "$o" && pend "$t"
        return 0
      fi
      [[ $cw == (xargs|gxargs) && -n $o && replace == $o* ]] && RS+=( "{}" )
      # A shell that only prints its version or help reads no input.
      [[ -n ${SH[$cw]-} && $o == (version|help) ]] && shw=""
      [[ $LOK == v ]] && { nv=1; nvk=v }
      [[ -n ${SH[$cw]-} && $cw != (su|runuser) && $LOK != v && $o != (norc|noprofile|login|noediting|verbose|version|help) ]] && ! okopt "$o" && pend "$t"
      # An option the table does not know may take a value that shifts the
      # chain (fix round 6, V6): later quoted words are code, later
      # wrappers start a chain (wq).
      [[ -z $LOK && -z ${SH[$cw]-} ]] && wq=1
      return 0
    fi
    l=${q#[-+]}
    if [[ $q == -[0-9]## || $q == -arch ]]; then [[ $q == -arch && $VLL == *" -arch "* ]] && { nv=1; nvk=v }; return 0; fi
    if [[ -n ${SH[$cw]-} && $cw != (su|runuser) ]]; then
      # A shell: -o and -O take an option name, -s reads its stdin.
      [[ $l == *s* ]] && { sin=1; sinw=$cw }
      # -n reads without running anything, but only when every option word
      # is a cluster of n v x (or -o, +o with a listed name): no i, no +n,
      # no -l, -s or anything else (snn, snb; judged in endsc).
      [[ $l == *n* ]] && snn=1
      [[ $q == -[nvx]## || $q == [-+][nvx]#o ]] || snb=1
      [[ $l == *[oO]?* ]] && pend "$t"
      [[ $l == *[oO] ]] && { nv=1; nvk=o }
      # A code option (fish -c -C): the rest of the cluster, or the next word.
      if [[ -n ${CV[$cw]-} && $l == *[${CV[$cw]}]* ]]; then
        r=${l#*[${CV[$cw]}]}
        if [[ -n $r ]]; then jl "$r" l $(( dp + 1 )); chn=0; shw=""; else nv=1; nvk=c; fi
      fi
      return 0
    fi
    # screen -X and -Q send a command to a running session.
    [[ $cw == screen && $l == *[XQ]* ]] && pend screen
    [[ $cw == sudo && $l == *[si]* ]] && { shw=sudo; sinw=sudo }
    [[ $cw == doas && $l == *s* ]] && { shw=doas; sinw=doas }
    # A wrapper with no option table: every option may take a value (V6).
    (( wun )) && wq=1
    [[ $cw == entr && $l == *s* ]] && aftc=1
    for (( k = 1; k <= ${#l}; k++ )); do
      if [[ $cw == (xargs|gxargs) && $l[k] == i ]]; then r=${l[k+1,-1]}; RS+=( "${r:-$BR}" ); break; fi
      if [[ -n $l[k] && $VL == *$l[k]* ]]; then
        r=${l[k+1,-1]}
        if [[ -n $r ]]; then
          [[ $cw == (xargs|gxargs|parallel) && $l[k] == [IJ] ]] && RS+=( "$r" )
          [[ -n ${CV[$cw]-} && ${CV[$cw]} == *$l[k]* ]] && { jl "$r" l $(( dp + 1 )); chn=0; shw="" }
        else
          nv=1; nvk=v
          [[ $cw == (xargs|gxargs|parallel) && $l[k] == [IJ] ]] && nvk=r
          [[ -n ${CV[$cw]-} && ${CV[$cw]} == *$l[k]* ]] && nvk=c
        fi
        break
      fi
    done
    (( wun && dc )) && unk=1
    return 0
  fi
  # An assignment of env or sudo: never the command name (its value is
  # scanned for code like every token).
  [[ $cw == (env|genv|sudo|doas) && $q == [A-Za-z_][A-Za-z0-9_]#=* ]] && return 0
  if (( pv > 0 )); then (( pv-- )); nonlitw "$t" && hit "$t"; return 0; fi
  b=${${q:t}:l}
  nonlit "$t" && hit "$t"
  [[ $cw == parallel && $q == ::::#(+|) ]] && pend parallel
  (( dc )) && rsc "$q"
  [[ $q == *\{\}* ]] && pend "$t"
  if [[ -n ${WR[$b]-} ]]; then pcr=1; lwt=$t; wrstart "$b"; return 0; fi
  # The command word.
  chn=0; lwt=""
  # A shell script or sourced file that is its stdin (or another fd).
  (( src || ${#shw} )) && [[ $q == (/dev/stdin|/dev/fd/*|/proc/*/fd/*|-) ]] && { sin=1; sinw=$q }
  [[ $cw == su ]] || shw=""
  [[ -n ${C6[$b]-} ]] && { c6w=$b; C6A=() }
  [[ $b == print ]] && pp=1
  [[ $b == (typeset|declare|local|export|readonly|integer|float|read|vared|getopts|zparseopts|print|printf|hash) ]] && { vn=$b; vnv=0 }
  [[ -n ${FNS[$q]-} ]] && pcr=1
  return 0
}
# wrtok: a later token of a wrapper simple command (t, q): code by position
# (a command list), a step of the chain, or a word judged with its quotes.
wrtok() {
  b=${${q:t}:l}
  (( ${#c6w} )) && C6A+=( "$t" )
  (( ${#vn} && !chn )) && vnarg
  if (( tx )); then txtok; lq=$q; return 0; fi
  if (( pl )); then pltok; lq=$q; return 0; fi
  [[ -n ${WR[$b]-} || -n ${FNS[$q]-} ]] && pcr=1
  if (( aftc )) && [[ $q != [-+]* || $lq == -- ]]; then aftc=0; shw=""; chn=0; jl "$q" l $(( dp + 1 )); lq=$q; return 0; fi
  if (( trl )); then jl "$q" l $(( dp + 1 )); lq=$q; return 0; fi
  if (( ev )); then EV+=( "$q" ); lq=$q; return 0; fi
  if (( al )) && [[ $q == *=* ]]; then jl "${q#*=}" l $(( dp + 1 )); lq=$q; return 0; fi
  if (( fex )) && [[ $q == \; || ( $q == + && $lq == \{\} ) ]]; then
    # The end of a find -exec command.
    (( chn )) && pend "$lwt"
    fex=0; chn=0; lq=$q; return 0
  fi
  if (( chn )); then chstep
  else
    nonlitw "$t" && hit "$t"
    if (( wq )); then
      # After an option the table did not know (V6): a later wrapper starts
      # a chain; a quoted word is code (as fix round 3 read it).
      if [[ -n ${WR[$b]-} ]]; then nonlit "$t" && hit "$t"; lwt=$t; wrstart "$b"; lq=$q; return 0; fi
      isq "$t" && jl "$q" l $(( dp + 1 ))
    fi
    (( unk && dc )) && rsc "$q"
    (( pp )) && [[ $q == -[A-Za-z]#P[A-Za-z]# || $q == -*[\$\`]* ]] && pend print
    [[ $q == -(exec|execdir|ok|okdir) ]] && fexstart
    [[ $b == (eval|watch) ]] && ev=1
    [[ $b == trap ]] && trl=1
    [[ $b == alias ]] && al=1
  fi
  (( shc )) && [[ $q == -[A-Za-z]## && $q == *c* ]] && aftc=1
  [[ -n ${SH[$b]-} ]] && shc=1
  lq=$q
  return 0
}
# endsc: the end of a simple command: the joined eval words; a chain of
# data that ends with no command word, or in code; a shell that reads its
# stdin; a command that changes the lexing.
endsc() {
  (( ev )) && evw
  (( tx )) && txend
  (( pl )) && plend
  if (( dc )); then
    if (( chn )) && [[ $cw != (xargs|gxargs) ]]; then pend "${lwt:-$cw}"
    elif (( aftc || ev || trl )); then pend "${lwt:-$cw}"
    fi
  fi
  # A shell with -n and only n v x option words runs nothing.
  (( snn && !snb )) && { shw=""; sin=0 }
  [[ -n $shw ]] && (( !aftc )) && { sin=1; sinw=$shw }
  # A heredoc or here-string clears it only when it is the one input of the shell:
  # no pipe into the command and no other input redirection (V10).
  (( sin )) && ! (( hin && !pin && !rin )) && pend "$sinw"
  [[ -n $c6w ]] && c6judge
  fd=0 wr=0 shc=0 aftc=0 ev=0 trl=0 al=0 chn=0 dc=0 nv=0 pv=0 unk=0 eoo=0 sin=0 hin=0 pp=0 fex=0 nargs=0 src=0 wun=0 fnk=0
  snn=0 snb=0 tx=0 txv=0 txe=0 txl=0 pl=0 plx=0 plv=0 wq=0 rin=0 vnv=0
  cw="" shw="" c6w="" lwt="" sinw="" lq="" vn=""
  RS=(); C6A=(); TXA=(); PLA=()
  return 0
}
# fndef: a () after the words of a simple command: a function of that name
# (a non-literal or several names: every heredoc may run code).
fndef() {
  (( fd )) || return 0
  if (( nargs || wr )) || nonlit "$scw"; then FX=1; else FNS[$scw]=1; fi
  return 0
}
# endpipe: the end of a top-level pipeline. Its heredoc bodies (and, with a
# command that can read code from its input, here-strings) are judged: with
# such a reader (or after a function or alias defined in a way not read) as
# a command list; else an unquoted tag: its substitutions only; else nothing.
endpipe() {
  local k
  (( FX )) && pcr=1
  for k in $PH; do
    [[ -n ${HB[$k]+x} ]] || continue
    if (( pcr )); then jl "$HB[$k]" l $(( dp + 1 )) 1
    elif [[ $HQ[$k] == 0 ]]; then
      evx "$HB[$k]" && hit "$HB[$k]"
      { [[ $HB[$k] == *@P* && ${HB[$k]%@P*} == *\$\{* ]] || evp "$HB[$k]" } && pend "$HB[$k]"
      scan "$HB[$k]" $dp body
    fi
  done
  if (( pcr )); then for k in $PS; do jl "$k" l $(( dp + 1 )); done; fi
  PH=(); PS=(); pcr=0
}
# jl TEXT MODE DEPTH [HX]: judge TEXT as a command list. MODE s: TEXT follows
# the opening paren of a substitution, which an unmatched closing paren ends
# (its tokens were scanned with the token that holds it). HX 1: TEXT is
# line-exact (the view, a heredoc body), so its heredocs can be cut.
jl() {
  local OUT md=$2 t q b nm st=N lwt="" cw="" shw="" c6w="" VL="" VLL="" sinw="" nvk="" lq="" scw=""
  local -i dp=$3 hx=${4:-0} fd=0 wr=0 tg=0 shc=0 aftc=0 ev=0 trl=0 al=0 pcr=0 hk=0 cx=0 tb=0 pi=0 sf=0 sw=0
  local -i kwok=1 pw=0 chn=0 nv=0 pv=0 unk=0 dc=0 eoo=0 sin=0 hin=0 pp=0 fex=0 nargs=0 src=0 wun=0 fnk=0
  local -i snn=0 snb=0 tx=0 txv=0 txe=0 txl=0 pl=0 plx=0 plv=0 wq=0 pin=0 rin=0 vnv=0
  local TXS="" TXF="" TXV="" txk="" vn="" LOK="" ptk=""
  local -A HB HQ
  local -a T FR PH PS EV C6A PRS TXA PLA
  PRS=( "${RSI[@]}" "${RS[@]}" )
  local -a RSI RS
  RSI=( "${PRS[@]}" )
  (( dp > MAXD )) && big
  spend $(( ${#1} * 4 + 800 ))
  (( ${#RSI} )) && rsw "$1"
  # A << that a line continuation splits (bash joins it, the lexer does not).
  [[ $1 == *\<\\$NL* ]] && big
  if [[ $1 == *\<\<* ]]; then hdstrip "$1" $hx; else OUT=$1; fi
  T=( ${(Z+C+)OUT} )
  spend $(( ${#T} * 100 ))
  # A word of digits right before a redirection operator is its fd number
  # in bash (00<f is fd 0, 10<f fd 10; zsh reads a word there): one token
  # (fix round 6c, fail closed). A word of digits right after an operator is
  # the target of that operator (2>&1 > f) and is never joined (round 6d).
  local -a T2; local -i ti
  # (Counted outside (( )): there ## is the character-code syntax.)
  ti=${#${(M)T:#<->}}
  if (( ti )); then
    for (( ti = 1; ti <= ${#T}; ti++ )); do
      if [[ $T[ti] == [0-9]## && ${T[ti+1]-} == (\<|\>|\&\<|\&\>)[\<\>\&\|\!-]# ]] && \
        { (( ti == 1 )) || [[ $T[ti-1] != [0-9]#(\<|\>|\&\<|\&\>)[\<\>\&\|\!-]# ]] }; then T2+=( "$T[ti]$T[ti+1]" ); (( ti++ ))
      else T2+=( "$T[ti]" ); fi
    done
    T=( "${T2[@]}" )
  fi
  # Every heredoc operator left must be one whose body was cut.
  hk=${#${(@M)T:#[0-9]#\<\<(-|)}}
  (( hk == ${#HB} )) || big
  hk=0
  for t in "${T[@]}"; do
    # zsh lexes {} in command position as { and }: bash runs a command named
    # {} (fix round 6, V1).
    [[ $t == \} && $ptk == \{ ]] && pend "{}"
    ptk=$t
    # A table that decides what a word runs (vnw, fix round 6).
    [[ $t == (#i)*(aliases|functions|commands|bash_cmds)* ]] && vnw "$t"
    # The fast path: a plain argument.
    if (( fd && !wr && !tg && !pp && !${#c6w} && !${#vn} )) && [[ $st == N ]]; then
      case $t in
        ([\;\&\|\(\)\{\}\]\<\>0-9-]*|*[\$\<\>=\`\(]*) ;;
        (*) (( nargs++ )); continue ;;
      esac
    fi
    if [[ $md == l ]]; then
      case $t in
        (*\$\{*|*\$\~*|*\$[\^=+#]*) evx "$t" && hit "$t"; { [[ $t == *@P* && ${t%@P*} == *\$\{* ]] || evp "$t" } && pend "$t" ;|
        (*\(*) [[ $st == AF ]] || ! gq "$t" || pend "$t" ;|
        (*[\$\<\>=]\(*|*\`*) scan "$t" $dp ;;
      esac
    elif [[ $t == *\(* && $st != AF ]] && gq "$t"; then
      # (The text of a substitution: its words are read unquoted too.)
      pend "$t"
    fi
    if [[ $st != N ]]; then
      case $st in
        (P)
          if (( pw == 0 )); then
            if [[ $t == \(?* ]]; then
              # (z) reads a ( that opens a pattern as part of a word: the
              # pattern ends at its matching paren, the rest starts a command.
              st=N; fd=0; kwok=1; tb=0; pi=0
              for b in ${(s::)t}; do
                (( pi++ ))
                case $b in (\() (( tb++ )) ;; (\)) (( tb-- )) ;; esac
                (( tb == 0 )) && break
              done
              (( tb > 0 )) && hit "$t"
              [[ -z ${t[pi+1,-1]} ]] && continue
              t=${t[pi+1,-1]}
            else
              case $t in
                (\;|\() continue ;;
                (esac) st=N; fd=0; kwok=0; [[ ${FR[-1]-} == c ]] && FR[-1]=(); (( cx > 0 )) && (( cx-- )); continue ;;
              esac
              if issep "$t"; then st=N; fd=0; kwok=0; else pw=1; continue; fi
            fi
          else
            case $t in
              (\|) pw=0; continue ;;
              (\)) st=N; fd=0; kwok=1; continue ;;
            esac
            st=N; fd=0; kwok=0
          fi ;;
        (CW) if issep "$t"; then st=N; fd=0; kwok=0; else st=CI; continue; fi ;;
        (CI)
          [[ $t == \; ]] && continue
          if [[ $t == (in|\{) ]]; then st=P; pw=0; FR+=(c); continue; fi
          st=N; fd=0; kwok=0 ;;
        (FN)
          case $t in
            (in) st=FL; continue ;;
            (\() st=FP; continue ;;
            (\(\() st=AF; continue ;;
            (\;|do) st=N; fd=0; kwok=1; continue ;;
            ([A-Za-z_][A-Za-z0-9_]#) continue ;;
          esac
          st=N; fd=0; kwok=0 ;;
        (FL)
          [[ $t == (\;|do) ]] && { st=N; fd=0; kwok=1; continue }
          issep "$t" || continue
          st=N; fd=0; kwok=0 ;;
        (FP)
          [[ $t == \) ]] && { st=N; fd=0; kwok=1; continue }
          issep "$t" || continue
          st=N; fd=0; kwok=0 ;;
        (AF) [[ $t == \)\) ]] && { st=N; fd=0; kwok=1 }; continue ;;
        (AR)
          [[ $t == \) ]] && { st=N; continue }
          [[ $t == \; ]] && continue
          if ! issep "$t"; then (( tb )) && jl "${(Q)t}" l $(( dp + 1 )); continue; fi
          st=N; fd=0; kwok=0 ;;
      esac
    fi
    # A redirection operator where its target should be (2>&0<f: zsh reads
    # 2>& and 0<, bash 2>&0 and <f): the shells part ways (fix round 6c).
    (( tg )) && [[ $t == [0-9]#(\<|\>|\&\<|\&\>)[\<\>\&\|\!-]# ]] && big
    if (( tg )); then (( tg == 2 )) && PS+=( "${(Q)t}" ); tg=0; continue; fi
    # A redirection: the next token is its target (not a command word).
    if [[ $t == [0-9]#(\<|\>|\&\<|\&\>)[\<\>\&\|\!-]# ]]; then
      tg=1; (( fd )) || kwok=0
      # Another redirection that may touch fd 0 (V10, 6b S2, 6c): an
      # operator with an fd number of zeros, or any operator that holds a <
      # (bash reads 1>&2<f as 1>&2 <f), that is no heredoc or here-string.
      [[ $t != [0-9]#\<\<(|-|\<) ]] && [[ $t == 0* || $t == *\<* ]] && rin=1
      if [[ $t == [0-9]#\<\<(-|) ]]; then (( hk++ )); PH+=( $hk ); [[ $t == 0#\<\<(-|) ]] && hin=1; fi
      if [[ $t == [0-9]#\<\<\< ]]; then tg=2; [[ $t == 0#\<\<\< ]] && hin=1; fi
      continue
    fi
    case $t in
      (\||\|\&|\;|\&\&|\|\||\&|\&\||\&\!|\;\;|\;\&|\;\||\(|\)|\{|\}|\(\)|\([\ $TAB$NL]##\)|\]\]|\(\()
        # (zsh lexes f ( ) as one token: a function definition, M3.)
        [[ $t == \([\ $TAB$NL]#\) ]] && fndef
        sf=fd sw=wr
        endsc
        # The next simple command reads a pipe (V10); a group opened after
        # one keeps it.
        case $t in (\||\|\&) pin=1 ;; (\(|\{) ;; (*) pin=0 ;; esac
        case $t in (\)|\}|\]\]) kwok=0 ;; (*) kwok=1 ;; esac
        case $t in
          (\||\|\&) ;;
          (\;|\&\&|\|\||\&|\&\||\&\!) (( ${#FR} == 0 && cx == 0 )) && { (( ${#PH} + ${#PS} + FX )) && endpipe; pcr=0 } ;;
          (\;\;|\;\&|\;\|) if [[ ${FR[-1]-} == c ]]; then st=P; pw=0; elif (( ${#FR} == 0 && cx == 0 )); then endpipe; fi ;;
          (\() if (( sf )); then FR+=( "a$sw" ); else FR+=(p); fi ;;
          (\))
            # Unmatched: in sub mode the end of the substitution, but only
            # when no compound command is open (else judged on: fail closed).
            if (( ${#FR} == 0 )) || [[ ${FR[-1]} == [cb] ]]; then
              if [[ $md == s ]] && (( ${#FR} == 0 && cx == 0 )); then endpipe; return 0; fi
            else
              b=${FR[-1]}; FR[-1]=()
              [[ $b == a* ]] && { fd=1; wr=${b#a} }
            fi ;;
          (\{) FR+=(b) ;;
          (\}) [[ ${FR[-1]-} == b ]] && FR[-1]=() ;;
          (\(\() st=AF ;;
        esac
        continue ;;
    esac
    q=${(Q)t}
    # An assignment to a prompt variable or to the options table.
    [[ $q == (PS[0-4]|PROMPT(|[2-4])|RPROMPT(|2)|RPS[12]|SPROMPT|PROMPT_COMMAND|PROMPT_EOL_MARK|options(|\[*\]))(|+)=* ]] && pend "$t"
    if (( wr )); then wrtok; continue; fi
    if (( fd )); then
      (( ${#c6w} )) && C6A+=( "$t" )
      (( ${#vn} )) && vnarg
      (( pp )) && [[ $q == -[A-Za-z]#P[A-Za-z]# || $q == -*[\$\`]* ]] && pend print
      [[ $q == -(exec|execdir|ok|okdir) ]] && fexstart
      (( nargs++ ))
      continue
    fi
    # A command position: an assignment, a keyword or the command word.
    if [[ $t == [A-Za-z_][A-Za-z0-9_]#(|\[*\])(|+)=* ]]; then
      kwok=0
      nm=${${t%%[\[+=]*}:l}; tb=0
      if [[ $nm == ((dis_|)(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands) ]]; then
        tb=1
        # Only a plain functions[NAME]=BODY keeps its reading (its body is
        # judged as code); any other assignment to these tables -> NAME.
        [[ $nm == functions && $t == [^=]#\[*\]* ]] || pend "$t"
        # A table entry names a command (a function, alias or path): a later
        # heredoc read by that name is code; any other spelling: every one.
        b=${${t#*\[}%%\]*}
        if [[ $t == [^=]#\[*\]* && $nm != *galiases ]] && ! nonlit "$b"; then FNS[${(Q)b}]=1; else FX=1; fi
      fi
      if [[ $t == *=\( ]]; then st=AR; continue; fi
      (( tb )) && jl "${(Q)${t#*=}}" l $(( dp + 1 ))
      continue
    fi
    [[ $t == \(\(* ]] && continue
    if (( fnk )); then if nonlit "$t"; then FX=1; else FNS[$q]=1; fi; continue; fi
    nonlit "$t" && hit "$t"
    if [[ -n ${KW[$t]-} ]]; then
      if (( kwok )); then
        case $t in
          (for|select|foreach) st=FN; (( cx++ )); kwok=0 ;;
          (case) st=CW; (( cx++ )); kwok=0 ;;
          (if|while|until) (( cx++ )); kwok=1 ;;
          (then|do|else|elif|\!|coproc) kwok=1 ;;
          (fi|done|end) (( cx > 0 )) && (( cx-- )); kwok=0 ;;
          (esac) [[ ${FR[-1]-} == c ]] && FR[-1]=(); (( cx > 0 )) && (( cx-- )); kwok=0 ;;
          (function) fnk=1; kwok=0 ;;
          (*) kwok=0 ;;
        esac
        continue
      fi
      # A keyword spelling where the shell reads a command word (bash) or
      # still a keyword (zsh, after a redirection): every later word is
      # judged.
      fd=1; wr=1; kwok=0
      continue
    fi
    fd=1; kwok=0; nargs=0; scw=$q
    [[ $q == \[\[ ]] && continue
    [[ $q == *\{\}* ]] && pend "$t"
    (( ${#RSI} )) && rsc "$q"
    b=${${q:t}:l}
    [[ -n ${FNS[$q]-} ]] && pcr=1
    [[ -n ${C6[$b]-} ]] && { c6w=$b; C6A=() }
    [[ $b == print ]] && pp=1
    [[ $b == (typeset|declare|local|export|readonly|integer|float|read|vared|getopts|zparseopts|print|printf|hash) ]] && { vn=$b; vnv=0 }
    [[ -n ${WR[$b]-} ]] && { wr=1; pcr=1; lwt=$t; wrstart "$b" }
  done
  endsc
  endpipe
  return 0
}
jl "$MK_NM_V" l 0 1
[[ -n $PEND ]] && hit "$PEND"
print -r -- OK
'
_MK_GS_ZSH=""; _MK_GS_NM_OUT=""; _MK_GS_NM_MODE=""; _MK_GS_NM_WORD=""; _MK_GS_NM_CMD=""; _MK_GS_DEL_NMA=0
# _mk_gs_zsh_ok -- zsh is there: sets _MK_GS_ZSH once (the path of mk_zsh_path,
# else the sentinel none) and succeeds only for an absolute executable path; a
# relative name (none) would be looked up in the cwd or on PATH.
_mk_gs_zsh_ok() {
  if [ -z "$_MK_GS_ZSH" ]; then
    _MK_GS_ZSH="$(mk_zsh_path)" || _MK_GS_ZSH=none
  fi
  case "$_MK_GS_ZSH" in
    /*) [ -x "$_MK_GS_ZSH" ] ;;
    *) return 1 ;;
  esac
}
# _mk_gs_nm_zsh VIEW -- the zsh judgement of VIEW: 0 with _MK_GS_NM_OUT OK or
# the word, 1 when zsh cannot judge it (no zsh: /bin/zsh, else the one on
# PATH; a failure, BIG or any other output).
_mk_gs_nm_zsh() {
  local out tab="	"
  _MK_GS_NM_OUT=""
  _mk_gs_zsh_ok || return 1
  out="$(MK_NM_V="$1" LC_ALL=C "$_MK_GS_ZSH" -f -c "$_MK_GS_NM_ZSH" 2>/dev/null)" || return 1
  case "$out" in
    OK) _MK_GS_NM_OUT=OK ;;
    NAME"$tab"?*) _MK_GS_NM_OUT="${out#NAME"$tab"}" ;;
    *) return 1 ;;
  esac
  return 0
}
# _mk_gs_nm_need VIEW -- VIEW needs the NAME judgement (no process): it
# holds a byte a non-literal word or code inside a word needs ($ backquote
# * ? [ { ( ~ = # ^ < >), a quote or backslash (a name may be glued from
# quoted pieces), or a word that a rule of fix round 4 or 5 judges without
# such a byte: a shell, su, runuser, xargs, parallel, source, a . command,
# sudo, doas, a command that changes the lexing, print, tmux, screen, hash,
# a table of aliases, functions or commands (any letter case, after a /).
_mk_gs_nm_need() {
  case "$1" in *[\$\`\*\?\[\{\(~=\#^\<\>\"\'\\]*) return 0 ;; esac
  local LC_ALL=C nc=0 rc re='(^|[[:space:];|&)/])(sh|bash|zsh|dash|ksh|fish|csh|tcsh|mksh|ash|yash|su|runuser|rbash|ksh93|pdksh|oksh|loksh|posh|doas|hash|xargs|gxargs|parallel|source|sudo|setopt|unsetopt|set|emulate|shopt|alias|unalias|enable|disable|zmodload|autoload|bindkey|print|tmux|screen|(dis_)?(aliases|galiases|saliases|functions)|bash_aliases|bash_cmds|commands)($|[[:space:];|&)])|(^|[;|&][[:space:]]*)[.][[:space:]]'
  shopt -q nocasematch && nc=1
  shopt -s nocasematch
  [[ $1 =~ $re ]]; rc=$?
  [ "$nc" = 1 ] || shopt -u nocasematch
  return "$rc"
}
# _mk_gs_nm_set CMD -- the hook's one NAME judgement, on the command as it
# came (heredoc bodies and quoting are read by the lexer): a NAME word waits
# in _MK_GS_NM_WORD for _mk_gs_del_name_deny, and _mk_gs_del_hit judges no
# NAME on any view (_MK_GS_NM_MODE off). When zsh cannot judge, every view
# goes to the awk scan, as in v2 (_MK_GS_NM_MODE awk). The zsh run itself
# waits (0.8.8; _MK_GS_NM_MODE lazy, the command in _MK_GS_NM_CMD) until the
# verdict needs it: _mk_gs_nm_resolve.
_mk_gs_nm_set() {
  local LC_ALL=C
  _MK_GS_NM_MODE=off; _MK_GS_NM_CMD=""
  # (Past the bound the command is denied as too large; the awk judges.)
  [ "${#1}" -le "${MK_GS_MAX_CHARS:-65536}" ] || { _MK_GS_NM_MODE="awk"; return 0; }
  _mk_gs_nm_need "$1" || return 0
  # No zsh (the lookup of _mk_gs_nm_zsh): the awk at once, as before.
  _mk_gs_zsh_ok || { _MK_GS_NM_MODE="awk"; return 0; }
  _MK_GS_NM_MODE=lazy; _MK_GS_NM_CMD="$1"
  return 0
}
# _mk_gs_nm_resolve -- the waiting judgement of _mk_gs_nm_set, run once
# (mode lazy only): mode off with the NAME word, or mode awk when zsh cannot
# judge the command (BIG, a failure), exactly what the judgement at once set.
# Called by _mk_gs_del_hit before it reads the mode of a view that needs the
# judgement, and before _mk_gs_del_name_deny. Until then a deny comes from a
# rule that reads neither the mode nor the word, or from _mk_gs_del_hit on a
# view that does not need the judgement (the same path in every mode).
_mk_gs_nm_resolve() {
  [ "$_MK_GS_NM_MODE" = lazy ] || return 0
  local LC_ALL=C
  _MK_GS_NM_MODE=off
  if _mk_gs_nm_zsh "$_MK_GS_NM_CMD"; then
    [ "$_MK_GS_NM_OUT" = OK ] || _MK_GS_NM_WORD="$_MK_GS_NM_OUT"
  else
    _MK_GS_NM_MODE="awk"
  fi
  _MK_GS_NM_CMD=""
  return 0
}
_MK_GS_DEL_SCR=""; _MK_GS_DEL_INIT=0; _MK_GS_DEL_WHY=""; _MK_GS_DEL_WORD=""
_MK_GS_DEL_PWHY=""; _MK_GS_DEL_PWORD=""; _MK_GS_DEL_LEAD=""
# _mk_gs_del_lead CMD -- the lead word of CMD into _MK_GS_DEL_LEAD (0.8.6;
# none: empty). CMD is the command as the hook receives it, before any view
# is made. It has a lead word T when it begins, byte for byte, with `cd`, one
# space and T, where T is a spelling of the project root, or one followed by
# /.claude/worktrees/<lane> (one component, not . or ..), and T is followed
# (after at most one space) by ; && or a newline. Nothing stands before that
# cd, so T is its target and no other command's operand. T holds only bytes
# the shell reads literally (a root with any other byte has no lead word).
# Only the first 2048 bytes are read: a cut T fails the awk's word test.
_mk_gs_del_lead() {
  local LC_ALL=C h r t rest lane nl='
'
  _MK_GS_DEL_LEAD=""
  case "$1" in 'cd /'*) ;; *) return 0 ;; esac
  h="${1:0:2048}"
  for r in "${MK_ROOT:-}" "${_MK_GS_PROOT:-}"; do
    case "$r" in /?*) ;; *) continue ;; esac
    case "$r" in *[!A-Za-z0-9_./@%+,:-]*) continue ;; esac
    case "$h" in "cd $r"*) ;; *) continue ;; esac
    t="$r"; rest="${h#"cd $r"}"
    case "$rest" in
      /.claude/worktrees/*)
        lane="${rest#/.claude/worktrees/}"; lane="${lane%%[!A-Za-z0-9_.@%+,:-]*}"
        case "$lane" in ''|.|..) continue ;; esac
        t="$r/.claude/worktrees/$lane"; rest="${rest#"/.claude/worktrees/$lane"}" ;;
    esac
    case "$rest" in
      ';'*|' ;'*|'&&'*|' &&'*|"$nl"*|" $nl"*) _MK_GS_DEL_LEAD="$t"; return 0 ;;
    esac
  done
  return 0
}
_MK_GS_DEL_MID=""; _MK_GS_DEL_MIDN=0
# _mk_gs_del_mid CMD -- the cds in the middle of CMD that are excused (0.8.7
# R2) into _MK_GS_DEL_MID, one line "K T" each in order (T the target, K the
# number of the awk's separator words before that cd: one per ; & < > and
# line end), and their number into _MK_GS_DEL_MIDN. CMD as for
# _mk_gs_del_lead. The lead rule, extended: a cd T (T a root or lane root
# spelling as _mk_gs_del_lead reads them) is excused when it is a whole
# simple command, `cd T` with at most one space before and after, after ;
# && or a newline and before one of them or the end of CMD, and all of CMD
# before it is plain: the bytes, the word list, the `.` command and the
# PATH/ENV test of the heredoc rule (dirty() in _MK_GS_BODY_AWK), and no <<,
# no & that is not part of &&, no & next to < or >, no simple command that
# ends in < or >, and no first word with a = (an assignment: R1 was
# dropped). The scan stops at the first text that is not plain, so text
# after an excused cd may hold anything. It also stops (Task 11b) at an
# empty simple command (two separators in a row: ;; ;& or a blank line) and
# at a simple command whose first word is a reserved word or precommand, so
# an excused cd is always one the shell runs at that point, at top level.
# Only the first 2048 bytes and the first 64 simple commands are read.
# Invariant: the excuse only takes the target word out of judgement; it never
# assumes the cd ran. If it does not run, the shell stays in a directory the
# gate has already judged (the payload cwd, or an earlier strict cd's target),
# and every relative word is judged the same either way. No rule may treat
# the cwd as the root after an excused cd.
# The awk excuses the e-th run `separator cd T separator` with T one of
# these targets only when it is the e-th line here, K and T both.
_mk_gs_del_mid() {
  local LC_ALL=C h p s pc q r t x y n lane last end=0 k=0 i=0 nl='
' tab='	' re='[^A-Za-z0-9_](alias|unalias|function|hash|enable|builtin|command|exec|eval|source|export|typeset|declare|set|setopt|shopt|trap|ln)[^A-Za-z0-9_]'
  _MK_GS_DEL_MID=""; _MK_GS_DEL_MIDN=0
  h="${1:0:2048}"
  case "$h" in *[\;\&"$nl"]cd\ /*|*[\;\&"$nl"]\ cd\ /*) ;; *) return 0 ;; esac
  # The plain bytes, then the cuts: << and & next to < or >.
  p="${h%%[!A-Za-z0-9_ "$tab"./@%+,:;&<>=*?"$nl"-]*}"
  [ "$p" = "$1" ] && end=1
  s="${p%%<<*}"; s="${s%%[<>]&*}"; s="${s%%&[<>]*}"
  [ "$s" = "$p" ] || end=0
  # One simple command per pass, up to its separator (n: its separator
  # words, && two, ; and a newline one; a lone & ends the scan), at most 64
  # of them. Every step is linear: no ${x//...} and no ${x#*...} (quadratic
  # in bash 3.2).
  while :; do
    pc="${s%%[;&"$nl"]*}"; s="${s:${#pc}}"
    case "$s" in
      '') last=1 n=0 ;;
      '&&'*) last=0 n=2 ;;
      '&'*) last=1 n=0 end=0 ;;
      *) last=0 n=1 ;;
    esac
    # A separator right after the separator (;; ;& ;| &&&), or a cut right
    # after it (the next byte is unknown): stop here.
    if [ "$last" = 0 ]; then
      case "${s:$n:1}" in ';'|'&') last=1 end=0 ;; '') [ "$end" = 1 ] || last=1 ;; esac
    fi
    case "$pc" in *[!\ "$tab"]*) ;; *) break ;; esac
    t=""; q="${pc#' '}"; q="${q%' '}"
    case "$q" in
      'cd /'*)
        for r in "${MK_ROOT:-}" "${_MK_GS_PROOT:-}"; do
          case "$r" in /?*) ;; *) continue ;; esac
          case "$r" in *[!A-Za-z0-9_./@%+,:-]*) continue ;; esac
          case "$q" in
            "cd $r") t="$r" ;;
            "cd $r/.claude/worktrees/"*)
              lane="${q#"cd $r/.claude/worktrees/"}"
              case "$lane" in ''|.|..|*[!A-Za-z0-9_.@%+,:-]*) ;; *) t="$r/.claude/worktrees/$lane" ;; esac ;;
          esac
          [ -z "$t" ] || break
        done ;;
    esac
    if [ -n "$t" ]; then
      # (The first piece is the lead rule's: no separator stands before it.)
      if [ "$i" -gt 0 ] && { [ "$last" = 0 ] || [ "$end" = 1 ]; }; then
        _MK_GS_DEL_MID="$_MK_GS_DEL_MID$k $t$nl"; _MK_GS_DEL_MIDN=$((_MK_GS_DEL_MIDN + 1))
      fi
    else
      [[ " $pc " =~ $re ]] && break
      case " $pc " in *[\ "$tab"].[\ "$tab"]*|*[Pp][Aa][Tt][Hh]*|*ENV*) break ;; esac
      # No first word with a = or that is a reserved word or precommand, no
      # < or > at the end.
      x="${pc%%[! "$tab"]*}"; x="${pc:${#x}}"; x="${x%%[ "$tab"]*}"
      case "$x" in
        *=*|if|then|else|elif|fi|for|while|until|do|done|case|'esac'|select|coproc|time|function|'{'|'}'|'!'|'[['|'(('|\
        noglob|nocorrect|builtin|command|exec|nohup|repeat|foreach|-) break ;;
      esac
      x="$pc"
      while case "$x" in *[\ "$tab"]) ;; *) false ;; esac; do x="${x%?}"; done
      case "$x" in *[\<\>]) break ;; esac
      # Each < and > is a separator word of the awk.
      x="$pc"
      while :; do
        y="${x%%[<>]*}"
        [ "${#y}" = "${#x}" ] && break
        k=$((k + 1)); x="${x:${#y}+1}"
      done
    fi
    [ "$last" = 1 ] && break
    s="${s:$n}"; k=$((k + n)); i=$((i + 1))
    [ "$i" -lt 64 ] || break
  done
  return 0
}
# _mk_gs_del_scr -- once: the session scratchpad spellings (lib/temp.sh,
# physical and logical) into _MK_GS_DEL_SCR. A failing lookup leaves none.
_mk_gs_del_scr() {
  [ "$_MK_GS_DEL_INIT" = 1 ] && return 0
  _MK_GS_DEL_INIT=1
  # shellcheck source-path=SCRIPTDIR source=lib/temp.sh
  . "$MK_LIB_DIR/temp.sh" 2>/dev/null || return 0
  mk_temp_init "${PAYLOAD:-}" 2>/dev/null || return 0
  [ -n "${MK_TEMP_SESSION_DIR:-}" ] || return 0
  _MK_GS_DEL_SCR="$MK_TEMP_SESSION_DIR/scratchpad"
  if [ -n "${MK_TEMP_ROOT_LOGICAL:-}" ]; then
    _MK_GS_DEL_SCR="$_MK_GS_DEL_SCR
$MK_TEMP_ROOT_LOGICAL/$MK_TEMP_SLUG/$MK_TEMP_SESSION_ID/scratchpad"
  fi
  return 0
}
# _mk_gs_del_body VIEW -- the text the delete gate judges for VIEW, into
# _MK_GS_DEL_BODY (0.8.6): VIEW without the bodies of the heredocs that are
# provably not shell text; VIEW itself when there is none, or on any doubt.
# A body is dropped (its end line stays) only when all of this holds:
# - the opener line holds one `<<`, followed (after at most one blank) by a
#   quoted tag of letters, digits and underscores ('TAG' or "TAG": the shell
#   expands nothing in the body), and no `<<-` or `<<<`;
# - the simple command that holds it (from the line start, or after the last
#   `;` or `&&`) is exactly `python3`, `python` or `node`, alone or with `-`,
#   and nothing follows the tag. So the body is a program read by an
#   interpreter, wherever that command stands (a loop, a group). A body that
#   `cat` writes to a file is judged: the same command can run that file in
#   too many spellings (`sh x.s[h]`, `make`, a loop that names it earlier);
# - all shell text before it (body lines aside) is plain: only letters,
#   digits, blanks and `_ . / @ % + , : ; & < > = * ? -` (so no quote,
#   backslash, backquote, `#`, `$`, `|`, `~`, `!` and no bracket of any kind:
#   one of those can make the opener line a comment, a string, an arithmetic
#   or subscript text where `<<` is a shift (`$[ 1 +`, `a[1 +`), and the
#   "body" real commands), none of the words alias unalias function hash
#   enable builtin command exec eval source export typeset declare set
#   setopt shopt trap ln, no `.` command, no `PATH` in any letter case (zsh
#   ties `path` to it) or `ENV` (they can make the name python3 something
#   else), and no heredoc that did not qualify;
# - a line that is exactly the tag ends it (no end line: nothing is dropped).
# Only the delete gate reads this text; every other gate reads the view.
# shellcheck disable=SC2016  # an awk program
_MK_GS_BODY_AWK='
function dirty(s) {
  if (s ~ /[^A-Za-z0-9_ \t.\/@%+,:;&<>=*?-]/) return 1
  if ((" " s " ") ~ /[^A-Za-z0-9_](alias|unalias|function|hash|enable|builtin|command|exec|eval|source|export|typeset|declare|set|setopt|shopt|trap|ln)[^A-Za-z0-9_]/) return 1
  if ((" " s) ~ /[ \t;&]\.[ \t]/) return 1
  if (index(toupper(s), "PATH") > 0 || index(s, "ENV") > 0) return 1
  return 0
}
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
# The tag of a qualifying opener line, "" if the line does not qualify.
function opener(l,   i, pre, rest, t, c, j, k) {
  i = index(l, "<<")
  rest = substr(l, i + 2)
  if (index(rest, "<") > 0) return ""
  pre = substr(l, 1, i - 1)
  if (!match(rest, /^[ \t]?(\047[A-Za-z0-9_]+\047|"[A-Za-z0-9_]+")/)) return ""
  t = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
  sub(/^[ \t]/, "", t); t = substr(t, 2, length(t) - 2)
  if (dirty(pre) || dirty(rest)) return ""
  c = pre
  for (;;) {
    j = index(c, ";"); k = index(c, "&&")
    if (j == 0 && k == 0) break
    if (j > 0 && (k == 0 || j < k)) c = substr(c, j + 1); else c = substr(c, k + 2)
  }
  c = trim(c); rest = trim(rest)
  if (c ~ /^(python3|python|node)([ \t]+-)?$/ && rest == "") return t
  return ""
}
{
  if (inb) { if ($0 == tag) { inb = 0; print }; next }
  if (!off) {
    if (index($0, "<<") > 0) {
      tag = opener($0)
      if (tag == "") off = 1; else inb = 1
    } else if (dirty($0)) off = 1
  }
  print
}
END { if (inb) exit 3 }'
_MK_GS_DEL_BODY=""
_mk_gs_del_body() {
  local out
  _MK_GS_DEL_BODY="$1"
  case "$1" in *'<<'*) ;; *) return 0 ;; esac
  out="$(printf '%s\n' "$1" | LC_ALL=C awk "$_MK_GS_BODY_AWK" 2>/dev/null && printf x)" || return 0
  case "$out" in *x) ;; *) return 0 ;; esac
  out="${out%x}"; _MK_GS_DEL_BODY="${out%
}"
  return 0
}
# _mk_gs_del_run VIEW -- the awk's one line: OK, or HIT<TAB>WHY<TAB>WORD.
_mk_gs_del_run() {
  printf '%s\n' "$1" | MK_D_NM="$_MK_GS_DEL_NMA" MK_D_ROOTS="${MK_ROOT:-}
${_MK_GS_PROOT:-}" MK_D_LEAD="$_MK_GS_DEL_LEAD" MK_D_MID="$_MK_GS_DEL_MID" MK_D_MIDN="$_MK_GS_DEL_MIDN" MK_D_SCR="$_MK_GS_DEL_SCR" MK_D_CWDS="$_MK_GS_CWD
${_mk_gs_pcwd:-}" LC_ALL=C awk "$_MK_GS_DEL_AWK"
}
_mk_gs_del_hit() {
  local view="$1" out tab="	" tr=1 nmm="${_MK_GS_NM_MODE:-zsh}"
  # Prefilter (no process; a superset of the awk's trigger). The awk drops
  # quotes and backslashes and splits on blanks and ; | & < > ( ) =; a trigger
  # name stands as a whole word there (after one of those, a / or a !, as the
  # awk drops the ! of the zsh disown &!; and before one). Without a quote or
  # backslash the same boundaries are used here; with one, a name may be
  # glued from quoted pieces (r''m), so the names are
  # matched as substrings with quote characters allowed between the letters
  # (no ${//} stripping: quadratic on a 64 KiB view in bash 3.2).
  # The literal command word rule (0.8.7 Task 10c, NAME) needs a byte a
  # non-literal word or code inside a word needs ($ backquote * ? [ { ( ~ =
  # # ^ < >): such a view is judged by zsh (_mk_gs_nm_zsh; mode zsh, the
  # default) or by the awk (mode awk, the fallback); in mode off (the hook,
  # which judges NAME once, _mk_gs_nm_set) not here. Any other view keeps
  # this no-process path. In mode lazy (the hook's judgement still waits) a
  # view that needs it resolves it first (_mk_gs_nm_resolve: off or awk).
  # shellcheck disable=SC2016  # a regex, not an expansion
  local LC_ALL=C re Q='' nm='' b1='(^|[[:space:];|&<>()=/`!])' b2='($|[[:space:];|&<>()=`${])'
  if [ "$nmm" != off ] && _mk_gs_nm_need "$view"; then
    [ "$nmm" = lazy ] && { _mk_gs_nm_resolve; nmm="$_MK_GS_NM_MODE"; }
    [ "$nmm" = off ] || nm=1
  fi
  case "$view" in
    *'"'*|*"'"*|*\\*)
      b1=''; b2=''; Q='["'"'"'\\$]*'
      re="[rR]${Q}[mM]|[mM]${Q}[vV]|[rR]${Q}[sS]${Q}[yY]${Q}[nN]${Q}[cC]|[uU]${Q}[nN]${Q}[lL]${Q}[iI]${Q}[nN]${Q}[kK]|[sS]${Q}[hH]${Q}[rR]${Q}[eE]${Q}[dD]" ;;
    *) re="${b1}[gG]?([rR][mM]|[mM][vV]|[rR][sS][yY][nN][cC]|[rR][mM][dD][iI][rR]|[uU][nN][lL][iI][nN][kK]|[sS][hH][rR][eE][dD])${b2}" ;;
  esac
  if ! [[ $view =~ $re ]]; then
    tr=0
    case "$view" in
      *'"'*|*"'"*|*\\*) re="-${Q}[dD]${Q}[eE]${Q}[lL]${Q}[eE]${Q}[tT]${Q}[eE]"; [[ $view =~ $re ]] && tr=2 ;;
      *-delete*) tr=2 ;;
    esac
    if [ "$tr" = 2 ]; then
      re="${b1}[gG]?[fF]${Q}[iI]${Q}[nN]${Q}[dD]${b2}"
      if [[ $view =~ $re ]]; then tr=1; else tr=0; fi
    fi
  fi
  if [ "$tr" = 0 ]; then
    [ -n "$nm" ] || return 1
    if [ "$nmm" = zsh ] && _mk_gs_nm_zsh "$view"; then
      [ "$_MK_GS_NM_OUT" = OK ] && return 1
      _MK_GS_DEL_WHY=NAME; _MK_GS_DEL_WORD="$_MK_GS_NM_OUT"
      return 0
    fi
    nmm="awk"
  fi
  # The awk scans NAME itself only in the fallback (v2's nmscan).
  _MK_GS_DEL_NMA=0; [ "$nmm" = awk ] && [ -n "$nm" ] && _MK_GS_DEL_NMA=1
  out="$(_mk_gs_del_run "$view")" || return 2
  case "$out" in
    HIT"$tab"OUTSIDE"$tab"*|HIT"$tab"CWD"$tab"*|HIT"$tab"PIPE"$tab"*)
      # The scratchpad trees may excuse these: look them up (once), judge again.
      if [ "$_MK_GS_DEL_INIT" = 0 ]; then
        _mk_gs_del_scr
        out="$(_mk_gs_del_run "$view")" || return 2
      fi ;;
  esac
  # With a trigger, NAME comes after every other class but CWD (as in v2).
  if [ "$nmm" = zsh ] && [ -n "$nm" ]; then
    case "$out" in
      OK|HIT"$tab"CWD"$tab"*)
        if _mk_gs_nm_zsh "$view"; then
          [ "$_MK_GS_NM_OUT" = OK ] || out="HIT${tab}NAME${tab}$_MK_GS_NM_OUT"
        else
          _MK_GS_DEL_NMA=1
          out="$(_mk_gs_del_run "$view")" || return 2
        fi ;;
    esac
  fi
  case "$out" in
    OK) return 1 ;;
    HIT"$tab"*"$tab"*)
      out="${out#HIT"$tab"}"
      _MK_GS_DEL_WHY="${out%%"$tab"*}"
      _MK_GS_DEL_WORD="${out#*"$tab"}"
      case "$_MK_GS_DEL_WHY" in EXPANSION|OUTSIDE|BARE|CWD|PIPE|NAME) ;; *) return 2 ;; esac
      [ -n "$_MK_GS_DEL_WORD" ] || return 2
      return 0 ;;
  esac
  return 2
}
# _mk_gs_del_deny -- the deny for the first hit kept by _mk_gs_cfg_set (none:
# nothing happens). A NAME hit waits for _mk_gs_del_name_deny.
_mk_gs_del_deny() {
  case "$_MK_GS_DEL_PWHY" in
    ''|NAME) return 0 ;;
    EXPANSION) deny "$(mk_msg GS_DEL_EXPANSION "$_MK_GS_DEL_PWORD")" ;;
    OUTSIDE) deny "$(mk_msg GS_DEL_OUTSIDE "$_MK_GS_DEL_PWORD")" ;;
    BARE) deny "$(mk_msg GS_DEL_BARE "$_MK_GS_DEL_PWORD")" ;;
    CWD) deny "$(mk_msg GS_DEL_CWD "$_MK_GS_DEL_PWORD")" ;;
    *) deny "$(mk_msg GS_DEL_PIPE "$_MK_GS_DEL_PWORD")" ;;
  esac
}
# _mk_gs_del_name_deny -- the deny for a kept NAME hit (0.8.7 Task 10c). It
# runs last, after every other rule of this hook, so a command that another
# rule denies keeps that rule's reason.
_mk_gs_del_name_deny() {
  [ -z "$_MK_GS_NM_WORD" ] || deny "$(mk_msg GS_DEL_NAME "$_MK_GS_NM_WORD")"
  [ "$_MK_GS_DEL_PWHY" = NAME ] || return 0
  deny "$(mk_msg GS_DEL_NAME "$_MK_GS_DEL_PWORD")"
}
# --- DEL-GATE END -----------------------------------------------------------
# _mk_gs_del_set TEXT FIRST -- the delete gate on TEXT.
_mk_gs_del_set() {
  local src
  _mk_gs_del_hit "$1"; src=$?
  [ "$src" = 2 ] && deny "$(mk_msg GS_TOO_LARGE "$2")"
  # Not denied yet: a later view may hit the old config gate or the settings
  # gate, and those texts win; the first new hit is denied after every view.
  # A NAME hit gives way to a later view's hit of another class (0.8.7).
  if [ "$src" = 0 ] && { [ -z "$_MK_GS_DEL_PWHY" ] || { [ "$_MK_GS_DEL_PWHY" = NAME ] && [ "$_MK_GS_DEL_WHY" != NAME ]; }; }; then
    _MK_GS_DEL_PWHY="$_MK_GS_DEL_WHY"; _MK_GS_DEL_PWORD="$_MK_GS_DEL_WORD"
  fi
  return 0
}
# _mk_gs_flat TEXT -- the flat view of TEXT on stdout (rc 1: cannot be made).
_mk_gs_flat() {
  local fv="$1"
  # A word made only of blank/empty quote pairs becomes MKQ before flattening
  # (the flat view would turn it into blanks and a bare redirect operator
  # would then consume the command word).
  case "$1" in
    *'"'*|*"'"*) fv="$(printf '%s' "$1" | LC_ALL=C sed -E "$_MK_GS_MKQ_SED"; printf x)" && fv="${fv%x}" || fv="$1" ;;
  esac
  command -v mk_careful_flat >/dev/null 2>&1 || return 1
  mk_careful_flat "$fv" 2>/dev/null
}
# _mk_gs_cfg_set VIEW FIRST [nodel] -- the config gate, then the settings gate (its
# bounds are checked first; a settings write is named as such even when the
# config gate also hits, as a $HOME/.claude word does), then the plugin gate.
_mk_gs_cfg_set() {
  local rc src
  # An escape in $'...' that can spell a path byte, or an unknown $PWD, in a
  # command that does not only read: unparsed (the link checks cannot judge it).
  _mk_gs_linkview "$1" || _mk_gs_ro "$1" || deny "$(mk_msg GS_TOO_LARGE "$2")"
  _mk_gs_cfg_hit "$1"; rc=$?
  [ "$rc" = 2 ] && deny "$(mk_msg GS_TOO_LARGE "$2")"
  _mk_gs_set_hit "$1"; src=$?
  [ "$src" = 2 ] && deny "$(mk_msg GS_TOO_LARGE "$2")"
  [ "$src" = 0 ] && deny "$(mk_msg GS_SETTINGS_EDIT "$2")"
  [ "$rc" = 0 ] && deny "$(mk_msg GS_CONFIG_EDIT "$2")"
  [ "$src" = 3 ] && deny "$(mk_msg GS_SETTINGS_EDIT "$2")"
  # The coarse delete/move gate (0.8.5): after the settings and old config
  # denies, before the plugin gate. With NODEL the caller runs it itself, on
  # the view without its non-shell heredoc bodies (_mk_gs_del_body).
  [ "${3:-}" = nodel ] || _mk_gs_del_set "$1" "$2"
  _mk_gs_plug_hit "$1"; src=$?
  [ "$src" = 2 ] && deny "$(mk_msg GS_TOO_LARGE "$2")"
  [ "$src" = 0 ] && deny "$(mk_msg GS_PLUGIN_EDIT "$2")"
  return 0
}
# The flat view undoes quoting (careful.sh); a lib that does not load or a
# view that cannot be made fails closed.
# A backslash-newline (an odd backslash run at a line's end) may be a blank,
# not a command break (`mv -t /tmp/x \<NL>$PWD`), but not where bash does
# not read it so (a # comment, single quotes, a heredoc body): the command is
# judged as written AND with the lines joined, and denied if either hits.
_mk_gs_rule3() {
  local out
  _mk_gs_del_lead "$1"
  _mk_gs_del_mid "$1"
  _mk_gs_rule3_one "$1"
  # shellcheck disable=SC1003  # a lone backslash
  case "$1" in
    *'\'"$_MK_GS_NL"*)
      # shellcheck disable=SC2016  # an awk program
      out="$(printf '%s' "$1" | LC_ALL=C awk '{ if (match($0, /\\+$/) && RLENGTH % 2 == 1) printf "%s", substr($0, 1, length($0) - 1); else print }' 2>/dev/null && printf x)" || deny "$(mk_msg GS_WINDOW_REQUEST "$1")"
      case "$out" in *x) ;; *) deny "$(mk_msg GS_WINDOW_REQUEST "$1")" ;; esac
      _mk_gs_rule3_one "${out%x}" ;;
  esac
}
_mk_gs_rule3_one() {
  local view="$1" first flat out line seg rc dv nd=""
  # The first line, by sed: ${view%%<newline>*} on a 64 KiB view took 0.6 s
  # under a UTF-8 locale (bash 3.2).
  first="$(printf '%s\n' "$view" | sed -n 1p)"
  [ "${#view}" -le "$MK_GS_MAX_CHARS" ] || deny "$(mk_msg GS_TOO_LARGE "$first")"
  if _mk_gs_win_hit "$view"; then deny "$(mk_msg GS_WINDOW_REQUEST "$first")"; fi
  if _mk_gs_ss_hit "$view"; then deny "$(mk_msg GS_SESSION_START "$first")"; fi
  # The delete gate reads the view without its non-shell heredoc bodies
  # (0.8.6); when that text differs it is judged apart, below.
  _mk_gs_del_body "$view"; dv="$_MK_GS_DEL_BODY"
  [ "$dv" = "$view" ] || nd=nodel
  _mk_gs_cfg_set "$view" "$first" "$nd"
  flat="$(_mk_gs_flat "$view")" || deny "$(mk_msg GS_WINDOW_REQUEST "$first")"
  # (A flat view equal to the view was checked just above. The command
  # substitution drops a newline at the end, which changes no line and no
  # word: a view that differs from its flat view only by that one, as every
  # joined view does, is not judged twice. 0.8.6.)
  if [ "$flat" != "$view" ] && [ "$flat$_MK_GS_NL" != "$view" ]; then
    if _mk_gs_win_hit "$flat"; then deny "$(mk_msg GS_WINDOW_REQUEST "$first")"; fi
    if _mk_gs_ss_hit "$flat"; then deny "$(mk_msg GS_SESSION_START "$first")"; fi
    _mk_gs_cfg_set "$flat" "$first" "$nd"
  fi
  if [ -n "$nd" ]; then
    _mk_gs_del_set "$dv" "$first"
    flat="$(_mk_gs_flat "$dv")" || deny "$(mk_msg GS_WINDOW_REQUEST "$first")"
    if [ "$flat" != "$dv" ] && [ "$flat$_MK_GS_NL" != "$dv" ]; then _mk_gs_del_set "$flat" "$first"; fi
  fi
  if [ "${MK_REMOTE_ENABLED:-0}" = 1 ]; then
    if command -v mk_remote_scan >/dev/null 2>&1; then
      MK_REMOTE_NO_EXEMPT=1
      if out="$(mk_remote_scan "$view" 2>/dev/null)"; then
        line="${out%%$'\n'*}"
        seg="${line#*$'\t'}"; seg="${seg#*$'\t'}"
        case "$line" in unparsed*) seg="" ;; esac
        [ -n "$out" ] && { _mk_gs_del_deny; deny "$(mk_msg GS_REMOTE "${seg:-$first}")"; }
      else
        _mk_gs_del_deny; deny "$(mk_msg GS_REMOTE "$first")"
      fi
    else
      _mk_gs_del_deny; deny "$(mk_msg GS_REMOTE "$first")"
    fi
  fi
}
# shellcheck source-path=SCRIPTDIR source=lib/careful.sh
. "$MK_LIB_DIR/careful.sh" 2>/dev/null
if [ "${MK_REMOTE_ENABLED:-0}" = 1 ]; then
  # shellcheck source-path=SCRIPTDIR source=lib/remote.sh
  . "$MK_LIB_DIR/remote.sh" 2>/dev/null
fi
# The literal command word rule judges the command once, as it came (0.8.7
# Task 10c); its deny waits for the end (_mk_gs_del_name_deny), and its zsh
# run until the verdict needs it (0.8.8, _mk_gs_nm_resolve).
_mk_gs_nm_set "$CMD_ORIG"
_mk_gs_rule3 "$CMD_ORIG"
[ "$CMD" = "$CMD_ORIG" ] || _mk_gs_rule3 "$CMD"
_mk_gs_del_deny

# Split into segments on shell separators so `foo && git commit` is inspected
# as its own command, not as an argument to foo. `(`, `)`, `{`, `}` and a
# backtick are ALSO separators here -- not because they terminate a command
# the way `;`/`|`/`&` do, but because splitting on them has the same net
# effect for detection purposes: `( git commit -m x )`, `{ git commit -m x;
# }`, and `` `git commit -m x` `` all reduce to a segment whose first word is
# `git`, with no extra handling needed. `$(...)` is covered too, since its
# `(` and `)` are among the same separator characters (`echo $(git commit -m
# x)` splits into "echo $" and "git commit -m x"). Measured before this fix:
# 7 of 8 phrasings of `git commit -m x` walked straight through denying only
# the bare form -- `( ... )`, `{ ...; }`, `$(...)`, backticks, `if/then`,
# `bash -c`, and `xargs` all allowed. All 8 are covered now (the `bash -c`
# and `xargs` forms need the extra handling above/below, not just the wider
# separator set).
#
# This remains deliberately coarse: it is a guard against the INSTINCTIVE
# violation, not a sandbox. An agent that actively WANTS to evade it --
# invoking git through a variable, a wrapper script, an alias, or an
# interpreter this scan does not special-case -- still can. The point is
# that the accidental "I'll just finish the job" commit is stopped, not that
# every possible indirection is closed.
# shellcheck disable=SC2020  # intentional: each of \n;|&(){}` is meant to
# map to a newline individually (a set-to-set translation), not as a
# multi-char "word" -- the duplicate targets are the point, not a mistake.
# A tr that fails, or prints nothing for a command that is more than
# separators and blanks, denies: an empty list would check no segment.
if ! SEGMENTS="$(printf '%s' "$CMD" | tr '\n;|&(){}`' '\n\n\n\n\n\n\n\n\n')" || ! _mk_gs_trok "$CMD" "$SEGMENTS"; then
  deny "$(mk_msg GS_TOO_LARGE "$(printf '%s\n' "$CMD" | sed -n 1p)")"
fi
_MK_GS_CWC=""  # glob command words already decided (word<TAB>git|gh|empty)

while IFS= read -r SEG; do
  [ -z "$SEG" ] && continue
  # Intentional word splitting to tokenize. This is a heuristic,
  # whitespace-only split, not a real shell parser -- a quoted argument
  # containing a space is mis-tokenized. Accepted gap: under-detection here
  # means a missed deny, never a false deny.
  # shellcheck disable=SC2086
  set -- $SEG
  # `git` must be the COMMAND of this segment, not merely a word inside it --
  # otherwise `echo git commit is a phrase` would be denied (measured: it
  # was, before the COMMAND-position check existed). Skip leading VAR=val
  # assignments, the usual wrapper prefixes, `xargs` (so `echo x | xargs git
  # commit -m` is caught -- measured before this fix: it was not), and a
  # handful of shell keywords that can legitimately precede a command word
  # after the `;`/`(`/`{` split above (`if true; then git commit -m x; fi`
  # splits into a segment starting with `then`, which must be skipped past
  # to reach `git`; measured before this fix: it was not caught).
  while [ $# -gt 0 ]; do
    case "$1" in
      *=*) shift ;;                                  # VAR=val prefix
      env)
        # `env` takes its own options before the command (`env -i git
        # commit`, `env -u HOME git commit`): consume them, including the
        # separate value of the ones that take one, so the command word
        # after them is still found. Accepted gap: `env -S 'git commit'`
        # packs the command into one quoted argument, which this
        # whitespace tokenizer cannot see into (under-detection only).
        shift
        while [ $# -gt 0 ]; do
          case "$1" in
            -u|-C|-P|-S|--unset|--chdir|--split-string) shift 2 2>/dev/null || shift $# ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        ;;
      sudo|nohup|time|command|builtin|xargs) shift ;;  # wrapper prefixes
      then|do|else|elif|'{'|'('|'!') shift ;;         # shell keywords
      *) break ;;
    esac
  done
  [ $# -eq 0 ] && continue
  # set -f: a glob command word (/usr/bin/g?t) whose last component can match
  # git or gh (a case pattern test, no fork) is judged as git or gh when
  # DIR/git or DIR/gh exists (_mk_gs_glob1 on that path only, relative to the
  # cwd and each cd target; more than MK_GS_MAX_GLOB matches: too large);
  # otherwise literally. Case arms (*), *.json)) split into such words, so
  # each distinct word is decided once (_MK_GS_CWC).
  case "$1" in
    *'*'*|*'?'*|*'['*)
      _mk_gs_cw=""
      case "$_MK_GS_CWC" in
        *"$_MK_GS_NL$1	"*) _mk_gs_cw="${_MK_GS_CWC#*"$_MK_GS_NL$1	"}"; _mk_gs_cw="${_mk_gs_cw%%"$_MK_GS_NL"*}" ;;
        *)
          _mk_gs_l="${1##*/}"; _mk_gs_d=""
          case "$1" in */*) _mk_gs_d="${1%/*}/" ;; esac
          for _mk_gs_m in gh git; do
            # shellcheck disable=SC2254  # the word is a pattern on purpose
            case "$_mk_gs_m" in $_mk_gs_l) ;; *) continue ;; esac
            _mk_gs_cd_bases "$CMD" || :
            _mk_gs_glob1 "$_mk_gs_d$_mk_gs_m" "$_mk_gs_bases" || deny "$(mk_msg GS_TOO_LARGE "$SEG")"
            [ -n "$_MK_GS_GLOB" ] && _mk_gs_cw="$_mk_gs_m"
          done
          _MK_GS_CWC="$_MK_GS_CWC$_MK_GS_NL$1	$_mk_gs_cw" ;;
      esac
      if [ -n "$_mk_gs_cw" ]; then shift; set -- "$_mk_gs_cw" "$@"; fi ;;
  esac
  case "$1" in
    git|*/git) shift ;;   # consume `git` itself
    gh|*/gh)
      # GitHub CLI: merging a pull request merges on the remote -- the same
      # authority as `git merge` + `git push`, which a subagent does not
      # have. Read-only forms (`gh pr view`, `gh pr diff`, ...) stay allowed.
      if [ $# -ge 3 ] && [ "$2" = "pr" ] && [ "$3" = "merge" ]; then
        deny "$(mk_msg GS_GH_PR_MERGE "$SEG")"
      fi
      continue
      ;;
    *) continue ;;        # this segment does not run git -- nothing to check
  esac

  # Skip git's global options so `git -C /repo commit` is caught too. The
  # option forms that take a SEPARATE argument (-C dir, -c key=val, and the
  # separated spellings --git-dir <dir>, --work-tree <dir>, --namespace
  # <name>, --config-env <name>=<env>) must consume that argument as well,
  # or the value would be mistaken for the subcommand.
  while [ $# -gt 0 ]; do
    case "$1" in
      -C|-c|--git-dir|--work-tree|--namespace|--config-env) shift 2 2>/dev/null || shift $# ;;
      --git-dir=*|--work-tree=*|--namespace=*|--exec-path=*|-p|--paginate|--no-pager|--bare) shift ;;
      -*) shift ;;
      *) break ;;
    esac
  done
  [ $# -eq 0 ] && continue

  SUBCMD="$1"; shift
  case "$SUBCMD" in
    commit)
      # --dry-run / --short / --porcelain are read-only PREVIEWS of what
      # WOULD be committed -- they create no commit. Whitelisted so a
      # subagent can legitimately inspect its own staged changes before
      # reporting back. Any other form of `commit` is still denied.
      case " $* " in
        *' --dry-run '*|*' --short '*|*' --porcelain '*) continue ;;
      esac
      deny "$(mk_msg GS_COMMIT "$SEG")"
      ;;
    merge)
      deny "$(mk_msg GS_MERGE "$SEG")"
      ;;
    push)
      # No read-only form of push exists -- it always mutates the remote.
      # `git push origin --delete feat` deletes a REMOTE branch, strictly
      # worse than the local `branch -d` already blocked below -- measured
      # before this fix: unrestricted (both plain push and --delete allowed).
      deny "$(mk_msg GS_PUSH "$SEG")"
      ;;
    rebase)
      deny "$(mk_msg GS_REBASE "$SEG")"
      ;;
    revert)
      # Creates a new commit (or leaves a half-applied revert in progress).
      deny "$(mk_msg GS_REVERT "$SEG")"
      ;;
    pull)
      # fetch + merge/rebase into the current branch: can create merge
      # commits or rewrite local history, in every form.
      deny "$(mk_msg GS_PULL "$SEG")"
      ;;
    am)
      # Applies a mailbox of patches as commits.
      deny "$(mk_msg GS_AM "$SEG")"
      ;;
    filter-branch)
      deny "$(mk_msg GS_FILTER_BRANCH "$SEG")"
      ;;
    commit-tree)
      # Plumbing that creates a commit object (the building block of a
      # hand-rolled commit together with update-ref).
      deny "$(mk_msg GS_COMMIT_TREE "$SEG")"
      ;;
    reset)
      # memokit:coder's own rule bans `git reset` outright (not just --hard),
      # so this hook is made to match that claim exactly rather than trying
      # to carve out a "soft reset is harmless" exception it does not grant.
      deny "$(mk_msg GS_RESET "$SEG")"
      ;;
    checkout|switch)
      # A subagent switching to (or creating) ANOTHER branch is the exact
      # violation memokit:coder bans ("checkout <other-branch>"). Restoring a
      # FILE from the index/another ref via the `--` end-of-options marker
      # (`git checkout -- path`, `git checkout HEAD~1 -- path`) does not
      # change what branch HEAD points at, so it is allowed -- a local,
      # reversible, single-file operation a coding agent legitimately needs
      # (e.g. to back out its own failed experiment on one file). Measured
      # before this fix: `git checkout other-branch` was allowed outright.
      HAS_DASHDASH=0
      for ARG in "$@"; do
        [ "$ARG" = "--" ] && HAS_DASHDASH=1
      done
      if [ "$HAS_DASHDASH" -eq 1 ] || [ $# -eq 0 ]; then
        continue
      fi
      deny "$(mk_msg GS_BRANCH_SWITCH "$SEG")"
      ;;
    stash)
      # Stash is destructive to parallel subagent work: a second agent's
      # `stash pop` can clobber or hide a first agent's uncommitted changes.
      # Denied in every form (push, pop, apply, drop, list, ...), not just
      # the mutating ones, since a subagent has no legitimate need to touch
      # stash at all. Measured before this fix: allowed outright.
      deny "$(mk_msg GS_STASH "$SEG")"
      ;;
    cherry-pick)
      deny "$(mk_msg GS_CHERRY_PICK "$SEG")"
      ;;
    clean)
      deny "$(mk_msg GS_CLEAN "$SEG")"
      ;;
    tag)
      # Only deletion is blocked; `git tag` (list) and `git tag <name>`
      # (create) are harmless and denying them would break ordinary use.
      for ARG in "$@"; do
        case "$ARG" in
          -d|-D|--delete|--delete=*)
            deny "$(mk_msg GS_TAG_DELETE "$SEG")"
            ;;
        esac
      done
      ;;
    update-ref)
      # Only deletion (-d) is blocked; creating/updating a ref is out of
      # scope for this rule (it is not history rewriting or destruction).
      for ARG in "$@"; do
        case "$ARG" in
          -d) deny "$(mk_msg GS_REF_DELETE "$SEG")" ;;
        esac
      done
      ;;
    worktree)
      # Only `remove` is blocked; `worktree list`/`add` are not destructive.
      if [ $# -gt 0 ] && [ "$1" = "remove" ]; then
        deny "$(mk_msg GS_WORKTREE_REMOVE "$SEG")"
      fi
      ;;
    branch)
      # Deletion, force-moving (-f/--force: `git branch -f main HEAD~3`
      # rewinds main) and renaming (-m/-M/--move) are blocked; `git branch`
      # (list), `git branch -a` and `git branch <name>` are harmless
      # reads/creates, and denying them would break ordinary inspection.
      for ARG in "$@"; do
        case "$ARG" in
          -d|-D|--delete|--delete=*|-dr|-Dr)
            deny "$(mk_msg GS_BRANCH_DELETE "$SEG")"
            ;;
          -f|--force|-m|-M|--move)
            deny "$(mk_msg GS_BRANCH_FORCE "$SEG")"
            ;;
        esac
      done
      ;;
  esac
done <<EOF
$SEGMENTS
EOF

# A safety net: today the delete gate on the command (or its view without
# heredoc bodies) has always resolved the judgement by here; should a later
# change add a path that skips the delete gate, the NAME deny still holds.
_mk_gs_nm_resolve
_mk_gs_del_name_deny
exit 0
