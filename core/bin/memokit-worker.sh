#!/usr/bin/env bash
# External models: what is installed, and one confined, one-shot run of one of them.
# bash 3.2-safe.
#   memokit-worker.sh detect
#   memokit-worker.sh run --tool claude|codex|antigravity --model M --project DIR
#       --brief FILE --report FILE [--job DIR] [--effort E] [--web] [--minutes N]
# The last line of run is one JSON object. Exit: 0 ok, 3 wrong call, 4 tool
# missing or unknown model, 5 usage limit, 6 failed, 7 time limit or interrupted.
# Several functions are only reached through a trap or "run_$tool".
# shellcheck disable=SC2317,SC2329

usage() {
  {
    printf 'usage: memokit-worker.sh detect\n'
    printf '       memokit-worker.sh run --tool claude|codex|antigravity --model M --project DIR\n'
    printf '           --brief FILE --report FILE [--job DIR] [--effort E] [--web] [--minutes N]\n'
  } >&2
}

# A relative or empty PATH entry is the current folder, which a model may write:
# only absolute entries stay. An empty PATH would mean the current folder too.
kept="" rest="$PATH:"
while [ -n "$rest" ]; do
  entry="${rest%%:*}"
  rest="${rest#*:}"
  case "$entry" in /*) kept="$kept${kept:+:}$entry" ;; esac
done
[ -n "$kept" ] || { printf 'memokit-worker: PATH has no absolute entry\n' >&2; exit 3; }
PATH="$kept"
unset kept rest entry

command -v jq >/dev/null 2>&1 || { printf 'memokit-worker: jq is required\n' >&2; exit 3; }

base="" own="" private="" home="" pid="" why="" rc="" logged_to=""
roots=()
tool="" model="" report="" log="" tokens=null start=$SECONDS

# drop DIR -- removes a run folder. The model may have left folders without
# write permission, or a link in the place of one of ours: none is followed.
drop() {
  local d="$1" e
  if [ -L "$d" ]; then rm -f "$d" 2>/dev/null; return 0; fi
  # find cannot enter a folder that has no permission at all
  chmod u+rwx "$d" 2>/dev/null
  # What the model left running may swap folders for links at the paths it was
  # granted: in the job folder, its temp folder and Antigravity's home. Nothing at
  # those paths is walked: each gets a new name first. The name holds this process's pid,
  # because mv follows a link that another cleaner left at a shared name.
  mv -f "$d/job" "$d/gone.$$.job" 2>/dev/null
  mv -f "$d/home" "$d/gone.$$.home" 2>/dev/null
  mv -f "$d/tmp" "$d/gone.$$.tmp" 2>/dev/null
  for e in "$d/own" "$d"/gone.*; do
    [ -L "$e" ] || chmod u+rwx "$e" 2>/dev/null
    find "$e" -type d -exec chmod u+rwx {} \; 2>/dev/null
    # the link to the login keychain goes before the home that holds it
    case "$e" in *.home) if [ ! -L "$e" ] && [ ! -L "$e/Library" ]; then rm -f "$e/Library/Keychains" 2>/dev/null; fi ;; esac
    rm -rf "$e" 2>/dev/null
  done
  rmdir "$d" 2>/dev/null
}
cleanup() {
  trap '' INT QUIT TERM HUP
  [ -z "$base" ] || drop "$base"
}
trap cleanup EXIT
trap 'on_stop int' INT QUIT TERM HUP
trap 'on_stop time' ALRM

# ---- processes -------------------------------------------------------------

# kids PID -- PID's children: pgrep -P; without pgrep (Linux without procps) the
# ppid field of /proc/*/stat (the field after the state, which follows the last
# ") ": a command name may hold one).
kids() {
  local f l
  if command -v pgrep >/dev/null 2>&1; then pgrep -P "$1" 2>/dev/null; return 0; fi
  [ -r /proc/self/stat ] || return 0
  for f in /proc/[0-9]*/stat; do
    l=""; read -r l 2>/dev/null < "$f"
    l="${l##*) }"; l="${l#* }"
    if [ "${l%% *}" = "$1" ]; then l="${f#/proc/}"; printf '%s\n' "${l%/stat}"; fi
  done
  return 0
}

# tree PID -- PID and all its descendants.
tree() {
  local c
  for c in $(kids "$1"); do tree "$c"; done
  printf '%s\n' "$1"
}

# alive PID... -- the model's process group or one of the pids is still there.
alive() {
  local p
  kill -0 -- "-$pid" 2>/dev/null && return 0
  for p in "$@"; do
    if kill -0 "$p" 2>/dev/null; then return 0; fi
  done
  return 1
}

# stop_tree -- ends the model's process group and its descendants. They are
# listed first: a child in a group of its own is out of reach once its parent is gone.
# Signals are ignored from here on: one would kill the subshell that lists them.
# shellcheck disable=SC2086  # one pid per word
stop_tree() {
  local t
  trap '' INT QUIT TERM HUP
  [ -n "$pid" ] || return 0
  t="$(tree "$pid")"
  kill -TERM -- "-$pid" 2>/dev/null
  kill -TERM $t 2>/dev/null
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    alive $t || return 0
    sleep 0.2
  done
  kill -KILL -- "-$pid" 2>/dev/null
  kill -KILL $t 2>/dev/null
  return 0
}

# on_stop int|time -- the first reason wins.
on_stop() {
  trap '' INT QUIT TERM HUP
  [ -z "$why" ] || return 0
  why="$1"
  stop_tree
}

# bounded SECS COMMAND... -- runs COMMAND, with the caller's stdin, stdout and
# stderr, in its own process group for at most SECS seconds, then stops what it
# left running. A child that made its own group and outlived its parent is out of
# reach. Sets rc; why on a stop.
bounded() {
  local secs="$1" watch
  shift
  rc=""
  [ -z "$why" ] || return 0
  set -m
  # descriptors 4 to 9 are the script's own
  "$@" <&0 4<&- 5>&- 6<&- 7>&- 8<&- 9<&- &
  pid=$!
  # The watcher sleeps a second at a time: a sleep it leaves behind, and the
  # descriptors that one holds, lasts no longer than that.
  ( t=$SECONDS; while [ $((SECONDS - t)) -le "$secs" ]; do sleep 1; done; kill -ALRM $$ ) < /dev/null > /dev/null 2>&1 4<&- 5>&- 6<&- 7>&- 8<&- 9<&- &
  watch=$!
  set +m
  # a signal that arrived before pid was known
  [ -z "$why" ] || stop_tree
  wait "$pid" 2>/dev/null
  rc=$?
  # KILL: the watcher has nothing to clean up. By pid too: under load its group
  # may not be there, and wait would then last until the time limit. A watcher
  # that is forking can die while the new child misses the signal; after wait it
  # is gone, so the second signal reaches all it made.
  kill -KILL -- "-$watch" "$watch" 2>/dev/null
  wait "$watch" 2>/dev/null
  kill -KILL -- "-$watch" 2>/dev/null
  if kill -0 -- "-$pid" 2>/dev/null; then stop_tree; fi
  wait "$pid" 2>/dev/null
  pid=""
}

# clean_env TOOL COMMAND... -- execs COMMAND with only the variables a CLI needs:
# no key or token of the caller reaches it.
clean_env() {
  local tool="$1" v keep
  shift
  keep=(GIT_CONFIG_GLOBAL=/dev/null)
  for v in PATH HOME USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TERM TMPDIR; do
    [ -z "${!v+x}" ] || keep[${#keep[@]}]="$v=${!v}"
  done
  case "$tool" in
    codex) [ -z "${CODEX_HOME+x}" ] || keep[${#keep[@]}]="CODEX_HOME=$CODEX_HOME" ;;
    claude) [ -z "${CLAUDE_CONFIG_DIR+x}" ] || keep[${#keep[@]}]="CLAUDE_CONFIG_DIR=$CLAUDE_CONFIG_DIR" ;;
  esac
  exec env -i "${keep[@]}" "$@"
}

# ---- paths and tools -------------------------------------------------------

# real_dir DIR -- sets REPLY to the physical path, final newlines included.
real_dir() {
  REPLY="$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P && printf x)" || return 1
  REPLY="${REPLY%?x}"
}

has_control() {
  local LC_ALL=C
  case "$1" in *[[:cntrl:]]*) return 0 ;; esac
  return 1
}

# rule_char TOOL PATH -- prints the first character of PATH that TOOL's
# permission rules would read as syntax or cannot take.
rule_char() {
  local c path="$2"
  if [ "$1" = codex ]; then
    set -- '[' ']' '{' '}' '*' '?' "\\" '"'
  else
    set -- '(' ')' '[' ']' '{' '}' '*' '?' ',' "\\"
  fi
  for c in "$@"; do
    case "$path" in *"$c"*) printf '%s' "$c"; return 0 ;; esac
  done
  return 1
}

# within PATH DIR -- PATH is DIR or lies in it, by identity: one folder has many
# spellings (letter case, firmlinks).
within() {
  local p="$1"
  while :; do
    [ "$p" -ef "$2" ] && return 0
    [ "$p" != / ] || return 1
    p="${p%/*}"
    p="${p:-/}"
  done
}

# temp_roots -- sets roots to the temp folders there are, each once, as physical
# paths: what the model may neither read nor write, and where no project lies.
temp_roots() {
  local list r seen IFS=:
  roots=()
  if [ -n "${MEMOKIT_TEST_TEMP_ROOTS+x}" ]; then
    # shellcheck disable=SC2206  # one folder per word
    list=($MEMOKIT_TEST_TEMP_ROOTS)
  else
    list=(/tmp /var/tmp "${TMPDIR:-/tmp}")
  fi
  for r in ${list[@]+"${list[@]}"}; do
    real_dir "$r" || continue
    for seen in ${roots[@]+"${roots[@]}"}; do
      [ "$seen" != "$REPLY" ] || continue 2
    done
    roots[${#roots[@]}]="$REPLY"
  done
}

# in_temp DIR -- DIR is one of the temp folders or lies in one.
in_temp() {
  local r
  for r in ${roots[@]+"${roots[@]}"}; do
    if within "$1" "$r"; then return 0; fi
  done
  return 1
}

# private_dir -- sets private to ~/.cache/memokit, a folder of this user only and
# outside the temp folders, where the sandboxed model can neither write nor list.
# The script's own files live there. Uses home.
private_dir() {
  local d="$home/.cache/memokit"
  ( umask 077; mkdir -p "$d" ) 2>/dev/null
  if [ -L "$d" ] || [ ! -d "$d" ] || [ ! -O "$d" ] || ! chmod 700 "$d" || ! real_dir "$d"; then return 1; fi
  private="$REPLY"
  ! in_temp "$private"
}

# run_dir -- sets base to a new folder in private, and own in it for the files
# no tool has a use for. A folder whose run was killed outright is removed first;
# the pid in its name tells.
run_dir() {
  local d p
  for d in "$private"/mk-worker.*; do
    p="${d##*/mk-worker.}"
    p="${p%%.*}"
    case "$p" in ''|*[!0-9]*) continue ;; esac
    kill -0 "$p" 2>/dev/null || drop "$d"
  done
  base="$(mktemp -d "$private/mk-worker.$$.XXXXXX")" || return 1
  own="$base/own"
  mkdir -m 700 "$own" "$base/home" "$base/job" "$base/tmp"
}

# find_tool NAME -- sets REPLY to the absolute path of the CLI: PATH first, then
# the usual install folders. Uses home.
find_tool() {
  local p d IFS=:
  p="$(command -v "$1" 2>/dev/null)"
  if [ -z "$p" ]; then
    for d in ${MEMOKIT_TEST_WORKER_DIRS-$home/.local/bin:/opt/homebrew/bin:/usr/local/bin}; do
      if [ -f "$d/$1" ] && [ -x "$d/$1" ]; then p="$d/$1"; break; fi
    done
  fi
  [ -n "$p" ] || return 1
  REPLY="$p"
}

# too_wide DIR -- reading DIR would open the home folder, the Codex login or a
# folder shared by many programs. Uses home and codex_home.
too_wide() {
  case "$1" in ""|/|/usr|/usr/local|/opt/homebrew|"$home/.local") return 0 ;; esac
  case "$home/" in "$1"/*) return 0 ;; esac
  case "$codex_home/packages/" in "$1"/*) return 0 ;; esac
  case "$home/.codex/packages/" in "$1"/*) return 0 ;; esac
  return 1
}

# codex_install PATH -- follows PATH's links. Sets exe to the real file and
# install to the folder the profile may read: the release (or npm package) folder
# that holds bin/, else the file's own folder.
codex_install() {
  local p="$1" l dir hops=0
  while [ -L "$p" ]; do
    hops=$((hops + 1))
    [ "$hops" -le 20 ] || return 1
    l="$(readlink "$p")" || return 1
    case "$l" in /*) p="$l" ;; *) p="${p%/*}/$l" ;; esac
  done
  real_dir "${p%/*}/" || return 1
  dir="$REPLY"
  exe="$dir/${p##*/}"
  install="$dir"
  # a folder directly in the home folder (~/.cargo) holds more than a release
  if [ "${dir##*/}" = bin ] && [ ! "${dir%/bin}/.." -ef "$home" ]; then install="${dir%/bin}"; fi
  if too_wide "$install"; then install="$dir"; fi
  if too_wide "$install"; then return 1; fi
  return 0
}

# ---- detect ----------------------------------------------------------------

# probe TOOL COMMAND... -- one check of detect; stdout in $own/probe.
probe() {
  local secs=20
  case "${MEMOKIT_TEST_DETECT_SECS:-}" in ''|*[!0-9]*) ;; *) secs="$MEMOKIT_TEST_DETECT_SECS" ;; esac
  bounded "$secs" clean_env "$@" < /dev/null > "$own/probe" 2>/dev/null
  if [ "$why" = int ]; then exit 7; fi
  trap 'on_stop int' INT QUIT TERM HUP
  if [ "$why" = time ]; then rc=1; why=""; fi
  return "$rc"
}

# detect_one claude|codex|antigravity -- prints the tool's JSON object.
detect_one() {
  local name="$1" installed=false version="" logged=false models="" external=true note=""
  [ "$name" != antigravity ] || name=agy
  if find_tool "$name"; then
    local exe="$REPLY"
    installed=true
    if probe "$name" "$exe" --version; then IFS= read -r version < "$own/probe"; fi
    case "$name" in
      claude)
        models='opus sonnet haiku fable'
        if probe "$name" "$exe" auth status; then logged=true; fi ;;
      codex)
        if probe "$name" "$exe" login status; then
          logged=true
          if probe "$name" "$exe" debug models; then
            models="$(jq -r '.models[]? | select(.visibility == "list") | .slug // .id // empty' "$own/probe" 2>/dev/null)"
          fi
        fi ;;
      agy)
        if probe "$name" "$exe" models; then
          logged=true
          models="$(LC_ALL=C awk '$1 ~ /^[a-z0-9][A-Za-z0-9._-]*$/ { print $1 }' "$own/probe")"
        fi ;;
    esac
  fi
  if [ "$name" = agy ] && [ "$(uname -s)" != Darwin ]; then
    external=false
    note='Antigravity as an external model runs on macOS only'
  fi
  printf '%s\n' "$models" | jq -Rsc --argjson installed "$installed" --arg version "$version" \
    --argjson logged "$logged" --argjson external "$external" --arg why "$note" '
    {installed: $installed, version: (if $version == "" then null else $version end), loggedIn: $logged,
     models: [splits("[ \n]+") | select(length > 0)], external: $external}
    + (if $why == "" then {} else {why: $why} end)'
}

cmd_detect() {
  local t
  if ! real_dir "${HOME:-}" || ! { home="$REPLY"; private_dir; } || ! run_dir; then
    printf 'memokit-worker: the private folder under ~/.cache/memokit cannot be used\n' >&2
    exit 6
  fi
  # to files: in a $(...) subshell the time limit would signal the wrong shell
  for t in claude codex antigravity; do detect_one "$t" > "$own/$t.json"; done
  jq -nc --slurpfile claude "$own/claude.json" --slurpfile codex "$own/codex.json" \
    --slurpfile agy "$own/antigravity.json" '{claude: $claude[0], codex: $codex[0], antigravity: $agy[0]}'
  exit 0
}

# ---- run -------------------------------------------------------------------

# finish EXIT MESSAGE -- prints the result line and exits.
finish() {
  local result kept_report="" kept_log=""
  case "$1" in
    0) result='ok' ;; 3) result='usage' ;; 4) result='tool' ;; 5) result='limit' ;; 7) result='time' ;; *) result='failed' ;;
  esac
  [ "$1" -ne 0 ] || kept_report="$report"
  kept_log="$logged_to"
  printf '%s' "$2" | jq -Rsc --arg result "$result" --argjson exit "$1" --arg tool "$tool" --arg model "$model" \
    --argjson seconds "$((SECONDS - start))" --argjson tokens "$tokens" --arg report "$kept_report" --arg log "$kept_log" '
    def path: if . == "" then null else . end;
    {result: $result, exit: $exit, tool: $tool, model: $model, seconds: $seconds, tokens: $tokens,
     report: ($report | path), log: ($log | path), message: .[0:300]}'
  exit "$1"
}

wrong() { usage; finish 3 "$1"; }

# put FILE NAME -- NAME, in the current folder, gets FILE's content by a rename,
# never through a link. The new file is made in the private folder: in NAME's
# folder the model could swap it. -T is GNU's, -h is BSD's "not into a linked
# folder"; from another volume mv copies and may remark on the owner.
put() {
  local tmp
  [ -L "$2" ] || [ ! -d "$2" ] || return 1
  tmp="$(mktemp "$own/put.XXXXXX")" || return 1
  cat "$1" > "$tmp" || return 1
  mv -fT "$tmp" "$2" 2>/dev/null || mv -fh "$tmp" "$2" 2>/dev/null
}

# in_job COMMAND... -- the model process: started in the writable folder, with the
# run's own temp folder.
in_job() {
  local tmp="$base/tmp"
  cd "$job" || exit 1
  export TMPDIR="$tmp"
  # TMPPREFIX is where zsh makes its here-documents
  set -- env "TMPPREFIX=$tmp/zsh" "$@"
  # Claude's own temp folders (not the TMPDIR of its shell, see run_claude); zsh
  # cannot make here-documents there
  if [ "$tool" = claude ]; then
    export SHELL=/bin/bash
    set -- env "CLAUDE_CODE_TMPDIR=$tmp" "$@"
  fi
  case "$tool" in
    codex) export CODEX_HOME="$codex_home" HOME="$base/home" ;;
    antigravity) export HOME="$base/home" ;;
  esac
  clean_env "$tool" "$@"
}

# agy_guard PROJECT LIST -- Antigravity's PreToolUse hook; written into the run's
# private folder and run by agy for every tool call on stdin. Its read_file
# compares the paths of its rules by exact spelling, so the files of LIST
# (NUL-ended) are refused here by what they are, whatever the letter case. agy
# lets a call pass when its hook fails: everything unclear prints a deny.
# read_file also takes URIs and cleans ".." and a final "/" away itself, so its
# Path must be the plain absolute path of a file that exists as it is written,
# under no second key: agy reads keys whatever their letter case. No part of it
# may be a link: $(...) drops a final newline of what a link holds, so the walk
# could judge a neighbour of the file agy opens. Path is walked
# before the other strings: walking many of them can outlast agy's time limit.
agy_guard() {
  local project="$1" from="$2" item p q c n i done_=0 closed=()
  local deny='{"decision":"deny","reason":"closed by memokit"}' allow='{"decision":"allow"}'
  local strict='{"decision":"deny","reason":"memokit: read_file needs the plain absolute path of an existing file, without links; a link can be read with the shell (cat)"}'
  while IFS= read -r -d '' c; do closed[${#closed[@]}]="$c"; done 2>/dev/null < "$from"
  [ "${#closed[@]}" -gt 0 ] || { printf '%s\n' "$deny"; return 0; }
  # "n" the tool, "p" read_file's Path, "s" each string of the arguments,
  # "." when all were read. A NUL would forge an item.
  while IFS= read -r -d '' item; do
    case "$item" in
      nrun_command) printf '%s\n' "$allow"; return 0 ;;
      n?*) continue ;;
      .) done_=1; continue ;;
      s*) p="${item#s}" ;;
      p*)
        p="${item#p}"
        case "$p/" in */./*|*/../*) p="" ;; esac
        case "$p" in /*) ;; *) p="" ;; esac
        # first: the system takes no very long path, so the loop stays short
        [ -e "$p" ] || { printf '%s\n' "$strict"; return 0; }
        q="$p"
        while [ -n "$q" ] && [ ! -L "$q" ]; do q="${q%/*}"; done
        [ -z "$q" ] || { printf '%s\n' "$strict"; return 0; } ;;
      *) break ;;
    esac
    for q in "$p" "$project/$p"; do
      [ -e "$q" ] || continue
      # the physical path: links and ".." lead where the file system says
      n=0
      while [ -L "$q" ] && [ "$n" -lt 40 ]; do
        c="$(readlink "$q")" || break
        case "$c" in /*) q="$c" ;; *) q="${q%/*}/$c" ;; esac
        n=$((n + 1))
      done
      case "$q" in */*) ;; *) q="./$q" ;; esac
      if [ -d "$q" ]; then
        q="$(CDPATH='' cd -P -- "$q" && pwd -P)" || { printf '%s\n' "$deny"; return 0; }
      else
        c="$(CDPATH='' cd -P -- "${q%/*}/" && pwd -P)" || { printf '%s\n' "$deny"; return 0; }
        q="${c%/}/${q##*/}"
      fi
      while [ -n "$q" ]; do
        for ((i = 0; i < ${#closed[@]}; i++)); do
          [ ! "$q" -ef "${closed[i]}" ] || { printf '%s\n' "$deny"; return 0; }
        done
        q="${q%/*}"
      done
    done
  done < <(jq -j 'def whole: if any(explode[]; . == 0) then error("nul") else . end;
    ("n" + (.toolCall.name | if type == "string" then whole else error("name") end),
    (.toolCall.args | if type == "object" then empty else error("args") end),
    (select(.toolCall.name == "read_file") | "p" + (.toolCall.args
      | if [keys[] | select(ascii_downcase == "path")] == ["Path"] and (.Path | type == "string")
        then .Path | whole else "" end)),
    (.toolCall.args | .. | strings | "s" + whole),
    ".") + ([0] | implode)' 2>/dev/null)
  if [ "$done_" = 1 ]; then printf '%s\n' "$allow"; else printf '%s\n' "$deny"; fi
}

# run_codex, run_claude, run_antigravity -- build the call and start it. Uses the
# variables of cmd_run; stdout goes to descriptor 7 and stderr to 5.
run_codex() {
  local fs search=disabled
  [ "$web" -eq 0 ] || search=live
  # secrets and .git (the whole history): the profile denies them
  fs="$(jq -nr --arg install "$install" --arg p "$project" --arg job "$job" --arg tmp "$base/tmp" --argjson roots "$roots_json" '
    {":minimal": "read", ($install): "read", ($p): "read",
     ($p + "/secrets"): "deny", ($p + "/.git"): "deny", ($p + "/.env*"): "deny", ($p + "/**/.env*"): "deny",
     ($job): "write", ($tmp): "write"}
    + ([$roots[] | {key: ., value: "deny"}] | from_entries)
    | "{" + ([to_entries[] | "\(.key | @json)=\(.value | @json)"] | join(",")) + "}"')" ||
    finish 6 'the rules of codex could not be built'
  set -- exec -m "$model"
  [ -z "$effort" ] || set -- "$@" --effort "$effort"
  set -- "$@" --json --web-search "$search" -c 'approval_policy="never"' -c 'default_permissions="memokit"' \
    -c "permissions.memokit.filesystem=$fs" -c permissions.memokit.network.enabled=false \
    --ignore-user-config --ignore-rules --ephemeral --skip-git-repo-check -C "$job" -
  bounded "$secs" in_job "$exe" "$@" <&4 >&7 2>&5
}

run_claude() {
  local settings tools=Read,Grep,Glob,Bash,Write,Edit r writes=() i ch cwd=cwd- c closed=() closed_json
  # The TMPDIR of Claude's shell is /tmp/claude-UID whatever the environment
  # says. Nothing can be read there and only cwd-* written (the shell's own file
  # after each command, without which every command counts as failed), so the
  # shell has no temp folder of its own and works in the job folder. There every
  # name that leaves "cwd-" at one of its letters is closed. Lower case only: the
  # sandbox ignores letter case, so C* would close cwd-* too. It takes no
  # character classes like [a-b]*.
  for r in ${roots[@]+"${roots[@]}"}; do
    if [ "$r" -ef /tmp ]; then
      writes[${#writes[@]}]="$r/claude-$UID/s"
      for i in 0 1 2 3; do
        for ch in {a..z} {0..9} _ . -; do
          [ "$ch" = "${cwd:i:1}" ] || writes[${#writes[@]}]="$r/claude-$UID/${cwd:0:i}$ch*"
        done
      done
    elif ! within "$r" /tmp; then
      writes[${#writes[@]}]="$r"
    fi
  done
  # The home folder is not the only place with people's files (disks, other
  # users' open folders). One that cannot be entered cannot be read either.
  for r in /Users /Volumes /home /mnt /media /srv /root; do
    if real_dir "$r"; then closed[${#closed[@]}]="$REPLY"; fi
  done
  # A tool's login folder holds its login and transcripts. denyRead takes
  # patterns, so its path is checked like those of the temp folders.
  set -- "${logins[@]}"
  while [ $# -gt 0 ]; do
    if [ -n "$3" ] && real_dir "$3" && ! within "$REPLY" "$home"; then
      if c="$(rule_char claude "$REPLY")"; then
        finish 3 "the path of $2 holds '$c', which claude rules cannot take"
      fi
      # the same folder only once
      for r in ${closed[@]+"${closed[@]}"}; do [ ! "$r" -ef "$REPLY" ] || REPLY=""; done
      [ -z "$REPLY" ] || closed[${#closed[@]}]="$REPLY"
    fi
    shift 3
  done
  closed_json="$(jq -nc '$ARGS.positional' --args ${closed[@]+"${closed[@]}"})"
  # secrets and .git (the whole history): the Read deny rules and denyRead; and
  # no git status or commit subjects in the system prompt
  settings="$(jq -nc --arg p "$project" --arg job "$job" --arg tmp "$base/tmp" --argjson roots "$roots_json" --argjson closed "$closed_json" '
    {includeGitInstructions: false, sandbox: {enabled: true, failIfUnavailable: true, autoAllowBashIfSandboxed: true,
       allowUnsandboxedCommands: false,
       filesystem: {denyRead: (["~/", $p + "/secrets", $p + "/.git"] + $roots + $closed), allowRead: [$p, $job, $tmp],
         denyWrite: $ARGS.positional}},
     permissions: {deny: ["Read(/" + $p + "/secrets/**)", "Read(/" + $p + "/.git)", "Read(/" + $p + "/.git/**)", "Read(/" + $p + "/.env*)", "Read(/" + $p + "/**/.env*)"]}}' \
    --args ${writes[@]+"${writes[@]}"})" || finish 6 'the rules of claude could not be built'
  [ "$web" -eq 0 ] || tools="$tools,WebSearch,WebFetch"
  set -- -p --model "$model"
  [ -z "$effort" ] || set -- "$@" --effort "$effort"
  set -- "$@" --output-format json --setting-sources "" --strict-mcp-config --disable-slash-commands \
    --no-session-persistence --permission-mode dontAsk --tools "$tools" \
    --allowed-tools "Read(/$project/**)" "Write(/$job/**)" "Edit(/$job/**)"
  [ "$web" -eq 0 ] || set -- "$@" WebSearch WebFetch
  bounded "$secs" in_job "$exe" "$@" --settings "$settings" <&4 >&7 2>&5
}

run_antigravity() {
  local settings envs=() f
  if ! { mkdir -p "$base/home/Library" "$base/home/.gemini/antigravity-cli" &&
    ln -s "$home/Library/Keychains" "$base/home/Library/Keychains" &&
    jq -nc --arg p "$project" '{trustedWorkspaces: [$p]}' > "$base/home/.gemini/antigravity-cli/settings.json" &&
    jq -Rsc '{event: "user", message: {content: .}}' <&4 > "$own/stdin"; }; then
    finish 6 'the temporary home could not be prepared'
  fi
  # secrets and .git (the whole history): one rule each; and one per .env file
  # anywhere below the project
  while IFS= read -r -d '' f; do
    # measured with agy: a rule whose path holds a star does not stop its shell
    case "$f" in *'*'*) finish 3 "antigravity rules cannot close an .env file with a '*' in its path: $f" ;; esac
    envs[${#envs[@]}]="$f"
  done < <(find "$project" -mindepth 1 \( -name node_modules -o -name .git \) -prune -o -name '.env*' -print0 2>/dev/null)
  # the hook that refuses those files by what they are, see agy_guard
  # shellcheck disable=SC2016  # "$1" "$2" are written into the hook as they are
  if ! { printf '%s\0' "$project/.git" "$project/secrets" ${envs[@]+"${envs[@]}"} > "$own/closed" &&
    { printf '#!/bin/bash\n'; declare -f agy_guard; printf 'agy_guard "$1" "$2"\n'; } > "$own/guard.sh" &&
    mkdir -p "$base/home/.gemini/config" &&
    jq -nc --arg guard "$own/guard.sh" --arg p "$project" --arg list "$own/closed" '
      ([39] | implode) as $a
      | def q: $a + (split($a) | join($a + "\\" + $a + $a)) + $a;
      {memokit: {PreToolUse: [{matcher: "", hooks: [{type: "command", timeout: 20,
        command: "/bin/bash \($guard | q) \($p | q) \($list | q)"}]}]}}' \
      > "$base/home/.gemini/config/hooks.json"; }; then
    finish 6 'the temporary home could not be prepared'
  fi
  settings="$(jq -nc --arg p "$project" --arg job "$job" --argjson web "$web" --argjson roots "$roots_json" '
    {allowNonWorkspaceAccess: false, toolPermission: "proceed-in-sandbox",
     permissions: {
       allow: (["read_file(\($p))", "write_file(\($job))"]
               + (if $web == 1 then ["read_url(*)", "search_web(*)"] else [] end)),
       deny: (["read_file(\($p)/secrets)", "read_file(\($p)/.git)"] + [$roots[] | "read_file(\(.))", "write_file(\(.))"]
              + [$ARGS.positional | sort[] | "read_file(\(.))"])}}' \
    --args ${envs[@]+"${envs[@]}"})" ||
    finish 6 'the rules of antigravity could not be built: there may be too many .env files below the project'
  set -- --input-format stream-json --output-format stream-json --model "$model"
  [ -z "$effort" ] || set -- "$@" --effort "$effort"
  set -- "$@" --mode accept-edits --sandbox --disable-slash-commands --settings "$settings" --print=
  exec 9< "$own/stdin"
  rm -f "$own/stdin"
  bounded "$secs" in_job "$exe" "$@" <&9 >&7 2>&5
}

# read_result -- from $own/out: the final answer to $own/final, the tool's
# own error text to $own/errors, tokens and denied.
# The model's answer never goes to errors.
read_result() {
  jq -Rc 'fromjson? | objects' "$own/out" > "$own/events" 2>/dev/null
  case "$tool" in
    codex)
      jq -j -s '[.[] | select(.type == "item.completed" and .item?.type? == "agent_message")]
        | last | .item.text? // empty | strings' "$own/events" > "$own/final" 2>/dev/null
      jq -r 'select(.type == "error" or .type == "turn.failed" or .item?.type? == "error")
        | (.message? // .error?.message? // .item?.message? // .error? // empty) | strings' \
        "$own/events" > "$own/errors" 2>/dev/null
      # a message of a turn that did not finish is no answer
      jq -e -s '[.[] | .type | select(. == "turn.completed" or . == "turn.failed")] | last == "turn.completed"' \
        "$own/events" > /dev/null 2>&1 || : > "$own/final"
      tokens="$(jq -s '[.[] | select(.type == "turn.completed") | .usage
        | (.input_tokens // 0) + (.output_tokens // 0)] | if length == 0 then null else add end' "$own/events" 2>/dev/null)" ;;
    claude)
      jq -s '[.[] | select(has("is_error"))] | last // {}' "$own/events" > "$own/doc" 2>/dev/null
      jq -j 'if .is_error == false then .result | strings else empty end' "$own/doc" > "$own/final" 2>/dev/null
      jq -r 'if .is_error == true then (.result, .errors[]?) | strings else empty end' "$own/doc" > "$own/errors" 2>/dev/null
      tokens="$(jq 'if .usage then .usage | (.input_tokens // 0) + (.cache_creation_input_tokens // 0)
        + (.cache_read_input_tokens // 0) + (.output_tokens // 0) else null end' "$own/doc" 2>/dev/null)" ;;
    antigravity)
      jq -s '[.[] | select(.result | type == "object")] | last // {}' "$own/events" > "$own/doc" 2>/dev/null
      jq -j 'if .result.status == "SUCCESS" then .result.response | strings else empty end' "$own/doc" > "$own/final" 2>/dev/null
      {
        jq -r 'select(.event == "error" or .type == "error") | (.message? // .error?.message? // .error? // empty) | strings' "$own/events"
        jq -r 'if .result.status != "SUCCESS" then .result | (.error?.message? // .error? // .message? // empty) | strings else empty end' "$own/doc"
      } > "$own/errors" 2>/dev/null
      denied="$(jq -r '(.result.denied_actions // .denied_actions // [])
        | map(if type == "string" then . else tojson end) | join(", ")' "$own/doc" 2>/dev/null)"
      tokens="$(jq '(.result.usage // .usage) | if type != "object" then null
        else .total_tokens // (if .input_tokens then .input_tokens + (.output_tokens // 0) else null end) end' "$own/doc" 2>/dev/null)" ;;
  esac
  case "$tokens" in ''|*[!0-9]*) tokens=null ;; esac
}

# said PATTERN -- the tool's error text or stderr holds it.
said() { cat "$own/errors" "$own/err" 2>/dev/null | LC_ALL=C grep -iE -- "$1" >/dev/null; }

cmd_run() {
  local project="" brief="" job="" effort="" web=0 minutes=60 secs codex_home="" exe="" install=""
  local p c dir rdir name message roots_json denied="" logins=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --web) web=1; shift; continue ;;
      --tool|--model|--project|--brief|--report|--job|--effort|--minutes) ;;
      *) wrong "unknown option: $1" ;;
    esac
    if [ $# -lt 2 ] || [ -z "$2" ]; then wrong "$1 needs a value"; fi
    case "$1" in
      --tool) tool="$2" ;;
      --model) model="$2" ;;
      --project) project="$2" ;;
      --brief) brief="$2" ;;
      --report) report="$2" ;;
      --job) job="$2" ;;
      --effort) effort="$2" ;;
      --minutes) minutes="$2" ;;
    esac
    shift 2
  done
  case "$tool" in claude|codex|antigravity) ;; *) wrong '--tool is claude, codex or antigravity' ;; esac
  if [ -z "$model" ] || [ -z "$project" ] || [ -z "$brief" ] || [ -z "$report" ]; then
    wrong '--model, --project, --brief and --report are required'
  fi
  case "$minutes" in *[!0-9]*) wrong '--minutes is a number above 0' ;; esac
  secs=$((10#$minutes * 60))
  [ "$secs" -gt 0 ] || wrong '--minutes is a number above 0'
  case "${MEMOKIT_TEST_WORKER_SECS:-}" in ''|*[!0-9]*) ;; *) secs="$MEMOKIT_TEST_WORKER_SECS" ;; esac

  for p in "$project" "$job" "$brief" "$report"; do
    ! has_control "$p" || wrong 'a path holds a control character'
  done
  real_dir "$project" || wrong '--project is not a folder'
  project="$REPLY"
  ! has_control "$project" || wrong 'a path holds a control character'
  real_dir "${HOME:-}" || wrong 'HOME is not a folder'
  home="$REPLY"
  # the second test: a volume root that reaches the home folder under its own path
  if within "$home" "$project" || [ "$project$home" -ef "$home" ]; then
    wrong 'the project must not be the home folder or hold it'
  fi
  # the model reads the project: no tool's login may be in it
  # tool, name in the message, folder. An empty variable is no folder: cd in
  # some bashes stays where it is.
  logins=(codex CODEX_HOME "${CODEX_HOME:-}" codex \~/.codex "$home/.codex"
    claude CLAUDE_CONFIG_DIR "${CLAUDE_CONFIG_DIR:-}" claude \~/.claude "$home/.claude"
    antigravity \~/.gemini "$home/.gemini")
  set -- "${logins[@]}"
  while [ $# -gt 0 ]; do
    if [ -n "$3" ] && real_dir "$3" && within "$REPLY" "$project"; then
      wrong "$2, the login folder of $1, must not lie in the project"
    fi
    shift 3
  done
  if [ -n "$job" ]; then
    real_dir "$job" || wrong '--job is not a folder'
    job="$REPLY"
    ! has_control "$job" || wrong 'a path holds a control character'
    [ ! "$job" -ef "$project" ] || wrong '--job must lie inside the project'
    p="$job"
    while [ ! "$p" -ef "$project" ]; do
      case "${p##*/}" in .[gG][iI][tT]) wrong '--job must not lie in .git' ;; esac
      # .git may be a link to a folder of another name
      [ ! "$p" -ef "$project/.git" ] || wrong '--job must not lie in .git'
      [ ! "$p" -ef "$project/secrets" ] || wrong '--job must not lie in secrets'
      p="${p%/*}"
      [ -n "$p" ] || wrong '--job must lie inside the project'
    done
  fi
  # The brief may lie where a model writes: a link there would send any file of
  # the user to the next model. It is opened once and read only through 4.
  [ ! -L "$brief" ] || wrong '--brief is a link'
  if [ ! -f "$brief" ] || [ ! -r "$brief" ]; then wrong '--brief is not a readable file'; fi
  exec 4< "$brief" || wrong '--brief is not a readable file'
  [ ! -L "$brief" ] || wrong '--brief is a link'

  dir=.
  case "$report" in */*) dir="${report%/*}/" ;; esac
  name="${report##*/}"
  case "$name" in ''|.|..) wrong '--report is not a file name' ;; esac
  if ! real_dir "$dir" || [ ! -w "$REPLY" ]; then wrong 'the folder of --report is missing or not writable'; fi
  rdir="$REPLY"
  report="${rdir%/}/$name"
  ! has_control "$report" || wrong 'a path holds a control character'
  if [ -e "$report" ] || [ -L "$report" ]; then wrong "the report exists already: $report"; fi
  log="$report.log"
  if [ -L "$log" ] || { [ -e "$log" ] && [ ! -f "$log" ]; }; then wrong "the log name is taken: $log"; fi

  for p in "$project" "$job"; do
    if c="$(rule_char "$tool" "$p")"; then wrong "a path holds '$c', which $tool permission rules cannot take"; fi
  done
  for p in ${roots[@]+"${roots[@]}"}; do
    if c="$(rule_char "$tool" "$p")"; then wrong "the path of a temp folder holds '$c', which $tool permission rules cannot take"; fi
  done
  if in_temp "$project"; then wrong 'the project must not lie in a temp folder: the model may not read or write there'; fi
  roots_json="$(jq -nc '$ARGS.positional' --args ${roots[@]+"${roots[@]}"})"
  if [ "$tool" = antigravity ]; then
    [ "$(uname -s)" = Darwin ] || finish 4 'Antigravity as an external model runs on macOS only'
  fi

  name="$tool"
  [ "$name" != antigravity ] || name=agy
  find_tool "$name" || finish 4 "$name is not installed"
  exe="$REPLY"
  if [ "$tool" = codex ]; then
    codex_home="${CODEX_HOME:-$home/.codex}"
    if real_dir "$codex_home"; then codex_home="$REPLY"; fi
    codex_install "$exe" || finish 4 "the install folder of codex cannot be opened to the model: $exe"
  fi

  private_dir || finish 6 'the private folder under ~/.cache/memokit cannot be used'
  for p in "$project" "$job"; do
    [ -n "$p" ] || continue
    if within "$p" "$private" || within "$private" "$p"; then
      wrong 'the project and the job must not hold ~/.cache/memokit or lie in it'
    fi
  done
  run_dir || finish 6 'no private folder for the run'
  # the run's job and temp folder go into the rules
  if c="$(rule_char "$tool" "$base")"; then wrong "the private folder's path holds '$c'"; fi
  [ -n "$job" ] || job="$base/job"
  # What the model prints goes to files that have no name by the time it starts,
  # each read through its own descriptor.
  : > "$own/out"; : > "$own/err"
  # shellcheck disable=SC2094  # one descriptor writes, the other reads afterwards
  exec 7> "$own/out" 8< "$own/out" 5> "$own/err" 6< "$own/err"
  rm -f "$own/out" "$own/err"

  "run_$tool"

  if [ -n "$rc" ]; then
    cat <&8 > "$own/out"
    cat <&6 > "$own/err"
    read_result
    # The report's folder may lie in the job folder, and a part of it may be a
    # link now: enter it once, check where this is, and use bare names from here.
    if ! CDPATH='' cd -P -- "$rdir" 2>/dev/null || [ "$(pwd -P && printf x)" != "$rdir"$'\nx' ]; then
      finish 6 'the folder of the report changed during the run: nothing was written'
    fi
    cat "$own/out" "$own/err" > "$own/log"
    if put "$own/log" "./${log##*/}"; then logged_to="$log"; fi
  fi
  case "$why" in
    int) finish 7 'interrupted' ;;
    time) finish 7 "time limit of $secs s reached" ;;
  esac
  if [ "$rc" -eq 0 ] && LC_ALL=C grep '[^[:space:]]' "$own/final" >/dev/null 2>&1; then
    if [ -e "$report" ] || [ -L "$report" ] || ! put "$own/final" "./${report##*/}"; then
      finish 6 "the report could not be written: $report"
    fi
    finish 0 ''
  fi
  message="$(cat "$own/errors" 2>/dev/null)"
  [ -n "$message" ] || message="$(tail -n 5 "$own/err")"
  [ -n "$message" ] || message="no final answer (the tool exited with $rc)"
  if said 'usage limit|rate limit|quota|limit reached|resource_exhausted|hit your .*limit|out of (extra usage|usage credits)|(^|[^0-9.])429([^0-9]|$)'; then finish 5 "$message"; fi
  if said 'unknown model|invalid model|model .*(not found|not supported|does not exist)|not logged in|authentication required|issue with the selected model'; then
    finish 4 "$message"
  fi
  [ -z "$denied" ] || message="no final answer; denied actions: $denied"
  finish 6 "$message"
}

temp_roots
case "${1:-}" in
  detect) [ $# -eq 1 ] || { usage; exit 3; }; cmd_detect ;;
  run) shift; cmd_run "$@" ;;
  *) usage; exit 3 ;;
esac
