#!/usr/bin/env bats
load helpers

@test "hooks.json wires the 20 hook entries with legacy timeouts" {
  run jq -r '[.hooks | to_entries[] | .key as $e | .value[] | .matcher as $m | .hooks[] | "\($e)|\($m // "")|\(.command | sub(".*/hooks/"; "") | gsub("\""; ""))|\(.timeout)"] | sort | .[]' "$HOOKS/hooks.json"
  [ "$output" = "$(printf '%s\n' \
    'PreCompact||precompact-handoff.sh|5' \
    'PostToolUse|Bash|check-disk.sh|5' \
    'PostToolUse|PushNotification|mark-push.sh|5' \
    'PostToolUseFailure|Bash|check-disk.sh|5' \
    'PreToolUse|Bash|Edit|Write|MultiEdit|NotebookEdit|Delete|guard-destructive.sh|5' \
    'PreToolUse|Bash|Agent|Task|SendMessage|guard-subagent-authority.sh|5' \
    'PreToolUse|Bash|check-background-never-exits.sh|5' \
    'PreToolUse|Bash|check-disk.sh|5' \
    'PreToolUse|Read|convert-read.sh|60' \
    'PreToolUse|Edit|Write|MultiEdit|NotebookEdit|Bash|Delete|guard-edit.sh|5' \
    'SessionStart|startup|resume|clear|compact|session-start-wm.sh 1|15' \
    'SessionStart|startup|resume|clear|compact|session-start-wm.sh 2|15' \
    'SessionStart|startup|resume|clear|compact|session-start.sh|15' \
    'Stop||check-context-budget.sh|8' \
    'Stop||check-disk.sh|10' \
    'Stop||check-handoff-close.sh|8' \
    'Stop||check-push-wait.sh|8' \
    'Stop||check-state-stale.sh|8' \
    'SubagentStop||check-subagent-background.sh|5' \
    'SubagentStop||check-subagent-scratch.sh|10' \
    'SessionStart|startup|resume|clear|compact|content-open.sh|15' \
    'Stop||content-context.sh|8' \
    'UserPromptSubmit||inject-rules.sh|5' | LC_ALL=C sort)" ]
}

@test "hooks.json has no close-window entry" {
  run jq -r '.. | .command? // empty' "$HOOKS/hooks.json"
  [ "$status" -eq 0 ]
  case "$output" in *close-window*) echo "$output"; false ;; esac
  [ ! -e "$HOOKS/close-window.sh" ]
}

@test "hooks.json has no PermissionRequest and no check-integrity" {
  run jq -r '(.hooks | keys[]), (.. | .command? // empty)' "$HOOKS/hooks.json"
  [ "$status" -eq 0 ]
  case "$output" in *PermissionRequest*|*check-integrity*|*record-permission*) echo "$output"; false ;; esac
  [ ! -e "$HOOKS/check-integrity.sh" ]
  [ ! -e "$HOOKS/record-permission.sh" ]
  [ ! -e "$HOOKS/lib/integrity.sh" ]
}

@test "every wired script exists and is executable" {
  [ -x "$HOOKS/adapter.sh" ]
  for s in $(jq -r '.. | .command? // empty' "$HOOKS/hooks.json" | sed 's#.*/hooks/##; s#"##g; s# .*##'); do
    [ -x "$HOOKS/$s" ] || { echo "not executable: $s"; false; }
  done
}

@test "no command goes around the adapter" {
  run jq -r '.. | .command? // empty | select(test("^\"\\$\\{CLAUDE_PLUGIN_ROOT\\}/hooks/adapter\\.sh\" \"\\$\\{CLAUDE_PLUGIN_ROOT\\}/hooks/[a-z-]+\\.sh\"( [0-9]+)?$") | not)' "$HOOKS/hooks.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { echo "$output"; false; }
}

@test "all hooks silent without config (except session-start hint)" {
  mk_project none; mkdir -p "$PROJ/.claude/hooks"   # legacy project shape
  for h in guard-edit.sh guard-subagent-authority.sh guard-destructive.sh inject-rules.sh session-start.sh check-state-stale.sh check-handoff-close.sh check-push-wait.sh check-context-budget.sh check-subagent-background.sh check-subagent-scratch.sh precompact-handoff.sh check-disk.sh check-background-never-exits.sh convert-read.sh mark-push.sh; do
    run_hook "$h" "$(write_payload "$PROJ/src/A.cs" a1)"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "not silent: $h"; false; }
  done
}

@test "all hooks silent in a legacy repo launched from a subdirectory" {
  mk_project none; mkdir -p "$PROJ/.claude/hooks"   # legacy project shape
  export CLAUDE_PROJECT_DIR="$PROJ/src"
  p="$(jq -nc --arg f "$PROJ/src/A.cs" --arg cwd "$PROJ/src" '{tool_name:"Write",tool_input:{file_path:$f,content:"x"},agent_id:"a1",cwd:$cwd}')"
  errf="$(mktemp "${MK_FIXTMP}/mkerr.XXXXXX")"
  for h in guard-edit.sh guard-subagent-authority.sh guard-destructive.sh inject-rules.sh session-start.sh check-state-stale.sh check-handoff-close.sh check-push-wait.sh check-context-budget.sh check-subagent-background.sh check-subagent-scratch.sh precompact-handoff.sh check-disk.sh check-background-never-exits.sh convert-read.sh mark-push.sh; do
    rc=0
    out="$(printf '%s' "$p" | "$MK_BASH" "$HOOKS/$h" 2>"$errf")" || rc=$?
    [ "$rc" -eq 0 ] || { echo "rc=$rc: $h"; false; }
    [ -z "$out" ] || { echo "stdout from $h: $out"; false; }
    [ ! -s "$errf" ] || { echo "stderr from $h: $(cat "$errf")"; false; }
  done
}
