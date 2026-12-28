#!/usr/bin/env bats
load helpers

ID=0a000000-0000-7000-8000-00000000c0de
KEY=claude-00000000c0de

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  STATE_SH="$MK_REPO/core/bin/memokit-state.sh"
}

mk_open() { run "$MK_BASH" "$STATE_SH" open --tool "${1:-claude}" --dir "$PROJ" --session "${2:-$ID}"; }
# begin [ARGS...] / check -- begin-write and verify for KEY.
begin() { run "$MK_BASH" "$STATE_SH" begin-write --dir "$PROJ" --key "$KEY" "$@"; }
check() { run "$MK_BASH" "$STATE_SH" verify --dir "$PROJ" --key "$KEY"; }
says() { printf '%s\n' "$output" | grep -qF -- "$1" || { echo "missing: $1"; echo "$output"; return 1; }; }
rc() { [ "$status" -eq "$1" ] || { echo "status $status, want $1: $output"; return 1; }; }
draft() { printf '%s\n' "$PROJ/.memokit/session/${1:-$KEY}.draft.md"; }
state_text() { printf '# STATE\nLeft by: %s · %s\nNext step: %s\n' "${2:-Claude Code}" "${3:-2026-12-23 10:15}" "$1"; }
# state NEXT [TOOL] [DATE] -- write a well-formed STATE as KEY's handoff does: to its draft.
state() { state_text "$@" > "$(draft)"; }
# direct NEXT [TOOL] [DATE] -- another session or a person writes docs/STATE.md itself.
direct() { state_text "$@" > "$PROJ/docs/STATE.md"; }
in_file() { grep -qF -- "$1" "$2" || { echo "$2 lacks: $1"; cat "$2"; return 1; }; }
record() { cat "$PROJ/.memokit/session/${1:-$KEY}"; }
# backups -- how many STATE backups there are.
backups() { find "$PROJ/.memokit/backup" -name 'STATE-*' 2>/dev/null | wc -l | tr -d ' '; }
newest() { find "$PROJ/.memokit/backup" -name 'STATE-*' | LC_ALL=C sort | tail -n1; }
# started -- a project that was opened and may write.
started() { mk_content_project; mk_open; rc 0; begin; rc 0; }
# fails TEXT... -- verify exits 6, one line per failed check.
fails() {
  check
  rc 6
  local t
  for t in "$@"; do says "$t"; done
  [ "${#lines[@]}" -eq $# ] || { echo "want $# lines: $output"; return 1; }
}
# fake_bin NAME BODY -- put a stand-in command first on PATH.
fake_bin() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n%s\n' "$2" > "$BATS_TEST_TMPDIR/bin/$1"
  chmod +x "$BATS_TEST_TMPDIR/bin/$1"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "clean write: open, begin-write, edit, verify" {
  mk_content_project
  cp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/before"
  mk_open
  begin
  rc 0
  [ "$(backups)" -eq 1 ]
  cmp "$(newest)" "$BATS_TEST_TMPDIR/before"
  case "$(newest)" in */STATE-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9].md) ;; *) false ;; esac
  state "yeni adım"
  check
  rc 0
  [ "$(record)" = "$(cksum < "$PROJ/docs/STATE.md")" ]
}

@test "second handoff in the same session passes" {
  started
  state one
  check
  rc 0
  begin
  rc 0
  state two
  check
  rc 0
  [ "$(backups)" -eq 2 ]
}

@test "two backups in one second get different names" {
  mk_content_project
  mk_open
  fake_bin date 'echo 20261223-101500'
  begin; rc 0
  begin; rc 0
  begin; rc 0
  [ -f "$PROJ/.memokit/backup/STATE-20261223-101500.md" ]
  [ -f "$PROJ/.memokit/backup/STATE-20261223-101500-2.md" ]
  [ -f "$PROJ/.memokit/backup/STATE-20261223-101500-3.md" ]
}

@test "21 backups -> 20 kept, oldest gone" {
  mk_content_project
  mk_open
  mkdir -p "$PROJ/.memokit/backup/init-20200101-000000"
  local i
  for i in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29; do
    printf 'x\n' > "$PROJ/.memokit/backup/STATE-202601$i-000000.md"
  done
  begin
  rc 0
  [ "$(backups)" -eq 20 ]
  [ ! -e "$PROJ/.memokit/backup/STATE-20260110-000000.md" ]
  [ -e "$PROJ/.memokit/backup/STATE-20260111-000000.md" ]
  [ -d "$PROJ/.memokit/backup/init-20200101-000000" ]
}

@test "within one second the higher suffix is the newer backup, and the new one stays" {
  mk_content_project
  mk_open
  mkdir -p "$PROJ/.memokit/backup"
  local i
  printf 'x\n' > "$PROJ/.memokit/backup/STATE-20261223-101500.md"
  for i in 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    printf 'x\n' > "$PROJ/.memokit/backup/STATE-20261223-101500-$i.md"
  done
  fake_bin date 'echo 20261223-101500'
  begin
  rc 0
  [ "$(backups)" -eq 20 ]
  [ ! -e "$PROJ/.memokit/backup/STATE-20261223-101500.md" ]
  [ -e "$PROJ/.memokit/backup/STATE-20261223-101500-2.md" ]
  cmp "$PROJ/.memokit/backup/STATE-20261223-101500-21.md" "$PROJ/docs/STATE.md"
}

@test "other tool changed STATE -> exit 5 and names Codex" {
  mk_content_project
  mk_open
  direct "codex işi" Codex
  begin
  rc 5
  says 'Left by: Codex · 2026-12-23 10:15'
  says "begin-write --dir '$PROJ' --key $KEY --merged"
  [ "$(backups)" -eq 0 ]
  check
  rc 6
  says 'begin-write'
}

@test "second session of the same tool -> exit 5" {
  mk_content_project
  mk_open claude aaaa1111
  mk_open claude bbbb2222
  KEY=claude-aaaa1111; begin; rc 0; state first; check; rc 0
  KEY=claude-bbbb2222; begin; rc 5
}

@test "no record -> exit 5" {
  mk_content_project
  begin
  rc 5
  says 'Left by: Claude Code · 2026-12-22 21:40'
  [ "$(backups)" -eq 0 ]
}

@test "the printed merge command runs as it is, also with an apostrophe in the path" {
  mk_content_project
  mv "$PROJ" "$PROJ it's"
  PROJ="$PROJ it's"
  begin
  rc 5
  local cmd
  cmd="$(printf '%s\n' "$output" | grep -e '--merged' | head -n1)"
  cmd="${cmd#*Run: }"
  run "$MK_BASH" -c "$cmd"
  rc 0
  [ "$(backups)" -eq 1 ]
}

@test "--merged backs up the other version byte for byte" {
  mk_content_project
  mk_open
  printf '# STATE\nLeft by: Codex · 2026-12-23 09:00\nNext step: ışık\r\n\n\nson satır, no newline' > "$PROJ/docs/STATE.md"
  cp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/other"
  begin --merged
  rc 0
  [ "$(backups)" -eq 1 ]
  cmp "$(newest)" "$BATS_TEST_TMPDIR/other"
  state merged
  check
  rc 0
}

@test "a refused begin-write cancels an earlier one" {
  started
  direct "codex işi" Codex
  begin
  rc 5
  check
  rc 6
  says 'begin-write'
}

@test "open cancels an earlier begin-write" {
  started
  direct "codex işi" Codex
  mk_open
  check
  rc 6
  says 'begin-write'
}

@test "no STATE at open: clean start without a backup" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  mk_open
  begin
  rc 0
  [ "$(backups)" -eq 0 ]
  state first
  check
  rc 0
}

@test "STATE removed since open -> exit 5" {
  mk_content_project
  mk_open
  rm "$PROJ/docs/STATE.md"
  begin
  rc 5
  [ "$(backups)" -eq 0 ]
}

@test "STATE that appeared since open -> exit 5" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  mk_open
  direct "codex işi" Codex
  begin
  rc 5
  says 'Left by: Codex'
}

@test "5120 bytes pass, 5121 bytes -> exit 6" {
  started
  state x
  local head_len
  head_len="$(wc -c < "$(draft)")"
  awk -v n=$((5120 - head_len)) 'BEGIN { for (i = 0; i < n; i++) printf "a" }' >> "$(draft)"
  [ "$(wc -c < "$(draft)")" -eq 5120 ]
  cp "$(draft)" "$BATS_TEST_TMPDIR/full"
  printf 'a' >> "$(draft)"
  fails '5121 bytes'
  cp "$BATS_TEST_TMPDIR/full" "$(draft)"
  check
  rc 0
}

@test "antigravity: a whole write with its key and Left by line" {
  mk_content_project
  mk_open antigravity
  [ "${lines[0]}" = "Session key: antigravity-00000000c0de" ] || { echo "$output"; false; }
  local KEY=antigravity-00000000c0de
  begin
  rc 0
  state "agy işi" Antigravity
  check
  rc 0
  says 'STATE verified'
  in_file 'Left by: Antigravity · 2026-12-23 10:15' "$PROJ/docs/STATE.md"
}

@test "antigravity handed off -> a claude session that has not read it gets exit 5" {
  mk_content_project
  mk_open claude aaaa1111; rc 0
  mk_open antigravity cccc4444; rc 0
  handoff antigravity-cccc4444 "agy işi" Antigravity
  local KEY=claude-aaaa1111
  begin
  rc 5
  says 'Left by: Antigravity · 2026-12-23 10:15'
}

@test "a refused Left by line names the three tools" {
  started
  printf '# STATE\nLeft by: Gemini · 2026-12-23 10:15\nNext step: x\n' > "$(draft)"
  fails 'line 2 must be: Left by: <Claude Code|Codex|Antigravity> · YYYY-MM-DD HH:MM'
}

@test "missing Next step line -> exit 6" {
  started
  printf '# STATE\nLeft by: Codex · 2026-12-23 10:15\n\nbody\n' > "$(draft)"
  fails 'line 3'
  printf '# STATE\nLeft by: Codex · 2026-12-23 10:15\nNext step:  \n' > "$(draft)"
  fails 'line 3'
}

@test "wrong title and Left by lines -> one line each" {
  started
  printf '# Durum\nLeft by: Gemini · 2026-12-23 10:15\nNext step: x\n' > "$(draft)"
  fails 'line 1' 'line 2'
  : > "$(draft)"
  fails 'line 1' 'line 2' 'line 3'
}

@test "the date must exist" {
  started
  local d
  for d in '2026-13-01 10:00' '2026-00-10 10:00' '2026-02-29 10:00' '2026-04-31 10:00' '2026-12-00 10:00' \
    '2026-12-01 24:00' '2026-12-01 10:60' '2100-02-29 10:00' '2026-1-01 10:00'; do
    state x Codex "$d"
    fails 'line 2'
  done
  for d in '2028-02-29 00:00' '2000-02-29 23:59' '2026-12-31 09:05'; do
    state x Codex "$d"
    check
    rc 0
    begin
    rc 0
  done
}

@test "verify without begin-write -> exit 6" {
  mk_content_project
  mk_open
  state x
  fails 'begin-write'
}

@test "a second verify needs a new begin-write" {
  started
  state x
  check
  rc 0
  fails 'begin-write'
}

@test "a draft written before begin-write is not verified" {
  mk_content_project
  mk_open
  state x
  cp "$(draft)" "$BATS_TEST_TMPDIR/early"
  begin; rc 0
  [ ! -e "$(draft)" ]
  cmp "$PROJ/.memokit/backup/$(draft_kept)" "$BATS_TEST_TMPDIR/early"
  fails "there is no draft at $(draft)"
}

@test "no draft after begin-write -> exit 6, one line with its path" {
  started
  fails "there is no draft at $(draft)"
}

@test "STATE gone after begin-write -> exit 6" {
  started
  state x
  rm "$PROJ/docs/STATE.md"
  fails 'does not exist'
}

@test "backup gone -> exit 6" {
  started
  state x
  rm "$(newest)"
  fails 'backup'
}

@test "backup that cannot be written -> exit 6, nothing marked" {
  mk_content_project
  mk_open
  printf 'x' > "$PROJ/.memokit/backup"
  begin
  rc 6
  says 'backup'
  state x
  check
  rc 6
  says 'begin-write'
}

@test "a copy that differs from STATE is not accepted as a backup" {
  mk_content_project
  mk_open
  fake_bin cp 'printf short > "$2"'
  begin
  rc 6
  run find "$PROJ/.memokit/backup" -type f
  [ -z "$output" ]
  [ ! -e "$PROJ/.memokit/session/$KEY.writing" ]
}

# outside_link PATH_IN_PROJ -- replace it with a link to an outside folder.
outside_link() {
  OUT="$BATS_TEST_TMPDIR/dış klasör"
  if [ -d "$PROJ/$1" ]; then mv "$PROJ/$1" "$OUT"; else mkdir -p "$OUT"; fi
  ln -s "$OUT" "$PROJ/$1"
  outside_sums > "$BATS_TEST_TMPDIR/outside"
}
outside_sums() { find "$OUT" -type f -exec cksum {} + | LC_ALL=C sort; }
outside_untouched() { outside_sums | cmp - "$BATS_TEST_TMPDIR/outside"; }

@test "linked .memokit/backup: nothing written through it" {
  mk_content_project
  mk_open
  outside_link .memokit/backup
  begin
  rc 6
  says 'link'
  outside_untouched
}

@test "linked .memokit/session: nothing written through it" {
  mk_content_project
  mkdir -p "$PROJ/.memokit"
  outside_link .memokit/session
  mk_open
  rc 0
  outside_untouched
  begin --merged
  rc 6
  says 'link'
  outside_untouched
  [ "$(backups)" -eq 0 ]
}

@test "linked .memokit: nothing written through it" {
  mk_content_project
  outside_link .memokit
  mk_open
  rc 3
  [ -z "$output" ]
  outside_untouched
  begin --merged
  rc 3
  says 'is a link'
  outside_untouched
  check
  rc 3
  says 'is a link'
  outside_untouched
}

@test "config.json linked to an own config: open stays silent, begin-write says why" {
  mk_content_project
  moved_out .memokit/config.json
  mk_open
  rc 3
  [ -z "$output" ]
  [ ! -e "$PROJ/.memokit/session" ]
  begin
  rc 3
  says 'is a link'
}

@test "a linked record file is never written through" {
  mk_content_project
  printf 'KEEP\n' > "$BATS_TEST_TMPDIR/keep"
  mkdir -p "$PROJ/.memokit/session"
  ln -s "$BATS_TEST_TMPDIR/keep" "$PROJ/.memokit/session/$KEY"
  mk_open
  rc 0
  [ "$(cat "$BATS_TEST_TMPDIR/keep")" = KEEP ]
}

@test "linked STATE: begin-write exits 5 and copies nothing" {
  mk_content_project
  printf 'GIZLI\n' > "$BATS_TEST_TMPDIR/private"
  rm "$PROJ/docs/STATE.md"
  ln -s "$BATS_TEST_TMPDIR/private" "$PROJ/docs/STATE.md"
  mk_open
  local flag
  for flag in '' --merged; do
    begin $flag
    rc 5
    says 'link'
    lacks "$output" GIZLI
  done
  [ "$(backups)" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/private")" = GIZLI ]
  check
  rc 6
  says 'link'
}

@test "linked docs without STATE: begin-write exits 5" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  outside_link docs
  mk_open
  says 'docs/ is a link'
  begin
  rc 5
  says 'link'
  begin --merged
  rc 5
}

@test "key outside the pattern -> exit 2" {
  mk_content_project
  local k
  for k in 'claude-../../x' 'gemini-abc' 'claude-' 'claude-abcdefghijklm' 'claude-ab c' $'claude-ab\ncd' 'claude-ş' ''; do
    KEY="$k"
    begin --merged
    rc 2
    check
    rc 2
  done
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "usage errors exit 2, not a content project exits 3, bad config exits 4" {
  mk_content_project
  run "$MK_BASH" "$STATE_SH" begin-write --key "$KEY"; rc 2
  run "$MK_BASH" "$STATE_SH" verify --dir "$PROJ"; rc 2
  run "$MK_BASH" "$STATE_SH" verify --dir "$PROJ" --key "$KEY" --merged; rc 2
  run "$MK_BASH" "$STATE_SH" begin-write --dir "$PROJ" --key; rc 2
  run "$MK_BASH" "$STATE_SH" begin-write --dir "$BATS_TEST_TMPDIR" --key "$KEY"; rc 3
  printf '{' > "$PROJ/.memokit/config.json"
  begin; rc 4
  check; rc 4
}

@test "works without git" {
  mk_content_project
  local bin c
  bin="$(path_without git)"
  for c in cp mv cmp; do ln -s "$(command -v "$c")" "$bin/$c"; done
  export PATH="$bin"
  mk_open; rc 0
  begin; rc 0
  state x
  check; rc 0
  lacks "$output" 'Uncommitted'
}

@test "git repo: dirty file listed, exit 0" {
  mk_content_project
  git -C "$PROJ" init -q
  printf 'x\n' > "$PROJ/kurgu notları.md"
  mk_open
  # another session's unfinished draft
  printf 'x\n' > "$(draft codex-zzz)"
  begin
  state x
  check
  rc 0
  says 'Uncommitted'
  says 'kurgu notları.md'
  lacks "$output" '.memokit/backup'
  lacks "$output" '.memokit/session'
  lacks "$output" 'draft.md'
}

# two -- a project opened by session A (claude) and session B (codex).
A=claude-aaaa1111
B=codex-bbbb2222
two() { mk_content_project; mk_open claude aaaa1111; rc 0; mk_open codex bbbb2222; rc 0; }
# as KEY COMMAND... -- run begin or check for that session.
as() { local KEY="$1"; shift; "$@"; }
# handoff KEY TEXT [TOOL] -- a whole begin-write, write, verify.
handoff() { as "$1" begin; rc 0; as "$1" state "$2" "${3:-}"; as "$1" check; rc 0; }
LAST=.memokit/backup/last-verified.md
# other_done -- verify of A refuses because of another session's handoff.
other_done() {
  as "$A" check
  rc 6
  says "docs/STATE.md changed since this session's begin-write"
  says "$(draft "$A")"
  says "begin-write --dir '$PROJ' --key $A --merged"
  [ "${#lines[@]}" -eq 1 ] || { echo "$output"; return 1; }
}
# draft_kept -- the backup name the output gives for the earlier draft.
draft_kept() {
  local name
  name="$(printf '%s\n' "$output" | sed -n 's|.*earlier draft is kept as \.memokit/backup/\([^;]*\);.*|\1|p')"
  [ -n "$name" ] || { echo "no backup of the draft named: $output" >&2; return 1; }
  printf '%s\n' "$name"
}
# reopen KEY -- open runs again for that session (after a compaction).
reopen() { mk_open "${1%-*}" "${1#*-}"; rc 0; }
# accept -- run the command the refusal printed.
accept() {
  local cmd
  cmd="$(printf '%s\n' "$output" | grep -e '--merged')"
  cmd="${cmd#*run: }"
  cmd="${cmd%, then write*}"
  run "$MK_BASH" -c "$cmd"
  rc 0
}
# kept TEXT -- some STATE backup (last-verified.md does not count) holds TEXT.
kept() { grep -rqF --include='STATE-*' -- "$1" "$PROJ/.memokit/backup" || { echo "lost: $1"; return 1; }; }

@test "a successful verify keeps a copy of STATE as last-verified.md" {
  started
  state x
  check
  rc 0
  cmp "$PROJ/$LAST" "$PROJ/docs/STATE.md"
}

@test "S1: both begin, B finishes, A finishes -> exit 6, B's text kept, way out works" {
  two
  as "$A" begin; rc 0
  as "$B" begin; rc 0
  as "$B" state "B işi" Codex; as "$B" check; rc 0
  as "$A" state "A işi"
  other_done
  grep -qF 'B işi' "$PROJ/$LAST"
  accept
  kept 'A işi'
  kept 'B işi'
  as "$A" state "A ve B birleşik"
  as "$A" check
  rc 0
  grep -qF 'birleşik' "$PROJ/$LAST"
  handoff "$A" sonraki
}

@test "S2: A is interrupted, B opens, begins and finishes, A continues -> exit 6" {
  mk_content_project
  mk_open claude aaaa1111; rc 0
  as "$A" begin; rc 0
  mk_open codex bbbb2222; rc 0
  handoff "$B" "B işi"
  as "$A" state "A işi"
  other_done
  grep -qF 'B işi' "$PROJ/$LAST"
}

@test "S3: B finishes between A's begin and verify, A wrote nothing -> exit 6, then verify asks for an edit" {
  two
  as "$A" begin; rc 0
  handoff "$B" "B işi"
  other_done
  accept
  as "$A" check
  rc 6
  says "there is no draft at $(draft "$A")"
  as "$A" state "A ve B birleşik"
  as "$A" check
  rc 0
}

@test "S7: handoffs one after another stay exit 0" {
  two
  handoff "$A" one
  handoff "$A" two
  mk_open codex bbbb2222; rc 0
  handoff "$B" three
  mk_open claude aaaa1111; rc 0
  handoff "$A" four
}


@test "last-verified.md is not counted or pruned as a backup" {
  started
  state x
  check
  rc 0
  local i
  for i in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29; do
    printf 'x\n' > "$PROJ/.memokit/backup/STATE-202601$i-000000.md"
  done
  begin
  rc 0
  [ "$(backups)" -eq 20 ]
  [ -f "$PROJ/$LAST" ]
}

@test "last-verified.md cannot be written -> exit 6, mark stays, a rerun works" {
  started
  local before
  before="$(record)"
  state x
  mkdir "$PROJ/$LAST"
  check
  rc 6
  says 'last-verified.md'
  [ "$before" = "$(record)" ]
  [ "$(record)" = "$(cksum < "$PROJ/docs/STATE.md")" ]
  [ -f "$PROJ/.memokit/session/$KEY.writing" ]
  [ -f "$(draft)" ]
  rmdir "$PROJ/$LAST"
  check
  rc 0
}

@test "a linked last-verified.md is not written through" {
  started
  printf 'KEEP\n' > "$BATS_TEST_TMPDIR/keep"
  ln -s "$BATS_TEST_TMPDIR/keep" "$PROJ/$LAST"
  state x
  check
  rc 6
  [ "$(cat "$BATS_TEST_TMPDIR/keep")" = KEEP ]
}

@test "verify of an unreadable STATE -> exit 6, one line, no shell errors" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  started
  state x
  chmod 000 "$PROJ/docs/STATE.md"
  fails 'docs/STATE.md cannot be read'
}

@test "git repo: secret files are not listed" {
  mk_content_project
  git -C "$PROJ" init -q
  mkdir -p "$PROJ/secrets" "$PROJ/a/secrets" "$PROJ/a/.env.d"
  printf 'x' > "$PROJ/secrets/README"
  git -C "$PROJ" add secrets/README
  local f
  for f in secrets/prod-api.key a/secrets/token .env a/.env.local a/.env.d/x server.pem a/b.key id_rsa a/id_ed25519 normal.txt; do
    printf 'x' > "$PROJ/$f"
  done
  git -C "$PROJ" add a/.env.local normal.txt
  mk_open
  begin
  state x
  check
  rc 0
  says 'normal.txt'
  for f in secrets .env server.pem b.key id_rsa id_ed25519; do lacks "$output" "$f"; done
}

# filtered -- a git project whose f.txt goes through the filter "evil" and looks
# touched, so "git status" has to run the filter to compare it.
filtered() {
  mk_content_project
  git -C "$PROJ" init -q
  printf 'one\n' > "$PROJ/f.txt"
  printf 'f.txt filter=evil\n' > "$PROJ/.gitattributes"
  git -C "$PROJ" add f.txt .gitattributes
  touch -t 200001010000 "$PROJ/f.txt"
  RAN="$BATS_TEST_TMPDIR/filter-ran"
}
# handoff_own -- open, begin-write, write and verify; verify must pass.
handoff_own() { mk_open; rc 0; begin; rc 0; state x; check; rc 0; says 'STATE verified'; }
# skipped -- the list was left out with one line and no filter ran.
skipped() {
  handoff_own
  says 'list of uncommitted files is skipped'
  says 'filter'
  lacks "$output" 'Uncommitted files'
  lacks "$output" 'f.txt'
  [ ! -e "$RAN" ]
}

@test "git repo: a clean filter of the repo config is not run, the list is skipped" {
  filtered
  git -C "$PROJ" config filter.evil.clean "touch '$RAN'; cat"
  skipped
}

@test "git repo: a process filter of the repo config is not run" {
  filtered
  git -C "$PROJ" config filter.evil.process "touch '$RAN'; false"
  skipped
}

@test "git repo: a filter in a file the repo config includes counts" {
  filtered
  git config -f "$PROJ/.git/extra" filter.evil.clean "touch '$RAN'; cat"
  git -C "$PROJ" config include.path extra
  skipped
}

@test "git repo: a filter of the worktree config counts" {
  filtered
  git -C "$PROJ" config extensions.worktreeConfig true
  git -C "$PROJ" config --worktree filter.evil.clean "touch '$RAN'; cat"
  skipped
}

@test "git repo: a filter of the user's global config keeps the list" {
  filtered
  git config --global filter.evil.clean "touch '$RAN'; cat"
  handoff_own
  says 'Uncommitted files'
  says 'f.txt'
  lacks "$output" 'skipped'
  [ -e "$RAN" ]
}

# The user's global git-lfs filter runs lfs.extension.<name>.clean of the repo
# config; a harmless global filter stands in for git-lfs here.
@test "git repo: a git-lfs extension command in the repo config skips the list" {
  filtered
  git config --global filter.evil.clean cat
  git -C "$PROJ" config lfs.extension.x.clean "touch '$RAN'; cat"
  skipped
  says 'git-lfs extension command'
}

@test "git repo: a git-lfs extension with an upper-case key skips the list" {
  filtered
  git config --global filter.evil.clean cat
  printf '[lfs "Extension.X"]\n\tclean = cat\n' >> "$PROJ/.git/config"
  skipped
}

@test "git repo: a git-lfs extension in the user's global config keeps the list" {
  filtered
  git config --global filter.evil.clean cat
  git config --global lfs.extension.x.clean cat
  handoff_own
  says 'Uncommitted files'
  says 'f.txt'
  lacks "$output" 'skipped'
}

@test "git repo: ordinary git-lfs keys in the repo config keep the list" {
  filtered
  git config --global filter.evil.clean cat
  git -C "$PROJ" config lfs.repositoryformatversion 0
  git -C "$PROJ" config lfs.https://example.test/info/lfs.access basic
  handoff_own
  says 'Uncommitted files'
  says 'f.txt'
  lacks "$output" 'skipped'
}

# git-lfs up to 3.7.1 reads the text of "git config -l": a line is a key up to "=".
@test "git repo: a git-lfs extension inside a value with a newline skips the list" {
  filtered
  git config --global filter.evil.clean cat
  printf '[a]\n\tb = "x\\nlfs.extension.x.clean=cat"\n' >> "$PROJ/.git/config"
  skipped
}

@test "git repo: a git-lfs extension inside a subsection name skips the list" {
  filtered
  git config --global filter.evil.clean cat
  printf '[lfs "extension.x.clean=cat "]\n\tfoo = y\n' >> "$PROJ/.git/config"
  skipped
}

@test "git repo: the git-lfs extension text in a global value keeps the list" {
  filtered
  git config --global filter.evil.clean cat
  git config --global a.b 'lfs.extension.x.clean=cat'
  handoff_own
  says 'Uncommitted files'
  says 'f.txt'
  lacks "$output" 'skipped'
}

@test "git repo: a filter in a submodule's config is not run" {
  filtered
  local sub="$PROJ/alt"
  git init -q "$sub"
  printf 'one\n' > "$sub/g.txt"
  printf 'g.txt filter=evil\n' > "$sub/.gitattributes"
  git -C "$sub" add -A
  git -C "$sub" -c user.name=t -c user.email=t@t commit -qm i
  git -C "$PROJ" add alt 2>/dev/null
  git -C "$sub" config filter.evil.clean "touch '$RAN'; cat"
  touch -t 200001010000 "$sub/g.txt"
  handoff_own
  says 'Uncommitted files'
  [ ! -e "$RAN" ]
}

# In a UTF-8 locale a regex does not match an invalid byte, so the test sets one.
@test "git repo: a filter whose name is not valid UTF-8 is not run in a UTF-8 locale" {
  local loc="" l name
  for l in en_US.UTF-8 C.UTF-8 C.utf8; do
    if locale -a 2>/dev/null | grep -qxF "$l"; then loc="$l"; break; fi
  done
  [ -n "$loc" ] || skip "locale -a lists no en_US.UTF-8, C.UTF-8 or C.utf8"
  filtered
  name="$(printf 'ev\377il')"
  printf 'f.txt filter=%s\n' "$name" > "$PROJ/.gitattributes"
  git -C "$PROJ" config "filter.$name.clean" "touch '$RAN'; cat"
  export LC_ALL="$loc"
  skipped
}

# blobless -- a partial clone whose index holds a rename, so status looks for a
# missing object.
blobless() {
  local src="$BATS_TEST_TMPDIR/src" blob
  git init -q "$src"
  printf 'one\ntwo\nthree\n' > "$src/f.txt"
  git -C "$src" add f.txt
  git -C "$src" -c user.name=t -c user.email=t@t commit -qm i
  git -C "$src" config uploadpack.allowFilter true
  mk_content_project
  git clone -q --filter=blob:none --no-checkout "file://$src" "$BATS_TEST_TMPDIR/pc" 2>/dev/null
  mv "$BATS_TEST_TMPDIR/pc/.git" "$PROJ/.git"
  git -C "$PROJ" read-tree HEAD
  blob="$(printf 'four\n' | git -C "$PROJ" hash-object -w --stdin)"
  git -C "$PROJ" update-index --force-remove f.txt
  git -C "$PROJ" update-index --add --cacheinfo "100644,$blob,g.txt"
}

# The missing object is fetched with the command the repo config names.
@test "git repo: status of a partial clone runs no fetch command" {
  blobless
  RAN="$BATS_TEST_TMPDIR/fetch-ran"
  git -C "$PROJ" config remote.origin.uploadpack "touch '$RAN'; false"
  handoff_own
  [ ! -e "$RAN" ]
}

# A started fetch reads fetch.bundleURI before any protocol is checked.
@test "git repo: status starts no fetch at all in a partial clone" {
  local v maj min
  v="$(git --version | awk '{ print $3 }')"
  IFS=. read -r maj min _ <<<"$v"
  [ "$maj" -gt 2 ] || [ "$min" -ge 45 ] || skip "git $v is older than 2.45: no GIT_NO_LAZY_FETCH"
  blobless
  git -C "$PROJ" config fetch.bundleURI http://127.0.0.1:9/x
  export GIT_TRACE="$BATS_TEST_TMPDIR/trace"
  handoff_own
  [ -s "$GIT_TRACE" ]
  lacks "$(cat "$GIT_TRACE")" ' fetch '
  lacks "$(cat "$GIT_TRACE")" 'remote-http'
}

@test "a zero-padded backup name of this second does not stop the backup" {
  mk_content_project
  mk_open
  mkdir -p "$PROJ/.memokit/backup"
  printf 'x\n' > "$PROJ/.memokit/backup/STATE-20261223-101500-08.md"
  printf 'x\n' > "$PROJ/.memokit/backup/STATE-20261223-101500.md"
  fake_bin date 'echo 20261223-101500'
  begin
  rc 0
  lacks "$output" 'value too great'
  cmp "$PROJ/.memokit/backup/STATE-20261223-101500-2.md" "$PROJ/docs/STATE.md"
  [ -f "$PROJ/.memokit/session/$KEY.writing" ]
}

@test "open between write and verify: the message says how to get out" {
  started
  state x
  mk_open
  begin
  rc 0
  check
  rc 6
  says "there is no draft at $(draft)"
  state x Codex "2026-12-23 10:16"
  check
  rc 0
}

@test "pruning leaves files the script did not name" {
  mk_content_project
  mk_open
  mkdir -p "$PROJ/.memokit/backup/STATE-20200101-000000.md"
  local i f
  for i in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29; do
    printf 'x\n' > "$PROJ/.memokit/backup/STATE-202612$i-000000.md"
  done
  for f in STATE-1-2.md STATE-2026-12-23.md STATE-20200101-000000-a.md; do
    printf 'x\n' > "$PROJ/.memokit/backup/$f"
  done
  begin
  rc 0
  [ "${#lines[@]}" -eq 2 ] || { echo "$output"; false; }
  for f in STATE-1-2.md STATE-2026-12-23.md STATE-20200101-000000-a.md; do
    [ -f "$PROJ/.memokit/backup/$f" ]
  done
  [ -d "$PROJ/.memokit/backup/STATE-20200101-000000.md" ]
  [ ! -e "$PROJ/.memokit/backup/STATE-20261210-000000.md" ]
}

@test "STATE deleted since open: the refusal says it is missing" {
  mk_content_project
  mk_open
  rm "$PROJ/docs/STATE.md"
  begin
  rc 5
  says 'docs/STATE.md is missing'
  says "$(draft)"
  lacks "$output" 'Read docs/STATE.md'
  lacks "$output" 'backs up'
  says "begin-write --dir '$PROJ' --key $KEY --merged"
}

# /etc/hosts is root's: -O follows the link, so no chown is needed.
@test "config.json of another user: begin-write and verify say why, open stays silent" {
  [ "$(id -u)" -ne 0 ] || skip "root owns /etc/hosts"
  mk_content_project
  rm "$PROJ/.memokit/config.json"
  ln -s /etc/hosts "$PROJ/.memokit/config.json"
  mk_open
  rc 3
  [ -z "$output" ]
  begin
  rc 3
  says 'belongs to another user'
  check
  rc 3
  says 'belongs to another user'
}

@test "a linked session folder: open removes no mark through it" {
  mk_content_project
  mkdir -p "$PROJ/.memokit"
  outside_link .memokit/session
  printf 'KEEP\n' > "$OUT/$KEY.writing"
  mk_open
  rc 0
  [ -f "$OUT/$KEY.writing" ]
  rm "$PROJ/.memokit/session"
  mv "$PROJ/.memokit" "$BATS_TEST_TMPDIR/gizli"
  mkdir -p "$BATS_TEST_TMPDIR/gizli/session"
  printf 'KEEP\n' > "$BATS_TEST_TMPDIR/gizli/session/$KEY.writing"
  ln -s "$BATS_TEST_TMPDIR/gizli" "$PROJ/.memokit"
  mk_open
  rc 3
  [ -f "$BATS_TEST_TMPDIR/gizli/session/$KEY.writing" ]
}

# moved_out PATH_IN_PROJ -- move it outside the project and link to it.
moved_out() {
  mv "$PROJ/$1" "$BATS_TEST_TMPDIR/moved"
  ln -s "$BATS_TEST_TMPDIR/moved" "$PROJ/$1"
}

@test "verify takes no mark through a linked .memokit" {
  started
  state x
  moved_out .memokit
  check
  rc 3
  says 'is a link'
  [ -f "$BATS_TEST_TMPDIR/moved/session/$KEY.writing" ]
}

@test "verify takes no mark through a linked session folder" {
  started
  state x
  moved_out .memokit/session
  fails 'begin-write has not run'
}

@test "verify takes no linked mark" {
  started
  state x
  moved_out ".memokit/session/$KEY.writing"
  fails 'begin-write has not run'
}

@test "verify takes no backup through a linked folder" {
  started
  state x
  moved_out .memokit/backup
  fails 'backup of the earlier STATE.md is missing'
}

@test "a Left by line that is too long is not repeated" {
  mk_content_project
  mk_open
  printf '# STATE\nLeft by: %0250d\n' 0 > "$PROJ/docs/STATE.md"
  begin
  rc 5
  says 'Left by: (not recorded in docs/STATE.md)'
}

@test "control characters in the Left by line are blanked" {
  mk_content_project
  mk_open
  printf '# STATE\nLeft by: a\033[31mb\n' > "$PROJ/docs/STATE.md"
  begin
  rc 5
  says 'Left by: a [31mb'
}

@test "git repo: at most 20 uncommitted lines" {
  started
  git -C "$PROJ" init -q
  local i
  for i in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do
    printf 'x' > "$PROJ/file$i"
  done
  state x
  check
  rc 0
  [ "$(printf '%s\n' "$output" | grep -c '^??')" -eq 20 ]
  says ' more)'
}

@test "begin-write of an unreadable STATE -> exit 6" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  mk_content_project
  mk_open
  chmod 000 "$PROJ/docs/STATE.md"
  begin --merged
  rc 6
  says 'cannot be read'
  [ ! -e "$PROJ/.memokit/session/$KEY.writing" ]
}

@test "a folder in place of the record or the mark -> exit 6" {
  mk_content_project
  mk_open
  mkdir "$PROJ/.memokit/session/$KEY.writing"
  begin
  rc 6
  says '.memokit/session'
  rmdir "$PROJ/.memokit/session/$KEY.writing"
  begin
  rc 0
  state x
  rm "$PROJ/.memokit/session/$KEY"
  mkdir "$PROJ/.memokit/session/$KEY"
  check
  rc 6
  says '.memokit/session'
}

# b_done -- A and B begin, B finishes.
b_done() {
  two
  as "$A" begin; rc 0
  as "$B" begin; rc 0
  as "$B" state "B işi" Codex; as "$B" check; rc 0
}
# behind -- then A writes its draft and stops before verify.
behind() { b_done; as "$A" state "A işi"; }
# overwritten -- then A writes docs/STATE.md itself and stops.
overwritten() { b_done; direct "A işi"; }

@test "L1: a third session's handoff does not lose B's version" {
  overwritten
  mk_open claude cccc3333; rc 0
  as claude-cccc3333 begin; rc 0
  says 'last verified STATE kept as .memokit/backup/STATE-'
  as claude-cccc3333 state "C işi"
  as claude-cccc3333 check; rc 0
  kept 'A işi'
  kept 'B işi'
}

@test "L2: after a compaction, begin-write and verify keep B's version" {
  overwritten
  mk_open claude aaaa1111; rc 0
  as "$A" begin; rc 0
  says 'last verified STATE kept as .memokit/backup/STATE-'
  as "$A" check; rc 6
  as "$A" state "A işi" Codex "2026-12-23 10:16"
  as "$A" check; rc 0
  kept 'B işi'
}

@test "L3: --merged without a merge does not pass verify" {
  behind
  other_done
  accept
  as "$A" check
  rc 6
  says "there is no draft at $(draft "$A")"
  kept 'B işi'
}

@test "the other session's refusal names both files and the order of the steps" {
  behind
  as "$A" check
  rc 6
  says "docs/STATE.md"
  says "$(draft "$A")"
  says '--merged, then write the merge of the two to that file, then run verify again'
}

@test "STATE missing: begin-write --merged still keeps the last verified version" {
  behind
  rm "$PROJ/docs/STATE.md"
  as "$A" begin --merged; rc 0
  kept 'B işi'
}

@test "the two new backups are not pruned" {
  overwritten
  local i
  for i in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29; do
    printf 'x\n' > "$PROJ/.memokit/backup/STATE-209901$i-000000.md"
  done
  as "$A" begin --merged; rc 0
  [ "$(backups)" -eq 20 ]
  kept 'A işi'
  kept 'B işi'
}

@test "the last verified version cannot be copied -> exit 6, nothing marked" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  behind
  chmod 000 "$PROJ/$LAST"
  as "$A" begin --merged
  rc 6
  says 'backup'
  [ ! -e "$PROJ/.memokit/session/$A.writing" ]
}

@test "handoffs one after another make one backup each" {
  two
  handoff "$A" one
  handoff "$A" two
  mk_open codex bbbb2222; rc 0
  handoff "$B" three
  [ "$(backups)" -eq 3 ]
}

@test "the record cannot be written -> last-verified.md untouched, a rerun passes" {
  started
  state one
  check
  rc 0
  cp "$PROJ/$LAST" "$BATS_TEST_TMPDIR/last"
  begin; rc 0
  state two
  rm "$PROJ/.memokit/session/$KEY"
  mkdir "$PROJ/.memokit/session/$KEY"
  check
  rc 6
  says '.memokit/session'
  cmp "$PROJ/$LAST" "$BATS_TEST_TMPDIR/last"
  rmdir "$PROJ/.memokit/session/$KEY"
  check
  rc 0
  cmp "$PROJ/$LAST" "$PROJ/docs/STATE.md"
}

# both_write FIRST SECOND -- B8-1: two sessions begin, FIRST writes, SECOND
# writes, FIRST verifies, then SECOND.
both_write() {
  local one="$1" other="$2"
  as "$one" begin; rc 0
  as "$other" begin; rc 0
  as "$one" state "birinci metin"
  as "$other" state "ikinci metin"
  as "$one" check; rc 0
  in_file 'birinci metin' "$PROJ/docs/STATE.md"
  as "$other" check; rc 6
  says "docs/STATE.md changed since this session's begin-write"
  says "$(draft "$other")"
  in_file 'birinci metin' "$PROJ/docs/STATE.md"
  in_file 'ikinci metin' "$(draft "$other")"
  accept
  as "$other" state "birinci metin ve ikinci metin"
  as "$other" check; rc 0
  in_file 'birinci metin ve ikinci metin' "$PROJ/docs/STATE.md"
}

@test "B8-1: claude and codex both write, claude wrote and verified first" {
  two
  both_write "$A" "$B"
}

@test "B8-1: claude and codex both write, codex wrote and verified first" {
  two
  both_write "$B" "$A"
}

# one_tool -- two sessions of the same tool.
one_tool() { mk_content_project; mk_open claude aaaa1111; rc 0; mk_open claude cccc3333; rc 0; }

@test "B8-1: two sessions of one tool, the first wrote and verified first" {
  one_tool
  both_write "$A" claude-cccc3333
}

@test "B8-1: two sessions of one tool, the second wrote and verified first" {
  one_tool
  both_write claude-cccc3333 "$A"
}

@test "begin-write names the draft and moves one that is there into a backup" {
  mk_content_project
  mk_open
  state "yarım"
  cp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  begin; rc 0
  says "write STATE to $(draft)"
  says 'never to docs/STATE.md'
  says 'docs/STATE.md may be newer'
  [ ! -e "$(draft)" ]
  cmp "$PROJ/.memokit/backup/$(draft_kept)" "$BATS_TEST_TMPDIR/draft"
}

@test "begin-write without a STATE names the draft's backup and does not say STATE is newer" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  mk_open
  state "yarım"
  cp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  begin; rc 0
  cmp "$PROJ/.memokit/backup/$(draft_kept)" "$BATS_TEST_TMPDIR/draft"
  says 'carries over what is still true'
  lacks "$output" 'may be newer'
}

@test "a draft that cannot be removed -> exit 6, its backup is named, no mark" {
  mk_content_project
  mk_open
  state "yarım"
  cp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  fake_bin rm 'case "$*" in *.draft.md) exit 1 ;; esac
exec /bin/rm "$@"'
  begin
  rc 6
  says 'cannot remove'
  cmp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  cmp "$PROJ/.memokit/backup/$(draft_kept)" "$BATS_TEST_TMPDIR/draft"
  [ ! -e "$PROJ/.memokit/session/$KEY.writing" ]
}

@test "a successful verify leaves no draft and no mark" {
  started
  state x
  cp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  check; rc 0
  cmp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/draft"
  [ ! -e "$(draft)" ]
  [ ! -e "$PROJ/.memokit/session/$KEY.writing" ]
}

@test "an interrupted handoff leaves STATE; the other tool opens with the last good one" {
  two
  handoff "$A" "son iyi adım"
  cp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/good"
  as "$A" begin; rc 0
  printf '# STATE\nLeft by: Cla' > "$(draft "$A")"
  mk_open codex bbbb2222; rc 0
  says 'Next step: son iyi adım'
  [ "$(printf '%s\n' "$output" | grep -cx 'Left by: Cla')" -eq 0 ]
  cmp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/good"
}

@test "a hand edit during a handoff -> exit 6, the edit is kept" {
  started
  state "oturum"
  printf 'elle eklenen satır\n' >> "$PROJ/docs/STATE.md"
  fails "docs/STATE.md changed since this session's begin-write"
  in_file 'elle eklenen satır' "$PROJ/docs/STATE.md"
  in_file 'oturum' "$(draft)"
}

@test "STATE written directly instead of the draft -> one line with the draft path" {
  started
  direct "doğrudan"
  fails "docs/STATE.md changed since this session's begin-write"
  says "there is no draft at $(draft)"
  accept_own
  state "doğrudan ve birleşik"
  check; rc 0
  kept 'doğrudan'
}

# accept_own -- accept for the KEY of the test.
accept_own() { accept; }

@test "a change of STATE during verify itself is not overwritten" {
  started
  state "oturum"
  fake_bin mv '/bin/mv "$@" || exit 1
case "$*" in *last-verified.md) printf "araya giren\n" > "$MK_EDIT" ;; esac'
  export MK_EDIT="$PROJ/docs/STATE.md"
  check
  rc 6
  says "docs/STATE.md changed since this session's begin-write"
  [ "$(cat "$PROJ/docs/STATE.md")" = 'araya giren' ]
  in_file 'oturum' "$(draft)"
}

@test "the rename fails -> exit 6, STATE and draft whole, verify and begin-write work again" {
  started
  local before
  before="$(record)"
  state "oturum"
  cp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/old"
  cp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  fake_bin mv 'case "$*" in *docs/STATE.md) exit 1 ;; esac
exec /bin/mv "$@"'
  check
  rc 6
  says 'cannot replace docs/STATE.md'
  says "$(draft)"
  cmp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/old"
  cmp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  [ "$(record)" = "$before" ]
  begin; rc 0
  state "tekrar"
  rm "$BATS_TEST_TMPDIR/bin/mv"
  check; rc 0
  in_file 'tekrar' "$PROJ/docs/STATE.md"
}

@test "verify leaves STATE with the mode of an ordinary new file" {
  umask 022
  started
  state x
  check; rc 0
  [ -n "$(find "$PROJ/docs/STATE.md" -perm 644)" ]
}

@test "docs/ gone since open is made again; a linked one is refused" {
  mk_content_project
  mv "$PROJ/docs" "$BATS_TEST_TMPDIR/old-docs"
  mk_open
  begin; rc 0
  state first
  check; rc 0
  in_file first "$PROJ/docs/STATE.md"
  begin; rc 0
  state second
  outside_link docs
  check
  rc 6
  says 'link'
  outside_untouched
}

@test "a linked draft: verify and begin-write refuse it, nothing goes through it" {
  started
  state_text x > "$BATS_TEST_TMPDIR/elsewhere"
  cp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/old"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$(draft)"
  fails "$(draft) cannot be used"
  cmp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/old"
  begin
  rc 6
  says "$(draft) cannot be used"
  [ ! -e "$PROJ/.memokit/session/$KEY.writing" ]
}

@test "an unreadable last-verified.md: begin-write says it cannot be read" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  behind
  chmod 000 "$PROJ/$LAST"
  as "$A" begin --merged
  rc 6
  says "cannot read $LAST"
}

@test "a project path with a space and a Turkish letter: the whole flow" {
  mk_content_project
  mv "$PROJ" "$PROJ yol ş"
  PROJ="$PROJ yol ş"
  mk_open
  begin; rc 0
  says "write STATE to $(draft)"
  state x
  direct "başkası" Codex
  check; rc 6
  says "$(draft)"
  accept
  state "x ve başkası"
  check; rc 0
  in_file 'x ve başkası' "$PROJ/docs/STATE.md"
}

# stale_draft KEY CHANGE... -- KEY begins and writes its draft, CHANGE puts
# "yeni metin" into STATE, KEY is opened again and goes on: its old draft must
# not replace the newer STATE.
stale_draft() {
  local me="$1" name
  shift
  as "$me" begin; rc 0
  as "$me" state "eski taslak"
  "$@"
  cp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/newer"
  reopen "$me"
  as "$me" check; rc 6
  says 'begin-write has not run'
  as "$me" begin; rc 0
  name="$(draft_kept)"
  says 'docs/STATE.md may be newer: read both'
  in_file 'eski taslak' "$PROJ/.memokit/backup/$name"
  [ ! -e "$(draft "$me")" ]
  as "$me" check; rc 6
  says "there is no draft at $(draft "$me")"
  cmp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/newer"
  as "$me" state "yeni metin ve eski taslak"
  as "$me" check; rc 0
  in_file 'yeni metin ve eski taslak' "$PROJ/docs/STATE.md"
}
other_handoff() { handoff "$1" "yeni metin"; }
hand_edit() { direct "yeni metin"; }

@test "D8-1: an old claude draft does not replace codex's handoff" {
  two
  stale_draft "$A" other_handoff "$B"
}

@test "D8-1: an old codex draft does not replace claude's handoff" {
  two
  stale_draft "$B" other_handoff "$A"
}

@test "D8-1: an old draft does not replace the handoff of another session of the same tool" {
  one_tool
  stale_draft "$A" other_handoff claude-cccc3333
}

@test "D8-1: an old draft does not replace a hand edit" {
  two
  stale_draft "$A" hand_edit
}

@test "begin-write twice with two drafts: both are in backups" {
  started
  state "birinci taslak"
  begin; rc 0
  state "ikinci taslak"
  begin; rc 0
  kept 'birinci taslak'
  kept 'ikinci taslak'
}

@test "the draft cannot be backed up -> exit 6, nothing marked, the draft stays" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  mk_open
  state "tek kopya"
  cp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  fake_bin cp 'case "$1" in *.draft.md) exit 1 ;; esac
exec /bin/cp "$@"'
  begin
  rc 6
  says 'backup'
  cmp "$(draft)" "$BATS_TEST_TMPDIR/draft"
  [ ! -e "$PROJ/.memokit/session/$KEY.writing" ]
}

@test "the backup of the draft is not pruned" {
  overwritten
  local i
  for i in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29; do
    printf 'x\n' > "$PROJ/.memokit/backup/STATE-209901$i-000000.md"
  done
  as "$A" state "A taslağı"
  as "$A" begin --merged; rc 0
  [ "$(backups)" -eq 20 ]
  kept 'A taslağı'
  kept 'A işi'
  kept 'B işi'
}

# restored -- A begins, B finishes, STATE is put back as A's begin-write saw it.
restored() {
  two
  cp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/first"
  as "$A" begin; rc 0
  handoff "$B" "B işi"
  cp "$BATS_TEST_TMPDIR/first" "$PROJ/docs/STATE.md"
  as "$A" state "A işi"
}

@test "D8-2: STATE put back to the old text: the other session's text stays in a file" {
  restored
  as "$A" check
  rc 0
  kept 'B işi'
}

@test "D8-2: that text cannot be backed up -> exit 6, nothing replaced" {
  restored
  local before
  before="$(record "$A")"
  cp "$PROJ/$LAST" "$BATS_TEST_TMPDIR/last"
  fake_bin cp 'case "$1" in *last-verified.md) exit 1 ;; esac
exec /bin/cp "$@"'
  as "$A" check
  rc 6
  says "cannot keep $LAST"
  cmp "$PROJ/$LAST" "$BATS_TEST_TMPDIR/last"
  cmp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/first"
  in_file 'A işi' "$(draft "$A")"
  [ "$(record "$A")" = "$before" ]
}

@test "an unreadable draft: verify and begin-write exit 6, nothing replaced or marked" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  started
  state x
  cp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/old"
  chmod 000 "$(draft)"
  fails "$(draft) cannot be read"
  cmp "$PROJ/docs/STATE.md" "$BATS_TEST_TMPDIR/old"
  begin
  rc 6
  says "$(draft) cannot be read"
  [ -e "$(draft)" ]
  [ ! -e "$PROJ/.memokit/session/$KEY.writing" ]
}
