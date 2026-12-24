# Role tables, for code and content projects. Run with -r -s and --arg mode,
# --arg kind (code|content), --arg tool (the tool of the table).
# mode list: the input is a config. mode check: the input is one table.
# Output: "ok TAB 0|1" (1: roles were chosen), then "R TAB <row>" and
# "W TAB <reason>" lines; "parse" for input that is not one object.
def defaults: {analyst: "sonnet", coder: "sonnet", reviewer: "opus"};
def own: if $kind == "code" then "claude" else $tool end;
# \A and \z: ^ and $ also match around a final line break
def is_name: type == "string" and test("\\A[A-Za-z0-9][A-Za-z0-9._-]{0,63}\\z");
def is_role_name: test("\\A[a-z][a-z0-9-]{0,30}\\z");
def is_for: type == "string" and length <= 80 and (test("[[:cntrl:]]") | not);
def shown: gsub("[[:cntrl:]]+"; " ") | .[0:32];

# why($n): why the role object named $n is bad, or null.
def why($n):
  if type != "object" then "is not an object"
  elif has("tool") and (.tool | IN("claude", "codex", "antigravity") | not) then "tool must be claude, codex or antigravity"
  elif has("model") and (.model | is_name | not) then "model is not a model name"
  elif has("effort") and (.effort | is_name | not) then "effort is not a name"
  elif has("for") and (.for | is_for | not) then "for must be one line of at most 80 characters"
  elif has("web") and (.web | type) != "boolean" then "web must be true or false"
  elif has("fallback") and (.fallback | type) != "boolean" then "fallback must be true or false"
  elif $kind == "code" and $n == "coder" and (.tool // own) != own then "the coder always runs on claude"
  elif (.tool // own) != own and (.model // "session") == "session" then "another tool needs its own model name"
  else null end;

# entries: a table as [{name, role, drop, why}]; a dropped role gives no row.
def entries:
  reduce to_entries[] as $e ({kept: 0, list: []};
    $e.key as $n
    | (if $kind == "code" then (if defaults | has($n) then null else "unknown role" end)
       elif $n | is_role_name | not then "bad role name"
       elif .kept >= 8 then "more than 8 roles"
       else null end) as $out
    | if $out == null then .kept += 1 else . end
    | .list += [{name: $n, role: $e.value, drop: ($out != null), why: ($out // ($e.value | why($n)))}])
  | .list;

# at most 10: the shell reads them one by one
def reasons:
  map(select(.why != null) | "role \(.name | shown): \(.why)")
  | if length > 10 then .[:10] + ["and \(length - 10) more bad entries"] else . end;

# row($n): the line of role $n; input is its entry, or null for a default.
def row($n):
  (if . == null then {}
   elif .why == null then .role
   else .role | if type == "object" and (.for | is_for) then {for} else {} end
   end)
  | [$n, (.tool // own), (.model // (if $kind == "code" then defaults[$n] else "session" end)), (.effort // "-"),
     (if .web then "1" else "0" end), (if .fallback == false then "0" else "1" end),
     ((.for // "") | if . == "" then "-" else . end)]
  | join("\t");

def table_of:
  if has("roles") | not then {chosen: false}
  elif (.roles | type) != "object" then {chosen: true, damaged: "roles is not an object"}
  elif $kind == "code" then {chosen: true, table: .roles}
  elif .roles | has($tool) | not then {chosen: false}
  elif (.roles[$tool] | type) != "object" then {chosen: true, damaged: "roles.\($tool) is not an object"}
  else {chosen: true, table: .roles[$tool]}
  end;

if length != 1 or (.[0] | type) != "object" then "parse"
elif $mode == "check" then "ok\t1", (.[0] | entries | reasons[] | "W\t\(.)")
else
  (.[0] | table_of) as $t
  | (($t.table // {}) | entries) as $list
  | "ok\t\(if $t.chosen then 1 else 0 end)",
    (if $kind == "code" then
       (defaults | keys_unsorted[]) as $n
       | "R\t\(first($list[] | select(.name == $n)) // null | row($n))"
     else
       $list[] | select(.drop | not) | . as $e | "R\t\($e | row($e.name))"
     end),
    ((($t.damaged // empty), ($list | reasons[])) | "W\t\(.)")
end
