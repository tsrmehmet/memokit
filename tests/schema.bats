#!/usr/bin/env bats
load helpers
@test "example passes common.sh validation" {
  mk_project "$(cat "$MK_REPO/examples/memokit.json")"
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_resolve_root '{}'; mk_load_config && echo ok"
  [ "$output" = "ok" ]
}
@test "schema lists exactly the known keys" {
  run jq -r '.properties | keys | join(",")' "$MK_REPO/schema/memokit.schema.json"
  [ "$output" = '$schema,background,careful,contextBudget,convert,disk,graph,guardedDirs,hints,language,notify,parallel,project,review,roles,scratch,sessionStart,stateStale,version' ]
}
@test "example enables the code graph" {
  jq -e '.graph.root == "src"' "$MK_REPO/examples/memokit.json"
}
@test "example has a careful pattern" {
  jq -e '.careful.patterns[0].label == "kubectl-mutate"' "$MK_REPO/examples/memokit.json"
}
@test "final M6: maxCoders is the cap at once, not per wave" {
  d="$(jq -r '.properties.parallel.properties.maxCoders.description' "$MK_REPO/schema/memokit.schema.json")"
  printf '%s' "$d" | grep -qF 'at once'
  lacks "$d" 'wave'
}

# cfg_err JSON -- the MK_CONFIG_ERR of a project config (empty: valid).
cfg_err() {
  mk_project "$1"
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_resolve_root '{}'; mk_load_config >/dev/null; printf '%s' \"\$MK_CONFIG_ERR\""
}
@test "final I8: guardedDirs refuse a .git segment at any depth" {
  local v
  for v in 'x/.gi''t/y' 'a/.gi''t' '.gi''t/x' 'a/.GI''T/b'; do
    cfg_err "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"DMO\"},\"guardedDirs\":[\"$v\"]}"
    [ "$output" = guardedDirs ] || { echo "guardedDirs $v -> [$output]"; false; }
  done
}
@test "old remote and target keys are ignored, not rejected" {
  local old='{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","remote":{"deployBranches":["main"]},"careful":{"patterns":[{"match":"flyctl deploy","label":"fly","target":"fly-prod"}]}}'
  # config.jq accepts both: no error, the pattern keeps its match and label
  cfg_err "$old"
  [ -z "$output" ]
  mk_project "$old"
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_resolve_root '{}'; mk_load_config; printf '%s|%s' \"\$MK_CONFIG_WARN\" \"\$MK_CAREFUL_PATTERNS_JSON\""
  [ "${output%%|*}" = remote ]
  printf '%s' "${output#*|}" | jq -e '.[0].label == "fly"' >/dev/null
  # session start: the one-line unknown-key warning names remote, no invalid-config message
  run_hook session-start.sh '{}'
  ctx | grep -qF 'Unknown field(s) in memokit.json: remote -- ignored.'
  lacks "$(ctx)" invalid
  # the pattern still matches and denies with its label
  run_hook guard-destructive.sh "$(bash_payload 'flyctl deploy --app x')"
  [ "$(decision)" = deny ]
  reason | grep -qF 'fly'
}
@test "0.8.1: parallel.auto is a boolean defaulting to false" {
  jq -e '.properties.parallel.properties.auto | .type == "boolean" and .default == false' "$MK_REPO/schema/memokit.schema.json"
}
@test "schema and example: review.validate high/always/never, default high" {
  jq -e '.properties.review.properties.validate | (.enum == ["high","always","never"]) and (.default == "high")' "$MK_REPO/schema/memokit.schema.json"
  jq -e '.review.validate == "high"' "$MK_REPO/examples/memokit.json"
}
@test "0.8.1: hints.builtin enum lists context7 and the example enables it" {
  jq -e '.properties.hints.properties.builtin.items.enum | index("context7") != null' "$MK_REPO/schema/memokit.schema.json"
  jq -e '.hints.builtin | index("context7") != null' "$MK_REPO/examples/memokit.json"
}
@test "0.8.1: convert.markitdown is a boolean defaulting to false; the example leaves it off" {
  jq -e '.properties.convert | .additionalProperties == false
    and (.properties.markitdown | .type == "boolean" and .default == false)' "$MK_REPO/schema/memokit.schema.json"
  jq -e '.convert.markitdown == false' "$MK_REPO/examples/memokit.json"
}

@test "the schema describes the three code roles and keeps unknown fields of a role" {
  [ "$(jq -r '.properties.roles.properties | keys | join(",")' "$MK_REPO/schema/memokit.schema.json")" = analyst,antigravity,claude,coder,codex,copilot,cursor,reviewer ]
  jq -e '.definitions.role.additionalProperties != false and .definitions.ideRole.additionalProperties != false' "$MK_REPO/schema/memokit.schema.json"
}

# roles_valid ROLES_JSON -- the part of the schema that rules a roles value,
# read from the schema itself: known names, tool enums, coder's tool, patterns.
roles_valid() {
  jq -e --argjson v "$1" '
    . as $s
    | def deref: if has("$ref") then $s.definitions[."$ref" | ltrimstr("#/definitions/")] | deref else . end;
    def ok($d; $x):
      ($d | deref) as $d
      | if $d.allOf then all($d.allOf[]; ok(.; $x))
        elif $d.anyOf then any($d.anyOf[]; ok(.; $x))
        else
          (($d.type // null) as $t | $t == null or ($x | type) == $t)
          and ($d.enum == null or ($x | IN($d.enum[])))
          and (($d | has("const") | not) or $x == $d.const)
          and ($d.pattern == null or ($x | type) != "string" or ($x | test($d.pattern)))
          and ($d.maxLength == null or ($x | type) != "string" or ($x | length) <= $d.maxLength)
          and (($x | type) != "object" or (
            all($x | keys[]; . as $k | $d.properties[$k] != null or $d.additionalProperties != false)
            and all($x | keys[]; . as $k | $d.properties[$k] == null or ok($d.properties[$k]; $x[$k]))))
        end;
    ok($s.properties.roles; $v)' "$MK_REPO/schema/memokit.schema.json" > /dev/null
}

not_valid() { ! roles_valid "$1"; }

@test "0.16.0 roles: the spec's example is valid, an unknown table name is not" {
  local t='{"analyst":{"model":"sonnet"},"coder":{"model":"sonnet"},"reviewer":{"model":"opus"}}'
  roles_valid "{\"claude\":$t,\"copilot\":$t,\"cursor\":$t}"
  roles_valid "$t"
  not_valid "{\"copiot\":$t}"
  not_valid '{"claude":{"planner":{}}}'
}
@test "0.16.0 roles: a slash only for copilot and cursor, fallback boolean or name, coder's tool" {
  local tb
  for tb in copilot cursor; do
    roles_valid "{\"$tb\":{\"reviewer\":{\"tool\":\"claude\",\"model\":\"a/b\",\"fallback\":\"c/d\"},\"coder\":{\"tool\":\"$tb\",\"model\":\"m\"}}}"
    not_valid "{\"$tb\":{\"reviewer\":{\"model\":\"a/b/c\"}}}"
    not_valid "{\"$tb\":{\"reviewer\":{\"model\":\"a\",\"effort\":\"a/b\"}}}"
    not_valid "{\"$tb\":{\"coder\":{\"tool\":\"claude\",\"model\":\"m\"}}}"
  done
  not_valid '{"claude":{"reviewer":{"model":"a/b"}}}'
  not_valid '{"reviewer":{"model":"a","fallback":"a/b"}}'
  not_valid '{"claude":{"reviewer":{"tool":"copilot","model":"a"}}}'
  roles_valid '{"claude":{"reviewer":{"model":"a","fallback":"haiku"},"analyst":{"fallback":false}}}'
  not_valid '{"claude":{"reviewer":{"fallback":5}}}'
  jq -e '[.properties.roles, .definitions] | tostring | test("Default model|keeps its default") | not' "$MK_REPO/schema/memokit.schema.json"
}
@test "0.17.0 roles: codex and antigravity tables, display names only in antigravity's" {
  local tb name='Gemini Neon (Medium)' long
  for tb in codex antigravity; do
    roles_valid "{\"$tb\":{\"analyst\":{\"model\":\"m\"},\"coder\":{\"tool\":\"$tb\",\"model\":\"m\"},\"reviewer\":{\"tool\":\"claude\",\"model\":\"m\",\"fallback\":\"n\"}}}"
    not_valid "{\"$tb\":{\"coder\":{\"tool\":\"claude\",\"model\":\"m\"}}}"
    not_valid "{\"$tb\":{\"reviewer\":{\"tool\":\"copilot\",\"model\":\"m\"}}}"
    not_valid "{\"$tb\":{\"reviewer\":{\"model\":\"a/b\"}}}"
    not_valid "{\"$tb\":{\"planner\":{}}}"
  done
  roles_valid "{\"antigravity\":{\"analyst\":{\"model\":\"$name\"},\"reviewer\":{\"tool\":\"codex\",\"model\":\"m\",\"fallback\":\"$name\"}}}"
  long="A $(printf '%063d' 0)"
  not_valid "{\"antigravity\":{\"analyst\":{\"model\":\"$long\"}}}"
  not_valid '{"antigravity":{"analyst":{"model":"Gemini  Neon"}}}'
  not_valid "{\"codex\":{\"analyst\":{\"model\":\"$name\"}}}"
  not_valid "{\"claude\":{\"analyst\":{\"model\":\"$name\"}}}"
}
@test "0.15.0: parallel.auto and review.model are described as ignored; the example sets no review.model" {
  jq -e '.properties.parallel.properties.auto.description | test("ignored")' "$MK_REPO/schema/memokit.schema.json"
  jq -e '.properties.review.properties.model.description | test("Ignored") and test("roles.reviewer")' "$MK_REPO/schema/memokit.schema.json"
  jq -e '.review | has("model") | not' "$MK_REPO/examples/memokit.json"
}
