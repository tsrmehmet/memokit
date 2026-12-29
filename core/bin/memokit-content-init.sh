#!/usr/bin/env bash
# Helper of the content project init. bash 3.2-safe.
#   memokit-content-init.sh inventory DIR
#   memokit-content-init.sh backup DIR FILE...
#   memokit-content-init.sh write-config DIR FILE
#   memokit-content-init.sh scaffold DIR
#   memokit-content-init.sh check-lines DIR BACKUPDIR [DROPPED_FILE]
# Exit: 0 ok, 2 usage or refused, 4 invalid config, 6 check failed.
# Secret and key files are never opened, copied or named.

BIN_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
CORE_DIR="${BIN_DIR%/*}"
# shellcheck source-path=SCRIPTDIR source=../lib/content.sh
. "$CORE_DIR/lib/content.sh"

# Codex and Antigravity cut longer instruction files.
AGENTS_MAX=24000

usage() {
  printf 'usage: memokit-content-init.sh inventory DIR | backup DIR FILE... | write-config DIR FILE | scaffold DIR | check-lines DIR BACKUPDIR [DROPPED_FILE]\n' >&2
  exit 2
}

die() { # die CODE MESSAGE
  printf 'memokit: %s\n' "$2" >&2
  exit "$1"
}

phys() { CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P; }

# is_secret PATH -- a folder or file name on it marks a secret or a key.
is_secret() {
  local p
  p="/$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')/"
  case "$p" in
    */secrets/*|*/.env*|*.pem/*|*.key/*|*/id_*) return 0 ;;
  esac
  return 1
}

home_dir() { if [ -n "${HOME:-}" ]; then phys "$HOME"; fi; }

# code_project DIR -- the rule of mkc_root: .claude/memokit.json on the way up
# (below $HOME) or at the git top level.
code_project() {
  local d="$1" home top
  home="$(home_dir)"
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    case "$home/" in "$d"/*) break ;; esac
    if [ -e "$d/.claude/memokit.json" ]; then return 0; fi
    d="${d%/*}"
  done
  if top="$(mkc_git_top "$1")" && [ -e "$top/.claude/memokit.json" ]; then return 0; fi
  return 1
}

# given_file PATH WHAT -- a file handed in by the caller. Refuses a link and a
# secret, also one reached through a linked folder; sets GIVEN to the physical path.
given_file() {
  local p="$1" d
  if is_secret "$p"; then die 2 "$2 is a secret or key file"; fi
  if [ -L "$p" ] || [ ! -f "$p" ]; then die 2 "$2 is a link or not a regular file"; fi
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  d="$(phys "${p%/*}/")" || die 2 "$2 cannot be read"
  GIVEN="$d/${p##*/}"
  if is_secret "${GIVEN#"$DIR"/}"; then die 2 "$2 is a secret or key file"; fi
}

# write_new SOURCE TARGET -- writes a file that does not exist yet; noclobber
# keeps one that appeared meanwhile, and a failed write leaves nothing behind.
write_new() {
  (
    set -C
    # one open: a second one would overwrite a file renamed onto the target
    { exec 3> "$2"; } 2>/dev/null || exit 1
    cat "$1" >&3 || { rm -f -- "$2"; exit 1; }
  )
}

# no_nul FILE -- awk drops what follows a NUL byte, so such a file cannot be checked.
no_nul() {
  local name="${1#"$bk"/}"
  name="${name#"$DIR"/}"
  if [ ! -r "$1" ]; then die 6 "cannot read $name"; fi
  # both sides only read the file
  # shellcheck disable=SC2094
  if ! LC_ALL=C tr -d '\000' < "$1" | cmp -s - "$1"; then die 6 "$name holds a NUL byte; its lines cannot be checked"; fi
}

# plain_dir PATH -- refuses a link or a non-folder where a folder is written.
plain_dir() {
  if [ -L "$1" ] || { [ -e "$1" ] && [ ! -d "$1" ]; }; then
    die 2 "${1##*/} is a link or not a folder; nothing written"
  fi
}

cmd_inventory() {
  local git=false code=false configured=false sources=0 recommend=content
  local f role d home files parents size
  local found=() above=()
  command -v jq >/dev/null 2>&1 || die 6 "jq is required"
  if mkc_git_top "$DIR" >/dev/null; then
    git=true
    if command -v git >/dev/null 2>&1; then
      # No lazy fetch at all; GIT_ALLOW_PROTOCOL covers git older than 2.45, which ignores it.
      sources="$(GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL='' git -C "$DIR" -c core.fsmonitor=false -c core.quotePath=false ls-files 2>/dev/null |
        LC_ALL=C grep -icE '\.(js|jsx|mjs|cjs|ts|tsx|vue|svelte|html|css|scss|py|go|rs|java|kt|swift|c|h|cc|cpp|hpp|m|mm|cs|rb|php|sh|scala|dart|lua|sql)"?$')"
    fi
  fi
  if code_project "$DIR"; then code=true; fi
  if [ -f "$DIR/.memokit/config.json" ]; then configured=true; fi
  if [ "$git" = true ] && [ "$sources" -gt 0 ]; then recommend=code; fi

  for f in CLAUDE.md AGENTS.md STATE.md LESSONS.md DECISIONS.md HISTORY.md \
    docs/STATE.md docs/LESSONS.md docs/DECISIONS.md docs/HISTORY.md; do
    case "$f" in docs/*) if [ -L "$DIR/docs" ]; then continue; fi ;; esac
    if [ -L "$DIR/$f" ] || [ ! -f "$DIR/$f" ]; then continue; fi
    case "${f##*/}" in
      CLAUDE.md) role=claude ;;
      AGENTS.md) role=agents ;;
      STATE.md) role=state ;;
      LESSONS.md) role=lessons ;;
      DECISIONS.md) role=decisions ;;
      *) role=history ;;
    esac
    found[${#found[@]}]="$f"
    size=null
    if [ -r "$DIR/$f" ]; then size="$(LC_ALL=C wc -c < "$DIR/$f" | tr -d ' ')"; fi
    found[${#found[@]}]="$size"
    found[${#found[@]}]="$role"
  done

  home="$(home_dir)"
  d="${DIR%/*}"
  while [ -n "$d" ]; do
    case "$home/" in "$d"/*) break ;; esac
    for f in CLAUDE.md AGENTS.md; do
      if [ -f "$d/$f" ]; then above[${#above[@]}]="$d/$f"; fi
    done
    d="${d%/*}"
  done

  files="$(jq -nc '[$ARGS.positional | range(0; length; 3) as $i
    | {path: .[$i], bytes: (.[$i + 1] | fromjson), role: .[$i + 2]}]' --args "${found[@]}")"
  parents="$(jq -nc '$ARGS.positional' --args "${above[@]}")"
  jq -n --argjson git "$git" --argjson codeProject "$code" --argjson configured "$configured" \
    --argjson sourceFiles "$sources" --arg recommend "$recommend" \
    --argjson files "$files" --argjson parentRules "$parents" \
    '{git: $git, codeProject: $codeProject, configured: $configured, sourceFiles: $sourceFiles,
      recommend: $recommend, files: $files, parentRules: $parentRules}'
}

# cmd_backup FILE... -- every file is checked before anything is written.
cmd_backup() {
  local f p parent rel n=0 base dest try
  local rels=()
  [ $# -ge 1 ] || usage
  for f in "$@"; do
    n=$((n + 1))
    case "$f" in /*) p="$f" ;; *) p="$DIR/$f" ;; esac
    if is_secret "$f"; then die 2 "file $n is a secret or key file; nothing copied"; fi
    if [ -L "$p" ] || [ ! -f "$p" ]; then die 2 "file $n is a link or not a regular file; nothing copied"; fi
    parent="$(phys "${p%/*}")" || die 2 "file $n cannot be read; nothing copied"
    case "$parent/" in "$DIR"/*) ;; *) die 2 "file $n is outside the project; nothing copied" ;; esac
    rel="$parent/${p##*/}"
    rel="${rel#"$DIR"/}"
    if is_secret "$rel"; then die 2 "file $n is a secret or key file; nothing copied"; fi
    if [ ! -r "$p" ]; then die 6 "file $n cannot be read; nothing copied"; fi
    rels[${#rels[@]}]="$rel"
  done

  plain_dir "$DIR/.memokit"
  plain_dir "$DIR/.memokit/backup"
  mkdir -p "$DIR/.memokit/backup" || die 6 "cannot create .memokit/backup"
  base="$DIR/.memokit/backup/init-$(date +%Y%m%d-%H%M%S)"
  dest="$base"
  try=1
  until mkdir "$dest" 2>/dev/null; do
    try=$((try + 1))
    [ "$try" -le 100 ] || die 6 "cannot create a backup folder"
    dest="$base-$try"
  done
  for rel in "${rels[@]}"; do
    # named twice: a second copy onto a read-only file would fail
    if [ -e "$dest/$rel" ]; then continue; fi
    mkdir -p "$(dirname -- "$dest/$rel")" || die 6 "backup failed in $dest"
    cp -p "$DIR/$rel" "$dest/$rel" || die 6 "backup failed in $dest"
  done
  printf '%s\n' "$dest"
}

cmd_write_config() {
  local src="$1" out target="$DIR/.memokit/config.json"
  given_file "$src" "the source file"
  if code_project "$DIR"; then die 2 "this is a code project (.claude/memokit.json)"; fi
  case "$(home_dir)/" in "${DIR%/}"/*) die 2 "the home folder and above cannot be a content project" ;; esac
  plain_dir "$DIR/.memokit"
  if [ -e "$target" ] || [ -L "$target" ]; then die 2 ".memokit/config.json exists; it is not overwritten"; fi

  command -v jq >/dev/null 2>&1 || die 4 "jq is required"
  jq -e -s 'length == 1' "$src" >/dev/null 2>&1 || die 4 "invalid config (parse)"
  out="$(jq -r -f "$CORE_DIR/lib/config-content.jq" "$src" 2>/dev/null)" || out=""
  case "$out" in
    "MKC_CONFIG_ERR=''"*) ;;
    MKC_CONFIG_ERR=*) die 4 "invalid config (${out#MKC_CONFIG_ERR=})" ;;
    *) die 4 "invalid config (parse)" ;;
  esac

  mkdir -p "$DIR/.memokit" || die 6 "cannot create .memokit"
  write_new "$src" "$target" || die 6 "cannot write .memokit/config.json"
  mkc_load_config "$DIR" || die 4 "invalid config ($MKC_CONFIG_ERR)"
  if [ -n "$MKC_CONFIG_WARN" ]; then printf 'unknown keys: %s\n' "$MKC_CONFIG_WARN"; fi
  printf 'created .memokit/config.json\n'
}

# create SOURCE NAME -- copies SOURCE to DIR/NAME unless something is there.
create() {
  if [ -e "$DIR/$2" ] || [ -L "$DIR/$2" ]; then
    printf 'kept %s\n' "$2"
    return
  fi
  write_new "$1" "$DIR/$2" || die 6 "cannot write $2"
  printf 'created %s\n' "$2"
}

# orchestrator_block -- the rules block in AGENTS.md, once there is a config.
orchestrator_block() {
  local said
  [ -f "$DIR/.memokit/config.json" ] || return 0
  if [ -L "$DIR/AGENTS.md" ]; then
    printf 'AGENTS.md is a link: the orchestrator block was not added\n'
    return 0
  fi
  said="$("$BASH" "$BIN_DIR/memokit-roles.sh" block --dir "$DIR")" ||
    die 6 'the orchestrator block could not be put into AGENTS.md'
  printf '%s the orchestrator block in AGENTS.md\n' "$said"
}

# has_files DIR -- DIR holds an entry whose name does not begin with a dot.
has_files() {
  local f
  for f in "$1"/*; do
    if [ -e "$f" ] || [ -L "$f" ]; then return 0; fi
  done
  return 1
}

cmd_scaffold() {
  local f line added=0 ignore="$DIR/.memokit/.gitignore"
  if code_project "$DIR"; then die 2 "this is a code project (.claude/memokit.json)"; fi
  plain_dir "$DIR/docs"
  plain_dir "$DIR/.memokit"
  mkdir -p "$DIR/docs" "$DIR/.memokit" || die 6 "cannot create the folders"
  for f in AGENTS.md CLAUDE.md; do create "$CORE_DIR/templates/$f" "$f"; done
  for f in STATE.md HISTORY.md DECISIONS.md LESSONS.md; do
    # no index over a docs/decisions/ that already holds files (records.md, "Which form")
    if [ "$f" = DECISIONS.md ] && [ ! -e "$DIR/docs/$f" ] && has_files "$DIR/docs/decisions"; then
      printf 'kept docs/decisions/ (no index written)\n'
      continue
    fi
    create "$CORE_DIR/templates/$f" "docs/$f"
  done

  if [ ! -e "$ignore" ] && [ ! -L "$ignore" ]; then
    printf 'backup/\nsession/\nwork/\n' | write_new - "$ignore" || die 6 "cannot write .memokit/.gitignore"
    printf 'created .memokit/.gitignore\n'
    return
  fi
  if [ -f "$ignore" ] && [ ! -L "$ignore" ]; then
    for line in backup/ session/ work/; do
      if grep -qxF -- "$line" "$ignore"; then continue; fi
      # the last line may lack its newline
      if [ -n "$(tail -c 1 "$ignore")" ]; then
        printf '\n' >> "$ignore" || die 6 "cannot write .memokit/.gitignore"
      fi
      printf '%s\n' "$line" >> "$ignore" || die 6 "cannot write .memokit/.gitignore"
      added=1
    done
  fi
  if [ "$added" -eq 1 ]; then
    printf 'updated .memokit/.gitignore\n'
  else
    printf 'kept .memokit/.gitignore\n'
  fi
}

# cmd_check_lines BACKUPDIR [DROPPED_FILE]
cmd_check_lines() {
  local bk dropped="${2:-}" d f rc=0 size
  local kept=() old=()
  case "$1" in /*) bk="$1" ;; *) bk="$DIR/$1" ;; esac
  bk="$(phys "$bk")" || die 2 "the backup folder does not exist"
  case "$bk" in "$DIR"/.memokit/backup/*) ;; *) die 2 "not a folder under .memokit/backup" ;; esac
  if [ -n "$dropped" ]; then
    given_file "$dropped" "the dropped-lines file"
    # a file of a backup would make the check pass by itself
    d="${GIVEN%/*}"
    while [ -n "$d" ]; do
      if [ "$d" -ef "$DIR/.memokit/backup" ]; then die 2 "the dropped-lines file is inside a backup"; fi
      d="${d%/*}"
    done
    kept[0]="$GIVEN"
  fi

  # find lists regular files only: links are not followed. An empty record,
  # which find never prints, marks its failure.
  while IFS= read -r -d '' f; do
    if [ -z "$f" ]; then die 6 "cannot read all of the backup folder"; fi
    if is_secret "${f#"$bk"/}"; then continue; fi
    old[${#old[@]}]="$f"
  done < <(find "$bk" -type f -print0 || printf '\0')
  [ "${#old[@]}" -gt 0 ] || die 2 "the backup folder holds no files"

  for f in "$DIR/AGENTS.md" "$DIR/CLAUDE.md"; do
    if [ -f "$f" ] && [ ! -L "$f" ]; then kept[${#kept[@]}]="$f"; fi
  done
  if [ -d "$DIR/docs" ] && [ ! -L "$DIR/docs" ]; then
    while IFS= read -r -d '' f; do
      if [ -z "$f" ]; then die 6 "cannot read all of docs/"; fi
      if is_secret "${f#"$DIR"/}"; then continue; fi
      kept[${#kept[@]}]="$f"
    done < <(find "$DIR/docs" -type d -iname secrets -prune -o -type f -name '*.md' -print0 || printf '\0')
  fi

  for f in "${kept[@]}" "${old[@]}"; do no_nul "$f"; done

  # one pass: first the lines that are kept, then the old ones
  PFX="$bk/" LC_ALL=C awk '
    {
      if (FNR == 1) sub(/^\357\273\277/, "")
      sub(/^[ \t\r]+/, ""); sub(/[ \t\r]+$/, "")
      if ($0 == "") next
      if (!old) { seen[$0] = 1; next }
      if ($0 in seen) next
      seen[$0] = 1; lost = 1
      print substr(FILENAME, length(ENVIRON["PFX"]) + 1) ":" FNR ": " $0
    }
    END { if (lost) exit 6 }
  ' old=0 "${kept[@]}" old=1 "${old[@]}" || rc=6

  if [ -f "$DIR/AGENTS.md" ]; then
    size="$(LC_ALL=C wc -c < "$DIR/AGENTS.md" | tr -d ' ')"
    if [ "$size" -gt "$AGENTS_MAX" ]; then
      printf 'AGENTS.md is %s bytes; the limit is %s\n' "$size" "$AGENTS_MAX"
      rc=6
    fi
  fi
  return "$rc"
}

[ $# -ge 2 ] || usage
sub="$1"
DIR="$(phys "$2")" || die 2 "the folder does not exist"
shift 2
case "$sub" in
  inventory) [ $# -eq 0 ] || usage; cmd_inventory ;;
  backup) cmd_backup "$@" ;;
  write-config) [ $# -eq 1 ] || usage; cmd_write_config "$1" ;;
  scaffold) [ $# -eq 0 ] || usage; cmd_scaffold && orchestrator_block ;;
  check-lines) [ $# -eq 1 ] || [ $# -eq 2 ] || usage; cmd_check_lines "$@" ;;
  *) usage ;;
esac
