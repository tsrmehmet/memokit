#!/usr/bin/env bats
# 0.8.5 coarse delete/move gate (_mk_gs_del_hit in guard-subagent-authority.sh):
# a command that names a delete/move tool passes only when every word of it is
# provably harmless. The e2e tests run the real hook as a subagent; the unit
# tests call the function on its own (extracted from the hook), which pins the
# reason class and the failing word.
load helpers

GUARD=guard-subagent-authority.sh

setup() {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","guardedDirs":["src","tests"]}'
  mk_temp_tree
  TMPDIR="$(mktemp -d "${MK_FIXTMP}/mktmp.XXXXXX")"; export TMPDIR
  ROOT="$PROJ"
  # the block calls mk_zsh_path, so it needs common.sh first
  { printf '. "%s/lib/common.sh"\n' "$HOOKS"; sed -n '/^# --- DEL-GATE BEGIN/,/^# --- DEL-GATE END/p' "$HOOKS/$GUARD"; } > "$BATS_TEST_TMPDIR/del.sh"
}

@test "0.8.8: a preset _MK_GS_ZSH still forces the fallback" {
  run "$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; _mk_gs_nm_zsh '"'"'echo $x'"'"'' _ "$BATS_TEST_TMPDIR/del.sh"
  [ "$status" -eq 1 ]
}

@test "0.8.8: the none sentinel never runs a file of the cwd (every job)" {
  local log="$BATS_TEST_TMPDIR/none.log" got
  mkdir -p "$BATS_TEST_TMPDIR/cwd"
  printf '#!/bin/sh\necho ran >> "%s"\necho OK\n' "$log" > "$BATS_TEST_TMPDIR/cwd/none"
  chmod +x "$BATS_TEST_TMPDIR/cwd/none"
  : > "$log"
  got="$(cd "$BATS_TEST_TMPDIR/cwd" && PATH="$PATH:" "$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=none; _mk_gs_nm_set "$2"; echo "$_MK_GS_NM_MODE [$_MK_GS_NM_WORD]"; _mk_gs_nm_zsh '"'"'echo $x'"'"'; echo "rc $?"' _ "$BATS_TEST_TMPDIR/del.sh" 'x=r; ${x}m a')"
  [ "$got" = "$(printf 'awk []\nrc 1')" ] || { echo "got: $got"; return 1; }
  [ ! -s "$log" ] || { echo "the file none ran"; return 1; }
}
teardown() { rm -rf "${TROOT:-/nonexistent-x}" "${PROJ:-/nonexistent-x}" "${TMPDIR:-/nonexistent-x}"; }

# The payload with a transcript, so the scratchpad is known.
sp_payload() {
  bash_payload "$1" agent-1 | jq -c --arg t "$TT_TDIR/$TT_SID.jsonl" --arg s "$TT_SID" '. + {session_id:$s,transcript_path:$t}'
}
# ok CMD -- denied by nothing (or not by this gate's texts).
allowed() {
  run_hook $GUARD "$(sp_payload "$1")"
  [ "$(decision)" != deny ] || { echo "denied: $1 -- $(reason)"; return 1; }
}
# dn CMD MARKER -- denied; the reason holds MARKER (the class text of the new
# gate) or the old config gate's text (0.8.4 denies it for its own reasons).
dn() {
  run_hook $GUARD "$(sp_payload "$1")"
  [ "$(decision)" = deny ] || { echo "not denied: $1"; return 1; }
  case "$(reason)" in
    *"$2"*|*"may NOT change memokit's configuration"*|*"Claude Code settings"*) ;;
    *) echo "wrong reason for: $1 -- $(reason)"; return 1 ;;
  esac
}
# denied CMD -- denied, whatever the reason.
denied() {
  run_hook $GUARD "$(sp_payload "$1")"
  [ "$(decision)" = deny ] || { echo "not denied: $1"; return 1; }
}
# dn_new CMD MARKER WORD -- denied by the new gate itself, naming WORD.
dn_new() {
  run_hook $GUARD "$(sp_payload "$1")"
  [ "$(decision)" = deny ] || { echo "not denied: $1"; return 1; }
  case "$(reason)" in *"$2"*) ;; *) echo "wrong reason for: $1 -- $(reason)"; return 1 ;; esac
  case "$(reason)" in *"$3"*) ;; *) echo "word '$3' missing for: $1 -- $(reason)"; return 1 ;; esac
}
# u CMD WHY WORD [ROOT [CWD [SCR]]] -- the function alone: rc 0, the class, the word.
u() {
  local r="${4:-/Users/u/p}" c="${5:-${4:-/Users/u/p}}" got
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=$2; _MK_GS_PROOT=$2; _MK_GS_CWD=$3; _MK_GS_DEL_SCR=$4; _MK_GS_DEL_INIT=1
    _mk_gs_del_hit "$5"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$r" "$c" "${6:-}" "$1")"
  [ "$got" = "0 $2 $3" ] || { echo "unit: $1 -> '$got' (want '0 $2 $3')"; return 1; }
}
# u1 CMD [ROOT [CWD [SCR]]] -- the function alone: rc 1 (passes).
u1() {
  local r="${2:-/Users/u/p}" c="${3:-${2:-/Users/u/p}}" got
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=$2; _MK_GS_PROOT=$2; _MK_GS_CWD=$3; _MK_GS_DEL_SCR=$4; _MK_GS_DEL_INIT=1
    _mk_gs_del_hit "$5"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$r" "$c" "${4:-}" "$1")"
  case "$got" in "1 "*) ;; *) echo "unit: $1 -> '$got' (want pass)"; return 1 ;; esac
}

@test "allow: harmless commands pass, scratch cleanup included" {
  local c
  for c in "rm -rf dist" "mv src/a.ts src/b.ts" "git rm src/old.ts" \
    "find src -name '*.tmp' -delete" "find src -name '*.tmp' -exec rm {} +" \
    "rm -f build/out.log 2>/dev/null" "rm $ROOT/src/a.ts" "rm -rf $TT_SP/coder-s3" \
    "rm -rf $TROOT_LOGICAL/claude-$TT_UID/$TT_SLUG/$TT_SID/scratchpad/coder-s3" \
    "find . -name '*.ts' -exec grep -l foo {} +" "docker run --rm img" "npm run format" "ls *.bak | head"; do
    allowed "$c" || return 1
  done
}

@test "deny EXPANSION: variables, loops, backquotes, ~ and braces" {
  local c
  for c in 'rm -rf "$TMPDIR/x"' 'for f in a b; do rm "$f"; done' 'rm `cat list`' 'rm ~/x' 'rm -rf dist/{a,b}'; do
    dn "$c" "expands at run time" || return 1
  done
  dn_new 'rm -rf "$TMPDIR/x"' "expands at run time" '$TMPDIR/x' || return 1
  dn_new 'rm ~/x' "expands at run time" '~/x' || return 1
}

@test "deny OUTSIDE: paths outside the project, the root, its ancestors, .." {
  local c alt=""
  for c in "rm /etc/hosts.bak" "mv a ../b" "cd src && rm -f a.o && cd .." "rm -rf $ROOT" "rm -rf $ROOT//" \
    "find $ROOT/. -delete" "rsync -a --delete e/ $ROOT/./" "rm -rf $(dirname "$ROOT")"; do
    dn "$c" "is outside them" || return 1
  done
  case "$ROOT" in /private/*) alt="${ROOT#/private}" ;; /var/*|/tmp/*) alt="/private$ROOT" ;; esac
  if [ -n "$alt" ]; then dn "rm -rf $alt" "is outside them" || return 1; fi
  dn_new "rm /etc/hosts.bak" "is outside them" /etc/hosts.bak || return 1
}

@test "deny BARE: ., globs that can match .claude, find without a start dir" {
  local c
  for c in "rm -rf ." "rm -rf ./." "rm -rf .//." "rm -rf *" "rm -rf .c*" "find . -name '*.log' -delete" \
    "find -name x -delete" "git rm -r --cached ." "grep -rw rm ."; do
    dn "$c" "is too broad" || return 1
  done
  dn_new "rm -rf *" "is too broad" '*' || return 1
}

@test "deny PIPE: xargs, parallel and cd without a path" {
  local c
  for c in "echo a | xargs rm -f" "ls *.bak | xargs -I{} mv {} backup/" "cd && rm -rf build" "cd - ; rm -rf build" "popd; rm x"; do
    dn "$c" "hides what is touched" || return 1
  done
  dn_new "echo a | xargs rm -f" "hides what is touched" xargs || return 1
}

@test "deny CWD: a cwd outside the project and the scratchpad" {
  local p
  p="$(bash_payload "rm -rf build" agent-1 | jq -c --arg cwd "$(dirname "$ROOT")" '.cwd = $cwd')"
  run_hook $GUARD "$p"
  [ "$(decision)" = deny ]
  case "$(reason)" in *"working directory inside"*) ;; *) echo "$(reason)"; return 1 ;; esac
  case "$(reason)" in *"$(dirname "$ROOT")"*) ;; *) echo "cwd missing: $(reason)"; return 1 ;; esac
}

@test "README spellings of a delete on the root are all denied" {
  local c nl=$'\n'
  for c in '/bin/mv $PWD /tmp/x' '/usr/bin/nice mv $PWD /tmp/x' 'sudo -u root mv $PWD /tmp/x' \
    'env -C / mv $PWD /tmp/x' 'busybox mv $PWD /tmp/x' 'gtimeout 5 mv $PWD /tmp/x' '> "x find" mv $PWD /tmp/x' \
    'echo `find . -delete`' 'function f { mv $PWD /tmp/x; }; f' 'coproc mv $PWD /tmp/x' 'MV $PWD /tmp/x' \
    'FIND . -delete' "sh -c 'rm -rf .'" "sh <<'EOF'${nl}rm -rf .${nl}EOF"; do
    denied "$c" || return 1
  done
}

@test "unit: class and word per failure" {
  u 'rm -rf "$TMPDIR/x"' EXPANSION '$TMPDIR/x'
  u 'rm ~/notes.bak' EXPANSION '~/notes.bak'
  u 'rm -rf dist/{a,b}' EXPANSION 'dist/{a,b}'
  u 'rm -rf a/{{}}' EXPANSION 'a/{{}}'
  u 'rm -f /etc/hosts.bak' OUTSIDE /etc/hosts.bak
  u 'mv a ../b' OUTSIDE ../b
  u 'rm -rf /Users/u/p' OUTSIDE /Users/u/p
  u 'rm -rf /Users/u/p//' OUTSIDE /Users/u/p//
  u 'rm -rf /Users/u' OUTSIDE /Users/u
  u 'rm -rf .' BARE .
  u 'rm -rf .//.' BARE './/.'
  u 'rm -rf .C*' BARE '.C*'
  u 'rm -rf ?claude' BARE '?claude'
  u 'rm -rf *e' BARE '*e'
  u 'rm -rf [.]claude' BARE '[.]claude'
  u 'find -name x -delete' BARE -name
  u 'find src -name x -delete; find' BARE find
  u 'cd - ; rm x' PIPE cd
  u 'echo a | xargs rm' PIPE xargs
  u 'rm x' CWD /Users/u "/Users/u/p" /Users/u
  # first failing word decides; CWD only when nothing else fails
  u 'rm -rf $A /etc/x' EXPANSION '$A'
  u 'rm /etc/x ; cd' OUTSIDE /etc/x
  u 'xargs rm /nowhere' OUTSIDE /nowhere
  u 'xargs rm dist' PIPE xargs /Users/u/p /Users/u
}

@test "unit: harmless words pass" {
  u1 'rm -rf dist'
  u1 'rm -rf /Users/u/p/dist'
  u1 'rm -rf *.tmp src/*.ts'
  u1 'sed s/a/b/ x ; mv a b 2>/dev/null'
  u1 'rm -rf /dev/null /dev/stdout /dev/stderr'
  u1 'rm -rf {} -I{}'
  u1 'cd src && rm -f a.o'
  u1 'rm -rf /sp/coder-s3' /Users/u/p /Users/u/p /sp
  u1 'rm -rf dist' /Users/u/p /sp/lane /sp
  u1 'if [ -d build ]; then rm -rf build; fi'
  u1 'git status'
  u1 'find src -name x'
}

@test "unit: a temp tree is harmless unless the root or cwd lies in it" {
  u1 'rm -rf /tmp/build-x'
  u1 'rm -rf /private/tmp/build-x'
  u1 'rm -rf /var/folders/ab/cd/T/x'
  u 'rm -rf /tmp' OUTSIDE /tmp
  u 'rm -rf /tmp/' OUTSIDE /tmp/
  u 'rm -rf /tmp/other-x' OUTSIDE /tmp/other-x /tmp/proj
  u 'rm -rf /private/tmp/other-x' OUTSIDE /private/tmp/other-x /tmp/proj
  u 'rm -rf /tmp/other-x' OUTSIDE /tmp/other-x /Users/u/p /tmp/lane
  u 'rm -rf /var/folders/a/b' OUTSIDE /var/folders/a/b /private/var/folders/q/proj
  u1 'rm -rf /tmp/proj/x' /tmp/proj
}

@test "unit: no scratchpad known means only project paths" {
  u 'rm -rf /sp/coder-s3' OUTSIDE /sp/coder-s3
}

@test "scratchpad unknown: no transcript_path, the lookup fails quietly and only project paths pass" {
  run_hook $GUARD "$(bash_payload 'rm -rf dist' agent-1)"
  [ "$(decision)" != deny ] || { echo "$(reason)"; return 1; }
  run_hook $GUARD "$(bash_payload 'rm -rf dist /etc/x' agent-1)"
  [ "$(decision)" = deny ]
  case "$(reason)" in *"is outside them"*) ;; *) echo "$(reason)"; return 1 ;; esac
  case "$(reason)" in */etc/x*) ;; *) echo "word missing: $(reason)"; return 1 ;; esac
  [ -z "$(printf '%s' "$output" | grep -i 'crash\|could not finish')" ]
}

# --- fix round 1 ---
@test "C1: a glued option value, a host: prefix, and a root without its leading slash are not harmless" {
  local b="${ROOT#/}"
  u 'env -C.. rm -rf p' OUTSIDE '-C..'
  u 'env -C/ rm -rf Users/u/p' OUTSIDE '-C/'
  u 'env -C.. find p -delete' OUTSIDE '-C..'
  u 'sudo -D.. rm -rf p' OUTSIDE '-D..'
  u 'git -C.. rm -r p' OUTSIDE '-C..'
  u 'rsync -a --delete e/ localhost:/Users/u/p/' OUTSIDE 'localhost:/Users/u/p/'
  u 'rsync -a x host:dir' OUTSIDE 'host:dir'
  denied "env -C.. rm -rf $(basename "$ROOT")" || return 1
  denied "env -C/ rm -rf $b" || return 1
  u1 'if mv a b; then :; fi'
}
@test "C2: a glob in a dot component can match .. and is bare" {
  u 'rsync -a --delete e/ src/.?/' BARE 'src/.?/'
  u 'mv src/.* x' BARE 'src/.*'
  u 'rm -rf src/.[.]' BARE 'src/.[.]'
  u 'find src -name .*.swp -delete' BARE '.*.swp'
  u 'rm -rf /Users/u/p/src/.*' BARE '/Users/u/p/src/.*'
  denied "rsync -a --delete e/ src/.?/" || return 1
}
@test "C3: an absolute path below the root judges its first component like a relative word" {
  u 'rm -rf /Users/u/p/*' BARE '/Users/u/p/*'
  u 'rm -rf /Users/u/p/.c*' BARE '/Users/u/p/.c*'
  u 'rm -rf /Users/u/p/.claude' BARE '/Users/u/p/.claude'
  u1 'rm -rf /Users/u/p/src/*.ts'
  denied "rm -rf $ROOT/*" || return 1
  denied "rm -rf $ROOT/.c*" || return 1
}
@test "still harmless: dots inside names, literal dot components, redirects" {
  u1 'git rm src/old.ts'
  u1 'rm -f src/a.b.c'
  u1 'rm -rf src/.cache'
  u1 'mv src/a..b src/c'
  u1 'rm -rf build 2>/dev/null'
}
@test "I1: with zsh, the prefilter starts no awk for a command without a trigger word" {
  need_zsh
  local shim="$BATS_TEST_TMPDIR/shim" real c
  real="$(command -v awk)"
  mkdir -p "$shim"
  printf '#!/bin/sh\necho run >> "%s/awk.log"\nexec %s "$@"\n' "$BATS_TEST_TMPDIR" "$real" > "$shim/awk"
  chmod +x "$shim/awk"
  for c in 'git log --format=%H -1' 'terraform plan' 'ls src' 'echo format' 'git commit -m term'; do
    : > "$BATS_TEST_TMPDIR/awk.log"
    PATH="$shim:$PATH" "$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; exit $?' _ "$BATS_TEST_TMPDIR/del.sh" "$c" && { echo "rc 0 for $c"; return 1; }
    [ ! -s "$BATS_TEST_TMPDIR/awk.log" ] || { echo "awk ran for: $c"; return 1; }
  done
  for c in '/bin/rm x' 'RM x' "r''m x" 'x=rm' 'a;rm b' 'find . -delete' "find . -de'l'ete" 'find . -"delete"' 'find . -de\lete' '`rm x`' 'x=`rm x`'; do
    : > "$BATS_TEST_TMPDIR/awk.log"
    PATH="$shim:$PATH" "$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; exit 0' _ "$BATS_TEST_TMPDIR/del.sh" "$c"
    [ -s "$BATS_TEST_TMPDIR/awk.log" ] || { echo "awk did not run for: $c"; return 1; }
  done
}

@test "I1: without zsh, plain commands are not hits and triggers start awk" {
  need_no_zsh
  local shim="$BATS_TEST_TMPDIR/shim" real c rc
  real="$(command -v awk)"
  mkdir -p "$shim"
  printf '#!/bin/sh\necho run >> "%s/awk.log"\nexec %s "$@"\n' "$BATS_TEST_TMPDIR" "$real" > "$shim/awk"
  chmod +x "$shim/awk"
  for c in 'git log --format=%H -1' 'terraform plan' 'ls src' 'echo format' 'git commit -m term'; do
    : > "$BATS_TEST_TMPDIR/awk.log"
    rc=0
    PATH="$shim:$PATH" "$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; exit $?' _ "$BATS_TEST_TMPDIR/del.sh" "$c" || rc=$?
    [ "$rc" -eq 1 ] || { echo "rc $rc (want 1) for $c"; return 1; }
  done
  for c in '/bin/rm x' 'RM x' "r''m x" 'x=rm' 'a;rm b' 'find . -delete' "find . -de'l'ete" 'find . -"delete"' 'find . -de\lete' '`rm x`' 'x=`rm x`'; do
    : > "$BATS_TEST_TMPDIR/awk.log"
    PATH="$shim:$PATH" "$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; exit 0' _ "$BATS_TEST_TMPDIR/del.sh" "$c"
    [ -s "$BATS_TEST_TMPDIR/awk.log" ] || { echo "awk did not run for: $c"; return 1; }
  done
}

@test "main session: not judged by this hook" {
  run_hook $GUARD "$(bash_payload 'rm -rf "$TMPDIR/x"')"
  [ "$(decision)" != deny ]
}

@test "fix round 2: a quote-glued -delete and a backquote-wrapped command are judged" {
  u "find /etc/x -de'l'ete" OUTSIDE /etc/x
  u 'find ../x -"delete"' OUTSIDE ../x
  u 'find /Users -de\lete' OUTSIDE /Users
  u '`rm -rf .`' BARE .
  u 'x=`rm -rf .`' BARE .
  u 'rm `cat list`' EXPANSION '`cat'
  u '$(rm -rf .)' EXPANSION '$'
  dn "find /etc/x -de'l'ete" "is outside them" || return 1
  dn 'find . -"delete"' "is too broad" || return 1
  dn 'x=`rm -rf .`' "is too broad" || return 1
  denied 'echo `rm -rf .`' || return 1
}

# Found by the 0.8.4 differential (0.8.5 task 3): spellings the old segment
# parser denied that the first version of the gate let through.
@test "deny: an expansion glued to the tool name, and a glob find start directory" {
  denied 'rm${IFS}-rf${IFS}`pwd`' || return 1
  denied 'rm${IFS}-rf${IFS}$PWD' || return 1
  denied 'rm$x -rf src' || return 1
  denied 'find src/* -delete' || return 1
  denied 'find src/a?/b -delete' || return 1
  allowed "find src -name '*.tmp' -delete" || return 1
  allowed "find src -delete" || return 1
}

# Fix round 1, finding 1: an expansion glued to the tool name after a path.
@test "fix round 1: rm\$x/abs, /bin/rm\$x/abs and find\$x are triggers" {
  u 'x=" -rf "; rm$x/Users/u/p' EXPANSION 'rm$x/Users/u/p' || return 1
  u 'x=" -rf "; /bin/rm$x/Users/u/p' EXPANSION '/bin/rm$x/Users/u/p' || return 1
  u 'x=" "; find$x . -delete' EXPANSION 'find$x' || return 1
  u 'x=" "; find$x. -delete' EXPANSION 'find$x.' || return 1
  u 'x=" "; find$x/Users -delete' EXPANSION 'find$x/Users' || return 1
  u 'find$x . -delete' EXPANSION 'find$x' || return 1
}
@test "fix round 1: a glued expansion on rm of an ancestor of the root is denied end to end" {
  denied "x=' -rf '; rm\$x$(dirname "$ROOT")" || return 1
}

# 0.8.5 task 5: a temp tree is harmless only below its top level, and never
# inside a Claude tree that is not the session's own scratchpad.
@test "unit: a glob at the top of a temp tree, with a literal prefix that cannot start claude-, is BARE" {
  u 'rm -f /tmp/mk-*.tmp' BARE '/tmp/mk-*.tmp' || return 1
  u 'rm -rf /private/tmp/b*' BARE '/private/tmp/b*' || return 1
  u 'rm -rf /tmp/a?b' BARE '/tmp/a?b' || return 1
  u 'rm -rf /var/folders/7n/abc/T*' BARE '/var/folders/7n/abc/T*' || return 1
  u 'rm -rf /var/folders/7n/abc/T/x*' BARE '/var/folders/7n/abc/T/x*' || return 1
}
@test "unit: a glob that can name a claude- directory is OUTSIDE at any depth" {
  local w
  for w in '/tmp/*' '/private/tmp/*' '/private/tmp/cl*' '/tmp/[ab]x' '/var/folders/*/x' '/var/folders/7n/*/T' \
    '/var/folders/7n/abc/T/*' '/var/folders/7n/abc/T/cl*' '/var/folders/7n/abc/T/x/*' '/tmp/x/Cl*' \
    '/tmp/build-x/*' '/tmp/build-x/*.o' '/tmp/build-x/c?x' '/tmp/claude-notes'; do
    u "rm -rf $w" OUTSIDE "$w" || return 1
  done
}
@test "unit: a plain temp name, or a glob whose prefix cannot start claude-, passes below the top" {
  u1 'rm -rf /tmp/build-x' || return 1
  u1 'rm -f /tmp/build-x/out-*.o' || return 1
  u1 'rm -rf /private/tmp/build-x' || return 1
}
@test "unit: grouping and extended glob syntax cannot pass" {
  u "bash -O extglob -c 'rm -rf /private/tmp/c@(laude-501)'" BARE '/private/tmp/c@(' || return 1
  u "bash -O extglob -c 'rm -rf /private/tmp/@(claude-501|x)'" BARE '/private/tmp/@(' || return 1
  u "bash -O extglob -c 'rm -rf /tmp/!(zzz)'" BARE '/tmp/!(' || return 1
  u 'rm -rf /private/tmp/claude(-)501/other/sess/scratchpad' BARE '/private/tmp/claude(' || return 1
  u "bash -O extglob -c 'rm -rf /Users/u/p/.c@(laude)'" BARE '/Users/u/p/.c@(' || return 1
  u 'f() { rm -f a.o; }; f' BARE 'f(' || return 1
  u "zsh -o extendedglob -c 'rm -rf /private/tmp/^keep'" OUTSIDE '/private/tmp/^keep' || return 1
  u "zsh -o extendedglob -c 'rm -rf /private/tmp/c#laude-501/other/sess/scratchpad'" OUTSIDE '/private/tmp/c#laude-501/other/sess/scratchpad' || return 1
  u 'rm -rf ^src' BARE '^src' || return 1
  u 'rm -f notes#1.txt' BARE 'notes#1.txt' || return 1
  u 'rm -rf /Users/u/p/^x' BARE '/Users/u/p/^x' || return 1
}
@test "unit: a comment marker is not a glob" {
  u1 'rm -rf dist # clean' || return 1
  u1 'rm -rf dist #clean' || return 1
}
@test "unit: with no scratchpad known, the cleanup path of the own scratchpad is OUTSIDE" {
  u 'rm -rf /private/tmp/claude-501/x/y/scratchpad/coder-s1' OUTSIDE /private/tmp/claude-501/x/y/scratchpad/coder-s1 || return 1
}
@test "task 5 e2e: without transcript_path the own scratchpad cleanup is denied" {
  run_hook $GUARD "$(bash_payload "rm -rf $TT_SP/coder-s1" agent-1)"
  [ "$(decision)" = deny ]
}
@test "unit: a Claude tree below a temp tree is OUTSIDE unless it is the own scratchpad" {
  u 'rm -rf /tmp/claude-501' OUTSIDE /tmp/claude-501 || return 1
  u 'rm -rf /tmp/a/Claude-x/b' OUTSIDE /tmp/a/Claude-x/b || return 1
  u 'rm -rf /private/tmp/claude-501/other/sess/scratchpad/x' OUTSIDE /private/tmp/claude-501/other/sess/scratchpad/x /Users/u/p /Users/u/p /private/tmp/claude-501/x/y/scratchpad || return 1
  u 'rm -rf /private/tmp/claude-501/x/*' OUTSIDE '/private/tmp/claude-501/x/*' || return 1
  u1 'rm -rf /private/tmp/claude-501/x/y/scratchpad/coder-s1' /Users/u/p /Users/u/p /private/tmp/claude-501/x/y/scratchpad || return 1
  u1 'rm -rf /private/tmp/claude-501/x/y/scratchpad/coder-*' /Users/u/p /Users/u/p /private/tmp/claude-501/x/y/scratchpad || return 1
}
@test "unit: with the root under /tmp, a plain /tmp path is still OUTSIDE" {
  u 'rm -rf /tmp/x' OUTSIDE /tmp/x /tmp/proj || return 1
}
# The class is pinned by a marker text unique to it ("is too broad" is BARE,
# "may only name paths" is OUTSIDE) wherever $PROJ lies outside the temp trees.
# Where it lies inside one (Linux /tmp, macOS /var/folders) the root drops that
# tree and the delete gate denies every word as OUTSIDE, so only the denial is
# checked there.
@test "task 5 e2e: top-level globs and other sessions' Claude trees are denied" {
  local c w
  for c in 'rm -f /tmp/mk-*.tmp' 'rm -rf /private/tmp/b*'; do
    w="${c#rm -* }"
    case "$PROJ" in
      /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) denied "$c" || return 1 ;;
      *) dn_new "$c" 'is too broad' "$w" || return 1 ;;
    esac
  done
  for c in 'rm -rf /tmp/*' 'rm -rf /private/tmp/*' 'rm -rf /private/tmp/cl*' 'rm -rf /var/folders/*/x' \
    'rm -rf /tmp/claude-501' 'rm -rf /private/tmp/claude-501/other/sess/scratchpad/x' \
    'rm -rf /tmp/a/Claude-x/b' 'rm -rf /tmp/build-x/*' 'rm -rf /tmp/x/Cl*'; do
    w="${c#rm -* }"
    case "$PROJ" in
      /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) denied "$c" || return 1 ;;
      *) dn_new "$c" 'may only name paths' "$w" || return 1 ;;
    esac
  done
}
@test "task 5 e2e: the own scratchpad, glob included, still passes after the lookup" {
  allowed "rm -rf $TT_SP/coder-s1" || return 1
  allowed "rm -rf $TT_SP/coder-*" || return 1
  allowed "rm -rf $TROOT_LOGICAL/claude-$TT_UID/$TT_SLUG/$TT_SID/scratchpad/coder-*" || return 1
}

# Fix round 2 (task 5).
@test "unit: a group that starts a word, with its closing parenthesis glued to text, is BARE" {
  u 'rm -rf (.c|x)laude' BARE '(.c|x)laude' || return 1
  u 'rm -rf (.c|)laude' BARE '(.c|)laude' || return 1
  u 'rm -rf (#a1).claudx' BARE '#a1' || return 1
  u 'rm -rf (#a1)/private/tmp/xlaude-501/other/sess/scratchpad' BARE '#a1' || return 1
}
@test "unit: parentheses that are separators stay allowed" {
  u1 'find src \( -name a -o -name b \) -delete' || return 1
  u1 '(cd src && rm -f a.o)' || return 1
  u1 '(cd src; rm -f a.o) && ls' || return 1
  u1 'if (rm -f a.o); then :; fi' || return 1
}
@test "unit: a # is a comment only at the start of a shell word" {
  u1 'rm -rf dist # clean' || return 1
  u1 'rm -rf dist #clean' || return 1
  u1 "$(printf '# cleanup\nrm -rf dist')" || return 1
  u "zsh -o extendedglob -c 'rm -rf /private/tmp/claude=#-501/other/sess/scratchpad'" BARE '#-501/other/sess/scratchpad' || return 1
  u 'rm -rf /private/tmp/c=#laude-501/other/sess/scratchpad' BARE '#laude-501/other/sess/scratchpad' || return 1
  u 'rm -rf .claud=#e' BARE '#e' || return 1
  u 'rm -rf /Users/u/p/.claud=#e' BARE '#e' || return 1
  u 'rm -rf dist;#clean' BARE '#clean' || return 1
  u 'rm -rf dist&&#x' BARE '#x' || return 1
  u 'rm -rf .claud\ #e' BARE '#e' || return 1
  u "rm -rf 'a '#b" BARE '#b' || return 1
  u 'rm -rf dist ## clean' BARE '#' || return 1
}
@test "unit: a find start directory with ^ is BARE" {
  u 'find src/^x -delete' BARE 'src/^x' || return 1
}

# Fix round 3 (task 5).
@test "unit: a marker byte in the view denies as BARE, and no control byte is reported" {
  local stx=$'\002' etx=$'\003' c
  for c in "rm -rf dist ${stx}#.claude" "rm -rf dist ${etx}#.claude" "zsh -o extendedglob -c 'rm -rf dist ${stx}#.claude'" "rm -rf dist #(foo)"; do
    got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$c")"
    case "$got" in "0 BARE "*) ;; *) echo "unit: '$c' -> '$got'"; return 1 ;; esac
    case "$got" in *[[:cntrl:]]*) echo "control byte in the word of: $c"; return 1 ;; esac
  done
}
@test "unit: ~ inside a word is a glob character" {
  u "zsh -o extendedglob -c 'rm -rf (.claude~x)'" BARE '.claude~x' || return 1
  u "zsh -o extendedglob -c 'rm -rf (.claude~x|zzz)'" BARE '.claude~x' || return 1
  u "zsh -o extendedglob -c 'mv (.claude~x) src/'" BARE '.claude~x' || return 1
  u "zsh -o extendedglob -c 'rm -rf .claude~x/*'" BARE '.claude~x/*' || return 1
  u 'rm -f notes.txt~' BARE 'notes.txt~' || return 1
  u 'rm -rf ~/x' EXPANSION '~/x' || return 1
}

# Final fix wave. C1: a lane under .claude/worktrees is an ordinary project path.
@test "unit: a path below a lane is ordinary; the lane root and a Claude name below it are not" {
  local L=/Users/u/p/.claude/worktrees/L
  u1 "mv $L/src/a.ts $L/src/b.ts" || return 1
  u1 "rm -f $L/src/old.ts" || return 1
  u1 'rm -rf .claude/worktrees/L/dist' || return 1
  u1 "cd $L/src && rm -f a.o" || return 1
  u "git -C $L mv src/a.ts src/b.ts" OUTSIDE "$L" || return 1
  u "cd $L && rm -rf dist" OUTSIDE "$L" || return 1
  u "rm -rf $L" OUTSIDE "$L" || return 1
  u 'rm -rf .claude/worktrees/L' OUTSIDE .claude/worktrees/L || return 1
  u 'rm -rf .claude/worktrees' BARE .claude/worktrees || return 1
  u 'rm -rf /Users/u/p/.claude/worktrees' BARE /Users/u/p/.claude/worktrees || return 1
  u 'rm -rf /Users/u/p/.claude/worktrees/*/src' BARE '/Users/u/p/.claude/worktrees/*/src' || return 1
  u "rm -rf $L/.claude" BARE "$L/.claude" || return 1
  u "rm -rf $L/.cl*" BARE "$L/.cl*" || return 1
  u "rm -rf $L/src/../x" OUTSIDE "$L/src/../x" || return 1
  u "rm -rf $L/.CLAUDE/x" BARE "$L/.CLAUDE/x" || return 1
  u "rm -rf $L/src/*" BARE "$L/src/*" || return 1
  u 'rm -rf .claude/worktrees/L/.claude/x' BARE .claude/worktrees/L/.claude/x || return 1
  u 'rm -rf .claude/worktrees/L/*' BARE '.claude/worktrees/L/*' || return 1
  u 'rm -rf .claude/worktrees/*/x' BARE '.claude/worktrees/*/x' || return 1
  u 'rm -rf .Claude/worktrees/L/x' BARE .Claude/worktrees/L/x || return 1
}
@test "e2e: a lane of a parallel run can move and delete below itself" {
  local L="$ROOT/.claude/worktrees/mk-r1-a" c
  git -C "$ROOT" worktree add -q "$L" -b mk-r1-a 2>/dev/null || mkdir -p "$L"
  mkdir -p "$L/src" "$L/dist"
  for cwd in "$ROOT" "$L"; do
    for c in "mv $L/src/a.ts $L/src/b.ts" "rm -f $L/src/old.ts" "rm -rf .claude/worktrees/mk-r1-a/dist" "git mv src/a.ts src/b.ts"; do
      [ "$cwd" = "$ROOT" ] && [ "$c" = "git mv src/a.ts src/b.ts" ] && continue
      [ "$cwd" = "$L" ] && [ "${c#rm -rf .claude}" != "$c" ] && continue
      run_hook $GUARD "$(sp_payload "$c" | jq -c --arg cwd "$cwd" '.cwd = $cwd')"
      [ "$(decision)" != deny ] || { echo "denied (cwd $cwd): $c -- $(reason)"; return 1; }
    done
  done
  for c in "rm -rf $L" "rm -rf $ROOT/.claude/worktrees" "rm -rf .claude/worktrees/mk-r1-a" "rm -rf $ROOT/.claude/worktrees/*/src" \
    "rm -rf $L/../x" "rm -rf $L/.claude" "true \"\"; cd $L && rm -rf dist" "git -C $L mv src/a.ts src/b.ts"; do
    denied "$c" || return 1
  done
  # 0.8.6: the cd that opens the command is excused; 0.8.7 R2: one after
  # plain text too (this line was a deny before R2).
  allowed "cd $L && rm -rf dist" || return 1
  allowed "true; cd $L && rm -rf dist" || return 1
}

# I1: after a directory change into a temp tree (or with any word harmless only
# through one), a relative word is judged by the Claude-tree tests too.
@test "unit: a relative Claude-tree name after a directory change into a temp tree is OUTSIDE" {
  u 'cd /tmp/x && rm -rf claude-501' OUTSIDE claude-501 || return 1
  u 'cd /tmp/x && rm -rf Claude-501' OUTSIDE Claude-501 || return 1
  u 'cd /tmp/x && rm -rf c*' OUTSIDE 'c*' || return 1
  u 'cd /tmp/x && rm -rf claude-*' OUTSIDE 'claude-*' || return 1
  u 'pushd /tmp/x; rm -rf claude-501/a/b/scratchpad' OUTSIDE claude-501/a/b/scratchpad || return 1
  u 'cd /tmp/x && cd claude-501 && rm -rf a' OUTSIDE claude-501 || return 1
  u 'git -C /tmp/x rm -rf claude-501' OUTSIDE claude-501 || return 1
  u 'git -C /var/folders/zz/abc/T/x rm -rf claude-501' OUTSIDE claude-501 || return 1
  u 'git -C /var/folders/zz/abc/T rm -rf claude-501' OUTSIDE /var/folders/zz/abc/T || return 1
  u 'cd /var/folders/zz/abc/T/x && rm -rf claude-*' OUTSIDE 'claude-*' || return 1
  u 'cd /var/folders/zz/abc/T && rm -rf claude-*' OUTSIDE /var/folders/zz/abc/T || return 1
  u 'rm -rf /tmp/x/a claude-501' OUTSIDE claude-501 || return 1
  u 'rm -rf /tmp/x/a c*' OUTSIDE 'c*' || return 1
  u1 'cd src && rm -f claude-notes.md' || return 1
  u1 'rm -f claude-notes.md' || return 1
  u1 'cd src && rm -rf out/*' || return 1
  u1 'cd /Users/u/p/src && rm -f claude-notes.md' || return 1
  u1 'git -C src rm claude-notes.md' || return 1
  u1 'cd /tmp/build-x && rm -rf out' || return 1
  u1 'cd /tmp/build-x && rm -rf out/dist x.o' || return 1
  u1 'git -C /tmp/build-x rm -rf out' || return 1
  u1 'rm -rf /tmp/build-x/out' || return 1
}
@test "e2e: cd into a temp tree, then a Claude-tree name, is denied" {
  local c
  # (Whether /tmp or /var/folders is a harmless tree here depends on where the
  # fixture root lies; the unit test above pins the class.)
  for c in "cd /tmp/x && rm -rf claude-$TT_UID" "cd /var/folders/zz/abc/T && rm -rf claude-*" \
    "git -C /var/folders/zz/abc/T rm -rf claude-$TT_UID" "cd /tmp/x && cd claude-$TT_UID && rm -rf a"; do
    denied "$c" || return 1
  done
  allowed "cd $ROOT/src && rm -rf out" || return 1
}
# D1
@test "unit: a SOH byte in the view denies as BARE" {
  u $'find src \001 -delete' BARE '(control byte)' || return 1
  u $'rm -rf dist \001 x' BARE '(control byte)' || return 1
}
# M1
@test "unit: a trigger name spelled with a dollar-quote is a trigger" {
  u "\$'rm' -rf x" EXPANSION '$rm' || return 1
  u '$"rm" -rf .' EXPANSION '$rm' || return 1
  u "\$'find' . -delete" EXPANSION '$find' || return 1
  u1 "echo \$'plain'" || return 1
  u1 'ls $rm' || return 1
}

# Closing round. R1: dollar-quoted trigger names and -delete.
@test "unit: a dollar-quoted trigger name or -delete is seen" {
  local c
  for c in "find . \$'-delete'" 'find . $"-delete"' "find . -de\$'l'ete" "find . -delete\$''" "find src \$'-delete'" \
    "\$'r'\$'m' -rf ." '$"r"$"m" -rf .' "\$'rm'\$'dir' /Users/u/p/src" "r\$'m' -rf ."; do
    got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY"' _ "$BATS_TEST_TMPDIR/del.sh" "$c")"
    case "$got" in "0 "*) ;; *) echo "unit: $c -> '$got' (want a hit)"; return 1 ;; esac
  done
  u1 "find src -name '*.pyc' -delete" || return 1
  u1 'echo $HOME' || return 1
  u1 "echo \$form \$'x'" || return 1
  u "find src \$'-delete'" EXPANSION '$-delete' || return 1
  u '$"r"$"m" -rf x' EXPANSION '$r$m' || return 1
  u1 'git commit -m "costs $5"' || return 1
  u1 "echo \$'plain'" || return 1
}
@test "e2e: a dollar-quoted -delete or trigger name is denied; plain dollar commands pass" {
  local c
  for c in "find . \$'-delete'" 'find . $"-delete"' "find . -de\$'l'ete" "find . -delete\$''" "\$'r'\$'m' -rf ." \
    "\$'rm'\$'dir' $ROOT/src" "r\$'m' -rf ."; do
    denied "$c" || return 1
  done
  allowed 'echo $HOME' || return 1
  allowed 'echo "costs $5"' || return 1
  allowed "find src -name '*.pyc' -delete" || return 1
}
@test "unit: the lane root is OUTSIDE (the cd/-C sentence), .claude/worktrees is BARE" {
  u 'rm -rf .claude/worktrees/L' OUTSIDE .claude/worktrees/L || return 1
  u 'rm -rf /Users/u/p/.claude/worktrees/L' OUTSIDE /Users/u/p/.claude/worktrees/L || return 1
  u 'rm -rf .claude/worktrees' BARE .claude/worktrees || return 1
  u 'rm -rf .claude/worktrees/*' BARE '.claude/worktrees/*' || return 1
  dn_new 'cd .claude/worktrees/L && rm -rf dist' "drop the" .claude/worktrees/L || return 1
}

# 0.8.6: a leading `cd <root>` (or `cd <lane root>`) is excused; nothing else is.
# ul1 CMD [ROOT] -- the lead rule, then the gate: passes.
ul1() {
  local r="${2:-/Users/u/p}" got
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=$2; _MK_GS_PROOT=$2; _MK_GS_CWD=$2; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
    _mk_gs_del_lead "$3"; _mk_gs_del_hit "$3"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$r" "$1")"
  case "$got" in "1 "*) ;; *) echo "unit: $1 -> '$got' (want pass)"; return 1 ;; esac
}
# ul CMD WHY WORD [ROOT] -- the lead rule, then the gate: rc 0, the class, the word.
ul() {
  local r="${4:-/Users/u/p}" got
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=$2; _MK_GS_PROOT=$2; _MK_GS_CWD=$2; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
    _mk_gs_del_lead "$3"; _mk_gs_del_hit "$3"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$r" "$1")"
  [ "$got" = "0 $2 $3" ] || { echo "unit: $1 -> '$got' (want '0 $2 $3')"; return 1; }
}

@test "unit: a leading cd to the root or a lane root is excused" {
  local R=/Users/u/p L=/Users/u/p/.claude/worktrees/mk-1.2_x nl='
'
  ul1 "cd $R && rm -f a.o" || return 1
  ul1 "cd $R&&rm -f a.o" || return 1
  ul1 "cd $R; rm -rf dist" || return 1
  ul1 "cd $R ; mv src/a.ts src/b.ts" || return 1
  ul1 "cd $R${nl}rm -rf dist" || return 1
  ul1 "cd $R ${nl}rm -rf dist" || return 1
  ul1 "cd $R && rm $R/src/a.ts" || return 1
  ul1 "cd $R && find src -name '*.pyc' -delete" || return 1
  ul1 "cd $R && git commit -q -m 'rm the old file' && rm -f \"a b.txt\"" || return 1
  ul1 "cd $L && rm -rf dist" || return 1
  ul1 "cd $L; mv src/a.ts src/b.ts" || return 1
  ul1 "cd /srv/a-b_c.d/@x%+,:1 && rm x" /srv/a-b_c.d/@x%+,:1 || return 1
}

@test "unit: after a leading cd every other word is judged as before" {
  local R=/Users/u/p L=/Users/u/p/.claude/worktrees/L
  ul "cd $R && rm -rf $R" OUTSIDE "$R" || return 1
  ul "cd $R && rm -rf $R/" OUTSIDE "$R/" || return 1
  ul "cd $R && git -C $R rm x" OUTSIDE "$R" || return 1
  ul "cd $R && rm -rf ." BARE . || return 1
  ul "cd $R && rm -rf *" BARE '*' || return 1
  ul "cd $R && rm -rf .claude" BARE .claude || return 1
  ul "cd $R && cd .. && rm -rf p" OUTSIDE .. || return 1
  ul "cd $R; cd /etc && rm x" OUTSIDE /etc || return 1
  ul "cd $R && rm -rf \$HOME/x" EXPANSION '$HOME/x' || return 1
  ul "cd $R && ls | xargs rm" PIPE xargs || return 1
  ul "cd $L && rm -rf $L" OUTSIDE "$L" || return 1
  ul "cd $L && rm -rf .claude" BARE .claude || return 1
  # (Lead rule alone, no mid rule: the hook excuses this second cd by R2,
  # 0.8.7 Task 11; its verdict is pinned in the R2 tests.)
  ul "cd $R && cd $L && rm x" OUTSIDE "$L" || return 1
}

@test "unit: a cd to the root that is not the leading one stays denied" {
  local R=/Users/u/p nl='
'
  ul " cd $R && rm x" OUTSIDE "$R" || return 1
  ul "cd  $R && rm x" OUTSIDE "$R" || return 1
  ul "cd $R/ && rm x" OUTSIDE "$R/" || return 1
  ul "cd \"$R\" && rm x" OUTSIDE "$R" || return 1
  ul "cd '$R' && rm x" OUTSIDE "$R" || return 1
  ul "cd $R || rm x" OUTSIDE "$R" || return 1
  ul "cd $R | rm x" OUTSIDE "$R" || return 1
  ul "cd $R & rm x" OUTSIDE "$R" || return 1
  ul "cd $R rm -rf x" OUTSIDE "$R" || return 1
  ul "cd $R -P; rm x" OUTSIDE "$R" || return 1
  ul "cd -P $R; rm x" OUTSIDE "$R" || return 1
  ul "cd $R \\${nl}&& rm x" OUTSIDE "$R" || return 1
  ul "cd $R\\${nl}/.. && rm -rf p" OUTSIDE "$R" || return 1
  ul "pushd $R && rm x" OUTSIDE "$R" || return 1
  ul "CD $R && rm x" OUTSIDE "$R" || return 1
  # (Lead rule alone, no mid rule, for this line and the one with a newline
  # below: the hook excuses these cds by R2, 0.8.7 Task 11.)
  ul "true; cd $R && rm x" OUTSIDE "$R" || return 1
  ul "rm -rf \"x;cd\" $R" OUTSIDE "$R" || return 1
  ul "rm x >| cd $R" OUTSIDE "$R" || return 1
  ul "rm -rf x${nl}cd $R; rm y" OUTSIDE "$R" || return 1
  ul "cd /Users/u/p2 && rm x" OUTSIDE /Users/u/p2 || return 1
  ul "cd /Users/u && rm -rf p" OUTSIDE /Users/u || return 1
  ul "cd $R/.claude/worktrees/.. && rm -rf x" OUTSIDE "$R/.claude/worktrees/.." || return 1
  ul "cd $R/.claude/worktrees/. && rm -rf L" BARE "$R/.claude/worktrees/." || return 1
  ul "cd $R/.claude/worktrees/ && rm -rf L" BARE "$R/.claude/worktrees/" || return 1
  ul "cd $R/.claude/worktrees/L* && rm -rf x" BARE "$R/.claude/worktrees/L*" || return 1
  ul "cd $R/.claude/worktrees/L/ && rm -rf x" OUTSIDE "$R/.claude/worktrees/L/" || return 1
}

@test "unit: a root the shell would not read literally is not excused" {
  ul 'cd /Users/u/$p && rm x' EXPANSION '/Users/u/$p' '/Users/u/$p' || return 1
  ul 'cd /Users/u/p* && rm x' OUTSIDE '/Users/u/p*' '/Users/u/p*' || return 1
  ul 'cd /Users/u/a=b && rm x' OUTSIDE /Users/u/a '/Users/u/a=b' || return 1
  ul 'cd /Users/u/pé && rm x' OUTSIDE '/Users/u/pé' '/Users/u/pé' || return 1
}

@test "unit: without the lead rule's word the gate is unchanged" {
  u "cd /Users/u/p && rm -f a.o" OUTSIDE /Users/u/p || return 1
}

@test "e2e: a leading cd to the project root or a lane root passes" {
  local c L="$ROOT/.claude/worktrees/mk-1" P
  P="$(cd -P "$ROOT" && pwd -P)"
  mkdir -p "$L"
  for c in "cd $ROOT && rm -rf dist" "cd $ROOT; mv src/a.ts src/b.ts" "cd $P && rm -f src/a.o" \
    "cd $L && rm -rf dist" "cd $ROOT
cat > notes.txt <<'EOF'
rm the old file
EOF"; do
    allowed "$c" || return 1
  done
  for c in "cd $ROOT && rm -rf $ROOT" " cd $ROOT && rm -rf dist" "cd $ROOT && rm -rf ." "true \"\"; cd $ROOT && rm x" \
    "cd \"$ROOT\" && rm x" "cd $ROOT \\
&& rm x" "cd $ROOT && rm -rf .claude" "rm -rf \"x;cd\" $ROOT" "git -C $ROOT rm x"; do
    denied "$c" || return 1
  done
  # 0.8.7 R2: a cd to the root after plain text is excused (a deny before R2).
  allowed "true; cd $ROOT && rm x" || return 1
}

# 0.8.7 R2 (v2): a `cd <root>` (or `cd <lane root>`) in the middle of the
# command is excused when all text before it is plain (_mk_gs_del_mid); every
# other word is judged as before.
# um CMD [ZSH] -- the lead and mid rules, then the gate: "RC WHY WORD".
um() {
  "$MK_BASH" -c 'set -f; . "$1"; [ -z "$3" ] || _MK_GS_ZSH=$3; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
    _mk_gs_del_lead "$2"; _mk_gs_del_mid "$2"; _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1" "${2:-}"
}
# um1 CMD [ZSH] -- passes. umd CMD WHY WORD [ZSH] -- rc 0, the class, the word.
um1() { local got; got="$(um "$1" "${2:-}")"; case "$got" in "1 "*) ;; *) echo "mid: $1 -> '$got' (want pass)"; return 1 ;; esac; }
umd() { local got; got="$(um "$1" "${4:-}")"; [ "$got" = "0 $2 $3" ] || { echo "mid: $1 -> '$got' (want '0 $2 $3')"; return 1; }; }
# umn CMD N -- the mid rule alone excuses N cds.
umn() {
  local got
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _mk_gs_del_mid "$2"; echo "$_MK_GS_DEL_MIDN"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
  [ "$got" = "$2" ] || { echo "mid count: $1 -> '$got' (want '$2')"; return 1; }
}

@test "0.8.7 R2 (v2): a cd to the root after plain text is excused" {
  local L="$ROOT/.claude/worktrees/mk-1"
  mkdir -p "$L"
  allowed "rm -rf $TT_SP/gen; cd $ROOT && ls src" || return 1
  allowed "rm -f $TT_SP/a.txt
cd $ROOT; git status" || return 1
  allowed "cd $TT_SP && rm -f a.txt; cd $ROOT && rm -f dist/a.js" || return 1
  allowed "rm -f $TT_SP/a; cd $L && rm -rf dist" || return 1
  allowed "rm -f a.o 2>/dev/null; cd $ROOT; rm -rf dist; cd $L&&rm -f b.o" || return 1
  allowed "cd $ROOT && rm -f a.o; cd $ROOT && rm -rf \"a b\"" || return 1
  # (Task 11b: the lead cd, then the lane by R2; the shell runs rm in the lane.)
  allowed "cd $ROOT && cd $L && rm x" || return 1
  allowed "rm -rf x
cd $ROOT; rm y" || return 1
  denied "rm -rf ';' cd $ROOT ';'" || return 1
  denied "rm \\; cd $ROOT \\;" || return 1
  denied "rm -rf x # y; cd $ROOT; z" || return 1
  denied "echo \"a\"; rm -rf x cd $ROOT" || return 1
  denied "rm -rf x | cd $ROOT; ls" || return 1
  denied "ls & cd $ROOT; rm -rf x; rm -rf $ROOT" || return 1
  denied "rm -rf x; cd $ROOT || rm -rf $ROOT" || return 1
  denied "rm -rf x; cd $ROOT/.. && rm -rf p" || return 1
  denied "rm -rf x; pushd $ROOT; rm y" || return 1
  denied "rm -rf x; cd $ROOT; rm -rf $ROOT" || return 1
  denied "cat <<E; cd $ROOT; rm x
E" || return 1
  # (The lead rule does not take a trailing slash: neither does R2.)
  denied "rm -f $TT_SP/a; cd $ROOT/ && ls" || return 1
  denied "rm -rf x; cd $ROOT; cd /; rm -rf y" || return 1
  denied "rm -rf x; cd \"$ROOT\"; rm y" || return 1
  denied "rm -rf x;cd $ROOT;rm -rf ../q" || return 1
  # (The lead rule takes no assignment before the cd, and R1 was dropped.)
  denied "A=1; cd $ROOT && rm x" || return 1
  # (The flat view reads the quoted ';' as a separator: the excuse keeps its place.)
  denied "rm -f a.o; cd $ROOT; rm -rf ';' cd $ROOT ';'" || return 1
  denied "rm -f a.o; cd $ROOT; rm -rf \"x;cd\" $ROOT" || return 1
}

@test "0.8.7 R2 (v2) unit: only a cd after plain text is excused, at its own place" {
  local R=/Users/u/p L=/Users/u/p/.claude/worktrees/mk-1.2_x c got nl='
'
  um1 "rm -f a.o; cd $R && rm -rf dist" || return 1
  um1 "rm -f a.o&&cd $R&&rm -rf dist" || return 1
  um1 "rm -f a.o;cd $R ;rm -rf dist" || return 1
  um1 "rm -f a.o${nl}cd $R${nl}rm -rf dist" || return 1
  um1 "rm -f a.o${nl}cd $R ${nl}rm -rf dist" || return 1
  um1 "rm -f a.o; cd $L && rm -rf dist" || return 1
  um1 "rm -f a.o >x.log; cd $R; rm b.o; cd $L; rm c.o; cd $R" || return 1
  um1 "rm -f a.o; cd $R && rm -f \"a b\" 'c'" || return 1
  um1 "cd $R && rm -f a.o; cd $L && rm -rf dist" || return 1
  um1 "cd $R && cd $L && rm x" || return 1
  # Every other word is judged as before.
  umd "rm -f a.o; cd $R && rm -rf $R" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd $R && rm -rf ../q" OUTSIDE ../q || return 1
  umd "rm -f a.o; cd $R && rm -rf ." BARE . || return 1
  umd "rm -f a.o; cd $R; cd .. && rm -rf p" OUTSIDE .. || return 1
  umd "rm -f a.o; cd $L && rm -rf $L" OUTSIDE "$L" || return 1
  # Not excused: the text before is not plain, or the cd is not a whole
  # simple command of exactly that shape.
  umd "rm -f a.o;  cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd  $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd $R  ; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd $R/; rm x" OUTSIDE "$R/" || return 1
  umd "rm -f a.o; cd $R rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd $R | rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd $R >f; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; CD $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; A=1 cd $R; rm x" OUTSIDE "$R" || return 1
  umd "A=1; cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f \$X; cd $R; rm x" EXPANSION '$X' || return 1
  umd "rm -f 'a'; cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a\\ b; cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o >&&cd $R; ls" OUTSIDE "$R" || return 1
  umd "rm -rf >cd $R; cd $R; ls" OUTSIDE "$R" || return 1
  umd "rm -rf x >${nl}cd $R; ls" OUTSIDE "$R" || return 1
  umn "rm -f a.o; . ./env.sh; cd $R; rm x" 0 || return 1
  umn "rm -f a.o; source env.sh; cd $R; rm x" 0 || return 1
  umn "rm -f a.o &&& cd $R; rm x" 0 || return 1
  # At most 64 simple commands are read.
  c="$(printf 'true;%.0s' $(seq 63))"
  umn "${c} cd $R; rm x" 1 || return 1
  umn "true;${c} cd $R; rm x" 0 || return 1
  umd "rm -f a.o; set -e; cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; ln -s a b; cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; Path=x; cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; ENV=x ls; cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cat <<<x; cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o & cd $R; rm x" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd $R & rm x" OUTSIDE "$R" || return 1
  # Each excused cd keeps its own place: a later cd of the same shape after
  # text that is not plain is judged.
  umd "rm -f a.o; cd $R; rm -rf ';' cd $R ';'" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd $R; rm \\; cd $R; ls" OUTSIDE "$R" || return 1
  umd "rm -f a.o; cd $R; echo \"\"; cd $R; rm x" OUTSIDE "$R" || return 1
  # The interface: one "K T" line per excused cd (K: the separator words before it).
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _mk_gs_del_mid "$2"; printf "%s|%s." "$_MK_GS_DEL_MIDN" "$_MK_GS_DEL_MID"' _ "$BATS_TEST_TMPDIR/del.sh" "rm a 2>f && cd $R; ls${nl}cd $L")"
  [ "$got" = "2|3 $R${nl}5 $L${nl}." ] || { echo "mid list: '$got'"; return 1; }
  # The fallback (no zsh): the same excuse, the same denies.
  um1 "rm -f a.o 2>/dev/null; cd $R && rm -rf dist" /nonexistent/zsh || return 1
  umd "rm -f a.o 2>/dev/null; cd $R; rm -rf $R" OUTSIDE "$R" /nonexistent/zsh || return 1
  umd "rm -f a.o 2>/dev/null; cd $R; rm -rf ../y" OUTSIDE ../y /nonexistent/zsh || return 1
}

# 0.8.7 Task 11b: the mid scan stops at a reserved word or precommand and at
# an empty simple command (two separators in a row), so an excused cd is
# always one the shell runs at that point, at top level.
@test "0.8.7 R2 (11b): no excuse after a reserved word, a precommand or an empty command" {
  local R=/Users/u/p c w nl='
'
  for c in "rm -f a.o; if false; then${nl}cd $R${nl}fi; rm -rf src" "rm -f a.o; coproc${nl}cd $R${nl}rm -rf src" \
    "rm -f a.o; time${nl}cd $R${nl}rm -rf src" "rm -f a.o; for x in a b; cd $R; rm -rf src" \
    "rm -f a.o;; cd $R; rm -rf src" "rm -f a.o; cd $R;& rm -rf src" "rm -f a.o; while false; do${nl}cd $R; done" \
    "rm -f a.o; repeat 0 cd $R; rm x" "rm -f a.o;${nl}cd $R; rm x" "rm -f a.o &&${nl}cd $R; rm x" \
    "rm -f a.o${nl}${nl}cd $R; rm x" "rm -f a.o; cd $R;| rm x" "rm -f a.o; cd $R&&&rm x"; do
    umd "$c" OUTSIDE "$R" || return 1
  done
  for w in if then else elif fi for while until do done case esac select coproc time function noglob nocorrect \
    builtin command exec nohup repeat foreach -; do
    umn "rm -f a.o; $w x; cd $R; rm y" 0 || return 1
    umn "rm -f a.o; $w; cd $R; rm y" 0 || return 1
  done
  # A plain simple command before the cd still lets it through.
  umn "rm -f a.o; timeout 5 ls; ifconfig; cd $R; rm y" 1 || return 1
  for c in "rm -f a.o; if false; then${nl}cd $ROOT${nl}fi; rm -rf src" "rm -f a.o;; cd $ROOT; rm -rf src" \
    "rm -f a.o; time${nl}cd $ROOT${nl}rm -rf src" "rm -f a.o; for x in a b; cd $ROOT; rm -rf src"; do
    denied "$c" || return 1
  done
}

# 0.8.6: the session scratchpad itself is a harmless word (`rm -rf <sp>/x; ls <sp>`).
@test "unit: the scratchpad itself is harmless; above it and a root inside it are not" {
  local R=/Users/u/p SP=/private/tmp/claude-501/x/y/scratchpad
  u1 "rm -rf $SP/coder-s1; ls $SP" $R $R $SP || return 1
  u1 "ls $SP/; rm -rf $SP/a" $R $R $SP || return 1
  u1 "cd $SP && rm -rf coder-s1" $R $R $SP || return 1
  u1 "rm -rf $SP" $R $R $SP || return 1
  u1 "mv $SP//./ $SP/x" $R $R $SP || return 1
  u "rm -rf $SP/.." OUTSIDE "$SP/.." $R $R $SP || return 1
  u "rm -rf /private/tmp/claude-501/x/y" OUTSIDE /private/tmp/claude-501/x/y $R $R $SP || return 1
  u "rm -rf /private/tmp/claude-501/x/y/scratchpad2" OUTSIDE /private/tmp/claude-501/x/y/scratchpad2 $R $R $SP || return 1
  u "cd $SP && rm -rf *" BARE '*' $R $R $SP || return 1
  u "cd $SP && rm -rf ." BARE . $R $R $SP || return 1
  u "rm -rf $SP" OUTSIDE "$SP" $R $R || return 1
  # A project that lies inside the scratchpad: the root and every ancestor of it stay outside.
  u "rm -rf $SP" OUTSIDE "$SP" $SP/proj $SP/proj $SP || return 1
  u "rm -rf $SP/proj" OUTSIDE "$SP/proj" $SP/proj $SP/proj $SP || return 1
  u "rm -rf $SP/a" OUTSIDE "$SP/a" $SP/a/proj $SP/a/proj $SP || return 1
  u "rm -rf $SP" OUTSIDE "$SP" $SP $SP $SP || return 1
  u1 "rm -rf $SP/proj/dist $SP/other" $SP/proj $SP/proj $SP || return 1
}

@test "e2e: cleaning a scratchpad child and listing the scratchpad passes" {
  allowed "rm -rf $TT_SP/coder-s3; ls $TT_SP" || return 1
  allowed "cd $TT_SP && rm -rf coder-s3" || return 1
  denied "rm -rf $TT_SP/.." || return 1
  denied "rm -rf ${TT_SP%/scratchpad}" || return 1
}

# 0.8.6: the body of a quoted heredoc that feeds python or node is not shell
# text; the delete gate does not judge it. A body that `cat` writes to a file
# is judged (review, 2026-11-18: the same command can run that file).
# ub1 CMD -- the body rule, then the gate: passes.
ub1() {
  local got
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
    _mk_gs_del_body "$2"; _mk_gs_del_hit "$_MK_GS_DEL_BODY"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
  case "$got" in "1 "*) ;; *) echo "unit: $1 -> '$got' (want pass)"; return 1 ;; esac
}
# ub CMD WHY WORD -- the body rule, then the gate: rc 0, the class, the word.
ub() {
  local got
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
    _mk_gs_del_body "$2"; _mk_gs_del_hit "$_MK_GS_DEL_BODY"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
  [ "$got" = "0 $2 $3" ] || { echo "unit: $1 -> '$got' (want '0 $2 $3')"; return 1; }
}
# ubk CMD -- the body rule keeps CMD whole (nothing is dropped).
ubk() {
  local got
  got="$("$MK_BASH" -c 'set -f; . "$1"; _mk_gs_del_body "$2"; [ "$_MK_GS_DEL_BODY" = "$2" ] && echo same' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
  [ "$got" = same ] || { echo "unit: a body was dropped from: $1"; return 1; }
}
# hd OPENER BODY [AFTER] -- a command: the opener line, the body, the end line
# END, then AFTER (default: a harmless delete). Built here so that no test
# holds a literal heredoc.
hd() {
  printf '%s\n%s\nEND\n%s' "$1" "$2" "${3-rm -f a.o}"
}
# A body no shell could pass: an expansion, a bare word, a path outside.
BODY='import os; s=open("a").read()
rm -rf ~/x $HOME .. /etc run('
BAD='x = 1
rm -rf ~/x'

@test "unit: a quoted heredoc body for python or node is not judged" {
  local o
  for o in "python3 - <<'END'" "python3 <<'END'" "python - <<'END'" "node - <<'END'" 'node <<"END"' "python3 - << 'END'" \
    "cd src && python3 - <<'END'" "ls; node - <<'END'" "  python3 - <<'END'  "; do
    ub1 "$(hd "$o" "$BODY")" || return 1
  done
  # The trigger word only in the body: nothing to judge.
  ub1 "$(hd "python3 - <<'END'" 'rm -rf ~' '')" || return 1
  # Two bodies, and another tag.
  ub1 "$(printf '%s\n%s\nPY_1\n%s' "python3 - <<'PY_1'" "$BODY" "$(hd "node - <<'END'" "$BODY" 'mv c.txt b.txt')")" || return 1
  # A line that only looks like the end (a blank after it, or before it) is body.
  ub1 "$(hd "python3 - <<'END'" "END $(printf '\n') END$(printf '\n')rm -rf ~/x")" || return 1
}

@test "unit: shell text after a heredoc body is judged as before" {
  ub "$(hd "python3 - <<'END'" 'x = 1' 'rm -rf ~/x')" EXPANSION '~/x' || return 1
  ub "$(hd "node - <<'END'" 'x' 'rm -rf /etc/x')" OUTSIDE /etc/x || return 1
}

@test "unit: a heredoc that is not on the list keeps its body judged" {
  local o
  for o in "python3 - <<END" "bash <<'END'" "sh -s <<'END'" "zsh <<'END'" "python3 -c x <<'END'" "python3 - a <<'END'" "python3 x.py <<'END'" \
    "sudo python3 - <<'END'" "env python3 - <<'END'" "X=1 python3 - <<'END'" "do python3 - <<'END'" "/usr/bin/python3 - <<'END'" "PYTHON3 - <<'END'" \
    "cat <<'END'" "cat <<'END' | sh" "cat - > a.txt <<'END'" "tee a.txt <<'END'" "cat > a.txt b.txt <<'END'" "cat > a.txt <<'END' ; sh a.txt" \
    "cat > notes.txt <<'END'" "cat >> src/a.md <<'END'" "cat <<'END' > src/a.md" "cat >/Users/u/p/src/x.py <<'END'" "ls; cat > a.txt <<'END'" \
    "cat > /dev/stdout <<'END'" "cat > /DEV/stdout <<'END'" "cat > //dev/stdout <<'END'" "cat > /./dev/stdout <<'END'" "cat > /proc/self/fd/1 <<'END'" \
    "cat > ../../dev/stdout <<'END'" "cat > a/../../dev/stdout <<'END'" "cat > ./a.txt <<'END'" 'cat > $f <<'"'END'" "cat >&2 <<'END'" "cat > a* <<'END'" "cat > ~/a <<'END'" \
    "python3 - <<-'END'" "python3 - <<<'END'" "python3 - <<'END' <<'B'" "python3 - <<'E-D'" 'python3 - <<\END' "python3 - <<  'END'" \
    "python3 - <<'END' && true" "python3 - <<'END' | sh" "python3 - <<'END' 2>&1" "python3 - 2>e.log <<'END'" "true & python3 - <<'END'" "true || python3 - <<'END'" \
    'echo "x"; python3 - <<'"'END'" "echo 'x'; python3 - <<'END'" 'echo \x; python3 - <<'"'END'" 'echo `x`; python3 - <<'"'END'" "# python3 - <<'END'" "true # c; python3 - <<'END'" \
    "{ true; cat > a.txt <<'END'" "(python3 - <<'END'" "f() python3 - <<'END'" "true | python3 - <<'END'" "alias python3=sh; python3 - <<'END'" "function python3; python3 - <<'END'"; do
    ubk "$(hd "$o" "$BAD")" || return 1
  done
}

@test "unit: text before the heredoc that could change how the shell reads it switches the rule off" {
  local o nl='
'
  for o in 'echo "open' "echo 'open" 'echo x \' 'true # note' 'alias python3=sh' 'python3() { sh; }' 'true | cat' 'x=`date`' 'bash <<X' "cat <<'X'${nl}X" \
    ': $[ 1 +' 'a[1 +' 'echo $((1 +' '[[ a ==' 'echo $x' 'ls ~' 'echo !x' 'ls [ab]' 'PATH=/tmp/e:/bin' 'path=/tmp/e' 'cdpath=/tmp' 'Path=x' 'export X=1' 'hash -p /bin/sh python3' 'ln -s /bin/sh python3' \
    'BASH_ENV=x true' '. ./env.sh' 'true; . env.sh' 'source env.sh' 'eval x' 'exec 3>a' 'set -k' 'setopt aliases' 'enable -n cd' 'builtin cd src' 'command -p ls' 'trap x 0' 'declare -f' 'café'; do
    ubk "$o${nl}$(hd "python3 - <<'END'" 'rm -rf ~/x')" || return 1
  done
  # A << that the shell reads as a shift, not a heredoc (review, 2026-11-18):
  # the lines after it are commands.
  ubk ": \$[ 1 +${nl}python3 <<\"E\"${nl}] ; rm -rf /Users/u/p${nl}E${nl}echo after" || return 1
  ub ": \$[ 1 +${nl}python3 <<\"E\"${nl}] ; rm -rf /Users/u/p${nl}E${nl}echo after" EXPANSION '$[' || return 1
  ubk "a[1 +${nl}python3 <<\"E\"${nl}]=5 ; rm -rf /Users/u/p${nl}E${nl}echo after" || return 1
  ub "a[1 +${nl}python3 <<\"E\"${nl}]=5 ; rm -rf /Users/u/p${nl}E${nl}echo after" OUTSIDE /Users/u/p || return 1
  # Plain text before the opener keeps the rule on.
  ub1 "ls src; mkdir -p out/a && touch out/a/x.txt >/dev/null 2>&1${nl}$(hd "python3 - <<'END'" 'rm -rf ~/x')" || return 1
  # A body that cat writes to a file is judged, whatever follows it: the
  # command can run the file without naming it as written (review, 2026-11-18).
  for o in 'sh x.sh' 'sh x.s[h]' 'sh X.SH' 'make' 'rm -f y.sh' 'true'; do
    ubk "$(hd "cat > x.sh <<'END'" 'rm -rf ~/x' "$o")" || return 1
    ubk "$(hd "cat <<'END' >> out/x.sh" 'rm -rf ~/x' "$o")" || return 1
  done
  ubk "for i in 1 2; do sh x.sh; $(hd "cat > x.sh <<'END'" 'rm -rf ~/x' 'done')" || return 1
  ubk "for i in 1; do cd /dev; $(hd "cat > stdout <<'END'" 'rm -rf ~/x' 'done | sh')" || return 1
  ub "$(hd "cat > x.sh <<'END'" 'rm -rf ~/x' 'sh x.s[h]')" EXPANSION '~/x' || return 1
  # No end line: nothing is dropped.
  ubk "python3 - <<'END'${nl}rm -rf ~/x${nl}rm -f a.o" || return 1
  ub "python3 - <<'END'${nl}rm -rf ~/x${nl}rm -f a.o" EXPANSION '~/x' || return 1
  ub "python3 - <<'END'${nl}rm -rf ~/x${nl} END${nl}rm -f a.o" EXPANSION '~/x' || return 1
  # After a body, the same conditions hold for the next one.
  ub "$(hd "python3 - <<'END'" 'x' 'echo "y"')${nl}$(hd "python3 - <<'END'" 'rm -rf ~/x')" EXPANSION '~/x' || return 1
}

@test "e2e: a python heredoc body is not judged by the delete gate; a shell's or cat's is" {
  allowed "$(hd "cd $ROOT; python3 - <<'END'" "p='README.md'; s=open(p).read()
s=s.replace('rm old', 'mv new')
open(p,'w').write(s)" 'rm -f README.md.bak')" || return 1
  denied "$(hd "cat > notes.txt <<'END'" 'rm -rf $HOME is what not to run (see ../docs)' 'mv old.txt src/old.txt')" || return 1
  denied "$(hd "cat > x.sh <<'END'" 'rm -rf ~/x' 'sh x.s[h]')" || return 1
  denied "$(hd "cat > Makefile <<'END'" 'all:; rm -rf ~/x' 'make')" || return 1
  denied "$(hd "bash <<'END'" 'rm -rf ~/x' '')" || return 1
  denied "$(hd "python3 - <<END" 'rm -rf ~/x')" || return 1
  denied "$(hd "python3 - <<'END'" 'x = 1' "rm -rf $ROOT")" || return 1
  # The other gates still read the body.
  denied "$(hd "cat > notes.txt <<'END'" 'x' 'rm -f .claude/memokit.json')" || return 1
}

# 0.8.6: a view that ends in a newline is not judged a second time as its flat
# view; the verdicts are those of the same command without the newline.
@test "e2e: a newline at the end, and a backslash-newline, change no verdict" {
  local c nl='
'
  for c in "rm -rf dist" "rm -f src/a.o \\${nl}  src/b.o" "ls src \\${nl}  tests" "mv src/a.ts \\${nl}src/b.ts"; do
    allowed "$c" || return 1
    allowed "$c$nl" || return 1
  done
  for c in "rm -rf $ROOT" "rm -rf \\${nl}$ROOT" "mv -t /tmp/x \\${nl}\$PWD" "rm -rf dist \\${nl}.claude" "rm -rf src/../.." "rm \\${nl}-rf ~/x" "r\\${nl}m -rf $ROOT"; do
    denied "$c" || return 1
    denied "$c$nl" || return 1
    denied "$c$nl$nl" || return 1
  done
}

@test "0.8.7 A1: GNU-prefixed names are trigger words" {
  u 'grm -rf /Users/u/p' OUTSIDE /Users/u/p
  u 'gmv /Users/u/p /tmp/x' OUTSIDE /Users/u/p
  u '/opt/homebrew/bin/grmdir /Users/u' OUTSIDE /opt/homebrew/bin/grmdir
  u 'gunlink /etc/x' OUTSIDE /etc/x
  u 'gshred /etc/x' OUTSIDE /etc/x
  u 'gfind . -delete' BARE .
  u 'GFIND /Users/u -delete' OUTSIDE /Users/u
  u 'g"r"m -rf /Users/u/p' OUTSIDE /Users/u/p
  u1 'grm -rf dist'; u1 'gfind src -name x -delete'
  u1 'grep -r mv src'    # grep is not g+rep of a trigger
}

@test "0.8.7 A6: /private/var/folders is a temp tree; a shallow /var/folders word is outside" {
  u1 'rm -rf /private/var/folders/zz/abc/T/x/y'
  u1 'rm -rf /var/folders/zz/abc/T/x'
  u 'rm -rf /var/folders/zz' OUTSIDE /var/folders/zz
  u 'rm -rf /var/folders/zz/abc/T' OUTSIDE /var/folders/zz/abc/T
  u 'rm -rf /private/var/folders/zz/abc' OUTSIDE /private/var/folders/zz/abc
  u 'rm -rf /private/var/folders/zz/abc/T/claude-501/x' OUTSIDE /private/var/folders/zz/abc/T/claude-501/x
  u 'rm -rf /private/var/folders/zz/abc/T/q/r' OUTSIDE /private/var/folders/zz/abc/T/q/r /private/var/folders/zz/abc/T/p
  u 'rm -rf /private/var/folders/zz/abc/T/Claude-501' OUTSIDE /private/var/folders/zz/abc/T/Claude-501
}

@test "0.8.7 R5: the status words are harmless, anything glued to them is not" {
  u1 'rm -f src/a.o; echo $?'; u1 'rm -f src/a.o; echo rc=$?'; u1 'rm -f a; echo $# $?'
  u 'rm -rf /$?/..' EXPANSION '/$?/..'
  u 'rm -rf $?x' EXPANSION '$?x'
  u 'rm -rf ${PIPESTATUS[i]}' EXPANSION '${PIPESTATUS[i]}'
  u 'rm -rf ${PIPESTATUS[0]}/..' EXPANSION '${PIPESTATUS[0]}/..'
  u 'rm -rf $@' EXPANSION '$@'; u 'rm -rf $*' EXPANSION '$*'; u 'rm -rf $1' EXPANSION '$1'
  u 'rm -f a; echo $$' EXPANSION '$$'; u 'rm -f a; echo $!' EXPANSION '$!'
  u 'rm -rf \$$(cat f)' EXPANSION '$$'
  u 'rm -rf "$"$(cat f)' EXPANSION '$$'
  u 'rm -rf $$(Pa/a)' EXPANSION '$$'
  u 'cd $!; rm -rf x' EXPANSION '$!'
  u 'rm -rf $?(x)' BARE '$?('
  u 'rm -rf \$?(cat f)' BARE '$?('
  u 'rm -rf "$"#(cat f)' BARE '$#('
  # Fix round 2 (10b): a cd operand must be one plain word, so a status word
  # after cd is denied too.
  u 'cd $?; rm -rf x' PIPE cd
  u 'cd $#; rm -rf x' PIPE cd
}

@test "0.8.7 R4: a colon word is outside only with a remote tool, a pathspec or a drive" {
  u1 'git show HEAD:src/a.ts > src/a.old; rm src/a.bak'
  u1 'npm run test:unit; rm -rf dist'; u1 'lsof -ti tcp:3911; rm -f run.pid'
  u 'rsync -a --delete src/ host:/srv/x' OUTSIDE host:/srv/x
  u 'RSYNC -a src/ host:x' OUTSIDE host:x
  u 'scp a host:b; rm a' OUTSIDE host:b
  u 'ssh host:x; rm a' OUTSIDE host:x
  u 'r"s"ync -a src/ host:x' OUTSIDE host:x
  u 'git rm -rf :/' OUTSIDE :/
  u 'git rm -rf :/.claude' OUTSIDE :/.claude
  u 'git rm -rf :(top).claude' BARE ':('
  u 'rm -rf C:/x' OUTSIDE C:/x
  u 'rm -rf a:../..' OUTSIDE a:../..
  u1 'rm -f a; :'
  # This was C1's line before 0.8.7: without a remote tool it is a local file.
  u1 'rm -rf host:dir'
  u 'rm -rf host:../..' OUTSIDE 'host:../..'
}

@test "0.8.7 R4 fix 1: every piece of a colon word is judged; a URL is outside; more remote names" {
  u1 'docker run --rm img:1.2 true; rm -f a'; u1 'git rm -r HEAD:'
  u 'docker run --rm -v ..:/w IMG rm -rf w/p' OUTSIDE '..:/w'
  u 'docker run --rm -v .:/w IMG rm -rf w/.claude' BARE '.:/w'
  u 'docker run --rm -v ./:/w IMG rm -rf w/x' BARE './:/w'
  u 'docker run --rm --volume=.:/w IMG rm -rf w/x' BARE '.:/w'
  u 'docker run --rm -v src/..:/w IMG rm -rf w/x' OUTSIDE 'src/..:/w'
  u 'docker run -v ./data:/data IMG rm -rf x' OUTSIDE './data:/data'
  u 'CDPATH=.claude:x; cd worktrees; rm -rf lane1' BARE '.claude:x'
  u 'CDPATH=x:..; cd other; rm -rf src' OUTSIDE 'x:..'
  u 'rm -rf x:..' OUTSIDE 'x:..'
  u 'rm -rf .claude:x' BARE '.claude:x'
  u 'rm -rf a:.claude' OUTSIDE 'a:.claude'
  u 'rm -rf localhost:/Users/u' OUTSIDE 'localhost:/Users/u'
  u 'curl -T x file:///Users/u/p/.claude/settings.json; rm x' OUTSIDE 'file:///Users/u/p/.claude/settings.json'
  u 'rm -rf x:/etc' OUTSIDE 'x:/etc'
  u 'aws s3 rm s3://bucket/x --recursive' OUTSIDE 's3://bucket/x'
  u 'rm -f a; curl http://127.0.0.1:5199/x' OUTSIDE 'http://127.0.0.1:5199/x'
  u 'gsutil rm gs://b/o' OUTSIDE 'gs://b/o'
  u 'rclone move src remote:dst; rm a' OUTSIDE 'remote:dst'
  u 'rcp a host:b; rm a' OUTSIDE 'host:b'
  u 'rm -rf C:/x' OUTSIDE 'C:/x'
  u 'rm -rf C:x' OUTSIDE 'C:x'
  u 'rm -rf C:\\Users\\u\\p' OUTSIDE 'C:Usersup'
  u 'sftp host:x; rm a' OUTSIDE 'host:x'
  u 'gscp a host:b; rm a' OUTSIDE 'host:b'
  u 'grsync -a src/ host:x' OUTSIDE 'host:x'
  u "\$'r'sync -a src/ host:x" EXPANSION '$rsync'
}

@test "0.8.7 R4 fix 2: the dollar-quote pass sets remote; the temp-tree pass judges the pieces of a colon word" {
  u 'echo host:x; $'"'"'r'"'"'sync a b' OUTSIDE 'host:x'
  u 'cd /tmp/x; CDPATH=claude-501; cd y; rm -rf z' OUTSIDE claude-501
  u 'cd /tmp/x; CDPATH=/tmp/a:claude-501; cd y; rm -rf z' OUTSIDE '/tmp/a:claude-501'
  u 'cd /tmp/x; CDPATH=claude-501:/tmp/a; cd y; rm -rf z' OUTSIDE 'claude-501:/tmp/a'
  u1 'cd /tmp/x; rm -rf /tmp/y/z'
}

@test "0.8.7: a word that begins with = is an expansion in zsh" {
  u 'rm -rf =ls' EXPANSION '=ls'
  u 'rm -rf x; mv =claude /tmp/y' EXPANSION '=claude'
  u 'rm -rf a =b' EXPANSION '=b'
  u 'rm -f a;=ls' EXPANSION '=ls'
  u 'rm -f a | =cat' EXPANSION '=cat'
  u 'rm -rf $(=ls)' EXPANSION '$'
  u 'rm -rf =/bin/ls' EXPANSION '=/bin/ls'
  u '=rm -rf /Users/u/p' EXPANSION '=rm'
  u1 'rm -f a; X=1 make'; u1 'rm -f a; git log --format=%H'; u1 'rm -f a; test x == y'
  u1 'rm -f a; x=; echo ok'; u1 'rm -f a; [ a = b ]'; u1 'rm -f dist/a.js; npm run build --mode=prod'
  denied "rm -rf =ls"
  allowed "rm -f dist/a.js; npm run build --mode=prod"
}

@test "0.8.7: a word-start = after a quote, an empty quote pair or a redirection is an expansion" {
  u 'rm -rf ="ls"' EXPANSION '=ls'
  u "rm -rf ='ls'" EXPANSION '=ls'
  u 'rm -rf =\ls' EXPANSION '=ls'
  u 'rm -rf =\ ls' EXPANSION '='
  u "rm -rf ''=ls" EXPANSION '=ls'
  u 'rm -rf ""=ls' EXPANSION '=ls'
  u "rm -rf ''\"\"''=ls" EXPANSION '=ls'
  u 'rm -f a; x>=ls' EXPANSION '=ls'
  u 'rm -f a; x>>=ls' EXPANSION '=ls'
  u 'rm -f a; x&>=ls' EXPANSION '=ls'
  u 'rm -f a; x<>=ls' EXPANSION '=ls'
  u 'rm -f a; x 1>=ls' EXPANSION '=ls'
  u 'rm -f a; x 2>=ls' EXPANSION '=ls'
  u 'rm -f a; cat <=ls' EXPANSION '=ls'
  u 'rm -rf =@x' EXPANSION '=@x'
  u 'rm -rf =%x' EXPANSION '=%x'
  u 'rm -f a; \\ =ls' EXPANSION '=ls'
  u 'rm -rf =(echo x)' BARE '=('
  u 'rm -rf =<(echo x)' EXPANSION '='
  u "rm -f a; awk 'BEGIN{ if (1 >= 2) print }'" EXPANSION 'BEGIN{'
  u1 'rm -f a; echo ===='; u1 'rm -f a; echo "=== done ==="'; u1 "rm -f a; echo '=ls'"
  u1 'rm -f a; a==b'; u1 'rm -f a; make VAR=1'; u1 'rm -f a; [ 1 -ge 2 ] && echo x'
  u1 'rm -f a; test x == y'; u1 'rm -f a; [ a = b ]'
  # 0.8.7 Task 10c: an escaped = that starts a command word is denied by the
  # literal command word rule (quotes and backslashes dropped, fail closed).
  u 'rm -f a; \=ls' NAME '=ls'; u "rm -f a; \\'\\'=ls" NAME '=ls'
  denied 'rm -rf ""=ls'
}

@test "0.8.7: a word-start = after a zsh clobber or disown operator is an expansion" {
  u 'rm -f a >!=claude' EXPANSION '=claude'
  u 'rm -f a >>!=ls' EXPANSION '=ls'
  u 'rm -f a 2>!=ls' EXPANSION '=ls'
  u 'rm -f a 2>>!=ls' EXPANSION '=ls'
  u 'rm -f a &>!=ls' EXPANSION '=ls'
  u 'rm -f a &>>!=ls' EXPANSION '=ls'
  u 'rm -f a >&!=ls' EXPANSION '=ls'
  u 'rm -f a >>&!=ls' EXPANSION '=ls'
  u 'rm -rf x &!=ls' EXPANSION '=ls'
  u 'rm -f a >=claude' EXPANSION '=claude'
  u1 'rm -f a; x!=y'; u1 'rm -f a; !=ls'; u1 'rm -f a; x!=ls'; u1 'rm -f a; echo hi!'
  u1 'rm -f a; a != b'; u1 'rm -f a; [ a != b ]'
  denied 'rm -f a >!=claude'
}

@test "0.8.7: a zsh clobber redirection names its target in a delete or move command" {
  u 'rm -f a >!/bin/ls' OUTSIDE '/bin/ls'
  u 'rm -f a >>!/etc/hosts' OUTSIDE '/etc/hosts'
  u 'mv a b &>!/etc/x' OUTSIDE '/etc/x'
  u 'rm -f a &>>!/etc/x' OUTSIDE '/etc/x'
  u 'rm -f a 2>!/etc/x' OUTSIDE '/etc/x'
  u 'rm -f a 2>>!/etc/x' OUTSIDE '/etc/x'
  u 'rm -f a >&!/etc/x' OUTSIDE '/etc/x'
  u 'rm -f a >>&!/etc/x' OUTSIDE '/etc/x'
  u "rm -f a >!''/bin/ls" OUTSIDE '/bin/ls'
  u 'rm -f a >!.claude/x' BARE '.claude/x'
  u 'rm -f a &!/bin/rm -rf x' OUTSIDE '/bin/rm'
  u 'true &!rm -rf /etc' OUTSIDE '/etc'
  u 'true &!find /etc -delete' OUTSIDE '/etc'
  u 'rm -f a &!(cd src)' BARE '&!('
  u 'rm -f a; [ "$x" != y ]' EXPANSION '$x'
  u1 'rm -f a >!build/out.log'; u1 'rm -f a >>!build/out.log'; u1 'rm -f a 2>!/dev/null'
  u1 'rm -f a > !x'; u1 'rm -f a >"!"/bin/ls'; u1 'rm -f a >\!/bin/ls'; u1 "rm -f a >''!/bin/ls"
  u1 'rm -f a; x!=y'; u1 'rm -f a; echo hi!'; u1 'rm -f a; a != b'; u1 'rm -f a; [ a != b ]'
  denied 'rm -f a >!/bin/ls'
  allowed 'rm -f dist/a.js >!build/out.log'
}

@test "0.8.7: a project root with a GitHub path component keeps its letter case" {
  local g
  g="$(mktemp -d "${MK_FIXTMP}/gh.XXXXXX")"; mkdir -p "$g/GitHub"
  rm -rf "$PROJ"
  MK_FIXTMP="$g/GitHub" mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","guardedDirs":["src","tests"]}'
  ROOT="$PROJ"
  case "$ROOT" in */GitHub/*) ;; *) echo "fixture root lacks GitHub: $ROOT"; return 1 ;; esac
  allowed "rm -rf $ROOT/src/x" || return 1
  allowed "cd $ROOT && rm -rf dist" || return 1
  denied "rm -rf $ROOT" || return 1
  denied "RM -rf /etc/x" || return 1
  u1 'rm -rf /Users/u/Documents/GitHub/p/src/x' /Users/u/Documents/GitHub/p
  u 'RM -rf /Users/u/Documents/GitHub/q' OUTSIDE /Users/u/Documents/GitHub/q /Users/u/Documents/GitHub/p
}

# 0.8.7 Task 10b: zsh `cd OLD NEW` replaces OLD by NEW inside $PWD, `cd +N`
# picks a stack entry, and a cd with no operand goes home: none of them names
# the directory it lands in.
@test "0.8.7: a zsh two-operand cd, a stack cd and a cd with no operand hide the directory" {
  local nl='
'
  u 'cd src && cd src tests && mv a b' PIPE cd || return 1
  u 'pushd a b && rm -f x' PIPE pushd || return 1
  u 'cd -q a b; rm -f x' PIPE cd || return 1
  u 'chdir a b; rm -f x' PIPE chdir || return 1
  u 'cd -- src tests; rm -f x' PIPE cd || return 1
  u 'cd src -P; rm -f x' PIPE cd || return 1
  u 'rm -f x; builtin cd src tests' PIPE cd || return 1
  u 'rm -f x; (cd src tests)' PIPE cd || return 1
  u 'cd +1; rm -f x' PIPE cd || return 1
  u 'pushd +1 && rm -f x' PIPE pushd || return 1
  u 'popd +0; rm -f x' PIPE popd || return 1
  u 'cd -1; rm -f x' PIPE cd || return 1
  u 'pushd -2 && rm -f x' PIPE pushd || return 1
  u 'chdir; rm -f x' PIPE chdir || return 1
  u 'chdir - && rm -f x' PIPE chdir || return 1
  # Any redirection in a cd command fails closed: the gate does not re-parse
  # them (a zsh fd number is one digit, so cd src 12>f is cd src 12; a target
  # word can be followed by more operands: cd src >f tests; cd 2>/dev/null
  # has no operand and goes home).
  u 'cd src "2">/dev/null && mv a b' PIPE cd || return 1
  u 'cd src \2>/dev/null && mv a b' PIPE cd || return 1
  u 'cd 2>/dev/null && rm -rf x' PIPE cd || return 1
  u 'cd 2>&1 && rm -rf x' PIPE cd || return 1
  u 'cd src 12>f && mv a b' PIPE cd || return 1
  u 'cd src >f tests && mv a b' PIPE cd || return 1
  u 'cd src 2>f tests && mv a b' PIPE cd || return 1
  u 'cd src <f && rm -f a' PIPE cd || return 1
  u 'cd src &>f && rm -f a' PIPE cd || return 1
  u 'cd src >|f && rm -f a' PIPE cd || return 1
  u 'cd src 2>/dev/null && rm -f a' PIPE cd || return 1
  u 'cd src >/dev/null 2>&1 && rm -f a' PIPE cd || return 1
  u 'pushd src >/dev/null && rm -f a' PIPE pushd || return 1
  # A backslash-newline joins the lines; a comment is no operand.
  u "cd src \\${nl}tests && mv a b" PIPE cd || return 1
  u "cd # go home${nl}rm -rf x" PIPE cd || return 1
  # Strict cd (fix round 2): a cd passes only as the bare word, one plain
  # word, then ; && || ) a newline or the end. Any other spelling is denied,
  # whatever the shell would make of it (an empty quoted second operand
  # replaces the text in $PWD by nothing).
  u "cd src ''&& mv a b" PIPE cd || return 1
  u "cd src ''; mv a b" PIPE cd || return 1
  u 'cd src ""; mv a b' PIPE cd || return 1
  u 'cd src = && mv a b' PIPE cd || return 1
  u "cd src ';' && mv a b" PIPE cd || return 1
  u "cd src ' #' && mv a b" PIPE cd || return 1
  u 'cd "src" && mv a b' PIPE cd || return 1
  u "cd 'src' && mv a b" PIPE cd || return 1
  u 'cd src\ x && mv a b' PIPE cd || return 1
  u '\cd src && mv a b' PIPE cd || return 1
  u 'c""d src && mv a b' PIPE cd || return 1
  u 'cd ~ && mv a b' EXPANSION '~' || return 1
  u 'cd ~/x && mv a b' EXPANSION '~/x' || return 1
  u "cd \$'src' && mv a b" EXPANSION '$src' || return 1
  u 'cd {a,b} && mv a b' EXPANSION '{a,b}' || return 1
  u 'cd s* && mv a b' PIPE cd || return 1
  u 'cd src & mv a b' PIPE cd || return 1
  u 'cd src | mv a b' PIPE cd || return 1
  u 'cd src > f; mv a b' PIPE cd || return 1
  u 'if true; then cd src; fi; mv a b' PIPE cd || return 1
  u 'mv a b; echo cd src' PIPE cd || return 1
  u 'CD src && mv a b' PIPE CD || return 1
  u "cd src # enter src${nl}rm -f a" PIPE cd || return 1
  u "cd src \\${nl}&& rm -f a" PIPE cd || return 1
  u "cd src\\\\${nl}rm -f a" PIPE cd || return 1
  # The strict form after a line that a backslash continues is no line start.
  u "echo x \\${nl}cd src; rm -f a" PIPE cd || return 1
  u1 'cd src && rm -f a' || return 1
  u1 'cd src; rm -f a' || return 1
  u1 "cd src${nl}rm -f a" || return 1
  u1 '(cd src && rm -f a)' || return 1
  u1 'cd src/sub-dir_2.x && rm -f a' || return 1
  u1 'cd src ; cd tests || rm -f a' || return 1
  u1 'cd src; cd tests && rm -f a 2>/dev/null' || return 1
  u1 'cd src && rm -f a >/dev/null' || return 1
  u1 'rm -f a 2>/dev/null; echo done' || return 1
  u1 'rm -f a 2>/dev/null' || return 1
  u 'rm -f a; x 2>=ls' EXPANSION '=ls' || return 1
  dn_new "cd $TT_SP && cd ${TT_SP#/} Users && mv a b" "hides what is touched" cd || return 1
  dn_new 'cd src && cd src tests && mv a b' "hides what is touched" cd || return 1
  # zsh replaces REL in $PWD: the real directory is $TROOT/12 or $TROOT/Users.
  local rel="${TT_SP#"$TROOT"/}"
  dn_new "cd $TT_SP && cd $rel 12>f && mv a b" "hides what is touched" cd || return 1
  dn_new "cd $TT_SP && cd $rel >f 12 && mv a b" "hides what is touched" cd || return 1
  dn_new "cd $TT_SP && cd $rel 2>f Users && mv a b" "hides what is touched" cd || return 1
  dn_new 'cd src 2>/dev/null && rm -f a' "hides what is touched" cd || return 1
  # zsh replaces the root text in $PWD by the empty quoted operand: /.
  dn_new "cd ${ROOT#/} ''&& mv a b" "hides what is touched" cd || return 1
  dn_new "cd ${ROOT#/} ''; mv a b" "hides what is touched" cd || return 1
  dn_new "cd ${ROOT#/} \"\"; mv a b" "hides what is touched" cd || return 1
  allowed 'cd src && rm -f a' || return 1
  allowed "cd $TT_SP && rm -rf coder-s1" || return 1
}

# 0.8.7 Task 10b: with cdable_vars (zsh CDABLE_VARS, bash shopt) `cd NAME`
# goes to $NAME when NAME is no directory.
@test "0.8.7: cdable_vars in any spelling hides the directory of a cd" {
  u 'setopt cdablevars; cd HOME && mv a b' PIPE cdablevars || return 1
  u 'setopt CDABLE_VARS; cd HOME && mv a b' PIPE CDABLE_VARS || return 1
  u 'setopt cdable_vars; cd HOME && mv a b' PIPE cdable_vars || return 1
  u 'setopt cD_aBlEvArS; cd HOME && mv a b' PIPE cD_aBlEvArS || return 1
  u 'setopt c_d_a_b_l_e_v_a_r_s; cd HOME && mv a b' PIPE c_d_a_b_l_e_v_a_r_s || return 1
  u "setopt 'cdable_vars'; cd HOME && mv a b" PIPE cdable_vars || return 1
  u 'unsetopt nocdablevars; cd HOME && mv a b' PIPE nocdablevars || return 1
  u 'setopt no_cdable_vars; rm -f a' PIPE no_cdable_vars || return 1
  u 'set -o cdablevars; cd HOME && mv a b' PIPE cdablevars || return 1
  u 'set +o nocdablevars; cd HOME && mv a b' PIPE nocdablevars || return 1
  u 'zsh -o cdablevars -c "cd HOME && mv a b"' PIPE cdablevars || return 1
  u 'zsh --cdable-vars -c "cd HOME && mv a b"' PIPE --cdable-vars || return 1
  u 'setopt -T; cd HOME && mv a b' PIPE -T || return 1
  u 'set -T; cd HOME && mv a b' PIPE -T || return 1
  u 'set -fT; cd HOME && mv a b' PIPE -fT || return 1
  u 'unsetopt -T; rm -f a' PIPE -T || return 1
  u 'setopt +T; rm -f a' PIPE +T || return 1
  u 'emulate zsh -T; cd HOME && mv a b' PIPE -T || return 1
  u 'zsh -fT -c "cd HOME && mv a b"' PIPE -fT || return 1
  u 'shopt -s cdable_vars; cd HOME && mv a b' PIPE cdable_vars || return 1
  u 'bash -O cdable_vars -c "cd HOME && mv a b"' PIPE cdable_vars || return 1
  u 'BASHOPTS=cdable_vars bash -c "cd HOME && mv a b"' PIPE cdable_vars || return 1
  u 'options[cdablevars]=on; cd HOME && mv a b' BARE 'options[cdablevars]' || return 1
  # A redirection in a set-family command fails closed (it would hide the
  # option word after its target from the T scan).
  u 'setopt >f -T; cd HOME && mv a b' PIPE setopt || return 1
  u 'set <f -T; cd HOME && mv a b' PIPE set || return 1
  u 'setopt 2>f nullglob; rm -f a' PIPE setopt || return 1
  # Fix round 2: the option builtins setopt unsetopt shopt emulate are denied
  # wherever they stand (setopt -m takes a pattern, a glob option name
  # expands to a file name first); in the simple command of set zsh bash sh
  # a glob word is denied. The first suspicious word is named.
  u 'setopt nullglob; rm -f a' PIPE setopt || return 1
  u 'setopt nullglob; rm -f a >log' PIPE setopt || return 1
  u 'emulate zsh; rm -f a' PIPE emulate || return 1
  u 'shopt -s nullglob; rm -f a' PIPE shopt || return 1
  u 'unsetopt nullglob; rm -f a' PIPE unsetopt || return 1
  u "rm -f a; builtin setopt" PIPE setopt || return 1
  u "setopt -m 'cd*'; cd HOME && mv a b" PIPE 'cd*' || return 1
  u "builtin setopt -m 'cd?ble*'
cd HOME
mv a b" PIPE 'cd?ble*' || return 1
  u 'setopt cdabl?vars; cd HOME && mv a b' PIPE 'cdabl?vars' || return 1
  u 'shopt -s cdable?vars; cd HOME && mv a b' PIPE shopt || return 1
  u 'set -o cdabl?vars; cd HOME && mv a b' PIPE 'cdabl?vars' || return 1
  u 'set -o cdabl[e]vars; cd HOME && mv a b' BARE 'cdabl[e]vars' || return 1
  u 'bash -O cdable?vars -c "cd HOME && mv a b"' PIPE 'cdable?vars' || return 1
  u 'sh -c "mv a b*"' PIPE 'b*' || return 1
  u1 'set -e; rm -f a 2>/dev/null' || return 1
  u1 'rm -f a; echo cdable' || return 1
  u1 'ls -T src; rm -f a' || return 1
  u1 'tar -T list -cf x.tar; rm -f a' || return 1
  u1 'rm -f a; git log -T' || return 1
  u1 'set -e; rm -f a' || return 1
  u1 'set -euo pipefail; rm -f a' || return 1
  u1 'rm -f a; set -t' || return 1
  dn_new 'setopt cdablevars; cd HOME && mv a b' "hides what is touched" cdablevars || return 1
  dn_new 'shopt -s cdable_vars; cd HOME && mv a b' "hides what is touched" cdable_vars || return 1
  dn_new 'setopt >f -T; cd HOME && mv a b' "hides what is touched" setopt || return 1
  dn_new 'setopt 2>f -T; cd HOME && mv a b' "hides what is touched" setopt || return 1
  dn_new 'set <f -T; cd HOME && mv a b' "hides what is touched" set || return 1
  dn_new "setopt -m 'cdable*'; cd HOME && mv a b" "hides what is touched" 'cdable*' || return 1
  dn_new 'setopt cdabl?vars; cd HOME && mv a b' "hides what is touched" 'cdabl?vars' || return 1
  dn_new 'shopt -s cdable?vars; cd HOME && mv a b' "hides what is touched" shopt || return 1
}

# 0.8.7 Task 10b fix round 2: find reads no start directory as "."; a
# redirection in its simple command fails closed (the gate would take an fd
# number for the start directory: find 2>/dev/null -delete).
@test "0.8.7: a find with a redirection is too broad in a delete command" {
  u 'find 2>/dev/null -delete' BARE find || return 1
  u 'find 2>/dev/null -name x -delete' BARE find || return 1
  u 'find src 2>/dev/null -name x -delete' BARE find || return 1
  u 'find src -name x -delete >log' BARE find || return 1
  u1 'find src -name x -delete' || return 1
  u1 'find src -name x -delete; echo done >log' || return 1
  dn_new 'find 2>/dev/null -delete' "is too broad" find || return 1
  allowed 'find src -name x -delete' || return 1
}

# 0.8.7 Task 10c: a command word that is not literal text (a variable, a
# substitution, a glob, a brace, a glued parenthesis, a leading ~ or =) is
# denied in every subagent command, with or without a trigger: the gate
# cannot know what it runs. Fix round 3: the words and command positions are
# read with zsh's own lexer (quotes, substitutions, heredoc bodies and shell
# strings as the shell reads them); the awk scan is the fallback.
@test "0.8.7 Task 10c: a command word must be literal" {
  need_zsh
  local nl='
' c
  # The routes that skipped the gate: the name is built at run time.
  u 'x=r; ${x}m -rf ../y' NAME '${x}m' || return 1
  u 'x=r; $x"m" -rf ../y' NAME '$xm' || return 1
  u '$(echo r)m -rf ../y' NAME '$(echo r)m' || return 1
  u '`echo r`m -rf ../y' NAME '`echo r`m' || return 1
  u '/bin/r? -rf ../x' NAME '/bin/r?' || return 1
  # (zsh reads {r,}m in command position as a group: { and r,}m.)
  u '{r,}m -rf ../x' NAME 'r,}m' || return 1
  u '/bin/r{m,=} ../x' NAME '/bin/r{m,=}' || return 1
  u '/bin/(r|q)m ../x' NAME '/bin/(r|q)m' || return 1
  u 'x=; /bin/r${x}? ../x' NAME '/bin/r${x}?' || return 1
  u 'c?; rm -f a' NAME 'c?' || return 1
  u 'seto?t -T; cd HOME && mv a b' NAME 'seto?t' || return 1
  # Non-literal words, quoted ones too.
  u 'X=r; $X"m" a' NAME '$Xm' || return 1
  u '"$X" a' NAME '$X' || return 1
  u '$X/run.sh' NAME '$X/run.sh' || return 1
  u '${X}' NAME '${X}' || return 1
  u '~/bin/x a' NAME '~/bin/x' || return 1
  u '~-/x a' NAME '~-/x' || return 1
  u '=ls a' NAME '=ls' || return 1
  u 'echo $(r? a)' NAME 'r?' || return 1
  u 'echo `$X`' NAME '$X' || return 1
  u '/bin/l{s,=} x' NAME '/bin/l{s,=}' || return 1
  u '/bin/(l|q)s' NAME '/bin/(l|q)s' || return 1
  u '/bin/l${x}? x' NAME '/bin/l${x}?' || return 1
  u 'c?; echo' NAME 'c?' || return 1
  u 'seto?t -T' NAME 'seto?t' || return 1
  # zsh EXTENDED_GLOB (the user shell may set it): # ^ ~ inside a name; a
  # zsh numeric glob.
  u '/bin/r#m -rf ../x' NAME '/bin/r#m' || return 1
  u '/bin/rm~x ../x' NAME '/bin/rm~x' || return 1
  u '/bin/^x a' NAME '/bin/^x' || return 1
  u '/bin/x<1-9> a' NAME '/bin/x<1-9>' || return 1
  # An alias, function or command table entry, or an alias, is a command:
  # its value is judged as a command list.
  u 'aliases[r]=$X; r a' NAME '$X' || return 1
  u 'BASH_CMDS[r]=$X; r a' NAME '$X' || return 1
  u "functions[f]='{r,}m x'; f" NAME 'r,}m' || return 1
  u "alias r='\$X'; r a" NAME '$X' || return 1
  # Command positions: separators, redirections, assignments, keywords,
  # precommands and wrappers (every later word); code inside a word, a
  # shell string, an eval, a trap, a heredoc a shell reads.
  for c in '>f $X a' '2>&1 $X a' 'A=1 B=2 $X a' 'if $X; then :; fi' '! $X' 'time $X' '{ $X; }' '(cd src && $X)' \
    'env -i $X' 'timeout 5 $X' 'nice -n 5 $X' 'xargs $X < f' 'xargs -I{} $X {}' 'find . -exec $X {} +' 'sh -c "$X"' \
    "bash -c '\$X a'" 'eval "$X"' 'echo ok | $X' 'a && $X' 'a || $X' 'if [[ -n x ]] $X a' \
    'ENV $X' '/usr/bin/env $X' 'gtimeout 5 $X' 'noglob $X' "trap '\$X' EXIT" \
    'X="a b" $X c' 'A="x;y z" $X a' "A=\$'x\\' y z' \$X a" 'A=${x:-a b} $X a' 'A=$(x)y $X a' 'A=$(x)"a;b c" $X' \
    '>"a b" $X' "A=\"x${nl}y z\" \$X a" 'A=1 \'"${nl}"'$X a' \
    'if (true) $X' 'for i (1) $X' 'select x (a) $X' 'foreach x (a) $X' 'case a in (a) $X;; esac' \
    'echo "f(x"; case y in a) $X;; esac' '(cd src && ls) $X' \
    'Y="$(echo "a b")" $X' 'Y="$(echo ")")" $X' 'Y="$(case a in a) echo;; esac)" $X' \
    'Y="${x:-$(a b)}" $X' 'A="$(echo "a b")"x $X' \
    'A="x\" y z" $X a' 'A=${x:-\} y z} $X a' 'A=${x:-"} y z"} $X a' "A=1 #\"${nl}\$X a" \
    'if ((1)) $X' 'for ((i=0;i<1;i++)) $X' 'exec 3>f $X' '>f env $X' 'trap "$X" EXIT' 'echo hi |& $X' 'coproc $X' \
    'x=(a b) $X' "bash <<'EOF'${nl}\$X a${nl}EOF" "xargs -I{} sh -c '\$X {}'" "find . -exec sh -c '\$X' \\;" \
    "{ cat <<'EOF'; } | bash${nl}\$X a${nl}EOF" "cat <<'EOF' | sh${nl}\$X${nl}EOF" \
    "f() { bash; }; f <<'EOF'${nl}\$X${nl}EOF" 'bash <<< "$X"' 'source /dev/stdin <<< "$X a"' \
    "eval -- '\$X'" "watch -n 1 'echo a' '; \$X'" 'echo "$(if a; then b; fi; $X)"' 'echo $(case x in a) b;; esac; $X)' \
    "bash -c \"bash -c '\\\$X'\"" 'sudo -u root sh -c "$X"'; do
    u "$c" NAME '$X' || return 1
  done
  u 'X="$(r? a)"' NAME 'r?' || return 1
  u 'x=$(echo r)m; $x a' NAME '$x' || return 1
  u 'cat <(r? a)' NAME 'r?' || return 1
  u 'cat >(r? a)' NAME 'r?' || return 1
  u 'echo "$(r? a)"' NAME 'r?' || return 1
  u "cat <<EOF${nl}\$(r? a)${nl}EOF" NAME 'r?' || return 1
  u 'echo "`r? a`"' NAME 'r?' || return 1
  u 'echo `echo \`r? a\``' NAME 'r?' || return 1
  u 'echo $((echo hi) ) $(( $(r? a) ))' NAME 'r?' || return 1
  u 'x="$(cat <<EOF'"${nl}a${nl}EOF${nl}"')"; $X' NAME '$X' || return 1
  # An expansion that runs code held in a value.
  u 'echo ${(e)X}' NAME '${(e)X}' || return 1
  u 'echo $~X' NAME '$~X' || return 1
  # Literal command words pass.
  for c in 'echo $HOME' 'ls src/*.ts' 'cat *.md' 'echo ${arr[0]} ${#arr[@]}' "grep -E '^[0-9]+\$' f" 'cp a.{ts,js} dist/' \
    'mkdir -p src/{a,b}' 'npm test -- --grep "a*b"' 'X=1 npm test' "git log --format='%H %s'" '[ -f a ] && echo y' \
    '[[ $a == b* ]] && echo y' "find src -name '*.o' -print" 'xargs -I{} cp {} dist/ < f' 'find . -exec grep -l x {} +' \
    'rm -f src/*.o' 'for f in *.ts; do wc -l "$f"; done' 'X=$(pwd); echo $X' 'cd "$(git rev-parse --show-toplevel)" && ls' \
    'echo `git rev-parse HEAD`' 'git commit -m "fix(x): y"' 'echo "a b" $X' 'X="a b"; echo $X' \
    'MSG="a b"; git commit -m "$MSG"' 'A="x" "y" $X' '>"a b" c $X' 'A="a b"c d $X' 'cd "a b" && ls *.ts' \
    'git log HEAD~1..HEAD^' 'ls # a(b)' 'echo x > $OUT/a.json' 'echo x > ~/n.md' \
    'cat <<$T' '2>"$LOG" make' 'echo $(date) $X' 'cp "$(git rev-parse --show-toplevel)/a" $DEST' \
    'diff <(ls a) <(ls b) $X' 'echo $(echo $(echo a)) $X' 'echo $((1 + 2)) $(ls (x))' \
    'ROOT="$(git rev-parse --show-toplevel)"; cd "$ROOT" && ls' 'ROOT="$(pwd)"; echo $ROOT' 'X="$(a)"; ls *.ts' \
    'grep -n "A\|B" src/*.ts | head -3' 'grep -rn "a\|b" --include=*.cs src' "git grep -n \"A\\|B\" -- 'tests/*'" \
    'python3 -c "import os; print(os.getcwd())"' 'echo "a; $X"' 'echo "fix(x): y"' 'echo `date`' 'X=`pwd`' \
    "cat > notes.md <<'EOF'${nl}* item${nl}fix(x): y${nl}\$ cmd${nl}EOF" 'case $x in a) echo;; esac' \
    "bash -c 'for f in *.ts; do wc -l \"\$f\"; done'" 'echo $(a; b) $X' 'Y="$(echo ")" $X' \
    "functions[f]='x {r,}m'; f" 'case $f in x) ;; *.json) echo j ;; esac' 'echo $((i*2)) $(( $(wc -l < f) + 1 ))' \
    'cp "$(pwd)/a" "$(pwd)/$name"' \
    "awk '{print \$(NF-1)}' f" 'echo "`date`-`hostname`"' 'f() { echo hi; }; f' "for i in a b${nl}do echo \$i; done" \
    "trap 'echo bye' EXIT" 'x=( *.ts ); echo $x' 'eval set -- $args' "watch -n 1 'ls *.ts'" 'cat <<< "$X"' \
    "cat <<EOF${nl}* \$HOME${nl}EOF" 'echo "$(if a; then b; fi) $X"x'; do
    u1 "$c" || return 1
  done
  # The fallback: no zsh, a zsh that fails or prints anything else, or a view
  # past the work budget: the awk scan judges (fail closed, the v2 rule).
  ua() { # ZSH CMD WHY WORD: _mk_gs_del_hit with _MK_GS_ZSH=ZSH
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=$2; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$3"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1" "$2")"
    [ "$got" = "$3" ] || { echo "fallback ($1): $2 -> '$got' (want '$3')"; return 1; }
  }
  c="echo $(awk 'BEGIN { for (i = 0; i < 21000; i++) printf "(;" }')"
  ua /bin/zsh "$c" '1  ' || return 1
  ua /bin/zsh "$c \$X" '0 NAME $X' || return 1
  # zsh only lexes: nothing in the view is ever run.
  local f="$BATS_TEST_TMPDIR/ran"
  for c in "echo \$(touch $f)" "echo \`touch $f\`" "touch $f" "echo \${(e)X} \$(touch $f)" "X=\$(touch $f)" \
    "bash -c 'touch $f'" "cat <<EOF${nl}\$(touch $f)${nl}EOF" "echo \$((a[\$(touch $f)]))" "eval 'touch $f'" \
    "echo \$(( \$(touch $f) ))" "a[\$(touch $f)]=1" "echo *(e:'touch $f':)" "x=(\$(touch $f))"; do
    "$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"' _ "$BATS_TEST_TMPDIR/del.sh" "$c" || :
    [ ! -e "$f" ] || { echo "the view was run: $c"; return 1; }
  done
  # No zsh for a command without a byte a non-literal word needs; in the
  # hook, one zsh for the command (_mk_gs_nm_set), none per view.
  printf '#!/bin/sh\necho run >> "%s/zsh.log"\nexec /bin/zsh "$@"\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/logzsh"
  chmod +x "$BATS_TEST_TMPDIR/logzsh"
  for c in 'git log --oneline -1' 'ls src' 'echo format' 'rm -f a'; do
    : > "$BATS_TEST_TMPDIR/zsh.log"
    "$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=$3; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"' _ "$BATS_TEST_TMPDIR/del.sh" "$c" "$BATS_TEST_TMPDIR/logzsh" || :
    [ ! -s "$BATS_TEST_TMPDIR/zsh.log" ] || { echo "zsh ran for: $c"; return 1; }
  done
  : > "$BATS_TEST_TMPDIR/zsh.log"
  c="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=$3; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
    _mk_gs_nm_set "$2"; _mk_gs_del_hit "$2"; _mk_gs_del_hit "ls src/*.ts; rm -f a"; _mk_gs_del_hit "x=r; \${x}m a"
    echo "$_MK_GS_NM_MODE [$_MK_GS_NM_WORD]"' _ "$BATS_TEST_TMPDIR/del.sh" 'ls src/*.ts; $X a' "$BATS_TEST_TMPDIR/logzsh")"
  [ "$c" = 'off [$X]' ] || { echo "nm_set: $c"; return 1; }
  [ "$(wc -l < "$BATS_TEST_TMPDIR/zsh.log" | tr -d ' ')" = 1 ] || { echo "zsh runs: $(wc -l < "$BATS_TEST_TMPDIR/zsh.log")"; return 1; }
  # The real hook, one command each.
  dn_new 'x=r; ${x}m -rf ../y' "the command name is built at run time" '${x}m' || return 1
  dn_new 'x=r; $x"m" -rf ../y' "the command name is built at run time" '$xm' || return 1
  dn_new '$(echo r)m -rf ../y' "the command name is built at run time" '$(' || return 1
  dn_new '/bin/r? -rf ../x' "the command name is built at run time" '/bin/r?' || return 1
  dn_new '{r,}m -rf ../x' "the command name is built at run time" 'r,}m' || return 1
  dn_new '/bin/r{m,=} ../x' "the command name is built at run time" '/bin/r{m,=}' || return 1
  dn_new 'x=; /bin/r${x}? ../x' "the command name is built at run time" '/bin/r${x}?' || return 1
  dn_new '"$X" a' "the command name is built at run time" '$X' || return 1
  dn_new 'env -i $X' "the command name is built at run time" '$X' || return 1
  dn_new '`echo r`m -rf ../y' "the command name is built at run time" '`echo' || return 1
  dn_new '/bin/(r|q)m ../x' "the command name is built at run time" '/bin/(' || return 1
  dn_new 'c?; rm -f a' "the command name is built at run time" 'c?' || return 1
  dn_new 'seto?t -T; cd HOME && mv a b' "the command name is built at run time" 'seto?t' || return 1
  dn_new '=ls a' "the command name is built at run time" '=ls' || return 1
  for c in 'A="x\" y z" $X a' 'trap "$X" EXIT' "bash <<'EOF'${nl}\$X a${nl}EOF" "xargs -I{} sh -c '\$X {}'" \
    'x=$(echo r)m; $x a' 'echo "$(r? a)"' "cat <<EOF${nl}\$(r? a)${nl}EOF" 'echo hi |& $X' 'A=1 #"'"${nl}"'$X a'; do
    run_hook $GUARD "$(sp_payload "$c")"
    [ "$(decision)" = deny ] || { echo "not denied: $c"; return 1; }
    case "$(reason)" in *"the command name is built at run time"*) ;; *) echo "wrong reason for: $c -- $(reason)"; return 1 ;; esac
  done
  for c in 'ls src/*.ts' 'X=1 npm test' 'echo $HOME' 'mkdir -p src/{a,b}' 'for f in *.ts; do wc -l "$f"; done' \
    'grep -n "A\|B" src/*.ts | head -3' 'python3 -c "import os; print(os.getcwd())"' 'echo "a; $X"' 'echo `date`' \
    "cat > notes.md <<'EOF'${nl}* item${nl}fix(x): y${nl}\$ cmd${nl}EOF" 'case $x in a) echo;; esac' \
    "bash -c 'for f in *.ts; do wc -l \"\$f\"; done'" 'echo "fix(x): y"' 'X=`pwd`'; do
    allowed "$c" || return 1
  done
}

# 0.8.7 Task 10c fix round 4: strict rules for the literal command word gaps
# the round-3 review found (C1-C6), plus three precision items. Each rule
# denies a whole shape (fail closed) rather than reading it more exactly.
@test "0.8.7 Task 10c round 4: strict rules close the literal command word gaps" {
  need_zsh
  local nl='
' tab='	' sq="'" c f
  # zb VIEW: the zsh judgement cannot judge VIEW (BIG), the awk scan does.
  zb() {
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _mk_gs_nm_zsh "$2"; echo "$? $_MK_GS_NM_OUT"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    [ "$got" = "1 " ] || { echo "zsh judged: $1 -> '$got' (want BIG)"; return 1; }
  }
  # C1: a heredoc the cutter is not sure of (two on a line, <<-, no end line,
  # one inside $( or a quoted string, a line that does not end at command
  # level, an operator split by a line continuation): BIG, the awk judges.
  # (An opener line that closes a quote opened before it, or ends in a pipe,
  # is cut exactly: both shells read the body from the next line.)
  for c in "cat <<A <<B${nl}x it's${nl}A${nl}B${nl}\$X a" "cat <<-EOF${nl}x it's${nl}${tab}EOF${nl}\$X a" \
    "cat <<EOF \\${nl} | cat${nl}it's${nl}EOF${nl}\$X a" "cat <\\${nl}<EOF${nl}it's${nl}EOF${nl}\$X a" \
    "x=\$(cat <<EOF${nl}it's${nl}EOF${nl})${nl}\$X a" "cat <<EOF${nl}it's${nl}\$X a" \
    "bash -c 'cat <<EOF${nl}a${nl}EOF'" "git commit -m \"\$(cat <<'EOF'${nl}fix(x): y${nl}EOF${nl})\""; do
    zb "$c" || return 1
  done
  for c in "cat <<A <<B${nl}x it's${nl}A${nl}B${nl}\$X a" "cat <<-EOF${nl}x it's${nl}${tab}EOF${nl}\$X a" \
    "echo \"a${nl}b\" ; cat <<EOF${nl}it's${nl}EOF${nl}\$X a" "cat <<EOF \\${nl} | cat${nl}it's${nl}EOF${nl}\$X a" \
    "cat <<EOF |${nl}cat${nl}it's${nl}EOF${nl}\$X a"; do
    u "$c" NAME '$X' || return 1
  done
  # C2: a keyword only unquoted, first in a simple command; the case and for
  # states end at a separator they do not read.
  for c in '"case" x in a; $X a' '\case x in a; $X a' 'noglob case x in a; $X a' '>/dev/null case x in a; $X a' \
    'A=1 case x in a; $X a' '"for" x in a || $X a' 'case x in a) b;; c && $X a' 'for x in a && $X a' \
    'for x in a | $X a' 'for x (a && $X a)' '>/dev/null if $X; then :; fi' 'A=1 if $X; then :; fi'; do
    u "$c" NAME '$X' || return 1
  done
  # C3: more wrappers; the ones that take code run it as a command list.
  for c in 'arch -arm64 c? a' 'script -q /dev/null c? a' 'unbuffer c? a' 'stdbuf -oL c? a' 'systemd-run c? a' \
    'nohup c? a' 'setsid c? a' 'unshare c? a' 'nsenter -t 1 c? a' 'runuser -u x -- c? a' 'strace -f c? a' 'ltrace c? a' \
    'valgrind c? a' 'faketime x c? a' 'fakeroot c? a' 'numactl -N 0 c? a' 'prlimit c? a' 'sandbox-exec -n x c? a' \
    'entr c? a' 'zargs -- a -- c?'; do
    u "$c" NAME 'c?' || return 1
  done
  for c in "zpty z '\$X a'" "sched +1 '\$X a'" "mapfile -C '\$X a' -c 1 < f" "readarray -C '\$X a' x" "hyperfine '\$X a'" \
    "entr -s '\$X a'" "flock f -c '\$X a'" "env -S '\$X a'"; do
    u "$c" NAME '$X' || return 1
  done
  # C4: code held in a value: prompt expansion, prompt variables, glob
  # qualifiers that run code (quoted too).
  u "zsh -c \"echo /(e:'\$X a':)\"" NAME 'echo /(e:$X a:)' || return 1
  u 'echo a/(e:x:)' NAME 'a/(e:x:)' || return 1
  u 'ls *(+f)' NAME '*(+f)' || return 1
  u 'ls *(#qe:x:)' NAME '*(#qe:x:)' || return 1
  u "ls *(.e${sq}x${sq})" NAME '*(.ex)' || return 1
  u 'echo "a(e|x|)"' NAME 'a(e|x|)' || return 1
  u 'x=1; print -P $x' NAME print || return 1
  u 'print -rP x$y' NAME print || return 1
  u 'echo ${(%)x}' NAME '${(%)x}' || return 1
  u 'echo ${(%%)x}' NAME '${(%%)x}' || return 1
  u 'echo "${x@P}"' NAME '${x@P}' || return 1
  u 'PS4=x; set -x; :' NAME 'PS4=x' || return 1
  u 'export PROMPT_COMMAND=x' NAME 'PROMPT_COMMAND=x' || return 1
  u 'env PS4=x bash -x s.sh' NAME 'PS4=x' || return 1
  u 'RPROMPT+=x' NAME 'RPROMPT+=x' || return 1
  u 'options[rcquotes]=on' NAME 'options[rcquotes]=on' || return 1
  # C5: a command name from data: {} or the replace string as (part of) a
  # command word; a wrapper chain of xargs, parallel or find -exec with no
  # command word; a shell (or source) that reads code from a pipe or a file.
  u 'find . -exec {} a \;' NAME '{}' || return 1
  u 'find . -execdir {} a +' NAME '{}' || return 1
  u 'ls | xargs -I{} /bin/{} a' NAME '/bin/{}' || return 1
  u 'ls | xargs -I% /bin/% a' NAME '/bin/%' || return 1
  u 'ls | xargs -J R R a' NAME 'R' || return 1
  u 'ls | xargs --replace=R R a' NAME 'R' || return 1
  u 'ls | xargs -i x{} a' NAME 'x{}' || return 1
  u 'ls | parallel {} a' NAME '{}' || return 1
  u "ls | xargs -I{} sh -c '/bin/{} a'" NAME '/bin/{}' || return 1
  u "ls | xargs -I% sh -c '/bin/% a'" NAME '/bin/%' || return 1
  for c in 'printf x | xargs -0 env^^env' 'printf x | xargs sudo^^sudo' 'xargs nice -n 5 < f^^nice' 'xargs sh < f^^sh' \
    'xargs env A=1 < f^^env' 'ls | parallel^^parallel' 'ls | parallel -j4^^parallel' 'find . -exec env \;^^env' \
    'xargs -0 bash -c < f^^bash' 'xargs eval < f^^eval' 'printf x | sh^^sh' 'echo x | bash^^bash' 'bash < f^^bash' 'bash^^bash' \
    'zsh -x < f^^zsh' 'curl x | sudo bash^^bash' 'cat f | bash -s -- a^^bash' 'source /dev/stdin < f^^/dev/stdin' \
    '. /dev/stdin < f^^/dev/stdin' 'echo x | source /dev/fd/0^^/dev/fd/0' 'echo x | sudo -s^^sudo' \
    "{ cat <<'EOF'; } | bash${nl}echo hi${nl}EOF^^bash" 'printf x | sh /dev/stdin^^/dev/stdin' 'printf x | bash -^^-' \
    'ls | parallel ::: a^^parallel' "bash -c -- '-x; \$X'^^\$X" 'f=P; print -$f x^^print' 'export SPROMPT=x^^SPROMPT=x' \
    'echo /(e.x.)^^/(e.x.)' "zsh -c 'echo /(e,x,)'^^/(e,x,)"; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  # C6: commands that change how later text is lexed.
  for c in 'setopt rcquotes^^setopt' 'unsetopt x^^unsetopt' 'set -o rcquotes^^set' 'set +o x^^set' 'set -k^^set' 'set -C^^set' \
    'set -o vi^^set' 'set -euo vi^^set' 'set a b^^set' 'emulate sh^^emulate' "emulate zsh -c 'ls'^^emulate" \
    'shopt -s expand_aliases^^shopt' 'alias n=nice^^alias' 'unalias x^^unalias' 'enable -r case^^enable' 'disable -r case^^disable' \
    'zmodload zsh/zpty^^zmodload' 'autoload -Uz x^^autoload' 'bindkey x^^bindkey' 'builtin setopt rcquotes^^setopt' \
    'command alias x=y^^alias' 'setopt nonomatch rcquotes^^setopt' "eval 'setopt rcquotes'^^setopt" \
    "bash -c 'shopt -s extglob'^^shopt" 'zsh -o rcquotes -c ls^^rcquotes' 'bash -O extglob -c ls^^extglob'; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  u "setopt rcquotes; eval \"eval 'echo ''\\\"'' ; \$X ''\\\"'''\"" NAME setopt || return 1
  u "shopt -s expand_aliases; alias n=nice${nl}n \$X a" NAME shopt || return 1
  # Moved from the round-3 passes: an alias definition (C6), a heredoc inside
  # $( (C1: the awk judges the body lines as commands).
  u 'alias ll="ls -la"' NAME alias || return 1
  u "git commit -m \"\$(cat <<'EOF'${nl}fix(x): y${nl}* b${nl}EOF${nl})\"" NAME 'fix(' || return 1
  # Still denied (7c): every later word of a wrapper is judged; a function
  # defined before a heredoc it reads.
  u '/usr/bin/time -l x $p' NAME '$p' || return 1
  u "run() { bash; }; run <<'EOF'${nl}\$X a${nl}EOF" NAME '$X' || return 1
  # Passes: allowed option changers, shells with code or a script, readers
  # of a judged heredoc, quoted text that is not code, quoted wrapper words.
  for c in 'setopt nonomatch' 'setopt NO_NOMATCH' 'setopt nullglob' 'unsetopt nomatch' 'setopt err_exit' 'setopt' \
    'set -euo pipefail' 'set -e' 'set +e' 'set -x' 'set -eux' 'set -- a b' 'set -o errexit' 'set -o pipefail' \
    'set +o nounset' 'set -o noclobber' 'set' 'set -f' 'set -euxo pipefail' 'set -e -o pipefail' 'eval set -- $args' \
    'set -a; . ./.env; set +a' 'set -f; ls; set +o noglob' 'set -t' \
    'bash -o pipefail -c ls' 'bash x.sh' "bash -c 'ls'" "bash <<'EOF'${nl}ls${nl}EOF" 'bash <<< "ls"' 'sh -n x.sh' \
    'ls | xargs' 'ls | xargs -n1' 'xargs -0 grep -l x < f' 'source x.sh' '. ./x.sh' 'find . -exec grep -l x {} +' \
    "find . -exec sh -c 'ls \"\$1\"' _ {} \;" 'xargs -I{} cp {} dist/ < f' 'echo "(e.g. x)"' \
    "grep -rnE 'ToTable\\(\"x|DbSet<(A|B)' --include='*.cs' ." 'grep -rn "Task<(HttpClient[^)]*)> M" .' \
    "sed -i '' '153s/A(/A<object>(/' f.cs" "node -e 'const f=a=>a.map(x=>\`\${x.a}:\${x.b}\`)'" \
    'timeout 500 dotnet test X --filter "FullyQualifiedName~A|B"' 'xargs grep -nE "A|IndexOf\(" < f' \
    "grep '\$(r? a)' f" "echo '<(a)' \"=(b)\" '\`c\`'" \
    "run() { echo; }; python3 - <<'EOF'${nl}open(p,'w').write(s)${nl}EOF" \
    "{ echo a; } ; python3 -I - \"\$O\" \"\$J\" > /dev/null <<'EOF'${nl}s = '''a${nl}b'''${nl}EOF" \
    "cd X; python3 - <<'EOF'${nl}s = '''a${nl}(b)'''${nl}EOF" \
    "(time dotnet test t --filter \"FullyQualifiedName~Z\" 2>&1 | grep -E \"e\")" 'bash --version' 'sh -n x.sh' \
    'env -i PATH="$PATH" HOME="$HOME" make' 'ls | xargs grep -ln ": *I\|, I$"' 'xargs grep x$ < f' \
    'n=$(grep -n x f | cut -d: -f1); sed -n "${n},$((n+30))p" f' 'echo $((n+1)) $(( (n+2)*3 ))'; do
    u1 "$c" || return 1
  done
  # The fallback (no zsh, or BIG) knows the shapes of this round too: the
  # awk scan has the new wrappers, and denies the new names quote-blind.
  ua() { # ZSH CMD WORD
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=$2; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$3"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1" "$2")"
    [ "$got" = "0 NAME $3" ] || { echo "fallback ($1): $2 -> '$got' (want '0 NAME $3')"; return 1; }
  }
  ua /bin/zsh "cat <<A <<B${nl}A${nl}B${nl}arch -arm64 c? a" 'c?' || return 1
  ua /bin/zsh "cat <<A <<B${nl}A${nl}B${nl}printf x | sh" 'sh' || return 1
  # A rule of this round seen before the work budget runs out still denies.
  c="setopt rcquotes; echo $(awk 'BEGIN { for (i = 0; i < 21000; i++) printf "(;" }')"
  u "$c" NAME setopt || return 1
  # zsh only lexes: nothing of these shapes is ever run.
  f="$BATS_TEST_TMPDIR/ran"
  for c in "setopt rcquotes; eval 'touch $f'" "echo *(e:'touch $f':)" "x='\$(touch $f)'; print -P \$x" \
    "zpty z 'touch $f'" "sched +0 'touch $f'" "echo touch $f | sh" "x='\$(touch $f)'; echo \${(%)x} \${x@P}"; do
    "$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"' _ "$BATS_TEST_TMPDIR/del.sh" "$c" || :
    [ ! -e "$f" ] || { echo "the view was run: $c"; return 1; }
  done
  # The real hook.
  for c in '"case" x in a; $X a^^$X' 'arch -arm64 c? a^^c?' "zpty z '\$X a'^^\$X" 'PS4=x; set -x; :^^PS4=x' \
    'find . -exec {} a \;^^{}' 'printf x | xargs -0 env^^env' 'printf x | sh^^sh' 'setopt rcquotes^^setopt' \
    "cat <<A <<B${nl}x it's${nl}A${nl}B${nl}\$X a^^\$X" 'echo "${x@P}"^^${x@P}'; do
    dn_new "${c%^^*}" "the command name is built at run time" "${c##*^^}" || return 1
  done
  for c in 'setopt nonomatch' 'set -euo pipefail' 'timeout 500 dotnet test X --filter "FullyQualifiedName~A|B"' \
    "grep -rn \"Task<(HttpClient[^)]*)> M\" ." "run() { echo; }; python3 - <<'EOF'${nl}open(p,'w').write(s)${nl}EOF" \
    'xargs grep -nE "A|IndexOf\(" < f' 'bash -c ls' 'ls | xargs -n1'; do
    allowed "$c" || return 1
  done
}

# 0.8.7 Task 10c fix round 5: glob qualifiers with any flag before the code,
# wrapper code arguments in long or clustered form, tmux and screen, and a
# -n that lifts the stdin-shell deny only when it really stops execution.
@test "0.8.7 Task 10c round 5: qualifier, wrapper code and interactive shell gaps" {
  need_zsh
  local nl='
' c f
  # Rule 1: a glob qualifier with any flags before e (any delimiter) or +,
  # in every word zsh reads unquoted (the outer command and judged code).
  for c in "zsh -c 'echo /(Ne:x:)'^^/(Ne:x:)" "zsh -c 'echo /(oe:x:)'^^/(oe:x:)" "zsh -c 'echo /(Oe:x:)'^^/(Oe:x:)" \
    "zsh -c 'echo /(De:x:)'^^/(De:x:)" "zsh -c 'echo /(N+x)'^^/(N+x)" "zsh -c 'echo /(e<x>)'^^/(e" \
    'echo /(Ne:x:)^^/(Ne:x:)' 'echo /(oe:x:)^^/(oe:x:)' 'echo /(N[1]e{x})^^/(N[1]e{x})' 'echo /(.:t:e[x])^^/(.:t:e[x])' \
    'echo "$(echo /(Ne:x:))"^^/(Ne:x:)' 'echo "a"/(Ne:x:)^^a/(Ne:x:)' "echo 'a'/(N+x)^^a/(N+x)" \
    'echo "$(true)"/(Ne:x:)^^$(true)/(Ne:x:)' "eval 'echo /(Ne:x:)'^^/(Ne:x:)" 'echo `echo /(Ne:x:)`^^`echo /(Ne:x:)`' 'echo a=(Ne:x:)^^a=(Ne:x:)' \
    'echo /(#qx)^^/(#qx)' 'echo $(( 1 ))/(Ne:x:)^^$(( 1 ))/(Ne:x:)'; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  for c in 'echo "(e.g. x)"' 'echo $((n+1)) $(( (n+2)*3 ))' 'n=1; sed -n "${n},$((n+30))p" f' 'date +%s' \
    'echo "$(date +%s)"' '(( (n+2)*3 ))' 'for ((i=0;i<(n+1);i++)); do echo $i; done' 'echo ${arr[(ie)x]}' \
    'f() { echo; }; f' 'x=(a b); echo $x' "echo '(e.g. x)'" 'echo "$(date) (see x)"' 'ls *(.)' 'echo $(( x*(y+1) ))'; do
    u1 "$c" || return 1
  done
  # Rule 2: the code argument of a wrapper, in its long or clustered form.
  for c in "script -c 'c? a'" "script -qc 'c? a'" "script --command 'c? a'" "script --command='c? a'" \
    "script -q -c 'c? a' /dev/null" "flock f -c 'c? a'" "flock f --command 'c? a'" "flock f --command='c? a'" \
    "flock -nc 'c? a' f" "su --command 'c? a'" "su --command='c? a' u" "su -lc 'c? a'" "runuser -u x --command 'c? a'" \
    "runuser -u x --session-command='c? a'" "fish --command 'c? a'" "fish --init-command 'c? a'" \
    "fish --init-command='c? a'" "env --split-string 'c? a'" "env -iS 'c? a'"; do
    u "$c" NAME 'c?' || return 1
  done
  # Rule 3: tmux and screen are wrappers; a tmux command the table does not
  # know denies the whole (NAME tmux), as does screen -X.
  for c in "tmux new-session 'c? a'" "tmux new 'c? a'" "tmux new -d -s w 'c? a'" "tmux new-window -n w 'c? a'" \
    "tmux neww 'c? a'" "tmux split-window -h 'c? a'" "tmux splitw -t x 'c? a'" "tmux respawn-pane -k 'c? a'" \
    "tmux respawn-window 'c? a'" "tmux run-shell 'c? a'" "tmux run -b 'c? a'" "tmux if-shell 'c? a' 'ls'" \
    "tmux if 'true' 'run \"c? a\"'" "tmux send-keys -t x 'c? a' Enter" "tmux send 'c? a' Enter" "tmux -c 'c? a'" \
    "tmux kill-session -t x \\; new 'c? a'" "tmux has -t x ';' run 'c? a'" "tmux run -C 'new \"c? a\"'" \
    "nohup tmux new 'c? a'" 'screen -dm c? a' 'screen -S s -dm c? a' 'screen -L -c f c? a' 'screen -s c?' \
    'screen -d -m env c? a'; do
    u "$c" NAME 'c?' || return 1
  done
  for c in "tmux display -p '#(x)'" 'tmux source-file f' 'tmux set -g x y' "tmux send-keys -t x 'r' 'm a' Enter" \
    'tmux send-keys BSpace' 'tmux send-keys -H 63 3f' 'tmux send -t x Up Enter' "tmux new -P -F '#(x)' ls" \
    'tmux -C' 'printf x | tmux -CC' 'tmux -f a.conf new' 'tmux run-s ls' 'tmux send -X copy-pipe x' \
    'tmux new -e BASH_ENV=x ls' 'screen -X stuff ls' 'screen -S s -X exec ls'; do
    case "$c" in screen*) f=screen ;; *) f=tmux ;; esac
    u "$c" NAME "$f" || return 1
  done
  u 'tmux new -e PS4=x ls' NAME 'PS4=x' || return 1
  for c in 'tmux ls' 'tmux kill-session -t x' 'tmux has-session -t x' 'tmux' "tmux new -d -s w 'npm test'" \
    "tmux send-keys -t w 'ls -la' Enter" "tmux send-keys -t w 'cd src' C-m 'make' Enter" 'tmux send-keys -t w C-c' \
    'tmux -f /dev/null new -d ls' "tmux new -d -s w -c src 'npm run dev'" 'tmux capture-pane -p -t w' \
    'tmux kill-server' 'tmux list-panes -t w' "tmux if 'test -f x' 'kill-session -t w'" 'screen -ls' 'screen -r x' \
    'screen -dm npm test' 'screen -S s -dm make'; do
    u1 "$c" || return 1
  done
  # Rule 4: -n lifts the stdin-shell deny only with option words of n v x
  # (and -o or +o with an allowed name).
  for c in 'printf x | bash -in' 'printf x | bash -ni' 'printf x | bash -n +n' 'printf x | bash -n -i' \
    'printf x | bash -n --login -i' 'printf x | bash -n -l' 'printf x | bash -ns' 'printf x | bash -n --norc' \
    'printf x | bash -ne'; do
    u "$c" NAME bash || return 1
  done
  u 'printf x | zsh -n +n' NAME zsh || return 1
  for c in 'bash -n x.sh' 'sh -n x.sh' 'zsh -n x.zsh' 'printf x | bash -n' 'printf x | bash -nvx' \
    'printf x | bash -n -o pipefail' 'printf x | zsh -n -x' 'bash -in x.sh'; do
    u1 "$c" || return 1
  done
  # zsh only lexes: nothing of these shapes is ever run.
  f="$BATS_TEST_TMPDIR/ran"
  for c in "zsh -c 'echo /(Ne:touch\\ $f:)'" "echo /(Ne:'touch $f':)" "tmux -c 'touch $f'" "script -c 'touch $f'"; do
    "$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"' _ "$BATS_TEST_TMPDIR/del.sh" "$c" || :
    [ ! -e "$f" ] || { echo "the view was run: $c"; return 1; }
  done
  # The real hook.
  for c in "zsh -c 'echo /(Ne:x:)'^^/(Ne:x:)" 'echo /(oe:x:)^^/(oe:x:)' "script -qc 'c? a'^^c?" \
    "flock f --command='c? a'^^c?" "tmux new 'c? a'^^c?" "tmux send-keys -t x 'r' 'm a' Enter^^tmux" \
    'tmux send-keys r m Space a Enter^^tmux' 'screen -dm c? a^^c?' 'printf x | bash -in^^bash'; do
    dn_new "${c%^^*}" "the command name is built at run time" "${c##*^^}" || return 1
  done
  for c in 'echo "(e.g. x)"' 'echo $((n+1)) $(( (n+2)*3 ))' 'date +%s' 'tmux ls' "tmux new -d -s w 'npm test'" \
    'screen -ls' 'bash -n x.sh'; do
    allowed "$c" || return 1
  done
}

# 0.8.7 Task 10c fix round 5b: the qualifier rule reads the text of a
# substitution with its quotes (zsh's lexer finds where it ends), never
# quote-blind; a word it cannot follow goes to the awk scan (BIG).
@test "0.8.7 Task 10c round 5b: the qualifier rule reads substitution text with its quotes" {
  need_zsh
  local c
  for c in "diff <(sed -n '/Entity(\"X\"/,/ToTable/p' a.cs) b.cs" "T=\$(node -e \"console.log(require('os').tmpdir())\")" \
    "P=\$(node -e \"console.log(require.resolve('x/package.json'))\")" "s=\$(python3 -c \"import time;print(time.time())\")" \
    'n=$(grep -n "Where(e => e.Id == x)" f.cs | cut -d: -f1)' "echo \"\$(grep -rlE '@(example|e-mail)' --include=*.cs .)\"" \
    "ND=\$(dirname \$(node -p \"require.resolve('next/package.json')\"))" 'echo "$(echo "/(Ne:x:)")"' "x=\"\$(a)\"'(e.g. y)'"; do
    u1 "$c" || return 1
  done
  for c in 'echo "$(echo /(Ne:x:))"^^/(Ne:x:)' 'echo $(echo /(oe:x:))^^$(echo /(oe:x:))' 'cat <(echo /(N+x))^^<(echo /(N+x))' \
    'x=`echo /(Ne:x:)`^^x=`echo /(Ne:x:)`' 'echo "$(true)"/(Ne:x:)^^$(true)/(Ne:x:)' 'echo "$(echo a (Ne:x:))"^^(Ne:x:)' \
    'echo "$(a)"$(b)"x"/(N+x)^^$(a)$(b)x/(N+x)' "echo <(a 'b)')/(Ne:x:)^^<(a b))/(Ne:x:)" \
    'echo "$(case x in a) b;; esac)"/(Ne:x:)^^$(case x in a) b;; esac)/(Ne:x:)'; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  # A word the quote reading cannot follow (a backquote) goes to the awk.
  u 'echo "`date`"/(Ne:x:)' NAME '`date`' || return 1
  for c in "T=\$(node -e \"console.log(require('os').tmpdir())\")" 'n=$(grep -n "Where(e => e.Id == x)" f.cs | cut -d: -f1)'; do
    allowed "$c" || return 1
  done
  dn_new 'echo "$(true)"/(Ne:x:)' "the command name is built at run time" '$(true)/(Ne:x:)' || return 1
}

# 0.8.7 Task 10c fix round 6: the gaps of review v5 (V1-V13, M1-M3), each
# closed by a whole-shape deny on the zsh path and in the awk fallback.
@test "0.8.7 Task 10c round 6: the review v5 gaps of the literal command word rule" {
  need_zsh
  local nl='
' c f hd
  hd="cat <<A <<B${nl}A${nl}B${nl}"
  # zb CMD: the zsh judgement cannot judge CMD (BIG): the awk does.
  zb() {
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _mk_gs_nm_zsh "$2"; echo "$? $_MK_GS_NM_OUT"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    [ "$got" = "1 " ] || { echo "zsh judged: $1 -> '$got' (want BIG)"; return 1; }
  }
  # V1: a replace string at a word start of a code string run by a chain of
  # data (zsh lexes {} there as a group); {} as a command word anywhere.
  for c in "find /bin -name 'r?' -exec sh -c '{} -rf ../x' \\;^^{}" "ls /bin | grep '^r.\$' | xargs -I{} sh -c '{} -rf ../x'^^{}" \
    "sh -c '{} a'^^{}" "sh -c 'echo; {} a'^^{}" "find . -exec sh -c '{}' sh \\;^^{}" "ls | xargs -I% sh -c '% a'^^%" \
    "ls | xargs -I% sh -c 'echo; % a'^^%" "parallel 'sh -c \"{} a\"' ::: b^^{}"; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  # V2, V3: a heredoc whose end line bash and zsh may find elsewhere (a
  # backslash at a line end of an unquoted body, a tag that is not a plain
  # name): BIG, and the awk judges every line.
  for c in "cat <<EOF${nl}EO\\${nl}F${nl}/bin/r? -rf ../x${nl}EOF^^/bin/r?" "cat <<\$\"EOF\"${nl}EOF${nl}/bin/r? -rf ../x${nl}\$EOF^^/bin/r?" \
    "cat <<'END-X'${nl}a${nl}END-X${nl}\$X a^^\$X" "cat <<E.F${nl}a${nl}E.F${nl}\$X a^^\$X"; do
    zb "${c%^^*}" || return 1
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  for c in "cat <<'EOF'${nl}a\\${nl}EOF" "cat <<\\EOF${nl}a\\${nl}EOF" "cat <<\"EOF\"${nl}a${nl}EOF" "cat <<EOF_1${nl}a${nl}EOF_1"; do
    u1 "$c" || return 1
  done
  # V4: a glob qualifier e whose delimiter is any byte (a letter, a digit, _).
  for c in "zsh -c 'echo /(eQ/bin/r? -rf ../xQ)'^^/(eQ/bin/r? -rf ../xQ)" "zsh -c 'echo /(NeQc? aQ)'^^/(NeQc? aQ)" \
    "zsh -c 'echo /(oeQc? aQ)'^^/(oeQc? aQ)" "zsh -c 'echo /(e1c? a1)'^^/(e1c? a1)" "zsh -c 'echo /(e_c? a_)'^^/(e_c? a_)" \
    'echo /(eQc? aQ)^^/(eQc? aQ)' 'echo /(e{x})^^/(e{x})' 'echo /(e(x))^^/(e(x))'; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  for c in 'echo "(e.g. x)"' 'echo (each)' 'echo (else)' 'echo ${arr[(ie)x]}' 'ls *(.)' "git log --format='%(e)' -1"; do
    u1 "$c" || return 1
  done
  # V5: a long option by a unique prefix (getopt_long); a prefix of a code
  # option is code.
  for c in "flock --comm 'c? a' f^^c?" "flock --comm='c? a' f^^c?" "script --comm 'c? a' /dev/null^^c?" \
    "script -q --comm='c? a' /dev/null^^c?" "env --sp='\${X} a' true^^\${X}" "su --comm 'c? a'^^c?" \
    'ls | xargs --rep=R R a^^R'; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  # V6: an option off the table shifts the chain no more: value options by
  # prefix, env -P, parallel by its own table; after an option the table does
  # not know, a later wrapper starts a chain and a quoted word is code.
  for c in "nice --adj 5 flock -c 'c? a' f^^c?" "numactl --cpunodebind 0 flock -c 'c? a' f^^c?" \
    "nsenter -t 1 script -c 'c? a' /dev/null^^c?" "timeout --kill 1 5 script -qc 'c? a' /dev/null^^c?" \
    "nice --adj 5 env -S '\${X} a'^^\${X}" "nice --adj 5 tmux new 'c? a'^^c?" 'nice --adj 5 xargs -0 env^^env' \
    "env -P /bin env -S '\${X} a'^^\${X}" "parallel -j 2 '/bin/r? -rf ../x' ::: b^^/bin/r?" "parallel --jobs 2 'c? a' ::: b^^c?" \
    "timeout 5 parallel -j 2 'c? a' ::: b^^c?" "nsenter -t 1 x 'c? a'^^c?" "numactl --cpunodebind 0 sh -c 'c? a'^^c?" \
    'parallel --bogus gzip ::: a^^parallel' 'ls | parallel -j 2^^parallel' "parallel -j 2 '{} a' ::: a^^{}"; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  for c in 'parallel --version' 'parallel gzip ::: a b' 'parallel -j 4 -k gzip ::: a' 'timeout --foreground 5 make' \
    'find . -print0 | xargs --null grep -l x' 'env --ignore-environment PATH=/bin make'; do
    u1 "$c" || return 1
  done
  # V7: send-keys text holding ! ^ # (history, no comment in an interactive
  # shell) or the words r fc history -> NAME tmux.
  for c in "tmux send-keys -t w ': /bin/r?' Enter '!:1 -rf ../x' Enter" "tmux send-keys -t w 'echo /bin/r? -rf ../x' Enter 'r echo=' Enter" \
    "tmux send-keys -t w '!-2' Enter" "tmux send-keys -t w '!!' Enter" "tmux send-keys -t w 'echo a # ; c? a' Enter" \
    "tmux send-keys -t w 'fc -e - 1' Enter" "tmux send-keys -t w 'history' Enter" "tmux send-keys -t w '^a^b' Enter" \
    "tmux send-keys -l -t w 'echo !!'"; do
    u "$c" NAME tmux || return 1
  done
  for c in "tmux send-keys -t w 'ls -la' Enter" 'tmux send-keys -t w C-c' "tmux send-keys -t w 'npm test' C-m"; do
    u1 "$c" || return 1
  done
  # V8: the fallback knows the rule-5 shapes of round 4 (reached at will:
  # two heredocs on one line go BIG).
  for c in "find /bin -name 'r?' -exec env {} -rf ../x \\;^^{}" "find /bin -name 'r?' -exec nice {} -rf ../x +^^{}" \
    "ls /bin | grep '^r.\$' | xargs -I{} {} -rf ../x^^{}" "ls /bin | grep '^r.\$' | xargs -I% /bin/% -rf ../x^^/bin/%" \
    "ls | xargs -I% sh -c '/bin/% -rf ../x'^^/bin/%" 'printf x | sudo -s^^-s' 'printf x | sudo -i^^-i' 'ls | parallel ::: a^^parallel' \
    'printf x | sh /dev/stdin^^/dev/stdin' 'printf x | xargs -d , env^^env'; do
    u "$hd${c%^^*}" NAME "${c##*^^}" || return 1
  done
  # Every rule-5 deny of round 4, in the fallback.
  # V9, M4, V11: the alias, function and command tables (an assignment, a
  # subscript, ${...=...}, typeset and kin, read, print -v, printf -v); hash
  # -p or name=value. Only a plain functions[NAME]=BODY keeps its reading.
  # (aliases[r]=ls moved here from the passes of fix round 3.)
  for c in "aliases[n]=nice; eval 'n /bin/r? -rf ../x'^^aliases[n]=nice" "galiases[n]=nice; eval 'n c? a'^^galiases[n]=nice" \
    ": \${aliases[n]::=nice}; eval 'n c? a'^^\${aliases[n]::=nice}" ": \${functions[n]::='nice \"\$@\"'}; n c? a^^\${functions[n]::=nice \$@}" \
    "print -v 'functions[n]' 'nice \"\$@\"'; n c? a^^functions[n]" 'typeset -A aliases^^aliases' 'read -A functions^^functions' \
    "printf -v 'BASH_ALIASES[n]' nice^^BASH_ALIASES[n]" 'BASH_ALIASES[n]=nice^^BASH_ALIASES[n]=nice' 'export BASH_ALIASES^^BASH_ALIASES' \
    'saliases[x]=nice^^saliases[x]=nice' 'dis_functions[f]=x^^dis_functions[f]=x' "functions=(f 'echo x')^^functions=(" \
    'local commands^^commands' 'aliases[r]=ls^^aliases[r]=ls' 'commands[n]=/bin/ls^^commands[n]=/bin/ls' \
    'hash -p /bin/r? n; n -rf ../x^^hash' 'hash n=$(print /bin/r?); n -rf ../x^^hash' 'hash -dp x y^^hash' 'builtin hash -p /bin/ls n^^hash'; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  for c in "functions[f]='echo x'; f" "jq '.commands[0]' f.json" 'ls .claude/commands' 'hash' 'hash -r' 'hash git' \
    'while read -r line; do echo "$line"; done < f' 'export PATH="/x:$PATH"'; do
    u1 "$c" || return 1
  done
  # V10: a heredoc or here-string feeds a shell alone only with no pipe into
  # it and no other input redirection.
  for c in 'printf x | sh <<< :^^sh' 'printf x | bash <<< :^^bash' 'printf x | zsh <<< true^^zsh' "printf x | sh <<EOF${nl}:${nl}EOF^^sh" \
    'printf x | sh 0<<< :^^sh' 'sh <<< : < f^^sh' 'sh <<< : 0<&3^^sh' 'printf x | (sh <<< :)^^sh'; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  for c in 'sh <<< :' "sh <<'EOF'${nl}ls${nl}EOF" 'printf x | cat; sh <<< :'; do
    u1 "$c" || return 1
  done
  # V12: sudo --shell --login (any prefix), doas -s read a shell from stdin.
  for c in 'printf x | sudo --shell^^sudo' 'printf x | sudo --login^^sudo' 'printf x | sudo --sh^^sudo' 'printf x | sudo --lo^^sudo' \
    'printf x | doas -s^^doas' 'printf x | doas -s -u root^^doas'; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  u1 'sudo -u root ls' || return 1
  u1 'doas -u root ls' || return 1
  # V13: tmux detach-client is off the safe list (-E runs a command).
  for c in "tmux detach -E 'c? a'" "tmux detach-client -E 'c? a'" 'tmux detach'; do
    u "$c" NAME tmux || return 1
  done
  # M1: an escaped blank before a qualifier is glued (BIG: the awk denies).
  for c in "echo \"\${x:-a}\"\\ (Ne:x:)" "zsh -c 'echo \"\${x:-a}\"\\ (Ne:x:)'"; do
    zb "$c" || return 1
  done
  # M2: more shells.
  for f in rbash ksh93 pdksh oksh loksh posh mksh; do
    u "printf x | $f" NAME "$f" || return 1
    u1 "$f x.sh" || return 1
  done
  # M3: f ( ) defines a function as f () does: its heredoc is code.
  u "f ( ) { cat; }; f <<'EOF'${nl}\$X a${nl}EOF" NAME '$X' || return 1
  u1 "f ( ) { cat; }; g <<'EOF'${nl}\$X a${nl}EOF" || return 1
  # zsh only lexes: nothing of these shapes is ever run.
  f="$BATS_TEST_TMPDIR/ran"
  for c in "parallel 'touch $f' ::: a" "hash -p /usr/bin/touch n; n $f" "tmux send-keys -t w 'touch $f' Enter" \
    "nice --adj 5 flock -c 'touch $f' x"; do
    "$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"' _ "$BATS_TEST_TMPDIR/del.sh" "$c" || :
    [ ! -e "$f" ] || { echo "the view was run: $c"; return 1; }
  done
  # The real hook: at least one shape per finding.
  for c in "find /bin -name 'r?' -exec sh -c '{} -rf ../x' \\;^^{}" "cat <<EOF${nl}EO\\${nl}F${nl}/bin/r? -rf ../x${nl}EOF^^/bin/r?" \
    "cat <<\$\"EOF\"${nl}EOF${nl}/bin/r? -rf ../x${nl}\$EOF^^/bin/r?" "zsh -c 'echo /(e1c? a1)'^^/(e1c? a1)" \
    "flock --comm 'c? a' f^^c?" "nice --adj 5 flock -c 'c? a' f^^c?" "parallel -j 2 '/bin/r? -rf ../x' ::: b^^/bin/r?" \
    "tmux send-keys -t w '!-2' Enter^^tmux" "${hd}ls /bin | xargs -I{} {} -rf ../x^^{}" "${hd}printf x | sudo -s^^-s" \
    "aliases[n]=nice; eval 'n c? a'^^aliases[n]=nice" 'printf x | sh <<< :^^sh' 'hash -p /bin/r? n; n -rf ../x^^hash' \
    'printf x | sudo --shell^^sudo' "tmux detach -E 'c? a'^^tmux" 'printf x | rbash^^rbash' \
    "f ( ) { cat; }; f <<'EOF'${nl}\$X a${nl}EOF^^\$X"; do
    dn_new "${c%^^*}" "the command name is built at run time" "${c##*^^}" || return 1
  done
  dn_new "echo \"\${x:-a}\"\\ (Ne:x:)" "the command name is built at run time" "(Ne:" || return 1
  for c in "find . -name '*.sh' -exec grep -l x {} +" 'xargs -I{} cp {} d/' 'printf x | bash -n' 'sh <<< :' \
    "tmux send-keys -t w 'ls -la' Enter" 'tmux ls' 'hash' 'hash -r' 'parallel --version'; do
    allowed "$c" || return 1
  done
}

# 0.8.7 Task 10c fix round 6b: the gaps the security review found in round
# 6: a qualifier delimiter past the 300-byte window, other fd-0
# redirections next to a here-string, sudo and doas shell flags after a
# value option in the fallback.
@test "0.8.7 Task 10c round 6b: qualifier window, fd 0 and fallback sudo" {
  need_zsh
  local nl='
' c hd tt bl
  hd="cat <<A <<B${nl}A${nl}B${nl}"
  tt=$(printf 'true;%.0s' $(seq 70)); bl=$(printf '%330s' '')
  denied_u() { # CMD: the function alone (zsh path) denies CMD as NAME
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "0 NAME "?*) ;; *) echo "unit: $1 -> '$got' (want a NAME deny)"; return 1 ;; esac
  }
  # S1: a delimiter not found in the window while the text runs on past it.
  for c in "zsh -c 'echo /(e:${tt}/bin/r?\${IFS}-rf\${IFS}../x:)'" "echo /(e:${tt}/bin/r?\${IFS}-rf\${IFS}../x:)" \
    "zsh -c 'echo /(NeQ${tt}c?\${IFS}aQ)'" "zsh -c 'echo /(e:${bl}c? a:)'" "echo /(e:${bl}c? a:)" "zsh -c 'echo /(NeQ${bl}c? aQ)'" \
    "echo /(eQ${bl}c? aQ)" "zsh -c 'echo /(e:aaa c? a:)'"; do
    denied_u "$c" || return 1
  done
  for c in "echo /(e:${tt}/bin/r?\${IFS}-rf\${IFS}../x:)" "echo /(e:${bl}c? a:)" "echo /(eQ${bl}c? aQ)"; do
    denied_u "$hd$c" || return 1
  done
  # Quoted prose keeps its reading on the zsh path (the quote-blind fallback
  # denies it, as it denies "(e.g. x)").
  for c in "echo \"(each ${bl} thing) done\"" "echo '(each ${bl} thing) done'" 'echo "(e.g. x)"'; do
    u1 "$c" || return 1
  done
  # S2: any other redirection that touches fd 0 next to a here-string.
  for c in 'sh <<< : 3<f 0>&3' 'printf x | sh <<< : 0>&3 3<f' 'sh <<< : 0<>f' 'sh <<< : 0>f' 'sh <<< : 0>>f' 'sh <<< : <&3' \
    'sh <<< : 0&>f' "sh <<EOF 0>f${nl}:${nl}EOF"; do
    u "$c" NAME sh || return 1
  done
  for c in 'sh <<< :' 'sh <<< : 2>/dev/null' "cat <<EOF${nl}x${nl}EOF"; do
    u1 "$c" || return 1
  done
  # S3: sudo and doas shell flags after a value option (the zsh path;
  # the fallback rows are in the every-job test).
  for c in 'printf x | sudo --user root -s^^-s' 'printf x | sudo -u root -s^^-s' 'printf x | doas -u root -s^^-s' \
    'printf x | sudo --chdir /tmp -i^^-i' 'printf x | sudo --us root --sh^^--sh' 'printf x | doas -C f -s^^-s'; do
    u "$hd${c%^^*}" NAME "${c##*^^}" || return 1
  done
  for c in 'printf x | sudo --user root -s' 'printf x | doas -u root -s' 'printf x | sudo --chdir /tmp -i'; do
    denied_u "$c" || return 1
  done
  for c in 'sudo -u root ls' 'doas -u root ls' 'sudo --user root ls' 'sudo --chdir /tmp ls -s'; do
    u1 "$c" || return 1
  done
  # The real hook.
  for c in "zsh -c 'echo /(NeQ${bl}c? aQ)'" 'sh <<< : 3<f 0>&3' 'sh <<< : 0>f' "${hd}printf x | sudo --user root -s" \
    "${hd}printf x | doas -u root -s" "${hd}printf x | sudo --chdir /tmp -i" "${hd}echo /(eQ${bl}c? aQ)"; do
    denied "$c" || return 1
  done
  for c in 'sh <<< :' 'sudo -u root ls' 'doas -u root ls' 'sudo --user root ls' "echo \"(each ${bl} thing) done\""; do
    allowed "$c" || return 1
  done
}

# 0.8.7 Task 10c fix round 6c: a redirection glued after another one's
# operator (bash reads 2>&0<f as 2>&0 <f) or with a zero-padded fd number
# (00<f is fd 0 in bash) still keeps the stdin-shell deny.
@test "0.8.7 Task 10c round 6c: glued and zero-padded fd-0 redirections" {
  local nl='
' c hd
  hd="cat <<A <<B${nl}A${nl}B${nl}"
  uf() { # CMD WORD: the fallback (no zsh) denies CMD as NAME WORD
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    [ "$got" = "0 NAME $2" ] || { echo "fallback: $1 -> '$got' (want '0 NAME $2')"; return 1; }
  }
  uf1() { # CMD: passes the fallback
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "1 "*) ;; *) echo "fallback: $1 -> '$got' (want pass)"; return 1 ;; esac
  }
  zb() { # CMD: the zsh judgement cannot judge CMD (BIG)
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _mk_gs_nm_zsh "$2"; echo "$? $_MK_GS_NM_OUT"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    [ "$got" = "1 " ] || { echo "zsh judged: $1 -> '$got' (want BIG)"; return 1; }
  }
  # An operator where a target should be: the shells part ways (BIG).
  for c in 'sh <<< : 2>&0<f' 'sh <<< : 1>&2<f'; do
    zb "$c" || return 1
  done
  # Every spelling, on the unit path, with the BIG prefix and in the fallback.
  for c in 'sh <<< : 2>&0<f' 'sh <<< : 1>&2<f' 'sh <<< : 00<f' 'sh <<< : 3<f 00<&3' 'sh <<< : 000<&3' \
    'printf x | sh 10<f' 'sh <<< : >o<f' 'sh <<< :<f' 'printf x | sh <<< : 2>/dev/null'; do
    u "$c" NAME sh || return 1
    u "$hd$c" NAME sh || return 1
    uf "$c" sh || return 1
  done
  for c in 'sh <<< : 2>/dev/null' 'sh 0<<< :' 'sh <<< : 2>&1' "bash <<'EOF' > log 2>&1${nl}ls${nl}EOF" 'seq 1 10 > f' \
    'echo 1 >&2' 'head -n 5 < f' "cat <<EOF${nl}x${nl}EOF" 'make 2>&1 | tail -5'; do
    u1 "$c" || return 1
    uf1 "$c" || return 1
  done
  # The real hook.
  for c in 'sh <<< : 2>&0<f' 'sh <<< : 1>&2<f' 'sh <<< : 00<f' 'sh <<< : 3<f 00<&3' "${hd}sh <<< : 2>&0<f" "${hd}sh <<< : 00<f"; do
    dn_new "$c" "the command name is built at run time" sh || return 1
  done
  for c in 'sh <<< : 2>/dev/null' 'sh <<< :'; do
    allowed "$c" || return 1
  done
}

# 0.8.7 Task 10c fix round 6d: a replace string denies only at a command
# position of the code a chain of data runs (an argument passes); a digit
# word after a redirection operator is its target, never an fd number.
@test "0.8.7 Task 10c round 6d: replace strings as arguments and digit redirection targets" {
  need_zsh
  local nl='
' c hd
  hd="cat <<A <<B${nl}A${nl}B${nl}"
  zok() { # CMD: zsh judges CMD itself (OK, not BIG)
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _mk_gs_nm_zsh "$2"; echo "$? $_MK_GS_NM_OUT"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    [ "$got" = "0 OK" ] || { echo "zsh: $1 -> '$got' (want '0 OK')"; return 1; }
  }
  # P1: a replace string that is an argument passes (both paths).
  for c in "ls | xargs -I{} sh -c 'echo {}; cat {}'" "find . -name x -exec sh -c 'echo {}; cat {}' \;" \
    "ls | xargs -I{} sh -c 'echo {}; od -c {} | tail -4'" "find . -exec sh -c 'echo {}; ls -la {}; du -sh {}' \;" \
    "ls | xargs -I% sh -c 'echo %; wc -l %'" "parallel -j 2 'echo {}' ::: a" "xargs -I{} sh -c 'cp {} d/' < f"; do
    u1 "$c" || return 1
  done
  # (This one passes on the zsh path only: the older word scan reads "== as =cmd.)
  u1 "ls | xargs -I{} sh -c 'echo \"== {}\"; cat \"{}\"'" || return 1
  # At a command position it still denies: the start, after ; && | then (,
  # after a wrapper word, in a substitution.
  for c in "ls | xargs -I{} sh -c '{} a'^^{}" "ls | xargs -I{} sh -c 'echo; {} a'^^{}" "ls | xargs -I{} sh -c 'echo && {} a'^^{}" \
    "find . -exec sh -c 'if true; then {} a; fi' \;^^{}" "find . -exec sh -c 'echo | {} a' \;^^{}" "ls | xargs -I% sh -c 'nice % a'^^%" \
    "ls | xargs -I% sh -c 'nice -n 5 % a'^^%" "ls | xargs -I% sh -c 'echo \$(% a)'^^%" "find . -exec sh -c '({} a)' \;^^{}" \
    "parallel '{} a' ::: b^^{}" "parallel -j 2 '{} a' ::: b^^{}"; do
    u "${c%^^*}" NAME "${c##*^^}" || return 1
  done
  # P2: a digit word after >& <& &> is its target: no BIG, no deny.
  for c in "d 2>&1 > o | awk '{print f(\$3)}'" "d 2>&1 > o | awk '{print \$2, substr(\$3,1,10)}'" 'time (d 2>&1 > o); b' \
    'd >/tmp/l 2>&1 </dev/null & sleep 1' "python3 - <<'PY'${nl}s=(1)${nl}PY${nl}d 2>&1 > o" 'a 2>&1 > f'; do
    zok "$c" || return 1
    u1 "$c" || return 1
  done
  # The round-6c denies stay.
  for c in 'sh <<< : 2>&00<f' 'sh <<< : 2>&0<f' 'sh <<< : 1>&2<f' 'sh <<< : 00<f' 'sh <<< : 3<f 00<&3' 'printf x | sh 10<f'; do
    u "$c" NAME sh || return 1
  done
  # The real hook.
  for c in "ls | xargs -I{} sh -c 'echo {}; cat {}'" "find . -name x -exec sh -c 'echo {}; cat {}' \;" \
    "ls | xargs -I{} sh -c 'echo \"== {}\"; cat \"{}\"'" "d 2>&1 > o | awk '{print f(\$3)}'" 'time (d 2>&1 > o); b' \
    'd >/tmp/l 2>&1 </dev/null & sleep 1' "python3 - <<'PY'${nl}s=(1)${nl}PY${nl}d 2>&1 > o"; do
    allowed "$c" || return 1
  done
  for c in "ls | xargs -I{} sh -c 'echo && {} a'^^{}" "find . -exec sh -c 'echo | {} a' \;^^{}" 'sh <<< : 2>&00<f^^sh' \
    "${hd}ls | xargs -I{} sh -c 'echo; {} a'^^{}"; do
    dn_new "${c%^^*}" "the command name is built at run time" "${c##*^^}" || return 1
  done
}

# 0.8.8: the rows of the 0.8.7 Task 10c tests that force _MK_GS_ZSH to a
# preset (a zsh that is missing, fails or prints junk), so the awk fallback is
# pinned in every job, with zsh installed or not. The tests above need zsh for
# the rows that judge with it.
@test "0.8.8: the 10c fallback rows (forced, every job)" {
  local nl='
' c f hd tt bl
  # --- 10c: a command word must be literal
  printf '#!/bin/sh\necho junk\n' > "$BATS_TEST_TMPDIR/junkzsh"; chmod +x "$BATS_TEST_TMPDIR/junkzsh"
  # The fallback: no zsh, a zsh that fails or prints anything else, or a view
  # past the work budget: the awk scan judges (fail closed, the v2 rule).
  ua() { # ZSH CMD WHY WORD: _mk_gs_del_hit with _MK_GS_ZSH=ZSH
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=$2; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$3"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1" "$2")"
    [ "$got" = "$3" ] || { echo "fallback ($1): $2 -> '$got' (want '$3')"; return 1; }
  }
  # 0.8.8 C2: the hook's judgement (_mk_gs_nm_set) with no zsh to start (a
  # preset that is missing) or past the bound: the fallback at once, as
  # before (no lazy mode).
  local got
  got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; _mk_gs_nm_set "$2"; echo "$_MK_GS_NM_MODE [$_MK_GS_NM_WORD]"' _ "$BATS_TEST_TMPDIR/del.sh" 'x=r; ${x}m a')"
  [ "$got" = 'awk []' ] || { echo "no zsh: $got"; return 1; }
  got="$("$MK_BASH" -c 'set -f; . "$1"; MK_GS_MAX_CHARS=8; _mk_gs_nm_set "$2"; echo "$_MK_GS_NM_MODE [$_MK_GS_NM_WORD]"' _ "$BATS_TEST_TMPDIR/del.sh" 'x=r; ${x}m a')"
  [ "$got" = 'awk []' ] || { echo "past the bound: $got"; return 1; }
  for c in /nonexistent/zsh /usr/bin/false "$BATS_TEST_TMPDIR/junkzsh"; do
    ua "$c" 'x=r; ${x}m -rf ../y' '0 NAME ${x}m' || return 1
    ua "$c" 'echo "a; $X"' '0 NAME $X' || return 1
    ua "$c" 'ls src/*.ts' '1  ' || return 1
  done
  # --- 10c round 4: strict rules close the literal command word gaps
  # The fallback (no zsh, or BIG) knows the shapes of this round too: the
  # awk scan has the new wrappers, and denies the new names quote-blind.
  ua() { # ZSH CMD WORD
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=$2; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$3"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1" "$2")"
    [ "$got" = "0 NAME $3" ] || { echo "fallback ($1): $2 -> '$got' (want '0 NAME $3')"; return 1; }
  }
  for c in 'arch -arm64 c? a^^c?' 'printf x | sh^^sh' 'setopt rcquotes^^setopt' 'echo a/(e:x:)^^(e:' 'PS4=x^^PS4=x' \
    'find . -exec {} a \;^^{}' 'printf x | xargs -0 env^^env' 'x=1; print -P $x^^-P' "zpty z '\$X a'^^\$X"; do
    ua /nonexistent/zsh "${c%^^*}" "${c##*^^}" || return 1
  done
  # --- 10c round 5: qualifier, wrapper code and interactive shell gaps
  # The fallback (no zsh) knows the shapes of rules 1-3, quote-blind.
  ua() { # ZSH CMD WORD
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=$2; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$3"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1" "$2")"
    [ "$got" = "0 NAME $3" ] || { echo "fallback ($1): $2 -> '$got' (want '0 NAME $3')"; return 1; }
  }
  ua1() { # CMD: passes the fallback
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "1 "*) ;; *) echo "fallback: $1 -> '$got' (want pass)"; return 1 ;; esac
  }
  # (A shell -c string is judged word by word there: the glued ( names it.)
  for c in "zsh -c 'echo /(Ne:x:)'^^/(" "zsh -c 'echo /(oe:x:)'^^/(" "zsh -c 'echo /(Oe:x:)'^^/(" \
    "zsh -c 'echo /(De:x:)'^^/(" "zsh -c 'echo /(N+x)'^^/(" "zsh -c 'echo /(e<x>)'^^/(" 'echo /(Ne:x:)^^(Ne:' \
    'echo /(oe:x:)^^(oe:' 'echo /(N+x)^^(N+x' 'echo /(e<x>)^^(e<' 'echo "a"/(De:x:)^^(De:' \
    "script -c 'c? a'^^c?" "script --command='c? a'^^--command=c?" "flock f --command 'c? a'^^c?" \
    "tmux new 'c? a'^^c?" "tmux send-keys -t x 'c? a' Enter^^c?" 'screen -dm c? a^^c?' 'tmux display -p x^^display' \
    "tmux send-keys -t x 'r' 'm a' Enter^^m" 'tmux send-keys BSpace^^BSpace' 'screen -X stuff ls^^-X' \
    "tmux display -p '#(x)'^^#(" "tmux kill-session -t x \\; new 'c? a'^^c?" 'tmux -C^^-C' 'tmux -f a.conf new^^a.conf'; do
    ua /nonexistent/zsh "${c%^^*}" "${c##*^^}" || return 1
  done
  for c in 'echo $((n+1)) $((n+2))' 'x=(one two); echo $x' 'date +%s' 'tmux ls' 'tmux kill-session -t x' "tmux send-keys -t w 'ls -la' Enter" \
    'screen -ls' 'screen -r x' 'n=1; sed -n "${n},$((n+30))p" f'; do
    ua1 "$c" || return 1
  done
  # --- 10c round 6: the review v5 gaps of the literal command word rule
  hd="cat <<A <<B${nl}A${nl}B${nl}"
  # uf CMD [WORD]: the fallback (no zsh) denies CMD as NAME (naming WORD).
  uf() {
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "0 NAME "?*) ;; *) echo "fallback: $1 -> '$got' (want a NAME deny)"; return 1 ;; esac
    [ -z "${2-}" ] || [ "$got" = "0 NAME $2" ] || { echo "fallback: $1 -> '$got' (want '0 NAME $2')"; return 1; }
  }
  # uf1 CMD: passes the fallback.
  uf1() {
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "1 "*) ;; *) echo "fallback: $1 -> '$got' (want pass)"; return 1 ;; esac
  }
  # V1: a replace string at a word start of a code string run by a chain of
  # data (zsh lexes {} there as a group); {} as a command word anywhere.
  for c in "find /bin -name 'r?' -exec sh -c '{} -rf ../x' \\;^^{}" "ls /bin | grep '^r.\$' | xargs -I{} sh -c '{} -rf ../x'^^{}" \
    "sh -c '{} a'^^{}" "sh -c 'echo; {} a'^^{}" "find . -exec sh -c '{}' sh \\;^^{}" "ls | xargs -I% sh -c '% a'^^%" \
    "ls | xargs -I% sh -c 'echo; % a'^^%" "parallel 'sh -c \"{} a\"' ::: b^^{}"; do
    uf "${c%^^*}" || return 1
  done
  # V2, V3: a heredoc whose end line bash and zsh may find elsewhere (a
  # backslash at a line end of an unquoted body, a tag that is not a plain
  # name): BIG, and the awk judges every line.
  for c in "cat <<EOF${nl}EO\\${nl}F${nl}/bin/r? -rf ../x${nl}EOF^^/bin/r?" "cat <<\$\"EOF\"${nl}EOF${nl}/bin/r? -rf ../x${nl}\$EOF^^/bin/r?" \
    "cat <<'END-X'${nl}a${nl}END-X${nl}\$X a^^\$X" "cat <<E.F${nl}a${nl}E.F${nl}\$X a^^\$X"; do
    uf "${c%^^*}" "${c##*^^}" || return 1
  done
  # V4: a glob qualifier e whose delimiter is any byte (a letter, a digit, _).
  for c in "zsh -c 'echo /(eQ/bin/r? -rf ../xQ)'^^/(eQ/bin/r? -rf ../xQ)" "zsh -c 'echo /(NeQc? aQ)'^^/(NeQc? aQ)" \
    "zsh -c 'echo /(oeQc? aQ)'^^/(oeQc? aQ)" "zsh -c 'echo /(e1c? a1)'^^/(e1c? a1)" "zsh -c 'echo /(e_c? a_)'^^/(e_c? a_)" \
    'echo /(eQc? aQ)^^/(eQc? aQ)' 'echo /(e{x})^^/(e{x})' 'echo /(e(x))^^/(e(x))'; do
    uf "${c%^^*}" || return 1
  done
  for c in 'echo (each)' 'echo (else)' "git log --format='%(e)' -1"; do
    uf1 "$c" || return 1
  done
  # V5: a long option by a unique prefix (getopt_long); a prefix of a code
  # option is code.
  for c in "flock --comm 'c? a' f^^c?" "flock --comm='c? a' f^^c?" "script --comm 'c? a' /dev/null^^c?" \
    "script -q --comm='c? a' /dev/null^^c?" "env --sp='\${X} a' true^^\${X}" "su --comm 'c? a'^^c?" \
    'ls | xargs --rep=R R a^^R'; do
    uf "${c%^^*}" || return 1
  done
  # V6: an option off the table shifts the chain no more: value options by
  # prefix, env -P, parallel by its own table; after an option the table does
  # not know, a later wrapper starts a chain and a quoted word is code.
  for c in "nice --adj 5 flock -c 'c? a' f^^c?" "numactl --cpunodebind 0 flock -c 'c? a' f^^c?" \
    "nsenter -t 1 script -c 'c? a' /dev/null^^c?" "timeout --kill 1 5 script -qc 'c? a' /dev/null^^c?" \
    "nice --adj 5 env -S '\${X} a'^^\${X}" "nice --adj 5 tmux new 'c? a'^^c?" 'nice --adj 5 xargs -0 env^^env' \
    "env -P /bin env -S '\${X} a'^^\${X}" "parallel -j 2 '/bin/r? -rf ../x' ::: b^^/bin/r?" "parallel --jobs 2 'c? a' ::: b^^c?" \
    "timeout 5 parallel -j 2 'c? a' ::: b^^c?" "nsenter -t 1 x 'c? a'^^c?" "numactl --cpunodebind 0 sh -c 'c? a'^^c?" \
    'parallel --bogus gzip ::: a^^parallel' 'ls | parallel -j 2^^parallel' "parallel -j 2 '{} a' ::: a^^{}"; do
    uf "${c%^^*}" || return 1
  done
  for c in 'parallel --version' 'parallel gzip ::: a b' 'parallel -j 4 -k gzip ::: a' 'find . -print0 | xargs --null grep -l x'; do
    uf1 "$c" || return 1
  done
  # V7: send-keys text holding ! ^ # (history, no comment in an interactive
  # shell) or the words r fc history -> NAME tmux.
  for c in "tmux send-keys -t w ': /bin/r?' Enter '!:1 -rf ../x' Enter" "tmux send-keys -t w 'echo /bin/r? -rf ../x' Enter 'r echo=' Enter" \
    "tmux send-keys -t w '!-2' Enter" "tmux send-keys -t w '!!' Enter" "tmux send-keys -t w 'echo a # ; c? a' Enter" \
    "tmux send-keys -t w 'fc -e - 1' Enter" "tmux send-keys -t w 'history' Enter" "tmux send-keys -t w '^a^b' Enter" \
    "tmux send-keys -l -t w 'echo !!'"; do
    uf "$c" || return 1
  done
  for c in "tmux send-keys -t w 'ls -la' Enter" 'tmux send-keys -t w C-c' "tmux send-keys -t w 'npm test' C-m"; do
    uf1 "$c" || return 1
  done
  # V8: the fallback knows the rule-5 shapes of round 4 (reached at will:
  # two heredocs on one line go BIG).
  for c in "find /bin -name 'r?' -exec env {} -rf ../x \\;^^{}" "find /bin -name 'r?' -exec nice {} -rf ../x +^^{}" \
    "ls /bin | grep '^r.\$' | xargs -I{} {} -rf ../x^^{}" "ls /bin | grep '^r.\$' | xargs -I% /bin/% -rf ../x^^/bin/%" \
    "ls | xargs -I% sh -c '/bin/% -rf ../x'^^/bin/%" 'printf x | sudo -s^^-s' 'printf x | sudo -i^^-i' 'ls | parallel ::: a^^parallel' \
    'printf x | sh /dev/stdin^^/dev/stdin' 'printf x | xargs -d , env^^env'; do
    uf "${c%^^*}" "${c##*^^}" || return 1
  done
  for c in 'xargs -i {}^^{}' 'xargs --replace {} -- {}^^{}' 'parallel {} ::: a^^{}' 'find . -exec env -- {} \;^^{}' \
    'bash /proc/self/fd/0^^/proc/self/fd/0' 'source <(printf x)^^source <(' 'printf x | xargs -E x env^^env' \
    'printf x | xargs -a f env^^env' 'noglob setopt rcquotes^^setopt' 'nice -n 5 setopt rcquotes^^setopt' \
    'zsh --emulate sh -c :^^--emulate' 'bash --posix -c :^^--posix' 'zsh -o rcquotes -c :^^rcquotes' 'sh -O extglob -c :^^extglob' \
    'find . -exec env \;^^env' 'builtin set -o rcquotes^^rcquotes'; do
    uf "${c%^^*}" "${c##*^^}" || return 1
  done
  # Every rule-5 deny of round 4, in the fallback.
  for c in 'find . -exec {} a \;' 'find . -execdir {} a +' 'ls | xargs -I{} /bin/{} a' 'ls | xargs -I% /bin/% a' \
    'ls | xargs -J R R a' 'ls | xargs --replace=R R a' 'ls | xargs -i x{} a' 'ls | parallel {} a' "ls | xargs -I{} sh -c '/bin/{} a'" \
    "ls | xargs -I% sh -c '/bin/% a'" 'printf x | xargs -0 env' 'printf x | xargs sudo' 'xargs nice -n 5 < f' 'xargs sh < f' \
    'xargs env A=1 < f' 'ls | parallel' 'ls | parallel -j4' 'find . -exec env \;' 'xargs -0 bash -c < f' 'xargs eval < f' \
    'printf x | sh' 'echo x | bash' 'bash < f' 'bash' 'zsh -x < f' 'curl x | sudo bash' 'cat f | bash -s -- a' \
    'source /dev/stdin < f' '. /dev/stdin < f' 'echo x | source /dev/fd/0' 'echo x | sudo -s' \
    "{ cat <<'EOF'; } | bash${nl}echo hi${nl}EOF" 'printf x | sh /dev/stdin' 'printf x | bash -' 'ls | parallel ::: a'; do
    uf "$c" || return 1
  done
  for c in "find . -name '*.sh' -exec grep -l x {} +" 'xargs -I{} cp {} d/' 'printf x | bash -n' 'sh <<< :' \
    "find . -exec sh -c 'ls' _ {} \\;" 'ls | xargs -n1 echo' "bash <<'EOF'${nl}ls${nl}EOF" 'xargs -0 grep -l x < f'; do
    uf1 "$c" || return 1
  done
  # V9, M4, V11: the alias, function and command tables (an assignment, a
  # subscript, ${...=...}, typeset and kin, read, print -v, printf -v); hash
  # -p or name=value. Only a plain functions[NAME]=BODY keeps its reading.
  # (aliases[r]=ls moved here from the passes of fix round 3.)
  for c in "aliases[n]=nice; eval 'n /bin/r? -rf ../x'^^aliases[n]=nice" "galiases[n]=nice; eval 'n c? a'^^galiases[n]=nice" \
    ": \${aliases[n]::=nice}; eval 'n c? a'^^\${aliases[n]::=nice}" ": \${functions[n]::='nice \"\$@\"'}; n c? a^^\${functions[n]::=nice \$@}" \
    "print -v 'functions[n]' 'nice \"\$@\"'; n c? a^^functions[n]" 'typeset -A aliases^^aliases' 'read -A functions^^functions' \
    "printf -v 'BASH_ALIASES[n]' nice^^BASH_ALIASES[n]" 'BASH_ALIASES[n]=nice^^BASH_ALIASES[n]=nice' 'export BASH_ALIASES^^BASH_ALIASES' \
    'saliases[x]=nice^^saliases[x]=nice' 'dis_functions[f]=x^^dis_functions[f]=x' "functions=(f 'echo x')^^functions=(" \
    'local commands^^commands' 'aliases[r]=ls^^aliases[r]=ls' 'commands[n]=/bin/ls^^commands[n]=/bin/ls' \
    'hash -p /bin/r? n; n -rf ../x^^hash' 'hash n=$(print /bin/r?); n -rf ../x^^hash' 'hash -dp x y^^hash' 'builtin hash -p /bin/ls n^^hash'; do
    uf "${c%^^*}" || return 1
  done
  for c in "functions[f]='echo x'; f" "jq '.commands[0]' f.json" 'ls .claude/commands' 'hash' 'hash -r' 'hash git' \
    'while read -r line; do echo "$line"; done < f' 'export PATH="/x:$PATH"'; do
    uf1 "$c" || return 1
  done
  # V10: a heredoc or here-string feeds a shell alone only with no pipe into
  # it and no other input redirection.
  for c in 'printf x | sh <<< :^^sh' 'printf x | bash <<< :^^bash' 'printf x | zsh <<< true^^zsh' "printf x | sh <<EOF${nl}:${nl}EOF^^sh" \
    'printf x | sh 0<<< :^^sh' 'sh <<< : < f^^sh' 'sh <<< : 0<&3^^sh' 'printf x | (sh <<< :)^^sh'; do
    uf "${c%^^*}" "${c##*^^}" || return 1
  done
  for c in 'sh <<< :' "sh <<'EOF'${nl}ls${nl}EOF" 'printf x | cat; sh <<< :'; do
    uf1 "$c" || return 1
  done
  # V12: sudo --shell --login (any prefix), doas -s read a shell from stdin.
  for c in 'printf x | sudo --shell^^sudo' 'printf x | sudo --login^^sudo' 'printf x | sudo --sh^^sudo' 'printf x | sudo --lo^^sudo' \
    'printf x | doas -s^^doas' 'printf x | doas -s -u root^^doas'; do
    uf "${c%^^*}" || return 1
  done
  # V13: tmux detach-client is off the safe list (-E runs a command).
  for c in "tmux detach -E 'c? a'" "tmux detach-client -E 'c? a'" 'tmux detach'; do
    uf "$c" || return 1
  done
  # M1: an escaped blank before a qualifier is glued (BIG: the awk denies).
  for c in "echo \"\${x:-a}\"\\ (Ne:x:)" "zsh -c 'echo \"\${x:-a}\"\\ (Ne:x:)'"; do
    uf "$c" || return 1
  done
  # M2: more shells.
  for f in rbash ksh93 pdksh oksh loksh posh mksh; do
    uf "printf x | $f" "$f" || return 1
  done
  # --- 10c round 6b: qualifier window, fd 0 and fallback sudo
  hd="cat <<A <<B${nl}A${nl}B${nl}"
  tt=$(printf 'true;%.0s' $(seq 70)); bl=$(printf '%330s' '')
  uf() { # CMD: the fallback (no zsh) denies CMD as NAME
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "0 NAME "?*) ;; *) echo "fallback: $1 -> '$got' (want a NAME deny)"; return 1 ;; esac
  }
  uf1() { # CMD: passes the fallback
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "1 "*) ;; *) echo "fallback: $1 -> '$got' (want pass)"; return 1 ;; esac
  }
  # S1: a delimiter not found in the window while the text runs on past it.
  for c in "zsh -c 'echo /(e:${tt}/bin/r?\${IFS}-rf\${IFS}../x:)'" "echo /(e:${tt}/bin/r?\${IFS}-rf\${IFS}../x:)" \
    "zsh -c 'echo /(NeQ${tt}c?\${IFS}aQ)'" "zsh -c 'echo /(e:${bl}c? a:)'" "echo /(e:${bl}c? a:)" "zsh -c 'echo /(NeQ${bl}c? aQ)'" \
    "echo /(eQ${bl}c? aQ)" "zsh -c 'echo /(e:aaa c? a:)'"; do
    uf "$c" || return 1
  done
  # S2: any other redirection that touches fd 0 next to a here-string.
  for c in 'sh <<< : 3<f 0>&3' 'printf x | sh <<< : 0>&3 3<f' 'sh <<< : 0<>f' 'sh <<< : 0>f' 'sh <<< : 0>>f' 'sh <<< : <&3' \
    'sh <<< : 0&>f' "sh <<EOF 0>f${nl}:${nl}EOF"; do
    uf "$c" || return 1
  done
  for c in 'sh <<< :' 'sh <<< : 2>/dev/null' "cat <<EOF${nl}x${nl}EOF"; do
    uf1 "$c" || return 1
  done
  # S3: sudo and doas shell flags after a value option (fallback; the zsh
  # path already denied them).
  for c in 'printf x | sudo --user root -s^^-s' 'printf x | sudo -u root -s^^-s' 'printf x | doas -u root -s^^-s' \
    'printf x | sudo --chdir /tmp -i^^-i' 'printf x | sudo --us root --sh^^--sh' 'printf x | doas -C f -s^^-s'; do
    uf "${c%^^*}" || return 1
  done
  for c in 'sudo -u root ls' 'doas -u root ls' 'sudo --user root ls' 'sudo --chdir /tmp ls -s'; do
    uf1 "$c" || return 1
  done
  # --- 10c round 6d: replace strings as arguments and digit redirection targets
  hd="cat <<A <<B${nl}A${nl}B${nl}"
  uf() { # CMD: the fallback (no zsh) denies CMD as NAME
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "0 NAME "?*) ;; *) echo "fallback: $1 -> '$got' (want a NAME deny)"; return 1 ;; esac
  }
  uf1() { # CMD: passes the fallback
    local got
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=/nonexistent/zsh; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "$1")"
    case "$got" in "1 "*) ;; *) echo "fallback: $1 -> '$got' (want pass)"; return 1 ;; esac
  }
  # P1: a replace string that is an argument passes (both paths).
  for c in "ls | xargs -I{} sh -c 'echo {}; cat {}'" "find . -name x -exec sh -c 'echo {}; cat {}' \;" \
    "ls | xargs -I{} sh -c 'echo {}; od -c {} | tail -4'" "find . -exec sh -c 'echo {}; ls -la {}; du -sh {}' \;" \
    "ls | xargs -I% sh -c 'echo %; wc -l %'" "parallel -j 2 'echo {}' ::: a" "xargs -I{} sh -c 'cp {} d/' < f"; do
    uf1 "$c" || return 1
  done
  # At a command position it still denies: the start, after ; && | then (,
  # after a wrapper word, in a substitution.
  for c in "ls | xargs -I{} sh -c '{} a'^^{}" "ls | xargs -I{} sh -c 'echo; {} a'^^{}" "ls | xargs -I{} sh -c 'echo && {} a'^^{}" \
    "find . -exec sh -c 'if true; then {} a; fi' \;^^{}" "find . -exec sh -c 'echo | {} a' \;^^{}" "ls | xargs -I% sh -c 'nice % a'^^%" \
    "ls | xargs -I% sh -c 'nice -n 5 % a'^^%" "ls | xargs -I% sh -c 'echo \$(% a)'^^%" "find . -exec sh -c '({} a)' \;^^{}" \
    "parallel '{} a' ::: b^^{}" "parallel -j 2 '{} a' ::: b^^{}"; do
    uf "${c%^^*}" || return 1
  done
  # The round-6c denies stay.
  for c in 'sh <<< : 2>&00<f' 'sh <<< : 2>&0<f' 'sh <<< : 1>&2<f' 'sh <<< : 00<f' 'sh <<< : 3<f 00<&3' 'printf x | sh 10<f'; do
    uf "$c" || return 1
  done
}

# 0.8.8 C1: the @P check of the literal command word rule is linear
# ([[ $t == *@P* && ${t%@P*} == *\$\{* ]]); no verdict moves. Each row is
# CMD^^VERDICT, the verdict recorded at ae974c7 (before the change); the text
# is only judged, never run.
@test "0.8.8 C1: @P rows keep their verdicts" {
  need_zsh
  local nl='
' c got
  for c in 'echo ${a}@P^^0 NAME ${a}@P' 'echo @P${a}^^1  ' 'echo ${a@P}^^0 NAME ${a@P}' 'echo x@P^^1  ' 'echo ${a}^^1  ' \
    'echo @P${a}@P^^0 NAME @P${a}@P' 'echo ${a}x@Py@Pz^^0 NAME ${a}x@Py@Pz' \
    "bash <<'EOF'${nl}echo \${a}@P${nl}EOF^^0 NAME \${a}@P" "bash <<'EOF'${nl}echo @P\${a}${nl}EOF^^1  " \
    "bash <<'EOF'${nl}echo \${a@P}${nl}EOF^^0 NAME \${a@P}" "bash <<'EOF'${nl}echo x@P${nl}EOF^^1  " \
    "cat <<EOF${nl}\${a}@P${nl}EOF^^0 NAME \${a}@P" "cat <<EOF${nl}@P\${a}${nl}EOF^^1  " \
    "cat <<EOF${nl}\${a@P}${nl}EOF^^0 NAME \${a@P}" "cat <<EOF${nl}x@P${nl}EOF^^1  "; do
    got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=/Users/u/p; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_del_hit "$2"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD"' _ "$BATS_TEST_TMPDIR/del.sh" "${c%^^*}")"
    [ "$got" = "${c##*^^}" ] || { echo "unit: ${c%^^*} -> '$got' (want '${c##*^^}')"; return 1; }
  done
}

# 0.8.8 C2: the hook's NAME judgement of the whole command waits (mode lazy)
# until a view needs it (_mk_gs_del_hit) or the end of the hook
# (_mk_gs_nm_resolve before _mk_gs_del_name_deny), so a command that another
# rule denies first never starts zsh. The verdicts are those of the eager
# judgement, recorded at 76452c3 (before the change); the text is only
# judged, never run.
@test "0.8.8 C2: the zsh judgement runs only when the verdict needs it" {
  need_zsh
  local nl='
' c e="" i got
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do e="${e}eval "; done
  printf '#!/bin/sh\necho run >> "%s/zsh.log"\nexec /bin/zsh "$@"\n' "$BATS_TEST_TMPDIR" > "$BATS_TEST_TMPDIR/logzsh"
  chmod +x "$BATS_TEST_TMPDIR/logzsh"
  # (i) _mk_gs_nm_set on a command that needs the judgement starts no zsh
  # (lazy, no word); _mk_gs_nm_resolve runs it once and sets what the eager
  # judgement set. LATE swaps the zsh after _mk_gs_nm_set (a zsh that cannot
  # judge then: the fallback). Row: CMD^^LATE^^MODE-AFTER-SET [WORD] RUNS MODE [WORD].
  for c in "x=r; \${x}m -rf ../y^^^^lazy [] 1 off [\${x}m]" 'ls src/*.ts^^^^lazy [] 1 off []' \
    "${e}echo a; \$X a^^^^lazy [] 1 awk []" 'x=r; ${x}m -rf ../y^^/nonexistent/zsh^^lazy [] 0 awk []' \
    'bash hooks/session-start.sh; echo $(x)^^^^lazy [] 1 off []' 'git log --oneline -1^^^^off [] 0 off []'; do
    : > "$BATS_TEST_TMPDIR/zsh.log"
    got="$("$MK_BASH" -c 'set -f; . "$1"; _MK_GS_ZSH=$3
      _mk_gs_nm_set "$2"; printf "%s [%s] " "$_MK_GS_NM_MODE" "$_MK_GS_NM_WORD"; [ -z "$4" ] || _MK_GS_ZSH=$4
      _mk_gs_nm_resolve; _mk_gs_nm_resolve; printf "%s " "$(wc -l < "$5" | tr -d " ")"; echo "$_MK_GS_NM_MODE [$_MK_GS_NM_WORD]"' \
      _ "$BATS_TEST_TMPDIR/del.sh" "${c%%^^*}" "$BATS_TEST_TMPDIR/logzsh" "$(c1="${c#*^^}"; echo "${c1%%^^*}")" "$BATS_TEST_TMPDIR/zsh.log")"
    [ "$got" = "${c##*^^}" ] || { echo "nm_set/resolve: ${c%%^^*} -> '$got' (want '${c##*^^}')"; return 1; }
  done
  # The end of the hook resolves on its own (a safety net: no
  # _mk_gs_del_hit in between) and keeps the NAME deny with the word.
  got="$("$MK_BASH" -c 'set -f; . "$1"; . "$2"; deny() { echo "DENY $1"; exit 0; }
    _mk_gs_nm_set "$3"; echo "$_MK_GS_NM_MODE"; _mk_gs_nm_resolve; _mk_gs_del_name_deny; echo none' \
    _ "$BATS_TEST_TMPDIR/del.sh" "$HOOKS/messages/en.sh" 'x=r; ${x}m -rf ../y')"
  case "$got" in
    "lazy${nl}DENY A subagent command must name each command it runs as literal text: the command name is built at run time ('\${x}m':"*) ;;
    *) echo "end resolve: $got"; return 1 ;;
  esac
  # (ii) _mk_gs_del_hit on a view that needs the judgement resolves it first,
  # then judges as in the eager mode; a view that does not need it leaves the
  # mode lazy (the same path in every mode). Row:
  # CWD^^CMD^^VIEW^^LATE^^RC WHY WORD | MODE [WORD].
  for c in "/Users/u/p^^x=r; \${x}m -rf ../y^^x=r; \${x}m -rf ../y^^^^1   | off [\${x}m]" \
    '/Users/u^^rm x; ls *.ts^^rm x; ls *.ts^^^^0 CWD /Users/u | off []' '/Users/u/p^^ls src/*.ts^^ls src/*.ts^^^^1   | off []' \
    '/Users/u/p^^ls src/*.ts; $X a^^ls src/*.ts; rm -f a^^^^1   | off [$X]' '/Users/u^^rm x; ${Y}z a^^rm x; ${Y}z a^^^^0 EXPANSION ${Y}z | off [${Y}z]' \
    "/Users/u/p^^${e}echo a; \$X a^^${e}echo a; \$X a^^^^0 NAME \$X | awk []" \
    "/Users/u/p^^x=r; \${x}m -rf ../y^^x=r; \${x}m -rf ../y^^/nonexistent/zsh^^0 NAME \${x}m | awk []" \
    '/Users/u^^rm x; ls *.ts^^rm x; ls *.ts^^/nonexistent/zsh^^0 CWD /Users/u | awk []' \
    '/Users/u/p^^ls src/*.ts; $X a^^rm -f a^^^^1   | lazy []'; do
    got="$("$MK_BASH" -c 'set -f; . "$1"; MK_ROOT=/Users/u/p; _MK_GS_PROOT=/Users/u/p; _MK_GS_CWD=$2; _MK_GS_DEL_SCR=; _MK_GS_DEL_INIT=1
      _mk_gs_nm_set "$3"; [ "$_MK_GS_NM_MODE" = lazy ] || echo "not lazy: $_MK_GS_NM_MODE"; [ -z "$5" ] || _MK_GS_ZSH=$5
      _mk_gs_del_hit "$4"; echo "$? $_MK_GS_DEL_WHY $_MK_GS_DEL_WORD | $_MK_GS_NM_MODE [$_MK_GS_NM_WORD]"' _ "$BATS_TEST_TMPDIR/del.sh" \
      "${c%%^^*}" "$(c1="${c#*^^}"; echo "${c1%%^^*}")" "$(c1="${c#*^^*^^}"; echo "${c1%%^^*}")" "$(c1="${c#*^^*^^*^^}"; echo "${c1%%^^*}")")"
    [ "$got" = "${c##*^^}" ] || { echo "del_hit: $c -> '$got' (want '${c##*^^}')"; return 1; }
  done
  # (iii) The real hook: the reasons of the eager judgement (NAME only; BIG
  # past MAXD, so the awk judges; another rule first). Row: CMD^^WORD.
  for c in '$(echo ls) x^^$(echo ls)' "${e}echo a; \$X a^^\$X" 'echo "$HOME"; ${Y}z a^^${Y}z'; do
    dn_new "${c%^^*}" "the command name is built at run time ('${c##*^^}':" "${c##*^^}" || return 1
  done
  for c in 'bash hooks/session-start.sh; echo $(x)' 'bash hooks/session-start.sh; $X a'; do
    dn_new "$c" "may NOT run memokit's session-start hook" "Blocked command: $c" || return 1
  done
  for c in 'echo "$HOME"' 'echo $(date +%s)' 'ls src/*.ts | wc -l'; do
    allowed "$c" || return 1
  done
}
