#!/usr/bin/env bats
load helpers


setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  CORE="$MK_REPO/core"
  HOOK="$CORE/codex/hook.sh"
  MANIFEST="$CORE/.codex-plugin/plugin.json"
  FIX="$MK_REPO/tests/fixtures/codex"
  mk_content_project
  TR="$BATS_TEST_TMPDIR/rollout.jsonl"
}

# payload NAME [CWD] [TRANSCRIPT] -- a fixture payload pointed at this test.
payload() {
  jq -c --arg cwd "${2:-$PROJ}" --arg tr "${3:-$TR}" '.cwd = $cwd | .transcript_path = $tr' "$FIX/$1.json"
}
# hook MODE JSON -- run merges stderr, so "silent" covers it too.
hook() { run "$MK_BASH" "$HOOK" "$1" <<< "$2"; }
silent() {
  hook "$@"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "want silence: $status $output"; return 1; }
}
# context_of EVENT -- the additionalContext of the one JSON object in $output.
context_of() {
  [ "$status" -eq 0 ] || { echo "exit $status: $output" >&2; return 1; }
  printf '%s' "$output" | jq -rs --arg e "$1" 'if length == 1 and .[0].hookSpecificOutput.hookEventName == $e
    then .[0].hookSpecificOutput.additionalContext else error("shape") end'
}
# usage_record TOKENS [WINDOW] -- one token_count record of a transcript.
usage_record() {
  printf '{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":%s},"model_context_window":%s}}}\n' "$1" "${2:-258400}"
}
# warns TOKENS -- the context hook gave the warning for that many thousands.
warns() {
  hook context "$(payload post-tool-use)"
  ctx="$(context_of PostToolUse)" || return 1
  printf '%s' "$ctx" | grep -qF "$1k" || { echo "want $1k: $ctx"; return 1; }
}
# filler BYTES -- transcript lines that are no token record, about BYTES long.
filler() {
  awk -v n="$1" 'BEGIN { s = sprintf("%1000s", ""); gsub(/ /, "x", s)
    for (i = 0; i < n / 1000; i++) printf "{\"type\":\"response_item\",\"payload\":{\"text\":\"%s\"}}\n", s }'
}

@test "manifest paths exist inside core/, its version is not above .claude-plugin/plugin.json" {
  [ "$(jq -r .name "$MANIFEST")" = memokit ]
  local k p
  for k in hooks skills; do
    p="$(jq -r ".$k" "$MANIFEST")"
    case "$p" in ./*) ;; *) echo "$k not relative: $p"; false ;; esac
    case "$p" in *..*) echo "$k leaves core/: $p"; false ;; esac
    [ -e "$CORE/$p" ] || { echo "$k missing: $p"; false; }
  done
  jq -en --slurpfile c "$MANIFEST" --slurpfile m "$MK_REPO/.claude-plugin/plugin.json" \
    'def v: .version | split(".") | map(tonumber); ($c[0] | v) <= ($m[0] | v)'
}

@test "marketplace.json points at ./core" {
  local m="$MK_REPO/.agents/plugins/marketplace.json"
  [ "$(jq -r '.plugins | length' "$m")" = 1 ]
  [ "$(jq -r '.plugins[0].name' "$m")" = "$(jq -r .name "$MANIFEST")" ]
  [ "$(jq -r '.plugins[0].source.source' "$m")" = local ]
  [ "$(jq -r '.plugins[0].source.path' "$m")" = ./core ]
}

@test "hooks.json: three events, the limit on SessionStart only, scripts inside core/" {
  local f="$CORE/codex/hooks.json"
  [ "$(jq -r '.hooks | keys | join(",")' "$f")" = PostToolUse,SessionStart,UserPromptSubmit ]
  [ "$(jq -r '.hooks.SessionStart[0].hooks[0].additionalContextLimit' "$f")" = 4000 ]
  [ "$(jq '[.. | objects | select(has("additionalContextLimit"))] | length' "$f")" = 1 ]
  [ "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$f")" = 'bash "${PLUGIN_ROOT}/codex/hook.sh" open' ]
  local e
  for e in UserPromptSubmit PostToolUse; do
    [ "$(jq -r ".hooks.$e[0].hooks[0].command" "$f")" = 'bash "${PLUGIN_ROOT}/codex/hook.sh" context' ]
  done
}

@test "core/ copied alone to another folder: SessionStart still works" {
  local copy="$BATS_TEST_TMPDIR/çekirdek kopya" cmd
  cp -R "$CORE" "$copy"
  cmd="$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$copy/codex/hooks.json")"
  mkdir -p "$BATS_TEST_TMPDIR/elsewhere"
  cd "$BATS_TEST_TMPDIR/elsewhere"
  run env PLUGIN_ROOT="$copy" CLAUDE_PLUGIN_ROOT=/nonexistent "$MK_BASH" -c "$cmd" <<< "$(payload session-start)"
  context_of SessionStart | grep -qF 'Session key: codex-00000000c0de'
}

@test "the script's own place wins over PLUGIN_ROOT and CLAUDE_PLUGIN_ROOT" {
  run env PLUGIN_ROOT=/nonexistent CLAUDE_PLUGIN_ROOT=/nonexistent "$MK_BASH" "$HOOK" open <<< "$(payload session-start)"
  context_of SessionStart | grep -qF 'Session key: codex-00000000c0de'
}

@test "SessionStart payload → valid JSON holding the opening" {
  printf '# STATE\nLeft by: Codex · 2026-01-02 03:04\nNext step: çay "demle" \\ $(x)\n' > "$PROJ/docs/STATE.md"
  hook open "$(payload session-start)"
  ctx="$(context_of SessionStart)"
  printf '%s' "$ctx" | grep -qF 'Next step: çay "demle" \ $(x)'
  printf '%s' "$ctx" | grep -qF 'Talk to the user in: tr'
  [ -f "$PROJ/.memokit/session/codex-00000000c0de" ]
}

@test "subfolder payload" {
  mkdir -p "$PROJ/bölüm 1"
  printf '# STATE\nLeft by: Codex · 2026-01-02 03:04\nNext step: bölüm sesini kaydet\n' > "$PROJ/docs/STATE.md"
  hook open "$(payload session-start "$PROJ/bölüm 1")"
  ctx="$(context_of SessionStart)"
  printf '%s' "$ctx" | grep -qF "Read $(cd -P "$PROJ" && pwd -P)/AGENTS.md before working."
  printf '%s' "$ctx" | grep -qxF 'Next step: bölüm sesini kaydet'
}

@test "a content project below a code project gets its opening, with its own .git or none" {
  local outer="$BATS_TEST_TMPDIR/kod" kind inner
  mkdir -p "$outer/.claude"
  printf '{}' > "$outer/.claude/memokit.json"
  for kind in git nogit; do
    inner="$outer/kanal-$kind"
    mkdir -p "$inner/.memokit" "$inner/docs"
    printf '%s' "$DEFAULT_CONTENT_CONFIG" > "$inner/.memokit/config.json"
    printf '# STATE\nLeft by: Codex · 2026-01-02 03:04\nNext step: %s\n' "$kind" > "$inner/docs/STATE.md"
    if [ "$kind" = git ]; then git -C "$inner" init -q; fi
    hook open "$(payload session-start "$inner")"
    context_of SessionStart | grep -qxF "Next step: $kind" || { echo "$kind: $output"; false; }
  done
}

@test "invalid config → the line that says why" {
  printf '{' > "$PROJ/.memokit/config.json"
  hook open "$(payload session-start)"
  context_of SessionStart | grep -qF 'memokit is off in this session'
  usage_record 250000 > "$TR"
  silent context "$(payload post-tool-use)"
}

@test "code project → the opening" {
  local code="$BATS_TEST_TMPDIR/kod projesi"
  mkdir -p "$code/.claude" "$code/src"
  printf '{}' > "$code/.claude/memokit.json"
  hook open "$(payload session-start "$code/src")"
  ctx="$(context_of SessionStart)"
  printf '%s' "$ctx" | grep -qxF 'Tool: codex'
  printf '%s' "$ctx" | grep -qF 'memokit stops no command here'
  lacks "$ctx" 'managed in Claude Code'
  [ ! -e "$code/.memokit" ]
  usage_record 250000 > "$TR"
  hook context "$(payload post-tool-use "$code")"
  context_of PostToolUse | grep -qF 250k
  [ ! -e "$code/.memokit" ]
  # it wins over a content project in the same folder
  mkdir -p "$PROJ/.claude"
  printf '{}' > "$PROJ/.claude/memokit.json"
  hook open "$(payload session-start)"
  context_of SessionStart | grep -qxF 'Tool: codex'
  # the context there too: a code project's limit, not the content config's,
  # and nothing is written into .memokit
  printf '%s' '{"version":1,"kind":"content","project":{"name":"D","tag":"DMO"},"contextBudget":{"codex":900000}}' > "$PROJ/.memokit/config.json"
  local before
  before="$(find "$PROJ/.memokit" | LC_ALL=C sort)"
  usage_record 174999 > "$TR"
  silent context "$(payload post-tool-use)"
  usage_record 175000 >> "$TR"
  hook context "$(payload post-tool-use)"
  context_of PostToolUse | grep -qF 175k
  [ "$before" = "$(find "$PROJ/.memokit" | LC_ALL=C sort)" ]
}

# code_project REVIEWER -- a code project with a codex table, REVIEWER its row.
code_project() {
  code="$BATS_TEST_TMPDIR/kod projesi"
  mkdir -p "$code/.claude"
  printf '{"version":1,"language":"en","project":{"name":"D","tag":"DMO"},"roles":{"codex":{"analyst":{"model":"gpt-a"},"coder":{"model":"gpt-c"},"reviewer":%s}}}' "$1" > "$code/.claude/memokit.json"
}

@test "code project with an external role: the user is told the role and the company" {
  local code
  code_project '{"tool":"claude","model":"opus","fallback":"gpt-c"}'
  hook open "$(payload session-start "$code")"
  context_of SessionStart | grep -qF 'memokit: D [DMO]'
  printf '%s' "$output" | jq -e '.systemMessage | contains("reviewer") and contains("Anthropic")' > /dev/null || { echo "$output"; false; }
}

@test "code project without an external role: no systemMessage" {
  local code
  code_project '{"model":"gpt-r"}'
  hook open "$(payload session-start "$code")"
  context_of SessionStart | grep -qF 'memokit: D [DMO]'
  printf '%s' "$output" | jq -e 'has("systemMessage") | not' > /dev/null || { echo "$output"; false; }
}

@test "code project: the opening is silent in a subagent" {
  local code="$BATS_TEST_TMPDIR/kod projesi"
  mkdir -p "$code/.claude"
  printf '{}' > "$code/.claude/memokit.json"
  silent open "$(payload post-tool-use-subagent "$code")"
}

@test "code project: a config that cannot be parsed gives its one line" {
  local code="$BATS_TEST_TMPDIR/kod projesi"
  mkdir -p "$code/.claude"
  printf '{' > "$code/.claude/memokit.json"
  hook open "$(payload session-start "$code")"
  context_of SessionStart | grep -qF 'memokit.json cannot be read'
  [ "$(sm)" = none ]
  usage_record 250000 > "$TR"
  silent context "$(payload post-tool-use "$code")"
}

@test "unrelated folder → no output" {
  mkdir -p "$BATS_TEST_TMPDIR/other"
  usage_record 250000 > "$TR"
  silent open "$(payload session-start "$BATS_TEST_TMPDIR/other")"
  silent context "$(payload post-tool-use "$BATS_TEST_TMPDIR/other")"
  # a memokit.json in $HOME does not make every folder under it a code project
  mkdir -p "$HOME/.claude" "$HOME/x"
  printf '{}' > "$HOME/.claude/memokit.json"
  silent open "$(payload session-start "$HOME/x")"
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/other")" ]
}

@test "context fires once at 175000 and not for a subagent payload" {
  usage_record 174999 > "$TR"
  silent context "$(payload post-tool-use)"
  usage_record 175000 >> "$TR"
  silent context "$(payload post-tool-use-subagent)"
  silent open "$(payload post-tool-use-subagent)"
  [ ! -e "$PROJ/.memokit/session" ]
  warns 175
  silent context "$(payload post-tool-use)"
  silent context "$(payload user-prompt-submit)"
}

@test "UserPromptSubmit warns under its own event name" {
  usage_record 210000 > "$TR"
  hook context "$(payload user-prompt-submit)"
  context_of UserPromptSubmit | grep -qF '210k'
}

@test "the window of the last record lowers the limit" {
  usage_record 110000 128000 > "$TR"
  warns 110
}

@test "half-written last line, missing transcript, unknown record → silent" {
  silent context "$(payload post-tool-use)"
  silent context "$(payload post-tool-use "$PROJ" "$PROJ")"
  : > "$TR"
  silent context "$(payload post-tool-use)"
  printf '{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tok' > "$TR"
  silent context "$(payload post-tool-use)"
  {
    printf '%s\n' '{"type":"event_msg","payload":{"type":"token_count","info":null}}'
    printf '%s\n' '{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":"900000"}}}}'
    printf '%s\n' '{"type":"other","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":900000}}}}'
    printf '%s\n' '["token_count"]' '"token_count"' 'token_count {' '{"payload":"token_count"}'
  } > "$TR"
  silent context "$(payload post-tool-use)"
}

@test "the last complete record counts, also before a half-written line" {
  {
    usage_record 900000
    usage_record 230000
    printf '%s\n' '{"type":"event_msg","payload":{"type":"token_count","info":null}}'
    printf '{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":800000'
  } > "$TR"
  warns 230
}

@test "only the end of the transcript is read" {
  { usage_record 900000; filler 2000000; } > "$TR"
  silent context "$(payload post-tool-use)"
  usage_record 240000 >> "$TR"
  warns 240
}

@test "MEMOKIT_CONTEXT_OFF=1 silences the warning" {
  usage_record 250000 > "$TR"
  export MEMOKIT_CONTEXT_OFF=1
  silent context "$(payload post-tool-use)"
}

@test "garbage payload → exit 0, no output" {
  usage_record 250000 > "$TR"
  local mode p
  for mode in open context bogus ''; do
    for p in '' 'not json' '[1]' '"x"' '12' 'null' '{' '{}' '{"cwd":5,"session_id":"a"}' \
      '{"cwd":"relative","session_id":"a","hook_event_name":"PostToolUse"}' \
      "$(payload post-tool-use)trailing" "$(payload post-tool-use | jq -c 'del(.session_id)')" \
      "$(payload post-tool-use | jq -c 'del(.cwd)')"; do
      silent "$mode" "$p"
    done
  done
  # an unknown event name or mode says nothing
  silent context "$(payload session-start)"
  silent bogus "$(payload post-tool-use)"
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "a relative cwd that leads into the project → no output" {
  cd "$PROJ"
  silent open "$(payload session-start .)"
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "no jq: silent" {
  local bin
  bin="$(path_without jq)"
  usage_record 250000 > "$TR"
  run env PATH="$bin" "$MK_BASH" "$HOOK" open <<< "$(payload session-start)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run env PATH="$bin" "$MK_BASH" "$HOOK" context <<< "$(payload post-tool-use)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "exactly six skills" {
  [ "$(cd "$CORE/codex/skills" && ls | tr '\n' ' ')" = "handoff init parallel resume triage upkeep " ]
  local s f ref
  for s in init handoff resume; do
    f="$CORE/codex/skills/$s/SKILL.md"
    [ "$(sed -n 1p "$f")" = '---' ]
    [ "$(sed -n 2p "$f")" = "name: $s" ]
    sed -n 3p "$f" | grep -q '^description: [^:]*\(:[^ ][^:]*\)*$' || { echo "$s: description line"; false; }
    [ "$(sed -n 4p "$f")" = '---' ]
    ref="../../../procedures/$s.md"
    grep -qF "$ref" "$f" || { echo "$s: no $ref"; false; }
    [ -f "${f%/*}/$ref" ] || { echo "$s: $ref does not resolve"; false; }
    [ "$(wc -l < "$f")" -le 15 ]
  done
  for s in handoff resume; do
    sed -n 3p "$CORE/codex/skills/$s/SKILL.md" | grep -qF 'description: Only in projects that have .claude/memokit.json or .memokit/config.json — '
  done
  lacks "$(sed -n 3p "$CORE/codex/skills/init/SKILL.md")" 'Only in projects that have'
}

# sm -- the systemMessage of the hook's JSON; "none" without the key.
sm() { printf '%s' "$output" | jq -r 'if has("systemMessage") then .systemMessage else "none" end'; }
EXT='"roles":{"codex":{"checker":{"tool":"claude","model":"opus"}}}'
# ext_config TAG -- a content config with an external role.
ext_config() {
  printf '{"version":1,"kind":"content","project":{"name":"D","tag":"%s"},"language":"en",%s}' "$1" "$EXT" > "$PROJ/.memokit/config.json"
}

@test "SessionStart with an external role: systemMessage, the context is that of open" {
  ext_config DMO
  hook open "$(payload session-start)"
  ctx="$(context_of SessionStart)"
  [ "$(sm)" = 'memokit: in this session project content can go to another company: checker to Anthropic (claude).' ]
  want="$("$MK_BASH" "$CORE/bin/memokit-state.sh" open --tool codex --dir "$PROJ" --session "$(payload session-start | jq -r .session_id)")"
  [ "$ctx" = "$want" ] || { printf 'got:\n%s\nwant:\n%s\n' "$ctx" "$want"; false; }
}

@test "SessionStart without an external role: no systemMessage key" {
  hook open "$(payload session-start)"
  context_of SessionStart | grep -qF 'Session key:'
  [ "$(sm)" = none ]
}

@test "an invalid config with an external role has no systemMessage" {
  ext_config 'bad tag'
  hook open "$(payload session-start)"
  context_of SessionStart | grep -qF 'memokit is off in this session'
  [ "$(sm)" = none ]
}

@test "context events have no systemMessage, also with an external role" {
  ext_config DMO
  usage_record 210000 > "$TR"
  hook context "$(payload user-prompt-submit)"
  context_of UserPromptSubmit | grep -qF '210k'
  [ "$(sm)" = none ]
}

@test "SessionStart: a failing notice changes neither the opening nor the exit code" {
  ext_config DMO
  d="$(mktemp -d "${MK_FIXTMP}/plug.XXXXXX")"
  cp -R "$CORE" "$d/core"
  mv "$d/core/bin/memokit-roles.sh" "$d/core/bin/real-roles.sh"
  printf '#!/usr/bin/env bash\nif [ "$1" = notice ]; then echo junk; echo boom >&2; exit 9; fi\nexec bash "${0%%/*}/real-roles.sh" "$@"\n' > "$d/core/bin/memokit-roles.sh"
  run "$MK_BASH" "$d/core/codex/hook.sh" open <<< "$(payload session-start)"
  [ "$status" -eq 0 ]
  [ "$(sm)" = none ]
  want="$("$MK_BASH" "$d/core/bin/memokit-state.sh" open --tool codex --dir "$PROJ" --session "$(payload session-start | jq -r .session_id)")"
  [ "$(context_of SessionStart)" = "$want" ]
  lacks "$output" junk
  lacks "$output" boom
}

@test "code project: a failing notice changes neither the opening nor the exit code" {
  local code d want
  code_project '{"tool":"claude","model":"opus","fallback":"gpt-c"}'
  d="$(mktemp -d "${MK_FIXTMP}/plug.XXXXXX")"
  cp -R "$CORE" "$d/core"
  mv "$d/core/bin/memokit-roles.sh" "$d/core/bin/real-roles.sh"
  printf '#!/usr/bin/env bash\nif [ "$1" = notice ]; then echo junk; echo boom >&2; exit 9; fi\nexec bash "${0%%/*}/real-roles.sh" "$@"\n' > "$d/core/bin/memokit-roles.sh"
  run "$MK_BASH" "$d/core/codex/hook.sh" open <<< "$(payload session-start "$code")"
  [ "$status" -eq 0 ]
  [ "$(sm)" = none ]
  want="$("$MK_BASH" "$d/core/bin/memokit-code-open.sh" --tool codex --dir "$code")"
  [ "$(context_of SessionStart)" = "$want" ]
  lacks "$output" junk
  lacks "$output" boom
}

@test "parallel and triage: gated, the same five lines of frontmatter, one pointer" {
  local s f ref
  for s in parallel triage; do
    f="$CORE/codex/skills/$s/SKILL.md"
    [ "$(sed -n 1p "$f")" = '---' ]
    [ "$(sed -n 2p "$f")" = "name: $s" ]
    sed -n 3p "$f" | grep -q '^description: [^:]*\(:[^ ][^:]*\)*$' || { echo "$s: description line"; false; }
    sed -n 3p "$f" | grep -qF 'description: Only in projects that have .claude/memokit.json — ' || { echo "$s: not gated"; false; }
    [ "$(sed -n 4p "$f")" = '---' ]
    grep -qF 'You are Codex.' "$f"
    grep -qF 'Codex column' "$f"
    grep -qF 'If `.claude/memokit.json` does not exist in the project root, stop' "$f" || { echo "$s: no gate"; false; }
    ref="../../../procedures/code/$s.md"
    grep -qF "\`$ref\`" "$f" || { echo "$s: no $ref"; false; }
    [ -f "${f%/*}/$ref" ] || { echo "$s: $ref does not resolve"; false; }
    grep -qF 'memokit-code-open.sh" --tool codex --dir' "$f" || { echo "$s: no opening script"; false; }
    [ "$(wc -l < "$f")" -le 15 ]
  done
}

@test "resume and handoff: both kinds of project, decided as in Claude Code" {
  local s f ref
  for s in resume handoff; do
    f="$CORE/codex/skills/$s/SKILL.md"
    sed -n 3p "$f" | grep -qF 'code project' || { echo "$s: no code project in the description"; false; }
    sed -n 3p "$f" | grep -qF 'content project' || { echo "$s: no content project in the description"; false; }
    grep -qF '(`.memokit/config.json` in the project root or above it, and no `.claude/memokit.json`)' "$f" || { echo "$s: branch rule"; false; }
    ref="../../../procedures/code/$s.md"
    grep -qF "\`$ref\`" "$f" || { echo "$s: no $ref"; false; }
    [ -f "${f%/*}/$ref" ] || { echo "$s: $ref does not resolve"; false; }
    grep -qF 'memokit-code-open.sh" --tool codex --dir' "$f" || { echo "$s: no opening script"; false; }
    grep -qF 'holds no memokit opening' "$f" || { echo "$s: runs it twice"; false; }
  done
}

@test "every entry that runs a script with <folder> says what it is" {
  local f
  for f in "$CORE/codex/skills"/{parallel,triage,resume,handoff}/SKILL.md; do
    grep -qF -- '--dir "<folder>"' "$f"
    grep -qF '`<folder>`: the folder this session works in, as a full path' "$f" || { echo "$f"; false; }
  done
}

@test "upkeep: gated on either config, frontmatter like resume, one pointer" {
  local f="$CORE/codex/skills/upkeep/SKILL.md"
  [ "$(sed -n 1p "$f")" = '---' ]
  [ "$(sed -n 2p "$f")" = 'name: upkeep' ]
  sed -n 3p "$f" | grep -q '^description: [^:]*\(:[^ ][^:]*\)*$' || { echo 'description line'; false; }
  sed -n 3p "$f" | grep -qF 'description: Only in projects that have .claude/memokit.json or .memokit/config.json — '
  [ "$(sed -n 4p "$f")" = '---' ]
  grep -qF 'You are Codex.' "$f"
  grep -qF 'Codex column' "$f"
  grep -qF 'no `.claude/memokit.json` and no `.memokit/config.json`' "$f" || { echo 'no gate'; false; }
  grep -qF '`../../../procedures/upkeep.md`' "$f"
  [ "$(grep -c 'procedures/upkeep\.md' "$f")" -eq 1 ]
  [ -f "${f%/*}/../../../procedures/upkeep.md" ]
  [ "$(wc -l < "$f")" -le 15 ]
}
