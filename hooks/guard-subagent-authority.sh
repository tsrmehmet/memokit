#!/usr/bin/env bash
# PreToolUse hook: block subagents from exceeding their authority.
#
# A subagent may NOT commit, merge, delete branches, rewrite history, touch the
# remote, or delegate work to another agent (WORKING-MODEL.md §1, agents/coder.md
# rule 0 (memokit:coder)). Those rules were written as TEXT first and violated
# anyway; this is the mechanism. Sibling of guard-edit.sh, which enforces the
# inverse rule (the main session may not write guarded dirs). The orchestrator
# (main session, no agent_id) is never judged: it is the one that commits and
# spawns agents.
#
# Two judgements, nothing else (0.10.0):
#   1. Agent, Task, SendMessage from a subagent: denied (GS_NO_DELEGATION).
#   2. Bash from a subagent: per command segment, the git / gh ban list below.
# Deliberately coarse: a guard against the INSTINCTIVE violation, not a
# sandbox; an agent that wants to evade it (a variable, a wrapper script, an
# interpreter) can. The segment split and the skip list are heuristics:
# under-detection is accepted, and a separator inside quotes can over-split
# (`echo "done; git push later"` is denied).
set -u
# No pathname expansion: the command is split into words unquoted (set -- $SEG)
# and each * in it would be globbed against the hook's cwd.
set -f
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
. "$(dirname "$0")/lib/common.sh"
# shellcheck source-path=SCRIPTDIR source=lib/budget.sh
. "$(dirname "$0")/lib/budget.sh"
PAYLOAD="$(cat)"
# Hard kill-switch for emergencies, same lever as guard-edit.sh (it must be in
# the environment Claude Code passes to hooks, not set inside a Bash call).
# Checked first, so it is a true unconditional override.
mk_guard_off && exit 0

# Hard budget (lib/budget.sh, as guard-destructive.sh), armed before the first
# jq call: work past MK_GS_BUDGET_WALL s (or MK_GS_BUDGET_CPU s of CPU) is
# denied with GS_BUDGET_STATIC before Claude Code's 5 s hook timeout would let
# the command run unchecked. Mode "zero": an "exit 0" with no output lets a
# command through; a crash (non-zero exit before a decision) denies with
# GS_CRASH_STATIC. Every deny is printed once, through the budget helper.
MK_GS_BUDGET_WALL=3.3
MK_GS_BUDGET_CPU=4
mk_budget_arm "$MK_GS_BUDGET_WALL" "$MK_GS_BUDGET_CPU" GS_BUDGET_STATIC GS_CRASH_STATIC zero

# deny REASON -- the deny JSON, built by jq so a quote in the (model-controlled)
# command cannot break it; a jq that fails gives the static deny instead.
deny() {
  DENY_JSON="$(jq -n --arg reason "$1" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}' 2>/dev/null)"
  if [ -n "$DENY_JSON" ]; then
    mk_budget_deny_json "$DENY_JSON"
  else
    mk_budget_static_deny GS_JQ_FAILED_STATIC
  fi
  exit 0
}

mk_resolve_root "$PAYLOAD"
mk_active || exit 0
mk_debug_dump "guard-subagent" "$PAYLOAD"
if ! mk_load_config; then
  if [ "$MK_CONFIG_ERR" = "jq" ]; then
    mk_budget_static_deny CONFIG_NO_JQ_STATIC
    exit 0
  fi
  deny "$(mk_config_invalid_msg)"
fi

# Empty stdin means the payload could not be read (a broken pipe, no cat, ...):
# deny with a fixed static text (no jq needed). MEMOKIT_KH_SMOKE=1 is the
# explicit opt-in for the knowledge-health smoke test.
if [ -z "$PAYLOAD" ]; then
  [ "${MEMOKIT_KH_SMOKE:-0}" = "1" ] && exit 0
  mk_budget_static_deny GS_EMPTY_STDIN_STATIC
  exit 0
fi

# Fail-closed: non-empty stdin that is not valid JSON cannot be classified.
# (Inside $(...): see lib/budget.sh on foreground children.)
# shellcheck disable=SC2034  # only the exit status counts
if ! gs_valid="$(printf '%s' "$PAYLOAD" | jq -e 'if . then 1 else null end' 2>/dev/null)"; then
  deny "$(mk_msg GS_INVALID_JSON)"
fi

# Subagent detection, as guard-edit.sh: the main-thread payload carries no
# agent_id, a subagent payload carries the id the harness assigned. agent_type
# is deliberately not used: a subagent could name itself anything.
IS_SUB="$(printf '%s' "$PAYLOAD" | jq -r 'if (.agent_id // "") != "" then "sub" else "main" end' 2>/dev/null)" || {
  mk_budget_static_deny GS_JQ_FAILED_STATIC
  exit 0
}
[ "$IS_SUB" = "main" ] && exit 0

# Test-only (MEMOKIT_TEST_BURN, lib/budget.sh; the budget is armed above).
mk_budget_test_burn

TOOL="$(printf '%s' "$PAYLOAD" | jq -r '.tool_name // ""' 2>/dev/null)" || {
  mk_budget_static_deny GS_JQ_FAILED_STATIC
  exit 0
}

# --- Rule 1: no delegation. A subagent must do its own work. -----------------
# SendMessage resumes an EXISTING agent: the same "hand my work to another
# agent" action as spawning a new one, only the entry point differs.
case "$TOOL" in
  Agent|Task|SendMessage) deny "$(mk_msg GS_NO_DELEGATION)" ;;
esac

# Only Bash is judged from here on; file tools are not this hook's business.
[ "$TOOL" = "Bash" ] || exit 0

CMD="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // ""' 2>/dev/null)" || {
  mk_budget_static_deny GS_JQ_FAILED_STATIC
  exit 0
}
[ -z "$CMD" ] && exit 0

# --- Rule 2: no commit / merge / branch deletion / history rewrite / remote
#     mutation / stash. --------------------------------------------------------
# Heredoc BODY lines are DATA, not commands: a doc written with `cat <<EOF`
# may hold the text "git commit -m x" as an example. They are dropped before
# the segment scan (heuristic: two heredocs on one line are not handled;
# under-detection only).
GS_RAW="$CMD"
CMD="$(mk_strip_heredoc_bodies "$CMD")"
# The stripping only drops lines after an opener, so its first line must be the
# command's first line (the sentinel lib/careful.sh uses). An awk that is
# missing or printed nothing would leave no segment to judge: deny, never allow.
case "$GS_RAW" in
  *[![:space:]]*)
    GS_NL1='
'
    if [ -z "$CMD" ] || [ "${CMD%%"$GS_NL1"*}" != "${GS_RAW%%"$GS_NL1"*}" ]; then
      mk_budget_static_deny GS_CRASH_STATIC
      exit 0
    fi ;;
esac

# `bash -c "..."` / `sh -c "..."` (and zsh, dash: any word ending in sh, in any
# ASCII letter case) run their argument as a nested command line, so
# `bash -c "git commit -m x"` must be caught like a bare one. Two readings are
# united, and the inner texts of both are appended as extra lines for the same
# segment pass, which is not recursive (a layer is found inside another layer
# only when it is spelled out in the text, one quote layer removed):
#  1. the first `-c ` anywhere in the command (the 0.9.x rule): the text after
#     it, up to its closing quote when it opens with one (may be on a later
#     line), else the rest of the line;
#  2. EVERY word ending in sh followed by option words and a single-dash
#     cluster holding `c` (-c, -lc, -ec, -lic): options skipped are -x, -ex,
#     +e, --login, --norc and, with one argument each, -o, +o, -O, +O,
#     --rcfile, --init-file (at most 16 words); a `--` after the cluster is
#     skipped; the text after it is cut like in 1, except that a plain unquoted
#     word is the next word only (`-c` takes one word; a word holding a
#     backslash or a quote takes the rest of the line with those characters removed). The scan goes on after
#     each layer, also inside its text. An earlier `ls -lc` or `wc -c` is not a
#     layer. More than 1024 layers (any word ending in sh followed by a c
#     cluster counts: `./build.sh -c Release`, `ssh -c cipher`), or more
#     extracted text than twice the command plus 16 KiB, deny the command.
# One awk (a bash expansion over 100 KB took seconds under a UTF-8 locale).
INNER_CMD=""
case "$CMD" in
  *[Ss][Hh][[:blank:]]*)
    INNER_CMD="$(printf '%s\n' "$CMD" 2>/dev/null | LC_ALL=C awk '
      function emit(x) {
        ob += length(x) + 1
        if (ob > 2 * tl + 16384) exit 3
        print x
      }
      { s = $0; tl += length(s) + 1; cov = 0
        # reading 1 (hq: its closing quote; hd: it has ended)
        if (!hd) {
          go = 0
          if (!hf) {
            if ((i = index(s, "-c "))) {
              hf = 1; go = 1; hs = substr(s, i + 3); hq = substr(hs, 1, 1)
              if (hq == "\"" || hq == "\047") hs = substr(hs, 2); else hq = ""
            }
          } else { go = 1; hs = s }
          if (go) {
            if (hq != "" && (j = index(hs, hq))) { print substr(hs, 1, j - 1); hd = 1 } else print hs
          }
        }
        # reading 2: layers still open from earlier lines (pq[1..np]: closing quotes)
        if (np > 0) {
          kp = 0; mj = 0
          for (a = 1; a <= np; a++) {
            if ((j = index(s, pq[a]))) { if (j > mj) mj = j } else pk[++kp] = pq[a]
          }
          for (a = 1; a <= kp; a++) pq[a] = pk[a]
          np = kp
          if (kp > 0) { emit(s); cov = 1 } else emit(substr(s, 1, mj - 1))
        }
        if (s !~ /[Ss][Hh][ \t]/) next
        m = split(s, sp, /[^ \t]+/); k = split(s, w, /[ \t]+/)
        o = (w[1] == "") ? 1 : 0; nt = k - o
        if (nt > 0 && w[k] == "") nt--
        cu = 0; cp = 1
        for (i = 1; i <= nt; i++) {
          if (w[i + o] !~ /[Ss][Hh]$/) continue
          e = i + 1; lim = i + 16; if (lim > nt) lim = nt
          for (; e <= lim; e++) {
            t = w[e + o]
            if (t ~ /^([-+][oO]|--rcfile|--init-file)$/) { e++; continue }
            if (t ~ /^-[a-zA-Z]*c[a-zA-Z]*$/) break
            if (t ~ /^[-+][a-bd-zA-Z]*$/ || t ~ /^--[a-zA-Z-]*$/) continue
            e = 0; break
          }
          if (e < 1 || e > lim) continue
          if (e < nt && w[e + 1 + o] == "--") e++
          if (sp[e + 1] == "") continue
          if (++n > 1024) exit 3
          if (e < cu) { cu = 0; cp = 1 }
          for (u = cu + 1; u <= e; u++) cp += length(sp[u]) + length(w[u + o])
          cu = e
          ps = cp + length(sp[e + 1]); q = substr(s, ps, 1)
          if (q != "\"" && q != "\047") {
            if (e < nt) { if (w[e + 1 + o] ~ /[\\"\047]/) { r = substr(s, ps); gsub(/[\\"\047]/, "", r); emit(r) } else emit(w[e + 1 + o]) }
            continue
          }
          r = substr(s, ps + 1)
          if ((j = index(r, q))) { if (cov == 0 || ps < cov) emit(substr(r, 1, j - 1)); continue }
          pq[++np] = q
          if (cov == 0 || ps < cov) { emit(r); cov = ps }
        } }')"
    GS_RC=$?
    if [ "$GS_RC" -ne 0 ]; then
      mk_budget_static_deny GS_CRASH_STATIC
      exit 0
    fi ;;
esac
[ -n "$INNER_CMD" ] && CMD="$CMD
$INNER_CMD"

# The payload cwd anchors a relative glob command word (below).
GS_CWD="$(printf '%s' "$PAYLOAD" | jq -r '.cwd // empty' 2>/dev/null)"
case "$GS_CWD" in /*) ;; *) GS_CWD="$MK_ROOT" ;; esac
GS_NL='
'

# _gs_glob WORD BASES -- sets GS_GLOB to the paths the glob WORD matches (one
# per line, at most 64; a relative WORD against each of BASES, one per line;
# ~/ is the home directory). The hook runs with set -f; compgen -G does its
# own matching.
_gs_glob() {
  local w="$1" bs="$2" b ps=""
  case "$w" in
    /*) bs="/"; w="${w#/}" ;;
    \~/*) bs="${HOME:-}"; w="${w#\~/}" ;;
  esac
  while IFS= read -r b; do
    [ -n "$b" ] && ps="$ps${b%/}/$w$GS_NL"
  done <<EOF
$bs
EOF
  GS_GLOB="$(printf '%s' "$ps" | while IFS= read -r b; do compgen -G "$b"; done 2>/dev/null | head -n 64)"
}

# Pieces of a shell word that holds a blank inside quotes ("a b", sp\ ace).
_GS_BW_A='([^[:space:]"'\''\;|&<>()`]|\\[^[:blank:]]|"[^"[:blank:]]*"|'\''[^'\''[:blank:]]*'\'')*'
_GS_BW_P='([^[:space:]"'\''\;|&<>()`]|\\.|"[^"]*"|'\''[^'\'']*'\'')*'
_GS_BW_S='("[^"]*[[:blank:]][^"]*"|'\''[^'\'']*[[:blank:]][^'\'']*'\''|\\[[:blank:]])'
_GS_BW_RE="(^|[[:space:];|&<>(\`])$_GS_BW_A$_GS_BW_S$_GS_BW_P"

# _gs_cd_bases -- sets GS_BASES (once) to the payload cwd plus every literal
# cd/pushd target of the command text, one per line, at most 8 targets: quotes
# removed; $CLAUDE_PROJECT_DIR and ~ mapped; a word with $, a backtick or { is
# skipped; a glob target stands for the directories it matches; a relative
# target is joined to the cwd. With a cd present, a word holding a blank that
# is an existing directory (cd "src/sp ace") counts too.
GS_BASES=""
_gs_cd_bases() {
  local seg a m nb=0 hascd=0
  [ -n "$GS_BASES" ] && return 0
  GS_BASES="$GS_CWD"
  while IFS= read -r seg; do
    # shellcheck disable=SC2086
    set -- $seg
    while [ $# -gt 0 ]; do case "$1" in *=*|'('|'{'|'!'|then|do|else) shift ;; *) break ;; esac; done
    case "${1:-}" in '('*) set -- "${1#(}" "${@:2}" ;; esac
    case "${1:-}" in cd|pushd) shift; hascd=1 ;; *) continue ;; esac
    while [ $# -gt 0 ]; do case "$1" in --) shift; break ;; -[PLe@]*) shift ;; *) break ;; esac; done
    a="${1:-}"; a="${a%%)*}"
    [ -n "$a" ] || continue
    case "$a" in
      "\$CLAUDE_PROJECT_DIR"*) a="$MK_ROOT${a#\$CLAUDE_PROJECT_DIR}" ;;
      "\${CLAUDE_PROJECT_DIR}"*) a="$MK_ROOT${a#\$\{CLAUDE_PROJECT_DIR\}}" ;;
      \~|\~/*) [ -n "${HOME:-}" ] && a="$HOME${a#"~"}" ;;
    esac
    case "$a" in
      *'$'*|*'`'*|*'{'*) continue ;;
      *'*'*|*'?'*|*'['*)
        _gs_glob "$a" "$GS_CWD"
        while IFS= read -r m; do
          { [ -n "$m" ] && [ -d "$m" ]; } || continue
          nb=$((nb + 1)); [ "$nb" -le 8 ] || break 2
          GS_BASES="$GS_BASES$GS_NL$m"
        done <<EOF
$GS_GLOB
EOF
        continue ;;
      /*) ;;
      *) a="$GS_CWD/$a" ;;
    esac
    nb=$((nb + 1)); [ "$nb" -le 8 ] || break
    GS_BASES="$GS_BASES$GS_NL$a"
  done <<EOF
$(printf '%s' "$CMD" | LC_ALL=C tr -d "\"'" | LC_ALL=C tr ';|&' '\n' | LC_ALL=C grep -E '(^|[^[:alnum:]_-])(cd|pushd)([^[:alnum:]_-]|$)' 2>/dev/null | LC_ALL=C sort -u)
EOF
  if [ "$hascd" = 1 ]; then
    while IFS= read -r a; do
      [ -n "$a" ] || continue
      case "$a" in *'$'*|*'`'*|*'{'*|*'*'*|*'?'*|*'['*) continue ;; /*) ;; *) a="$GS_CWD/$a" ;; esac
      [ -d "$a" ] || continue
      nb=$((nb + 1)); [ "$nb" -le 8 ] || break
      GS_BASES="$GS_BASES$GS_NL$a"
    done <<EOF
$(printf '%s\n' "$CMD" | LC_ALL=C grep -oE "$_GS_BW_RE" 2>/dev/null | LC_ALL=C sed -e 's/^[[:space:];|&<>(`]//' -e "s/[\"']//g" -e 's/\\//g')
EOF
  fi
  return 0
}

# Split into segments on shell separators so `foo && git commit` is inspected
# as its own command, not as an argument to foo. `(`, `)`, `{`, `}` and a
# backtick are separators too: `( git commit )`, `{ git commit; }`, `$(git
# commit)` and backticks all reduce to a segment whose first word is `git`.
# shellcheck disable=SC2020  # each of \n;|&(){}` maps to a newline on its own
SEGMENTS="$(printf '%s' "$CMD" | tr '\n;|&(){}`' '\n\n\n\n\n\n\n\n\n')" || {
  mk_budget_static_deny GS_CRASH_STATIC
  exit 0
}
# A tr that printed nothing for a command with a word in it left nothing to
# judge (a text of separators only, `;`, maps to blank lines and is empty).
case "$CMD" in
  *[[:alnum:]]*)
    if [ -z "$SEGMENTS" ]; then
      mk_budget_static_deny GS_CRASH_STATIC
      exit 0
    fi ;;
esac
GS_CWC=""  # glob command words already decided (word<TAB>git|gh|empty)

while IFS= read -r SEG; do
  [ -z "$SEG" ] && continue
  # Intentional word splitting: a whitespace-only tokenizer, not a shell
  # parser (a quoted argument holding a space is mis-tokenized: under-detection
  # only, never a false deny).
  # shellcheck disable=SC2086
  set -- $SEG
  # `git` must be the COMMAND of the segment, not a word inside it (`echo git
  # commit is a phrase` passes). Skip leading VAR=val assignments, wrapper
  # prefixes, `xargs` and the shell keywords that can precede a command word
  # after the split above (`if true; then git commit -m x; fi`).
  while [ $# -gt 0 ]; do
    case "$1" in
      *=*) shift ;;                                  # VAR=val prefix
      [Ee][Nn][Vv])
        # `env` options come before the command (`env -i git commit`, `env -u
        # HOME git commit`): consume them with the value of the ones that take
        # one. Accepted gap: `env -S 'git commit'` packs the command into one
        # quoted argument.
        shift
        while [ $# -gt 0 ]; do
          case "$1" in
            -u|-C|-P|-S|--unset|--chdir|--split-string) shift 2 2>/dev/null || shift $# ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        ;;
      # wrapper prefixes; any ASCII letter case: a case-insensitive file system
      # (macOS) runs `GIT`, `/usr/bin/Git` and `ENV` as the real tools
      [Ss][Uu][Dd][Oo]|[Nn][Oo][Hh][Uu][Pp]|[Tt][Ii][Mm][Ee]|[Cc][Oo][Mm][Mm][Aa][Nn][Dd]|[Bb][Uu][Ii][Ll][Tt][Ii][Nn]|[Xx][Aa][Rr][Gg][Ss]) shift ;;
      then|do|else|elif|'{'|'('|'!') shift ;;         # shell keywords
      *) break ;;
    esac
  done
  [ $# -eq 0 ] && continue
  # A glob command word (/usr/bin/g?t) whose last component can match git or gh
  # is judged as git or gh when DIR/git or DIR/gh exists; otherwise literally.
  # Case arms (*), *.json)) split into such words, so each distinct word is
  # decided once (GS_CWC).
  case "$1" in
    *'*'*|*'?'*|*'['*)
      gs_cw=""
      case "$GS_CWC" in
        *"$GS_NL$1	"*) gs_cw="${GS_CWC#*"$GS_NL$1	"}"; gs_cw="${gs_cw%%"$GS_NL"*}" ;;
        *)
          gs_l="${1##*/}"; gs_d=""
          case "$1" in */*) gs_d="${1%/*}/" ;; esac
          for gs_m in gh git; do
            # shellcheck disable=SC2254  # the word is a pattern on purpose
            case "$gs_m" in $gs_l) ;; *) continue ;; esac
            _gs_cd_bases
            _gs_glob "$gs_d$gs_m" "$GS_BASES"
            [ -n "$GS_GLOB" ] && gs_cw="$gs_m"
          done
          GS_CWC="$GS_CWC$GS_NL$1	$gs_cw" ;;
      esac
      if [ -n "$gs_cw" ]; then shift; set -- "$gs_cw" "$@"; fi ;;
  esac
  case "$1" in
    [Gg][Ii][Tt]|*/[Gg][Ii][Tt]) shift ;;   # consume `git` itself
    [Gg][Hh]|*/[Gg][Hh])
      # Merging a pull request merges on the remote: the authority of `git
      # merge` + `git push`, which a subagent does not have. Read-only forms
      # (`gh pr view`, `gh pr diff`, ...) stay allowed.
      if [ $# -ge 3 ] && [ "$2" = "pr" ] && [ "$3" = "merge" ]; then
        deny "$(mk_msg GS_GH_PR_MERGE "$SEG")"
      fi
      continue
      ;;
    *) continue ;;        # this segment does not run git: nothing to check
  esac

  # Skip git's global options so `git -C /repo commit` is caught too. Those
  # that take a SEPARATE argument (-C dir, -c key=val, --git-dir <dir>,
  # --work-tree <dir>, --namespace <name>, --config-env <name>=<env>) consume
  # it, or the value would be mistaken for the subcommand.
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
      # --dry-run / --short / --porcelain only PREVIEW what would be
      # committed: they create no commit and stay allowed.
      case " $* " in
        *' --dry-run '*|*' --short '*|*' --porcelain '*) continue ;;
      esac
      deny "$(mk_msg GS_COMMIT "$SEG")"
      ;;
    merge) deny "$(mk_msg GS_MERGE "$SEG")" ;;
    push) deny "$(mk_msg GS_PUSH "$SEG")" ;;           # no read-only form exists
    rebase) deny "$(mk_msg GS_REBASE "$SEG")" ;;
    revert) deny "$(mk_msg GS_REVERT "$SEG")" ;;       # creates a commit
    pull) deny "$(mk_msg GS_PULL "$SEG")" ;;           # fetch + merge/rebase, every form
    am) deny "$(mk_msg GS_AM "$SEG")" ;;
    filter-branch) deny "$(mk_msg GS_FILTER_BRANCH "$SEG")" ;;
    commit-tree) deny "$(mk_msg GS_COMMIT_TREE "$SEG")" ;;
    reset) deny "$(mk_msg GS_RESET "$SEG")" ;;         # memokit:coder bans it outright
    stash) deny "$(mk_msg GS_STASH "$SEG")" ;;         # can hide a parallel agent's work
    cherry-pick) deny "$(mk_msg GS_CHERRY_PICK "$SEG")" ;;
    clean) deny "$(mk_msg GS_CLEAN "$SEG")" ;;
    checkout|switch)
      # Switching to (or creating) ANOTHER branch is the violation. Restoring a
      # FILE through the `--` end-of-options marker (`git checkout -- path`)
      # does not move HEAD and stays allowed, as does a bare `git checkout`.
      HAS_DASHDASH=0
      for ARG in "$@"; do
        [ "$ARG" = "--" ] && HAS_DASHDASH=1
      done
      if [ "$HAS_DASHDASH" -eq 1 ] || [ $# -eq 0 ]; then
        continue
      fi
      deny "$(mk_msg GS_BRANCH_SWITCH "$SEG")"
      ;;
    tag)
      # Only deletion is blocked; listing and creating a tag are harmless.
      for ARG in "$@"; do
        case "$ARG" in
          -d|-D|--delete|--delete=*) deny "$(mk_msg GS_TAG_DELETE "$SEG")" ;;
        esac
      done
      ;;
    update-ref)
      # Only deletion (-d) is blocked.
      for ARG in "$@"; do
        case "$ARG" in
          -d) deny "$(mk_msg GS_REF_DELETE "$SEG")" ;;
        esac
      done
      ;;
    worktree)
      # Only `remove` is blocked; `worktree list` / `add` are not destructive.
      if [ $# -gt 0 ] && [ "$1" = "remove" ]; then
        deny "$(mk_msg GS_WORKTREE_REMOVE "$SEG")"
      fi
      ;;
    branch)
      # Deletion, force-moving (-f) and renaming (-m/-M) are blocked; `git
      # branch` (list), `-a` and `<name>` are harmless.
      for ARG in "$@"; do
        case "$ARG" in
          -d|-D|--delete|--delete=*|-dr|-Dr) deny "$(mk_msg GS_BRANCH_DELETE "$SEG")" ;;
          -f|--force|-m|-M|--move) deny "$(mk_msg GS_BRANCH_FORCE "$SEG")" ;;
        esac
      done
      ;;
  esac
done <<EOF
$SEGMENTS
EOF
exit 0
