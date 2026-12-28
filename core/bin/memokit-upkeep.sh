#!/usr/bin/env bash
# Upkeep of the rules and skills a project loads. bash 3.2-safe.
#   memokit-upkeep.sh scan --tool TOOL --dir DIR
#   memokit-upkeep.sh due --model ID --dir DIR
#   memokit-upkeep.sh snooze --dir DIR
# TOOL: claude|codex|antigravity|copilot|cursor.
# scan and due write nothing; snooze writes one file under ~/.memokit/upkeep/.
# scan prints one record per line, tab-separated, the first field its kind:
#   project KIND ROOT               KIND: code|content
#   file LEVEL RECORD TOOLS BYTES LINES PATH
#   total FILES BYTES
#   dead PATH LINE REFERENCE
#   repeat PATH:LINE PATH:LINE TEXT
#   note SENTENCE
# and the skill, twice and trial lines of the other libraries.
# Exit: 0 ok, 2 usage, 3 no memokit project (also: a content project in copilot
# or cursor), 4 the config or jq cannot be used (one line on stderr).

# bytes, not characters: names and texts pass through as they are
export LC_ALL=C
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY

BIN_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
UK_CORE="${BIN_DIR%/*}"
# shellcheck source-path=SCRIPTDIR source=../lib/content.sh
. "$UK_CORE/lib/content.sh"
# shellcheck source-path=SCRIPTDIR source=../lib/upkeep-files.sh
. "$UK_CORE/lib/upkeep-files.sh"
# shellcheck source-path=SCRIPTDIR source=../lib/upkeep-skills.sh
. "$UK_CORE/lib/upkeep-skills.sh"
# shellcheck source-path=SCRIPTDIR source=../lib/upkeep-records.sh
. "$UK_CORE/lib/upkeep-records.sh"

usage() {
  {
    printf 'usage: memokit-upkeep.sh scan --tool TOOL --dir DIR\n'
    printf '       memokit-upkeep.sh due --model ID --dir DIR\n'
    printf '       memokit-upkeep.sh snooze --dir DIR\n'
    printf 'TOOL: claude|codex|antigravity|copilot|cursor\n'
  } >&2
  exit 2
}

# die CODE REASON
die() {
  printf 'memokit: %s\n' "$2" >&2
  exit "$1"
}

# uk_line KIND FIELD... -- one record; tabs and control characters of a value
# become spaces.
uk_line() {
  local out="$1" v tab=$'\t'
  shift
  for v in "$@"; do out="$out$tab${v//[[:cntrl:]]/ }"; done
  printf '%s\n' "$out"
}

uk_note() { uk_line note "$1"; }

# project -- sets UK_ROOT, UK_KIND and UK_CONFIG from UK_DIR.
project() {
  if UK_ROOT="$(mkc_root "$UK_DIR")"; then
    UK_KIND=content; UK_CONFIG="$UK_ROOT/.memokit/config.json"
  elif UK_ROOT="$(mkc_code_root "$UK_DIR")"; then
    UK_KIND=code; UK_CONFIG="$UK_ROOT/.claude/memokit.json"
  else
    die 3 'no memokit project here'
  fi
  command -v jq >/dev/null 2>&1 || die 4 'jq is missing'
  if [ "$UK_KIND" = content ]; then
    mkc_load_config "$UK_ROOT" || die 4 "$UK_CONFIG cannot be used ($MKC_CONFIG_ERR)"
    return 0
  fi
  if [ -L "$UK_ROOT/.claude" ] || [ -L "$UK_CONFIG" ] || [ ! -f "$UK_CONFIG" ] || [ ! -O "$UK_CONFIG" ]; then
    die 4 "$UK_CONFIG cannot be used (a link, not a file, or another user's)"
  fi
  jq -e -s 'length == 1 and (.[0] | type) == "object"' "$UK_CONFIG" >/dev/null 2>&1 ||
    die 4 "$UK_CONFIG cannot be used (not valid JSON of one object)"
}

# tools TOOL -- sets UK_TOOLS: TOOL, then every other tool with a role table.
tools() {
  local t all='claude codex antigravity copilot cursor'
  if [ "$UK_KIND" = content ]; then
    all='claude codex antigravity'
    case "$1" in copilot|cursor) die 3 "memokit has no content projects in $1" ;; esac
  fi
  UK_TOOLS="$1"
  for t in $all; do
    [ "$t" != "$1" ] || continue
    if "$BASH" "$BIN_DIR/memokit-roles.sh" list --dir "$UK_ROOT" --tool "$t" >/dev/null 2>&1; then
      UK_TOOLS="$UK_TOOLS $t"
    fi
  done
}

[ $# -ge 1 ] || usage
sub="$1"
shift
case "$sub" in scan|due|snooze) ;; *) usage ;; esac
dir="" tool="" model="" given=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$sub $1" in
    *' --dir') dir="$2" ;;
    'scan --tool') tool="$2" ;;
    'due --model') model="$2"; given=1 ;;
    *) usage ;;
  esac
  shift 2
done
[ -n "$dir" ] || usage
if [ "$sub" = scan ]; then
  case "$tool" in claude|codex|antigravity|copilot|cursor) ;; *) usage ;; esac
fi
if [ "$sub" = due ] && [ -z "$given" ]; then usage; fi

UK_DIR="$(CDPATH='' cd -P -- "$dir" 2>/dev/null && pwd -P)" || die 3 'no such folder'
project
UK_NOW="${MEMOKIT_UPKEEP_NOW:-$(date +%s)}"
export UK_ROOT UK_KIND UK_CONFIG UK_CORE UK_DIR UK_NOW

case "$sub" in
  scan)
    tools "$tool"
    uk_line project "$UK_KIND" "$UK_ROOT"
    uk_files
    uk_skills
    uk_trials
    ;;
  due) uk_due "$model" || exit $? ;;
  snooze) uk_snooze || exit $? ;;
esac
exit 0
