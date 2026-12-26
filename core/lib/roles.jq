# Role tables, for code and content projects. Run with -r -s and --arg mode,
# --arg kind (code|content), --arg tool (the tool of the table).
# mode list: the input is a config. mode check: the input is one table.
# Output: "ok TAB 0|1" (1: there is a table), then "R TAB <row>", "W TAB
# <reason>" lines and, for a code table that lacks a role, "M TAB <names>";
# "parse" for input that is not one object.
def code_roles: ["analyst", "coder", "reviewer"];
def table_names: ["claude", "codex", "antigravity", "copilot", "cursor"];
# the tables of copilot and cursor in a code project
def ide: $kind == "code" and ($tool | IN("copilot", "cursor"));
# a code table of its own, with no flat entries: every one but Claude Code's
def separate: $kind == "code" and $tool != "claude";
# the session's tool of the table
def own: $tool;
# who takes over an external role of Claude Code's table that names nobody
def stand_in: {analyst: "sonnet", reviewer: "opus"};
# \A and \z: ^ and $ also match around a final line break
def is_name: type == "string" and test("\\A[A-Za-z0-9][A-Za-z0-9._-]{0,63}\\z");
# copilot names the model of a user's own provider provider/model
def is_model: is_name
  or (ide and type == "string" and test("\\A[A-Za-z0-9][A-Za-z0-9._-]{0,63}/[A-Za-z0-9][A-Za-z0-9._-]{0,63}\\z"));
# antigravity names a model of its own by its display name, level included:
# only in its own table, and not for a role that runs on another tool
def is_display: $tool == "antigravity" and type == "string" and length <= 64
  and test("\\A[A-Za-z0-9.]+( [A-Za-z0-9.]+)*( \\([A-Za-z0-9.]+\\))?\\z");
def tools: ["claude", "codex", "antigravity"] + (if ide then [$tool] else [] end);
def is_role_name: test("\\A[a-z][a-z0-9-]{0,30}\\z");
def is_for: type == "string" and length <= 80 and (test("[[:cntrl:]]") | not);
def shown: gsub("[[:cntrl:]]+"; " ") | .[0:32];

# why($n): why the role object named $n is bad, or null.
def why($n):
  if type != "object" then "is not an object"
  elif has("tool") and (.tool | IN(tools[]) | not) then "tool must be \(tools[:-1] | join(", ")) or \(tools[-1])"
  elif has("model")
      and ((.model | is_model) or ((.tool // own) == own and (.model | is_display)) | not)
    then "model is not a model name"
  elif has("effort") and (.tool // own) == own and (.model | is_display and (is_name | not))
    then "the level is part of the model name, so it takes no effort"
  elif has("effort") and (.effort | is_name | not) then "effort is not a name"
  elif has("for") and (.for | is_for | not) then "for must be one line of at most 80 characters"
  elif has("web") and (.web | type) != "boolean" then "web must be true or false"
  elif has("fallback") and (.fallback | type) != "boolean" and ($kind != "code" or (.fallback | is_model or is_display | not))
    then "fallback must be true\(if $kind == "code" then ", false or a model name" else " or false" end)"
  elif $kind == "code" and $n == "coder" and (.tool // own) != own then "the coder always runs on \(own)"
  elif (.tool // own) != own and (.model // "session") == "session" then "another tool needs its own model name"
  elif $kind == "code" and (.tool // own) != own and ($mode == "check" or separate)
      and .fallback != false and (.fallback | type) != "string"
    then "another tool needs a stand-in: fallback must be a model name or false"
  else null end;

# entries: a table as [{name, role, drop, why}]; a dropped role gives no row.
def entries:
  reduce to_entries[] as $e ({kept: 0, list: []};
    $e.key as $n
    | (if $kind == "code" then (if $n | IN(code_roles[]) then null else "unknown role" end)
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

# row($n): the line of role $n; input is its entry. A code table gives only
# good entries with a model; a content table also gives a bad one, with its
# name and "for" on the session's tool and model.
def row($n):
  (if .why == null then .role
   else .role | if type == "object" and (.for | is_for) then {for} else {} end
   end)
  | [$n, (.tool // own), (.model // "session"), (.effort // "-"), (if .web then "1" else "0" end),
     (if .fallback == false then "0"
      elif $kind == "code" and (.tool // own) != own then (.fallback | strings) // stand_in[$n]
      else "1" end),
     ((.for // "") | if . == "" then "-" else . end)]
  | join("\t");

# Claude Code's table of a code project: roles.claude, else the flat entries.
# "also" are the reasons of what stands beside roles.claude; the flat entries
# are said to be removable only when roles.claude holds every role.
def complete:
  . as $table
  | type == "object"
    and all(code_roles[]; . as $n | $table[$n] | why($n) == null and has("model"));
def claude_table:
  if has("claude") then
    (keys_unsorted - table_names) as $beside
    | (if any($beside[]; IN(code_roles[]))
       then ["roles.claude wins over the flat entries" + (if .claude | complete then ": remove them" else "" end)]
       else [] end
       + [($beside - code_roles)[:10][] | "role \(shown): unknown role"]) as $also
    | if (.claude | type) != "object" then {chosen: true, damaged: "roles.claude is not an object", also: $also}
      else {chosen: true, table: .claude, also: $also}
      end
  elif . != {} and (del(.codex, .antigravity, .copilot, .cursor) == {}) then {chosen: false}
  else {chosen: true, table: del(.codex, .antigravity, .copilot, .cursor)}
  end;

def table_of:
  if has("roles") | not then {chosen: false}
  elif (.roles | type) != "object" then {chosen: true, damaged: "roles is not an object"}
  elif $kind == "code" and (separate | not) then .roles | claude_table
  elif .roles | has($tool) | not then {chosen: false}
  elif (.roles[$tool] | type) != "object" then {chosen: true, damaged: "roles.\($tool) is not an object"}
  else {chosen: true, table: .roles[$tool]}
  end;

# the roles a code table does not give, as one "M" line
def missing($list):
  [code_roles[] as $n
   | select(any($list[]; .name == $n and .why == null and (.role | has("model"))) | not)
   | $n]
  | select($kind == "code" and length > 0)
  | "M\t\(join(", "))";

if length != 1 or (.[0] | type) != "object" then "parse"
elif $mode == "check" then
  (.[0] | entries) as $list
  | "ok\t1", missing($list), ($list | reasons[] | "W\t\(.)")
else
  (.[0] | table_of) as $t
  | (($t.table // {}) | entries) as $list
  | "ok\t\(if $t.chosen then 1 else 0 end)",
    (if $kind == "code" then
       code_roles[] as $n
       | first($list[] | select(.name == $n and .why == null and (.role | has("model")))) | row($n) | "R\t\(.)"
     else
       $list[] | select(.drop | not) | . as $e | "R\t\($e | row($e.name))"
     end),
    missing($list),
    ((($t.damaged // empty), ($t.also // [])[], ($list | reasons[])) | "W\t\(.)")
end
