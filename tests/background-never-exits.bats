#!/usr/bin/env bats
load helpers

# check-background-never-exits.sh: PreToolUse (Bash) warning when a command that
# never exits is started with run_in_background: true. Warning only.

EN_CFG='{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
setup() { mk_project "$EN_CFG"; }

# pl BG COMMAND [CWD] -- BG is true, false or - (field absent).
pl() {
  local bg="$1" cmd="$2" cwd="${3:-$PROJ}"
  jq -nc --arg c "$cmd" --arg cwd "$cwd" --arg bg "$bg" \
    '{hook_event_name:"PreToolUse",session_id:"s1",tool_name:"Bash",tool_input:({command:$c} + (if $bg=="-" then {} else {run_in_background:($bg=="true")} end)),cwd:$cwd}'
}
bg() { run_hook check-background-never-exits.sh "$(pl true "$1" "${2:-$PROJ}")"; }
silent() { [ "$status" -eq 0 ] && [ -z "$output" ]; }
warned() { [ "$status" -eq 0 ]; [[ "$(ctx)" == *"$1"* ]] || { echo "ctx: $(ctx)"; false; }; }

@test "each built-in pattern in a background call warns and names the pattern" {
  for c in 'expo run:ios' 'expo start' 'npm run dev' 'npm start' 'vite' 'vite dev' 'vite serve' 'next dev' 'dotnet watch' 'tail -f' 'tail -F'; do
    bg "cd app && $c --port 1"
    warned "($c)"
    [ "$(printf '%s' "$output" | jq -r '.hookSpecificOutput.hookEventName')" = "PreToolUse" ]
  done
}

@test "the same commands in the foreground are silent (field absent or false)" {
  for c in 'expo run:ios' 'npm start' 'tail -f log'; do
    run_hook check-background-never-exits.sh "$(pl - "$c")"; silent
    run_hook check-background-never-exits.sh "$(pl false "$c")"; silent
  done
}

@test "an ampersand in a foreground command is silent" {
  run_hook check-background-never-exits.sh "$(pl - 'nohup expo start > /tmp/x.log 2>&1 &')"; silent
}

@test "a background call without a pattern is silent" {
  bg 'npm run build'; silent
  bg 'ls -la'; silent
}

@test "token anchors: vitest, vite build, mytail -f, npm starter are silent" {
  for c in 'vitest run' 'vite build' 'vite optimize' 'mytail -f x' 'npm starter' 'npm run devtools' 'my-vite dev'; do
    bg "$c"; silent || { echo "warned: $c"; false; }
  done
}

@test "runs of blanks between words still match" {
  bg 'npm    run   dev'; warned '(npm run dev)'
  bg "$(printf 'expo\trun:ios')"; warned '(expo run:ios)'
}

@test "the message names the first pattern that matched" {
  bg 'tail -f x; npm start'
  warned '(npm start)'
}

@test "script reference forms: bash, sh, ./x.sh, cd app && ./x.sh" {
  printf '#!/bin/sh\nexpo start\n' > "$PROJ/x.sh"
  for c in "bash $PROJ/x.sh" "sh $PROJ/x.sh" "$PROJ/x.sh" "cd app && $PROJ/x.sh" "zsh '$PROJ/x.sh'"; do
    bg "$c"
    warned '(expo start in '
    warned "x.sh)"
  done
}

@test "a relative script path resolves against the payload cwd, and is named as written" {
  mkdir -p "$PROJ/app"
  printf 'npm run dev\n' > "$PROJ/app/x.sh"
  bg 'bash x.sh' "$PROJ/app"
  warned '(npm run dev in x.sh)'
  bg './x.sh' "$PROJ/app"
  warned '(npm run dev in ./x.sh)'
  bg 'bash x.sh' "$PROJ"
  silent
}

@test "a pattern only in a comment line of the script is silent" {
  printf '#!/bin/sh\n  # expo start here\necho hi\n' > "$PROJ/x.sh"
  bg "bash $PROJ/x.sh"; silent
}

@test "second-level scripts are not followed" {
  printf 'npm start\n' > "$PROJ/y.sh"
  printf 'bash %s/y.sh\n' "$PROJ" > "$PROJ/x.sh"
  bg "bash $PROJ/x.sh"; silent
}

@test "only the first 3 script references are read" {
  printf 'echo\n' > "$PROJ/a.sh"
  printf 'npm start\n' > "$PROJ/d.sh"
  bg "bash $PROJ/a.sh && bash $PROJ/a.sh && bash $PROJ/a.sh && bash $PROJ/d.sh"; silent
}

@test "missing, directory and unreadable scripts are silent" {
  bg "bash $PROJ/nope.sh"; silent
  mkdir "$PROJ/dir.sh"
  bg "bash $PROJ/dir.sh"; silent
  printf 'npm start\n' > "$PROJ/u.sh"; chmod 000 "$PROJ/u.sh"
  bg "bash $PROJ/u.sh"; silent
  chmod 600 "$PROJ/u.sh"
}

@test "background.neverExits: literal substring in the command and in a script" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","background":{"neverExits":["serve.py","a.b(c"]}}'
  bg 'python serve.py'; warned '(serve.py)'
  bg 'echo a.b(c'; warned '(a.b(c)'
  bg 'python servexpy'; silent
  printf 'python serve.py\n' > "$PROJ/x.sh"
  bg "bash $PROJ/x.sh"; warned '(serve.py in '
}

@test "a regex metacharacter in a project entry is literal" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","background":{"neverExits":["a.c"]}}'
  bg 'run abc'; silent
  bg 'run a.c'; warned '(a.c)'
}

@test "invalid background config takes the config error path (no warning)" {
  for v in '"x"' '{"neverExits":"a"}' '{"neverExits":[""]}' '{"neverExits":[1]}' '[]'; do
    mk_project "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"DMO\"},\"background\":$v}"
    run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_resolve_root '{}'; mk_load_config; echo \"\$MK_CONFIG_ERR\""
    [ "$output" = "background" ] || { echo "accepted: $v -> $output"; false; }
    bg 'npm start'; silent
  done
}

@test "background is a known config key, default list empty" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"background":{}}'
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_resolve_root '{}'; mk_load_config; printf '[%s]%s' \"\$MK_CONFIG_WARN\" \"\$MK_BG_NEVER_EXITS_JSON\""
  [ "$output" = "[][]" ]
}

@test "not a memokit project, non-Bash tool, garbage payload: silent, exit 0" {
  local p; p="$(pl true 'npm start')"
  mk_project none
  run_hook check-background-never-exits.sh "$p"; silent
  mk_project "$EN_CFG"
  run_hook check-background-never-exits.sh "$(printf '%s' "$p" | jq -c '.tool_name="Edit"')"; silent
  run_hook check-background-never-exits.sh '{"run_in_background": true, not json'; silent
  run_hook check-background-never-exits.sh ''; silent
  run_hook check-background-never-exits.sh '"run_in_background":true'; silent
}

@test "output is valid JSON with PreToolUse and no permission decision" {
  bg 'npm start'
  printf '%s' "$output" | jq -e '.hookSpecificOutput.hookEventName=="PreToolUse" and (.hookSpecificOutput|has("permissionDecision")|not) and (has("decision")|not)' >/dev/null
  [[ "$(ctx)" == *"DMO"* ]]
}

@test "the message is Turkish when language is tr" {
  mk_project
  bg 'npm start'
  [[ "$(ctx)" == *"Bu komut"* ]] || { echo "ctx: $(ctx)"; false; }
  [[ "$(ctx)" == *"(npm start)"* ]]
}

@test "the message is English when language is en" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
  bg 'npm start'
  [[ "$(ctx)" == *"This command does not exit (npm start)"* ]] || { echo "ctx: $(ctx)"; false; }
}

@test "no early-exit shortcut breaks a spaced JSON payload" {
  run_hook check-background-never-exits.sh "$(pl true 'npm start' | jq .)"
  warned '(npm start)'
}

@test "bash 3.2-safe: no associative arrays, mapfile or case-conversion expansions" {
  run grep -nE 'declare -A|local -A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)' "$HOOKS/check-background-never-exits.sh"
  [ "$status" -ne 0 ]
}

@test "the jq check confirms run_in_background is the JSON boolean true" {
  local base
  base="$(jq -nc --arg cwd "$PROJ" '{hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$cwd}')"
  # string "true": passes the raw-text prefilter, must stay silent
  run_hook check-background-never-exits.sh "$(printf '%s' "$base" | jq -c '.tool_input={command:"npm start",run_in_background:"true"}')"; silent
  # false, with true later in the payload
  run_hook check-background-never-exits.sh "$(printf '%s' "$base" | jq -c '.tool_input={command:"npm start",run_in_background:false} | .other=true')"; silent
  run_hook check-background-never-exits.sh "$(printf '%s' "$base" | jq -c '.tool_input={command:"npm start",run_in_background:false} | .cwd="/tmp/true"')"; silent
  # null
  run_hook check-background-never-exits.sh "$(printf '%s' "$base" | jq -c '.tool_input={command:"npm start",run_in_background:null} | .other=true')"; silent
}

@test "a 256 KB script body of near-matches is fast and silent; the real pattern last still warns" {
  yes 'mytail -f x' 2>/dev/null | head -c 262000 > "$PROJ/big.sh"
  local t0 t1
  t0="$(date +%s)"
  bg "bash $PROJ/big.sh"
  t1="$(date +%s)"
  echo "256 KB near-match seconds: $((t1 - t0))"
  silent
  [ $((t1 - t0)) -lt 3 ]
  printf '\nnpm start\n' >> "$PROJ/big.sh"
  t0="$(date +%s)"
  bg "bash $PROJ/big.sh"
  t1="$(date +%s)"
  warned "(npm start in "
  [ $((t1 - t0)) -lt 3 ]
}

@test "a long near-match command is fast and silent" {
  local c; c="$(yes 'invite' 2>/dev/null | head -n 6000 | tr '\n' ' ')"
  local t0 t1; t0="$(date +%s)"
  bg "$c"
  t1="$(date +%s)"
  silent
  [ $((t1 - t0)) -lt 3 ]
}

@test "a project entry with a newline or carriage return is a config error" {
  for v in '"multi\nline"' '"a\rb"'; do
    mk_project "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"DMO\"},\"background\":{\"neverExits\":[$v]}}"
    run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_resolve_root '{}'; mk_load_config; echo \"\$MK_CONFIG_ERR\""
    [ "$output" = "background" ] || { echo "accepted: $v -> $output"; false; }
  done
}

@test "the schema refuses a neverExits entry with a line break" {
  run jq -e '.properties.background.properties.neverExits.items.pattern | test("\\\\n")' "$MK_REPO/schema/memokit.schema.json"
  [ "$status" -eq 0 ]
}

@test "vite followed by a backslash-newline continuation and build is silent; with dev it warns" {
  printf 'vite \\\n  build\n' > "$PROJ/x.sh"
  bg "bash $PROJ/x.sh"; silent
  printf 'vite  \\\n   optimize --x\n' > "$PROJ/x.sh"
  bg "bash $PROJ/x.sh"; silent
  printf 'vite \\\n  dev\n' > "$PROJ/x.sh"
  bg "bash $PROJ/x.sh"; warned '(vite dev in '
  printf 'vite \\\n  --host\n' > "$PROJ/x.sh"
  bg "bash $PROJ/x.sh"; warned '(vite in '
  bg 'vite build vite build vite build'; silent
  bg 'vite build; vite'; warned '(vite)'
  bg 'vite buildx'; warned '(vite)'
}

@test "project entries are literal against glob characters" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en","background":{"neverExits":["x*y","a[b]c"]}}'
  bg 'run xzzy'; silent
  bg 'run x*y'; warned '(x*y)'
  bg 'run abc'; silent
  bg 'run a[b]c'; warned '(a[b]c)'
}

@test "a 256 KB tab-indented continuation body is fast and silent; a real pattern last still warns" {
  yes "$(printf '\techo a \\')" 2>/dev/null | head -c 262000 > "$PROJ/tabs.sh"
  local t0 t1
  t0="$(date +%s)"; bg "bash $PROJ/tabs.sh"; t1="$(date +%s)"
  echo "tab+continuation seconds: $((t1 - t0))"
  silent
  [ $((t1 - t0)) -lt 3 ]
  printf '\n\tnpm start\n' >> "$PROJ/tabs.sh"
  t0="$(date +%s)"; bg "bash $PROJ/tabs.sh"; t1="$(date +%s)"
  warned "(npm start in "
  [ $((t1 - t0)) -lt 3 ]
}

@test "a 29 KB tab-only script and a command with thousands of tabs are fast and silent" {
  yes "$(printf '\techo a')" 2>/dev/null | head -c 29000 > "$PROJ/t.sh"
  local t0 t1 c
  t0="$(date +%s)"; bg "bash $PROJ/t.sh"; t1="$(date +%s)"
  echo "29 KB tab seconds: $((t1 - t0))"
  silent
  [ $((t1 - t0)) -lt 3 ]
  c="$(yes "$(printf 'a\tb')" 2>/dev/null | head -n 4000 | tr '\n' ' ')"
  t0="$(date +%s)"; bg "$c"; t1="$(date +%s)"
  silent
  [ $((t1 - t0)) -lt 3 ]
}
