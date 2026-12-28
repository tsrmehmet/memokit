#!/usr/bin/env bats
load helpers

KEY_LINE='Session key: antigravity-00000000c0de'

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  CORE="$MK_REPO/core"
  HOOK="$CORE/antigravity/hook.sh"
  MANIFEST="$CORE/.antigravity-plugin/plugin.json"
  FIX="$MK_REPO/tests/fixtures/antigravity"
  mk_content_project
  TR="$BATS_TEST_TMPDIR/transcript.jsonl"
}

# payload NAME [CWD] [TRANSCRIPT] -- a fixture payload pointed at this test.
payload() {
  jq -c --arg cwd "${2:-$PROJ}" --arg tr "${3:-$TR}" \
    '.cwd = $cwd | .workspacePaths = [$cwd] | .transcriptPath = $tr' "$FIX/$1.json"
}
# hook MODE JSON -- run merges stderr, so "silent" covers it too.
hook() { run "$MK_BASH" "$HOOK" "$1" <<< "$2"; }
silent() {
  hook "$@"
  [ "$status" -eq 0 ] && [ "$output" = '{}' ] || { echo "want {}: $status $output"; return 1; }
}
# message_of -- the text of the one injected system message in $output; the
# output is exactly one JSON object with no other top-level key.
message_of() {
  [ "$status" -eq 0 ] || { echo "exit $status: $output" >&2; return 1; }
  printf '%s' "$output" | jq -rs 'if length == 1 and (.[0] | keys) == ["injectSteps"]
      and (.[0].injectSteps | length) == 1 and (.[0].injectSteps[0] | keys) == ["systemMessage"]
      and (.[0].injectSteps[0].systemMessage | keys) == ["systemMessage"]
    then .[0].injectSteps[0].systemMessage.systemMessage else error("shape") end'
}
# model_record INPUT [CACHE_READ] -- one model answer of a transcript; the
# values are written as given, so a string or a missing cache can be tested.
model_record() {
  printf '{"step_index":13,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","model":"model-x","input_tokens":%s%s,"output_tokens":973,"content":"ok"}\n' \
    "$1" "${2:+,\"cache_read_tokens\":$2}"
}
# warns TOKENS -- the context hook gave the warning for that many thousands.
warns() {
  hook context "$(payload pre-invocation)"
  ctx="$(message_of)" || return 1
  printf '%s' "$ctx" | grep -qF "$1k" || { echo "want $1k: $ctx"; return 1; }
}
# filler BYTES -- transcript lines that are no model record, about BYTES long.
filler() {
  awk -v n="$1" 'BEGIN { s = sprintf("%1000s", ""); gsub(/ /, "x", s)
    for (i = 0; i < n / 1000; i++) printf "{\"source\":\"USER_EXPLICIT\",\"content\":\"%s\"}\n", s }'
}

@test "manifest: valid JSON, name, version format, no other keys" {
  jq empty "$MANIFEST"
  [ "$(jq -r .name "$MANIFEST")" = memokit ]
  jq -r .version "$MANIFEST" | grep -qxE '[0-9]+\.[0-9]+\.[0-9]+'
  [ "$(jq -r 'keys | join(",")' "$MANIFEST")" = author,description,homepage,license,name,repository,version ]
}

@test "manifest: its version is not above .claude-plugin/plugin.json" {
  jq -en --slurpfile c "$MANIFEST" --slurpfile m "$MK_REPO/.claude-plugin/plugin.json" \
    'def v: .version | split(".") | map(tonumber); ($c[0] | v) <= ($m[0] | v)'
}

@test "manifest: its version equals core/.codex-plugin/plugin.json" {
  jq -en --slurpfile a "$MANIFEST" --slurpfile c "$CORE/.codex-plugin/plugin.json" \
    '$a[0].version == $c[0].version'
}

@test "hooks.json: two events with flat handler lists, every command names a file in core/" {
  local f="$CORE/hooks.json" cmd n=0
  [ "$(jq -r 'keys | join(",")' "$f")" = memokit ]
  [ "$(jq -r '.memokit | keys | join(",")' "$f")" = PreInvocation,SessionStart ]
  [ "$(jq -r '.memokit.SessionStart[].command' "$f")" = 'bash ./antigravity/hook.sh open' ]
  [ "$(jq -r '.memokit.PreInvocation[].command' "$f")" = 'bash ./antigravity/hook.sh context' ]
  [ "$(jq -c '[.memokit[][] | [.type, .timeout]] | unique' "$f")" = '[["command",20]]' ]
  while read -r _ cmd _; do
    case "$cmd" in ./*) ;; *) echo "not relative: $cmd"; false ;; esac
    case "$cmd" in *..*) echo "leaves core/: $cmd"; false ;; esac
    [ -f "$CORE/$cmd" ] || { echo "missing: $cmd"; false; }
    n=$((n + 1))
  done < <(jq -r '.memokit[][].command' "$f")
  [ "$n" -eq 2 ]
  [ -x "$HOOK" ]
}

@test "core/ copied alone to another folder: SessionStart works from the plugin root" {
  local copy="$BATS_TEST_TMPDIR/çekirdek kopya" cmd
  cp -R "$CORE" "$copy"
  cmd="$(jq -r '.memokit.SessionStart[0].command' "$copy/hooks.json")"
  cd "$copy"
  run env PLUGIN_ROOT=/nonexistent CLAUDE_PLUGIN_ROOT=/nonexistent "$MK_BASH" -c "$cmd" <<< "$(payload session-start)"
  message_of | grep -qF "$KEY_LINE"
}

@test "the script's own place wins over PLUGIN_ROOT and CLAUDE_PLUGIN_ROOT" {
  run env PLUGIN_ROOT=/nonexistent CLAUDE_PLUGIN_ROOT=/nonexistent "$MK_BASH" "$HOOK" open <<< "$(payload session-start)"
  message_of | grep -qF "$KEY_LINE"
}

@test "SessionStart payload → one JSON object holding the opening" {
  printf '# STATE\nLeft by: Antigravity · 2026-01-02 03:04\nNext step: çay "demle" \\ $(x)\n' > "$PROJ/docs/STATE.md"
  hook open "$(payload session-start)"
  ctx="$(message_of)"
  printf '%s' "$ctx" | grep -qF 'Next step: çay "demle" \ $(x)'
  printf '%s' "$ctx" | grep -qF 'Talk to the user in: tr'
  [ -f "$PROJ/.memokit/session/antigravity-00000000c0de" ]
}

@test "an opening near 10000 bytes arrives whole" {
  local want got
  printf '%s' "$(jq -nc '{version:1,kind:"content",project:{name:"Demo",tag:"DMO"},language:"tr",sharedRules:[range(400) | "../ortak kurallar/dosya \(.).md"]}')" \
    > "$PROJ/.memokit/config.json"
  { printf '# STATE\n'; awk 'BEGIN { for (i = 0; i < 400; i++) print "çğıöşü \"ÇĞİÖŞÜ\" \\ satır" }'; } > "$PROJ/docs/STATE.md"
  want="$("$MK_BASH" "$CORE/bin/memokit-state.sh" open --tool antigravity --dir "$PROJ" --session 0a000000-0000-4000-8000-00000000c0de)"
  [ "$(printf '%s' "$want" | wc -c)" -ge 9500 ]
  [ "$(printf '%s' "$want" | wc -c)" -le 10000 ]
  hook open "$(payload session-start)"
  got="$(message_of)"
  [ "$got" = "$want" ]
}

@test "subfolder payload" {
  mkdir -p "$PROJ/bölüm 1"
  printf '# STATE\nLeft by: Antigravity · 2026-01-02 03:04\nNext step: bölüm sesini kaydet\n' > "$PROJ/docs/STATE.md"
  hook open "$(payload session-start "$PROJ/bölüm 1")"
  ctx="$(message_of)"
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
    printf '# STATE\nLeft by: Antigravity · 2026-01-02 03:04\nNext step: %s\n' "$kind" > "$inner/docs/STATE.md"
    if [ "$kind" = git ]; then git -C "$inner" init -q; fi
    hook open "$(payload session-start "$inner")"
    message_of | grep -qxF "Next step: $kind" || { echo "$kind: $output"; false; }
  done
}

@test "invalid config → the line that says why" {
  printf '{' > "$PROJ/.memokit/config.json"
  hook open "$(payload session-start)"
  message_of | grep -qF 'memokit is off in this session'
  model_record 250000 > "$TR"
  silent context "$(payload pre-invocation)"
}

@test "code project → the opening" {
  local code="$BATS_TEST_TMPDIR/kod projesi"
  mkdir -p "$code/.claude" "$code/src"
  printf '{}' > "$code/.claude/memokit.json"
  hook open "$(payload session-start "$code/src")"
  ctx="$(message_of)"
  printf '%s' "$ctx" | grep -qxF 'Tool: antigravity'
  printf '%s' "$ctx" | grep -qF 'memokit stops no command here'
  lacks "$ctx" 'managed in Claude Code'
  [ ! -e "$code/.memokit" ]
  model_record 250000 > "$TR"
  hook context "$(payload pre-invocation "$code")"
  message_of | grep -qF 250k
  [ ! -e "$code/.memokit" ]
  # it wins over a content project in the same folder
  mkdir -p "$PROJ/.claude"
  printf '{}' > "$PROJ/.claude/memokit.json"
  hook open "$(payload session-start)"
  message_of | grep -qxF 'Tool: antigravity'
  # the context there too: a code project's limit, not the content config's,
  # and nothing is written into .memokit
  printf '%s' '{"version":1,"kind":"content","project":{"name":"D","tag":"DMO"},"contextBudget":{"antigravity":900000}}' > "$PROJ/.memokit/config.json"
  local before
  before="$(find "$PROJ/.memokit" | LC_ALL=C sort)"
  model_record 174999 > "$TR"
  silent context "$(payload pre-invocation)"
  model_record 175000 >> "$TR"
  hook context "$(payload pre-invocation)"
  message_of | grep -qF 175k
  [ "$before" = "$(find "$PROJ/.memokit" | LC_ALL=C sort)" ]
}

@test "code project: the opening is silent in a subagent" {
  local code="$BATS_TEST_TMPDIR/kod projesi"
  mkdir -p "$code/.claude"
  printf '{}' > "$code/.claude/memokit.json"
  silent open "$(payload session-start "$code" | jq -c '.conversationId = "other"')"
}

@test "code project: a config that cannot be parsed gives its one line" {
  local code="$BATS_TEST_TMPDIR/kod projesi"
  mkdir -p "$code/.claude"
  printf '{' > "$code/.claude/memokit.json"
  hook open "$(payload session-start "$code")"
  message_of | grep -qF 'memokit.json cannot be read'
  model_record 250000 > "$TR"
  silent context "$(payload pre-invocation "$code")"
}

@test "unrelated folder → {}" {
  mkdir -p "$BATS_TEST_TMPDIR/other"
  model_record 250000 > "$TR"
  silent open "$(payload session-start "$BATS_TEST_TMPDIR/other")"
  silent context "$(payload pre-invocation "$BATS_TEST_TMPDIR/other")"
  # a memokit.json in $HOME does not make every folder under it a code project
  mkdir -p "$HOME/.claude" "$HOME/x"
  printf '{}' > "$HOME/.claude/memokit.json"
  silent open "$(payload session-start "$HOME/x")"
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/other")" ]
}

@test "subagent payload → {} for both modes" {
  model_record 250000 > "$TR"
  silent open "$(payload session-start-subagent)"
  silent context "$(payload pre-invocation-subagent)"
  [ ! -e "$PROJ/.memokit/session" ]
  # without the root id a subagent cannot be told apart
  silent open "$(payload session-start | jq -c 'del(.rootConversationId)')"
  silent context "$(payload pre-invocation | jq -c 'del(.rootConversationId)')"
}

@test "context fires once at 175000" {
  model_record 174999 > "$TR"
  silent context "$(payload pre-invocation)"
  model_record 175000 >> "$TR"
  warns 175
  silent context "$(payload pre-invocation)"
}

@test "the size is input_tokens plus cache_read_tokens" {
  model_record 3195 171804 > "$TR"
  silent context "$(payload pre-invocation)"
  model_record 3196 206804 >> "$TR"
  warns 210
}

@test "a string cache_read_tokens counts as 0" {
  model_record 150000 '"900000"' > "$TR"
  silent context "$(payload pre-invocation)"
}

@test "half-written last line, missing transcript, unknown record → {}" {
  silent context "$(payload pre-invocation)"
  silent context "$(payload pre-invocation "$PROJ" "$PROJ")"
  : > "$TR"
  silent context "$(payload pre-invocation)"
  printf '{"source":"MODEL","input_tok' > "$TR"
  silent context "$(payload pre-invocation)"
  {
    model_record '"900000"'
    model_record null 900000
    printf '%s\n' '{"source":"USER_EXPLICIT","input_tokens":900000}' '{"source":"SYSTEM","input_tokens":900000}'
    printf '%s\n' '{"input_tokens":900000}' '["input_tokens"]' '"input_tokens"' 'input_tokens {'
  } > "$TR"
  silent context "$(payload pre-invocation)"
}

@test "the last complete model record counts, also before other lines and a half-written one" {
  {
    model_record 900000
    model_record 230000
    printf '%s\n' '{"source":"USER_EXPLICIT","input_tokens":900000}'
    model_record '"900000"'
    printf '{"source":"MODEL","type":"PLANNER_RESPONSE","input_tokens":800000'
  } > "$TR"
  warns 230
}

@test "only the end of the transcript is read" {
  { model_record 900000; filler 2000000; } > "$TR"
  silent context "$(payload pre-invocation)"
  model_record 240000 >> "$TR"
  warns 240
}

@test "MEMOKIT_CONTEXT_OFF=1 silences the warning" {
  model_record 250000 > "$TR"
  export MEMOKIT_CONTEXT_OFF=1
  silent context "$(payload pre-invocation)"
}

@test "garbage payload → exit 0, {}" {
  model_record 250000 > "$TR"
  local mode p
  for mode in open context bogus ''; do
    for p in '' 'not json' '[1]' '"x"' '12' 'null' '{' '{}' '{"cwd":5,"conversationId":"a","rootConversationId":"a"}' \
      '{"cwd":"relative","conversationId":"a","rootConversationId":"a","hookEventName":"PreInvocation"}' \
      "$(payload pre-invocation)trailing" "$(payload pre-invocation | jq -c 'del(.conversationId)')" \
      "$(payload pre-invocation | jq -c 'del(.cwd)')"; do
      silent "$mode" "$p"
    done
  done
  # a wrong event name or mode says nothing
  silent context "$(payload session-start)"
  silent open "$(payload pre-invocation)"
  silent bogus "$(payload pre-invocation)"
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "a relative cwd that leads into the project → {}" {
  cd "$PROJ"
  silent open "$(payload session-start .)"
  [ ! -e "$PROJ/.memokit/session" ]
}

@test "no jq: {}" {
  local bin
  bin="$(path_without jq)"
  model_record 250000 > "$TR"
  run env PATH="$bin" "$MK_BASH" "$HOOK" open <<< "$(payload session-start)"
  [ "$status" -eq 0 ]
  [ "$output" = '{}' ]
  run env PATH="$bin" "$MK_BASH" "$HOOK" context <<< "$(payload pre-invocation)"
  [ "$status" -eq 0 ]
  [ "$output" = '{}' ]
}

@test "exactly six skills" {
  [ "$(cd "$CORE/skills" && ls | tr '\n' ' ')" = "handoff init parallel resume triage upkeep " ]
  local s f ref
  for s in init handoff resume; do
    f="$CORE/skills/$s/SKILL.md"
    [ "$(sed -n 1p "$f")" = '---' ]
    [ "$(sed -n 2p "$f")" = "name: $s" ]
    sed -n 3p "$f" | grep -q '^description: [^:]*\(:[^ ][^:]*\)*$' || { echo "$s: description line"; false; }
    [ "$(sed -n 4p "$f")" = '---' ]
    grep -qF 'You are Antigravity.' "$f"
    grep -qF 'Antigravity column' "$f"
    ref="../../procedures/$s.md"
    grep -qF "\`$ref\`" "$f" || { echo "$s: no $ref"; false; }
    [ -f "${f%/*}/$ref" ] || { echo "$s: $ref does not resolve"; false; }
    [ "$(wc -l < "$f")" -le 15 ]
  done
  for s in handoff resume; do
    sed -n 3p "$CORE/skills/$s/SKILL.md" | grep -qF 'description: Only in projects that have .claude/memokit.json or .memokit/config.json — '
    sed -n 3p "$CORE/skills/$s/SKILL.md" | grep -qF 'in Antigravity, Codex or Claude Code'
  done
  lacks "$(sed -n 3p "$CORE/skills/init/SKILL.md")" 'Only in projects that have'
  grep -qF 'ANTIGRAVITY_CONVERSATION_ID' "$CORE/skills/resume/SKILL.md"
}

@test "parallel and triage: gated, the same five lines of frontmatter, one pointer" {
  local s f ref
  for s in parallel triage; do
    f="$CORE/skills/$s/SKILL.md"
    [ "$(sed -n 1p "$f")" = '---' ]
    [ "$(sed -n 2p "$f")" = "name: $s" ]
    sed -n 3p "$f" | grep -q '^description: [^:]*\(:[^ ][^:]*\)*$' || { echo "$s: description line"; false; }
    sed -n 3p "$f" | grep -qF 'description: Only in projects that have .claude/memokit.json — ' || { echo "$s: not gated"; false; }
    [ "$(sed -n 4p "$f")" = '---' ]
    grep -qF 'You are Antigravity.' "$f"
    grep -qF 'Antigravity column' "$f"
    grep -qF 'If `.claude/memokit.json` does not exist in the project root, stop' "$f" || { echo "$s: no gate"; false; }
    ref="../../procedures/code/$s.md"
    grep -qF "\`$ref\`" "$f" || { echo "$s: no $ref"; false; }
    [ -f "${f%/*}/$ref" ] || { echo "$s: $ref does not resolve"; false; }
    grep -qF 'memokit-code-open.sh" --tool antigravity --dir' "$f" || { echo "$s: no opening script"; false; }
    [ "$(wc -l < "$f")" -le 15 ]
  done
}

@test "resume and handoff: both kinds of project, decided as in Claude Code" {
  local s f ref
  for s in resume handoff; do
    f="$CORE/skills/$s/SKILL.md"
    sed -n 3p "$f" | grep -qF 'code project' || { echo "$s: no code project in the description"; false; }
    sed -n 3p "$f" | grep -qF 'content project' || { echo "$s: no content project in the description"; false; }
    grep -qF '(`.memokit/config.json` in the project root or above it, and no `.claude/memokit.json`)' "$f" || { echo "$s: branch rule"; false; }
    ref="../../procedures/code/$s.md"
    grep -qF "\`$ref\`" "$f" || { echo "$s: no $ref"; false; }
    [ -f "${f%/*}/$ref" ] || { echo "$s: $ref does not resolve"; false; }
    grep -qF 'memokit-code-open.sh" --tool antigravity --dir' "$f" || { echo "$s: no opening script"; false; }
    grep -qF 'holds no memokit opening' "$f" || { echo "$s: runs it twice"; false; }
  done
}

@test "every entry that runs a script with <folder> says what it is" {
  local f
  for f in "$CORE/skills"/{parallel,triage,resume,handoff}/SKILL.md; do
    grep -qF -- '--dir "<folder>"' "$f"
    grep -qF '`<folder>`: the folder this session works in, as a full path' "$f" || { echo "$f"; false; }
  done
}

@test "upkeep: gated on either config, frontmatter like resume, one pointer" {
  local f="$CORE/skills/upkeep/SKILL.md"
  [ "$(sed -n 1p "$f")" = '---' ]
  [ "$(sed -n 2p "$f")" = 'name: upkeep' ]
  sed -n 3p "$f" | grep -q '^description: [^:]*\(:[^ ][^:]*\)*$' || { echo 'description line'; false; }
  sed -n 3p "$f" | grep -qF 'description: Only in projects that have .claude/memokit.json or .memokit/config.json — '
  [ "$(sed -n 4p "$f")" = '---' ]
  grep -qF 'You are Antigravity.' "$f"
  grep -qF 'Antigravity column' "$f"
  grep -qF 'no `.claude/memokit.json` and no `.memokit/config.json`' "$f" || { echo 'no gate'; false; }
  grep -qF '`../../procedures/upkeep.md`' "$f"
  [ "$(grep -c 'procedures/upkeep\.md' "$f")" -eq 1 ]
  [ -f "${f%/*}/../../procedures/upkeep.md" ]
  [ "$(wc -l < "$f")" -le 15 ]
}
