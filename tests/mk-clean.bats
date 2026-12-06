#!/usr/bin/env bats
load helpers

# bin/mk-clean (0.11.0): agent temp cleanup without approval. Fixture temp root
# through MEMOKIT_TEMP_ROOT (mk_temp_tree), the session through
# CLAUDE_CODE_SESSION_ID.
MKC="$MK_REPO/bin/mk-clean"

setup() {
  mk_temp_tree
  export CLAUDE_CODE_SESSION_ID="$TT_SID"
  OUT="$(mktemp -d "${MK_FIXTMP}/outside.XXXXXX")"
  OUT="$(cd -P "$OUT" && pwd -P)"
  printf 'keep' > "$OUT/precious"
}
teardown() { [ -n "${TROOT:-}" ] && rm -rf "$TROOT" "${OUT:-/nonexistent-x}"; return 0; }

mkc() { run "$MK_BASH" "$MKC" "$@"; }

@test "mk-clean: the script exists, is executable, bash 3.2 shebang" {
  [ -x "$MKC" ]
  [ "$(head -n 1 "$MKC")" = "#!/bin/bash" ]
}

@test "mk-clean: removes a nested path inside the scratchpad (exit 0)" {
  mkdir -p "$TT_SP/coder-x/a/b"; : > "$TT_SP/coder-x/a/b/f"
  mkc "$TT_SP/coder-x"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_SP/coder-x" ]
  [ -d "$TT_SP" ]
  # a nested target, not a direct child
  mkdir -p "$TT_SP/d/e/f"
  mkc "$TT_SP/d/e"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_SP/d/e" ] && [ -d "$TT_SP/d" ]
}

@test "mk-clean: chained use from bash and a variable path work" {
  mkdir -p "$TT_SP/one" "$TT_SP/two"
  run "$MK_BASH" -c "\"\$0\" '$TT_SP/one'; ls '$TT_SP' | grep -c two" "$MKC"
  [ "$status" -eq 0 ]
  [ "$output" = "1" ]
  [ ! -e "$TT_SP/one" ]
  run "$MK_BASH" -c "D='$TT_SP/two'; \"\$0\" \"\$D\" && echo after" "$MKC"
  [ "$status" -eq 0 ]
  [ "$output" = "after" ]
  [ ! -e "$TT_SP/two" ]
}

@test "mk-clean: an absent target is success" {
  mkc "$TT_SP/never-existed"
  [ "$status" -eq 0 ]
}

@test "mk-clean: a symlink in the scratchpad pointing outside is removed as a link, target intact" {
  mkdir -p "$OUT/tree"; : > "$OUT/tree/f"
  ln -s "$OUT/tree" "$TT_SP/lnk"
  mkc "$TT_SP/lnk"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_SP/lnk" ] && [ ! -L "$TT_SP/lnk" ]
  [ -f "$OUT/tree/f" ] && [ -f "$OUT/precious" ]
  # trailing slash must not follow the link either
  ln -s "$OUT/tree" "$TT_SP/lnk2"
  mkc "$TT_SP/lnk2/"
  [ ! -L "$TT_SP/lnk2" ]
  [ -f "$OUT/tree/f" ]
}

@test "mk-clean: a parent dir that is a symlink pointing outside is refused, nothing removed" {
  mkdir -p "$OUT/tree"; : > "$OUT/tree/f"
  ln -s "$OUT/tree" "$TT_SP/lnk"
  mkc "$TT_SP/lnk/f"
  [ "$status" -eq 1 ]
  [ -f "$OUT/tree/f" ]
  [[ "$output" == *"not agent temp"* ]] || { echo "$output"; false; }
}

@test "mk-clean: a parent symlink that stays inside the scratchpad is judged by its physical path" {
  mkdir -p "$TT_SP/real/inner"; : > "$TT_SP/real/inner/f"
  ln -s "$TT_SP/real" "$TT_SP/alias"
  mkc "$TT_SP/alias/inner"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_SP/real/inner" ]
}

@test "mk-clean: the scratchpad itself, the session dir, the project dir, the temp root are refused and intact" {
  : > "$TT_SP/stay"
  for t in "$TT_SP" "$TT_SP/" "$TT_SESS" "$TT_PROJ" "$TT_ROOT" "$TT_SP/." "$TT_SP/sub/.."; do
    mkc "$t"
    [ "$status" -eq 1 ] || { echo "$t -> $status $output"; false; }
    [ -f "$TT_SP/stay" ] && [ -d "$TT_SESS/tasks" ] || { echo "damaged by $t"; false; }
  done
}

@test "mk-clean: .. and . names are refused" {
  mkdir -p "$TT_SP/sub"; : > "$OUT/x"
  for t in ".." "." "$TT_SP/.." "$TT_SP/sub/.." "$TT_SP/../scratchpad/sub/.."; do
    mkc "$t"
    [ "$status" -eq 1 ] || { echo "$t -> $status $output"; false; }
  done
  [ -d "$TT_SP/sub" ] && [ -f "$OUT/x" ]
}

@test "mk-clean: another session's dir and its scratchpad are refused with the session id; intact" {
  OTHER="22222222-3333-4444-5555-666666666666"
  mkdir -p "$TT_PROJ/$OTHER/scratchpad/work"; : > "$TT_PROJ/$OTHER/scratchpad/work/f"
  chmod 700 "$TT_PROJ/$OTHER" "$TT_PROJ/$OTHER/scratchpad"
  for t in "$TT_PROJ/$OTHER" "$TT_PROJ/$OTHER/scratchpad" "$TT_PROJ/$OTHER/scratchpad/work" "$TT_PROJ/$OTHER/scratchpad/work/f" \
           "$TT_SP/../../$OTHER/scratchpad/work"; do
    mkc "$t"
    [ "$status" -eq 1 ] || { echo "$t -> $status $output"; false; }
    [[ "$output" == *"belongs to session $OTHER"* ]] || { echo "$t -> $output"; false; }
    [[ "$output" == *"do not retry and do not ask the user"* ]] || { echo "$output"; false; }
    [ -f "$TT_PROJ/$OTHER/scratchpad/work/f" ] || { echo "damaged by $t"; false; }
  done
}

@test "mk-clean: a symlink from our scratchpad into another session's scratchpad cannot reach it" {
  OTHER="22222222-3333-4444-5555-666666666666"
  mkdir -p "$TT_PROJ/$OTHER/scratchpad/work"; : > "$TT_PROJ/$OTHER/scratchpad/work/f"
  chmod 700 "$TT_PROJ/$OTHER" "$TT_PROJ/$OTHER/scratchpad"
  ln -s "$TT_PROJ/$OTHER/scratchpad" "$TT_SP/sneak"
  mkc "$TT_SP/sneak/work"
  [ "$status" -eq 1 ]
  [ -f "$TT_PROJ/$OTHER/scratchpad/work/f" ]
  mkc "$TT_SP/sneak/work/f"
  [ "$status" -eq 1 ]
  [ -f "$TT_PROJ/$OTHER/scratchpad/work/f" ]
}

@test "mk-clean: this session's tasks/ dir (inside the session, outside the scratchpad) is refused" {
  : > "$TT_SESS/tasks/t1"
  mkc "$TT_SESS/tasks/t1"
  [ "$status" -eq 1 ]
  [ -f "$TT_SESS/tasks/t1" ]
}

@test "mk-clean: a repo path and a plain outside path are refused: intact, message names the rule" {
  mkdir -p "$OUT/repo/.git"; : > "$OUT/repo/file"
  mkc "$OUT/repo/file"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not agent temp; leave it or ask the user"* ]] || { echo "$output"; false; }
  [ -f "$OUT/repo/file" ]
  mkc "$OUT/repo"
  [ "$status" -eq 1 ]
  [ -d "$OUT/repo/.git" ]
  mkc /
  [ "$status" -eq 1 ]
}

@test "mk-clean: a relative path resolves against cwd and is judged physically" {
  mkdir -p "$TT_SP/rel/x"
  run "$MK_BASH" -c "cd '$TT_SP' && \"\$0\" rel/x" "$MKC"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_SP/rel/x" ] && [ -d "$TT_SP/rel" ]
  run "$MK_BASH" -c "cd '$OUT' && \"\$0\" precious" "$MKC"
  [ "$status" -eq 1 ]
  [ -f "$OUT/precious" ]
}

@test "mk-clean: a name starting with a dash is a path, not an option, after --" {
  mkdir -p "$TT_SP/-rf"; : > "$TT_SP/-rf/f"
  run "$MK_BASH" -c "cd '$TT_SP' && \"\$0\" -- -rf" "$MKC"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_SP/-rf" ]
}

@test "mk-clean: empty or unset session id is exit 2 and removes nothing" {
  mkdir -p "$TT_SP/keep-me"
  CLAUDE_CODE_SESSION_ID="" mkc "$TT_SP/keep-me"
  [ "$status" -eq 2 ]
  [ -d "$TT_SP/keep-me" ]
  run env -u CLAUDE_CODE_SESSION_ID "$MK_BASH" "$MKC" "$TT_SP/keep-me"
  [ "$status" -eq 2 ]
  [ -d "$TT_SP/keep-me" ]
}

@test "mk-clean: an unknown session id (no scratchpad found) is exit 2, nothing removed" {
  mkdir -p "$TT_SP/keep-me"
  CLAUDE_CODE_SESSION_ID="99999999-2222-3333-4444-555555555555" mkc "$TT_SP/keep-me"
  [ "$status" -eq 2 ]
  [ -d "$TT_SP/keep-me" ]
}

@test "mk-clean: usage errors exit 2 (no path, unknown option)" {
  mkc
  [ "$status" -eq 2 ]
  mkc --bogus "$TT_SP/x"
  [ "$status" -eq 2 ]
  mkc --dry-run
  [ "$status" -eq 2 ]
}

@test "mk-clean: --dry-run removes nothing and says what it would remove" {
  mkdir -p "$TT_SP/d1"; : > "$TT_SP/d1/f"
  mkc --dry-run "$TT_SP/d1"
  [ "$status" -eq 0 ]
  [ -f "$TT_SP/d1/f" ]
  [[ "$output" == *"d1"* ]] || { echo "$output"; false; }
  mkc --dry-run "$OUT/precious"
  [ "$status" -eq 1 ]
  [ -f "$OUT/precious" ]
}

@test "mk-clean: mixed allowed and refused targets: exit 1, the allowed one is gone, the refused one intact" {
  mkdir -p "$TT_SP/ok1"
  mkc "$OUT/precious" "$TT_SP/ok1" "$TT_SP"
  [ "$status" -eq 1 ]
  [ ! -e "$TT_SP/ok1" ]
  [ -f "$OUT/precious" ] && [ -d "$TT_SP" ]
}

@test "mk-clean: a session dir or scratchpad that is a symlink makes everything refuse (exit 2)" {
  mkdir -p "$TT_SP/inner"
  mv "$TT_SP" "$TT_SESS/real-sp"
  ln -s "$TT_SESS/real-sp" "$TT_SP"
  mkc "$TT_SP/inner"
  [ "$status" -eq 2 ] || [ "$status" -eq 1 ]
  [ -d "$TT_SESS/real-sp/inner" ]
}

@test "mk-clean: a group- or world-writable scratchpad is refused (not private)" {
  mkdir -p "$TT_SP/inner"
  chmod 777 "$TT_SP"
  mkc "$TT_SP/inner"
  [ "$status" -ne 0 ]
  [ -d "$TT_SP/inner" ]
}

@test "review focus 1: cwd in another git worktree still finds the session scratchpad by id" {
  R="$(mktemp -d "${MK_FIXTMP}/repo.XXXXXX")"
  git -C "$R" init -q
  git -C "$R" -c user.email=t@t -c user.name=t commit -q --allow-empty -m i
  git -C "$R" worktree add -q "$R/wt" -b lane 2>/dev/null
  mkdir -p "$TT_SP/lane-scratch"; : > "$TT_SP/lane-scratch/f"
  run "$MK_BASH" -c "cd '$R/wt' && \"\$0\" '$TT_SP/lane-scratch'" "$MKC"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$TT_SP/lane-scratch" ]
  [ -d "$R/wt" ]
  rm -rf "$R"
}

@test "review focus 2: two sessions of one project: A's mk-clean never reaches B's scratchpad (and vice versa)" {
  SIDB="aaaaaaaa-2222-3333-4444-555555555555"
  SPB="$TT_PROJ/$SIDB/scratchpad"
  mkdir -p "$SPB/work" "$TT_SP/mine"; : > "$SPB/work/f"; : > "$TT_SP/mine/f"
  chmod 700 "$TT_PROJ/$SIDB" "$SPB"
  # A cleaning its own works; B untouched
  mkc "$TT_SP/mine"
  [ "$status" -eq 0 ] && [ ! -e "$TT_SP/mine" ]
  [ -f "$SPB/work/f" ]
  # A aiming at B in every spelling
  mkc "$SPB/work" "$SPB" "$TT_PROJ/$SIDB" "$TT_SP/../../$SIDB/scratchpad/work"
  [ "$status" -eq 1 ]
  [ -f "$SPB/work/f" ]
  # B's id: B's mk-clean cannot reach A's
  mkdir -p "$TT_SP/mine2"
  CLAUDE_CODE_SESSION_ID="$SIDB" mkc "$TT_SP/mine2"
  [ "$status" -eq 1 ]
  [ -d "$TT_SP/mine2" ]
  CLAUDE_CODE_SESSION_ID="$SIDB" mkc "$SPB/work"
  [ "$status" -eq 0 ]
  [ ! -e "$SPB/work" ]
}

@test "mk-clean: refusal lines are one English line each on stderr, nothing on stdout" {
  run "$MK_BASH" -c "\"\$0\" '$OUT/precious' 2>/dev/null" "$MKC"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run "$MK_BASH" -c "\"\$0\" '$OUT/precious' 2>&1 >/dev/null" "$MKC"
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == mk-clean:* ]] || { echo "$output"; false; }
}

@test "0.11.0: both scratch messages (en, tr) and the docs name mk-clean" {
  for f in en tr; do
    for k in CF_SCRATCH_HINT SS_SCRATCH_BLOCK; do
      line="$(grep "^MK_T_$k=" "$MK_REPO/hooks/messages/$f.sh")"
      case "$line" in *"mk-clean <"*) ;; *) echo "$f $k"; false ;; esac
    done
  done
  grep -qF 'mk-clean <scratchpad>/<role>-<slice>' "$MK_REPO/WORKING-MODEL.md"
  grep -qF 'mk-clean <scratchpad>/coder-<slice>' "$MK_REPO/agents/coder.md"
  grep -qF 'mk-clean <scratchpad>/reviewer-<slice>' "$MK_REPO/agents/reviewer.md"
  grep -qF 'bin/*' "$MK_REPO/.github/workflows/ci.yml"
}

# --- round 2 (run 20261127-1702): boundary, unresolvable parent, messages -------
@test "mk-clean: a sibling dir that only shares the scratchpad's name prefix is refused, intact" {
  mkdir -p "$TT_SESS/scratchpad2" "${TT_SP}x"
  : > "$TT_SESS/scratchpad2/f"; : > "${TT_SP}x/f"
  for t in "$TT_SESS/scratchpad2/f" "${TT_SP}x/f"; do
    mkc "$t"
    [ "$status" -eq 1 ] || { echo "$t -> $status $output"; false; }
    [ -f "$t" ] || { echo "damaged $t"; false; }
  done
}

@test "mk-clean: this session's own refusal says outside its scratchpad, not another session" {
  : > "$TT_SESS/tasks/t1"
  mkc "$TT_SESS/tasks/t1"
  [ "$status" -eq 1 ]
  [[ "$output" == *"inside this session but outside its scratchpad"* ]] || { echo "$output"; false; }
  [[ "$output" != *"belongs to session"* ]] || { echo "$output"; false; }
  OTHER="22222222-3333-4444-5555-666666666666"
  mkdir -p "$TT_PROJ/$OTHER"; chmod 700 "$TT_PROJ/$OTHER"
  mkc "$TT_PROJ/$OTHER/x"
  [[ "$output" == *"belongs to session $OTHER"* ]] || { echo "$output"; false; }
  [[ "$output" != *"inside this session"* ]] || { echo "$output"; false; }
}

@test "mk-clean: an existing parent that cannot be entered is refused (exit 1), never absent" {
  mkdir -p "$TT_SP/locked/sub"; : > "$TT_SP/locked/inner"
  chmod 600 "$TT_SP/locked"
  mkc "$TT_SP/locked/inner"
  chmod 700 "$TT_SP/locked"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ -f "$TT_SP/locked/inner" ]
  [[ "$output" == *"cannot resolve its parent"* ]] || { echo "$output"; false; }
  # a truly missing parent stays absent
  mkc "$TT_SP/no-such-dir/inner"
  [ "$status" -eq 0 ]
}

@test "mk-clean: a relative parent named - is a path, not OLDPWD" {
  mkdir -p "$TT_SP/-"; : > "$TT_SP/-/x"
  run "$MK_BASH" -c "cd '$TT_SP' && OLDPWD='$OUT' && export OLDPWD && \"\$0\" -- -/x; echo rc=\$?; [ -e '$TT_SP/-/x' ] && echo THERE" "$MKC"
  [[ "$output" == *"rc=0"* ]] && [[ "$output" != *THERE* ]] || { echo "$output"; false; }
  [ -f "$OUT/precious" ]
  mkdir -p "$TT_SP/-d"; : > "$TT_SP/-d/x"
  run "$MK_BASH" -c "cd '$TT_SP' && \"\$0\" -- -d/x" "$MKC"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_SP/-d/x" ]
}

# --- round 4 (run 20261127-1702): newline paths, --dry-run anywhere, rm failure ---
NL=$'\n'

@test "mk-clean: case A, a parent ending in a newline never removes its same-named sibling" {
  mkdir -p "$TT_SP/a${NL}" "$TT_SP/a"; : > "$TT_SP/a${NL}/x"; : > "$TT_SP/a/x"
  mkc "$TT_SP/a${NL}/x"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ -f "$TT_SP/a${NL}/x" ] && [ -f "$TT_SP/a/x" ]
}

@test "mk-clean: case B, a newline parent with no stripped sibling is refused, not reported absent" {
  mkdir -p "$TT_SP/a${NL}"; : > "$TT_SP/a${NL}/x"
  mkc "$TT_SP/a${NL}/x"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ -f "$TT_SP/a${NL}/x" ]
}

@test "mk-clean: case C, <session>/scratchpad<NL>/x is not taken for the scratchpad" {
  mkdir -p "$TT_SESS/scratchpad${NL}" "$TT_SP/x"; : > "$TT_SESS/scratchpad${NL}/x"; : > "$TT_SP/x/mine"
  mkc "$TT_SESS/scratchpad${NL}/x"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ -f "$TT_SESS/scratchpad${NL}/x" ] && [ -f "$TT_SP/x/mine" ]
}

@test "mk-clean: case E, a newline parent beside a symlink that leads out removes nothing outside" {
  mkdir -p "$OUT/o"; : > "$OUT/o/precious"
  ln -s "$OUT/o" "$TT_SP/q"; mkdir -p "$TT_SP/q${NL}"; : > "$TT_SP/q${NL}/precious"
  mkc "$TT_SP/q${NL}/precious"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ -f "$OUT/o/precious" ] && [ -f "$TT_SP/q${NL}/precious" ]
}

@test "mk-clean: a newline anywhere in a target is refused in one stderr line without the raw newline" {
  mkdir -p "$TT_SP/n"; : > "$TT_SP/n/a${NL}b"
  mkc "$TT_SP/n/a${NL}b"
  [ "$status" -eq 1 ]
  [ -f "$TT_SP/n/a${NL}b" ]
  [ "${#lines[@]}" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == *newline* ]] || { echo "$output"; false; }
}

@test "mk-clean: --dry-run after a path still means dry run; after -- it is a path" {
  mkdir -p "$TT_SP/d"; : > "$TT_SP/d/f"
  mkc "$TT_SP/d" --dry-run
  [ "$status" -eq 0 ] || { echo "$status $output"; false; }
  [ -f "$TT_SP/d/f" ]
  [[ "$output" == *"would remove $TT_SP/d"* ]] || { echo "$output"; false; }
  mkc --dry-run "$TT_SP/d" --dry-run
  [ "$status" -eq 0 ] && [ -f "$TT_SP/d/f" ]
  # after -- it is an ordinary (relative) path name
  : > "$TT_SP/--dry-run"
  run "$MK_BASH" -c "cd '$TT_SP' && \"\$0\" -- d --dry-run" "$MKC"
  [ "$status" -eq 0 ]
  [ ! -e "$TT_SP/d" ] && [ ! -e "$TT_SP/--dry-run" ]
}

@test "mk-clean: a failing rm gives exit 1 and the entry stays" {
  [ "$(id -u)" -ne 0 ] || skip "root can remove read-only entries"
  mkdir -p "$TT_SP/t/ro"; : > "$TT_SP/t/ro/f"
  chmod 500 "$TT_SP/t/ro"
  mkc "$TT_SP/t"
  chmod 700 "$TT_SP/t/ro"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ -f "$TT_SP/t/ro/f" ]
  [[ "$output" == *"could not remove it"* ]] || { echo "$output"; false; }
}

# --- round 6: the newline sentinel on the parent capture is the control here ----
@test "mk-clean: case F, a symlink to a newline-named dir beside a symlink that leads out removes nothing outside" {
  mkdir -p "$OUT/o"; : > "$OUT/o/precious"
  ln -s "$OUT/o" "$TT_SP/q"; mkdir -p "$TT_SP/q${NL}"; : > "$TT_SP/q${NL}/precious"
  ln -s "$TT_SP/q${NL}" "$TT_SP/alias"
  mkc "$TT_SP/alias/precious"
  [ -f "$OUT/o/precious" ] || { echo "outside file deleted: $status $output"; false; }
  [ ! -e "$TT_SP/q${NL}/precious" ] || [ "$status" -ne 0 ]
}

@test "mk-clean: case G, cwd named with a trailing newline and a relative name removes nothing outside" {
  mkdir -p "$OUT/o"; : > "$OUT/o/precious"
  ln -s "$OUT/o" "$TT_SP/q"; mkdir -p "$TT_SP/q${NL}"; : > "$TT_SP/q${NL}/precious"
  run "$MK_BASH" -c "cd \"\$1\" && \"\$0\" precious" "$MKC" "$TT_SP/q${NL}"
  [ -f "$OUT/o/precious" ] || { echo "outside file deleted: $status $output"; false; }
  [ ! -e "$TT_SP/q${NL}/precious" ] || [ "$status" -ne 0 ]
}

# --- 0.11.0 T5 (W1): a target of 1024 bytes or more is refused, not "absent" ---
# Same rule as the newline refusal: that argument is refused (exit 1, one stderr
# line, never echoed back), the other arguments of the call are still handled.
@test "mk-clean: an absolute target of 1024 bytes or more is refused, the other targets are still removed" {
  mkdir -p "$TT_SP/ok"; : > "$TT_SP/ok/f"
  long="$TT_SP/$(LC_ALL=C awk 'BEGIN{for(i=0;i<1100;i++)printf "a"}')"
  [ "$(LC_ALL=C; printf '%s' "$long" | wc -c | tr -d ' ')" -ge 1024 ]
  mkc "$long" "$TT_SP/ok"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ ! -e "$TT_SP/ok" ]
  [ "${#lines[@]}" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == *1024* ]] || { echo "$output"; false; }
  [[ "$output" != *aaaaaaaaaa* ]] || { echo "the long path was echoed"; false; }
}

@test "mk-clean: a relative target of 1024 bytes or more is refused too (bytes, not characters)" {
  mkdir -p "$TT_SP/ok"
  long="$(LC_ALL=C awk 'BEGIN{for(i=0;i<1024;i++)printf "b"}')"
  run "$MK_BASH" -c "cd '$TT_SP' && \"\$0\" '$long'" "$MKC"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  [ "${#lines[@]}" -eq 1 ] || { echo "$output"; false; }
  # a multibyte name: 400 characters of 3 bytes each is over the limit in bytes
  mb="$(LC_ALL=C awk 'BEGIN{for(i=0;i<400;i++)printf "\342\202\254"}')"
  run "$MK_BASH" -c "cd '$TT_SP' && \"\$0\" '$mb'" "$MKC"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
}

@test "mk-clean: a 1023-byte path under the scratchpad is still removed (when the file system can hold it)" {
  d="$TT_SP"
  # build nested 100-byte components with relative mkdir until the absolute path is 1023 bytes
  cd "$TT_SP"
  cur="$TT_SP"
  comp="$(LC_ALL=C awk 'BEGIN{for(i=0;i<100;i++)printf "c"}')"
  while [ $(( ${#cur} + 101 )) -lt 1023 ]; do
    mkdir "$comp" 2>/dev/null || skip "the file system cannot create a path this long"
    cd "$comp"; cur="$cur/$comp"
  done
  rest=$(( 1023 - ${#cur} - 1 ))
  last="$(LC_ALL=C awk -v n="$rest" 'BEGIN{for(i=0;i<n;i++)printf "z"}')"
  mkdir "$last" 2>/dev/null || skip "the file system cannot create a path this long"
  full="$cur/$last"
  [ "${#full}" -eq 1023 ]
  cd "$BATS_TEST_TMPDIR"
  mkc "$full"
  [ "$status" -eq 0 ] || { echo "$status $output"; false; }
  [ -z "$output" ]
  [ ! -e "$full" ] && [ -d "$TT_SP/$comp" ]
  [ -d "$d" ]
}

# --- 0.11.0 T5 round 2 (F1): a long RESOLVED path is refused too, not "absent" ---
# deep_dir DIR -- build nested directories under DIR (relative mkdir) so the
# absolute path is exactly 960 bytes whatever DIR's length is (100-byte
# components, the last one sized to land on 960, each <= 255 bytes); sets
# DEEP. A 100-byte name below it makes 1061 bytes, over the 1024 limit.
# Skips when the fs refuses.
deep_dir() {
  local comp cur n
  comp="$(LC_ALL=C awk 'BEGIN{for(i=0;i<100;i++)printf "c"}')"
  cur="$1"; cd "$1" || return 1
  while [ $(( 960 - ${#cur} )) -gt 256 ]; do
    mkdir "$comp" 2>/dev/null || skip "the file system cannot create a path this long"
    cd "$comp"; cur="$cur/$comp"
  done
  n=$(( 960 - ${#cur} - 1 ))
  comp="$(LC_ALL=C awk -v n="$n" 'BEGIN{for(i=0;i<n;i++)printf "d"}')"
  mkdir "$comp" 2>/dev/null || skip "the file system cannot create a path this long"
  cd "$comp"; cur="$cur/$comp"
  DEEP="$cur"
}

@test "mk-clean: a short relative name whose resolved path is 1024 bytes or more is refused, not absent" {
  deep_dir "$TT_SP"
  nm="$(LC_ALL=C awk 'BEGIN{for(i=0;i<100;i++)printf "n"}')"
  mkdir "$nm" 2>/dev/null || skip "the file system cannot create a path this long"
  : > "$nm/f"
  [ $(( ${#DEEP} + 1 + ${#nm} )) -ge 1024 ]
  run "$MK_BASH" -c "cd '$DEEP' && \"\$0\" '$nm'" "$MKC"
  cd "$BATS_TEST_TMPDIR"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  ( cd "$DEEP" && [ -f "$nm/f" ] )
  [ "${#lines[@]}" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == *1024* ]] || { echo "$output"; false; }
}

@test "mk-clean: a short argument through a symlinked parent whose physical path is 1024 bytes or more is refused" {
  deep_dir "$TT_SP"
  nm="$(LC_ALL=C awk 'BEGIN{for(i=0;i<100;i++)printf "n"}')"
  mkdir "$nm" 2>/dev/null || skip "the file system cannot create a path this long"
  : > "$nm/f"
  cd "$BATS_TEST_TMPDIR"
  ln -s "$DEEP" "$TT_SP/L"
  mkc "$TT_SP/L/$nm" "$TT_SP/L"
  [ "$status" -eq 1 ] || { echo "$status $output"; false; }
  ( cd "$DEEP" && [ -f "$nm/f" ] )
  [ ! -e "$TT_SP/L" ] && [ ! -L "$TT_SP/L" ]
  [ "${#lines[@]}" -eq 1 ] || { echo "$output"; false; }
}

# --- 0.11.6: the 2.1.337 scratchpad <root>/s/<12 digits>/scratchpad ---
# mk-clean has no payload: the transcript is
# $CLAUDE_CONFIG_DIR/projects/<slug>/<session id>.jsonl (the fixture's $TROOT).

@test "mk-clean: 2.1.337 layout, removes an entry of the recorded scratchpad" {
  mk_new_layout
  export CLAUDE_CONFIG_DIR="$TROOT"
  mkdir -p "$NSP/coder-x/a"; : > "$NSP/coder-x/a/f"
  mkc "$NSP/coder-x"
  [ "$status" -eq 0 ]
  [ ! -e "$NSP/coder-x" ] && [ -d "$NSP" ]
  mkdir -p "$NSP/d/e"
  mkc --dry-run "$NSP/d/e"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q "^would remove .*/d/e\$"
  [ -d "$NSP/d/e" ]
  # the scratchpad itself, the s dir, the old session dir and an unrelated s/<id>
  mkdir -p "$TT_ROOT/s/999999999999/scratchpad/y"
  for t in "$NSP" "$TT_ROOT/s" "$TT_ROOT/s/307635800244" "$TT_SESS" "$TT_ROOT/s/999999999999/scratchpad/y"; do
    mkc "$t"
    [ "$status" -eq 1 ] || { echo "$t -> $status $output"; false; }
  done
  [ -d "$TT_ROOT/s/999999999999/scratchpad/y" ]
  # a symlink inside it is unlinked, its target stays
  ln -s "$OUT" "$NSP/lnk"
  mkc "$NSP/lnk"
  [ "$status" -eq 0 ]
  [ ! -L "$NSP/lnk" ] && [ -f "$OUT/precious" ]
}

@test "mk-clean: 2.1.337 layout, a forged record or an unsafe chain removes nothing" {
  mk_new_layout
  export CLAUDE_CONFIG_DIR="$TROOT"
  good="$NSP"
  mkdir -p "$good/x"
  # a record naming something else: the old scratchpad is used, $good is foreign
  mk_sp_record "$TT_ROOT/s/30763580024/scratchpad"
  mkc "$good/x"
  [ "$status" -eq 1 ]; [ -d "$good/x" ]
  mk_sp_record "$OUT"
  mkc "$good/x"
  [ "$status" -eq 1 ]; [ -d "$good/x" ]
  # an unsafe mode on s or a symlinked scratchpad: nothing under it is removed
  mk_sp_record "$good"
  chmod 770 "$TT_ROOT/s"
  mkc "$good/x"
  [ "$status" -eq 1 ]; [ -d "$good/x" ]
  chmod 700 "$TT_ROOT/s"
  mkdir -p "$OUT/real-sp/x"; chmod 700 "$OUT/real-sp"
  mv "$good" "$good.orig"; ln -s "$OUT/real-sp" "$good"
  mkc "$good/x"
  [ "$status" -eq 1 ]; [ -d "$OUT/real-sp/x" ]
  rm "$good"; mv "$good.orig" "$good"
  # control
  mkc "$good/x"
  [ "$status" -eq 0 ]; [ ! -e "$good/x" ]
}

@test "mk-clean: with no record the old scratchpad still works, and a bare s/<id> is not scanned" {
  export CLAUDE_CONFIG_DIR="$TROOT"
  mkdir -p "$TT_ROOT/s/307635800244/scratchpad/x" "$TT_SP/y"
  chmod 700 "$TT_ROOT/s" "$TT_ROOT/s/307635800244" "$TT_ROOT/s/307635800244/scratchpad"
  mkc "$TT_SP/y"
  [ "$status" -eq 0 ]; [ ! -e "$TT_SP/y" ]
  mkc "$TT_ROOT/s/307635800244/scratchpad/x"
  [ "$status" -eq 1 ]; [ -d "$TT_ROOT/s/307635800244/scratchpad/x" ]
}
