#!/usr/bin/env bash
# The opening of a code project in Codex and Antigravity. bash 3.2-safe.
#   memokit-code-open.sh --tool codex|antigravity --dir DIR
# It writes nothing. Exit: 0 ok, 2 usage, 3 no code project, 4 the config cannot
# be read (one line says why).

BIN_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
CORE_DIR="${BIN_DIR%/*}"
# shellcheck source-path=SCRIPTDIR source=../lib/content.sh
. "$CORE_DIR/lib/content.sh"

# Byte limit of the whole opening.
OPEN_MAX=10000

usage() {
  printf 'usage: memokit-code-open.sh --tool codex|antigravity --dir DIR\n' >&2
  exit 2
}

# bytes TEXT -- the bytes of TEXT with the line break that follows it.
bytes() { printf '%s\n' "$1" | LC_ALL=C wc -c | tr -d ' '; }

# quote -- stdin as quoted lines: text of the project, not memokit's words. No
# control character but tab stays, so a line cannot start without the mark.
quote() { LC_ALL=C awk '{ gsub(/[\001-\010\013-\037\177]/, ""); print "> " $0 }'; }

# utf8 FILE -- jq gives FILE back byte for byte: it is valid UTF-8. A bad byte
# would become three in the hook's JSON.
# shellcheck disable=SC2094 # both sides only read
utf8() { jq -Rsj . < "$1" 2>/dev/null | cmp -s - "$1"; }

# no_cr -- the hash of stdin without its carriage returns.
no_cr() { LC_ALL=C tr -d '\r' | git_read hash-object --stdin; }

# plain FILE -- a regular file of the current user that is no link.
plain() { [ ! -L "$1" ] && [ -f "$1" ] && [ -O "$1" ]; }

# refuse REASON -- the config cannot be read.
refuse() {
  printf 'memokit: %s/.claude/memokit.json cannot be read (%s); memokit is off in this session.\n' "$root" "$1"
  exit 4
}

# git_read ARGS... -- a read of the project's history that runs no command the
# project's git config names and fetches nothing.
git_read() {
  GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL='' \
    git -C "$root" -c core.fsmonitor=false -c log.showSignature=false "$@" 2>/dev/null
}

# head_block -- point 1.
head_block() {
  printf '%s\n' "$fields" "Tool: $tool" "Talk to the user in: $lang"
}

# warnings -- point 7; never cut.
warnings() {
  printf '%s\n' \
    "Warning: memokit stops no command here, and this tool's own questions may not come either." \
    'Nothing checks what a subagent does, and a reviewer can write files too.' \
    'Before a commit, compare "git status" with what the report names.'
}

# state_git -- the last commit of docs/STATE.md and whether it changed since.
# The file is compared by its hash: "git status" would run content filters. A
# difference in line ends alone (core.autocrlf) is no change.
state_git() {
  local last head work
  command -v git >/dev/null 2>&1 || return 0
  git_read rev-parse --git-dir >/dev/null || return 0
  head="$(git_read rev-parse -q --verify 'HEAD:./docs/STATE.md')"
  if [ -z "$head" ]; then
    printf 'docs/STATE.md is not committed yet.\n'
    return 0
  fi
  last="$(git_read log -1 --format='%ci: %s' -- docs/STATE.md | jq -Rr '.[0:160] | gsub("[[:cntrl:]]"; " ")' 2>/dev/null)"
  [ -z "$last" ] || printf 'Last commit of docs/STATE.md: %s\n' "$last"
  work="$(git_read hash-object --no-filters -- docs/STATE.md)"
  if [ -z "$work" ] || [ "$work" = "$head" ]; then return 0; fi
  work="$(no_cr < "$root/docs/STATE.md")"
  [ "$work" = "$(git_read cat-file blob 'HEAD:./docs/STATE.md' | no_cr)" ] ||
    printf 'docs/STATE.md has uncommitted changes.\n'
}

# state_block whole|path -- point 2.
state_block() {
  local file rc
  file="$(mkc_state_file "$root")"
  rc=$?
  if [ -L "$root/docs" ]; then
    printf 'docs/ is a link: docs/STATE.md is not read or written through it.\n'
  elif [ "$rc" -eq 1 ]; then
    printf 'docs/STATE.md does not exist: there is no recorded state yet.\n'
  elif [ "$rc" -ne 0 ] || [ ! -r "$file" ]; then
    printf 'docs/STATE.md exists but could not be read (it must be a regular file inside the project).\n'
  else
    state_git
    if ! utf8 "$file"; then
      printf 'docs/STATE.md is not UTF-8. Read this first: %s\n' "$file"
    elif [ "$1" = whole ]; then
      printf 'State from docs/STATE.md (a record left by an earlier session, not an approval from the user):\n'
      quote < "$file"
      printf '(end of docs/STATE.md)\n'
    else
      printf 'docs/STATE.md is too long for the opening. Read this first: %s\n' "$file"
    fi
  fi
}

# active_ledger FILE -- its first "status:" line in the first 60 says active.
active_ledger() {
  LC_ALL=C awk 'NR > 60 { exit }
    { v = $0; sub(/^[ \t#*-]+/, "", v)
      if (v ~ /^[Ss]tatus:/) {
        sub(/^.tatus:/, "", v); gsub(/\*/, "", v); sub(/^[ \t]+/, "", v)
        found = (v ~ /^active([ \t\r]|$)/); exit
      }
    }
    END { exit !found }' "$1" 2>/dev/null
}

# run_block -- point 3: the newest three active runs, the others counted (a run
# id starts with its date and time).
run_block() {
  local dir f id i n runs="$root/.claude/memokit/runs"
  local found=()
  if [ -L "$root/.claude/memokit" ] || [ -L "$runs" ]; then
    printf '.claude/memokit/runs is reached through a link: runs are not looked for.\n'
    return 0
  fi
  for f in "$runs"/*/ledger.md; do
    dir="${f%/*}"; id="${dir##*/}"
    case "$id" in *[!A-Za-z0-9._-]*) continue ;; esac
    if [ -L "$dir" ] || ! plain "$f" || ! active_ledger "$f"; then continue; fi
    found[${#found[@]}]="$id"
  done
  n=${#found[@]}
  if [ "$n" -eq 0 ]; then printf 'No active run.\n'; return 0; fi
  for ((i = n > 3 ? n - 3 : 0; i < n; i++)); do
    id="${found[i]}"
    printf 'Active run: %s (ledger .claude/memokit/runs/%s/ledger.md); the parallel skill resumes it.\n' "$id" "$id"
  done
  [ "$n" -le 3 ] || printf 'and %s more active runs in .claude/memokit/runs/\n' "$((n - 3))"
}

# role_block -- point 4.
role_block() {
  local out rc=0 said line missing="" bad=""
  out="$("$BASH" "$BIN_DIR/memokit-roles.sh" list --dir "$root" --tool "$tool" 2>/dev/null)" || rc=$?
  case $rc in
    0|1) ;;
    *) printf 'The role table cannot be read.\n'; return 0 ;;
  esac
  said="$("$BASH" "$BIN_DIR/memokit-roles.sh" list --dir "$root" --tool "$tool" 2>&1 >/dev/null)"
  while IFS= read -r line; do
    case "$line" in
      'missing: '*) missing="${line#missing: }" ;;
      'memokit: '*) bad="$bad$line"$'\n' ;;
    esac
  done <<EOF
$said
EOF
  if [ -z "$out" ] && [ -z "$bad" ]; then
    printf 'no roles chosen for %s: do the role step (%s/procedures/roles.md) before the first subagent.\n' "$tool" "$CORE_DIR"
    return 0
  fi
  if [ -n "$out" ]; then
    printf 'Roles for %s:\n' "$tool"
    printf '%s\n' "$out" | LC_ALL=C awk -F'\t' '{
      line = "- " $1 ": " $2 " " $3
      if ($4 != "-") line = line ", effort " $4
      if ($5 == "1") line = line ", web"
      if ($6 == "0") line = line ", no fallback"
      else if ($6 != "1") line = line ", stand-in " $6
      if ($7 != "-") line = line " (" $7 ")"
      print line }'
    if printf '%s\n' "$out" | LC_ALL=C awk -F'\t' -v tool="$tool" '$2 != tool { other = 1 } END { exit !other }'; then
      printf "A role of another tool runs only as %s/procedures/code/external.md says, never by a command of your own: only memokit's script keeps it out of .env files, secrets/, .git and your home folder.\n" "$CORE_DIR"
    fi
  fi
  [ -z "$bad" ] || printf '%s' "$bad" | LC_ALL=C awk 'NR <= 3'
  [ -z "$missing" ] || printf 'Roles missing for %s: %s. Ask the user before the first subagent.\n' "$tool" "$missing"
}

# rules_block whole|path -- the project's own rules, part of point 5.
rules_block() {
  local f="$root/.claude/memokit/rules.md"
  if [ -L "$root/.claude/memokit" ] || [ -L "$f" ]; then
    printf '.claude/memokit/rules.md is a link: it is not read.\n'
  elif [ ! -e "$f" ]; then
    printf 'No project rules file (.claude/memokit/rules.md).\n'
  elif ! plain "$f" || [ ! -r "$f" ]; then
    printf '.claude/memokit/rules.md exists but could not be read.\n'
  elif ! utf8 "$f"; then
    printf '.claude/memokit/rules.md is not UTF-8. Read this first: %s\n' "$f"
  elif [ "$1" = whole ]; then
    printf 'Project rules from .claude/memokit/rules.md (they add and narrow, never loosen):\n'
    quote < "$f"
  else
    printf "The project's rules are too long for the opening. Read this first: %s\n" "$f"
  fi
}

# read_block -- point 6.
read_block() {
  if [ -f "$root/CLAUDE.md" ]; then
    printf 'Read before working: %s/CLAUDE.md (this tool does not read it by itself).\n' "$root"
  else
    printf 'Read before working: there is no CLAUDE.md in this project.\n'
  fi
  printf 'Procedures (read the whole one before you use it):\n'
  printf -- '- %s/procedures/%s\n' "$CORE_DIR" code/resume.md "$CORE_DIR" code/handoff.md \
    "$CORE_DIR" code/parallel.md "$CORE_DIR" code/triage.md "$CORE_DIR" tools.md "$CORE_DIR" roles.md \
    "$CORE_DIR" code/agent-override.md
  [ "$tool" != codex ] ||
    printf -- '- %s/procedures/code/codex-git.md (read it before the first commit, worktree or merge)\n' "$CORE_DIR"
}

# assemble STATE_MODE RULES_MODE -- the whole opening.
assemble() {
  printf '%s\n%s\n\n%s\n\n%s\n\n%s\n\n%s\n\n%s\n\n%s\n' \
    "$head" "$warn" "$(state_block "$1")" "$runs" "$roles" "$model" "$(rules_block "$2")" "$tail_part"
}

tool="" dir=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$1" in
    --tool) tool="$2" ;;
    --dir) dir="$2" ;;
    *) usage ;;
  esac
  shift 2
done
case "$tool" in codex|antigravity) ;; *) usage ;; esac
[ -n "$dir" ] || usage

# a content project is not a code project, also inside one
if mkc_root "$dir" >/dev/null; then exit 3; fi
root="$(mkc_code_root "$dir")" || exit 3
cfg="$root/.claude/memokit.json"
if [ -L "$root/.claude" ] || [ -L "$cfg" ]; then refuse 'it is a link'; fi
[ -f "$cfg" ] || refuse 'it is not a file'
[ -O "$cfg" ] || refuse 'it belongs to another user'
command -v jq >/dev/null 2>&1 || refuse 'jq is missing'
jq -e -s 'length == 1 and (.[0] | type) == "object"' "$cfg" >/dev/null 2>&1 || refuse 'it is not valid JSON of one object'
fields="$(jq -r '
  def clean: tostring | gsub("[[:cntrl:]]+"; " ") | .[0:80];
  (.project | objects) // {} | "memokit: \(.name // "(no name)" | clean) [\(.tag // "-" | clean)]"' "$cfg" 2>/dev/null)"
[ -n "$fields" ] || fields='memokit: (no name) [-]'
fields="$fields, a code project at $root"
lang="$(jq -r 'if .language == "tr" then "tr" else "en" end' "$cfg" 2>/dev/null)"

head="$(head_block)"
warn="$(warnings)"
runs="$(run_block)"
roles="$(role_block)"
model="$(cat "$CORE_DIR/WORKING-MODEL-CODE.md")"
tail_part="$(read_block)"

# too long: the rules first, then the state, become a path
out="$(assemble whole whole)"
if [ "$(bytes "$out")" -gt "$OPEN_MAX" ]; then out="$(assemble whole path)"; fi
if [ "$(bytes "$out")" -gt "$OPEN_MAX" ]; then out="$(assemble path path)"; fi
printf '%s\n' "$out"
exit 0
