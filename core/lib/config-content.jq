# Validates .memokit/config.json and emits shell assignments (quoted with @sh).
# The tag rule is the one of code projects.
def err($m): "MKC_CONFIG_ERR=\($m | @sh)";
def known: ["$schema","version","kind","project","language","sharedRules","contextBudget","roles"];
def limit_ok: type == "number" and . >= 1000 and . <= 10000000;
if type != "object" then err("not-object")
elif .version != 1 then err("version")
elif .kind != "content" then err("kind")
elif ((.project | type) != "object") or ((.project.name | type) != "string") or (.project.name | length) == 0 then err("project.name")
elif (.project.tag | type) != "string" or (.project.tag | test("^[A-Z][A-Z0-9]{1,9}$") | not) then err("project.tag")
elif ((.language // "en") | IN("tr","en") | not) then err("language")
elif ((.sharedRules // []) | (type != "array") or any(.[]; (type != "string") or (length == 0) or test("[\n\r]"))) then err("sharedRules")
elif has("contextBudget") and (.contextBudget | type) != "object" then err("contextBudget")
elif ((.contextBudget.claude // 300000) | limit_ok | not) then err("contextBudget.claude")
elif ((.contextBudget.codex // 175000) | limit_ok | not) then err("contextBudget.codex")
elif ((.contextBudget.antigravity // 175000) | limit_ok | not) then err("contextBudget.antigravity")
else
  [ "MKC_CONFIG_ERR=''",
    "MKC_NAME=\(.project.name | @sh)",
    "MKC_TAG=\(.project.tag | @sh)",
    "MKC_LANG=\((.language // "en") | @sh)",
    "MKC_SHARED_RULES=\((.sharedRules // []) | join("\n") | @sh)",
    "MKC_LIMIT_CLAUDE=\((.contextBudget.claude // 300000) | floor | tostring | @sh)",
    "MKC_LIMIT_CODEX=\((.contextBudget.codex // 175000) | floor | tostring | @sh)",
    "MKC_LIMIT_ANTIGRAVITY=\((.contextBudget.antigravity // 175000) | floor | tostring | @sh)",
    "MKC_CONFIG_WARN=\([keys[] | select(. as $k | known | index($k) | not)] | join(",") | gsub("[[:cntrl:]]"; " ") | .[0:200] | @sh)"
  ] | join("\n")
end
