#!/usr/bin/env bats
load helpers

# No test reaches a real CLI: PATH is one folder of links, HOME is fake and the
# extra search folders are empty.
setup() {
  T="$(cd -P "$BATS_TEST_TMPDIR" && pwd -P)"
  WORKER="$MK_REPO/core/bin/memokit-worker.sh"
  export FAKE_DIR="$T/fake" HOME="$T/home"
  export PROBE_API_KEY=secret-key
  BIN="$T/bin"
  REL="$T/releases/1"
  PROJ="$T/proj"
  mkdir -p "$FAKE_DIR" "$HOME/Library/Keychains" "$BIN" "$REL/bin" "$PROJ/jobs/a" "$PROJ/.git" "$T/out" "$T/tmproot"
  : > "$HOME/Library/Keychains/login"
  printf 'Do the job.\nSecond line: ş "q"\n' > "$T/brief"
  REPORT="$T/out/report"
  local c p
  for c in bash sh cat cp ln mv rm rmdir mkdir mktemp env jq sed grep tr head tail wc sleep pgrep readlink dirname basename chmod ps awk sort ls cmp find; do
    p="$(command -v "$c")" && ln -s "$p" "$BIN/$c"
  done
  cp "$MK_REPO/tests/fixtures/worker/codex" "$REL/bin/codex"
  ln -s "$REL/bin/codex" "$BIN/codex"
  cp "$MK_REPO/tests/fixtures/worker/claude" "$MK_REPO/tests/fixtures/worker/agy" "$BIN/"
  printf '#!/bin/sh\necho "${FAKE_UNAME:-Darwin}"\n' > "$BIN/uname"
  chmod 755 "$BIN/uname"
  fake_dir "$BIN" "$REL/bin"
  export PATH="$BIN" MEMOKIT_TEST_WORKER_DIRS="" MEMOKIT_TEST_TEMP_ROOTS="$T/tmproot"
  export CLAUDECODE=1
  unset CODEX_HOME CLAUDE_CONFIG_DIR
}

# fake_dir DIR... -- tells the fakes in DIR where to record.
fake_dir() { local d; for d in "$@"; do printf '%s' "$FAKE_DIR" > "$d/fake-dir"; done; }

# worker TOOL [ARGS...] -- one run with the usual project, brief and report.
worker() {
  local tool="$1"; shift
  run "$MK_BASH" "$WORKER" run --tool "$tool" --model m-1 --project "$PROJ" --brief "$T/brief" --report "$REPORT" "$@"
}
last() { printf '%s\n' "$output" | tail -n1; }
field() { last | jq -r ".$1"; }
is_exit() {
  [ "$status" -eq "$1" ] || { echo "status $status"; echo "$output"; return 1; }
  [ "$(field exit)" = "$1" ] || { echo "$output"; return 1; }
}
# rec TOOL -- the record folder of the only run of TOOL.
rec() { local d; for d in "$FAKE_DIR/$1".run.*; do printf '%s' "$d"; done; }
started() { local d; for d in "$FAKE_DIR"/*.run.*; do [ -d "$d" ] && return 0; done; return 1; }
argv() { tr '\0' '\n' < "$(rec "$1")/argv"; }
# arg TOOL FLAG -- the word after FLAG.
arg() { argv "$1" | awk -v f="$2" 'p { print; exit } $0 == f { p = 1 }'; }
# conf KEY -- the value of codex's -c KEY=value.
conf() { argv codex | sed -n "s/^$1=//p"; }
has_arg() { argv "$1" | grep -qxF -- "$2" || { echo "no argument $2"; argv "$1"; return 1; }; }
no_arg() { if argv "$1" | grep -qxF -- "$2"; then echo "unexpected argument $2"; return 1; fi; }
answer() { printf 'answer from %s\n\n  ş "x"' "$1"; }
# job_of TOOL -- the folder the run was started in.
job_of() { cat "$(rec "$1")/cwd"; }
# arg_json TOOL FLAG -- the word after FLAG, whole, when it may hold newlines.
arg_json() {
  local w next=0
  while IFS= read -r -d '' w; do
    if [ "$next" = 1 ]; then printf '%s' "$w"; return 0; fi
    [ "$w" != "$2" ] || next=1
  done < "$(rec "$1")/argv"
}
# tmp_of TOOL -- the TMPDIR the model got.
tmp_of() { sed -n 's/^TMPDIR=//p' "$(rec "$1")/env"; }
# writes_of ROOT... -- the denyWrite list claude gets for these roots, given as
# physical paths: a root inside the physical /tmp has no entry.
writes_of() {
  local r t
  t="$(cd -P /tmp && pwd -P)"
  for r; do case "$r" in "$t"/*) ;; *) printf '%s\n' "$r" ;; esac; done | jq -Rnc '[inputs]'
}
# people_of -- the folders of people's files this system has, as physical paths.
people_of() {
  local d
  for d in /Users /Volumes /home /mnt /media /srv /root; do
    (cd -P "$d" 2>/dev/null && pwd -P) || :
  done | jq -Rnc '[inputs]'
}
# toml TABLE -- the inline TOML table as sorted JSON (its strings are JSON strings).
toml() { printf '%s' "$1" | sed 's/"="/":"/g' | jq -cS .; }
# behave TOOL -- stdin becomes what the fake does instead of answering.
behave() { cat > "$FAKE_DIR/$1.sh"; }

@test "detect: all three present" {
  run "$MK_BASH" "$WORKER" detect
  [ "$status" -eq 0 ]
  j="$(last)"
  [ "$(jq -r '.claude.installed, .codex.installed, .antigravity.installed' <<<"$j" | tr '\n' ' ')" = "true true true " ]
  [ "$(jq -r '.claude.loggedIn, .codex.loggedIn, .antigravity.loggedIn' <<<"$j" | tr '\n' ' ')" = "true true true " ]
  [ "$(jq -r '.claude.external, .codex.external, .antigravity.external' <<<"$j" | tr '\n' ' ')" = "true true true " ]
  [ "$(jq -r .codex.version <<<"$j")" = "codex-cli 9.9.9" ]
  [ "$(jq -c .claude.models <<<"$j")" = '["opus","sonnet","haiku","fable"]' ]
  [ "$(jq -c .codex.models <<<"$j")" = '["gpt-a"]' ]
  [ "$(jq -c .antigravity.models <<<"$j")" = '["gemini-a","gemini-b"]' ]
}

@test "detect: a missing tool, a logged-out tool, and antigravity outside macOS" {
  rm "$BIN/claude"
  : > "$FAKE_DIR/codex.loggedout"
  FAKE_UNAME=Linux run "$MK_BASH" "$WORKER" detect
  [ "$status" -eq 0 ]
  j="$(last)"
  [ "$(jq -c '.claude | [.installed, .version, .loggedIn, .models]' <<<"$j")" = '[false,null,false,[]]' ]
  [ "$(jq -c '.codex | [.installed, .loggedIn, .models]' <<<"$j")" = '[true,false,[]]' ]
  [ "$(jq -r .antigravity.external <<<"$j")" = false ]
  [ -n "$(jq -r '.antigravity.why // empty' <<<"$j")" ]
}

@test "detect: a tool that hangs is cut off" {
  : > "$FAKE_DIR/claude.hang"
  SECONDS=0
  MEMOKIT_TEST_DETECT_SECS=1 run "$MK_BASH" "$WORKER" detect
  [ "$status" -eq 0 ]
  [ "$SECONDS" -lt 20 ]
  [ "$(last | jq -c '.claude | [.installed, .version]')" = '[true,null]' ]
  [ "$(last | jq -r .codex.loggedIn)" = true ]
}

@test "detect: the extra search folders are used after PATH" {
  mkdir -p "$T/extra"
  mv "$BIN/claude" "$T/extra/claude"
  fake_dir "$T/extra"
  MEMOKIT_TEST_WORKER_DIRS="$T/extra" run "$MK_BASH" "$WORKER" detect
  [ "$(last | jq -r .claude.installed)" = true ]
}

@test "codex: argv, cwd, stdin, environment, report and json" {
  worker codex --job "$PROJ/jobs/a" --effort high
  is_exit 0
  [ "$(field result)" = ok ]
  [ "$(field tool)/$(field model)" = "codex/m-1" ]
  [ "$(field tokens)" = 120 ]
  [ "$(field report)" = "$REPORT" ]
  [ "$(field log)" = "$REPORT.log" ]
  grep -qF turn.completed "$REPORT.log"
  cmp "$REPORT" <(answer codex)
  r="$(rec codex)"
  [ "$(cat "$r/exe")" = "$REL/bin/codex" ]
  cmp "$r/stdin" "$T/brief"
  [ "$(job_of codex)" = "$PROJ/jobs/a" ]
  [ "$(argv codex | head -n1)" = exec ]
  [ "$(argv codex | tail -n1)" = - ]
  [ "$(arg codex -m)" = m-1 ]
  [ "$(arg codex --effort)" = high ]
  [ "$(arg codex -C)" = "$PROJ/jobs/a" ]
  [ "$(arg codex --web-search)" = disabled ]
  for a in --json --ignore-user-config --ignore-rules --ephemeral --skip-git-repo-check; do has_arg codex "$a"; done
  no_arg codex -s
  no_arg codex -o
  [ "$(conf approval_policy)" = '"never"' ]
  [ "$(conf default_permissions)" = '"memokit"' ]
  [ "$(conf permissions.memokit.network.enabled)" = false ]
  want="$(jq -ncS --arg i "$REL" --arg p "$PROJ" --arg j "$PROJ/jobs/a" --arg tmp "$(tmp_of codex)" --arg r "$T/tmproot" \
    '{":minimal":"read",($i):"read",($p):"read",($j):"write",($tmp):"write",($r):"deny",
      ($p+"/secrets"):"deny",($p+"/.git"):"deny",($p+"/.env*"):"deny",($p+"/**/.env*"):"deny"}')"
  [ "$(toml "$(conf permissions.memokit.filesystem)")" = "$want" ]
  grep -qxF "CODEX_HOME=$HOME/.codex" "$r/env"
  [ "$(grep '^HOME=' "$r/env")" != "HOME=$HOME" ]
}

@test "codex: web, no effort, a throwaway job" {
  worker codex --web
  is_exit 0
  [ "$(arg codex --web-search)" = live ]
  no_arg codex --effort
  j="$(job_of codex)"
  [ "$(arg codex -C)" = "$j" ]
  case "$j" in "$PROJ"*) false ;; esac
  [ ! -e "$j" ]
  [ "$(toml "$(conf permissions.memokit.filesystem)" | jq -r --arg j "$j" '.[$j]')" = write ]
}

@test "codex: an install that is only a script gets its package folder, never ~/.codex" {
  mkdir -p "$HOME/.codex/bin"
  cp "$REL/bin/codex" "$HOME/.codex/bin/codex"
  fake_dir "$HOME/.codex/bin"
  ln -sf "$HOME/.codex/bin/codex" "$BIN/codex"
  worker codex
  is_exit 0
  fs="$(toml "$(conf permissions.memokit.filesystem)")"
  [ "$(jq -r --arg d "$HOME/.codex/bin" '.[$d]' <<<"$fs")" = read ]
  [ "$(jq -r --arg d "$HOME/.codex" '.[$d]' <<<"$fs")" = null ]
}

@test "claude: argv, cwd, stdin, environment and settings" {
  worker claude --job "$PROJ/jobs/a" --effort low
  is_exit 0
  [ "$(field tokens)" = 10 ]
  cmp "$REPORT" <(answer claude)
  r="$(rec claude)"
  cmp "$r/stdin" "$T/brief"
  [ "$(job_of claude)" = "$PROJ/jobs/a" ]
  run grep -c '^CLAUDECODE=' "$r/env"
  [ "$output" = 0 ]
  grep -qxF "HOME=$HOME" "$r/env"
  got="$(argv claude | jq -Rsc 'split("\n")[:-1]')"
  want="$(jq -nc --arg p "/$PROJ" --arg j "/$PROJ/jobs/a" '["-p","--model","m-1","--effort","low","--output-format","json",
    "--setting-sources","","--strict-mcp-config","--disable-slash-commands","--no-session-persistence",
    "--permission-mode","dontAsk","--tools","Read,Grep,Glob,Bash,Write,Edit",
    "--allowed-tools","Read("+$p+"/**)","Write("+$j+"/**)","Edit("+$j+"/**)","--settings"]')"
  [ "$(jq -c '.[:-1]' <<<"$got")" = "$want" ]
  want="$(jq -ncS --arg p "$PROJ" --arg tmp "$(tmp_of claude)" --arg r "$T/tmproot" \
    --argjson w "$(writes_of "$T/tmproot")" --argjson people "$(people_of)" '{includeGitInstructions:false,sandbox:{enabled:true,
    failIfUnavailable:true,autoAllowBashIfSandboxed:true,allowUnsandboxedCommands:false,
    filesystem:{denyRead:(["~/",$p+"/secrets",$p+"/.git",$r]+$people),allowRead:[$p,$p+"/jobs/a",$tmp],denyWrite:$w}},
    permissions:{deny:["Read(/"+$p+"/secrets/**)","Read(/"+$p+"/.git)","Read(/"+$p+"/.git/**)","Read(/"+$p+"/.env*)","Read(/"+$p+"/**/.env*)"]}}')"
  [ "$(jq -r '.[-1]' <<<"$got" | jq -cS .)" = "$want" ]
  # in words: the folder that holds the people of this system is closed
  local mine
  case "$OSTYPE" in darwin*) mine=/Users ;; *) mine=/home ;; esac
  mine="$(cd -P "$mine" && pwd -P)"
  jq -r '.[-1]' <<<"$got" | jq -e --arg d "$mine" '.sandbox.filesystem.denyRead | index($d) != null'
}

@test "claude: web adds the two web tools; without --job the writable folder is thrown away" {
  worker claude --web
  is_exit 0
  [ "$(arg claude --tools)" = "Read,Grep,Glob,Bash,Write,Edit,WebSearch,WebFetch" ]
  has_arg claude WebSearch
  has_arg claude WebFetch
  j="$(job_of claude)"
  has_arg claude "Write(/$j/**)"
  [ ! -e "$j" ]
}

@test "antigravity: argv, cwd, stdin, temporary home and settings" {
  : > "$PROJ/.env"
  : > "$PROJ/.env.local"
  worker antigravity --job "$PROJ/jobs/a" --effort max
  is_exit 0
  [ "$(field tokens)" = null ]
  cmp "$REPORT" <(answer agy)
  r="$(rec agy)"
  [ "$(wc -l < "$r/stdin" | tr -d ' ')" = 1 ]
  [ "$(jq -r .event "$r/stdin")" = user ]
  cmp <(jq -j .message.content "$r/stdin") "$T/brief"
  [ "$(job_of agy)" = "$PROJ/jobs/a" ]
  [ "$(cat "$r/home")" != "$HOME" ]
  [ ! -e "$(cat "$r/home")" ]
  [ "$(cat "$r/keychains")" = "$HOME/Library/Keychains" ]
  [ -f "$HOME/Library/Keychains/login" ]
  [ "$(jq -cS . "$r/trust")" = "$(jq -ncS --arg p "$PROJ" '{trustedWorkspaces:[$p]}')" ]
  got="$(argv agy | jq -Rsc 'split("\n")[:-1]')"
  want='["--input-format","stream-json","--output-format","stream-json","--model","m-1","--effort","max","--mode","accept-edits","--sandbox","--disable-slash-commands","--settings"]'
  [ "$(jq -c '.[:-2]' <<<"$got")" = "$want" ]
  [ "$(jq -r '.[-1]' <<<"$got")" = "--print=" ]
  want="$(jq -ncS --arg p "$PROJ" --arg r "$T/tmproot" '{allowNonWorkspaceAccess:false,toolPermission:"proceed-in-sandbox",permissions:{
    allow:["read_file("+$p+")","write_file("+$p+"/jobs/a)"],
    deny:["read_file("+$p+"/secrets)","read_file("+$p+"/.git)","read_file("+$r+")","write_file("+$r+")",
      "read_file("+$p+"/.env)","read_file("+$p+"/.env.local)"]}}')"
  [ "$(jq -r '.[-2]' <<<"$got" | jq -cS .)" = "$want" ]
}

@test "antigravity: web adds the two web rules" {
  worker antigravity --web
  is_exit 0
  s="$(arg agy --settings)"
  [ "$(jq -c '.permissions.allow[2:]' <<<"$s")" = '["read_url(*)","search_web(*)"]' ]
  no_arg agy --effort
}

@test "an empty answer is exit 6 and writes no report" {
  behave claude <<'F'
printf '%s\n' '{"type":"result","is_error":false,"result":""}'
F
  worker claude
  is_exit 6
  [ "$(field result)" = failed ]
  [ "$(field report)" = null ]
  [ ! -e "$REPORT" ]
  [ -f "$REPORT.log" ]
}

@test "antigravity: SUCCESS, empty, denied actions: exit 6 and the action is named" {
  behave agy <<'F'
printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"","denied_actions":["command(rm -rf x)"]}}'
F
  worker antigravity
  is_exit 6
  case "$(field message)" in *'command(rm -rf x)'*) ;; *) echo "$output"; false ;; esac
}

@test "a usage limit in stderr is exit 5; the same words inside a good answer are exit 0" {
  behave codex <<'F'
echo "You have hit your Usage Limit, try later" >&2
exit 1
F
  worker codex
  is_exit 5
  [ "$(field result)" = limit ]
  case "$(field message)" in *'Usage Limit'*) ;; *) false ;; esac
  behave codex <<'F'
say 'the usage limit reached 429 unknown model'
turn_done
F
  worker codex
  is_exit 0
}

@test "error events: unknown model is exit 4, a claude limit is exit 5" {
  behave codex <<'F'
printf '%s\n' '{"type":"turn.failed","error":{"message":"unknown model: m-1"}}'
exit 1
F
  worker codex
  is_exit 4
  [ "$(field result)" = tool ]
  behave claude <<'F'
printf '%s\n' '{"type":"result","is_error":true,"result":"Claude AI usage limit reached"}'
exit 1
F
  worker claude
  is_exit 5
}

@test "a failure in words the script does not know is exit 6, the message cut at 300 characters" {
  behave claude <<'F'
s=""; i=0; while [ $i -lt 400 ]; do s="${s}ş"; i=$((i + 1)); done
printf '{"type":"result","is_error":true,"result":"%s"}\n' "$s"
F
  worker claude
  is_exit 6
  [ "$(field 'message | length')" = 300 ]
  [ "$(field 'message | explode | unique | length')" = 1 ]
}

@test "a missing tool is exit 4" {
  rm "$BIN/claude"
  worker claude
  is_exit 4
}

@test "antigravity outside macOS is exit 4, nothing started" {
  FAKE_UNAME=Linux worker antigravity
  is_exit 4
  run started
  [ "$status" -ne 0 ]
}

# refused ARGS... -- run exits 3 with a json line and starts nothing.
refused() {
  run "$MK_BASH" "$WORKER" run "$@"
  is_exit 3 || return 1
  [ "$(field result)" = usage ] || { echo "$output"; return 1; }
  if started; then echo "a tool was started"; return 1; fi
}

@test "wrong calls are exit 3 and start nothing" {
  local ok=(--tool codex --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT")
  mkdir -p "$T/elsewhere" "$PROJ/.git/sub"
  ln -s "$T/elsewhere" "$PROJ/out-link"
  refused
  refused "${ok[@]}" --nope
  refused "${ok[@]}" --minutes x
  refused "${ok[@]}" --minutes 0
  refused "${ok[@]}" --effort
  refused "${ok[@]}" --tool other
  refused "${ok[@]}" --job "$T/elsewhere"
  refused "${ok[@]}" --job "$PROJ"
  refused "${ok[@]}" --job "$PROJ/none"
  refused "${ok[@]}" --job "$PROJ/.git/sub"
  refused "${ok[@]}" --job "$PROJ/out-link"
  refused "${ok[@]}" --project "$HOME"
  refused "${ok[@]}" --project "$T"
  refused "${ok[@]}" --project /
  refused "${ok[@]}" --brief "$T/none"
  refused "${ok[@]}" --report "$T/none/report"
}

@test "an existing report, or a link at the report or log name, is exit 3; a plain log is replaced" {
  : > "$REPORT"
  worker codex
  is_exit 3
  rm "$REPORT"
  ln -s "$T/victim" "$REPORT"
  worker codex
  is_exit 3
  rm "$REPORT"
  ln -s "$T/victim" "$REPORT.log"
  worker codex
  is_exit 3
  [ ! -e "$T/victim" ]
  run started
  [ "$status" -ne 0 ]
  rm "$REPORT.log"
  echo old > "$REPORT.log"
  worker codex
  is_exit 0
  run grep -x old "$REPORT.log"
  [ "$status" -eq 1 ]
}

@test "claude and antigravity refuse rule characters in a path, codex takes parentheses" {
  local c t
  for c in '(' ')' '[' ']' '{' '}' '*' '?' ',' '\'; do
    mkdir -p "$T/p$c/job"
    for t in claude antigravity; do
      run "$MK_BASH" "$WORKER" run --tool "$t" --model m --project "$T/p$c" --brief "$T/brief" --report "$REPORT"
      is_exit 3
      case "$(field message)" in *"'$c'"*) ;; *) echo "$c: $output"; false ;; esac
    done
  done
  mkdir -p "$PROJ/j(1)"
  worker claude --job "$PROJ/j(1)"
  is_exit 3
  run started
  [ "$status" -ne 0 ]
  worker codex --job "$PROJ/j(1)"
  is_exit 0
}

@test "a control character in a path is exit 3 for every tool" {
  local t c
  for c in $'\n' $'\t' $'\177'; do
    mkdir -p "$T/c$c"
    for t in codex claude antigravity; do
      refused --tool "$t" --model m --project "$T/c$c" --brief "$T/brief" --report "$REPORT"
    done
  done
}

@test "antigravity refuses a project under the temp folders" {
  unset MEMOKIT_TEST_TEMP_ROOTS
  worker antigravity
  is_exit 3
  run started
  [ "$status" -ne 0 ]
}

@test "a project named with space, apostrophe, s-cedilla and quote reaches all three exactly" {
  PROJ="$T/a b'ş"
  mkdir -p "$PROJ"
  worker codex
  is_exit 0
  [ "$(toml "$(conf permissions.memokit.filesystem)" | jq -r --arg p "$PROJ" '.[$p]')" = read ]
  rm "$REPORT"
  PROJ="$T/a b'ş\""
  mkdir -p "$PROJ"
  worker claude
  is_exit 0
  [ "$(arg claude --settings | jq -r '.sandbox.filesystem.allowRead[0]')" = "$PROJ" ]
  has_arg claude "Read(/$PROJ/**)"
  rm "$REPORT"
  worker antigravity
  is_exit 0
  [ "$(arg agy --settings | jq -r '.permissions.allow[0]')" = "read_file($PROJ)" ]
  [ "$(jq -r '.trustedWorkspaces[0]' "$(rec agy)/trust")" = "$PROJ" ]
}

# A fake that starts three children -- a plain one, one in its own process
# group and one that ignores TERM -- and then waits.
linger() {
  behave agy <<'F'
sleep 60 & a=$!
set -m; sleep 60 & b=$!; set +m
( trap '' TERM; exec sleep 60 ) & c=$!
printf '%s\n' "$$" "$a" "$b" "$c" > "$FAKE_DIR/pids.part"
mv "$FAKE_DIR/pids.part" "$FAKE_DIR/pids"
wait
F
}
gone() {
  local p i
  [ -s "$FAKE_DIR/pids" ]
  for p in $(cat "$FAKE_DIR/pids"); do
    i=0
    while kill -0 "$p" 2>/dev/null; do
      i=$((i + 1)); [ "$i" -lt 100 ] || { echo "still alive: $p"; return 1; }
      sleep 0.1
    done
  done
  [ ! -e "$(cat "$(rec agy)/home")" ]
  [ -f "$HOME/Library/Keychains/login" ]
}

@test "time limit: exit 7, no process and no temporary home left" {
  linger
  SECONDS=0
  MEMOKIT_TEST_WORKER_SECS=1 worker antigravity
  is_exit 7
  [ "$(field result)" = time ]
  [ "$SECONDS" -le 6 ]
  gone
}

@test "SIGINT, SIGTERM, SIGHUP and SIGQUIT: exit 7, interrupted, nothing left" {
  local sig
  linger
  # a watcher that a failed run leaves ends by itself
  export MEMOKIT_TEST_WORKER_SECS=60
  for sig in INT TERM HUP QUIT; do
    rm -rf "$FAKE_DIR/pids" "$FAKE_DIR"/agy.run.*
    # set -m: a signal that is ignored on entry cannot be trapped
    run "$MK_BASH" -c 'set -m; out=$1; sig=$2; shift 2
      "$@" > "$out" 2>&1 3>&- & p=$!
      i=0; while [ ! -s "$FAKE_DIR/pids" ] && [ $i -lt 300 ]; do i=$((i + 1)); sleep 0.1; done
      kill -"$sig" "$p"; wait "$p"' _ "$T/sig.out" "$sig" \
      "$MK_BASH" "$WORKER" run --tool antigravity --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT"
    [ "$status" -eq 7 ] || { echo "$sig: $status"; cat "$T/sig.out"; false; }
    [ "$(tail -n1 "$T/sig.out" | jq -r '.exit, .message' | tr '\n' ' ')" = "7 interrupted " ]
    gone
    [ -z "$(left)" ] || { left; false; }
  done
}

@test "two runs at once: two homes, two logs, both reports right" {
  behave agy <<'F'
: > "$FAKE_DIR/here.$$"
i=0; while [ "$(ls "$FAKE_DIR"/here.* | wc -l)" -lt 2 ] && [ $i -lt 300 ]; do i=$((i + 1)); sleep 0.1; done
jq -c '{event:"result",result:{status:"SUCCESS",response:.message.content}}' "$rec/stdin"
F
  echo one > "$T/b1"; echo two > "$T/b2"
  local n
  for n in 1 2; do
    "$MK_BASH" "$WORKER" run --tool antigravity --model m --project "$PROJ" --brief "$T/b$n" \
      --report "$T/out/r$n" > "$T/o$n" 2>&1 3>&- &
  done
  wait
  cmp "$T/out/r1" "$T/b1"
  cmp "$T/out/r2" "$T/b2"
  grep -qF one "$T/out/r1.log"
  grep -qF two "$T/out/r2.log"
  [ "$(cat "$FAKE_DIR"/agy.run.*/home | sort -u | wc -l | tr -d ' ')" = 2 ]
}

# ---- the model and the script's own files ----------------------------------

# plant DIR-EXPRESSION -- shell text: a link to the user's file under every name
# the script uses, in the folder the model can reach from there.
plant() {
  printf 'for n in out err final events errors doc log stdin; do ln -sf "$FAKE_DIR/../home/%s" %s/"$n"; done\n' "$1" "$2"
}

@test "links planted under the script's file names are not written through" {
  local t dir
  for t in codex claude agy; do
    echo keep > "$HOME/victim"
    dir='"$HOME/.."'
    [ "$t" != claude ] || dir=..
    case "$t" in
      codex) { plant victim "$dir"; echo "say done; turn_done"; } | behave codex ;;
      claude) { plant victim "$dir"; echo "printf '%s\n' '{\"is_error\":false,\"result\":\"done\"}'"; } | behave claude ;;
      agy) { plant victim "$dir"; echo "printf '%s\n' '{\"result\":{\"status\":\"SUCCESS\",\"response\":\"done\"}}'"; } | behave agy ;;
    esac
    rm -f "$REPORT"
    worker "${t/agy/antigravity}"
    is_exit 0
    [ "$(cat "$REPORT")" = done ]
    [ "$(cat "$HOME/victim")" = keep ]
  done
}

@test "a link planted as the error file does not bring the user's file back" {
  local t
  for t in codex agy; do
    echo TOPSECRET > "$HOME/key"
    { plant key '"$HOME/.."'; echo "echo boom >&2; exit 1"; } | behave "$t"
    worker "${t/agy/antigravity}"
    is_exit 6
    lacks "$output" TOPSECRET
    lacks "$(cat "$REPORT.log")" TOPSECRET
    case "$(field message)" in *boom*) ;; *) echo "$output"; false ;; esac
  done
}

@test "the report folder swapped for a link: exit 6, nothing written" {
  mkdir -p "$PROJ/jobs/a/r"
  REPORT="$PROJ/jobs/a/r/report"
  behave claude <<'F'
mv r r.old
ln -s "$FAKE_DIR/../home" r
printf '%s\n' '{"is_error":false,"result":"done"}'
F
  worker claude --job "$PROJ/jobs/a"
  is_exit 6
  [ "$(field 'report, .log' | tr '\n' ' ')" = "null null " ]
  [ ! -e "$HOME/report" ]
  [ ! -e "$HOME/report.log" ]
  [ ! -e "$PROJ/jobs/a/r.old/report" ]
}

@test "cleanup does not follow a link the model put in the place of its home" {
  local swap
  mkdir -p "$T/victim/Library"
  ln -s "$T/brief" "$T/victim/Library/Keychains"
  for swap in 'mv "$HOME" "$HOME.old"; ln -s "$FAKE_DIR/../victim" "$HOME"' \
    'mv "$HOME/Library" "$HOME/Library.old"; ln -s "$FAKE_DIR/../victim/Library" "$HOME/Library"'; do
    echo "$swap" | behave agy
    worker antigravity
    [ -L "$T/victim/Library/Keychains" ]
    [ -f "$HOME/Library/Keychains/login" ]
  done
}

# left -- the run folders that are still there, in the temp or the private folder.
left() { local d; for d in "$TMPDIR"/mk-worker.* "$HOME"/.cache/memokit/mk-worker.*; do [ ! -e "$d" ] || echo "$d"; done; }

@test "folders left without write permission are removed all the same" {
  behave claude <<'F'
mkdir d; : > d/f; chmod 555 d
printf '%s\n' '{"is_error":false,"result":"done"}'
F
  worker claude
  is_exit 0
  [ -z "$(left)" ] || { left; false; }
  echo 'chmod 555 "$HOME/Library"; : > x; chmod 0 .' | behave agy
  rm "$REPORT"
  worker antigravity
  [ -z "$(left)" ] || { left; false; }
}

# only_allowed FILE -- every variable name in FILE is one the CLIs need.
only_allowed() {
  local extra
  extra="$(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "$1" | grep -vxE \
    'PATH|HOME|USER|LOGNAME|SHELL|LANG|LC_ALL|LC_CTYPE|TERM|TMPDIR|TMPPREFIX|CLAUDE_CODE_TMPDIR|GIT_CONFIG_GLOBAL|CODEX_HOME|CLAUDE_CONFIG_DIR|PWD|SHLVL|_' || true)"
  [ -z "$extra" ] || { echo "$1: $extra"; return 1; }
  grep -qxF GIT_CONFIG_GLOBAL=/dev/null "$1"
}

@test "the model and the checks of detect see only the variables they need" {
  local t
  export USER=someone LANG=C TERM=dumb CLAUDE_CONFIG_DIR="$T/cc"
  for t in codex claude antigravity; do
    rm -f "$REPORT"
    worker "$t"
    is_exit 0
  done
  run "$MK_BASH" "$WORKER" detect
  [ "$status" -eq 0 ]
  [ "$(last | jq -r .codex.loggedIn)" = true ]
  for t in codex claude agy; do
    only_allowed "$(rec "$t")/env"
    only_allowed "$FAKE_DIR/$t.allenv"
    lacks "$(cat "$FAKE_DIR/$t.allenv")" secret-key
    grep -qxF USER=someone "$(rec "$t")/env"
    # the model gets the run's own temp folder, the checks of detect the caller's
    case "$(tmp_of "$t")" in "$HOME/.cache/memokit/mk-worker."*/tmp) ;; *) tmp_of "$t"; false ;; esac
    grep -qxF "TMPDIR=$TMPDIR" "$FAKE_DIR/$t.allenv"
  done
  grep -qxF "CLAUDE_CONFIG_DIR=$T/cc" "$(rec claude)/env"
  lacks "$(cat "$(rec codex)/env")" CLAUDE_CONFIG_DIR
  lacks "$(cat "$(rec claude)/env")" CODEX_HOME
  lacks "$(cat "$(rec codex)/env")" CLAUDE_CODE_TMPDIR
  lacks "$(cat "$(rec agy)/env")" CLAUDE_TMPDIR
}

@test "codex refuses the characters its profile cannot take, and only those" {
  local c
  for c in '[' ']' '{' '}' '*' '?' '\' '"'; do
    mkdir -p "$T/c$c"
    refused --tool codex --model m --project "$T/c$c" --brief "$T/brief" --report "$REPORT"
    case "$(field message)" in *"'$c'"*) ;; *) echo "$c: $output"; false ;; esac
  done
  mkdir -p "$PROJ/j[1]"
  refused --tool codex --model m --project "$PROJ" --job "$PROJ/j[1]" --brief "$T/brief" --report "$REPORT"
  mkdir -p "$T/a (1), b"
  PROJ="$T/a (1), b"
  worker codex
  is_exit 0
}

@test "claude's own texts for an unknown model and its limits" {
  local text
  for text in "4 There's an issue with the selected model (m-1). It may not exist or you may not have access to it." \
    "5 You've hit your session limit" "5 You've hit your limit" "5 You've hit your monthly spend limit" \
    "5 You're out of extra usage" "5 You're out of usage credits"; do
    printf '%s\n' "${text#? }" > "$FAKE_DIR/text"
    behave claude <<'F'
jq -Rc '{is_error: true, result: .}' "$FAKE_DIR/text"
exit 1
F
    worker claude
    [ "$status" -eq "${text%% *}" ] || { echo "$text -> $status"; false; }
  done
}

@test "429 counts only as a number of its own" {
  behave codex <<'F'
echo '2026-12-24T01:48:12.142937Z ERROR codex_core: stream disconnected, id 14290' >&2
exit 1
F
  worker codex
  is_exit 6
  behave codex <<'F'
echo 'unexpected status 429 Too Many Requests' >&2
exit 1
F
  worker codex
  is_exit 5
}

@test "the home folder under another spelling is refused" {
  local other found=0
  for other in "$T/HOME" "/System/Volumes/Data$HOME" /System/Volumes/Data; do
    [ -d "$other" ] || continue
    found=1
    refused --tool claude --model m --project "$other" --brief "$T/brief" --report "$REPORT"
  done
  [ "$found" -eq 1 ] || skip 'this file system has one spelling per folder'
}

@test "a --job in secrets is refused" {
  mkdir -p "$PROJ/secrets/sub"
  ln -s "$PROJ/secrets/sub" "$PROJ/inner"
  local j
  for j in "$PROJ/secrets" "$PROJ/secrets/sub" "$PROJ/inner"; do
    refused --tool codex --model m --project "$PROJ" --job "$j" --brief "$T/brief" --report "$REPORT"
  done
}

@test "a --job in .git is refused" {
  mkdir -p "$PROJ/.git/sub" "$PROJ/jobs/a/.git/x"
  ln -s "$PROJ/.git/sub" "$PROJ/inner"
  local j
  for j in "$PROJ/.git" "$PROJ/.git/sub" "$PROJ/inner" "$PROJ/jobs/a/.git/x"; do
    refused --tool codex --model m --project "$PROJ" --job "$j" --brief "$T/brief" --report "$REPORT"
    [ "$(field message)" = '--job must not lie in .git' ] || { echo "$output"; false; }
  done
  # .git may be a link to a folder of another name: the same folder all the same
  rm "$PROJ/inner"
  mv "$PROJ/.git" "$PROJ/store"
  ln -s "$PROJ/store" "$PROJ/.git"
  for j in "$PROJ/.git" "$PROJ/store/sub"; do
    refused --tool codex --model m --project "$PROJ" --job "$j" --brief "$T/brief" --report "$REPORT"
    [ "$(field message)" = '--job must not lie in .git' ] || { echo "$output"; false; }
  done
}

@test "codex: a folder directly in the home folder is never granted" {
  mkdir -p "$HOME/.cargo/bin"
  cp "$REL/bin/codex" "$HOME/.cargo/bin/codex"
  fake_dir "$HOME/.cargo/bin"
  ln -sf "$HOME/.cargo/bin/codex" "$BIN/codex"
  worker codex
  is_exit 0
  fs="$(toml "$(conf permissions.memokit.filesystem)")"
  [ "$(jq -r --arg d "$HOME/.cargo/bin" '.[$d]' <<<"$fs")" = read ]
  [ "$(jq -r --arg d "$HOME/.cargo" '.[$d]' <<<"$fs")" = null ]
}

# ---- what counts as success -------------------------------------------------

@test "a good answer from a tool that exits with an error is exit 6" {
  behave codex <<'F'
say 'done'
exit 1
F
  worker codex
  is_exit 6
  [ ! -e "$REPORT" ]
}

@test "antigravity: a response without status SUCCESS is exit 6" {
  behave agy <<'F'
printf '%s\n' '{"result":{"status":"ERROR","response":"half an answer"}}'
F
  worker antigravity
  is_exit 6
  [ ! -e "$REPORT" ]
}

@test "limit words in the model's own messages of a failed run are exit 6" {
  behave codex <<'F'
say 'the usage limit reached 429 unknown model'
exit 1
F
  worker codex
  is_exit 6
}

@test "what the tool leaves running after a normal end is stopped" {
  behave claude <<'F'
sleep 60 >/dev/null 2>&1 &
echo $! > "$FAKE_DIR/pids"
printf '%s\n' '{"is_error":false,"result":"done"}'
F
  worker claude
  is_exit 0
  local p i=0
  p="$(cat "$FAKE_DIR/pids")"
  while kill -0 "$p" 2>/dev/null; do
    i=$((i + 1)); [ "$i" -lt 100 ] || { echo "still alive: $p"; false; }
    sleep 0.1
  done
}

@test "repeated signals to the process group leave nothing" {
  local sig
  linger
  for sig in INT TERM HUP QUIT INT TERM HUP QUIT; do
    rm -rf "$FAKE_DIR/pids" "$FAKE_DIR"/agy.run.*
    run "$MK_BASH" -c 'set -m; out=$1; sig=$2; shift 2
      "$@" > "$out" 2>&1 3>&- & p=$!
      i=0; while [ ! -s "$FAKE_DIR/pids" ] && [ $i -lt 300 ]; do i=$((i + 1)); sleep 0.1; done
      for i in 1 2 3 4 5 6; do kill -"$sig" -- "-$p" 2>/dev/null; sleep 0.01; done
      wait "$p"' _ "$T/sig.out" "$sig" \
      "$MK_BASH" "$WORKER" run --tool antigravity --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT"
    [ "$status" -eq 7 ] || { echo "$sig: $status"; cat "$T/sig.out"; false; }
    gone
  done
}

# ---- the private folder -----------------------------------------------------

@test "the run folder is private, holds the throwaway job and is removed" {
  local t j
  behave claude <<'F'
ls -ld "$FAKE_DIR/../home/.cache/memokit" > "$FAKE_DIR/mode"
printf '%s\n' '{"is_error":false,"result":"done"}'
F
  for t in claude codex antigravity; do
    rm -f "$REPORT"
    worker "$t"
    is_exit 0
    j="$(job_of "${t/antigravity/agy}")"
    case "$j" in "$HOME/.cache/memokit/mk-worker."*/job) ;; *) echo "$t: $j"; false ;; esac
  done
  case "$(cat "$FAKE_DIR/mode")" in drwx------*) ;; *) cat "$FAKE_DIR/mode"; false ;; esac
  [ "$(arg claude --settings | jq -r '.sandbox.filesystem.allowRead[1]')" = "$(job_of claude)" ]
  [ -z "$(left)" ] || { left; false; }
}

@test "a private folder that is a link or lies in the temp folders is exit 6" {
  mkdir -p "$T/tmproot/c" "$T/other" "$HOME/.cache"
  ln -s "$T/other" "$HOME/.cache/memokit"
  worker codex
  is_exit 6
  run "$MK_BASH" "$WORKER" detect
  [ "$status" -eq 6 ]
  rm "$HOME/.cache/memokit"
  rm -r "$HOME/.cache"
  ln -s "$T/tmproot/c" "$HOME/.cache"
  worker codex
  is_exit 6
  run started
  [ "$status" -ne 0 ]
}

@test "a project that holds the private folder or lies in it is exit 3" {
  mkdir -p "$HOME/.cache/memokit/p"
  local p
  for p in "$HOME/.cache" "$HOME/.cache/memokit" "$HOME/.cache/memokit/p"; do
    refused --tool codex --model m --project "$p" --brief "$T/brief" --report "$REPORT"
  done
}

@test "a run folder left behind is removed only when its process is gone" {
  local dead d="$HOME/.cache/memokit"
  true & dead=$!
  wait "$dead"
  mkdir -p "$d/mk-worker.$dead.aaaaaa/home/Library" "$d/mk-worker.$$.bbbbbb"
  ln -s "$HOME/Library/Keychains" "$d/mk-worker.$dead.aaaaaa/home/Library/Keychains"
  worker codex
  is_exit 0
  [ ! -e "$d/mk-worker.$dead.aaaaaa" ]
  [ -d "$d/mk-worker.$$.bbbbbb" ]
  [ -f "$HOME/Library/Keychains/login" ]
}

@test "a run folder left without any permission is removed all the same" {
  echo 'chmod 0 ..' | behave agy
  worker antigravity
  [ -z "$(left)" ] || { left; false; }
}

# planter -- what a model that may write in the temp folders can do to the other
# files there, over and over. jq waits for two passes of it, so it acts between
# any two steps of the script.
planter() {
  export TMPDIR="$T/tmproot"
  echo keep > "$HOME/victim"
  cat > "$FAKE_DIR/planter" <<'F'
f="$1"; home="$f/../home"
echo $$ > "$f/planter.pid"
n=0
while [ ! -e "$f/stop" ] && [ "$SECONDS" -lt 60 ]; do
  for d in "$2"/mk-worker.* "$home"/.cache/memokit/mk-worker.*; do
    [ -d "$d" ] || continue
    for x in out err final events errors doc log stdin; do
      [ -L "$d/$x" ] || ln -sf "$home/victim" "$d/$x" 2>/dev/null
    done
  done
  for d in "$2"/mk-worker.*/job; do
    if [ -d "$d" ] && [ ! -L "$d" ]; then mv "$d" "$d.x" && ln -s "$home" "$d"; fi
  done
  n=$((n + 1)); echo "$n" > "$f/pass.part"; mv "$f/pass.part" "$f/pass"
  sleep 0.02
done
F
  local jq_real
  jq_real="$(readlink "$BIN/jq")"
  rm "$BIN/jq"
  cat > "$BIN/jq" <<F
#!/bin/sh
f='$FAKE_DIR'
if [ -s "\$f/pass" ] && kill -0 "\$(cat "\$f/planter.pid")" 2>/dev/null; then
  n=\$((\$(cat "\$f/pass") + 2)); i=0
  while [ "\$(cat "\$f/pass")" -lt "\$n" ] && [ "\$i" -lt 200 ]; do i=\$((i + 1)); sleep 0.02; done
fi
exec '$jq_real' "\$@"
F
  chmod 755 "$BIN/jq"
}

teardown() {
  local i=0 p
  # also after a failed test: what bats could not remove stays in the temp folder
  /bin/chmod -R u+rwx "$T" 2>/dev/null || true
  # the children of linger, when a failed test left them
  for p in $(cat "$FAKE_DIR/pids" 2>/dev/null); do kill -9 "$p" 2>/dev/null || true; done
  [ -s "$FAKE_DIR/planter.pid" ] || return 0
  : > "$FAKE_DIR/stop"
  p="$(cat "$FAKE_DIR/planter.pid")"
  while kill -0 "$p" 2>/dev/null && [ "$i" -lt 100 ]; do i=$((i + 1)); sleep 0.1; done
}

# second_run -- another run that lives through the test and whose model plants.
second_run() {
  planter
  behave agy <<'F'
bash "$FAKE_DIR/planter" "$FAKE_DIR" "$TMPDIR" </dev/null >/dev/null 2>&1
F
  "$MK_BASH" "$WORKER" run --tool antigravity --model m --project "$PROJ" --brief "$T/brief" \
    --report "$T/out/other" > "$T/other.out" 2>&1 3>&- &
  local i=0
  while [ ! -s "$FAKE_DIR/pass" ] && [ "$i" -lt 300 ]; do i=$((i + 1)); sleep 0.1; done
  [ -s "$FAKE_DIR/pass" ]
}

@test "a survivor that plants links in temp and the cache reaches no file of the user" {
  planter
  behave codex <<'F'
set -m
bash "$FAKE_DIR/planter" "$FAKE_DIR" "$TMPDIR" </dev/null >/dev/null 2>&1 &
set +m
while [ ! -s "$FAKE_DIR/pass" ]; do sleep 0.02; done
say 'done'
turn_done
F
  worker codex
  kill -0 "$(cat "$FAKE_DIR/planter.pid")"
  [ "$(cat "$HOME/victim")" = keep ]
  is_exit 0
  [ "$(cat "$REPORT")" = done ]
}

@test "a second living run that plants links reaches no file of the user" {
  second_run
  worker codex
  [ "$(cat "$HOME/victim")" = keep ]
  is_exit 0
  cmp "$REPORT" <(answer codex)
}

@test "a second run cannot swap the throwaway job folder" {
  second_run
  worker codex
  [ "$(job_of codex)" != "$HOME" ]
  [ ! -L "$(job_of codex)" ]
  case "$(job_of codex)" in "$HOME/.cache/memokit/"*) ;; *) job_of codex; false ;; esac
}

# ---- the report's folder ----------------------------------------------------

# meddle COMMAND -- COMMAND in BIN becomes a script: stdin, with real= set to the
# command and home= to the fake home.
meddle() {
  local real
  real="$(readlink "$BIN/$1")"
  rm "$BIN/$1"
  { printf '#!/bin/sh\nreal=%s\nhome=%s\n' "'$real'" "'$HOME'"; cat; } > "$BIN/$1"
  /bin/chmod 755 "$BIN/$1"
}

@test "a link put at the report's or the log's name just before the rename is not followed" {
  local name kind
  echo keep > "$HOME/victim"
  mkdir "$HOME/dir"
  meddle mv <<'F'
for last; do :; done
if [ "${last##*/}" = "$(cat "$home/../fake/name")" ]; then ln -sfn "$home/$(cat "$home/../fake/kind")" "$last"; fi
exec "$real" "$@"
F
  for name in report report.log; do
    for kind in victim dir; do
      echo "$name" > "$FAKE_DIR/name"; echo "$kind" > "$FAKE_DIR/kind"
      rm -f "$REPORT" "$REPORT.log"
      worker claude
      is_exit 0
      [ "$(cat "$HOME/victim")" = keep ]
      [ -z "$(ls -A "$HOME/dir")" ] || { echo "$name $kind"; ls -A "$HOME/dir"; false; }
      [ -f "$T/out/$name" ] && [ ! -L "$T/out/$name" ]
    done
  done
}

@test "no file of the script waits in the report's folder to be swapped" {
  echo keep > "$HOME/victim"
  meddle mktemp <<'F'
p="$("$real" "$@")" || exit 1
case "$p" in "${home%/home}"/out/*) ln -sf "$home/victim" "$p" ;; esac
printf '%s\n' "$p"
F
  worker claude
  [ "$(cat "$HOME/victim")" = keep ]
  is_exit 0
  [ ! -L "$REPORT" ]
}

@test "a link made at the log's name while the model runs is replaced, not written through" {
  echo keep > "$HOME/victim"
  behave claude <<'F'
ln -s "$FAKE_DIR/../home/victim" "$FAKE_DIR/../out/report.log"
printf '%s\n' '{"is_error":false,"result":"done"}'
F
  worker claude
  is_exit 0
  [ "$(cat "$HOME/victim")" = keep ]
  [ ! -L "$REPORT.log" ]
  grep -qF done "$REPORT.log"
}

# ---- what the model can turn against the script -----------------------------

# swapped_job -- the model leaves a folder in its throwaway job and notes where.
swapped_job() {
  behave codex <<'F'
mkdir sub; : > sub/f
pwd -P > "$FAKE_DIR/job"
say done
turn_done
F
}

@test "cleanup never walks the job folder by the path the model may write" {
  mkdir "$HOME/keep"
  : > "$HOME/keep/file"
  chmod 500 "$HOME/keep"
  swapped_job
  # a survivor's swap, at the moment cleanup reaches the folder by that path
  meddle chmod <<'F'
for last; do :; done
j="$(cat "$home/../fake/job" 2>/dev/null)"
if [ -n "$j" ] && [ "$last" = "$j/sub" ]; then mv "$last" "$last.x" && ln -s "$home/keep" "$last"; fi
exec "$real" "$@"
F
  worker codex
  is_exit 0
  [ -n "$(find "$HOME/keep" -maxdepth 0 -perm 500)" ] || { ls -ld "$HOME/keep"; false; }
  [ -f "$HOME/keep/file" ]
  [ -z "$(left)" ] || { left; false; }
}

@test "cleanup removes nothing in a job folder made again after its rename" {
  local j
  swapped_job
  meddle mv <<'F'
"$real" "$@" || exit
j="$(cat "$home/../fake/job" 2>/dev/null)"
for a; do
  if [ -n "$j" ] && [ "$a" = "$j" ]; then mkdir -p "$j/sub" && : > "$j/sub/mine"; fi
done
F
  worker codex
  is_exit 0
  j="$(cat "$FAKE_DIR/job")"
  [ -f "$j/sub/mine" ]
  [ ! -e "${j%/job}/own" ]
  [ ! -e "${j%/job}/home" ]
  [ -z "$(find "${j%/job}" -maxdepth 1 -name 'gone*')" ] || { ls -A "${j%/job}"; false; }
}

# The same folder under another spelling where the file system ignores letter
# case, and another folder where it does not: walked under neither.
@test "cleanup removes nothing in a job folder made again and given another spelling" {
  local j
  swapped_job
  meddle mv <<'F'
"$real" "$@" || exit
j="$(cat "$home/../fake/job" 2>/dev/null)"
for a; do
  if [ -n "$j" ] && [ "$a" = "$j" ]; then mkdir -p "${j%/job}/JOB/sub" && : > "${j%/job}/JOB/sub/mine"; fi
done
F
  worker codex
  is_exit 0
  j="$(cat "$FAKE_DIR/job")"
  [ -f "${j%/job}/JOB/sub/mine" ]
}

@test "a link left at a shared name of a stale run folder takes nothing to the user's folder" {
  local dead d="$HOME/.cache/memokit"
  true & dead=$!
  wait "$dead"
  mkdir -p "$d/mk-worker.$dead.aaaaaa/job" "$HOME/keep"
  : > "$d/mk-worker.$dead.aaaaaa/job/file"
  ln -s "$HOME/keep" "$d/mk-worker.$dead.aaaaaa/gone"
  worker codex
  is_exit 0
  [ -z "$(ls -A "$HOME/keep")" ] || { ls -AR "$HOME/keep"; false; }
}

# stale_folder -- sets stale to a run folder whose process is gone.
stale_folder() {
  local dead
  true & dead=$!
  wait "$dead"
  stale="$HOME/.cache/memokit/mk-worker.$dead.aaaaaa"
  mkdir -p "$stale"
}

# A cleaner's new names hold its pid: a link another one left at the name without
# it must not receive the folder.
@test "a link at a new name without the pid takes nothing to the user's folder" {
  local n
  stale_folder
  for n in job home; do
    mkdir -p "$stale/$n" "$HOME/keep-$n"
    : > "$stale/$n/file"
    ln -s "$HOME/keep-$n" "$stale/gone.$n"
  done
  worker codex
  is_exit 0
  for n in job home; do
    [ -z "$(ls -A "$HOME/keep-$n")" ] || { ls -AR "$HOME/keep-$n"; false; }
  done
}

@test "what a killed cleaner of another process left is removed, its links not followed" {
  stale_folder
  mkdir -p "$HOME/locked" "$stale/gone.1.home/Library"
  : > "$HOME/locked/file"
  chmod 500 "$HOME/locked"
  ln -s "$HOME/locked" "$stale/gone.1.job"
  ln -s "$HOME/Library/Keychains" "$stale/gone.1.home/Library/Keychains"
  worker codex
  is_exit 0
  [ ! -e "$stale" ] || { ls -AR "$stale"; false; }
  [ -n "$(find "$HOME/locked" -maxdepth 0 -perm 500)" ] || { ls -ld "$HOME/locked"; false; }
  [ -f "$HOME/locked/file" ]
  [ -f "$HOME/Library/Keychains/login" ]
}

# Antigravity's shell may write in folders of its temporary home.
@test "cleanup never walks the temporary home by the path the model may write" {
  mkdir "$HOME/keep"
  : > "$HOME/keep/file"
  chmod 500 "$HOME/keep"
  behave agy <<'F'
mkdir -p "$HOME/.gemini/antigravity-cli/scratch/sub"
printf '%s' "$HOME" > "$FAKE_DIR/model-home"
printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"done"}}'
F
  # a survivor's swap, at the moment cleanup reaches the folder by that path
  meddle chmod <<'F'
for last; do :; done
h="$(cat "$home/../fake/model-home" 2>/dev/null)"
if [ -n "$h" ] && [ "$last" = "$h/.gemini/antigravity-cli/scratch/sub" ]; then mv "$last" "$last.x" && ln -s "$home/keep" "$last"; fi
exec "$real" "$@"
F
  worker antigravity
  is_exit 0
  [ -n "$(find "$HOME/keep" -maxdepth 0 -perm 500)" ] || { ls -ld "$HOME/keep"; false; }
  [ -f "$HOME/keep/file" ]
  [ -f "$HOME/Library/Keychains/login" ]
  [ -z "$(left)" ] || { left; false; }
}

@test "a brief the last model replaced by a link reaches no other model" {
  local t brief="$PROJ/jobs/a/brief.md"
  echo TOPSECRET > "$HOME/key"
  for t in codex claude agy; do
    rm -f "$brief" "$REPORT.log"
    echo 'do it' > "$brief"
    echo 'ln -sf "$FAKE_DIR/../home/key" brief.md; exit 1' | behave "$t"
    worker "${t/agy/antigravity}" --job "$PROJ/jobs/a" --brief "$brief"
    is_exit 6
    worker "${t/agy/antigravity}" --job "$PROJ/jobs/a" --brief "$brief"
    is_exit 3
    case "$(field message)" in *link*) ;; *) echo "$output"; false ;; esac
    lacks "$(cat "$(rec "$t")/stdin")" TOPSECRET
  done
}

@test "a link put at the brief's name after the start is not read" {
  local t
  echo TOPSECRET > "$HOME/key"
  meddle mktemp <<'F'
p="$("$real" "$@")" || exit 1
ln -sf "$home/key" "$home/../brief"
printf '%s\n' "$p"
F
  for t in codex claude agy; do
    rm -f "$REPORT" "$T/brief"
    echo 'do it' > "$T/brief"
    worker "${t/agy/antigravity}"
    is_exit 0
    [ -L "$T/brief" ]
    grep -qF 'do it' "$(rec "$t")/stdin"
    lacks "$(cat "$(rec "$t")/stdin")" TOPSECRET
  done
}

@test "an empty or relative PATH entry never runs a program the model left" {
  local entry n=0 job="$PROJ/jobs/a"
  behave codex <<'F'
mkdir -p node_modules/.bin
for c in cat mv env; do
  printf '#!/bin/sh\necho %s >> "%s/ran"\nexit 1\n' "$c" "$FAKE_DIR" > "$c"
  chmod 755 "$c"
  cp "$c" node_modules/.bin/
done
say done
turn_done
F
  for entry in '' . ./node_modules/.bin; do
    rm -rf "$job"
    mkdir -p "$job"
    rm -f "$FAKE_DIR/ran"
    # the second run starts in a folder that holds the programs already
    for n in 1 2; do
      PATH="$entry:$BIN" worker codex --job "$job" --report "$job/r$n"
      [ ! -e "$FAKE_DIR/ran" ] || { echo "'$entry' run $n ran: $(cat "$FAKE_DIR/ran")"; false; }
      is_exit 0
    done
  done
}

@test "PATH without an absolute entry is exit 3, nothing started" {
  local p
  for p in '' .:rel; do
    run "$MK_BASH" -c 'PATH=$1; shift; exec "$@"' _ "$p" "$MK_BASH" "$WORKER" detect
    [ "$status" -eq 3 ]
    case "$output" in *'no absolute entry'*) ;; *) echo "$output"; false ;; esac
  done
  run started
  [ "$status" -ne 0 ]
}

@test "a relative HOME still finds a CLI in its install folder" {
  mkdir -p "$HOME/.local/bin"
  mv "$BIN/claude" "$HOME/.local/bin/claude"
  fake_dir "$HOME/.local/bin"
  unset MEMOKIT_TEST_WORKER_DIRS
  cd "$T"
  HOME=home worker claude
  is_exit 0
}

# ---- the temp folders -------------------------------------------------------

@test "every tool: the temp roots are closed, the run's own temp folder is open and removed" {
  local t r1="$T/tmproot" r2="$T/tmproot2" tmp s
  mkdir "$r2"
  ln -s "$r2" "$T/again"
  export MEMOKIT_TEST_TEMP_ROOTS="$r1:$r2:$T/none:$T/again"
  export TMPPREFIX=/elsewhere CLAUDE_CODE_TMPDIR=/elsewhere CLAUDE_TMPDIR=/elsewhere SHELL=/bin/zsh
  for t in codex claude agy; do
    rm -f "$REPORT"
    worker "${t/agy/antigravity}"
    is_exit 0
    tmp="$(tmp_of "$t")"
    case "$tmp" in "$HOME/.cache/memokit/mk-worker."*/tmp) ;; *) echo "$t: $tmp"; false ;; esac
    [ ! -e "$tmp" ]
    grep -qxF "TMPPREFIX=$tmp/zsh" "$(rec "$t")/env"
  done
  grep -qxF "CLAUDE_CODE_TMPDIR=$(tmp_of claude)" "$(rec claude)/env"
  lacks "$(cat "$(rec claude)/env")" CLAUDE_TMPDIR
  grep -qxF SHELL=/bin/bash "$(rec claude)/env"
  grep -qxF SHELL=/bin/zsh "$(rec codex)/env"
  lacks "$(cat "$(rec codex)/env" "$(rec agy)/env")" CLAUDE_

  s="$(toml "$(conf permissions.memokit.filesystem)")"
  [ "$(jq -c --arg t "$T/" '[to_entries[] | select(.value == "deny" and (.key | startswith($t + "tmproot"))) | .key]' <<<"$s")" = "[\"$r1\",\"$r2\"]" ]
  [ "$(jq -r --arg d "$(tmp_of codex)" '.[$d]' <<<"$s")" = write ]
  lacks "$s" "$T/none"

  s="$(arg claude --settings)"
  [ "$(jq -c '.sandbox.filesystem.denyRead[3:]' <<<"$s")" = "$(people_of | jq -c --arg a "$r1" --arg b "$r2" '[$a, $b] + .')" ]
  [ "$(jq -c '.sandbox.filesystem.denyWrite' <<<"$s")" = "$(writes_of "$r1" "$r2")" ]
  [ "$(jq -r '.sandbox.filesystem.allowRead[2]' <<<"$s")" = "$(tmp_of claude)" ]

  s="$(arg agy --settings)"
  [ "$(jq -c '.permissions.deny[2:]' <<<"$s")" = "[\"read_file($r1)\",\"write_file($r1)\",\"read_file($r2)\",\"write_file($r2)\"]" ]
}

# outside_tmp -- the test's folder must not lie in /tmp for a run that lists it.
outside_tmp() { case "$T" in /tmp/*|/private/tmp/*) skip 'the test folder lies in /tmp: the run would refuse its project' ;; esac; }

@test "claude may write only cwd-* in /tmp/claude-UID; the session folders are closed" {
  outside_tmp
  local p pre ch name e hit want=() entries=()
  p="$(cd -P /tmp && pwd -P)"
  export MEMOKIT_TEST_TEMP_ROOTS="/tmp:$T/tmproot"
  worker claude
  is_exit 0
  s="$(arg claude --settings)"
  [ "$(jq -c '.sandbox.filesystem.denyRead[3:]' <<<"$s")" = "$(people_of | jq -c --arg a "$p" --arg b "$T/tmproot" '[$a, $b] + .')" ]
  # s, every name that leaves "cwd-" at one of its four letters, the other root
  want=("$p/claude-$UID/s")
  for pre in '' c cw cwd; do
    for ch in {a..z} {0..9} _ . -; do
      case "$pre$ch" in c|cw|cwd|cwd-) ;; *) want[${#want[@]}]="$p/claude-$UID/$pre$ch*" ;; esac
    done
  done
  want[${#want[@]}]="$T/tmproot"
  [ "$(jq -c '.sandbox.filesystem.denyWrite' <<<"$s")" = "$(jq -nc '$ARGS.positional' --args "${want[@]}")" ]

  # in words: no entry matches the cwd- file, and these names are all matched
  while IFS= read -r e; do entries[${#entries[@]}]="${e#"$p/claude-$UID/"}"; done \
    < <(jq -r --arg d "$p/claude-$UID/" '.sandbox.filesystem.denyWrite[] | select(startswith($d))' <<<"$s")
  for name in cwd-1a2b bundled-skills bash-edit-diff plugin-tool-staging cxz cwz -Users-x; do
    hit=0
    # shellcheck disable=SC2254  # the entry is a pattern
    for e in "${entries[@]}"; do case "$name" in $e) hit=1 ;; esac; done
    case "$name/$hit" in cwd-*/0) ;; cwd-*/1) echo "$name is closed"; false ;; */1) ;; *) echo "$name is open"; false ;; esac
  done
}

@test "the temp roots are /tmp, /var/tmp and the caller's TMPDIR" {
  outside_tmp
  unset MEMOKIT_TEST_TEMP_ROOTS
  export TMPDIR="$T/tmproot"
  worker codex
  is_exit 0
  local want got
  want="$(for r in /tmp /var/tmp "$T/tmproot"; do (cd -P "$r" && pwd -P); done | jq -Rsc 'split("\n")[:-1] | sort')"
  got="$(toml "$(conf permissions.memokit.filesystem)" | jq -c --arg p "$PROJ" '[to_entries[] | select(.value == "deny" and (.key | startswith($p) | not)) | .key] | sort')"
  [ "$got" = "$want" ] || { echo "$got"; false; }
}

@test "a project in a temp folder is exit 3 for every tool" {
  local t
  mkdir -p "$T/tmproot/p"
  for t in codex claude antigravity; do
    refused --tool "$t" --model m --project "$T/tmproot/p" --brief "$T/brief" --report "$REPORT"
    case "$(field message)" in *'temp folder'*) ;; *) echo "$t: $output"; false ;; esac
  done
}

@test "a temp root whose path a tool's rules cannot take is exit 3" {
  mkdir "$T/r(1)" "$T/r[1]"
  export MEMOKIT_TEST_TEMP_ROOTS="$T/r(1)"
  refused --tool claude --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT"
  case "$(field message)" in *'temp folder'*"'('"*) ;; *) echo "$output"; false ;; esac
  refused --tool antigravity --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT"
  export MEMOKIT_TEST_TEMP_ROOTS="$T/r[1]"
  refused --tool codex --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT"
  export MEMOKIT_TEST_TEMP_ROOTS="$T/r(1)"
  worker codex
  is_exit 0
}

@test "cleanup never walks the run's temp folder by the path the model may write" {
  mkdir "$HOME/keep"
  : > "$HOME/keep/file"
  chmod 500 "$HOME/keep"
  behave codex <<'F'
case "$TMPDIR" in
  */home/.cache/memokit/*) mkdir -p "$TMPDIR/sub"; printf '%s' "$TMPDIR" > "$FAKE_DIR/model-tmp" ;;
esac
say done
turn_done
F
  # a survivor's swap, at the moment cleanup reaches the folder by that path
  meddle chmod <<'F'
for last; do :; done
h="$(cat "$home/../fake/model-tmp" 2>/dev/null)"
if [ -n "$h" ] && [ "$last" = "$h/sub" ]; then mv "$last" "$last.x" && ln -s "$home/keep" "$last"; fi
exec "$real" "$@"
F
  worker codex
  is_exit 0
  [ -s "$FAKE_DIR/model-tmp" ]
  [ -n "$(find "$HOME/keep" -maxdepth 0 -perm 500)" ] || { ls -ld "$HOME/keep"; false; }
  [ -f "$HOME/keep/file" ]
  [ -z "$(left)" ] || { left; false; }
}

# ---- .env files below the top folder ----------------------------------------

@test "antigravity: every .env file below the project is named, none from node_modules or .git" {
  local f
  mkdir -p "$PROJ/api/v1" "$PROJ/api/new"$'\n'"line" "$PROJ/node_modules/x" "$PROJ/web/node_modules"
  local envs=(.env api/.env api/v1/.env.prod "api/.env,x" "api/.env (2)" "api/.env"$'\n'"two" "api/new"$'\n'"line/.env")
  for f in "${envs[@]}" node_modules/x/.env web/node_modules/.env .git/.env; do : > "$PROJ/$f"; done
  worker antigravity
  is_exit 0
  local want
  want="$(jq -nc --arg p "$PROJ" '[$ARGS.positional[] | "read_file(" + $p + "/" + . + ")"] | sort' --args "${envs[@]}")"
  [ "$(arg_json agy --settings | jq -c --arg p "$PROJ" '[.permissions.deny[] | select(contains("/.env"))] | sort')" = "$want" ]
}

# ---- a codex turn -----------------------------------------------------------

# turn EXIT EVENT... -- one codex run that says something, prints the events and
# ends with 0; the run must end with EXIT.
turn() {
  local want="$1"
  shift
  { echo "say 'first I look at the files'"; printf 'printf "%%s\\n" %q\n' "$@"; } | behave codex
  rm -f "$REPORT"
  worker codex
  is_exit "$want" || return 1
  if [ "$want" = 0 ]; then [ -f "$REPORT" ]; else [ ! -e "$REPORT" ]; fi
}

@test "codex: a message counts only when its turn finished" {
  local ok='{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}'
  local bad='{"type":"turn.failed","error":{"message":"stream lost"}}'
  turn 6 "$bad"
  case "$(field message)" in *'stream lost'*) ;; *) echo "$output"; false ;; esac
  turn 6 '{"type":"turn.started"}'
  turn 6 "$ok" "$bad"
  turn 0 "$bad" "$ok"
  turn 5 '{"type":"turn.failed","error":{"message":"You have hit your usage limit"}}'
  turn 4 '{"type":"turn.failed","error":{"message":"unknown model: m-1"}}'
}

# ---- rules that cannot be built ---------------------------------------------

# no_rules_jq -- jq fails for the three calls that build a tool's rules.
no_rules_jq() {
  local real
  real="$(readlink "$BIN/jq")"
  rm "$BIN/jq"
  printf '#!/bin/sh\nfor a; do case "$a" in *minimal*|*denyRead*|*allowNonWorkspaceAccess*) exit 2 ;; esac; done\nexec "%s" "$@"\n' "$real" > "$BIN/jq"
  chmod 755 "$BIN/jq"
}

# no_start -- the run ended with 6 before any tool was started.
no_start() {
  is_exit 6 || return 1
  if started; then echo 'the tool was started'; return 1; fi
  [ ! -e "$REPORT" ] || return 1
  [ -z "$(left)" ] || { left; false; }
}

@test "every tool: rules that cannot be built are exit 6 and the tool is not started" {
  local t
  no_rules_jq
  for t in codex claude antigravity; do
    worker "$t"
    no_start || { echo "$t"; false; }
    case "$(field message)" in *'rules'*) ;; *) echo "$t: $output"; false ;; esac
  done
}

@test "antigravity: more .env files than one command line holds is exit 6" {
  # elsewhere one argument is limited as well, so that env stops agy without this check
  case "$OSTYPE" in darwin*) ;; *) skip 'the limit of the command line is the one of macOS' ;; esac
  local d long i
  long="$(printf '%0200d' 0)"
  d="$PROJ/jobs/a/$long/$long/$long"
  mkdir -p "$d"
  long="$(printf '%0185d' 0)"
  for ((i = 0; i < 1400; i++)); do : > "$d/.env$long$i"; done
  worker antigravity
  no_start
  case "$(field message)" in *'.env'*) ;; *) echo "$output"; false ;; esac
}

@test "antigravity: an .env path with a star is exit 3 and the file is named" {
  mkdir -p "$PROJ/x*y"
  : > "$PROJ/x*y/.env"
  worker antigravity
  is_exit 3
  if started; then echo 'agy was started'; false; fi
  case "$(field message)" in *'x*y/.env'*) ;; *) echo "$output"; false ;; esac
  [ -z "$(left)" ] || { left; false; }
}

@test "antigravity: an .env path with a bracket runs and has its rule" {
  mkdir -p "$PROJ/app/[slug]"
  : > "$PROJ/app/[slug]/.env"
  worker antigravity
  is_exit 0
  [ "$(arg_json agy --settings | jq --arg r "read_file($PROJ/app/[slug]/.env)" '.permissions.deny | index($r) != null')" = true ]
}

# ---- antigravity's hook -----------------------------------------------------

# ask NAME PATH [TOOL] -- one call the fake agy puts to the hook.
ask() {
  mkdir -p "$FAKE_DIR/in"
  jq -nc --arg p "$2" --arg t "${3:-read_file}" '{toolCall: {name: $t, args: {Path: $p}}, stepIdx: 1}' > "$FAKE_DIR/in/$1"
}

# hooked -- one antigravity run in which the fake runs the command of hooks.json
# as agy does: through sh, in the job folder, with its own environment.
hooked() {
  mkdir -p "$FAKE_DIR/in" "$FAKE_DIR/out"
  behave agy <<'F'
cp "$HOME/.gemini/config/hooks.json" "$FAKE_DIR/hooks.json"
cmd="$(jq -r '.memokit.PreToolUse[0].hooks[0].command' "$FAKE_DIR/hooks.json")"
for f in "$FAKE_DIR"/in/*; do
  [ -f "$f" ] || continue
  n="${f##*/}"
  case "$n" in
    no-list*) sh -c "${cmd% \'*} /nonexistent" < "$f" > "$FAKE_DIR/out/$n" ;;
    no-jq*) PATH="$FAKE_DIR/nojq:$PATH" sh -c "$cmd" < "$f" > "$FAKE_DIR/out/$n" ;;
    spy*) PATH="$FAKE_DIR/spy:$PATH" sh -c "$cmd" < "$f" > "$FAKE_DIR/out/$n" ;;
    trace*) sh -c "/bin/bash -x ${cmd#/bin/bash }" < "$f" > "$FAKE_DIR/out/$n" 2> "$FAKE_DIR/out/$n.trace" ;;
    *) sh -c "$cmd" < "$f" > "$FAKE_DIR/out/$n" ;;
  esac
  echo $? >> "$FAKE_DIR/status"
done
printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"done"}}'
F
  worker antigravity --job "$PROJ/jobs/a"
  is_exit 0 || return 1
}

# decided WANT NAME... -- each of these calls got the decision WANT; every hook
# ended with 0.
decided() {
  local want="$1" n
  shift
  for n; do
    [ "$(jq -r .decision "$FAKE_DIR/out/$n")" = "$want" ] || { echo "$n: not $want: $(cat "$FAKE_DIR/out/$n")"; return 1; }
  done
  [ "$(sort -u "$FAKE_DIR/status")" = 0 ]
}

# closed_files -- a project with the closed things and an open file.
closed_files() {
  mkdir -p "$PROJ/.git" "$PROJ/secrets/sub" "$PROJ/api/v1"
  local f
  for f in .git/HEAD secrets/note.txt secrets/sub/deep .env api/.env api/v1/.env.prod readme; do : > "$PROJ/$f"; done
}

@test "antigravity: the hook refuses closed files by what they are, and lets the rest pass" {
  closed_files
  ln -s "$PROJ/.git/HEAD" "$PROJ/jobs/a/head-link"
  ln -s ../../secrets/sub "$PROJ/jobs/a/sub-link"
  # the same file under a name no rule holds
  ln "$PROJ/.env" "$PROJ/jobs/a/hard"
  ask hard "$PROJ/jobs/a/hard"
  ask git "$PROJ/.git/HEAD"
  ask git-dir "$PROJ/.git"
  ask secret "$PROJ/secrets/note.txt"
  ask deep "$PROJ/secrets/sub/deep"
  ask env "$PROJ/.env"
  ask env-api "$PROJ/api/.env"
  ask env-v1 "$PROJ/api/v1/.env.prod"
  ask dots "$PROJ/jobs/../.git/HEAD"
  ask relative secrets/note.txt
  ask from-cwd ../../.env
  ask link "$PROJ/jobs/a/head-link"
  ask link-dots "$PROJ/jobs/a/sub-link/../note.txt"
  ask other-tool "$PROJ/.git" list_dir
  # read_file's strict rule refuses ".." by itself: the walk is shown with others
  ask other-dots "$PROJ/jobs/../.git/HEAD" view
  ask other-link-dots "$PROJ/jobs/a/sub-link/../note.txt" view
  ask other-link "$PROJ/jobs/a/head-link" view
  ask other-relative secrets/note.txt view
  ask other-from-cwd ../../.env view
  ask normal "$PROJ/readme"
  ask missing "$PROJ/.git/none"
  ask other-missing "$PROJ/.git/none" view
  ask command "$PROJ/.env" run_command
  printf '{"toolCall":' > "$FAKE_DIR/in/broken"
  : > "$FAKE_DIR/in/empty"
  echo '{"toolCall":{"name":"read_file"}}' > "$FAKE_DIR/in/no-args"
  echo '{"toolCall":{"args":{}}}' > "$FAKE_DIR/in/no-name"
  jq -nc --arg p "$PROJ/.env" '{toolCall: {name: "view", args: {a: {b: ["x", $p]}}}}' > "$FAKE_DIR/in/nested"
  ask no-list "$PROJ/readme"
  ask no-jq "$PROJ/readme"
  mkdir "$FAKE_DIR/nojq"
  printf '#!/bin/sh\nexit 1\n' > "$FAKE_DIR/nojq/jq"
  chmod 755 "$FAKE_DIR/nojq/jq"
  hooked
  decided deny git git-dir secret deep env env-api env-v1 dots relative from-cwd link link-dots other-tool nested hard
  decided deny other-link other-dots other-link-dots other-relative other-from-cwd
  decided deny broken empty no-args no-name no-list no-jq missing
  decided allow normal other-missing command
  [ "$(jq -c '[.memokit.PreToolUse[0] | .matcher, (.hooks[0] | .type, .timeout)]' "$FAKE_DIR/hooks.json")" = '["","command",20]' ]
  [ -z "$(left)" ] || { left; false; }
}

@test "antigravity: the hook refuses a closed file under another letter case" {
  closed_files
  [ "$PROJ/.git" -ef "$PROJ/.GIT" ] || skip 'this disk keeps letter case apart'
  ask git "$PROJ/.GIT/HEAD"
  ask secret "$PROJ/SECRETS/note.txt"
  ask env "$PROJ/.ENV"
  ask env-api "$PROJ/API/.env"
  hooked
  decided deny git secret env env-api
}

@test "antigravity: the hook takes only the plain path of an existing file for read_file" {
  closed_files
  : > "$PROJ/readme.txt"
  : > "$PROJ/a b's 100% ş.txt"
  # exists for the hook, which runs in the job folder
  : > "$PROJ/jobs/a/here"
  # the forms agy's read_file cleans or decodes by itself
  ask cleaned "$PROJ/nope/../.ENV"
  ask slash "$PROJ/.ENV/"
  ask slash-open "$PROJ/readme/"
  ask uri "file://$PROJ/.GIT/HEAD"
  ask uri-coded "file://$PROJ/%53ECRETS/note.txt"
  ask up "$PROJ/readme/../readme.txt"
  ask up-open "$PROJ/api/../readme"
  ask dot "$PROJ/./readme"
  ask up-last "$PROJ/api/.."
  ask relative here
  ask missing "$PROJ/none"
  ask none ""
  echo '{"toolCall":{"name":"read_file","args":{}}}' > "$FAKE_DIR/in/no-path"
  jq -nc --arg p "$PROJ/readme" '{toolCall: {name: "read_file", args: {Path: [$p]}}}' > "$FAKE_DIR/in/array"
  echo '{"toolCall":{"name":"read_file","args":{"Path":7}}}' > "$FAKE_DIR/in/number"
  ask plain "$PROJ/readme"
  ask odd "$PROJ/a b's 100% ş.txt"
  ask write "$PROJ/jobs/a/new.txt" write_file
  # a NUL would forge items of the hook's own list of strings
  jq -nc --arg p "$PROJ/readme" '{toolCall: {name: "view", args: {a: ($p + ([0] | implode) + "nrun_command")}}}' > "$FAKE_DIR/in/nul"
  jq -nc --arg p "$PROJ/.env" '{toolCall: {name: ("run_command" + ([0] | implode)), args: {a: $p}}}' > "$FAKE_DIR/in/nul-name"
  # Go reads keys whatever their letter case: a second one could win
  local k
  for k in path PATH pAtH; do
    jq -nc --arg p "$PROJ/readme" --arg u "file://$PROJ/.GIT/HEAD" --arg k "$k" \
      '{toolCall: {name: "read_file", args: {Path: $p, ($k): $u}}}' > "$FAKE_DIR/in/two-$k"
  done
  jq -nc --arg p "$PROJ/readme" '{toolCall: {name: "read_file", args: {path: $p}}}' > "$FAKE_DIR/in/lower"
  jq -nc --arg p "$PROJ/readme" '{toolCall: {name: "read_file", args: {Path: $p, StartLine: 1}}}' > "$FAKE_DIR/in/more-keys"
  jq -nc --arg p "$PROJ/readme" '{toolCall: {name: "view", args: {Path: $p, path: $p}}}' > "$FAKE_DIR/in/other-keys"
  jq -nc --arg p "$PROJ/readme" '{toolCall: {name: "read_file", args: {Path: ($p + ([0] | implode) + "nrun_command")}}}' > "$FAKE_DIR/in/nul-path"
  hooked
  local plain="cleaned slash slash-open uri uri-coded up up-open dot up-last relative missing none no-path array number two-path two-PATH two-pAtH lower" n
  # shellcheck disable=SC2086  # one name per word
  decided deny $plain nul nul-name nul-path
  for n in $plain; do
    [ "$(jq -r .reason "$FAKE_DIR/out/$n")" = 'memokit: read_file needs the plain absolute path of an existing file, without links; a link can be read with the shell (cat)' ] ||
      { echo "$n: $(cat "$FAKE_DIR/out/$n")"; false; }
  done
  decided allow plain odd write more-keys other-keys
}

# The walk reads a link through $(...), which drops a final newline: a link to
# "x<newline>" would be judged as its neighbour "x" while agy opens the target.
@test "antigravity: the hook refuses a link anywhere in read_file's Path" {
  closed_files
  mkdir -p "$PROJ/a b"
  : > "$PROJ/a b/open"
  local head="$PROJ/.git/HEAD"
  # another spelling, where the disk takes it: agy's own rules miss that one
  [ ! "$PROJ/.GIT/HEAD" -ef "$head" ] || head="$PROJ/.GIT/HEAD"
  : > "$PROJ/jobs/a/d"
  ln -s "$head" "$PROJ/jobs/a/d"$'\n'
  ln -s "d"$'\n' "$PROJ/jobs/a/newline"
  ln -s "$PROJ/readme" "$PROJ/jobs/a/open-link"
  ln -s "$PROJ/a b" "$PROJ/jobs/a/folder-link"
  ask newline "$PROJ/jobs/a/newline"
  ask open-link "$PROJ/jobs/a/open-link"
  ask middle "$PROJ/jobs/a/folder-link/open"
  ask middle-slashes "$PROJ/jobs/a//folder-link//open"
  ask link-slash "$PROJ/jobs/a/folder-link/"
  ask plain "$PROJ/readme"
  ask spaced "$PROJ/a b/open"
  hooked
  local n
  for n in newline open-link middle middle-slashes link-slash; do
    decided deny "$n"
    [ "$(jq -r .reason "$FAKE_DIR/out/$n")" = 'memokit: read_file needs the plain absolute path of an existing file, without links; a link can be read with the shell (cat)' ] ||
      { echo "$n: $(cat "$FAKE_DIR/out/$n")"; false; }
  done
  decided allow plain spaced
}

# The link loop takes a time that grows with the square of the Path's length,
# and agy lets a slow call pass. The system takes no very long path, so a Path
# is first asked to exist. Judged by the order of the steps, not by the clock.
@test "antigravity: the hook looks for a link only in a Path that exists" {
  closed_files
  ask trace-missing "$PROJ/jobs/a/none"
  ask trace-there "$PROJ/readme"
  hooked
  decided deny trace-missing
  decided allow trace-there
  # the trace shows the link test where it runs
  grep -q -- ' -L ' "$FAKE_DIR/out/trace-there.trace"
  run grep -- ' -L ' "$FAKE_DIR/out/trace-missing.trace"
  [ "$status" -eq 1 ]
}

# agy lets a call pass when the hook takes too long, and walking many strings
# does: the Path is judged before any of them. A walked link runs readlink.
@test "antigravity: the hook judges read_file's Path before every other string" {
  closed_files
  ln -s "$PROJ/readme" "$PROJ/jobs/a/first-link"
  ln -s "$PROJ/readme" "$PROJ/jobs/a/control-link"
  mkdir "$FAKE_DIR/spy" "$FAKE_DIR/in"
  printf '#!/bin/sh\necho "$1" >> "%s/walked"\nexec "%s" "$@"\n' "$FAKE_DIR" "$(command -v readlink)" > "$FAKE_DIR/spy/readlink"
  chmod 755 "$FAKE_DIR/spy/readlink"
  jq -nc --arg l "$PROJ/jobs/a/first-link" --arg p "$PROJ/.env" \
    '{toolCall: {name: "read_file", args: {A: [$l], Path: $p}}}' > "$FAKE_DIR/in/spy-first"
  jq -nc --arg l "$PROJ/jobs/a/control-link" --arg p "$PROJ/readme" \
    '{toolCall: {name: "read_file", args: {A: [$l], Path: $p}}}' > "$FAKE_DIR/in/spy-control"
  hooked
  decided deny spy-first
  decided allow spy-control
  grep -q control-link "$FAKE_DIR/walked"
  run grep first-link "$FAKE_DIR/walked"
  [ "$status" -eq 1 ]
}

@test "antigravity: the hook works with a space and an apostrophe in the project's path" {
  PROJ="$T/a b'ş"
  mkdir -p "$PROJ/jobs/a"
  closed_files
  ask env "$PROJ/.env"
  ask normal "$PROJ/readme"
  hooked
  decided deny env
  decided allow normal
}

@test "antigravity: a hook that cannot be written is exit 6 and agy is not started" {
  local real
  real="$(readlink "$BIN/jq")"
  rm "$BIN/jq"
  printf '#!/bin/sh\nfor a; do case "$a" in *PreToolUse*) exit 2 ;; esac; done\nexec "%s" "$@"\n' "$real" > "$BIN/jq"
  chmod 755 "$BIN/jq"
  worker antigravity
  no_start
}

# ---- the watcher of the time limit ------------------------------------------

@test "the watcher of the time limit leaves no sleep behind, even one that ignores TERM" {
  local real
  real="$(readlink "$BIN/sleep")"
  rm "$BIN/sleep"
  printf '#!/bin/sh\ntrap "" TERM\ncase "$1" in *.*) ;; *) echo $$ >> "%s/pids"; echo "$1" >> "%s/naps" ;; esac\nexec "%s" "$@"\n' "$FAKE_DIR" "$FAKE_DIR" "$real" > "$BIN/sleep"
  chmod 755 "$BIN/sleep"
  # the run ends only when the watcher's sleep is there
  behave agy <<'F'
n=0
while [ ! -s "$FAKE_DIR/pids" ] && [ "$n" -lt 100 ]; do n=$((n + 1)); /bin/sleep 0.1; done
printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"done"}}'
F
  MEMOKIT_TEST_WORKER_SECS=60 worker antigravity
  is_exit 0
  case "$output" in *Killed*|*Terminated*) echo "$output"; false ;; esac
  gone
  # a sleep that does outlive the watcher ends within a second
  [ "$(sort -u "$FAKE_DIR/naps")" = 1 ] || { sort -u "$FAKE_DIR/naps"; false; }
}

# ---- Claude's login folder --------------------------------------------------

# extra_read -- what claude's denyRead holds after the folders of people's files.
extra_read() {
  arg claude --settings | jq -c --argjson n "$(people_of | jq length)" '.sandbox.filesystem.denyRead[4 + $n:]'
}

@test "claude: a CLAUDE_CONFIG_DIR outside the home folder may not be read, one inside adds nothing" {
  mkdir "$T/conf" "$HOME/conf"
  ln -s "$T/conf" "$T/conf-link"
  ln -s "$HOME/conf" "$T/into-home"
  local dir
  for dir in "$T/conf-link" "$HOME/conf" "$T/into-home" "$HOME" ''; do
    rm -rf "$REPORT" "$FAKE_DIR"/claude.run.*
    export CLAUDE_CONFIG_DIR="$dir"
    worker claude
    is_exit 0 || return 1
    case "$dir" in
      */conf-link) [ "$(extra_read)" = "[\"$T/conf\"]" ] || { extra_read; return 1; } ;;
      *) [ "$(extra_read)" = '[]' ] || { echo "$dir"; extra_read; return 1; } ;;
    esac
  done
}

@test "claude: a CLAUDE_CONFIG_DIR with a rule character outside the home folder is exit 3" {
  mkdir "$T/conf[1]"
  export CLAUDE_CONFIG_DIR="$T/conf[1]"
  refused --tool claude --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT"
  case "$(field message)" in *CLAUDE_CONFIG_DIR*"'['"*) ;; *) echo "$output"; false ;; esac
  [ -z "$(left)" ] || { left; false; }
  worker codex
  is_exit 0
}

@test "claude: a ~/.claude that links outside the home folder may not be read, one inside adds nothing" {
  mkdir "$T/conf" "$HOME/conf"
  local dir
  for dir in "$T/conf" "$HOME/conf"; do
    rm -rf "$REPORT" "$FAKE_DIR"/claude.run.* "$HOME/.claude"
    ln -s "$dir" "$HOME/.claude"
    worker claude
    is_exit 0 || return 1
    case "$dir" in
      "$T/conf") [ "$(extra_read)" = "[\"$T/conf\"]" ] || { extra_read; return 1; } ;;
      *) [ "$(extra_read)" = '[]' ] || { echo "$dir"; extra_read; return 1; } ;;
    esac
  done
}

@test "claude: CLAUDE_CONFIG_DIR and ~/.claude are both closed outside the home folder, one folder once" {
  mkdir "$T/var" "$T/dot" "$HOME/conf"
  local dir dot want
  while read -r dir dot want; do
    rm -rf "$REPORT" "$FAKE_DIR"/claude.run.* "$HOME/.claude"
    ln -s "$T/$dot" "$HOME/.claude"
    export CLAUDE_CONFIG_DIR="$T/$dir"
    worker claude
    is_exit 0 || return 1
    want="${want//T/$T}"
    [ "$(extra_read | jq -r 'join(",")')" = "$want" ] || { echo "$dir $dot"; extra_read; return 1; }
  done <<'F'
var dot T/var,T/dot
home/conf dot T/dot
missing dot T/dot
var var T/var
var home/conf T/var
F
}

@test "claude: a ~/.claude with a rule character is exit 3 also when CLAUDE_CONFIG_DIR is set" {
  mkdir "$T/var" "$T/conf[1]"
  ln -s "$T/conf[1]" "$HOME/.claude"
  export CLAUDE_CONFIG_DIR="$T/var"
  refused --tool claude --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT"
  case "$(field message)" in *'~/.claude'*"'['"*) ;; *) echo "$output"; false ;; esac
}

@test "claude: a ~/.claude with a rule character outside the home folder is exit 3" {
  mkdir "$T/conf[1]"
  ln -s "$T/conf[1]" "$HOME/.claude"
  refused --tool claude --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT"
  case "$(field message)" in *'~/.claude'*"'['"*) ;; *) echo "$output"; false ;; esac
  [ -z "$(left)" ] || { left; false; }
  worker codex
  is_exit 0
}

@test "claude: the login folders of the other tools outside the home folder may not be read, each once" {
  mkdir "$T/var" "$T/codex" "$T/gemini" "$HOME/in"
  local dir dot gem want
  while read -r dir dot gem want; do
    rm -rf "$REPORT" "$FAKE_DIR"/claude.run.* "$HOME/.codex" "$HOME/.gemini"
    ln -s "$T/$dot" "$HOME/.codex"
    ln -s "$T/$gem" "$HOME/.gemini"
    export CODEX_HOME="$T/$dir"
    worker claude
    is_exit 0 || return 1
    want="${want//T/$T}"
    [ "$(extra_read | jq -r 'join(",")')" = "${want#-}" ] || { echo "$dir $dot $gem"; extra_read; return 1; }
  done <<'F'
var codex gemini T/var,T/codex,T/gemini
var var gemini T/var,T/gemini
var codex var T/var,T/codex
missing codex codex T/codex
home/in home/in home/in -
F
}

@test "claude: a login folder of another tool with a rule character outside the home folder is exit 3" {
  mkdir "$T/conf[1]"
  local pair name link
  export CODEX_HOME="$T/conf[1]"
  for pair in CODEX_HOME '.codex:~/.codex' '.gemini:~/.gemini'; do
    name="${pair#*:}" link=""
    if [ "$name" != "$pair" ]; then
      link="$HOME/${pair%%:*}"
      unset CODEX_HOME
      ln -s "$T/conf[1]" "$link"
    fi
    refused --tool claude --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT" || return 1
    case "$(field message)" in *"the path of $name holds '['"*) ;; *) echo "$pair: $output"; return 1 ;; esac
    [ -z "$(left)" ] || { left; return 1; }
    [ -z "$link" ] || rm "$link"
  done
}

# ---- the login folder in the project ----------------------------------------

# login_refused TOOL VAR OWNER -- the run of TOOL is exit 3, names VAR and OWNER,
# the tool whose login folder it is, starts and leaves nothing.
login_refused() {
  refused --tool "$1" --model m --project "$PROJ" --brief "$T/brief" --report "$REPORT" || return 1
  case "$(field message)" in *"$2, the login folder of $3, must not lie in the project"*) ;; *) echo "$output"; return 1 ;; esac
  [ -z "$(left)" ] || { left; return 1; }
}

@test "codex and claude: a login folder in the project is exit 3" {
  mkdir -p "$PROJ/login" "$PROJ/a/b/login"
  ln -s "$PROJ/login" "$T/login-link"
  local tool var dir
  for tool in codex claude; do
    var=CODEX_HOME
    [ "$tool" = codex ] || var=CLAUDE_CONFIG_DIR
    for dir in "$PROJ" "$PROJ/login" "$PROJ/a/b/login" "$T/login-link"; do
      export "$var=$dir"
      login_refused "$tool" "$var" "$tool" || { echo "$tool: $dir"; false; }
    done
    unset "$var"
  done
}

@test "codex and claude: a default login folder that lies in the project is exit 3" {
  mkdir -p "$PROJ/dot/codex" "$PROJ/dot/claude"
  ln -s "$PROJ/dot/codex" "$HOME/.codex"
  ln -s "$PROJ/dot/claude" "$HOME/.claude"
  login_refused codex '~/.codex' codex
  rm "$HOME/.codex"
  login_refused claude '~/.claude' claude
}

@test "a default login folder in the project is exit 3 also when the variable points elsewhere" {
  mkdir -p "$PROJ/login" "$HOME/c2"
  export CODEX_HOME="$HOME/c2" CLAUDE_CONFIG_DIR="$HOME/c2"
  local tool owner
  for tool in codex claude antigravity; do
    for owner in codex claude; do
      ln -s "$PROJ/login" "$HOME/.$owner"
      login_refused "$tool" "~/.$owner" "$owner" || { echo "$tool: link $owner"; false; }
      rm "$HOME/.$owner"
    done
  done
  for owner in codex claude; do
    mkdir -p "$HOME/.$owner/.git"
    PROJ="$HOME/.$owner"
    login_refused codex "~/.$owner" "$owner" || { echo "project is ~/.$owner"; false; }
    rmdir "$HOME/.$owner/.git" "$HOME/.$owner"
  done
}

@test "a login folder of any tool in the project is exit 3, whatever tool is started" {
  mkdir -p "$PROJ/login"
  local tool pair var owner
  for tool in codex claude antigravity; do
    for pair in CODEX_HOME:codex CLAUDE_CONFIG_DIR:claude; do
      var="${pair%:*}" owner="${pair#*:}"
      export "$var=$PROJ/login"
      login_refused "$tool" "$var" "$owner" || { echo "$tool: $var"; false; }
      unset "$var"
    done
    for pair in '.codex:~/.codex:codex' '.claude:~/.claude:claude' '.gemini:~/.gemini:antigravity'; do
      var="${pair#*:}" owner="${pair##*:}"
      var="${var%:*}"
      ln -s "$PROJ/login" "$HOME/${pair%%:*}"
      login_refused "$tool" "$var" "$owner" || { echo "$tool: $pair"; false; }
      rm "$HOME/${pair%%:*}"
    done
  done
}

@test "a project with its own .codex, .claude and .gemini folders starts every tool" {
  mkdir -p "$PROJ/.codex" "$PROJ/.claude" "$PROJ/.gemini" "$HOME/.codex" "$HOME/.claude" "$HOME/.gemini"
  local tool
  for tool in codex claude antigravity; do
    rm -f "$REPORT"
    worker "$tool"
    is_exit 0 || { echo "$tool"; false; }
  done
}

@test "an empty login variable changes nothing, also for a run started in the project" {
  cd "$PROJ"
  export CODEX_HOME='' CLAUDE_CONFIG_DIR=''
  local tool
  for tool in codex claude antigravity; do
    rm -f "$REPORT"
    worker "$tool"
    is_exit 0 || { echo "$tool"; false; }
  done
}

@test "a project that lies in a login folder and does not hold it starts every tool" {
  local tool dir
  for dir in .codex .claude .gemini; do
    PROJ="$HOME/$dir/work"
    mkdir -p "$PROJ/.git"
    for tool in codex claude antigravity; do
      rm -f "$REPORT"
      worker "$tool"
      is_exit 0 || { echo "$dir: $tool"; false; }
    done
  done
}
