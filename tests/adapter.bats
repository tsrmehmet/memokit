#!/usr/bin/env bats
# hooks/adapter.sh: one adapter in front of every hook (Claude Code, Copilot,
# Grok Build/cursor). Recorded payloads: tests/fixtures/payloads.
load helpers

FIX="$MK_REPO/tests/fixtures/payloads"

# A copy of the adapter beside stub hooks: each stub logs its stdin, MK_TOOL
# and arguments; a file `behave` (sourced, payload in $p) sets its answer.
mk_stub() {
  STUB="$(mktemp -d "${MK_FIXTMP}/stub.XXXXXX")"
  cp "$HOOKS/adapter.sh" "$STUB/"
  ln -s "$HOOKS/lib" "$STUB/lib"
  ln -s "$HOOKS/messages" "$STUB/messages"
  local h
  for h in guard-edit.sh guard-destructive.sh guard-subagent-authority.sh session-start.sh inject-rules.sh check-state-stale.sh check-context-budget.sh check-handoff-close.sh check-push-wait.sh check-subagent-background.sh check-subagent-scratch.sh content-open.sh content-context.sh precompact-handoff.sh; do
    cat > "$STUB/$h" <<'EOF'
#!/usr/bin/env bash
d="${0%/*}"; n="${0##*/}"
i=1; while [ -e "$d/$n.$i.in" ]; do i=$((i+1)); done
cat > "$d/$n.$i.in"
printf '%s' "${MK_TOOL:-unset}" > "$d/$n.$i.tool"
printf '%s\n' "$@" > "$d/$n.$i.args"
p="$(cat "$d/$n.$i.in")"
[ -f "$d/behave" ] && . "$d/behave"
exit 0
EOF
    chmod +x "$STUB/$h"
  done
}

# forget what the stubs have logged
mk_stub_clear() { find "$STUB" -name '*.sh.*' -type f -delete; }

# ad HOOK PAYLOAD [ARGS...] -- stdout in $STUB/out, stderr in $STUB/err, $rc.
ad() {
  local h="$1"; printf '%s' "$2" > "$STUB/payload"; shift 2
  rc=0
  "$MK_BASH" "$STUB/adapter.sh" "/somewhere/hooks/$h" "$@" < "$STUB/payload" > "$STUB/out" 2> "$STUB/err" || rc=$?
}
calls() { local n=0; while [ -e "$STUB/$1.$((n+1)).in" ]; do n=$((n+1)); done; printf '%s' "$n"; }
seen() { cat "$STUB/$1.${2:-1}.in"; }
field() { jq -r "$2" "$STUB/$1.${3:-1}.in"; }
fx() { cat "$FIX/$1.json"; }
patch_payload() { # TOOL_INPUT_TEXT [jq-extra]
  jq -nc --arg t "$1" "{hook_event_name:\"PreToolUse\",session_id:\"s1\",timestamp:\"2026-12-24T00:00:00.000Z\",cwd:\"/work/p\",tool_name:\"Edit\",tool_input:\$t} ${2:-}"
}
patch_of() { # PATH... -> a patch adding each path
  local f out='*** Begin Patch'$'\n'
  for f in "$@"; do out+="*** Add File: $f"$'\n'"+x"$'\n'; done
  printf '%s*** End Patch\n' "$out"
}
DENY='{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"no"}}'

# ---- claude -----------------------------------------------------------------

@test "claude: payload, arguments, stdout, stderr and exit code pass through unchanged" {
  mk_stub
  printf '%s\n' 'printf "ğ ş out\n\n"; echo "ğ err" >&2; exit 2' > "$STUB/behave"
  big="$(printf 'ş%.0s' $(seq 1 100000))"
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}\n\n' "$big" > "$STUB/payload"
  rc=0
  "$MK_BASH" "$STUB/adapter.sh" "/x/hooks/guard-edit.sh" 1 "two words" < "$STUB/payload" > "$STUB/out" 2> "$STUB/err" || rc=$?
  [ "$rc" -eq 2 ]
  cmp "$STUB/payload" "$STUB/guard-edit.sh.1.in"
  printf 'ğ ş out\n\n' | cmp - "$STUB/out"
  [ "$(cat "$STUB/err")" = "ğ err" ]
  [ "$(cat "$STUB/guard-edit.sh.1.args")" = "$(printf '1\ntwo words')" ]
  [ "$(cat "$STUB/guard-edit.sh.1.tool")" = claude ]
}

@test "claude: an inherited MK_TOOL=cursor is overwritten" {
  mk_stub
  export MK_TOOL=cursor
  ad guard-edit.sh '{"tool_name":"Write","tool_input":{"file_path":"/a"}}'
  [ "$(cat "$STUB/guard-edit.sh.1.tool")" = claude ]
}

@test "claude: a command holding another tool's sign fields and a patch stays claude" {
  mk_stub
  p="$(jq -nc --arg c '"tool_name":"Shell" "cursor_version" "timestamp" *** Begin Patch' '{tool_name:"Bash",permission_mode:"default",tool_input:{command:$c,timestamp:1,cursor_version:2}}')"
  ad guard-edit.sh "$p"
  [ "$(seen guard-edit.sh)" = "$p" ]
  [ "$(cat "$STUB/guard-edit.sh.1.tool")" = claude ]
}

@test "claude: a hook that ignores stdin leaves no broken pipe noise" {
  mk_stub
  printf '#!/usr/bin/env bash\nexit 0\n' > "$STUB/guard-edit.sh"
  big="$(printf 'x%.0s' $(seq 1 200000))"
  printf '{"tool_input":{"content":"%s"}}' "$big" > "$STUB/payload"
  rc=0
  "$MK_BASH" -c 'trap "" PIPE; exec "$0" "$@"' "$MK_BASH" "$STUB/adapter.sh" guard-edit.sh < "$STUB/payload" > "$STUB/out" 2> "$STUB/err" || rc=$?
  [ "$rc" -eq 0 ]
  [ ! -s "$STUB/err" ]
}

@test "a hook without its exec bit runs" {
  mk_stub
  chmod -x "$STUB/guard-edit.sh"
  ad guard-edit.sh '{"tool_name":"Write"}'
  [ "$rc" -eq 0 ]
  [ "$(calls guard-edit.sh)" = 1 ]
}

# ---- cursor -----------------------------------------------------------------

@test "cursor: Shell becomes Bash, the rest of the payload is the same" {
  mk_stub
  ad guard-edit.sh "$(fx cursor-shell-main)"
  [ "$(cat "$STUB/guard-edit.sh.1.tool")" = cursor ]
  diff <(fx cursor-shell-main | jq -S '.tool_name="Bash" | .hook_event_name="PreToolUse"') <(seen guard-edit.sh | jq -S .)
}

@test "cursor: event names become Claude Code's" {
  mk_stub
  local pair in want
  for pair in preToolUse:PreToolUse postToolUse:PostToolUse postToolUseFailure:PostToolUseFailure stop:Stop subagentStop:SubagentStop sessionStart:SessionStart preCompact:PreCompact beforeSubmitPrompt:UserPromptSubmit; do
    in="${pair%:*}"; want="${pair#*:}"
    ad guard-edit.sh "{\"cursor_version\":\"3\",\"hook_event_name\":\"$in\"}"
    got="$(field guard-edit.sh .hook_event_name "$(calls guard-edit.sh)")"
    [ "$got" = "$want" ] || { echo "$in -> $got"; false; }
  done
}

@test "cursor: an invalid UTF-8 byte does not make a payload look like Claude Code's" {
  mk_stub
  # the sign stands after the byte, as in the recorded Grok Build payloads
  printf '{"hook_event_name":"preToolUse","tool_name":"Shell","tool_input":{"command":"\377 x"},"cursor_version":"3"}' > "$STUB/payload"
  LC_ALL=en_US.UTF-8 "$MK_BASH" "$STUB/adapter.sh" guard-edit.sh < "$STUB/payload"
  [ "$(cat "$STUB/guard-edit.sh.1.tool")" = cursor ]
  [ "$(field guard-edit.sh .tool_name)" = Bash ]
}

@test "cursor: the real check-disk.sh acts on preToolUse" {
  mk_project
  p="$(jq -nc --arg c "$PROJ" '{cursor_version:"3",hook_event_name:"preToolUse",session_id:"s1",tool_use_id:"t1",tool_name:"Shell",tool_input:{command:"ls"},cwd:$c}')"
  run "$MK_BASH" -c 'printf "%s" "$2" | "$0" "$1" "$3"' "$MK_BASH" "$HOOKS/adapter.sh" "$p" "$HOOKS/check-disk.sh"
  [ "$status" -eq 0 ]
  # its PreToolUse work is the disk baseline for this tool call
  [ -n "$(find "$TMPDIR" -name '*disk-pre-t1')" ]
}

# ---- patches ----------------------------------------------------------------

@test "copilot: a patch gives one Edit payload per path, absolute, in order" {
  mk_stub
  t=$'*** Begin Patch\n*** Add File: src/a\n+x\n*** Update File: src/b\n*** Move to: src/c\n@@\n *** not a header\n*** Delete File: src/d\n*** End of File\n*** End Patch\n'
  ad guard-edit.sh "$(patch_payload "$t" '+ {agent_id:"c1",agent_type:"memokit:coder",parent_agent_id:"m1"}')"
  [ "$(calls guard-edit.sh)" = 4 ]
  local i=0 want
  for want in a b c d; do
    i=$((i+1))
    [ "$(field guard-edit.sh .tool_input.file_path $i)" = "/work/p/src/$want" ]
    [ "$(field guard-edit.sh .tool_name $i)" = Edit ]
    [ "$(field guard-edit.sh '.tool_input|keys|join(",")' $i)" = file_path ]
    [ "$(field guard-edit.sh .agent_id $i)" = c1 ]
    [ "$(field guard-edit.sh .session_id $i)" = m1 ]
    [ "$(field guard-edit.sh .cwd $i)" = /work/p ]
  done
}

@test "copilot: paths with a space, an apostrophe, a Turkish letter, ../ and an absolute path" {
  mk_stub
  ad guard-edit.sh "$(patch_payload "$(patch_of 'src/a b' "src/it's" 'src/ş' 'docs/../src/x' /abs/y)")"
  [ "$(calls guard-edit.sh)" = 5 ]
  [ "$(field guard-edit.sh .tool_input.file_path 1)" = "/work/p/src/a b" ]
  [ "$(field guard-edit.sh .tool_input.file_path 2)" = "/work/p/src/it's" ]
  [ "$(field guard-edit.sh .tool_input.file_path 3)" = "/work/p/src/ş" ]
  [ "$(field guard-edit.sh .tool_input.file_path 4)" = "/work/p/docs/../src/x" ]
  [ "$(field guard-edit.sh .tool_input.file_path 5)" = /abs/y ]
}

@test "copilot: the first deny is the only answer" {
  mk_stub
  printf '%s\n' "case \$p in *src/b*) printf '%s\\n' '$DENY' ;; esac" > "$STUB/behave"
  ad guard-edit.sh "$(patch_payload "$(patch_of src/a src/b src/c)")"
  [ "$rc" -eq 0 ]
  [ "$(calls guard-edit.sh)" = 2 ]
  [ "$(cat "$STUB/out")" = "$DENY" ]
}

@test "copilot: the first failing exit code is kept, a later file does not hide it" {
  mk_stub
  printf '%s\n' 'case $p in *src/b*) echo boom >&2; exit 2 ;; esac' > "$STUB/behave"
  ad guard-destructive.sh "$(patch_payload "$(patch_of src/a src/b src/c)")"
  [ "$rc" -eq 2 ]
  [ "$(calls guard-destructive.sh)" = 2 ]
  [ "$(cat "$STUB/err")" = boom ]
}

@test "copilot: 20 files are judged, 21 are denied with the split message" {
  mk_stub; mk_project
  files=""; for i in $(seq 1 20); do files="$files src/f$i"; done
  p="$(patch_payload "$(patch_of $files)" "+ {cwd:\"$PROJ\"}")"
  ad guard-edit.sh "$p"
  [ "$(calls guard-edit.sh)" = 20 ]
  [ ! -s "$STUB/out" ]
  mk_stub
  p="$(patch_payload "$(patch_of $files src/f21)" "+ {cwd:\"$PROJ\"}")"
  ad guard-edit.sh "$p"
  [ "$(calls guard-edit.sh)" = 0 ]
  output="$(cat "$STUB/out")"
  [ "$(decision)" = deny ]
  case "$(reason)" in *21*) ;; *) echo "$(reason)"; false ;; esac
  case "$(reason)" in *DMO*) ;; *) false ;; esac
}

@test "copilot: the split message is Turkish in a Turkish project" {
  mk_stub; mk_project
  files=""; for i in $(seq 1 21); do files="$files src/f$i"; done
  ad guard-destructive.sh "$(patch_payload "$(patch_of $files)" "+ {cwd:\"$PROJ\"}")"
  output="$(cat "$STUB/out")"
  [ "$(decision)" = deny ]
  . "$HOOKS/messages/tr.sh"
  case "$(reason)" in *Yamayı*) ;; *) echo "$(reason)"; false ;; esac
}

@test "copilot: too many files in a project without memokit go on unchanged" {
  mk_stub; mk_project none
  files=""; for i in $(seq 1 25); do files="$files src/f$i"; done
  p="$(patch_payload "$(patch_of $files)" "+ {cwd:\"$PROJ\"}")"
  ad guard-edit.sh "$p"
  [ "$(calls guard-edit.sh)" = 1 ]
  [ ! -s "$STUB/out" ]
  diff <(printf '%s' "$p" | jq -S .) <(seen guard-edit.sh | jq -S .)
}

@test "copilot: too much time between files is denied" {
  mk_stub; mk_project
  # 1.5 s a file: the split limit (3 s) is met before the third file, ahead
  # of the adapter's own deadline
  printf 'sleep 1.5\n' > "$STUB/behave"
  ad guard-edit.sh "$(patch_payload "$(patch_of src/a src/b src/c src/d)" "+ {cwd:\"$PROJ\"}")"
  [ "$(calls guard-edit.sh)" -lt 4 ]
  output="$(cat "$STUB/out")"
  [ "$(decision)" = deny ]
  case "$(reason)" in *"20 "*) ;; *) echo "$(reason)"; false ;; esac
}

@test "copilot: a switched-off guard is not denied for the size" {
  mk_stub; mk_project
  files=""; for i in $(seq 1 21); do files="$files src/f$i"; done
  p="$(patch_payload "$(patch_of $files)" "+ {cwd:\"$PROJ\"}")"
  MEMOKIT_GUARD_OFF=1 ad guard-edit.sh "$p"
  [ ! -s "$STUB/out" ]
  MEMOKIT_CAREFUL_OFF=1 ad guard-destructive.sh "$p"
  [ ! -s "$STUB/out" ]
}

@test "copilot: a text that is no readable patch reaches the hook unchanged" {
  local t
  for t in 'plain text' \
    $'*** Begin Patch\r\n*** Add File: src/a\r\n+x\r\n*** End Patch\r\n' \
    $'*** Begin Patch\n*** Add File: src/a\n+x\n***  Update File: src/b\n*** End Patch\n' \
    $'*** Begin Patch\n*** Add File: src/a\n+x\n *** Delete File: src/b\n*** End Patch\n' \
    $'*** Begin Patch\n*** Add File: src/a\n*** Add File: src/b \n*** End Patch\n' \
    $'*** Begin Patch\n*** Add File: src/a\n*** Rename File: src/b\n*** End Patch\n'; do
    mk_stub
    ad guard-edit.sh "$(patch_payload "$t")"
    [ "$(calls guard-edit.sh)" = 1 ] || { echo "split: $t"; false; }
    [ "$(field guard-edit.sh .tool_input)" = "$(printf '%s' "$t")" ] || { echo "changed: $t"; false; }
  done
}

@test "copilot: a patch in tool_input.input is split too" {
  mk_stub
  p="$(patch_payload x "| .tool_input={input:\"*** Begin Patch\\n*** Delete File: src/a\\n*** End Patch\\n\"}")"
  ad guard-edit.sh "$p"
  [ "$(field guard-edit.sh .tool_input.file_path)" = /work/p/src/a ]
}

# ---- copilot answers and hooks left out --------------------------------------

@test "copilot: context is added flat beside the nested form, a deny is unchanged" {
  mk_stub
  local c='{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"hi ş"},"systemMessage":"m"}'
  printf "printf '%%s\\n' '%s'\n" "$c" > "$STUB/behave"
  local h f
  for h in session-start.sh inject-rules.sh; do
    ad "$h" "$(fx copilot-session-start)"
    [ "$(jq -r .additionalContext "$STUB/out")" = "hi ş" ]
    [ "$(jq -r .hookSpecificOutput.additionalContext "$STUB/out")" = "hi ş" ]
    [ "$(jq -r .systemMessage "$STUB/out")" = m ]
  done
  printf "printf '%%s\\n' '%s'\n" "$DENY" > "$STUB/behave"
  ad guard-edit.sh "$(fx copilot-shell-main)"
  [ "$(cat "$STUB/out")" = "$DENY" ]
  printf 'echo plain text\n' > "$STUB/behave"
  ad precompact-handoff.sh "$(fx copilot-session-start)"
  [ "$(cat "$STUB/out")" = "plain text" ]
}

@test "claude and cursor: no flat context is added" {
  mk_stub
  local c='{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"hi"}}'
  printf "printf '%%s\\n' '%s'\n" "$c" > "$STUB/behave"
  ad session-start.sh '{"hook_event_name":"SessionStart"}'
  [ "$(cat "$STUB/out")" = "$c" ]
  ad session-start.sh '{"cursor_version":"3","hook_event_name":"sessionStart"}'
  [ "$(cat "$STUB/out")" = "$c" ]
}

@test "copilot and cursor: the Claude-only hooks do not run" {
  mk_stub
  local h p
  for p in "$(fx copilot-stop-main)" "$(fx cursor-stop-main)"; do
    for h in check-context-budget.sh check-handoff-close.sh check-push-wait.sh check-subagent-background.sh check-subagent-scratch.sh; do
      ad "$h" "$p"
      [ "$rc" -eq 0 ] && [ "$(calls "$h")" = 0 ] || { echo "$h ran"; false; }
    done
  done
}

@test "content hooks get the payload and answer unchanged" {
  mk_stub
  local c='{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"hi"}}' p
  printf "printf '%%s\\n' '%s'\n" "$c" > "$STUB/behave"
  for p in "$(fx copilot-session-start)" "$(fx cursor-shell-main)"; do
    ad content-open.sh "$p"
    ad content-context.sh "$p"
    [ "$(seen content-open.sh "$(calls content-open.sh)")" = "$p" ]
    [ "$(seen content-context.sh "$(calls content-context.sh)")" = "$p" ]
    [ "$(cat "$STUB/out")" = "$c" ]
  done
}

@test "a subagent's Stop, UserPromptSubmit and SessionStart run no hook" {
  mk_stub
  local h p
  for p in "$(fx copilot-stop-subagent)" "$(fx copilot-prompt-subagent)" \
    "$(fx copilot-session-start | jq -c '. + {agent_id:"a1"}')" \
    "$(fx cursor-stop-main | jq -c '. + {agent_id:"a1"}')" \
    "$(fx cursor-prompt-main | jq -c '. + {agent_id:"a1"}')"; do
    for h in check-state-stale.sh inject-rules.sh session-start.sh content-context.sh; do
      ad "$h" "$p"
      [ "$rc" -eq 0 ] && [ "$(calls "$h")" = 0 ] && [ ! -s "$STUB/out" ] || { echo "$h ran: $p"; false; }
    done
  done
}

@test "a subagent's session_id becomes parent_agent_id" {
  mk_stub
  ad guard-subagent-authority.sh "$(fx copilot-shell-commit-subagent)"
  [ "$(field guard-subagent-authority.sh .session_id)" = 11724f3f-fb5a-4fe3-8b79-64f8b92d8892 ]
  ad guard-subagent-authority.sh "$(fx cursor-shell-subagent)"
  [ "$(field guard-subagent-authority.sh .session_id 2)" = 07d1b1fe-a6af-4f98-8bf5-d3366c01ec2b ]
}

# ---- end to end: real hooks, recorded payloads -------------------------------

# rec NAME -- the recorded payload with the fixture project in place.
rec() { jq -c --arg d "$PROJ" 'walk(if type=="string" then gsub("/work/p"; $d) else . end)' "$FIX/$1.json"; }
real() { # HOOK PAYLOAD -- through the real adapter; sets output, status
  run "$MK_BASH" -c 'printf "%s" "$2" | "$0" "$1" "$3"' "$MK_BASH" "$HOOKS/adapter.sh" "$2" "$HOOKS/$1"
}
e2e_project() {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","guardedDirs":["src"],"careful":{"patterns":[{"match":"zzdanger","label":"zz"}]}}'
  mkdir -p "$PROJ/docs"
}
judge() { real "$1" "$2"; [ "$status" -eq 0 ] || { echo "rc=$status $output"; return 1; }; [ "$(decision)" = "$3" ] || { echo "$1: want $3: $output"; return 1; }; }

@test "e2e copilot: main session's patch and shell writes under src/ are denied, STATE alone allowed" {
  e2e_project
  judge guard-edit.sh "$(rec copilot-patch-two-files-main)" deny
  judge guard-edit.sh "$(rec copilot-shell-main)" deny
  judge guard-edit.sh "$(rec copilot-patch-two-files-main | jq -c '.tool_input="*** Begin Patch\n*** Update File: docs/STATE.md\n@@\n+x\n*** End Patch\n"')" allow
}

@test "e2e copilot: the coder's patch is allowed, careful pattern and git commit denied" {
  e2e_project
  judge guard-edit.sh "$(rec copilot-patch-add-two-subagent)" allow
  judge guard-destructive.sh "$(rec copilot-shell-main | jq -c '.tool_input.command="echo zzdanger"')" deny
  judge guard-subagent-authority.sh "$(rec copilot-shell-commit-subagent)" deny
}

@test "e2e cursor: main session writes under src/ are denied, the coder's allowed" {
  e2e_project
  judge guard-edit.sh "$(rec cursor-write-main)" deny
  judge guard-edit.sh "$(rec cursor-shell-main)" deny
  judge guard-edit.sh "$(rec cursor-delete-main)" deny
  judge guard-edit.sh "$(rec cursor-delete-main | jq -c '. + {agent_id:"a1",parent_agent_id:"m1"}')" allow
  judge guard-edit.sh "$(rec cursor-write-main | jq -c '. + {agent_id:"a1",parent_agent_id:"m1"}')" allow
  judge guard-edit.sh "$(rec cursor-write-main | jq -c --arg f "$PROJ/docs/STATE.md" '.tool_input.file_path=$f')" allow
}

@test "e2e cursor: a subagent's git commit and a careful pattern are denied" {
  e2e_project
  judge guard-subagent-authority.sh "$(rec cursor-shell-subagent | jq -c '.tool_input.command="git commit -m x"')" deny
  judge guard-destructive.sh "$(rec cursor-shell-main | jq -c '.tool_input.command="echo zzdanger"')" deny
}

@test "e2e: a subagent's prompt 'approve <code>' opens nothing, a main one does" {
  e2e_project
  local p out
  p="$(rec copilot-shell-main | jq -c '.tool_input.command="echo zzdanger"')"
  real guard-destructive.sh "$p"
  [ "$(decision)" = deny ]
  code="$(reason | grep -oE '[0-9a-f]{6}' | head -n 1)"
  [ -n "$code" ]
  sid="$(printf '%s' "$p" | jq -r .session_id)"
  real inject-rules.sh "$(rec copilot-prompt-subagent | jq -c --arg c "approve $code" --arg s "$sid" '.prompt=$c | .parent_agent_id=$s')"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  judge guard-destructive.sh "$p" deny
  real inject-rules.sh "$(rec copilot-prompt-main | jq -c --arg c "approve $code" --arg s "$sid" '.prompt=$c | .session_id=$s')"
  judge guard-destructive.sh "$p" allow
}

@test "claude: a top-level timestamp beside permission_mode stays claude, unchanged" {
  mk_stub
  p='{"hook_event_name":"PreToolUse","permission_mode":"default","timestamp":"2026-12-24T00:00:00Z","tool_name":"Edit","tool_input":"*** Begin Patch"}'
  ad guard-edit.sh "$p"
  [ "$(seen guard-edit.sh)" = "$p" ]
  [ "$(cat "$STUB/guard-edit.sh.1.tool")" = claude ]
}

@test "the hook gets the payload byte for byte and the caller's LC_ALL and LANG" {
  mk_stub
  printf '%s\n' 'printf "%s|%s" "${LC_ALL-unset}" "${LANG-unset}" > "$d/env"' > "$STUB/behave"
  local lc sign
  for sign in '"a":1' '"cursor_version":"3"'; do
    printf '{"tool_name":"Bash","tool_input":{"command":"ğüş İ \377"},%s}\n\n\n' "$sign" > "$STUB/payload"
    for lc in en_US.UTF-8 unset; do
      mk_stub_clear
      if [ "$lc" = unset ]; then
        env -u LC_ALL LANG=tr_TR.UTF-8 "$MK_BASH" "$STUB/adapter.sh" guard-edit.sh < "$STUB/payload"
      else
        env LC_ALL="$lc" LANG=tr_TR.UTF-8 "$MK_BASH" "$STUB/adapter.sh" guard-edit.sh < "$STUB/payload"
      fi
      [ "$(cat "$STUB/env")" = "$lc|tr_TR.UTF-8" ] || { echo "$sign: $(cat "$STUB/env")"; false; }
      # a translated payload is jq's text; Claude Code's is the same bytes
      [ "$sign" != '"a":1' ] || cmp "$STUB/payload" "$STUB/guard-edit.sh.1.in"
    done
  done
}

# ---- a patch beside a command or a file path ----------------------------------

DOCS_PATCH=$'*** Begin Patch\n*** Add File: docs/x\n+x\n*** End Patch\n'
SRC_PATCH=$'*** Begin Patch\n*** Add File: src/b\n+x\n*** End Patch\n'
# with KEY FILTER FIXTURE [PATCH] -- the recorded payload, FILTER applied, then a
# patch (docs/ unless given) added as tool_input.KEY.
with() { rec "$3" | jq -c "$2" | jq -c --arg k "$1" --arg t "${4:-$DOCS_PATCH}" '.tool_input[$k]=$t'; }
edit_of() { printf '.tool_name="Edit" | .tool_input={%s:"%s/%s"}' "$1" "$PROJ" "$2"; }

@test "e2e: a patch in tool_input.input or .patch hides no command and no file path" {
  e2e_project
  local k
  for k in input patch; do
    judge guard-destructive.sh "$(with $k '.tool_input.command="echo zzdanger"' copilot-shell-main)" deny
    judge guard-edit.sh "$(with $k '.tool_input.command="echo x > src/a"' copilot-shell-main)" deny
    judge guard-subagent-authority.sh "$(with $k . copilot-shell-commit-subagent)" deny
    judge guard-edit.sh "$(with $k . cursor-write-main)" deny
    judge guard-edit.sh "$(with $k "$(edit_of file_path src/a)" copilot-shell-main)" deny
    judge guard-edit.sh "$(with $k "$(edit_of notebook_path src/a)" copilot-shell-main)" deny
    judge guard-edit.sh "$(with $k "$(edit_of file_path docs/a)" copilot-shell-main)" allow
  done
}

@test "e2e: an Edit's file_path is allowed only when every file of its patch is" {
  e2e_project
  local k
  for k in input patch; do
    judge guard-edit.sh "$(with $k "$(edit_of file_path docs/a)" copilot-shell-main "$SRC_PATCH")" deny
  done
  # both keys present: the files of both are judged
  judge guard-edit.sh "$(with input "$(edit_of file_path docs/a)" copilot-shell-main | jq -c --arg t "$SRC_PATCH" '.tool_input.patch=$t')" deny
  judge guard-edit.sh "$(with input '.tool_name="Edit" | .tool_input={}' copilot-shell-main | jq -c --arg t "$SRC_PATCH" '.tool_input.patch=$t')" deny
}

@test "an Edit with a command beside the patch: the payload as it came, then every file" {
  mk_stub
  local p
  p="$(patch_payload x | jq -c --arg t "$DOCS_PATCH" '.tool_input={command:"ls",patch:$t}')"
  ad guard-edit.sh "$p"
  [ "$(calls guard-edit.sh)" = 2 ]
  diff <(printf '%s' "$p" | jq -S .tool_input) <(seen guard-edit.sh 1 | jq -S .tool_input)
  [ "$(field guard-edit.sh .tool_input.file_path 2)" = /work/p/docs/x ]
}

@test "a patch text under any other tool goes on unchanged" {
  mk_stub
  local f p
  for f in '.tool_name="Write" | .tool_input={input:$t}' '.tool_name="Bash" | .tool_input={patch:$t}'; do
    mk_stub_clear
    p="$(patch_payload x | jq -c --arg t "$DOCS_PATCH" "$f")"
    ad guard-edit.sh "$p"
    [ "$(calls guard-edit.sh)" = 1 ]
    diff <(printf '%s' "$p" | jq -S .tool_input) <(seen guard-edit.sh | jq -S .tool_input)
  done
}

# as_edit KEY PATCH [MORE] [FIXTURE] -- an Edit whose object tool_input holds
# PATCH under KEY, MORE (a jq filter) applied last.
as_edit() { with "$1" '.tool_name="Edit" | .tool_input={}' "${4:-copilot-shell-main}" "$2" | jq -c "${3:-.}"; }

@test "e2e: a patch under input or patch that cannot be read is denied, like the text form" {
  e2e_project
  local k other
  local space=$'*** Begin Patch\n*** Add File: src/b \n+x\n*** End Patch\n'
  local crlf=$'*** Begin Patch\r\n*** Add File: src/b\r\n+x\r\n*** End Patch\r\n'
  for k in input patch; do
    if [ "$k" = input ]; then other=patch; else other=input; fi
    judge guard-edit.sh "$(as_edit $k "$space")" deny
    judge guard-edit.sh "$(as_edit $k "$crlf")" deny
    judge guard-edit.sh "$(as_edit $k "$SRC_PATCH" ".tool_input.$other=\"*** x\"")" deny
    judge guard-edit.sh "$(as_edit $k "$SRC_PATCH" '.tool_input.command="ls"')" deny
  done
}

@test "e2e: a patch with 40,000 body lines is judged within hooks.json's 5 s" {
  e2e_project
  local start
  # through a file: Linux takes no argument this long
  jq -nc --arg d "$PROJ" '{hook_event_name:"PreToolUse",session_id:"s1",timestamp:"2026-12-24T00:00:00.000Z",cwd:$d,tool_name:"Edit",
    tool_input:("*** Begin Patch\n*** Add File: src/b\n" + ([range(40000) | "+x\n"] | add) + "*** End Patch\n")}' > "$BATS_TEST_TMPDIR/long.json"
  start=$SECONDS
  run "$MK_BASH" "$HOOKS/adapter.sh" "$HOOKS/guard-edit.sh" < "$BATS_TEST_TMPDIR/long.json"
  [ "$status" -eq 0 ] && [ "$(decision)" = deny ] || { echo "$status $output"; false; }
  [ $((SECONDS - start)) -le 5 ] || { echo "took $((SECONDS - start)) s"; false; }
}

@test "e2e: a readable docs patch under input or patch stays allowed, and the coder's src patch" {
  e2e_project
  local k
  local quoted=$'*** Begin Patch\n*** Add File: docs/x\n+*** Add File: src/b\n*** End Patch\n'
  for k in input patch; do
    judge guard-edit.sh "$(as_edit $k "$DOCS_PATCH")" allow
    judge guard-edit.sh "$(as_edit $k "$DOCS_PATCH" '.tool_input.command="ls"')" allow
    judge guard-edit.sh "$(as_edit $k "$quoted")" allow
    judge guard-edit.sh "$(as_edit $k "$SRC_PATCH" . copilot-patch-add-two-subagent)" allow
  done
}

# ---- the off switches --------------------------------------------------------

@test "e2e: guard-destructive is off with either switch, the other guards only with GUARD_OFF" {
  e2e_project
  local p many f files=""
  for f in $(seq 1 21); do files="$files docs/f$f"; done
  many="$(rec copilot-shell-main | jq -c --arg t "$(patch_of $files)" '.tool_name="Edit" | .tool_input=$t')"
  p="$(rec cursor-shell-main)"
  jq_shim all
  MEMOKIT_GUARD_OFF=1 PATH="$SHIM:$PATH" real guard-destructive.sh "$p"; [ -z "$output" ]
  MEMOKIT_CAREFUL_OFF=1 PATH="$SHIM:$PATH" real guard-destructive.sh "$p"; [ -z "$output" ]
  MEMOKIT_CAREFUL_OFF=1 PATH="$SHIM:$PATH" real guard-edit.sh "$p"; [ "$(decision)" = deny ]
  MEMOKIT_CAREFUL_OFF=1 PATH="$SHIM:$PATH" real guard-subagent-authority.sh "$p"; [ "$(decision)" = deny ]
  MEMOKIT_GUARD_OFF=1 real guard-destructive.sh "$many"; [ -z "$output" ]
  MEMOKIT_CAREFUL_OFF=1 real guard-destructive.sh "$many"; [ -z "$output" ]
  MEMOKIT_CAREFUL_OFF=1 judge guard-edit.sh "$many" deny
}

# ---- Grok Build's Delete -----------------------------------------------------

@test "cursor: Delete becomes Edit for a guard only" {
  mk_stub
  local p; p="$(fx cursor-delete-main)"
  ad guard-destructive.sh "$p"
  [ "$(field guard-destructive.sh .tool_name)" = Edit ]
  [ "$(field guard-destructive.sh .tool_input.file_path)" = /work/p/src/hello.txt ]
  ad check-state-stale.sh "$p"
  [ "$(field check-state-stale.sh .tool_name)" = Delete ]
}

@test "claude: a tool named Delete goes through unchanged" {
  mk_stub
  local p='{"hook_event_name":"PreToolUse","permission_mode":"default","tool_name":"Delete","tool_input":{"file_path":"/a"}}'
  ad guard-destructive.sh "$p"
  [ "$(seen guard-destructive.sh)" = "$p" ]
}

# deleting FILE [AGENT_FILTER] -- the recorded Delete payload naming FILE.
deleting() { rec cursor-delete-main | jq -c --arg f "$1" '.tool_input.file_path=$f' | jq -c "${2:-.}"; }

@test "e2e cursor: Delete of a state file is denied in both sessions, also through a symlink" {
  e2e_project
  local f="$TMPDIR/memokit-1-careful-grants" who p
  : > "$f"
  ln -s "$f" "$PROJ/docs/link"
  for who in . '. + {agent_id:"a1",parent_agent_id:"m1"}'; do
    for p in "$f" "$PROJ/docs/link"; do
      judge guard-destructive.sh "$(deleting "$p" "$who")" deny
    done
    judge guard-destructive.sh "$(deleting "$PROJ/docs/a" "$who")" allow
    judge guard-edit.sh "$(deleting "$PROJ/docs/a" "$who")" allow
  done
}

# ---- the time limit ----------------------------------------------------------

max_marks() { sed -n 's/^MAX_MARKS=//p' "$HOOKS/adapter.sh"; }
# marks FILE N DIR [KEY] [MORE] -- into FILE a patch adding DIR/b with N body
# lines holding "***" (3 header lines hold it too): the text form, or under
# tool_input.KEY with the jq filter MORE applied.
marks() {
  jq -nc --arg d "$PROJ" --arg f "$3/b" --argjson n "$2" --arg k "${4:-}" '{hook_event_name:"PreToolUse",session_id:"s1",timestamp:"2026-12-24T00:00:00.000Z",cwd:$d,tool_name:"Edit",
    tool_input:("*** Begin Patch\n*** Add File: " + $f + "\n" + ([range($n) | "+***\n"] | add // "") + "*** End Patch\n")}
    | if $k == "" then . else .tool_input = {($k): .tool_input} end' | jq -c "${5:-.}" > "$1"
}
# timed HOOK FILE -- through the real adapter, within hooks.json's 5 s.
timed() {
  local start=$SECONDS
  run "$MK_BASH" "$HOOKS/adapter.sh" "$HOOKS/$1" < "$2"
  [ "$status" -eq 0 ] || { echo "rc=$status $output"; return 1; }
  [ $((SECONDS - start)) -le 5 ] || { echo "took $((SECONDS - start)) s"; return 1; }
}

@test "e2e: 30,000 lines with *** are denied within 5 s, in the text and the input form" {
  e2e_project
  local k f="$BATS_TEST_TMPDIR/p.json"
  for k in '' input patch; do
    marks "$f" 30000 src "$k"
    timed guard-edit.sh "$f"
    [ "$(decision)" = deny ]
    case "$(reason)" in *"changes 1 files"*"20 files"*) ;; *) echo "$(reason)"; false ;; esac
  done
}

@test "e2e: over the *** line limit, a command or a file path beside the patch does not help" {
  e2e_project
  local f="$BATS_TEST_TMPDIR/p.json" n
  n="$(max_marks)"
  [ -n "$n" ]
  marks "$f" "$n" docs input '.tool_input.command="ls"'
  timed guard-destructive.sh "$f"; [ "$(decision)" = deny ]
  marks "$f" "$n" docs patch ".tool_input.file_path=\"$PROJ/docs/a\""
  timed guard-edit.sh "$f"; [ "$(decision)" = deny ]
}

@test "e2e: up to the *** line limit the real guard decides, one line more is denied" {
  e2e_project
  local f="$BATS_TEST_TMPDIR/p.json" n
  n="$(max_marks)"
  [ -n "$n" ]
  marks "$f" $((n - 3)) docs; timed guard-edit.sh "$f"; [ "$(decision)" = allow ]
  marks "$f" $((n - 3)) src; timed guard-edit.sh "$f"; [ "$(decision)" = deny ]
  case "$(reason)" in *"20 files"*) echo "$(reason)"; false ;; esac
  marks "$f" $((n - 2)) docs; timed guard-edit.sh "$f"; [ "$(decision)" = deny ]
  marks "$f" 300 docs; timed guard-edit.sh "$f"; [ "$(decision)" = allow ]
  marks "$f" 300 src; timed guard-edit.sh "$f"; [ "$(decision)" = deny ]
}

@test "e2e: over the limit, a switched-off guard and a project without memokit go on, fast" {
  e2e_project
  local f="$BATS_TEST_TMPDIR/p.json"
  marks "$f" 30000 src
  MEMOKIT_GUARD_OFF=1 timed guard-edit.sh "$f"; [ -z "$output" ]
  MEMOKIT_CAREFUL_OFF=1 timed guard-destructive.sh "$f"; [ -z "$output" ]
  mk_project none
  marks "$f" 30000 src
  timed guard-edit.sh "$f"; [ -z "$output" ]
}

@test "copilot: time spent before the files counts against the limit" {
  mk_stub; mk_project
  # the third jq call of the adapter is the split
  jq_shim 3 'sleep 3.1'
  PATH="$SHIM:$PATH" ad guard-edit.sh "$(patch_payload "$(patch_of src/a src/b)" "+ {cwd:\"$PROJ\"}")"
  [ "$(calls guard-edit.sh)" = 0 ]
  output="$(cat "$STUB/out")"
  [ "$(decision)" = deny ]
  case "$(reason)" in *"20 "*) ;; *) echo "$(reason)"; false ;; esac
}

# ---- the adapter's own jq fails ---------------------------------------------

# jq_shim N|all [DO] -- a PATH dir whose jq fails on its Nth call (or every
# call); DO replaces the failure.
jq_shim() {
  SHIM="$(mktemp -d "${MK_FIXTMP}/jqbin.XXXXXX")"
  cat > "$SHIM/jq" <<EOF
#!/bin/bash
[ "$1" != all ] || exit 3
n=\$(cat "$SHIM/n" 2>/dev/null); n=\$((n + 1)); echo \$n > "$SHIM/n"
[ \$n != "$1" ] || ${2:-exit 3}
exec "$(command -v jq)" "\$@"
EOF
  chmod +x "$SHIM/jq"
}

@test "e2e: a failing jq in the adapter does not let a cursor payload past a guard" {
  e2e_project
  local danger commit n
  danger="$(rec cursor-shell-main | jq -c '.tool_input.command="echo zzdanger"')"
  commit="$(rec cursor-shell-subagent | jq -c '.tool_input.command="git commit -m x"')"
  for n in 1 2 all; do
    jq_shim $n; PATH="$SHIM:$PATH" real guard-destructive.sh "$danger"
    [ "$status" -eq 0 ] && [ "$(decision)" = deny ] || { echo "call $n destructive: $status $output"; false; }
    jq_shim $n; PATH="$SHIM:$PATH" real guard-subagent-authority.sh "$commit"
    [ "$status" -eq 0 ] && [ "$(decision)" = deny ] || { echo "call $n authority: $status $output"; false; }
  done
}

@test "a failing jq: the root comes from cwd when CLAUDE_PROJECT_DIR is unset" {
  e2e_project
  local p; p="$(rec cursor-shell-main)"
  unset CLAUDE_PROJECT_DIR
  jq_shim all; PATH="$SHIM:$PATH" real guard-destructive.sh "$p"
  [ "$(decision)" = deny ]
}

@test "a failing jq: nothing without memokit, off switches honoured, other hooks stay out" {
  mk_project none
  local p h; p="$(rec cursor-shell-main)"
  jq_shim all
  for h in guard-edit.sh guard-destructive.sh guard-subagent-authority.sh; do
    PATH="$SHIM:$PATH" real $h "$p"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$h: $output"; false; }
  done
  e2e_project; p="$(rec cursor-shell-main)"
  MEMOKIT_GUARD_OFF=1 PATH="$SHIM:$PATH" real guard-edit.sh "$p"; [ -z "$output" ]
  MEMOKIT_GUARD_OFF=1 PATH="$SHIM:$PATH" real guard-subagent-authority.sh "$p"; [ -z "$output" ]
  MEMOKIT_CAREFUL_OFF=1 PATH="$SHIM:$PATH" real guard-destructive.sh "$p"; [ -z "$output" ]
  mk_stub
  for h in inject-rules.sh session-start.sh content-open.sh; do
    jq_shim 1; PATH="$SHIM:$PATH" ad $h "$p"
    [ "$rc" -eq 0 ] && [ "$(calls $h)" = 0 ] || { echo "$h ran"; false; }
  done
}

# ---- U+FEFF, PostToolUse -----------------------------------------------------

@test "e2e: a U+FEFF before a header or before its path makes the patch unreadable" {
  e2e_project
  local h bom=$'\xef\xbb\xbf' p
  for h in "$bom*** Add File: src/b" "*** Add File: ${bom}src/b"; do
    p="$(rec copilot-patch-two-files-main | jq -c --arg t $'*** Begin Patch\n*** Add File: docs/a\n+x\n'"$h"$'\n+x\n*** End Patch\n' '.tool_input=$t')"
    judge guard-edit.sh "$p" deny
  done
}

@test "e2e copilot: check-disk after a shell call gets its context through, flat too" {
  e2e_project
  local p; p="$(rec copilot-post-shell)"
  MEMOKIT_DF_KB=1048576 real check-disk.sh "$p"
  [ "$status" -eq 0 ]
  [ -n "$(ctx)" ]
  [ "$(printf '%s' "$output" | jq -r .additionalContext)" = "$(ctx)" ]
}

# ---- copilot's create and edit tools (tool_input.path) ------------------------

# real HOOK PAYLOAD -- the real adapter and hook; stdout in $output.
real() {
  run "$MK_BASH" -c 'printf "%s" "$2" | "$0" "$1" "$3"' "$MK_BASH" "$HOOKS/adapter.sh" "$2" "$HOOKS/$1"
}
# at NAME [jq-filter] -- a recorded payload moved into $PROJ, then filtered.
at() { fx "$1" | sed "s|/work/p|$PROJ|g" | jq -c "${2:-.}"; }

@test "copilot: create and edit under a guarded dir are denied in the main session" {
  mk_project
  local n h
  for n in copilot-write-main copilot-edit-main; do
    real guard-edit.sh "$(at $n)"
    [ "$(decision)" = deny ] || { echo "$n allowed: $output"; false; }
  done
  real guard-edit.sh "$(at copilot-write-main '.tool_name="MultiEdit"')"
  [ "$(decision)" = deny ]
  real guard-edit.sh "$(at copilot-write-main '.tool_name="NotebookEdit"')"
  [ "$(decision)" = deny ]
}

@test "copilot: a relative path is judged against cwd" {
  mk_project
  real guard-edit.sh "$(at copilot-edit-main '.cwd += "/src" | .tool_input.path="old.txt"')"
  [ "$(decision)" = deny ]
}

@test "copilot: the coder may create, the main session may write docs/STATE.md" {
  mk_project
  real guard-edit.sh "$(at copilot-write-subagent)"
  [ "$(decision)" = allow ]
  real guard-destructive.sh "$(at copilot-write-subagent)"
  [ "$(decision)" = allow ]
  real guard-edit.sh "$(at copilot-edit-main '.tool_input.path=(.cwd+"/docs/STATE.md")')"
  [ "$(decision)" = allow ]
}

@test "copilot: create on a memokit state file is denied by guard-destructive" {
  mk_project
  local n
  for n in copilot-write-main copilot-write-subagent; do
    real guard-destructive.sh "$(at $n '.tool_input.path=(.cwd+"/careful-grants-x")')"
    [ "$(decision)" = deny ] || { echo "$n: $output"; false; }
  done
}

@test "copilot: path wins over file_path, and no payload that was denied passes" {
  mk_stub; mk_project
  ad guard-edit.sh "$(at copilot-write-main '.tool_input.file_path="/elsewhere"')"
  [ "$(field guard-edit.sh .tool_input.file_path "$(calls guard-edit.sh)")" = "$PROJ/src/main-new.txt" ]
  local f
  for f in '.tool_input.file_path=(.cwd+"/docs/a")' \
    '.tool_input.path=(.cwd+"/docs/a") | .tool_input.file_path=(.cwd+"/src/a")' \
    '.tool_input.path="" | .tool_input.file_path=(.cwd+"/src/a")' \
    '.tool_input.path=7 | .tool_input.file_path=(.cwd+"/src/a")' \
    '.tool_input.path=(.cwd+"/src/a") | .tool_input.file_path=7' \
    '.tool_input.path=(.cwd+"/docs/a") | .tool_input.notebook_path=(.cwd+"/src/a")' \
    '.tool_input.path=(.cwd+"/docs/a") | .tool_input.command="echo x > src/a"'; do
    real guard-edit.sh "$(at copilot-write-main "$f")"
    [ "$(decision)" = deny ] || { echo "allowed: $f"; false; }
  done
}

@test "copilot: an Edit with a patch and a path has both judged" {
  mk_project
  # the filter goes through a variable: bash 3.2 brace-expands it otherwise
  local c path patch want f p
  for c in old:docs/a:deny docs:src/a:deny docs:docs/a:allow; do
    IFS=: read -r path patch want <<<"$c"
    case "$path" in old) path=src/old.txt ;; *) path=docs/b ;; esac
    f='.tool_input={path:(.cwd+"/"+$p),input:$t}'
    p="$(at copilot-edit-main | jq -c --arg p "$path" --arg t "$(patch_of "$patch")" "$f")"
    real guard-edit.sh "$p"
    [ "$(decision)" = "$want" ] || { echo "$c: $output"; false; }
  done
}

@test "claude: a payload with a key named path passes through byte for byte" {
  mk_stub
  local p='{"hook_event_name":"PreToolUse",  "tool_name":"Write","tool_input":{"path":"/work/p/src/x","file_text":"timestamp"}}'
  ad guard-edit.sh "$p"
  [ "$(seen guard-edit.sh)" = "$p" ]
  p='{"hook_event_name":"PreToolUse","permission_mode":"default","timestamp":"t","tool_name":"Edit","tool_input":{"path":"src/x"}}'
  ad guard-destructive.sh "$p"
  [ "$(seen guard-destructive.sh)" = "$p" ]
}

# ---- the override an invalid config names, per tool ---------------------------

BAD_CONFIG='{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","guardedDirs":[".."]}'

# names_way TOOL TEXT [FOLDER]
names_way() {
  local dir="${3:-<folder>}" app='"/Applications/Grok Build.app/Contents/Resources/app/bin/grok-build"'
  lacks "$2" 'settings.local.json'
  lacks "$2" 'not known yet'
  printf '%s' "$2" | grep -qF '.claude/memokit.json'
  if [ "$1" = copilot ]; then
    printf '%s' "$2" | grep -qF 'MEMOKIT_GUARD_OFF=1 copilot'
    printf '%s' "$2" | grep -qF "MEMOKIT_GUARD_OFF=1 code $dir"
  else
    printf '%s' "$2" | grep -qF "MEMOKIT_GUARD_OFF=1 $app --new-window $dir"
  fi
}

@test "invalid config: the opening names each tool's override" {
  mk_project "$BAD_CONFIG"
  real session-start.sh "$(at copilot-session-start)"
  names_way copilot "$(ctx)"
  real session-start.sh '{"cursor_version":"3","hook_event_name":"sessionStart","session_id":"s1"}'
  names_way cursor "$(ctx)"
  run_hook session-start.sh '{"hook_event_name":"SessionStart","session_id":"s1"}'
  printf '%s' "$(ctx)" | grep -qF 'MEMOKIT_GUARD_OFF=1 under env in .claude/settings.local.json'
}

@test "invalid config: the guard's deny names each tool's override" {
  mk_project "$BAD_CONFIG"
  real guard-edit.sh "$(at copilot-write-main)"
  [ "$(decision)" = deny ]
  names_way copilot "$(reason)"
  real guard-edit.sh "$(jq -nc --arg c "$PROJ" '{cursor_version:"3",hook_event_name:"preToolUse",session_id:"s1",cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/src/a")}}')"
  [ "$(decision)" = deny ]
  names_way cursor "$(reason)"
}

@test "invalid config: the Turkish texts name each tool's override" {
  local t k got
  for t in copilot cursor; do
    for k in MK_T_CONFIG_INVALID MK_T_SS_CONFIG_INVALID; do
      got="$(MK_TOOL="$t"; . "$HOOKS/messages/tr.sh"; printf '%s' "${!k}")"
      names_way "$t" "$got" '<klasör>'
      lacks "$got" 'bilinmiyor'
    done
  done
}

@test "invalid config: Claude Code's two texts are unchanged, in both languages" {
  local lang line k want
  for lang in en tr; do
    while IFS= read -r line; do
      case "$line" in "$lang "*) ;; *) continue ;; esac
      line="${line#* }"; k="${line%%=*}"
      eval "want=${line#*=}"
      got="$(unset MK_TOOL; . "$HOOKS/messages/$lang.sh"; printf '%s' "${!k}")"
      [ "$got" = "$want" ] || { echo "$lang $k: $got"; false; }
    done <<'EOF'
en MK_T_CONFIG_INVALID="[@TAG@] .claude/memokit.json is invalid (field: %s). The guards deny every Edit/Write/Bash call until it is fixed, so fix .claude/memokit.json by hand in an editor, or set MEMOKIT_GUARD_OFF=1 under env in .claude/settings.local.json and start a new session to fix it there (remove the override afterwards)."
en MK_T_SS_CONFIG_INVALID="[@TAG@] .claude/memokit.json is invalid (field: %s). Fix it by hand (the guards deny edits until then; emergency override: MEMOKIT_GUARD_OFF=1 under env in .claude/settings.local.json, then a new session); STATE is still shown below."
tr MK_T_CONFIG_INVALID="[@TAG@] .claude/memokit.json geçersiz (alan: %s). Düzelene kadar korumalar her Edit/Write/Bash çağrısını reddeder: .claude/memokit.json dosyasını bir editörde elle düzelt ya da .claude/settings.local.json içindeki env altına MEMOKIT_GUARD_OFF=1 yazıp yeni oturum başlat ve orada düzelt (sonra bu ayarı kaldır)."
tr MK_T_SS_CONFIG_INVALID="[@TAG@] .claude/memokit.json geçersiz (alan: %s). Elle düzelt (o zamana kadar korumalar düzenlemeyi reddeder; acil durumda .claude/settings.local.json içindeki env altına MEMOKIT_GUARD_OFF=1 yaz ve yeni oturum aç); STATE yine de aşağıda."
EOF
  done
}

@test "copilot: the payload as it came is judged whatever the event name" {
  mk_project
  local ev
  for ev in 'del(.hook_event_name)' '.hook_event_name="preToolUse"'; do
    real guard-edit.sh "$(at copilot-write-main "$ev | .tool_input.path=(.cwd+\"/docs/a\") | .tool_input.file_path=(.cwd+\"/src/a\")")"
    [ "$(decision)" = deny ] || { echo "allowed: $ev"; false; }
  done
}

@test "copilot: a subagent's payload as it came is judged with the main session's snapshot" {
  mk_project
  local sid
  sid="$(fx copilot-write-subagent | jq -r .parent_agent_id)"
  real session-start.sh "$(at copilot-session-start ".session_id=\"$sid\" | .cwd=\"$PROJ\"")"
  rm "$PROJ/.claude/memokit.json"
  # control: without "path" the snapshot denies it
  real guard-destructive.sh "$(at copilot-write-subagent '.tool_input={file_path:(.cwd+"/careful-grants-x")}')"
  [ "$(decision)" = deny ] || { echo "no snapshot: $output"; false; }
  local f='.tool_input.path=(.cwd+"/docs/a") | .tool_input.file_path=(.cwd+"/careful-grants-x")'
  real guard-destructive.sh "$(at copilot-write-subagent "$f")"
  [ "$(decision)" = deny ] || { echo "allowed: $output"; false; }
}

# The bound is hooks.json's own 5 s (timed): a right answer takes well under
# 1 s, a split of the payload in bash 3.2 takes over 20 s at this size.
@test "copilot: path beside file_path with a 200 KB text is denied within 5 s" {
  e2e_project
  local f="$BATS_TEST_TMPDIR/big.json"
  # through a file: Linux takes no argument this long
  at copilot-write-main '.tool_input.path=(.cwd+"/docs/a") | .tool_input.file_path=(.cwd+"/src/a") | .tool_input.file_text=("x"*200000)' > "$f"
  timed guard-edit.sh "$f"
  [ "$(decision)" = deny ]
}

# ---- one deadline for a guard's whole run ------------------------------------

ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }
# timed_ad HOOK PAYLOAD -- ad, its wall time in $took (ms).
timed_ad() { local t; t="$(ms)"; ad "$@"; took=$(($(ms) - t)); }
# budget_deny LANG -- exactly one deny, the deadline's, inside hooks.json's 5 s.
budget_deny() {
  local want
  want="$(. "$HOOKS/messages/$1.sh"; printf '%s' "${MK_T_ADAPTER_BUDGET_STATIC:-unset}")"
  output="$(cat "$STUB/out")"
  [ "$(grep -c '"permissionDecision":' "$STUB/out")" -eq 1 ] && [ "$(decision)" = deny ] &&
    [ "$(reason)" = "$want" ] && [ "$took" -lt 5000 ] && [ "$rc" -eq 0 ] ||
    { echo "took $took ms, rc $rc: $output"; return 1; }
}
EN_CONFIG='{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","guardedDirs":["src"]}'
shell_payload() { jq -c --arg c "$PROJ" '.cwd=$c' "$FIX/copilot-shell-main.json"; }

@test "deadline: a slow child gives exactly one deny within 5 s, en and tr" {
  local lang
  for lang in en tr; do
    mk_stub
    if [ "$lang" = en ]; then mk_project "$EN_CONFIG"; else mk_project; fi
    # its own deny is printed before it stalls: it must not stand beside ours
    printf "printf '%%s\\n' '%s'; sleep 8\n" "$DENY" > "$STUB/behave"
    timed_ad guard-edit.sh "$(shell_payload)"
    budget_deny "$lang"
  done
}

@test "deadline: a single child's own deny wins over the adapter's" {
  mk_stub; mk_project "$EN_CONFIG"
  local t; t="$(ms)"
  MEMOKIT_TEST_BURN=1 real guard-edit.sh "$(shell_payload)"
  [ $(($(ms) - t)) -lt 5000 ]
  [ "$(decision)" = deny ]
  [ "$(reason)" = "$(. "$HOOKS/messages/en.sh"; printf '%s' "$MK_T_GE_BUDGET_STATIC")" ]
}

@test "deadline: two judgements that are late only together are denied" {
  mk_stub; mk_project
  printf 'sleep 2.5\n' > "$STUB/behave"
  timed_ad guard-edit.sh "$(at copilot-write-main '.tool_input.file_path="/elsewhere"')"
  [ "$(calls guard-edit.sh)" = 2 ]
  budget_deny tr
}

@test "deadline: the adapter's own split step stalled is denied" {
  mk_stub; mk_project
  jq_shim 3 'sleep 8'
  PATH="$SHIM:$PATH" timed_ad guard-edit.sh "$(patch_payload "$(patch_of src/a src/b)" "+ {cwd:\"$PROJ\"}")"
  [ "$(calls guard-edit.sh)" = 0 ]
  budget_deny tr
}

@test "deadline: a stalled root lookup is denied within 5 s" {
  mk_stub; mk_project "$EN_CONFIG"
  local bin dir
  bin="$(mktemp -d "${MK_FIXTMP}/gitbin.XXXXXX")"
  printf '#!/bin/bash\nexec /bin/sleep 8\n' > "$bin/git"
  chmod +x "$bin/git"
  for dir in "" "$PROJ/src"; do
    if [ -n "$dir" ]; then export CLAUDE_PROJECT_DIR="$dir"; else unset CLAUDE_PROJECT_DIR; fi
    PATH="$bin:$PATH" timed_ad guard-edit.sh "$(shell_payload)"
    budget_deny en
  done
}

@test "deadline: one that fires once the answer is ready adds no second one" {
  mk_stub; mk_project
  printf "printf '%%s\\n' '%s'\n" "$DENY" > "$STUB/behave"
  # late2 holds the answer back, past the wall, once it is decided
  MEMOKIT_TEST_BURN=late2 timed_ad guard-edit.sh "$(shell_payload)"
  [ "$took" -ge 3600 ]
  [ "$rc" -eq 0 ]
  [ "$(cat "$STUB/out")" = "$DENY" ]
}

@test "deadline: in time, a child's exit code, output and the split's exit 2 come through" {
  mk_stub; mk_project
  printf '%s\n' 'echo "child ş"; echo boom >&2; exit 2' > "$STUB/behave"
  ad guard-edit.sh "$(shell_payload)"
  [ "$rc" -eq 2 ]
  [ "$(cat "$STUB/out")" = "child ş" ]
  [ "$(cat "$STUB/err")" = boom ]
  mk_stub
  files=""; for i in $(seq 1 21); do files="$files src/f$i"; done
  # the fifth jq call of the adapter builds the split deny
  jq_shim 5
  PATH="$SHIM:$PATH" ad guard-edit.sh "$(patch_payload "$(patch_of $files)" "+ {cwd:\"$PROJ\"}")"
  [ "$rc" -eq 2 ]
  [ ! -s "$STUB/out" ]
  case "$(cat "$STUB/err")" in *DMO*21*) ;; *) cat "$STUB/err"; false ;; esac
}

# sleep_log -- a PATH dir whose sleep logs "pid seconds": the adapter's
# watchdog is the only one here that calls it (the stubs use /bin/sleep).
sleep_log() {
  SHIM="$(mktemp -d "${MK_FIXTMP}/sleepbin.XXXXXX")"
  cat > "$SHIM/sleep" <<EOF
#!/bin/bash
echo "\$\$ \$1" >> "$SHIM/log"
exec /bin/sleep "\$@"
EOF
  chmod +x "$SHIM/sleep"
}
# armed HOOK PAYLOAD -- runs the adapter; prints what its watchdog slept.
armed() {
  sleep_log
  PATH="$SHIM:$PATH" ad "$@"
  cat "$SHIM/log" 2>/dev/null || true
}

@test "deadline: armed for a guard in a memokit project, and no sleep is left behind" {
  mk_stub; mk_project
  printf '/bin/sleep 0.5\n' > "$STUB/behave"
  local h got
  for h in guard-edit.sh guard-destructive.sh guard-subagent-authority.sh; do
    got="$(armed "$h" "$(shell_payload)")"
    case "$got" in *" 3."*) ;; *) echo "$h not armed: $got"; false ;; esac
    /bin/sleep 0.3
    if kill -0 "${got%% *}" 2>/dev/null; then echo "$h: sleep left: $got"; false; fi
  done
}

@test "deadline: armed for a subagent judged by the snapshot after the config is gone" {
  mk_project
  local sid
  sid="$(fx copilot-write-subagent | jq -r .parent_agent_id)"
  real session-start.sh "$(at copilot-session-start ".session_id=\"$sid\" | .cwd=\"$PROJ\"")"
  rm "$PROJ/.claude/memokit.json"
  mk_stub
  printf '/bin/sleep 0.5\n' > "$STUB/behave"
  [ -n "$(armed guard-edit.sh "$(at copilot-write-subagent)")" ]
  # and it is kept: the deadline is started before anything is known
  printf '/bin/sleep 8\n' > "$STUB/behave"
  timed_ad guard-edit.sh "$(at copilot-write-subagent)"
  budget_deny tr
}

@test "deadline: not kept without memokit; not armed when switched off, for Claude Code or another hook" {
  mk_stub
  mk_project none
  # it is armed for a moment there: a hook slower than the wall is not denied,
  # and no watchdog sleep stays behind
  printf '%s\n' '/bin/sleep 4; echo slow; exit 2' > "$STUB/behave"
  local got
  ad guard-edit.sh "$(shell_payload)"
  [ "$rc" -eq 2 ]
  [ "$(cat "$STUB/out")" = slow ]
  # a fast hook, so the watchdog is not over by itself; its sleep may be ended
  # before it logs, the time bound holds then too
  printf ':\n' > "$STUB/behave"
  sleep_log
  PATH="$SHIM:$PATH" timed_ad guard-edit.sh "$(shell_payload)"
  [ "$took" -lt 3000 ] || { echo "took $took ms"; false; }
  got="$(cat "$SHIM/log" 2>/dev/null || true)"
  if [ -n "$got" ] && kill -0 "${got%% *}" 2>/dev/null; then echo "sleep left: $got"; false; fi
  printf '/bin/sleep 0.5\n' > "$STUB/behave"
  mk_project
  got="$(MEMOKIT_GUARD_OFF=1 armed guard-edit.sh "$(shell_payload)")"; [ -z "$got" ] || { echo "guard off: $got"; false; }
  got="$(MEMOKIT_CAREFUL_OFF=1 armed guard-destructive.sh "$(shell_payload)")"; [ -z "$got" ] || { echo "careful off: $got"; false; }
  got="$(MEMOKIT_GUARD_OFF=1 armed guard-destructive.sh "$(shell_payload)")"; [ -z "$got" ] || { echo "careful, guard off: $got"; false; }
  got="$(armed guard-edit.sh "$(bash_payload ls)")"; [ -z "$got" ] || { echo "claude: $got"; false; }
  got="$(armed session-start.sh "$(at copilot-session-start)")"; [ -z "$got" ] || { echo "no guard: $got"; false; }
  # the careful switch is for guard-destructive.sh only
  got="$(MEMOKIT_CAREFUL_OFF=1 armed guard-edit.sh "$(shell_payload)")"; [ -n "$got" ] || { echo "careful off disarmed guard-edit"; false; }
}
