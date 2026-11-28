#!/usr/bin/env bash
# PreToolUse(Bash|Edit|Write|MultiEdit|NotebookEdit) hook: destructive commands
# need the user's own approval.
#
# A command matching a builtin or project pattern (lib/careful.sh) is denied
# with a 6-hex approval code. The user approves by STARTING their next
# message with "onay <code>" / "approve <code>"; inject-rules.sh records a
# single-use 10-minute grant, and the exact re-run is let through once.
# File-writing tools are only checked for one thing: they may not touch the
# grant file (approvals come from the user's message, never from the model).
#
# deny, not ask: "ask" does not reliably prompt in auto mode or claude -p,
# deny holds in every mode. This hook never emits "allow" -- that would skip
# Claude Code's own permission flow; "let through" means no output at all.
# Same patterns for the main session and subagents; only the main session is
# offered a code, a subagent is told to report the command to the orchestrator.
set -u
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
PAYLOAD="$(cat)"
[ "${MEMOKIT_CAREFUL_OFF:-0}" = "1" ] && exit 0
mk_guard_off && exit 0

# Hard budget (fix round 4; lib/budget.sh, shared with the other guards;
# armed before the first jq call, re-review N1):
# a wall-clock watchdog (MK_GD_BUDGET_WALL s) and a CPU limit
# (MK_GD_BUDGET_CPU s) deny with CF_BUDGET_STATIC; a hook that ends before a
# decision was printed (set -u, a crash) denies with CF_CRASH_STATIC. Every
# deny and the pass go through mk_budget_decided / mk_budget_printed, so a
# decision is printed exactly once. MEMOKIT_TEST_BURN (tests only) spins
# before labelling: 1 in this process, sub in a command substitution, cpu
# in this process with no watchdog (the XCPU trap alone), crash ends the
# hook early; late and late2 wait inside the two states.
# shellcheck source-path=SCRIPTDIR source=lib/budget.sh
. "$MK_LIB_DIR/budget.sh"
static_deny() { mk_budget_static_deny "$1"; }

# deny REASON -- deny JSON from jq; a jq that fails or prints anything but
# the deny object gives a static deny.
deny() {
  local out
  if out="$(jq -n --arg r "$1" \
      '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}' 2>/dev/null)"; then
    case "$out" in
      '{'*'"permissionDecision": "deny"'*'}') mk_budget_deny_json "$out"; return 0 ;;
    esac
  fi
  static_deny CF_JQ_FAILED_STATIC
}
# pass -- let the command through: no output, exit 0.
pass() { mk_budget_decided; mk_budget_printed; exit 0; }

MK_GD_BUDGET_WALL=3.3
MK_GD_BUDGET_CPU=4
mk_budget_arm "$MK_GD_BUDGET_WALL" "$MK_GD_BUDGET_CPU" CF_BUDGET_STATIC CF_CRASH_STATIC strict

mk_resolve_root "$PAYLOAD"
# Inactive stays silent (pass: strict mode denies any other exit before a
# decision).
mk_active || pass
mk_debug_dump "guard-destructive" "$PAYLOAD"

if ! mk_load_config; then
  if [ "$MK_CONFIG_ERR" = "jq" ]; then static_deny CONFIG_NO_JQ_STATIC; exit 0; fi
  deny "$(mk_config_invalid_msg)"
  exit 0
fi

if [ -z "$PAYLOAD" ]; then
  [ "${MEMOKIT_KH_SMOKE:-0}" = "1" ] && pass
  static_deny CF_EMPTY_STDIN_STATIC
  exit 0
fi

# "T" sentinel: a jq that fails or prints anything else is not trusted.
if ! tool="$(printf '%s' "$PAYLOAD" 2>/dev/null | jq -r '"T" + (if (.agent_id // "") != "" then "S" else "M" end) + (.tool_name // "" | tostring)' 2>/dev/null)"; then
  deny "$(mk_msg CF_INVALID_JSON)"; exit 0
fi
case "$tool" in
  TM*) tool="${tool#TM}" ;;
  TS*) tool="${tool#TS}" ;;
  *) deny "$(mk_msg CF_INVALID_JSON)"; exit 0 ;;
esac

# shellcheck source-path=SCRIPTDIR source=lib/careful.sh
. "$MK_LIB_DIR/careful.sh"

case "$tool" in
  Bash) ;;
  Edit|Write|MultiEdit|NotebookEdit)
    if ! fpath="$(printf '%s' "$PAYLOAD" 2>/dev/null | jq -r '(.tool_input.file_path // .tool_input.notebook_path // empty)' 2>/dev/null)"; then
      deny "$(mk_msg CF_INVALID_JSON)"; exit 0
    fi
    # Follow symlink chains (max 10 hops; bash 3.2/BSD-safe, no readlink -f).
    # Any hop naming one of the state files (mk_careful_state_name), or an
    # unresolvable/looping link, denies.
    hops=0
    while :; do
      mk_careful_state_name "$fpath" && { deny "$(mk_msg CF_STATE)"; exit 0; }
      [ -L "$fpath" ] || break
      hops=$((hops + 1))
      if [ "$hops" -gt 10 ] || ! lnk="$(readlink "$fpath" 2>/dev/null)" || [ -z "$lnk" ]; then
        deny "$(mk_msg CF_STATE)"; exit 0
      fi
      case "$lnk" in
        /*) fpath="$lnk" ;;
        *) fpath="$(dirname "$fpath")/$lnk" ;;
      esac
    done
    pass ;;
  *) pass ;;
esac

# jq -r prints a \u0000 in the command as a raw NUL, which $(...) drops: the
# text checked would differ from the command run. One jq call flags it ("N")
# or returns the command behind a "Y" sentinel.
if ! cmd="$(printf '%s' "$PAYLOAD" 2>/dev/null | jq -r '(.tool_input.command // "" | tostring) as $c
    | if ($c | explode | any(. == 0)) then "N" else "Y" + $c end' 2>/dev/null)"; then
  deny "$(mk_msg CF_INVALID_JSON)"; exit 0
fi
case "$cmd" in
  Y*) cmd="${cmd#Y}" ;;
  N) deny "$(mk_msg CF_NUL)"; exit 0 ;;
  *) deny "$(mk_msg CF_INVALID_JSON)"; exit 0 ;;
esac
[ -n "$cmd" ] || pass

nl='
'
tok="mk-sentinel-$$-$RANDOM-$RANDOM"
# Recursive rm inside this session's scratchpad/ or of a whole stale sibling
# temp entry needs no code (lib/temp.sh, mk_temp_rm_safe), for a command that
# is one simple rm, in the main session and in a subagent alike. The temp
# tree is located only for a command naming rm. When the tree is not found
# (or the payload has no transcript_path), nothing changes.
single_rm=0
mk_careful_single_rm "$cmd" && single_rm=1
# "Naming rm": ONE regex on the raw text, in any case, that tolerates quote
# and backslash characters around and between the letters, so "rm", r''m,
# \rm, r\m, 'r'"m" and {rm,-rf,x} count. No fork, and linear: never a
# ${cmd//pat/} or similar pattern op on the whole command, which bash 3.2
# runs in super-linear time in a UTF-8 locale (a 9 KB quoted command took
# 40 s, past the 5 s hook timeout, so the command ran unchecked). Spellings
# built by the shell ($'\x72m', ${X}m) are missed: too narrow only means the
# temp tree is not looked up, i.e. the command asks for a code; too wide
# only costs the lookup.
_q="[\"'\\\\]*"
re_rmword="(^|[^[:alnum:]_.-])${_q}[Rr]${_q}[Mm]${_q}([^[:alnum:]_.-]|\$)"
if [ "$single_rm" -eq 1 ] || [[ $cmd =~ $re_rmword ]]; then
  # shellcheck source-path=SCRIPTDIR source=lib/temp.sh
  . "$MK_LIB_DIR/temp.sh"
  mk_temp_init "$PAYLOAD" || true
fi
# Test-only: burn the budget before labelling (see the budget block above).
mk_budget_test_burn
# Sentinel: a labelling that did not run to its end (a child ended by the
# CPU limit) never reads as "no label".
labels="$(mk_careful_labels "$cmd"; printf '%s' "$tok")"
case "$labels" in *"$tok") labels="${labels%"$tok"}" ;; *) labels="unparsed$nl" ;; esac
labels="${labels%"$nl"}"
[ -n "$labels" ] || pass
# Membership in bash, not grep: a failing tool must not read as "absent".
# (labels is short: one line per distinct label.)
case "$nl$labels$nl" in
  *"${nl}careful-state${nl}"*) deny "$(mk_msg CF_STATE)"; exit 0 ;;
esac

# Nothing is written above this line (a careful-state deny is never
# approvable, so it leaves no pending code either).

# Payload fields, one jq call behind a sentinel: main/sub (agent_id, as
# guard-subagent-authority.sh), foreground/background and session_id (ASCII
# blanks and control characters, one byte each, made "_" here so the lines
# split; the rest sanitised with tr as check-disk.sh does, which gives the
# same name). Each line carries a prefix (T, S) so an empty field cannot
# shift the next one into its place. A jq that fails or prints anything else
# leaves the fail-closed defaults: a subagent (no pending write) running in
# the background.
IS_SUB="sub"; BG="bg"; SESSION="unknown"
if pf="$(printf '%s' "$PAYLOAD" 2>/dev/null | jq -r '"T" + (if (.agent_id // "") != "" then "sub" else "main" end)
    + (if (.tool_input.run_in_background // false) == false then " fg" else " bg" end),
    "S" + (.session_id // "unknown" | tostring | explode | map(if . < 33 or . == 127 then 95 else . end) | implode)' 2>/dev/null)"; then
  pf1="${pf%%"$nl"*}"; pf2="${pf#*"$nl"}"
  case "$pf1:$pf2" in
    *"$nl"*) ;;
    "Tmain fg:S"*|"Tmain bg:S"*|"Tsub fg:S"*|"Tsub bg:S"*)
      IS_SUB="${pf1#T}"; IS_SUB="${IS_SUB% *}"; BG="${pf1##* }"
      SESSION="$(printf '%s' "${pf2#S}" 2>/dev/null | tr -c 'A-Za-z0-9_-' _)" ;;
  esac
fi
[ -n "$SESSION" ] || SESSION=unknown

# Every message names every label: a special case must not hide the rest.
all="${labels//$nl/, }"
# A recursive rm of a scratchpad path inside a compound command: most often a
# subagent cleaning its own temp dir in a chained command (2026-10 transcripts:
# 140 of 146 such calls were denied, then abandoned). The hint names mk-clean
# (chaining allowed, no approval); a lone rm that still failed gets no hint.
hint=""
case "$nl$labels$nl" in
  *"${nl}rm-recursive${nl}"*)
    if [ "$single_rm" -eq 0 ]; then case "$cmd" in */scratchpad/*) hint="$(mk_msg CF_SCRATCH_HINT)" ;; esac; fi ;;
esac
# A subagent cannot get an approval: its deny names the labels and tells it to
# report the command to the orchestrator. No code, no pending line, no grant
# consumed (a grant stays for the main session).
if [ "$IS_SUB" != main ]; then
  deny "$(mk_msg CF_BLOCKED_SUB "$all")$hint"; exit 0
fi

code="$(mk_careful_code "$cmd")"
# An exact single-use grant passes any command, but is consumed only by a
# main-session foreground call: a background run never uses it (it stays for
# the foreground call; the ordinary flow goes on).
if [ "$BG" = fg ]; then
  mk_careful_consume "$code" && pass
fi

case "$nl$labels$nl" in
  *"${nl}too-large${nl}"*) deny "$(mk_msg CF_TOO_LARGE "$all" "$code")"; exit 0 ;;
esac
# The pending code lets a bare approval (no code typed) grant this deny
# (careful-state and too-large returned above).
mk_careful_pending_set "$SESSION" "$code" 2>/dev/null || true
deny "$(mk_msg CF_BLOCKED "$all" "$code")$hint"
exit 0
