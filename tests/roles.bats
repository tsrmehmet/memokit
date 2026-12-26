#!/usr/bin/env bats
load helpers

CODE='"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"en"'
CONTENT='"version":1,"kind":"content","project":{"name":"Demo","tag":"DMO"}'
T=$'\t'

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  ROLES="$MK_REPO/core/bin/memokit-roles.sh"
  TABLE="$BATS_TEST_TMPDIR/table.json"
  export ERR="$BATS_TEST_TMPDIR/err"
}

# roles ARGS... -- stdout in $output, stderr in the file $ERR.
roles() { run "$MK_BASH" -c '"$0" "$@" 2>"$ERR"' "$MK_BASH" "$ROLES" "$@"; }
code() { mk_project "{$CODE${1:+,$1}}"; CFG="$PROJ/.claude/memokit.json"; }
content() { mk_content_project "{$CONTENT${1:+,$1}}"; CFG="$PROJ/.memokit/config.json"; }
list() { roles list --dir "$PROJ" --tool "${1:-claude}"; }
setr() { printf '%s' "$1" > "$TABLE"; roles set --dir "$PROJ" --tool "${2:-claude}" "$TABLE"; }
# row ROLE TOOL MODEL EFFORT WEB FALLBACK FOR
row() { local IFS="$T"; printf '%s' "$*"; }
# DEF_A, DEF_C, DEF_R: the sonnet/sonnet/opus table as list prints it.
FULL='"analyst":{"model":"sonnet"},"coder":{"model":"sonnet"},"reviewer":{"model":"opus"}'
DEF_A="analyst${T}claude${T}sonnet${T}-${T}0${T}1${T}-"
DEF_C="coder${T}claude${T}sonnet${T}-${T}0${T}1${T}-"
DEF_R="reviewer${T}claude${T}opus${T}-${T}0${T}1${T}-"
ALL_MISSING='missing: analyst, coder, reviewer'
err_is() { [ "$(cat "$ERR")" = "$1" ] || { echo "stderr:"; cat "$ERR"; return 1; }; }
last_err() { [ "$(tail -n1 "$ERR")" = "$1" ] || { echo "stderr:"; cat "$ERR"; return 1; }; }
is_output() { [ "$output" = "$1" ] || { printf 'got:\n%s\nstderr:\n%s\n' "$output" "$(cat "$ERR")"; return 1; }; }
is_status() { [ "$status" -eq "$1" ] || { echo "status $status, wanted $1: $output $(cat "$ERR")"; return 1; }; }
no_err() { [ ! -s "$ERR" ] || { cat "$ERR"; return 1; }; }
has_err() { grep -qF -- "$1" "$ERR" || { echo "no '$1' in stderr:"; cat "$ERR"; return 1; }; }
unchanged() { cmp "$CFG" "$BATS_TEST_TMPDIR/before"; }
keep() { cp "$CFG" "$BATS_TEST_TMPDIR/before"; }

@test "copilot without a table: exit 1, no rows, all three missing" {
  code
  list copilot
  is_status 1; is_output ''; err_is "$ALL_MISSING"
  list cursor
  is_status 1; is_output ''; err_is "$ALL_MISSING"
}

@test "claude without a table: exit 1, no rows, all three missing" {
  local v
  for v in '' '"roles":{}' '"roles":{"copilot":{}}'; do
    code "$v"
    list
    is_status 1 || { echo "config: $v"; false; }
    is_output ''; err_is "$ALL_MISSING"
  done
}

@test "flat table is Claude Code's" {
  local tool
  code "\"roles\":{$FULL}"
  list
  is_status 0; no_err
  is_output "$DEF_A"$'\n'"$DEF_C"$'\n'"$DEF_R"
  for tool in codex antigravity copilot cursor; do
    list "$tool"
    is_status 1; is_output ''; err_is "$ALL_MISSING"
  done
}

@test "claude wins over flat entries and warns once" {
  local tool
  code "\"roles\":{\"claude\":{$FULL},\"coder\":{\"model\":\"haiku\"},\"reviewer\":{\"model\":\"haiku\"}}"
  list
  is_status 0
  is_output "$DEF_A"$'\n'"$DEF_C"$'\n'"$DEF_R"
  [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 1 ]
  has_err 'roles.claude wins'
  for tool in codex antigravity; do
    list "$tool"
    is_status 1; is_output ''; err_is "$ALL_MISSING"
  done
}

# "remove them" only when nothing is lost by it: roles.claude has all three roles.
@test "flat entries beside an incomplete roles.claude: only that roles.claude wins" {
  local v flat='"coder":{"model":"haiku"}' line='memokit: roles.claude wins over the flat entries'
  code "\"roles\":{\"claude\":{$FULL},$flat}"
  list
  has_err "$line: remove them"
  for v in '{"coder":{"model":"sonnet"}}' '{}' '"x"' '5' \
           '{"analyst":{"model":"sonnet"},"coder":{"model":"sonnet"},"reviewer":{}}' \
           '{"analyst":{"model":"sonnet"},"coder":{"model":"sonnet"},"reviewer":{"model":"a b"}}'; do
    code "\"roles\":{\"claude\":$v,$flat}"
    list
    grep -qx -- "$line" "$ERR" || { echo "claude=$v"; cat "$ERR"; false; }
    if grep -qF 'remove them' "$ERR"; then echo "claude=$v"; cat "$ERR"; false; fi
  done
}

@test "a table name is no unknown role, another key is" {
  code "\"roles\":{$FULL,\"copilot\":{},\"cursor\":{}}"
  list
  is_status 0; no_err
  code "\"roles\":{\"claude\":{$FULL},\"copilot\":{},\"planner\":{}}"
  list
  is_status 0; err_is 'memokit: role planner: unknown role'
}

@test "only reviewer set to codex: one row, two missing; stand-in by role" {
  code '"roles":{"reviewer":{"tool":"codex","model":"gpt-x","effort":"high","for":"second\\eye","web":true,"fallback":false}}'
  list
  is_status 1; err_is 'missing: analyst, coder'
  is_output "$(row reviewer codex gpt-x high 1 0 'second\eye')"
  local v
  for v in '' ',"fallback":true'; do
    code "\"roles\":{\"analyst\":{\"tool\":\"codex\",\"model\":\"m\"$v},\"reviewer\":{\"tool\":\"antigravity\",\"model\":\"g\"$v},\"coder\":{\"model\":\"sonnet\"$v}}"
    list
    is_status 0; no_err
    is_output "$(row analyst codex m - 0 sonnet -)"$'\n'"$DEF_C"$'\n'"$(row reviewer antigravity g - 0 opus -)"
  done
}

@test "one role missing: two rows, exit 1, one name on stderr" {
  code '"roles":{"analyst":{"effort":"low"},"coder":{"model":"session"},"reviewer":{"model":"opus"}}'
  list
  is_status 1; err_is 'missing: analyst'
  is_output "$(row coder claude session - 0 1 -)"$'\n'"$DEF_R"
}

@test "coder with another tool is bad; tool equal to the table's name is the session's own" {
  code '"roles":{"coder":{"tool":"codex","model":"gpt-x"}}'
  list
  is_status 1; has_err 'role coder: the coder always runs on claude'; last_err "$ALL_MISSING"
  is_output ''
  keep
  setr '{"coder":{"tool":"codex","model":"gpt-x"}}'
  is_status 4; has_err 'coder'; unchanged
  code '"roles":{"copilot":{"coder":{"tool":"claude","model":"gpt-x"},"analyst":{"tool":"copilot","model":"a"},"reviewer":{"tool":"cursor","model":"b"}}}'
  list copilot
  is_status 1
  has_err 'role coder: the coder always runs on copilot'
  has_err 'role reviewer: tool must be claude, codex, antigravity or copilot'
  is_output "$(row analyst copilot a - 0 1 -)"
  code '"roles":{"claude":{"coder":{"tool":"claude","model":"sonnet"},"analyst":{"tool":"copilot","model":"a"}}}'
  list
  is_status 1; has_err 'role analyst: tool must be claude, codex or antigravity'
  is_output "$DEF_C"
}

@test "code: analyst or reviewer on another tool needs a real model name" {
  local v
  for v in '{"tool":"codex"}' '{"tool":"antigravity","model":"session"}'; do
    code "\"roles\":{\"reviewer\":$v}"
    list
    is_status 1; has_err 'reviewer'
    is_output ''
    keep
    setr "{\"analyst\":$v}"
    is_status 4; has_err 'analyst'; unchanged
  done
}

@test "fallback as a model name is listed; true, or none, outside claude is bad" {
  local v ext='"tool":"claude","model":"opus"'
  code "\"roles\":{\"reviewer\":{\"tool\":\"codex\",\"model\":\"gpt-x\",\"fallback\":\"haiku\"}}"
  list
  is_output "$(row reviewer codex gpt-x - 0 haiku -)"
  code "\"roles\":{\"copilot\":{\"reviewer\":{$ext,\"fallback\":\"acme/gpt-x\"},\"analyst\":{$ext,\"fallback\":false},\"coder\":{\"model\":\"acme/m1\"}}}"
  list copilot
  is_status 0; no_err
  is_output "$(row analyst claude opus - 0 0 -)"$'\n'"$(row coder copilot acme/m1 - 0 1 -)"$'\n'"$(row reviewer claude opus - 0 acme/gpt-x -)"
  for v in '' ',"fallback":true'; do
    code "\"roles\":{\"copilot\":{\"reviewer\":{$ext$v}}}"
    list copilot
    is_status 1; has_err 'role reviewer: another tool needs a stand-in'; is_output ''
    keep
    setr "{$FULL,\"reviewer\":{\"tool\":\"codex\",\"model\":\"m\"$v}}"
    is_status 4; has_err 'role reviewer: another tool needs a stand-in'; unchanged
    setr "{$FULL,\"reviewer\":{$ext$v}}" copilot
    is_status 4; has_err 'stand-in'; unchanged
  done
}

@test "a slash is allowed once, in model and fallback, only for copilot and cursor" {
  local v
  for v in '{"model":"a/b/c"}' '{"model":"/a"}' '{"model":"a/"}' '{"model":"a","effort":"a/b"}' '{"model":"a","fallback":"a/b/c"}'; do
    code "\"roles\":{\"cursor\":{\"reviewer\":$v}}"
    list cursor
    is_status 1 || { echo "entry: $v"; false; }
    has_err 'role reviewer'; is_output ''
  done
  code '"roles":{"reviewer":{"model":"a/b"}}'
  list
  is_status 1; has_err 'role reviewer: model is not a model name'; is_output ''
  code '"roles":{"reviewer":{"tool":"codex","model":"m","fallback":"a/b"}}'
  list
  is_status 1; has_err 'role reviewer: fallback'; is_output ''
}

@test "damaged roles: exit 1, no rows, a reason and the missing line" {
  local v
  for v in '"x"' '5' '[]' 'null' '{"coder":5}' '{"planner":{}}' '{"claude":[]}'; do
    code "\"roles\":$v"
    list
    is_status 1 || { echo "roles: $v"; false; }
    has_err 'memokit: '; last_err "$ALL_MISSING"
    is_output ''
  done
}

@test "set needs all three roles with a model in a code project" {
  local v
  code
  keep
  for v in '{}' '{"analyst":{"model":"a"},"coder":{"model":"b"}}' \
    '{"analyst":{"model":"a"},"coder":{"model":"b"},"reviewer":{"effort":"high"}}'; do
    setr "$v"
    is_status 4 || { echo "table: $v"; false; }
    has_err 'missing: '; has_err 'reviewer'; unchanged
  done
  setr "{$FULL,\"copilot\":{}}"
  is_status 4; has_err 'role copilot: unknown role'; unchanged
  setr '{"analyst":{"model":"session"},"coder":{"model":"session"},"reviewer":{"model":"session"}}' copilot
  is_status 0; no_err
}

@test "set copilot keeps flat entries and other tables byte for byte" {
  code "\"mystery\":{\"z\":1,\"a\":2},\"roles\":{\"reviewer\":{\"model\":\"opus\",\"for\":\"x\"},\"cursor\":{\"b\":1,\"a\":2},\"coder\":{\"model\":\"sonnet\"}},\"guardedDirs\":[\"src\"]"
  keep
  setr "{$FULL}" copilot
  is_status 0; no_err
  [ "$(jq -c 'del(.roles.copilot)' "$CFG")" = "$(jq -c . "$BATS_TEST_TMPDIR/before")" ]
  [ "$(jq -c '.roles.copilot' "$CFG")" = "{$FULL}" ]
  keep
  setr "{$FULL}" cursor
  is_status 0
  [ "$(jq -c 'del(.roles.cursor)' "$CFG")" = "$(jq -c 'del(.roles.cursor)' "$BATS_TEST_TMPDIR/before")" ]
  [ "$(jq -c '.roles | keys_unsorted' "$CFG")" = '["reviewer","cursor","coder","copilot"]' ]
}

@test "set claude writes roles.claude and removes the flat entries" {
  code '"roles":{"reviewer":{"model":"haiku"},"copilot":{"b":1,"a":2},"analyst":{},"planner":{},"coder":{}},"guardedDirs":["src"]'
  keep
  setr "{$FULL}" claude
  is_status 0; no_err
  [ "$(jq -c '.roles' "$CFG")" = "{\"copilot\":{\"b\":1,\"a\":2},\"planner\":{},\"claude\":{$FULL}}" ]
  [ "$(jq -c 'del(.roles)' "$CFG")" = "$(jq -c 'del(.roles)' "$BATS_TEST_TMPDIR/before")" ]
}

@test "codex and antigravity have their own table in a code project" {
  local tool
  code "\"roles\":{$FULL}"
  for tool in codex antigravity; do
    list "$tool"
    is_status 1; is_output ''; err_is "$ALL_MISSING"
  done
  code "\"roles\":{\"codex\":{$FULL}}"
  list codex
  is_status 0; no_err
  is_output "$(row analyst codex sonnet - 0 1 -)"$'\n'"$(row coder codex sonnet - 0 1 -)"$'\n'"$(row reviewer codex opus - 0 1 -)"
  for tool in claude antigravity; do
    list "$tool"
    is_status 1; is_output ''; err_is "$ALL_MISSING"
  done
}

@test "set for codex or antigravity leaves the flat entries and roles.claude byte-equal" {
  local tool
  for tool in codex antigravity; do
    code "\"roles\":{\"reviewer\":{\"model\":\"haiku\",\"for\":\"x\"},\"claude\":{$FULL},\"coder\":{\"b\":1,\"a\":2}},\"guardedDirs\":[\"src\"]"
    keep
    setr "{$FULL}" "$tool"
    is_status 0 || { echo "tool: $tool"; false; }
    no_err
    [ "$(jq -c "del(.roles.$tool)" "$CFG")" = "$(jq -c . "$BATS_TEST_TMPDIR/before")" ]
    [ "$(jq -c ".roles.$tool" "$CFG")" = "{$FULL}" ]
  done
}

@test "list for claude says nothing about roles.codex and roles.antigravity beside a flat table or roles.claude" {
  code "\"roles\":{$FULL,\"codex\":{},\"antigravity\":{}}"
  list
  is_status 0; no_err
  is_output "$DEF_A"$'\n'"$DEF_C"$'\n'"$DEF_R"
  code "\"roles\":{\"claude\":{$FULL},\"codex\":{},\"antigravity\":{}}"
  list
  is_status 0; no_err
  is_output "$DEF_A"$'\n'"$DEF_C"$'\n'"$DEF_R"
  code '"roles":{"codex":{},"antigravity":{}}'
  list
  is_status 1; is_output ''; err_is "$ALL_MISSING"
}

@test "the coder of a codex or antigravity table always runs on that tool" {
  local tool
  for tool in codex antigravity; do
    code "\"roles\":{\"$tool\":{\"coder\":{\"tool\":\"claude\",\"model\":\"m\"}}}"
    list "$tool"
    is_status 1; has_err "role coder: the coder always runs on $tool"; is_output ''
    keep
    setr '{"analyst":{"model":"a"},"coder":{"tool":"claude","model":"m"},"reviewer":{"model":"b"}}' "$tool"
    is_status 4; has_err "the coder always runs on $tool"; unchanged
  done
}

@test "an external role of a codex or antigravity table needs a named stand-in" {
  local tool v ext='"tool":"claude","model":"opus"'
  for tool in codex antigravity; do
    for v in '' ',"fallback":true'; do
      code "\"roles\":{\"$tool\":{\"reviewer\":{$ext$v}}}"
      list "$tool"
      is_status 1; has_err 'role reviewer: another tool needs a stand-in'; is_output ''
      keep
      setr "{$FULL,\"reviewer\":{$ext$v}}" "$tool"
      is_status 4; has_err 'stand-in'; unchanged
    done
    code "\"roles\":{\"$tool\":{\"analyst\":{$ext,\"fallback\":false},\"reviewer\":{$ext,\"fallback\":\"own-model\"}}}"
    list "$tool"
    is_output "$(row analyst claude opus - 0 0 -)"$'\n'"$(row reviewer claude opus - 0 own-model -)"
  done
}

@test "an antigravity display name is a model, only for antigravity's own rows" {
  local v long name='Gemini Neon (Medium)'
  long="$(printf '%065d' 0)"
  code "\"roles\":{\"antigravity\":{\"analyst\":{\"model\":\"$name\"},\"coder\":{\"tool\":\"antigravity\",\"model\":\"Gemini Hydrogen\"},\"reviewer\":{\"tool\":\"codex\",\"model\":\"gpt-x\",\"fallback\":\"$name\"}}}"
  list antigravity
  is_status 0; no_err
  is_output "$(row analyst antigravity "$name" - 0 1 -)"$'\n'"$(row coder antigravity 'Gemini Hydrogen' - 0 1 -)"$'\n'"$(row reviewer codex gpt-x - 0 "$name" -)"
  code
  setr "{$FULL,\"analyst\":{\"model\":\"$name\"}}" antigravity
  is_status 0; no_err
  content
  setr "{\"writer\":{\"model\":\"$name\"},\"b\":{\"model\":\"Gemini 3.1 Pro (High)\"}}" antigravity
  is_status 0; no_err
  list antigravity
  is_output "$(row writer antigravity "$name" - 0 1 -)"$'\n'"$(row b antigravity 'Gemini 3.1 Pro (High)' - 0 1 -)"
  keep
  for v in 'Gemini  Neon' ' Gemini' 'Gemini ' 'Gemini\tNeon' 'Gemini Neon(Medium)' 'Gemini (Medium) Neon' 'Gemini (A B)' "A $long"; do
    setr "{\"w\":{\"model\":\"$v\"}}" antigravity
    is_status 4 || { echo "model: $v"; false; }
    unchanged
  done
  setr "{\"w\":{\"model\":\"A ${long:2}\"}}" antigravity
  is_status 4; unchanged
  for v in codex claude; do
    setr "{\"w\":{\"model\":\"$name\"}}" "$v"
    is_status 4 || { echo "tool: $v"; false; }
    has_err 'model is not a model name'; unchanged
  done
  code
  for v in codex claude; do
    setr "{$FULL,\"analyst\":{\"model\":\"$name\"}}" "$v"
    is_status 4 || { echo "tool: $v"; false; }
  done
  # an external role with tool antigravity keeps the CLI id form
  setr "{$FULL,\"reviewer\":{\"tool\":\"antigravity\",\"model\":\"$name\",\"fallback\":\"opus\"}}" claude
  is_status 4; has_err 'role reviewer: model is not a model name'
  content
  setr "{\"w\":{\"tool\":\"codex\",\"model\":\"$name\"}}" antigravity
  is_status 4; has_err 'role w: model is not a model name'
}

@test "an antigravity display name of 64 characters is accepted" {
  local name
  name="A $(printf '%062d' 0)"
  content
  setr "{\"w\":{\"model\":\"$name\"}}" antigravity
  is_status 0; no_err
  keep
  setr "{\"w\":{\"model\":\"${name}0\"}}" antigravity
  is_status 4; unchanged
}

@test "content: an antigravity table with today's values keeps working" {
  content '"roles":{"antigravity":{"a":{"model":"inherit","effort":"high"},"b":{"model":"flash"},"c":{"model":"pro","effort":"low"},"d":{"tool":"antigravity","model":"gemini-4-neon-medium","effort":"medium"}}}'
  list antigravity
  is_status 0; no_err
  is_output "$(row a antigravity inherit high 0 1 -)"$'\n'"$(row b antigravity flash - 0 1 -)"$'\n'"$(row c antigravity pro low 0 1 -)"$'\n'"$(row d antigravity gemini-4-neon-medium medium 0 1 -)"
}

@test "an antigravity row of its own tool with a display name takes no effort" {
  local v='{"model":"Gemini Neon (Medium)","effort":"high"}' why='role w: the level is part of the model name'
  content
  keep
  setr "{\"w\":$v}" antigravity
  is_status 4; has_err "$why"; unchanged
  code "\"roles\":{\"antigravity\":{\"reviewer\":$v}}"
  list antigravity
  is_status 1; has_err 'role reviewer: the level is part of the model name'; is_output ''
}

@test "provider/model stays a name of copilot and cursor only" {
  local tool
  code
  keep
  for tool in claude codex antigravity; do
    setr '{"analyst":{"model":"a/b"},"coder":{"model":"m"},"reviewer":{"model":"m"}}' "$tool"
    is_status 4 || { echo "tool: $tool"; false; }
    has_err 'role analyst: model is not a model name'; unchanged
  done
}

@test "set replaces a roles value that is no object in a code project" {
  local tool
  for tool in claude copilot codex antigravity; do
    code '"roles":"x"'
    setr "{$FULL}" "$tool"
    is_status 0
    [ "$(jq -c .roles "$CFG")" = "{\"$tool\":{$FULL}}" ]
  done
}

@test "content project: copilot and cursor exit 3" {
  local tool
  content '"roles":{"claude":{}}'
  keep
  for tool in copilot cursor; do
    list "$tool"; is_status 3; is_output ''
    setr '{}' "$tool"; is_status 3; unchanged
    notice "$tool"; is_status 3; is_output ''
  done
}

@test "content: the claude and codex tables stay apart" {
  content '"roles":{"claude":{"writer":{"model":"opus","for":"scripts"}},"codex":{"watcher":{"tool":"antigravity","model":"gem","fallback":false}}}'
  list claude
  is_status 0; no_err
  is_output "$(row writer claude opus - 0 1 scripts)"
  list codex
  is_status 0; no_err
  is_output "$(row watcher antigravity gem - 0 0 -)"
}

@test "content: an empty table is exit 0 with no rows, a missing one exit 1" {
  content '"roles":{"claude":{}}'
  list claude
  is_status 0; no_err; is_output ''
  list codex
  is_status 1; no_err; is_output ''
  content
  list claude
  is_status 1; no_err; is_output ''
}

@test "content: a role without model is session, of the session's tool" {
  content '"roles":{"codex":{"writer":{}}}'
  list codex
  is_status 0; no_err
  is_output "$(row writer codex session - 0 1 -)"
}

@test "content: damaged tables give no rows and a reason" {
  local v
  for v in '"x"' '{"claude":[]}'; do
    content "\"roles\":$v"
    list claude
    is_status 0; has_err 'memokit: '; is_output ''
  done
}

@test "content: a bad role keeps its name and for, on the session's tool and model" {
  content '"roles":{"claude":{"a":{"model":"a b","for":"keeps"},"b":5,"c":{"tool":"codex"},"d":{"tool":"codex","model":"session"},"e":{"tool":"codex","model":"ok","web":"yes","for":"x\ty"}}}'
  list claude
  is_status 0; has_err 'role a'; has_err 'role e'
  is_output "$(row a claude session - 0 1 keeps)"$'\n'"$(row b claude session - 0 1 -)"$'\n'"$(row c claude session - 0 1 -)"$'\n'"$(row d claude session - 0 1 -)"$'\n'"$(row e claude session - 0 1 -)"
}

@test "content: bad names and a ninth role are dropped with a reason" {
  content '"roles":{"claude":{"Bad":{},"x\n":{},"\ny":{},"r1":{},"r2":{},"r3":{},"r4":{},"r5":{},"r6":{},"r7":{},"r8":{},"r9":{}}}'
  list claude
  is_status 0; has_err 'Bad'; has_err 'r9'
  [ "$(printf '%s\n' "$output" | cut -f1 | tr '\n' ' ')" = 'r1 r2 r3 r4 r5 r6 r7 r8 ' ]
  [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 4 ]
}

@test "content: a bad entry copied from the config makes set exit 4 and writes nothing" {
  content '"roles":{"claude":{"watcher":{"tool":"antigravity","fallback":false},"writer":{"model":"session"}}}'
  list
  is_status 0; has_err 'watcher'
  keep
  jq -c '.roles.claude' "$CFG" > "$TABLE"
  roles set --dir "$PROJ" --tool claude "$TABLE"
  is_status 4; has_err 'watcher'; unchanged
}

@test "set refuses a bad table and writes nothing" {
  local v long
  long="$(printf '%081d' 0)"
  content '"roles":{"claude":{"keep":{}}}'
  keep
  for v in \
    '{"a":{},"b":{},"c":{},"d":{},"e":{},"f":{},"g":{},"h":{},"i":{}}' \
    '{"Writer":{}}' '{"writer\n":{}}' '{"w":{"for":"one\ntwo"}}' '{"w":{"for":"one\ttwo"}}' "{\"w\":{\"for\":\"$long\"}}" \
    '{"w":{"model":"a b"}}' '{"w":{"model":"a;b"}}' '{"w":{"model":"a\n"}}' '{"w":{"effort":"a\n"}}' \
    '{"w":{"tool":"gemini","model":"m"}}' '{"w":{"fallback":"no"}}' '{"w":{"tool":"codex"}}' '{"w":{"tool":"codex","model":"session"}}' \
    '{"w":5}' '[]' '"x"' '{} {}' '' 'not json'; do
    setr "$v"
    is_status 4 || { echo "table: $v"; false; }
    [ -s "$ERR" ] || { echo "no reason for: $v"; false; }
    unchanged || { echo "written for: $v"; false; }
  done
}

@test "set: eight roles and an 80 character for are accepted" {
  content
  setr "{\"a\":{\"for\":\"$(printf '%080d' 0)\"},\"b\":{},\"c\":{},\"d\":{},\"e\":{},\"f\":{},\"g\":{},\"h\":{}}"
  is_status 0; no_err
  [ "$(jq '.roles.claude | length' "$CFG")" -eq 8 ]
}

@test "set keeps unknown keys, the other tool's table and the file mode" {
  content '"mystery":{"a":1},"roles":{"codex":{"old":{}}}'
  chmod 640 "$CFG"
  setr '{"writer":{"model":"opus"}}' claude
  is_status 0; no_err
  [ "$(jq -c '.mystery, .roles.codex, .roles.claude, .project.name' "$CFG" | tr '\n' ' ')" = '{"a":1} {"old":{}} {"writer":{"model":"opus"}} "Demo" ' ]
  [ -n "$(find "$CFG" -perm 640)" ]
  [ "$(ls "$PROJ/.memokit")" = config.json ]
}

@test "set replaces a damaged roles value" {
  content '"roles":"x"'
  setr '{"w":{}}' codex
  is_status 0
  [ "$(jq -c .roles "$CFG")" = '{"codex":{"w":{}}}' ]
}

@test "set refuses a linked config with 6" {
  local make
  for make in code content; do
    "$make"
    mv "$CFG" "$BATS_TEST_TMPDIR/$make-real.json"
    ln -s "$BATS_TEST_TMPDIR/$make-real.json" "$CFG"
    cp "$BATS_TEST_TMPDIR/$make-real.json" "$BATS_TEST_TMPDIR/before"
    setr '{}'
    is_status 6
    [ -L "$CFG" ]
    cmp "$BATS_TEST_TMPDIR/$make-real.json" "$BATS_TEST_TMPDIR/before"
  done
}

@test "a config that cannot be parsed is exit 4, never 1 or an empty 0" {
  local v
  for v in 'not json' '' '[]' '{} {}'; do
    code
    printf '%s' "$v" > "$CFG"
    list
    is_status 4 || { echo "config: $v"; false; }
    is_output ''
    setr '{}'
    is_status 4
    [ "$(cat "$CFG")" = "$v" ]
  done
}

@test "a failing jq is exit 4" {
  code
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/bin/jq"
  chmod +x "$BATS_TEST_TMPDIR/bin/jq"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" list
  is_status 4; is_output ''
}

@test "no memokit project is exit 3; the root is found from a subfolder" {
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  roles list --dir "$BATS_TEST_TMPDIR/plain" --tool claude
  is_status 3
  code
  mkdir -p "$PROJ/src/deep"
  roles list --dir "$PROJ/src/deep" --tool claude
  is_status 1
  roles block --dir "$PROJ"
  is_status 3
  [ ! -e "$PROJ/AGENTS.md" ]
}

@test "a config at HOME or above is not searched" {
  mkdir -p "$HOME/.claude" "$HOME/work"
  printf '{}' > "$HOME/.claude/memokit.json"
  roles list --dir "$HOME/work" --tool claude
  is_status 3
}

@test "usage errors are exit 2" {
  code
  roles; is_status 2
  roles nope; is_status 2
  roles list --dir "$PROJ"; is_status 2
  roles list --tool claude; is_status 2
  roles list --dir "$PROJ" --tool gemini; is_status 2
  roles set --dir "$PROJ" --tool claude; is_status 2
  roles set --dir "$PROJ" --tool claude "$BATS_TEST_TMPDIR/absent"; is_status 2
  roles block; is_status 2
}

# notice [TOOL] -- the line of the opening.
notice() { roles notice --dir "$PROJ" --tool "${1:-claude}"; }
EXT_REVIEWER='"reviewer":{"tool":"codex","model":"gpt-x"}'

@test "notice: one external role, English and, with language tr, Turkish" {
  code "\"roles\":{$EXT_REVIEWER}"
  notice
  is_status 0; no_err
  is_output 'memokit: in this session project content can go to another company: reviewer to OpenAI (codex).'
  content '"language":"tr","roles":{"claude":{"reviewer":{"tool":"codex","model":"gpt-x"}}}'
  notice
  is_status 0; no_err
  is_output 'memokit: bu oturumda proje içeriği başka bir şirkete gidebilir: reviewer → OpenAI (codex).'
}

@test "notice: a partial code table with an external reviewer still speaks" {
  code "\"roles\":{\"claude\":{$EXT_REVIEWER}}"
  notice
  is_status 0
  is_output 'memokit: in this session project content can go to another company: reviewer to OpenAI (codex).'
  code '"roles":{"copilot":{"reviewer":{"tool":"claude","model":"opus","fallback":false},"coder":{"model":"m"}}}'
  notice copilot
  is_status 0
  is_output 'memokit: in this session project content can go to another company: reviewer to Anthropic (claude).'
  notice
  is_status 1; is_output ''
}

@test "notice: two external roles in table order" {
  content '"roles":{"claude":{"reviewer":{"tool":"codex","model":"gpt-x"},"writer":{},"researcher":{"tool":"antigravity","model":"gem"}}}'
  notice
  is_status 0; no_err
  is_output 'memokit: in this session project content can go to another company: reviewer to OpenAI (codex), researcher to Google (antigravity).'
  content '"language":"tr","roles":{"claude":{"reviewer":{"tool":"codex","model":"gpt-x"},"researcher":{"tool":"antigravity","model":"gem"}}}'
  notice
  is_output 'memokit: bu oturumda proje içeriği başka bir şirkete gidebilir: reviewer → OpenAI (codex), researcher → Google (antigravity).'
}

@test "notice: no external role prints nothing, exit 0" {
  code '"roles":{"reviewer":{"model":"opus"}}'
  notice
  is_status 0; no_err; is_output ''
  content '"roles":{"claude":{}}'
  notice
  is_status 0; no_err; is_output ''
}

@test "notice: a role of the session's own tool is not external; claude is external from codex" {
  content '"roles":{"codex":{"writer":{"tool":"codex","model":"gpt-x"},"checker":{"tool":"claude","model":"opus"}}}'
  notice codex
  is_status 0; no_err
  is_output 'memokit: in this session project content can go to another company: checker to Anthropic (claude).'
}

@test "notice: never chosen prints nothing, exit 1" {
  code
  notice codex
  is_status 1; no_err; is_output ''
  content
  notice
  is_status 1; no_err; is_output ''
}

@test "notice: no project is 3, a broken config 4, bad usage 2" {
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  roles notice --dir "$BATS_TEST_TMPDIR/plain" --tool claude
  is_status 3; is_output ''
  code
  printf '{' > "$CFG"
  notice
  is_status 4; is_output ''
  roles notice --dir "$PROJ"; is_status 2
  roles notice --tool claude; is_status 2
  roles notice --dir "$PROJ" --tool gemini; is_status 2
  roles notice --dir "$PROJ" --tool claude extra; is_status 2
}

OPEN='<!-- memokit:orchestrator -->'
CLOSE='<!-- /memokit:orchestrator -->'
TEMPLATE_REL=core/templates/orchestrator-block.md
block() { roles block --dir "$PROJ"; }
# the_block -- what block writes between and including the markers.
the_block() { printf '%s\n' "$OPEN"; cat "$MK_REPO/$TEMPLATE_REL"; printf '%s\n' "$CLOSE"; }

@test "the block template is at most 900 bytes and holds no marker" {
  [ "$(wc -c < "$MK_REPO/$TEMPLATE_REL")" -le 900 ]
  run grep -F 'memokit:orchestrator' "$MK_REPO/$TEMPLATE_REL"
  [ "$status" -eq 1 ]
}

@test "block is added at the end, then kept; the earlier text is byte-equal" {
  content
  printf '# AGENTS\nmy rule, no newline at the end' > "$PROJ/AGENTS.md"
  block
  is_status 0; is_output created
  { printf '# AGENTS\nmy rule, no newline at the end\n\n'; the_block; } | cmp - "$PROJ/AGENTS.md"
  cp "$PROJ/AGENTS.md" "$BATS_TEST_TMPDIR/first"
  block
  is_status 0; is_output kept
  cmp "$PROJ/AGENTS.md" "$BATS_TEST_TMPDIR/first"
}

@test "an earlier block is replaced; text before and after stays byte-equal" {
  content
  printf 'before ş\r\n%s\nold text\n%s\n\nafter, no newline' "$OPEN" "$CLOSE" > "$PROJ/AGENTS.md"
  chmod 640 "$PROJ/AGENTS.md"
  block
  is_status 0; is_output updated
  { printf 'before ş\r\n'; the_block; printf '\nafter, no newline'; } | cmp - "$PROJ/AGENTS.md"
  [ -n "$(find "$PROJ/AGENTS.md" -perm 640)" ]
  block
  is_output kept
}

@test "a block on the first line is replaced" {
  content
  printf '%s\nold\n%s\ntail\n' "$OPEN" "$CLOSE" > "$PROJ/AGENTS.md"
  block
  is_output updated
  { the_block; printf 'tail\n'; } | cmp - "$PROJ/AGENTS.md"
}

@test "a missing AGENTS.md is created" {
  content
  mv "$PROJ/AGENTS.md" "$BATS_TEST_TMPDIR/gone"
  umask 022
  block
  is_status 0; is_output created
  the_block | cmp - "$PROJ/AGENTS.md"
  [ -n "$(find "$PROJ/AGENTS.md" -perm 644)" ]
}

@test "block refuses broken markers and a link with 6, nothing written" {
  local v
  content
  for v in "$OPEN" "$CLOSE" "$CLOSE"$'\n'"$OPEN" "$OPEN"$'\n'"$CLOSE"$'\n'"$OPEN"$'\n'"$CLOSE" "$OPEN"$'\n'"$OPEN"$'\n'"$CLOSE"; do
    printf 'a\n%s\nb\n' "$v" > "$PROJ/AGENTS.md"
    cp "$PROJ/AGENTS.md" "$BATS_TEST_TMPDIR/before"
    block
    is_status 6 || { echo "markers: $v"; false; }
    cmp "$PROJ/AGENTS.md" "$BATS_TEST_TMPDIR/before"
  done
  printf 'outside\n' > "$BATS_TEST_TMPDIR/outside"
  ln -sf "$BATS_TEST_TMPDIR/outside" "$PROJ/AGENTS.md"
  block
  is_status 6
  [ -L "$PROJ/AGENTS.md" ]
  [ "$(cat "$BATS_TEST_TMPDIR/outside")" = outside ]
}

# block_fails -- block exits 6 and leaves AGENTS.md and the folder as they were.
block_fails() {
  cp "$PROJ/AGENTS.md" "$BATS_TEST_TMPDIR/before"
  PATH="${FAKE_PATH:-$PATH}" roles block --dir "$PROJ"
  is_status 6 || return 1
  cmp "$PROJ/AGENTS.md" "$BATS_TEST_TMPDIR/before" || return 1
  [ -z "$(find "$PROJ" "$TMPDIR" -name '.tmp.*' -o -name 'tmp.*')" ]
}
# fake TOOL BODY -- TOOL in PATH runs BODY; $last is its last argument.
fake() {
  FAKE="$BATS_TEST_TMPDIR/fake"
  rm -rf "$FAKE"; mkdir -p "$FAKE"
  { printf '#!/bin/sh\nfor last; do :; done\n'; printf '%s\n' "$2"; } > "$FAKE/$1"
  chmod +x "$FAKE/$1"
  FAKE_PATH="$FAKE:$PATH"
}
# agents_text [BLOCK] -- forty user lines, with an earlier block on top when BLOCK is set.
agents_text() {
  local i=0
  if [ -n "${1:-}" ]; then printf '%s\nold\n%s\n' "$OPEN" "$CLOSE"; fi
  while [ "$i" -lt 40 ]; do echo "user line $i"; i=$((i + 1)); done
}

@test "block: a failing read of AGENTS.md or of the template is 6, nothing replaced" {
  content
  local real
  for real in cat head tail; do
    # without a block head and a tail with a line number are not called
    agents_text with-block > "$PROJ/AGENTS.md"
    [ "$real" != head ] || { printf 'first\n'; agents_text with-block; } > "$PROJ/AGENTS.md"
    [ "$real" != cat ] || agents_text > "$PROJ/AGENTS.md"
    fake "$real" "case \"\$last\" in */AGENTS.md) exit 1 ;; esac; exec $(command -v "$real") \"\$@\""
    block_fails || { echo "failing $real"; false; }
  done
  agents_text > "$PROJ/AGENTS.md"
  fake tail "case \"\$1\" in -c) exit 1 ;; esac; exec $(command -v tail) \"\$@\""
  block_fails || { echo 'failing tail -c'; false; }
  fake cat "case \"\$last\" in */orchestrator-block.md) exit 1 ;; esac; exec $(command -v cat) \"\$@\""
  block_fails || { echo 'failing cat of the template'; false; }
}

@test "block: a short copy that reports success is 6, nothing replaced" {
  content
  local v
  agents_text > "$PROJ/AGENTS.md"
  fake cat "case \"\$last\" in */AGENTS.md) $(command -v head) -n 3 \"\$last\"; exit 0 ;; esac; exec $(command -v cat) \"\$@\""
  block_fails || { echo 'short cat'; false; }
  agents_text with-block > "$PROJ/AGENTS.md"
  fake tail "case \"\$last\" in */AGENTS.md) exit 0 ;; esac; exec $(command -v tail) \"\$@\""
  block_fails || { echo 'silent tail'; false; }
  fake cat "case \"\$last\" in */orchestrator-block.md) exit 0 ;; esac; exec $(command -v cat) \"\$@\""
  block_fails || { echo 'empty template'; false; }
}

@test "block: a core without the template is 6, nothing replaced" {
  content
  cp -R "$MK_REPO/core" "$BATS_TEST_TMPDIR/core"
  rm "$BATS_TEST_TMPDIR/core/templates/orchestrator-block.md"
  ROLES="$BATS_TEST_TMPDIR/core/bin/memokit-roles.sh"
  agents_text > "$PROJ/AGENTS.md"
  block_fails
}

@test "white space after a marker is not there" {
  content
  printf 'a\n%s \t\nold\n%s  \r\nb\n' "$OPEN" "$CLOSE" > "$PROJ/AGENTS.md"
  block
  is_status 0; is_output updated
  { printf 'a\n'; the_block; printf 'b\n'; } | cmp - "$PROJ/AGENTS.md"
  printf '%s \n' "$OPEN" > "$PROJ/AGENTS.md"
  block_fails
}

@test "a block with CRLF line ends is replaced" {
  content
  printf '%s\r\nold\r\n%s\r\ntail\r\n' "$OPEN" "$CLOSE" > "$PROJ/AGENTS.md"
  block
  is_status 0; is_output updated
  { the_block; printf 'tail\r\n'; } | cmp - "$PROJ/AGENTS.md"
}

@test "limits: 64 character names and efforts, 31 character role names" {
  local a64 r31 v
  a64="$(printf '%064d' 0)"; r31="r$(printf '%030d' 0)"
  content
  setr "{\"$r31\":{\"model\":\"$a64\",\"effort\":\"$a64\"}}"
  is_status 0; no_err
  keep
  for v in "{\"w\":{\"model\":\"${a64}0\"}}" "{\"w\":{\"effort\":\"${a64}0\"}}" "{\"${r31}0\":{}}" \
    '{"w":{"web":"yes"}}' '{"w":{"for":"a'$'\x7f''b"}}'; do
    setr "$v"
    is_status 4 || { echo "table: $v"; false; }
    unchanged
  done
}

@test "many bad entries: ten reasons and one line with the number of the rest" {
  code "\"roles\":$(jq -nc '[range(25) | {key: "x\(.)", value: {}}] | from_entries')"
  list
  is_status 1
  [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 12 ]
  has_err 'role x9:'; has_err 'and 15 more bad entries'; last_err "$ALL_MISSING"
  content "\"roles\":{\"claude\":$(jq -nc '[range(25) | {key: "x\(.)", value: {}}] | from_entries')}"
  list
  is_status 0
  [ "$(wc -l < "$ERR" | tr -d ' ')" -eq 11 ]
  has_err 'and 7 more bad entries'
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 8 ]
}

@test "core ships alone: roles sources nothing from hooks/ and reads nothing from schema/" {
  run grep -nE 'hooks/|schema/' "$MK_REPO/core/bin/memokit-roles.sh" "$MK_REPO/core/lib/roles.jq"
  [ "$status" -eq 1 ]
}
