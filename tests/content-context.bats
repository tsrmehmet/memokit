#!/usr/bin/env bats
load helpers

ID=0a000000-0000-7000-8000-00000000c0de

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  CTX_SH="$MK_REPO/core/bin/memokit-context.sh"
  mk_content_project
  BAND="$PROJ/.memokit/session/claude-00000000c0de.band"
}

# ctx_run TOOL USED [ARGS...] -- run merges stderr, so "silent" covers it too.
ctx_run() {
  local tool="$1" used="$2"
  shift 2
  run "$MK_BASH" "$CTX_SH" --tool "$tool" --dir "$PROJ" --session "$ID" --used "$used" "$@"
}
silent() {
  ctx_run "$@"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "want silence for $*: $status $output"; return 1; }
}
fires() {
  ctx_run "$@"
  [ "$status" -eq 0 ] && [ "${#lines[@]}" -eq 1 ] && printf '%s' "$output" | grep -qF 'handoff' || { echo "want a warning for $*: $status $output"; return 1; }
}

@test "claude: at the limit, then every 25000; a drop below re-arms" {
  silent claude 299999
  [ ! -e "$BAND" ]
  fires claude 300000
  silent claude 300000
  silent claude 310000
  silent claude 324999
  fires claude 325000
  silent claude 349999
  fires claude 350000
  silent claude 100000
  fires claude 300000
}

@test "a jump over several bands warns once; a smaller drop above the limit stays silent" {
  fires claude 390000
  silent claude 399999
  silent claude 310000
  silent claude 390000
  fires claude 400000
}

@test "codex: window 258400 keeps the limit of 175000" {
  silent codex 174999 --window 258400
  fires codex 175000 --window 258400
}

@test "codex: window 128000 warns at 80 percent, bands count from there" {
  silent codex 102399 --window 128000
  fires codex 102400 --window 128000
  silent codex 127399 --window 128000
  fires codex 127400 --window 128000
}

@test "no window: the configured limit of each tool" {
  silent codex 174999
  fires codex 175000
  silent claude 200000
  printf '%s' '{"version":1,"kind":"content","project":{"name":"D","tag":"DMO"},"contextBudget":{"claude":5000,"codex":7000}}' > "$PROJ/.memokit/config.json"
  silent claude 4999
  fires claude 5000
  silent codex 6999
  fires codex 7000
}

@test "antigravity: 175000 by default, or the configured limit; the others keep theirs" {
  silent antigravity 174999
  fires antigravity 175000
  [ -f "$PROJ/.memokit/session/antigravity-00000000c0de.band" ]
  [ ! -e "$BAND" ]
  printf '%s' '{"version":1,"kind":"content","project":{"name":"D","tag":"DMO"},"contextBudget":{"antigravity":9000}}' > "$PROJ/.memokit/config.json"
  rm "$PROJ/.memokit/session/antigravity-00000000c0de.band"
  silent antigravity 8999
  fires antigravity 9000
  silent claude 299999
  fires claude 300000
  silent codex 174999
  fires codex 175000
}

@test "antigravity: never above 80 percent of a given window; an unknown tool is silent" {
  silent antigravity 102399 --window 128000
  fires antigravity 102400 --window 128000
  silent gemini 400000
}

@test "two tools and two sessions keep their own bands" {
  fires claude 300000
  fires codex 300000
  run "$MK_BASH" "$CTX_SH" --tool claude --dir "$PROJ" --session other --used 300000
  [ -n "$output" ]
  silent claude 300000
}

@test "leading zeros are decimal numbers" {
  silent claude 0299999
  fires claude 000300000
  silent codex 102399 --window 000128000
  fires codex 000102400 --window 0128000
}

@test "not a plain number: silent" {
  local v
  for v in '' abc -1 +400000 ' 400000' '400000 ' '4 0' 4e5 400000.5 0x61A80 1234567890 99999999999999999999 $'400000\n' 'a[$(touch X)]'; do
    silent claude "$v"
    silent claude 400000 --window "$v"
  done
  silent claude 400000 --window 0
  silent claude 400000 --window 1
  [ ! -e "$BAND" ]
}

@test "the largest accepted numbers" {
  fires claude 999999999 --window 999999999
  printf '%s' "$output" | grep -qF '999999k'
}

@test "MEMOKIT_CONTEXT_OFF=1 silences; other values do not" {
  export MEMOKIT_CONTEXT_OFF=1
  silent claude 400000
  [ ! -e "$BAND" ]
  export MEMOKIT_CONTEXT_OFF=0
  fires claude 400000
}

@test "text: english by default, turkish by config, thousands, at most 400 bytes" {
  printf '%s' '{"version":1,"kind":"content","project":{"name":"D","tag":"DMO"}}' > "$PROJ/.memokit/config.json"
  fires claude 325999
  printf '%s' "$output" | grep -qF 'context is 325k tokens (limit 300k)'
  printf '%s' "$output" | grep -qF 'safe point'
  [ "$(printf '%s' "$output" | wc -c)" -le 400 ]
  printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$PROJ/.memokit/config.json"
  fires codex 130000 --window 128000
  printf '%s' "$output" | grep -qF 'bağlam 130k token (sınır 102k)'
  printf '%s' "$output" | grep -qF 'Güvenli bir noktaya'
  [ "$(printf '%s' "$output" | wc -c)" -le 400 ]
}

@test "the session key is the one of memokit-state.sh" {
  local id key loc utf8
  # a UTF-8 locale makes unfiltered non-ASCII letters show; Ubuntu may only have C.UTF-8
  utf8="$(locale -a | grep -iE '^en_US\.utf-?8$' | head -n 1)" || utf8=""
  [ -n "$utf8" ] || utf8="$(locale -a | grep -iE '^C\.utf-?8$' | head -n 1)" || utf8=""
  # LC_ALL empty: the locale as inherited
  for loc in '' $utf8; do
    for id in "$ID" 'ab-12' '../../x/y' 'ışık-ABC_0123456789' 'ABCşDEF' 'a b*c?[d]'; do
      run env ${loc:+LC_ALL="$loc"} "$MK_BASH" "$MK_REPO/core/bin/memokit-state.sh" open --tool codex --dir "$PROJ" --session "$id"
      [ "$status" -eq 0 ]
      key="${lines[0]#Session key: }"
      rm -f "$PROJ/.memokit/session/$key.band"
      run env ${loc:+LC_ALL="$loc"} "$MK_BASH" "$CTX_SH" --tool codex --dir "$PROJ" --session "$id" --used 175000
      [ -f "$PROJ/.memokit/session/$key.band" ] || { echo "id '$id' locale '$loc': no $key.band"; ls "$PROJ/.memokit/session"; false; }
    done
  done
}

@test "a subfolder finds the root" {
  mkdir -p "$PROJ/bölüm 1"
  run "$MK_BASH" "$CTX_SH" --tool claude --dir "$PROJ/bölüm 1" --session "$ID" --used 300000
  [ -n "$output" ]
  [ -f "$BAND" ]
}

@test "not a content project, a code project, a bad config: silent" {
  run "$MK_BASH" "$CTX_SH" --tool claude --dir "$BATS_TEST_TMPDIR" --session "$ID" --used 400000
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$MK_BASH" "$CTX_SH" --tool claude --dir "$PROJ/yok" --session "$ID" --used 400000
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  mkdir -p "$PROJ/.claude"
  printf '{}' > "$PROJ/.claude/memokit.json"
  silent claude 400000
  mv "$PROJ/.claude" "$BATS_TEST_TMPDIR/aside"
  printf '{' > "$PROJ/.memokit/config.json"
  silent claude 400000
  [ ! -e "$BAND" ]
}

@test "bad arguments: silent, exit 0" {
  local args
  for args in '' '--tool' 'bogus x' "--tool gemini --dir . --session a --used 400000" \
    "--tool claude --session a --used 400000" "--tool claude --dir . --used 400000" \
    "--tool claude --dir . --session -- --used 400000" "--tool claude --dir . --session a" \
    "--tool claude --dir . --session a --used 400000 --window" "--tool claude --dir . --session a --used 400000 --extra x"; do
    run "$MK_BASH" -c 'cd "$1" && "$2" "$3" $4' _ "$PROJ" "$MK_BASH" "$CTX_SH" "$args"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "args '$args': $status $output"; false; }
  done
}

@test "garbage in the band file: warns once and repairs it" {
  mkdir -p "$PROJ/.memokit/session"
  local g
  for g in 'abc' '-7' '08x' '99999999999999999999' 'a[$(touch X)]' ''; do
    printf '%s' "$g" > "$BAND"
    fires claude 300000
    silent claude 300000
  done
}

# mute -- above the limit, and nothing at all comes out, twice.
mute() {
  silent claude 400000
  silent claude 400000
}

@test "band path is a directory or a named pipe: silent, no hang" {
  mkdir -p "$BAND"
  mute
  mv "$BAND" "$BATS_TEST_TMPDIR/aside"
  mkfifo "$BAND"
  mute
}

@test "session dir or band file not writable: silent" {
  [ "$(id -u)" -ne 0 ] || skip "root writes everything"
  mkdir -p "$PROJ/.memokit/session"
  chmod 500 "$PROJ/.memokit/session"
  mute
  chmod 700 "$PROJ/.memokit/session"
  printf '0\n' > "$BAND"
  chmod 400 "$BAND"
  mute
  chmod 200 "$BAND"
  mute
}

@test "session path is a plain file: silent" {
  printf 'x' > "$PROJ/.memokit/session"
  mute
}

@test "a linked session dir or band file is not written through" {
  # .memokit itself linked to a folder outside the project
  mv "$PROJ/.memokit" "$BATS_TEST_TMPDIR/memo-out"
  ln -s "$BATS_TEST_TMPDIR/memo-out" "$PROJ/.memokit"
  mute
  run ls "$BATS_TEST_TMPDIR/memo-out"
  [ "$output" = config.json ]
  mv "$PROJ/.memokit" "$BATS_TEST_TMPDIR/memolink"
  mv "$BATS_TEST_TMPDIR/memo-out" "$PROJ/.memokit"
  mkdir "$BATS_TEST_TMPDIR/out"
  ln -s "$BATS_TEST_TMPDIR/out" "$PROJ/.memokit/session"
  mute
  run ls "$BATS_TEST_TMPDIR/out"
  [ -z "$output" ]
  mv "$PROJ/.memokit/session" "$BATS_TEST_TMPDIR/oldlink"
  mkdir "$PROJ/.memokit/session"
  printf 'keep\n' > "$BATS_TEST_TMPDIR/victim"
  ln -s "$BATS_TEST_TMPDIR/victim" "$BAND"
  mute
  silent claude 100
  [ "$(cat "$BATS_TEST_TMPDIR/victim")" = keep ]
}

@test "below the limit with no band nothing is created" {
  silent claude 100
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "core copied alone still warns, without git" {
  cp -R "$MK_REPO/core" "$BATS_TEST_TMPDIR/çekirdek kopya"
  bin="$(path_without git)"
  run env PATH="$bin" "$MK_BASH" "$BATS_TEST_TMPDIR/çekirdek kopya/bin/memokit-context.sh" --tool claude --dir "$PROJ" --session "$ID" --used 300000
  [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qF handoff
}

# code_project [CONFIG] -- a code project; no .memokit in it.
code_project() {
  CODE="$BATS_TEST_TMPDIR/kod ş"
  mkdir -p "$CODE/.claude" "$CODE/src"
  local cfg='{"version":1,"project":{"name":"D","tag":"DMO"}}'
  printf '%s' "${1:-$cfg}" > "$CODE/.claude/memokit.json"
}
code_run() { run "$MK_BASH" "$CTX_SH" --tool "$1" --dir "${3:-$CODE}" --session "$ID" --used "$2"; }

@test "code project: codex and antigravity warn at 175000, then every 25000" {
  code_project
  local tool
  for tool in codex antigravity; do
    code_run "$tool" 174999; [ -z "$output" ]
    code_run "$tool" 175000; printf '%s' "$output" | grep -qF handoff || { echo "$tool: $output"; false; }
    code_run "$tool" 180000; [ -z "$output" ]
    code_run "$tool" 200000; printf '%s' "$output" | grep -qF 200k
  done
}

@test "code project: limitTokens is Claude Code's number and is ignored" {
  code_project '{"version":1,"project":{"name":"D","tag":"DMO"},"contextBudget":{"limitTokens":1000}}'
  code_run codex 174999; [ -z "$output" ]
  code_project '{"version":1,"project":{"name":"D","tag":"DMO"},"contextBudget":{"limitTokens":900000}}'
  code_run antigravity 175000; printf '%s' "$output" | grep -qF handoff
}

@test "code project: a subfolder, the window and the language of the project" {
  code_project '{"version":1,"language":"tr","project":{"name":"D","tag":"DMO"}}'
  run "$MK_BASH" "$CTX_SH" --tool codex --dir "$CODE/src" --session "$ID" --used 110000 --window 128000
  printf '%s' "$output" | grep -qF 'bağlam 110k'
}

@test "code project: nothing is written into it" {
  code_project
  local before
  before="$(cd "$CODE" && find . | LC_ALL=C sort)"
  code_run codex 200000
  [ -n "$output" ]
  [ "$before" = "$(cd "$CODE" && find . | LC_ALL=C sort)" ]
}

@test "code project: claude stays silent, a bad config is silent" {
  code_project
  code_run claude 400000; [ -z "$output" ]
  code_project '{'
  code_run codex 400000; [ -z "$output" ]
}

@test "code project: a linked band file is not written through" {
  code_project
  printf 'keep\n' > "$BATS_TEST_TMPDIR/victim"
  ln -s "$BATS_TEST_TMPDIR/victim" "$TMPDIR/memokit-context-codex-00000000c0de.band"
  code_run codex 200000
  [ -z "$output" ]
  [ "$(cat "$BATS_TEST_TMPDIR/victim")" = keep ]
}
