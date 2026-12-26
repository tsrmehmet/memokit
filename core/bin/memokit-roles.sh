#!/usr/bin/env bash
# The role table of a project, code or content. bash 3.2-safe.
#   memokit-roles.sh list --dir DIR --tool TOOL
#   memokit-roles.sh set --dir DIR --tool TOOL FILE
#   memokit-roles.sh block --dir DIR
#   memokit-roles.sh notice --dir DIR --tool TOOL
# TOOL: claude|codex|antigravity|copilot|cursor. Each tool has its own table;
# in a code project claude's may also be the flat entries under roles, and
# copilot and cursor exist only there.
# list prints one line per role, tab-separated: role tool model effort web
# fallback for ("-": empty; web: 0 or 1; fallback: 0, 1 or, for a code role of
# another tool, the stand-in's model). A code project prints only the complete
# roles and, after the reasons, "missing: ..." on stderr for the others.
# set takes one table (role -> object) from FILE; a code table needs all three.
# block puts the orchestrator rules into AGENTS.md.
# notice prints one line, in the project's language, that names the roles of
# another company's tool and that company; nothing when there is none.
# Exit: 0 ok, 1 roles never chosen (list of a code project: a role is missing),
# 2 usage, 3 no memokit project (block: no content project; copilot and cursor:
# a content project), 4 the config cannot be parsed or the table is bad, 6 a file
# to write is a link or cannot be written, or the block markers are broken.

BIN_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
CORE_DIR="${BIN_DIR%/*}"
# shellcheck source-path=SCRIPTDIR source=../lib/content.sh
. "$CORE_DIR/lib/content.sh"

MARK_OPEN='<!-- memokit:orchestrator -->'
MARK_CLOSE='<!-- /memokit:orchestrator -->'

usage() {
  {
    printf 'usage: memokit-roles.sh list --dir DIR --tool TOOL\n'
    printf '       memokit-roles.sh set --dir DIR --tool TOOL FILE\n'
    printf '       memokit-roles.sh block --dir DIR\n'
    printf '       memokit-roles.sh notice --dir DIR --tool TOOL\n'
    printf 'TOOL: claude|codex|antigravity|copilot|cursor\n'
  } >&2
  exit 2
}

# die CODE REASON
die() {
  printf 'memokit: %s\n' "$2" >&2
  exit "$1"
}

# above DIR TEST PATH -- the nearest folder at or above DIR, below $HOME, where
# "test TEST folder/PATH" is true.
above() {
  local d home=""
  d="$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P)" || return 1
  if [ -n "${HOME:-}" ]; then home="$(CDPATH='' cd -P -- "$HOME" 2>/dev/null && pwd -P)"; fi
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    case "$home/" in "$d"/*) return 1 ;; esac
    if test "$2" "$d/$3"; then printf '%s\n' "$d"; return 0; fi
    d="${d%/*}"
  done
  return 1
}

# find_project DIR -- sets root, kind and cfg.
find_project() {
  if root="$(mkc_root "$1")"; then
    kind=content; cfg="$root/.memokit/config.json"
  elif root="$(above "$1" -e .claude/memokit.json)" || root="$(above "$1" -L .claude/memokit.json)"; then
    kind=code; cfg="$root/.claude/memokit.json"
  else
    return 1
  fi
  if [ "$kind" = content ]; then
    case "$tool" in copilot|cursor) return 1 ;; esac
  fi
}

# roles_jq MODE FILE -- sets chosen, rows, missing and reasons from roles.jq.
roles_jq() {
  local out tag rest nl=$'\n' tab=$'\t'
  chosen=""; rows=""; reasons=""; missing=""
  out="$(jq -r -s --arg mode "$1" --arg kind "$kind" --arg tool "$tool" -f "$CORE_DIR/lib/roles.jq" < "$2" 2>/dev/null)" || return 1
  case "$out" in "ok$tab"*) ;; *) return 1 ;; esac
  while IFS= read -r rest; do
    tag="${rest%%"$tab"*}"; rest="${rest#*"$tab"}"
    case "$tag" in
      ok) chosen="$rest" ;;
      R) rows="$rows$rest$nl" ;;
      M) missing="$rest" ;;
      W) reasons="${reasons}memokit: $rest$nl" ;;
    esac
  done <<EOF
$out
EOF
}

# replace_file TARGET SOURCE -- one rename; TARGET keeps its mode, a new file
# gets the mode of the umask.
replace_file() {
  local tmp
  if [ -d "$1" ]; then return 1; fi
  tmp="$(mktemp "${1%/*}/.tmp.XXXXXX" 2>/dev/null)" || return 1
  if [ -e "$1" ]; then cp -p "$1" "$tmp" 2>/dev/null; else chmod '=rw' "$tmp" 2>/dev/null; fi &&
    { cat "$2" > "$tmp"; } 2>/dev/null &&
    mv -f "$tmp" "$1" 2>/dev/null && return 0
  rm -f "$tmp"
  return 1
}

cmd_list() {
  find_project "$dir" || exit 3
  roles_jq list "$cfg" || die 4 "$cfg cannot be parsed"
  printf '%s' "$rows"
  printf '%s' "$reasons" >&2
  if [ "$kind" = code ]; then
    [ -z "$missing" ] || { printf 'missing: %s\n' "$missing" >&2; exit 1; }
  else
    [ "$chosen" = 1 ] || exit 1
  fi
}

cmd_notice() {
  local name rtool rest company list="" tab=$'\t' join=" to " head
  find_project "$dir" || exit 3
  roles_jq list "$cfg" || die 4 "$cfg cannot be parsed"
  [ "$chosen" = 1 ] || exit 1
  head='memokit: in this session project content can go to another company:'
  if [ "$(jq -r '.language // empty' < "$cfg" 2>/dev/null)" = tr ]; then
    head='memokit: bu oturumda proje içeriği başka bir şirkete gidebilir:'
    join=' → '
  fi
  while IFS="$tab" read -r name rtool rest; do
    if [ -z "$name" ] || [ "$rtool" = "$tool" ]; then continue; fi
    case "$rtool" in
      claude) company=Anthropic ;;
      codex) company=OpenAI ;;
      antigravity) company=Google ;;
    esac
    list="$list${list:+, }$name$join$company ($rtool)"
  done <<EOF
$rows
EOF
  [ -z "$list" ] || printf '%s %s.\n' "$head" "$list"
}

cmd_set() {
  local new tmp
  if ! find_project "$dir"; then
    if above "$dir" -L .memokit/config.json >/dev/null; then die 6 '.memokit/config.json is a link'; fi
    exit 3
  fi
  [ ! -L "$cfg" ] || die 6 "$cfg is a link"
  roles_jq list "$cfg" || die 4 "$cfg cannot be parsed"
  roles_jq check "$file" || die 4 'the table must be one JSON object'
  if [ -n "$reasons$missing" ]; then
    printf '%s' "$reasons" >&2
    [ -z "$missing" ] || printf 'missing: %s\n' "$missing" >&2
    exit 4
  fi
  # a code project: Claude Code's table replaces the flat entries; every other
  # table stays as it is
  new="$(jq --arg kind "$kind" --arg tool "$tool" --slurpfile table "$file" '
    if $kind == "code" and $tool == "claude" then
      .roles = (((.roles | objects) // {}) | del(.analyst, .coder, .reviewer) | .claude = $table[0])
    else .roles = ((.roles | objects) // {}) | .roles[$tool] = $table[0]
    end' < "$cfg" 2>/dev/null)" || die 4 "$cfg cannot be rewritten"
  [ -n "$new" ] || die 4 "$cfg cannot be rewritten"
  tmp="$(mktemp 2>/dev/null)" || die 6 'no temporary file'
  if ! printf '%s\n' "$new" > "$tmp" || ! replace_file "$cfg" "$tmp"; then
    rm -f "$tmp"
    die 6 "$cfg cannot be written"
  fi
  rm -f "$tmp"
}

# marks FILE -- "OPEN CLOSE", the line numbers of the block markers (0 0: none);
# returns 1 when they are not one pair in that order.
marks() {
  OPEN="$MARK_OPEN" CLOSE="$MARK_CLOSE" LC_ALL=C awk '
    { line = $0; sub(/[ \t\r\v\f]+$/, "", line) }
    line == ENVIRON["OPEN"] { o++; ol = NR }
    line == ENVIRON["CLOSE"] { c++; cl = NR }
    END {
      if (o + c > 0 && (o != 1 || c != 1 || cl < ol)) exit 1
      print ol + 0, cl + 0
    }' "$1"
}

block_text() {
  printf '%s\n' "$MARK_OPEN" &&
    cat "$CORE_DIR/templates/orchestrator-block.md" &&
    printf '%s\n' "$MARK_CLOSE"
}

# new_agents FILE OPEN CLOSE -- FILE with the block in place of lines OPEN to
# CLOSE, or at the end when OPEN is 0.
new_agents() {
  local last
  if [ "$2" -gt 0 ]; then
    # head refuses a count of 0 on macOS
    if [ "$2" -gt 1 ]; then head -n "$(($2 - 1))" "$1" || return 1; fi
    block_text || return 1
    tail -n "+$(($3 + 1))" "$1"
    return
  fi
  if [ -s "$1" ]; then
    cat "$1" || return 1
    last="$(tail -c 1 "$1")" || return 1
    if [ -n "$last" ]; then printf '\n' || return 1; fi
    printf '\n' || return 1
  fi
  block_text
}

# outside FILE OPEN CLOSE -- the lines of FILE that are not of the block.
outside() {
  LC_ALL=C awk -v open="$2" -v close_at="$3" 'open == 0 || NR < open || NR > close_at' "$1"
}

# intact OLD OPEN CLOSE NEW -- NEW holds a block with text in it and, outside
# it, the lines of OLD: a tool that wrote too little and reported success.
intact() {
  local at open close
  at="$(marks "$4")" || return 1
  open="${at% *}"; close="${at#* }"
  if [ "$open" -eq 0 ] || [ $((close - open)) -le 1 ]; then return 1; fi
  cmp -s <(outside "$1" "$2" "$3"; if [ "$2" -eq 0 ] && [ -s "$1" ]; then echo; fi) <(outside "$4" "$open" "$close")
}

cmd_block() {
  local agents src at open close tmp said
  if ! find_project "$dir" || [ "$kind" != content ]; then exit 3; fi
  agents="$root/AGENTS.md"
  [ ! -L "$agents" ] || die 6 'AGENTS.md is a link'
  src=/dev/null
  if [ -e "$agents" ]; then
    if [ ! -f "$agents" ] || [ ! -r "$agents" ]; then die 6 'AGENTS.md cannot be read'; fi
    src="$agents"
  fi
  at="$(marks "$src")" || die 6 "AGENTS.md: the memokit:orchestrator markers are broken; fix them by hand"
  open="${at% *}"; close="${at#* }"
  said=created
  if [ "$open" -gt 0 ]; then said=updated; fi
  tmp="$(mktemp 2>/dev/null)" || die 6 'no temporary file'
  if ! new_agents "$src" "$open" "$close" > "$tmp" || ! intact "$src" "$open" "$close" "$tmp"; then
    rm -f "$tmp"
    die 6 'the new text of AGENTS.md cannot be built; nothing was changed'
  fi
  if [ -e "$agents" ] && cmp -s "$tmp" "$agents"; then
    said=kept
  elif ! replace_file "$agents" "$tmp"; then
    rm -f "$tmp"
    die 6 'AGENTS.md cannot be written'
  fi
  rm -f "$tmp"
  printf '%s\n' "$said"
}

[ $# -ge 1 ] || usage
sub="$1"
shift
case "$sub" in list|set|block|notice) ;; *) usage ;; esac
dir=""; tool=""; file=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --tool) [ $# -ge 2 ] || usage; tool="$2"; shift 2 ;;
    *)
      if [ "$sub" != set ] || [ -n "$file" ]; then usage; fi
      file="$1"; shift
      ;;
  esac
done
[ -n "$dir" ] || usage
if [ "$sub" != block ]; then
  case "$tool" in claude|codex|antigravity|copilot|cursor) ;; *) usage ;; esac
fi
if [ "$sub" = set ] && [ ! -f "$file" ]; then usage; fi
case "$sub" in
  list) cmd_list ;;
  set) cmd_set ;;
  block) cmd_block ;;
  notice) cmd_notice ;;
esac
exit 0
