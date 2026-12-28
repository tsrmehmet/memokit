#!/usr/bin/env bats
# uk_skills of memokit-upkeep.sh: skill folders, their use and the skill and twice
# lines. Every record below is made up; NOW is fixed.
load helpers

T=$'\t'
CODE='{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"}'
TABLE='{"analyst":{"model":"m-a"},"coder":{"model":"m-c"},"reviewer":{"model":"m-r"}}'
NOW=1782864000 # 2026-07-01 00:00 UTC

setup() {
  mkdir -p "$BATS_TEST_TMPDIR/home" "$BATS_TEST_TMPDIR/fake" "$BATS_TEST_TMPDIR/proje ş ığ"
  export HOME="$(cd -P "$BATS_TEST_TMPDIR/home" && pwd -P)"
  unset CLAUDE_CONFIG_DIR CODEX_HOME COPILOT_HOME XDG_CONFIG_HOME
  PROJ="$(cd -P "$BATS_TEST_TMPDIR/proje ş ığ" && pwd -P)"
  mkdir -p "$PROJ/.claude"
  printf '%s\n' "$CODE" > "$PROJ/.claude/memokit.json"
  git -C "$PROJ" init -q
  local c
  for c in claude codex agy copilot; do fake "$c" '[]'; done
  export PATH="$BATS_TEST_TMPDIR/fake:$PATH"
  export MEMOKIT_UPKEEP_NOW="$NOW"
  export ERR="$BATS_TEST_TMPDIR/err"
  UPKEEP="$MK_REPO/core/bin/memokit-upkeep.sh"
}

# fake NAME JSON -- a command that prints JSON and notes its folder and words.
fake() {
  printf '%s\n' "$2" > "$BATS_TEST_TMPDIR/fake/$1.json"
  printf '#!/bin/sh\nprintf "%%s %%s\\n" "$PWD" "$*" >> "%s"\ncat "%s"\n' \
    "$BATS_TEST_TMPDIR/fake/$1.log" "$BATS_TEST_TMPDIR/fake/$1.json" > "$BATS_TEST_TMPDIR/fake/$1"
  chmod +x "$BATS_TEST_TMPDIR/fake/$1"
}

# ago DAYS -- epoch seconds DAYS before NOW.
ago() { echo $((NOW - $1 * 86400)); }
day() { jq -rn --argjson t "$(ago "$1")" '$t | strftime("%Y-%m-%d")'; }
# age DAYS FILE -- FILE was last written DAYS before NOW.
age() { TZ=UTC touch -t "$(jq -rn --argjson t "$(ago "$1")" '$t | strftime("%Y%m%d%H%M.%S")')" "$2"; }

# skill FOLDER [DAYS [FRONT_MATTER]] -- a SKILL.md written DAYS ago (default 90).
skill() {
  mkdir -p "$1"
  printf '%b' "${3:----\\nname: ${1##*/}\\ndescription: abcde\\n---\\nbody\\n}" > "$1/SKILL.md"
  age "${2:-90}" "$1/SKILL.md"
}

# record DAYS FILE LINE... -- a record file written DAYS ago.
record() {
  local days="$1" f="$2"
  shift 2
  mkdir -p "$(dirname "$f")"
  printf '%s\n' "$@" > "$f"
  age "$days" "$f"
}

# counter NAME DAYS COUNT ... -- ~/.claude.json
counter() {
  local json='{"skillUsage":{},"projects":{"/x/OTHER-PROJECT":{}}}'
  while [ $# -ge 3 ]; do
    json="$(jq -c --arg n "$1" --argjson t "$(($(ago "$2") * 1000))" --argjson c "$3" \
      '.skillUsage[$n] = {usageCount:$c, lastUsedAt:$t}' <<< "$json")"
    shift 3
  done
  printf '%s\n' "$json" > "$HOME/.claude.json"
}

scan() {
  run "$MK_BASH" -c '"$0" "$@" 2>"$ERR"' "$MK_BASH" "$UPKEEP" scan --tool "${1:-claude}" --dir "$PROJ"
  [ "$status" -eq 0 ] || { echo "status $status: $output"; cat "$ERR"; return 1; }
  [ ! -s "$ERR" ] || { cat "$ERR"; return 1; }
}
kind() { printf '%s\n' "$output" | awk -F'\t' -v k="$1" '$1 == k'; }
# of NAME [TOOL] -- "level bytes uses date verdict" of the skill lines of NAME.
of() {
  kind skill | awk -F'\t' -v n="$1" -v t="${2:-}" '$4 == n && (t == "" || $3 == t) { print $2, $5, $6, $7, $8 }'
}
is() { local got; got="$(of "$1" "${3:-}")"; [ "$got" = "$2" ] || { echo "$1: got '$got', wanted '$2'"; kind skill; kind note; return 1; }; }
has_note() { kind note | grep -qF -- "$1" || { echo "no note with '$1':"; kind note; return 1; }; }
tool_table() {
  jq -c --arg t "$1" --argjson r "$TABLE" '.roles = {($t): $r}' <<< "$CODE" > "$PROJ/.claude/memokit.json"
}

@test "claude: used, not used, short and the line's fields" {
  local s="$HOME/.claude/skills"
  skill "$s/yesterday"; skill "$s/old"; skill "$s/never"; skill "$s/fresh" 10; skill "$s/edge"
  counter yesterday 1 7 old 31 3 edge 30 1
  scan
  is yesterday "user 5 7 $(day 1) used"
  is old "user 5 3 $(day 31) not-used"
  is edge "user 5 1 $(day 30) used"
  is never 'user 5 0 - not-used'
  is fresh 'user 5 0 - short'
  [ "$(kind skill | grep -F never)" = "skill${T}user${T}claude${T}never${T}5${T}0${T}-${T}not-used${T}$s/never" ]
}

@test "claude: records younger than 30 days give short" {
  skill "$HOME/.claude/skills/never"
  counter other 12 4
  scan
  is never 'user 5 0 - short'
}

@test "claude: no usable counter is unknown" {
  skill "$HOME/.claude/skills/never"
  local json
  for json in '' '{}' '{"skillUsage":{}}' '{"skillUsage":{"a":{"count":1,"used":2}}}' \
    '{"skillUsage":[1]}' 'SECRET-TALK {' '"SECRET-TALK"'; do
    rm -f "$HOME/.claude.json"
    [ -z "$json" ] || printf '%s\n' "$json" > "$HOME/.claude.json"
    scan
    is never 'user 5 - - unknown'
    [[ "$output" != *SECRET-TALK* ]] || { echo "$output"; return 1; }
  done
}

@test "claude: project, user and synced folders; hidden and backup folders are left out" {
  mkdir -p "$PROJ/alt"
  skill "$PROJ/.claude/skills/own"
  skill "$HOME/.claude/skills/synced/acct/shared"
  skill "$HOME/.claude/skills/.hidden"
  skill "$HOME/.claude/skills/skills-backup-2026-01-01"
  skill "$HOME/.claude/skills/skills-yedek-2026-01-01"
  mkdir -p "$HOME/.claude/skills/empty"
  scan
  is own 'project 5 - - unknown'
  is anthropic-skills:shared 'user 5 - - unknown'
  [ "$(kind skill | wc -l)" -eq 2 ] || { kind skill; false; }
  PROJ="$PROJ/alt" scan
  is own 'project 5 - - unknown'
}

@test "claude: CLAUDE_CONFIG_DIR moves the skills and the counter" {
  skill "$HOME/cfg/skills/mine"
  skill "$HOME/.claude/skills/other"
  counter mine 40 9
  mv "$HOME/.claude.json" "$HOME/cfg/.claude.json"
  CLAUDE_CONFIG_DIR="$HOME/cfg" scan
  is mine "user 5 9 $(day 40) not-used"
  [ -z "$(of other)" ]
}

@test "description bytes: several lines, block scalar, quotes, CRLF, Turkish, none" {
  local s="$HOME/.claude/skills"
  skill "$s/plain" 90 '---\nname: a\ndescription: abc\n  def\n\nother: x\n---\n'
  skill "$s/block" 90 '---\ndescription: >-\n  abc\n  def\nname: a\n---\n'
  skill "$s/quoted" 90 '---\ndescription: "abc"\n---\n'
  skill "$s/crlf" 90 '---\r\ndescription: şç\r\n---\r\n'
  skill "$s/none" 90 '---\nname: a\n---\ndescription: not this\n'
  skill "$s/bare" 90 'description: not this\n'
  scan
  is plain 'user 7 - - unknown'
  is block 'user 7 - - unknown'
  is quoted 'user 3 - - unknown'
  is crlf 'user 4 - - unknown'
  is none 'user - - - unknown'
  is bare 'user - - - unknown'
}

codex_call() { jq -cn --arg i "$1" '{timestamp:"t",type:"response_item",payload:{type:"custom_tool_call",name:"exec",input:$i}}'; }
codex_msg() { jq -cn --arg r "$1" --arg t "$2" '{type:"response_item",payload:{type:"message",role:$r,content:[{type:"input_text",text:$t}]}}'; }

@test "codex: a read counts once per file; the skill list counts 0; no bytes" {
  tool_table codex
  local s="$HOME/.agents/skills" r="$HOME/.codex/sessions/2026/05"
  skill "$s/read"; skill "$s/typed"; skill "$s/listed"; skill "$s/elsewhere"
  record 40 "$r/a/rollout-1.jsonl" 'SECRET-TALK {broken' \
    "$(codex_call 'cat ~/.agents/skills/read/SKILL.md')" \
    "$(codex_call 'sed -n 1p /h/.codex/plugins/cache/x/skills/read/SKILL.md SECRET-TALK')" \
    "$(codex_call 'cat /h/OTHER-PROJECT/elsewhere/SKILL.md')" \
    "$(codex_msg developer '<skills_instructions> /h/.agents/skills/listed/SKILL.md SECRET-TALK')" \
    "$(codex_msg user '<skill>
<name>pl:typed</name>
SECRET-TALK')"
  printf '%s' "$(codex_call 'cat /h/.agents/skills/read/SKILL.md')" > "$r/a/rollout-2.jsonl"
  age 2 "$r/a/rollout-2.jsonl"
  record 3 "$r/rollout-3.jsonl" "$(codex_msg user 'SECRET-TALK')"
  scan codex
  is read "user - 2 $(day 2) used" codex
  is typed "user - 1 $(day 40) not-used" codex
  is listed 'user - 0 - not-used' codex
  is elsewhere 'user - 0 - not-used' codex
  [[ "$output" != *SECRET-TALK* && "$output" != *OTHER-PROJECT* && "$output" != *rollout* ]] || { echo "$output"; false; }
}

@test "codex: CODEX_HOME, short records and compressed files" {
  tool_table codex
  export CODEX_HOME="$HOME/ch"
  skill "$HOME/.agents/skills/never"
  record 12 "$CODEX_HOME/sessions/rollout-1.jsonl" "$(codex_call ls)"
  record 80 "$CODEX_HOME/sessions/x/rollout-2.jsonl.zst" SECRET-TALK
  record 90 "$CODEX_HOME/sessions/x/rollout-3.jsonl.zst" SECRET-TALK
  scan codex
  is never 'user - 0 - short' codex
  has_note '2 Codex session files are compressed (.zst) and were not read.'
}

@test "codex, antigravity, copilot: records that are absent or of another shape are unknown" {
  local t
  for t in codex antigravity copilot; do
    tool_table "$t"
    skill "$HOME/.agents/skills/never"
    scan "$t"
    is never "user $([ "$t" = codex ] && echo - || echo 5) - - unknown" "$t"
  done
  local line='{"kind":"new-shape","payload":"SECRET-TALK","tool_calls":"SECRET-TALK","type":7}'
  record 90 "$HOME/.codex/sessions/rollout-1.jsonl" "$line" '[1]'
  record 90 "$HOME/.gemini/antigravity-cli/brain/c/.system_generated/logs/transcript_full.jsonl" "$line" '"x"'
  record 90 "$HOME/.copilot/session-state/s/events.jsonl" "$line" 'SECRET-TALK'
  for t in codex antigravity copilot; do
    tool_table "$t"
    scan "$t"
    is never "user $([ "$t" = codex ] && echo - || echo 5) - - unknown" "$t"
    [[ "$output" != *SECRET-TALK* ]] || { echo "$output"; false; }
  done
}

@test "antigravity and copilot: a use is counted after a corrupt line" {
  tool_table antigravity
  skill "$HOME/.gemini/config/skills/g one"
  skill "$HOME/.copilot/skills/c"
  record 5 "$HOME/.gemini/antigravity-cli/brain/conv 1/.system_generated/logs/transcript_full.jsonl" \
    '{"tool_calls":[ SECRET-TALK' \
    "$(jq -cn '{content:"SECRET-TALK",tool_calls:[{name:"read_file",args:{Path:"/h/.gemini/config/skills/g one/SKILL.md"}}]}')"
  scan antigravity
  is 'g one' "user 5 1 $(day 5) used" antigravity

  tool_table copilot
  record 45 "$HOME/.copilot/session-state/s1/events.jsonl" '{"type":"skill.inv SECRET-TALK' \
    '{"type":"skill.invoked","data":{"name":"c","path":"SECRET-TALK"}}' \
    '{"type":"tool.execution_start","data":{"toolName":"skill","arguments":{"skill":"c"}}}'
  scan copilot
  is c "user 5 1 $(day 45) not-used" copilot
  [[ "$output" != *SECRET-TALK* ]] || { echo "$output"; false; }
}

@test "an unreadable record turns not-used into unknown, with a note" {
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  tool_table copilot
  skill "$HOME/.copilot/skills/never"
  record 45 "$HOME/.copilot/session-state/s1/events.jsonl" '{"type":"session.start","data":{}}'
  record 45 "$HOME/.copilot/session-state/s2/events.jsonl" SECRET-TALK
  chmod 000 "$HOME/.copilot/session-state/s2/events.jsonl"
  scan copilot
  chmod 600 "$HOME/.copilot/session-state/s2/events.jsonl"
  is never 'user 5 - - unknown' copilot
  has_note 'records of copilot cannot be read'
}

@test "cursor: unknown, project and user folders" {
  tool_table cursor
  skill "$PROJ/.grok/skills/g"
  skill "$HOME/.cursor/skills/h"
  scan cursor
  is g 'project 5 - - unknown' cursor
  is h 'user 5 - - unknown' cursor
}

@test "claude plugins: enabled, this project or user, each id once" {
  local p="$HOME/plug"
  skill "$p/a/skills/one"; skill "$p/b/skills/two"; skill "$p/c/skills/three"; skill "$p/d/skills/four"
  skill "$p/e/skills/own"; skill "$p/old/skills/stale"
  fake claude "$(jq -cn --arg p "$p" --arg r "$PROJ" '[
    {id:"a@m",enabled:true,scope:"user",installPath:($p+"/a")},
    {id:"b@m",enabled:false,scope:"user",installPath:($p+"/b")},
    {id:"c@m",enabled:true,scope:"project",projectPath:"/x/OTHER-PROJECT",installPath:($p+"/c")},
    {id:"d@m",enabled:true,scope:"user",installPath:($p+"/old")},
    {id:"d@m",enabled:true,scope:"local",projectPath:$r,installPath:($p+"/d")},
    {id:"memokit@m",enabled:true,scope:"user",installPath:($p+"/e")}]')"
  counter a:one 1 2
  scan
  is a:one "user 5 2 $(day 1) used"
  is d:four 'user 5 0 - short'
  is memokit:own 'memokit 5 0 - short'
  [ "$(kind skill | wc -l)" -eq 3 ] || { kind skill; false; }
  [[ "$output" != *OTHER-PROJECT* ]] || { echo "$output"; false; }
  grep -qxF "$PROJ plugin list --json" "$BATS_TEST_TMPDIR/fake/claude.log"
}

@test "claude plugins: a broken or missing command gives a note" {
  fake claude 'SECRET-TALK'
  scan
  has_note 'claude plugin list'
  [[ "$output" != *SECRET-TALK* ]] || { echo "$output"; false; }
  rm "$BATS_TEST_TMPDIR/fake/claude"
  local bin
  bin="$(path_without claude codex agy copilot)"
  ln -s "$(command -v cmp)" "$bin/cmp"
  PATH="$bin" scan
  has_note 'claude is not on PATH'
}

@test "codex and antigravity plugins: a note with the number of enabled ones" {
  tool_table codex
  fake codex '{"installed":[{"pluginId":"a","enabled":true},{"pluginId":"b","enabled":false}]}'
  scan codex
  has_note '1 enabled codex plugin(s)'
  grep -qF 'plugin list --json' "$BATS_TEST_TMPDIR/fake/codex.log"
  tool_table antigravity
  fake agy '[{"name":"a","enabled":true},{"name":"b","enabled":true}]'
  scan antigravity
  has_note '2 enabled antigravity plugin(s)'
}

@test "twice: two folders of one tool; a link to the same folder is not" {
  skill "$PROJ/.claude/skills/both"; skill "$HOME/.claude/skills/both"
  skill "$HOME/.claude/skills/linked"
  ln -s "$HOME/.claude/skills/linked" "$PROJ/.claude/skills/linked"
  scan
  [ "$(kind twice)" = "twice${T}both${T}claude${T}$PROJ/.claude/skills/both${T}$HOME/.claude/skills/both" ] || { kind twice; false; }
  [ "$(kind skill | grep -c linked)" -eq 1 ]
}

# gone PIDFILE -- none of the processes a fake noted is left.
gone() {
  local p n
  [ -s "$1" ] || { echo "no process noted"; return 1; }
  while read -r p; do
    for ((n = 0; n < 20; n++)); do kill -0 "$p" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$p" 2>/dev/null; then echo "process $p is left"; return 1; fi
  done < "$1"
}

# slow NAME BODY -- a fake command that notes its process ids, then runs BODY.
slow() {
  printf '#!/bin/sh\necho $$ >> "%s"\n%s\n' "$BATS_TEST_TMPDIR/pids" "$2" > "$BATS_TEST_TMPDIR/fake/$1"
  chmod +x "$BATS_TEST_TMPDIR/fake/$1"
}

@test "claude: a counter entry of another shape is unknown and dates nothing" {
  local s="$HOME/.claude/skills" n json
  for n in iso nocount zero seconds huge future word never; do skill "$s/$n"; done
  json="$(jq -cn --argjson ok "$(($(ago 50) * 1000))" --argjson y "$(($(ago 1) * 1000))" \
    --argjson f "$(($(ago -3) * 1000))" '{skillUsage:{
      ok:{usageCount:1,lastUsedAt:$ok}, iso:{usageCount:12,lastUsedAt:"2026-06-30T10:00:00Z"},
      nocount:{lastUsedAt:$y}, zero:{usageCount:1,lastUsedAt:0}, seconds:{usageCount:9,lastUsedAt:($y / 1000)},
      huge:{usageCount:1,lastUsedAt:1e300}, future:{usageCount:1,lastUsedAt:$f}, word:"SECRET-TALK"}}')"
  printf '%s\n' "$json" > "$HOME/.claude.json"
  scan
  for n in iso nocount zero seconds huge future word; do is "$n" 'user 5 - - unknown'; done
  is never 'user 5 0 - not-used'
  [[ "$output" != *SECRET-TALK* ]] || { echo "$output"; false; }
  json="$(jq -c --argjson y "$(($(ago 3) * 1000))" '.skillUsage.ok.lastUsedAt = $y' <<< "$json")"
  printf '%s\n' "$json" > "$HOME/.claude.json"
  scan
  is never 'user 5 0 - short'
}

codex_fn() { jq -cn --arg a "$1" '{type:"response_item",payload:{type:"function_call",name:"js",arguments:$a}}'; }

@test "codex: only a tool call makes a record readable; function_call is read" {
  tool_table codex
  skill "$HOME/.agents/skills/daily"; skill "$HOME/.agents/skills/never"
  local r="$HOME/.codex/sessions"
  record 60 "$r/rollout-1.jsonl" "$(codex_msg user hello)"
  scan codex
  is never 'user - - - unknown' codex
  record 1 "$r/rollout-2.jsonl" "$(codex_fn '{"cmd":"cat /h/.agents/skills/daily/SKILL.md"}')"
  scan codex
  is daily "user - 1 $(day 1) used" codex
  is never 'user - 0 - short' codex
}

@test "codex: a young compressed file holds back not-used, an old one does not" {
  tool_table codex
  skill "$HOME/.agents/skills/never"
  local r="$HOME/.codex/sessions"
  record 60 "$r/rollout-1.jsonl" "$(codex_call ls)"
  record 40 "$r/rollout-2.jsonl.zst" x
  scan codex
  is never 'user - 0 - not-used' codex
  has_note '1 Codex session files are compressed'
  record 1 "$r/rollout-3.jsonl.zst" x
  scan codex
  is never 'user - - - unknown' codex
  has_note '2 Codex session files are compressed'
}

@test "codex: a NUL byte hides nothing" {
  tool_table codex
  skill "$HOME/.agents/skills/daily"
  local f="$HOME/.codex/sessions/rollout-1.jsonl"
  record 60 "$f" "$(codex_call 'cat /h/.agents/skills/daily/SKILL.md')"
  printf '\000\000\000\n' >> "$f"
  age 1 "$f"
  scan codex
  is daily "user - 1 $(day 1) used" codex
}

@test "codex: a linked record file or folder holds back not-used" {
  tool_table codex
  skill "$HOME/.agents/skills/never"
  local r="$HOME/.codex/sessions" out="$BATS_TEST_TMPDIR/outside"
  record 60 "$r/rollout-1.jsonl" "$(codex_call ls)"
  record 1 "$out/rollout-9.jsonl" "$(codex_call ls)"
  ln -s "$out/rollout-9.jsonl" "$r/rollout-9.jsonl"
  scan codex
  is never 'user - - - unknown' codex
  has_note 'records of codex cannot be read'
  mv "$r/rollout-9.jsonl" "$BATS_TEST_TMPDIR/spent"
  ln -s "$out" "$r/2027"
  scan codex
  is never 'user - - - unknown' codex
  # the records folder itself may be a link
  mv "$r/2027" "$BATS_TEST_TMPDIR/spent2"
  mv "$r" "$out/all"
  ln -s "$out/all" "$r"
  scan codex
  is never 'user - 0 - not-used' codex
}

@test "a folder with two names counts both; no use of either is unknown" {
  local s="$HOME/.claude/skills"
  skill "$s/newname"; ln -s newname "$s/oldname"
  skill "$s/my-folder" 90 '---\nname: "real-name"\n---\n'
  skill "$s/lost" 90 '---\nname: other\n---\n'
  counter oldname 1 12 real-name 2 3 my-folder 40 2
  scan
  is newname "user 5 12 $(day 1) used"
  is my-folder "user - 5 $(day 2) used"
  is lost 'user - - - unknown'
  [ -z "$(of oldname)$(of real-name)$(of other)" ]
  [ -z "$(kind twice)" ]
}

@test "claude: synced skills are anthropic-skills, unknown without a record" {
  local s="$HOME/.claude/skills/synced/acct"
  skill "$s/pdf"; skill "$s/docx"
  counter anthropic-skills:pdf 40 6 docx 1 9
  scan
  is anthropic-skills:pdf "user 5 6 $(day 40) not-used"
  is anthropic-skills:docx 'user 5 - - unknown'
}

@test "a shared skills folder that cannot be read is noted once, not once per tool" {
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  jq -c --argjson r "$TABLE" '.roles = {codex: $r, antigravity: $r}' <<< "$CODE" > "$PROJ/.claude/memokit.json"
  mkdir -p "$HOME/.agents/skills"
  chmod 000 "$HOME/.agents/skills"
  scan codex
  chmod 700 "$HOME/.agents/skills"
  # both tools are scanned
  [ -s "$BATS_TEST_TMPDIR/fake/agy.log" ] && [ -s "$BATS_TEST_TMPDIR/fake/codex.log" ]
  [ "$(kind note | grep -cF "$HOME/.agents/skills cannot be read")" -eq 1 ] || { kind note; return 1; }
}

@test "claude: what cannot be listed gives a note" {
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  skill "$HOME/.claude/skills/shut"
  skill "$HOME/.claude/skills/dumb"
  mkdir -p "$PROJ/.claude/skills"
  fake claude ''
  chmod 000 "$HOME/.claude/skills/shut" "$HOME/.claude/skills/dumb/SKILL.md" "$PROJ/.claude/skills"
  scan
  chmod 700 "$HOME/.claude/skills/shut" "$PROJ/.claude/skills"
  chmod 600 "$HOME/.claude/skills/dumb/SKILL.md"
  has_note "$HOME/.claude/skills/shut cannot be read"
  has_note "$HOME/.claude/skills/dumb/SKILL.md cannot be read"
  has_note "$PROJ/.claude/skills cannot be read"
  has_note 'claude plugin list gave no readable list'
  fake claude "$(jq -cn --arg p "$HOME/gone" '[{id:"a@m",enabled:true,scope:"user"},
    {id:"b@m",enabled:true,scope:"user",installPath:$p}]')"
  scan
  has_note 'The plugin a@m has no folder that can be read'
  has_note 'The plugin b@m has no folder that can be read'
}

@test "codex: a skill text that is not the user's own start is no use" {
  tool_table codex
  local s="$HOME/.agents/skills" t='<skill><name>x</name>'
  skill "$s/x"
  record 60 "$HOME/.codex/sessions/rollout-1.jsonl" "$(codex_call ls)" \
    "$(codex_msg developer "$t")" "$(codex_msg user "what is $t")"
  scan codex
  is x 'user - 0 - not-used' codex
}

@test "antigravity and copilot: another call or event is no use" {
  tool_table antigravity
  skill "$HOME/.gemini/config/skills/x"; skill "$HOME/.copilot/skills/x"
  record 60 "$HOME/.gemini/antigravity-cli/brain/c/.system_generated/logs/transcript_full.jsonl" \
    '{"tool_calls":[{"name":"write_file","args":{"Path":"/h/.gemini/config/skills/x/SKILL.md"}}]}'
  scan antigravity
  is x 'user 5 0 - not-used' antigravity
  tool_table copilot
  record 60 "$HOME/.copilot/session-state/s/events.jsonl" '{"type":"session.start","data":{"name":"x"}}'
  scan copilot
  is x 'user 5 0 - not-used' copilot
}

@test "every skills folder of the table is listed" {
  local t d
  for t in claude codex antigravity copilot cursor; do
    tool_table "$t"
    local dirs=()
    case "$t" in
      claude) dirs=("$PROJ/.claude" "$HOME/.claude") ;;
      codex) dirs=("$PROJ/.agents" "$HOME/.agents") ;;
      antigravity) dirs=("$PROJ/.agents" "$PROJ/.agent" "$HOME/.gemini/config" "$HOME/.agents"
        "$HOME/.gemini" "$HOME/.gemini/antigravity-cli") ;;
      copilot) dirs=("$PROJ/.github" "$PROJ/.claude" "$PROJ/.agents" "$HOME/.copilot" "$HOME/.agents") ;;
      cursor) dirs=("$PROJ/.grok" "$PROJ/.agents" "$PROJ/.cursor" "$PROJ/.claude" "$HOME/.grok"
        "$HOME/.agents" "$HOME/.cursor") ;;
    esac
    local i=0
    for d in "${dirs[@]}"; do i=$((i + 1)); skill "$d/skills/$t-$i"; done
    scan "$t"
    for ((i = 1; i <= ${#dirs[@]}; i++)); do
      [ -n "$(of "$t-$i" "$t")" ] || { echo "$t: ${dirs[i-1]} is not listed"; kind skill; return 1; }
    done
  done
}

@test "copilot: COPILOT_HOME moves the skills and the records" {
  tool_table copilot
  export COPILOT_HOME="$HOME/ch"
  skill "$COPILOT_HOME/skills/mine"; skill "$HOME/.copilot/skills/other"
  record 1 "$COPILOT_HOME/session-state/s/events.jsonl" '{"type":"skill.invoked","data":{"name":"mine"}}'
  scan copilot
  is mine "user 5 1 $(day 1) used" copilot
  [ -z "$(of other)" ]
}

@test "a git top at the home folder: its skills are the user's" {
  git -C "$HOME" init -q
  PROJ="$HOME/work"
  mkdir -p "$PROJ/.claude"
  printf '%s\n' "$CODE" > "$PROJ/.claude/memokit.json"
  skill "$HOME/.claude/skills/mine"
  scan
  [ "$(kind skill | awk -F'\t' '{ print $2 " " $4 }')" = 'user mine' ] || { kind skill; false; }
}

@test "plugin list: a command that hangs is ended, with its group, and noted" {
  export MEMOKIT_UPKEEP_LIMIT=1
  local body
  for body in 'sleep 20' 'sleep 20 & echo $! >> "$0.pids"; wait' \
    'printf "[{\\"id\\":\\"a@m\\",\\"enabled\\":true}]"; sleep 20'; do
    : > "$BATS_TEST_TMPDIR/pids"
    slow claude "$body"
    SECONDS=0
    scan
    [ "$SECONDS" -lt 10 ] || { echo "$body: $SECONDS s"; return 1; }
    has_note 'claude plugin list gave no readable list'
    [[ "$output" != *a@m* && "$output" != *Killed* && "$output" != *Terminated* ]] || { echo "$output"; false; }
    gone "$BATS_TEST_TMPDIR/pids"
  done
  gone "$BATS_TEST_TMPDIR/fake/claude.pids"
  tool_table codex
  : > "$BATS_TEST_TMPDIR/pids"
  slow codex 'printf "{\\"installed\\":["; sleep 20'
  SECONDS=0
  scan codex
  [ "$SECONDS" -lt 10 ]
  has_note 'codex plugin list gave no readable list'
  gone "$BATS_TEST_TMPDIR/pids"
}

@test "plugin list: a command that ends early costs no waiting, also with a child left" {
  export MEMOKIT_UPKEEP_LIMIT=15
  tool_table codex
  : > "$BATS_TEST_TMPDIR/pids"
  slow codex 'sleep 20 & echo $! >> "'"$BATS_TEST_TMPDIR/pids"'"; echo "{\"installed\":[{\"enabled\":true}]}"'
  SECONDS=0
  scan codex
  [ "$SECONDS" -lt 10 ] || { echo "$SECONDS s"; return 1; }
  has_note '1 enabled codex plugin(s)'
  gone "$BATS_TEST_TMPDIR/pids"
}

@test "a file name with a line break runs nothing and holds back not-used" {
  tool_table codex
  skill "$HOME/.agents/skills/never"
  local r="$HOME/.codex/sessions"
  record 60 "$r/rollout-1.jsonl" "$(codex_call ls)"
  export MARK="$BATS_TEST_TMPDIR/ran"
  : > "$r/rollout-"$'\n''a[$(>$MARK)] x.jsonl.zst'
  scan codex
  [ ! -e "$MARK" ] || { echo "the name was run"; false; }
  is never 'user - - - unknown' codex
}

# linked TOOL ROOT PATH -- with ROOT/PATH moved away and linked back, TOOL's
# unused skill is unknown.
linked() {
  local away="$BATS_TEST_TMPDIR/away"
  mv "$2/$3" "$away"
  ln -s "$away" "$2/$3"
  scan "$1"
  is never 'user 5 - - unknown' "$1" || { echo "link at $3"; return 1; }
  unlink "$2/$3"
  mv "$away" "$2/$3"
}

@test "copilot and antigravity: only a link where a record can be holds back not-used" {
  local out="$BATS_TEST_TMPDIR/outside" t r rec
  mkdir -p "$out"
  for t in copilot antigravity; do
    tool_table "$t"
    skill "$HOME/.agents/skills/never"
    if [ "$t" = copilot ]; then
      r="$HOME/.copilot/session-state" rec=s/events.jsonl
      record 60 "$r/$rec" '{"type":"session.start","data":{}}'
    else
      r="$HOME/.gemini/antigravity-cli/brain" rec=s/.system_generated/logs/transcript_full.jsonl
      record 60 "$r/$rec" '{"tool_calls":[{"name":"x"}]}'
    fi
    # a second session stays readable, so only the link can hold back not-used
    record 60 "$r/s2${rec#s}" "$(cat "$r/$rec")"
    mkdir -p "$r/s/files/node_modules/.bin"
    ln -s "$out" "$r/s/files/node_modules/.bin/dir"
    ln -s nowhere "$r/s/files/node_modules/.bin/dangling"
    ln -s "$out" "$r/s/files/events.jsonl"
    scan "$t"
    is never 'user 5 0 - not-used' "$t"
    linked "$t" "$r" s
    linked "$t" "$r" "$rec"
    if [ "$t" = antigravity ]; then
      linked "$t" "$r" s/.system_generated
      linked "$t" "$r" s/.system_generated/logs
    fi
    ln -s nowhere "$r/gone"
    scan "$t"
    is never 'user 5 - - unknown' "$t"
  done
}

@test "plugin list: a whole list from a command that is then ended is not read" {
  export MEMOKIT_UPKEEP_LIMIT=1
  skill "$HOME/plug/skills/one"
  : > "$BATS_TEST_TMPDIR/pids"
  slow claude 'echo '"'"'[{"id":"a@m","enabled":true,"scope":"user","installPath":"'"$HOME/plug"'"}]'"'"'; sleep 20'
  scan
  has_note 'claude plugin list gave no readable list'
  [ -z "$(kind skill)" ] || { kind skill; false; }
  gone "$BATS_TEST_TMPDIR/pids"
  tool_table codex
  : > "$BATS_TEST_TMPDIR/pids"
  slow codex 'echo '"'"'{"installed":[{"enabled":true}]}'"'"'; sleep 20'
  scan codex
  has_note 'codex plugin list gave no readable list'
  [[ "$output" != *'enabled codex plugin'* ]] || { echo "$output"; false; }
  gone "$BATS_TEST_TMPDIR/pids"
}

@test "a records folder that cannot be entered is noted and unknown" {
  [ "$(id -u)" -ne 0 ] || skip 'root enters every folder'
  tool_table codex
  skill "$HOME/.agents/skills/never"
  record 60 "$HOME/.codex/sessions/rollout-1.jsonl" "$(codex_call ls)"
  chmod 600 "$HOME/.codex/sessions"
  scan codex
  chmod 700 "$HOME/.codex/sessions"
  is never 'user - - - unknown' codex
  has_note 'records of codex cannot be read'
}

# nowrite COMMAND... -- macOS: no file can be written, so no heredoc either.
nowrite() { sandbox-exec -p '(version 1)(allow default)(deny file-write*)(allow file-write* (literal "/dev/null"))' "$@"; }

@test "a scan that may write nowhere gives the same lines" {
  nowrite true 2>/dev/null || skip 'no sandbox-exec here'
  local s="$HOME/.claude/skills"
  skill "$s/my-folder" 90 '---\nname: real-name\n---\n'
  skill "$HOME/plug/skills/one"
  fake claude "$(jq -cn --arg p "$HOME/plug" '[{id:"a@m",enabled:true,scope:"user",installPath:$p}]')"
  counter real-name 1 9 a:one 1 4
  scan
  local want="$output"
  is my-folder "user - 9 $(day 1) used"
  is a:one "user 5 4 $(day 1) used"
  run nowrite "$MK_BASH" "$UPKEEP" scan --tool claude --dir "$PROJ"
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ] || { diff <(echo "$want") <(echo "$output"); return 1; }
}

@test "a scan that may write nowhere reads the session records and notes the same" {
  nowrite true 2>/dev/null || skip 'no sandbox-exec here'
  tool_table codex
  skill "$HOME/.agents/skills/daily"; skill "$HOME/.agents/skills/never"
  local r="$HOME/.codex/sessions"
  record 1 "$r/rollout-a 1.jsonl" "$(codex_call 'cat /h/.agents/skills/daily/SKILL.md')"
  record 80 "$r/rollout-2.jsonl.zst" x
  scan codex
  local want="$output"
  is daily "user - 1 $(day 1) used" codex
  has_note '1 Codex session files are compressed'
  run nowrite "$MK_BASH" "$UPKEEP" scan --tool codex --dir "$PROJ"
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ] || { diff <(echo "$want") <(echo "$output"); return 1; }
}

@test "claude: a counter name with a line break gives no output text" {
  skill "$HOME/.claude/skills/never"
  counter $'SEC\nN\tSECRET note' 1 1 other 40 2
  scan
  is never 'user 5 0 - not-used'
  [[ "$output" != *SECRET* ]] || { echo "$output"; false; }
}

@test "copilot: a recorded name with a line break adds no use to another skill" {
  tool_table copilot
  skill "$HOME/.copilot/skills/good"
  local forged
  forged="$(jq -cn '{type:"skill.invoked",data:{name:"zz\nU\ts/events.jsonl\tgood"}}')"
  record 60 "$HOME/.copilot/session-state/s/events.jsonl" "$forged" "$forged"
  scan copilot
  is good 'user 5 0 - not-used' copilot
}

@test "copilot: only <session>/events.jsonl is a record" {
  tool_table copilot
  skill "$HOME/.copilot/skills/never"
  local r="$HOME/.copilot/session-state" line='{"type":"session.start","data":{}}'
  record 3 "$r/s/events.jsonl" "$line"
  record 60 "$r/s/files/proj/events.jsonl" "$line"
  scan copilot
  is never 'user 5 0 - short' copilot
}

@test "copilot: a locked events.jsonl below a session is no record" {
  [ "$(id -u)" -ne 0 ] || skip 'root reads everything'
  tool_table copilot
  skill "$HOME/.copilot/skills/never"
  local r="$HOME/.copilot/session-state" line='{"type":"session.start","data":{}}'
  record 60 "$r/s/events.jsonl" "$line"
  record 60 "$r/s/files/proj/events.jsonl" "$line"
  chmod 000 "$r/s/files/proj/events.jsonl"
  scan copilot
  chmod 600 "$r/s/files/proj/events.jsonl"
  is never 'user 5 0 - not-used' copilot
}

@test "a file name that continues like a record holds back not-used" {
  tool_table codex
  skill "$HOME/.agents/skills/never"
  local r="$HOME/.codex/sessions"
  record 60 "$r/rollout-1.jsonl" "$(codex_call ls)"
  : > "$r/rollout-1.jsonl"$'\n''zz.jsonl'
  # as old as the record: the folder's order decides which of the two times counts
  age 60 "$r/rollout-1.jsonl"$'\n''zz.jsonl'
  scan codex
  is never 'user - - - unknown' codex
  has_note 'records of codex cannot be read'
}

@test "a file name that continues like a time with a leading zero loses no note" {
  tool_table codex
  skill "$HOME/.agents/skills/never"
  local r="$HOME/.codex/sessions"
  record 60 "$r/rollout-1.jsonl" "$(codex_call ls)"
  : > "$r/rollout-"$'\n''08 x.jsonl.zst'
  scan codex
  is never 'user - - - unknown' codex
  has_note '1 Codex session files are compressed'
  has_note 'records of codex cannot be read'
}

@test "skills: nothing is written" {
  tool_table codex
  skill "$HOME/.agents/skills/a"
  record 5 "$HOME/.codex/sessions/rollout-1.jsonl" "$(codex_msg user hi)"
  counter a 1 1
  local before
  before="$(find "$PROJ" "$HOME" -exec ls -ld {} + | LC_ALL=C sort)"
  scan codex
  [ "$(find "$PROJ" "$HOME" -exec ls -ld {} + | LC_ALL=C sort)" = "$before" ]
}
