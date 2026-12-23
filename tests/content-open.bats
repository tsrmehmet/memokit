#!/usr/bin/env bats
load helpers

ID=0a000000-0000-7000-8000-00000000c0de

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  STATE_SH="$MK_REPO/core/bin/memokit-state.sh"
}

# mk_open TOOL [DIR] [ID]
mk_open() { run "$MK_BASH" "$STATE_SH" open --tool "$1" --dir "${2:-$PROJ}" --session "${3:-$ID}"; }
says() { printf '%s\n' "$output" | grep -qF -- "$1" || { echo "missing: $1"; echo "$output"; return 1; }; }
line_of() { printf '%s\n' "$output" | grep -nF -- "$1" | head -n1 | cut -d: -f1; }
# big_state BYTES_AT_LEAST -- a STATE of multi-byte lines.
big_state() {
  { printf '# STATE\n'; awk -v n="$1" 'BEGIN { l = "çğıöşü ÇĞİÖŞÜ satır"; for (s = 0; s < n; s += 33) print l }'; } > "$PROJ/docs/STATE.md"
}

@test "order and key" {
  mk_content_project '{"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"},"language":"tr","sharedRules":["../CLAUDE.md"]}'
  mkdir -p "$HOME/Beyin" "$PROJ/alt"
  mk_open codex "$PROJ/alt"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Session key: codex-00000000c0de" ]
  a="$(line_of "$PROJ/AGENTS.md")"; r="$(line_of '../CLAUDE.md')"; b="$(line_of "$HOME/Beyin")"
  s="$(line_of 'Next step: demo')"; w="$(line_of '# memokit working model')"
  [ "$a" -lt "$r" ]; [ "$r" -lt "$b" ]; [ "$b" -lt "$s" ]; [ "$s" -lt "$w" ]
  says 'Talk to the user in: tr'
  says 'not an approval'
  says 'Left by: Claude Code · 2026-12-22 21:40'
  [ "$(cat "$PROJ/.memokit/session/codex-00000000c0de")" = "$(cksum < "$PROJ/docs/STATE.md")" ]
}

@test "session key: punctuation dropped, short ids kept whole" {
  mk_content_project
  mk_open claude "$PROJ" 'ab-12'
  [ "${lines[0]}" = "Session key: claude-ab12" ]
  [ -f "$PROJ/.memokit/session/claude-ab12" ]
  mk_open claude "$PROJ" '../../x/y'
  [ "${lines[0]}" = "Session key: claude-xy" ]
}

@test "Brain wins over Beyin, and no brain line without either" {
  mk_content_project
  mk_open claude
  lacks "$output" 'Brain folder'
  mkdir -p "$HOME/Brain" "$HOME/Beyin"
  mk_open claude
  says "$HOME/Brain"
  lacks "$output" "$HOME/Beyin"
}

@test "codex lists ../CLAUDE.md as a shared rule, claude does not" {
  mk_content_project '{"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"},"sharedRules":["../CLAUDE.md","/ortak/kural dosyası.md"]}'
  mk_open codex
  says 'Read these before working'
  says "- $PROJ/../CLAUDE.md"
  says '- /ortak/kural dosyası.md'
  mk_open claude
  [ "$status" -eq 0 ]
  lacks "$output" '../CLAUDE.md'
  lacks "$output" 'Read these before working'
}

@test "subfolder: codex is told to read the root AGENTS.md" {
  mk_content_project
  mkdir -p "$PROJ/bölüm 1"
  mk_open codex "$PROJ/bölüm 1"
  says "Read $PROJ/AGENTS.md"
  mk_open codex
  lacks "$output" "$PROJ/AGENTS.md"
  mk_open claude "$PROJ/bölüm 1"
  [ "$status" -eq 0 ]
  lacks "$output" "$PROJ/AGENTS.md"
}

@test "antigravity: the key is antigravity- and the last 12 letters and digits" {
  mk_content_project
  mk_open antigravity
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Session key: antigravity-00000000c0de" ]
  [ "$(cat "$PROJ/.memokit/session/antigravity-00000000c0de")" = "$(cksum < "$PROJ/docs/STATE.md")" ]
}

@test "antigravity, from a subfolder: the root AGENTS.md and the shared rules are named" {
  mk_content_project '{"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"},"sharedRules":["../CLAUDE.md"]}'
  mkdir -p "$PROJ/bölüm 1"
  mk_open antigravity "$PROJ/bölüm 1"
  [ "$status" -eq 0 ]
  says "Read $PROJ/AGENTS.md before working."
  says 'Read these before working'
  says "- $PROJ/../CLAUDE.md"
  mk_open antigravity
  [ "$status" -eq 0 ]
  lacks "$output" "$PROJ/AGENTS.md"
  says "- $PROJ/../CLAUDE.md"
}

@test "an unknown tool is refused" {
  mk_content_project
  local t
  for t in gemini Antigravity agy; do
    mk_open "$t"
    [ "$status" -eq 2 ] || { echo "$t: $status $output"; false; }
    says 'usage: memokit-state.sh open --tool claude|codex|antigravity '
  done
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "missing STATE" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  mk_open claude
  [ "$status" -eq 0 ]
  says 'docs/STATE.md does not exist'
  says '# memokit working model'
  [ "$(cat "$PROJ/.memokit/session/claude-00000000c0de")" = "none" ]
}

@test "9000-byte Turkish STATE" {
  mk_content_project
  local note pad rec
  note='[STATE cut here: too long for the opening; full text: docs/STATE.md]'
  # 0-3 extra header characters move the cut, so it lands inside a line
  for pad in '' x xx xxx; do
    big_state 9000
    { printf '# STATE%s\n' "$pad"; tail -n +2 "$PROJ/docs/STATE.md"; } > "$PROJ/docs/STATE.new"
    mv "$PROJ/docs/STATE.new" "$PROJ/docs/STATE.md"
    [ "$(wc -c < "$PROJ/docs/STATE.md")" -ge 9000 ]
    "$MK_BASH" "$STATE_SH" open --tool codex --dir "$PROJ" --session "$ID" > "$BATS_TEST_TMPDIR/out"
    [ "$(wc -c < "$BATS_TEST_TMPDIR/out")" -le 10000 ]
    # to a file: macOS iconv can fail with ENOTTY when writing to /dev/null
    iconv -f utf-8 -t utf-8 "$BATS_TEST_TMPDIR/out" > "$BATS_TEST_TMPDIR/conv"
    grep -qxF "$note" "$BATS_TEST_TMPDIR/out" || { echo "note is not a whole line, pad '$pad'"; false; }
    grep -qF '# memokit working model' "$BATS_TEST_TMPDIR/out"
    # cut at a line end: every STATE line that is there is whole
    run grep -F 'çğıöşü' "$BATS_TEST_TMPDIR/out"
    [ -n "$output" ]
    run grep -vxF 'çğıöşü ÇĞİÖŞÜ satır' <<< "$output"
    [ -z "$output" ]
  done
  rec="$(cat "$PROJ/.memokit/session/codex-00000000c0de")"
  [ "$rec" = "$(cksum < "$PROJ/docs/STATE.md")" ]
}

@test "9000-byte ASCII STATE: the opening stays within 10000 bytes" {
  mk_content_project
  { printf '# STATE\n'; awk 'BEGIN { for (s = 0; s < 9400; s += 10) print "abcdefghi" }'; } > "$PROJ/docs/STATE.md"
  "$MK_BASH" "$STATE_SH" open --tool claude --dir "$PROJ" --session "$ID" > "$BATS_TEST_TMPDIR/out"
  [ "$(wc -c < "$BATS_TEST_TMPDIR/out")" -le 10000 ] || { wc -c < "$BATS_TEST_TMPDIR/out"; false; }
}

# unreadable_state -- open must say so, quietly, and record it.
unreadable_state() {
  "$MK_BASH" "$STATE_SH" open --tool claude --dir "$PROJ" --session "$ID" > "$BATS_TEST_TMPDIR/out" 2> "$BATS_TEST_TMPDIR/err"
  [ ! -s "$BATS_TEST_TMPDIR/err" ] || { cat "$BATS_TEST_TMPDIR/err"; false; }
  grep -qxF 'docs/STATE.md exists but could not be read (it must be a regular file inside the project).' "$BATS_TEST_TMPDIR/out" || { cat "$BATS_TEST_TMPDIR/out"; false; }
  grep -qF '# memokit working model' "$BATS_TEST_TMPDIR/out"
  run grep -e 'does not exist' -e 'State from docs' "$BATS_TEST_TMPDIR/out"
  [ -z "$output" ]
  [ "$(cat "$PROJ/.memokit/session/claude-00000000c0de")" = "unreadable" ]
}

@test "unreadable STATE: no permission" {
  [ "$(id -u)" -ne 0 ] || skip "root reads everything"
  mk_content_project
  chmod 000 "$PROJ/docs/STATE.md"
  unreadable_state
}

@test "unreadable STATE: a directory" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  mkdir "$PROJ/docs/STATE.md"
  unreadable_state
}

@test "unreadable STATE: a dangling symlink" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  ln -s "$BATS_TEST_TMPDIR/absent" "$PROJ/docs/STATE.md"
  unreadable_state
}

@test "STATE that links to a file outside the project is not read" {
  mk_content_project
  printf 'GIZLI-ISARET\n' > "$BATS_TEST_TMPDIR/private.txt"
  rm "$PROJ/docs/STATE.md"
  ln -s "$BATS_TEST_TMPDIR/private.txt" "$PROJ/docs/STATE.md"
  unreadable_state
  run grep -F 'GIZLI-ISARET' "$BATS_TEST_TMPDIR/out"
  [ -z "$output" ]
}

@test "docs that links to an outside folder is not read" {
  mk_content_project
  mv "$PROJ/docs" "$BATS_TEST_TMPDIR/dis klasör"
  printf '# STATE\nGIZLI-ISARET\n' > "$BATS_TEST_TMPDIR/dis klasör/STATE.md"
  ln -s "$BATS_TEST_TMPDIR/dis klasör" "$PROJ/docs"
  unreadable_state
  run grep -F 'GIZLI-ISARET' "$BATS_TEST_TMPDIR/out"
  [ -z "$output" ]
}

@test "an ordinary STATE opens in a project reached through a symlink" {
  mk_content_project
  ln -s "$PROJ" "$BATS_TEST_TMPDIR/proje linki"
  mk_open claude "$BATS_TEST_TMPDIR/proje linki"
  [ "$status" -eq 0 ]
  says 'Next step: demo'
  lacks "$output" 'could not be read'
}

# A reader that opens the pipe would block for good: after 5 seconds the test
# opens it read-write (the reader gets EOF and ends) and fails.
@test "unreadable STATE: a named pipe, and open does not hang" {
  mk_content_project
  rm "$PROJ/docs/STATE.md"
  mkfifo "$PROJ/docs/STATE.md"
  "$MK_BASH" "$STATE_SH" open --tool claude --dir "$PROJ" --session "$ID" \
    > "$BATS_TEST_TMPDIR/out" 2> "$BATS_TEST_TMPDIR/err" 3>&- &
  local pid=$! n=0 hung=0
  while kill -0 "$pid" 2>/dev/null; do
    n=$((n + 1))
    if [ "$n" -gt 50 ]; then
      hung=1
      : <> "$PROJ/docs/STATE.md"
      if [ "$n" -gt 100 ]; then kill -9 "$pid" 2>/dev/null || true; fi
    fi
    sleep 0.1
  done
  wait "$pid"
  [ "$hung" -eq 0 ] || { echo "open blocked on the pipe"; false; }
  [ ! -s "$BATS_TEST_TMPDIR/err" ]
  grep -qF 'exists but could not be read' "$BATS_TEST_TMPDIR/out"
  [ "$(cat "$PROJ/.memokit/session/claude-00000000c0de")" = "unreadable" ]
}

@test "a long shared rules list still keeps the whole opening within 10000 bytes" {
  mk_content_project "$(jq -nc '{version:1,kind:"content",project:{name:"Demo",tag:"DMO"},sharedRules:[range(400) | "../ortak kurallar/dosya \(.).md"]}')"
  big_state 9000
  "$MK_BASH" "$STATE_SH" open --tool codex --dir "$PROJ" --session "$ID" > "$BATS_TEST_TMPDIR/out"
  [ "$(wc -c < "$BATS_TEST_TMPDIR/out")" -le 10000 ]
  grep -qF 'full list: .memokit/config.json' "$BATS_TEST_TMPDIR/out"
  grep -qF '# memokit working model' "$BATS_TEST_TMPDIR/out"
}

@test "a 5000-byte STATE is not cut" {
  mk_content_project
  big_state 4900
  printf 'son satır' >> "$PROJ/docs/STATE.md"
  mk_open claude
  says 'son satır'
  lacks "$output" 'full text:'
}

@test "unknown config key is named in the opening" {
  mk_content_project '{"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"},"renk":1}'
  mk_open claude
  [ "$status" -eq 0 ]
  says 'unknown keys in .memokit/config.json: renk'
}

@test "invalid config" {
  mk_content_project '{"version":2,"kind":"content","project":{"name":"Demo","tag":"DMO"}}'
  mk_open claude
  [ "$status" -eq 4 ]
  [ "${#lines[@]}" -eq 1 ]
  says '(version)'
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "not a content project" {
  mk_open claude "$BATS_TEST_TMPDIR"
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "usage errors exit 2" {
  mk_content_project
  local args
  for args in '' 'bogus' 'open' "open --tool gemini --dir . --session a" "open --tool claude --session a" \
    "open --tool claude --dir . --session --" "open --tool claude --dir . --session a --extra x" "open --tool"; do
    run "$MK_BASH" -c 'cd "$1" && "$2" "$3" $4' _ "$PROJ" "$MK_BASH" "$STATE_SH" "$args"
    [ "$status" -eq 2 ] || { echo "args '$args': $status $output"; false; }
  done
}

@test "works without git" {
  mk_content_project
  bin="$(path_without git)"
  run env PATH="$bin" "$MK_BASH" "$STATE_SH" open --tool claude --dir "$PROJ" --session "$ID"
  [ "$status" -eq 0 ]
  says 'Next step: demo'
}

@test "core copied alone still opens" {
  mk_content_project
  cp -R "$MK_REPO/core" "$BATS_TEST_TMPDIR/çekirdek kopya"
  run "$MK_BASH" "$BATS_TEST_TMPDIR/çekirdek kopya/bin/memokit-state.sh" open --tool codex --dir "$PROJ" --session "$ID"
  [ "$status" -eq 0 ]
  says '# memokit working model'
}

@test "config values are never run as shell code" {
  local evil="'; touch X; \$(touch X)"
  mk_content_project "$(jq -nc --arg e "$evil" '{version:1,kind:"content",project:{name:$e,tag:"DMO"},sharedRules:[$e]} + {($e):1}')"
  cd "$PROJ"
  mk_open codex
  [ "$status" -eq 0 ]
  says "unknown keys in .memokit/config.json: $evil"
  says "- $PROJ/$evil"
  run find "$PROJ" "$BATS_TEST_TMPDIR" -name X
  [ -z "$output" ]
}

@test "a long unknown key is cut between characters, also under LC_ALL=C" {
  mk_content_project "$(jq -nc '{version:1,kind:"content",project:{name:"D",tag:"DMO"}} + {("a" + ("ş" * 400)):1}')"
  LC_ALL=C "$MK_BASH" "$STATE_SH" open --tool claude --dir "$PROJ" --session "$ID" > "$BATS_TEST_TMPDIR/out"
  # 200 characters of the key: 'a' and 199 two-byte letters
  local prefix='memokit: unknown keys in .memokit/config.json: '
  len="$(LC_ALL=C awk '/unknown keys/ { print length($0) }' "$BATS_TEST_TMPDIR/out")"
  [ "$len" -eq $((${#prefix} + 399)) ] || { echo "length: $len"; false; }
  iconv -f utf-8 -t utf-8 "$BATS_TEST_TMPDIR/out" > "$BATS_TEST_TMPDIR/conv"
}

@test "control characters in an unknown key stay on the warning line" {
  mk_content_project "$(jq -nc '{version:1,kind:"content",project:{name:"D",tag:"DMO"},"bir\niki\tüç":1}')"
  mk_open claude
  says 'unknown keys in .memokit/config.json: bir iki üç'
}

@test "a ~/ shared rule is printed as it is" {
  mk_content_project '{"version":1,"kind":"content","project":{"name":"D","tag":"DMO"},"sharedRules":["~/ortak.md"]}'
  mk_open codex
  says '- ~/ortak.md'
}

@test "a cut rules list is quiet with SIGPIPE ignored" {
  mk_content_project "$(jq -nc '{version:1,kind:"content",project:{name:"D",tag:"DMO"},sharedRules:[range(4000) | "../ortak kurallar/oldukça uzun bir dosya adı \(.).md"]}')"
  "$MK_BASH" -c 'trap "" PIPE; "$0" "$1" open --tool codex --dir "$2" --session abc' \
    "$MK_BASH" "$STATE_SH" "$PROJ" > "$BATS_TEST_TMPDIR/out" 2> "$BATS_TEST_TMPDIR/err"
  [ ! -s "$BATS_TEST_TMPDIR/err" ] || { head -c 300 "$BATS_TEST_TMPDIR/err"; false; }
  grep -qF 'full list: .memokit/config.json' "$BATS_TEST_TMPDIR/out"
}

@test "working model file is at most 3072 bytes" {
  [ "$(wc -c < "$MK_REPO/core/WORKING-MODEL-CONTENT.md")" -le 3072 ]
}
