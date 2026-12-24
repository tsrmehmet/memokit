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
  [ "$(jq -r '.properties.roles.properties | keys | join(",")' "$MK_REPO/schema/memokit.schema.json")" = analyst,coder,reviewer ]
  jq -e '.definitions.role.additionalProperties != false' "$MK_REPO/schema/memokit.schema.json"
}
@test "0.15.0: parallel.auto and review.model are described as ignored; the example sets no review.model" {
  jq -e '.properties.parallel.properties.auto.description | test("ignored")' "$MK_REPO/schema/memokit.schema.json"
  jq -e '.properties.review.properties.model.description | test("Ignored") and test("roles.reviewer")' "$MK_REPO/schema/memokit.schema.json"
  jq -e '.review | has("model") | not' "$MK_REPO/examples/memokit.json"
}
