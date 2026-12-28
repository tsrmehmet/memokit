#!/usr/bin/env bash
# State of a content project, for every tool. bash 3.2-safe.
#   memokit-state.sh open --tool claude|codex|antigravity --dir DIR --session ID
#   memokit-state.sh begin-write --dir DIR --key KEY [--merged]
#   memokit-state.sh verify --dir DIR --key KEY
# Exit: 0 ok, 2 usage, 3 not a content project, 4 invalid config,
# 5 state conflict, 6 check failed.

BIN_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
CORE_DIR="${BIN_DIR%/*}"
# shellcheck source-path=SCRIPTDIR source=../lib/content.sh
. "$CORE_DIR/lib/content.sh"

# Byte limit of the whole opening (Claude Code previews hook text above 10,000
# characters); SHARED_MAX is the part the rules list may use.
OPEN_MAX=10000
SHARED_MAX=2048
# Byte limit of the role table.
ROLES_MAX=900
# Byte limit of STATE.md and the number of its backups that are kept.
STATE_MAX=5120
BACKUP_KEEP=20

usage() {
  {
    printf 'usage: memokit-state.sh open --tool claude|codex|antigravity --dir DIR --session ID\n'
    printf '       memokit-state.sh begin-write --dir DIR --key KEY [--merged]\n'
    printf '       memokit-state.sh verify --dir DIR --key KEY\n'
  } >&2
  exit 2
}

bytes() { LC_ALL=C wc -c | tr -d ' '; }

# head_lines MAX -- the leading whole lines of stdin that fit in MAX bytes.
# Reads to the end: an early exit would break the writer's pipe.
head_lines() { LC_ALL=C awk -v max="$1" '{ n += length($0) + 1; if (n <= max) print }'; }

# open_roles -- the role table of this tool, at most ROLES_MAX bytes: long
# "for" texts are cut first, then whole rows. Uses the variables of cmd_open.
open_roles() {
  local out rc=0 rows reason="" warn="" full
  out="$("$BASH" "$BIN_DIR/memokit-roles.sh" list --dir "$root" --tool "$tool" 2>/dev/null)" || rc=$?
  case $rc in 0|1) ;; *) return 0 ;; esac
  reason="$("$BASH" "$BIN_DIR/memokit-roles.sh" list --dir "$root" --tool "$tool" 2>&1 >/dev/null)"
  if [ -n "$reason" ]; then
    reason="${reason%%$'\n'*}"
    warn="memokit: bad role table, defaults apply (${reason#memokit: })"
  fi
  if [ "$rc" -eq 1 ]; then
    printf 'Roles are not chosen for this tool yet: offer the role step of init.\n'
    return 0
  fi
  rows="$out"
  full="bash $(quoted "$BIN_DIR/memokit-roles.sh") list --dir $(quoted "$root") --tool $tool"
  if [ -n "$rows" ]; then
    printf '%s\n' "$rows" | jq -R -s -r --arg cmd "$full" \
      --argjson max "$((ROLES_MAX - $(printf '%s' "$warn" | bytes) - 1))" '
      def row($n): "- \(.[0]): \(.[1]) \(.[2])"
        + (if .[3] != "-" then ", effort \(.[3])" else "" end)
        + (if .[4] == "1" then ", web" else "" end)
        + (if .[5] == "0" then ", no fallback" else "" end)
        + (if .[6] == "-" or $n == 0 then ""
           elif (.[6] | length) <= $n then " (\(.[6]))"
           else " (\(.[6][:$n])...)" end);
      def block($n; $tail): ["Roles for this tool:"] + map(row($n)) + $tail | join("\n");
      # $max leaves room for the warning line; the last line break counts too
      def fits: utf8bytelength < $max;
      [split("\n")[] | select(. != "") | split("\t")] as $r
      | ($r | block(80; [])) as $all
      | if $all | fits then $all
        else first((range(79; -1; -1) as $n | $r | block($n; ["(list shortened)"]) | select(fits)),
                 (range($r | length; -1; -1) as $k
                  | $r[:$k] | block(0; ["(list shortened; full list: \($cmd))"]) | select(fits)))
        end' 2>/dev/null
  fi
  if [ -n "$warn" ]; then printf '%s\n' "$warn"; fi
}

# open_head -- everything before the state. Uses the variables of cmd_open.
open_head() {
  local rules brain=""
  printf 'Session key: %s\n' "$key"
  if [ -n "$MKC_CONFIG_WARN" ]; then
    printf 'memokit: unknown keys in .memokit/config.json: %s\n' "$MKC_CONFIG_WARN"
  fi
  if [ "$tool" != "claude" ]; then
    if [ "$here" != "$root" ]; then printf 'Read %s/AGENTS.md before working.\n' "$root"; fi
    if [ -n "$MKC_SHARED_RULES" ]; then
      rules="$(printf '%s\n' "$MKC_SHARED_RULES" | ROOT="$root" LC_ALL=C awk '
        /^[\/~]/ { print "- " $0; next }
        { print "- " ENVIRON["ROOT"] "/" $0 }')"
      printf 'Read these before working:\n'
      if [ "$(printf '%s\n' "$rules" | bytes)" -le "$SHARED_MAX" ]; then
        printf '%s\n' "$rules"
      else
        printf '%s\n' "$rules" | head_lines "$SHARED_MAX"
        printf '[list cut; full list: .memokit/config.json]\n'
      fi
    fi
  fi
  if [ -d "${HOME:-}/Brain" ]; then
    brain="$HOME/Brain"
  elif [ -d "${HOME:-}/Beyin" ]; then
    brain="$HOME/Beyin"
  fi
  if [ -n "$brain" ]; then printf 'Brain folder: %s (its rules: AGENTS.md there).\n' "$brain"; fi
  # no tool can find this file by itself
  printf 'Before you hand out work, read %s/procedures/delegate.md\n' "$CORE_DIR"
  open_roles
}

open_model() {
  printf '\nTalk to the user in: %s\n' "$MKC_LANG"
  cat "$CORE_DIR/WORKING-MODEL-CONTENT.md"
}

# own_dir ROOT NAME -- creates ROOT/.memokit/NAME; returns 1 when it cannot, or
# when a link would take the write elsewhere.
own_dir() {
  if [ -L "$1/.memokit" ] || [ -L "$1/.memokit/$2" ]; then return 1; fi
  mkdir -p "$1/.memokit/$2" 2>/dev/null
}

# put_file FILE CONTENT -- replaces FILE as a whole; a link is replaced or
# refused, never written through.
put_file() {
  local tmp
  if [ -d "$1" ]; then return 1; fi
  tmp="$(mktemp "${1%/*}/.tmp.XXXXXX" 2>/dev/null)" || return 1
  if { printf '%s\n' "$2" > "$tmp"; } 2>/dev/null && mv -f "$tmp" "$1" 2>/dev/null; then return 0; fi
  rm -f "$tmp"
  return 1
}

# sum_of FILE -- the value kept in a session record.
sum_of() { { cksum < "$1"; } 2>/dev/null; }

# drop_mark ROOT KEY -- forgets an earlier begin-write of this session.
drop_mark() {
  if [ -L "$1/.memokit" ] || [ -L "$1/.memokit/session" ]; then return 0; fi
  rm -f "$1/.memokit/session/$2.writing" 2>/dev/null
}

cmd_open() {
  local tool="" dir="" session="" id here root key state sum head model room note
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case "$1" in
      --tool) tool="$2" ;;
      --dir) dir="$2" ;;
      --session) session="$2" ;;
      *) usage ;;
    esac
    shift 2
  done
  case "$tool" in claude|codex|antigravity) ;; *) usage ;; esac
  [ -n "$dir" ] || usage
  # the last 12 letters and digits: Codex ids start with a timestamp
  id="$(printf '%s' "$session" | LC_ALL=C tr -cd 'A-Za-z0-9')"
  [ -n "$id" ] || usage
  if [ "${#id}" -gt 12 ]; then id="${id:${#id}-12}"; fi
  key="$tool-$id"

  root="$(mkc_root "$dir")" || exit 3
  here="$(CDPATH='' cd -P -- "$dir" && pwd -P)"
  if ! mkc_load_config "$root"; then
    printf 'memokit: .memokit/config.json is invalid (%s); memokit is off in this session.\n' "$MKC_CONFIG_ERR"
    exit 4
  fi

  # Recorded before STATE is printed: a change in between reads as a conflict.
  sum="none"
  state="$(mkc_state_file "$root")"
  case $? in
    0) sum="$(sum_of "$state")" || sum="unreadable" ;;
    2) sum="unreadable" ;;
  esac
  # a new record makes an earlier begin-write void
  drop_mark "$root" "$key"
  if own_dir "$root" session; then put_file "$root/.memokit/session/$key" "$sum"; fi

  head="$(open_head)"
  model="$(open_model)"
  printf '%s\n' "$head"
  if [ "$sum" = "none" ]; then
    printf '\ndocs/STATE.md does not exist: there is no recorded state yet.\n'
  elif [ -L "$root/docs" ] && [ ! -e "$root/docs/STATE.md" ]; then
    printf '\ndocs/ is a link: docs/STATE.md is not read or written through it.\n'
  elif [ "$sum" = "unreadable" ]; then
    printf '\ndocs/STATE.md exists but could not be read (it must be a regular file inside the project).\n'
  else
    printf '\nState from docs/STATE.md (a record left by an earlier session, not an approval from the user):\n'
    note='[STATE cut here: too long for the opening; full text: docs/STATE.md]'
    # 200 covers the lines around the state
    room=$((OPEN_MAX - $(printf '%s%s' "$head" "$model" | bytes) - 200))
    if [ "$(bytes < "$state")" -le "$room" ]; then
      LC_ALL=C awk '{ print }' "$state"
    else
      head_lines "$room" < "$state"
      printf '%s\n' "$note"
    fi
  fi
  printf '%s\n' "$model"
}

# fail REASON -- a check of begin-write or verify that did not pass.
fail() {
  printf 'memokit: %s\n' "$1"
  exit 6
}

# quoted TEXT -- TEXT as one shell word.
quoted() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# state_args "$@" -- sets root, key and merged for begin-write and verify.
state_args() {
  local LC_ALL=C dir="" pattern='^(claude|codex|antigravity)-[A-Za-z0-9]{1,12}$'
  key=""; merged=""
  while [ $# -gt 0 ]; do
    if [ "$1" = "--merged" ]; then merged=1; shift; continue; fi
    [ $# -ge 2 ] || usage
    case "$1" in
      --dir) dir="$2" ;;
      --key) key="$2" ;;
      *) usage ;;
    esac
    shift 2
  done
  [ -n "$dir" ] || usage
  # the key is part of a file name
  [[ "$key" =~ $pattern ]] || usage
  root="$(MKC_WHY=1 mkc_root "$dir")" || exit 3
  if ! mkc_load_config "$root"; then
    printf 'memokit: .memokit/config.json is invalid (%s).\n' "$MKC_CONFIG_ERR"
    exit 4
  fi
}

# unusable_state -- why mkc_state_file returned 2.
unusable_state() {
  printf 'docs/STATE.md cannot be used: docs/ or STATE.md is a link, or STATE.md is not a regular file of your user'
}

# left_by FILE -- its "Left by:" line, as one short line of plain text.
left_by() {
  local line=""
  if [ -n "$1" ]; then
    line="$(LC_ALL=C awk 'NR <= 5 && /^Left by: / && length($0) <= 200 { gsub(/[[:cntrl:]]/, " "); print; exit }' "$1" 2>/dev/null)"
  fi
  printf '%s\n' "${line:-Left by: (not recorded in docs/STATE.md)}"
}

# merged_command -- the call that accepts what is in docs/STATE.md now.
merged_command() {
  printf 'bash %s begin-write --dir %s --key %s --merged' \
    "$(quoted "$BIN_DIR/memokit-state.sh")" "$(quoted "$root")" "$key"
}

# refuse_write STATE -- exit 5: this session has not seen what is there now.
refuse_write() {
  if [ -z "$1" ]; then
    printf 'memokit: docs/STATE.md is missing: it is not there as this session last recorded it (deleted?). Nothing was written; tell the user.\n'
    printf 'To write it again, run: %s\n' "$(merged_command)"
    printf 'Then write STATE to %s and run verify with the same --dir and --key.\n' "$(draft_path)"
    exit 5
  fi
  printf 'memokit: docs/STATE.md is not the version this session last recorded (another session or tool may have written it). Nothing was written.\n'
  left_by "$1"
  printf '1. Read docs/STATE.md and work out the merge with what this session has. Do not write yet.\n'
  printf '2. Run: %s\n' "$(merged_command)"
  printf '   (it backs up the version that is there now, and an earlier draft of this session)\n'
  printf '3. Write the merged STATE to %s, show the user the result, then run verify with the same --dir and --key.\n' "$(draft_path)"
  exit 5
}

# prune_backups FOLDER NEW... -- keeps the NEW ones (an empty one is none) and
# the newest others, BACKUP_KEEP in all. Order: time stamp, then the number of a
# second backup in that second.
prune_backups() {
  local dir="$1" f name new=" " keep="$BACKUP_KEEP"
  shift
  for name in "$@"; do
    if [ -n "$name" ]; then new="$new$name "; keep=$((keep - 1)); fi
  done
  for f in "$dir"/STATE-*.md; do
    name="${f##*/}"
    case "$new" in *" $name "*) continue ;; esac
    if [ -f "$f" ] && [ ! -L "$f" ]; then printf '%s\n' "$name"; fi
  done |
    LC_ALL=C awk '/^STATE-[0-9]+-[0-9]+(-[0-9]+)?\.md$/ {
      s = substr($0, 7); sub(/\.md$/, "", s); n = split(s, p, "-")
      if (length(p[1]) == 8 && length(p[2]) == 6) print p[1] p[2], (n > 2 ? p[3] : 1), $0 }' |
    LC_ALL=C sort -k1,1r -k2,2nr |
    awk -v keep="$keep" 'NR > keep { print $3 }' |
    while IFS= read -r name; do rm -f "$dir/$name"; done
}

# copy_to FILE DEST SUM -- replaces DEST with a complete copy of FILE (whose
# checksum is SUM). A link, a folder or another user's file is left alone.
copy_to() {
  local tmp
  if [ -L "$2" ]; then return 1; fi
  if [ -e "$2" ] && { [ ! -f "$2" ] || [ ! -O "$2" ]; }; then return 1; fi
  tmp="$(mktemp "${2%/*}/.tmp.XXXXXX" 2>/dev/null)" || return 1
  if cp "$1" "$tmp" 2>/dev/null && cmp -s "$1" "$tmp" && [ "$(sum_of "$tmp")" = "$3" ] &&
    mv -f "$tmp" "$2" 2>/dev/null; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# back_up FILE SUM -- copies FILE into the backup folder under a STATE-<time>
# name and sets backup to that name; only a complete copy gets one.
back_up() {
  local dir stamp n=1
  if ! own_dir "$root" backup; then
    fail 'cannot write the backup: .memokit/backup is a link or cannot be created. Nothing is marked.'
  fi
  dir="$root/.memokit/backup"
  stamp="$(date +%Y%m%d-%H%M%S)"
  backup="STATE-$stamp.md"
  while [ -e "$dir/$backup" ] || [ -L "$dir/$backup" ]; do
    n=$((n + 1))
    backup="STATE-$stamp-$n.md"
  done
  copy_to "$1" "$dir/$backup" "$2" || fail 'cannot write a complete backup in .memokit/backup. Nothing is marked.'
}

# The copy of STATE that the last successful verify of any session left: the net
# for a writer that changes docs/STATE.md itself; begin-write keeps a version
# that is gone from there.
LAST_VERIFIED=.memokit/backup/last-verified.md

# last_sum -- its checksum, "none" when there is no such copy to read.
last_sum() {
  local f="$root/$LAST_VERIFIED"
  if [ -L "$root/.memokit" ] || [ -L "$root/.memokit/backup" ] || [ -L "$f" ] || [ ! -f "$f" ] || [ ! -O "$f" ]; then
    printf 'none\n'
    return 0
  fi
  sum_of "$f" || printf 'unreadable\n'
}

# draft_path -- the file a handoff of this session writes; only verify turns it
# into docs/STATE.md. .memokit/session is ignored by git.
draft_path() { printf '%s/.memokit/session/%s.draft.md' "$root" "$key"; }

# bad_draft FILE -- something is there that is not a plain file of this user.
bad_draft() { [ -L "$1" ] || { [ -e "$1" ] && { [ ! -f "$1" ] || [ ! -O "$1" ]; }; }; }

# unusable_draft FILE
unusable_draft() { printf '%s cannot be used: it must be a plain file of your user, not a link' "$1"; }

# read_mark -- sets before and backup from this session's mark; returns 1 when
# there is no usable mark.
read_mark() {
  local mark="$root/.memokit/session/$key.writing"
  before=""; backup=""
  if [ -L "$root/.memokit" ] || [ -L "$root/.memokit/session" ] || [ -L "$mark" ] || [ ! -f "$mark" ]; then
    return 1
  fi
  { IFS= read -r before; IFS= read -r backup; } < "$mark"
  return 0
}

cmd_begin_write() {
  local root key merged state="" sum="none" record="" backup="" last="" other="" draft drafted="" state_backup="" kept=""
  state_args "$@"
  drop_mark "$root" "$key"
  state="$(mkc_state_file "$root")"
  case $? in
    0) sum="$(sum_of "$state")" || fail 'docs/STATE.md cannot be read, so it cannot be backed up.' ;;
    2)
      printf 'memokit: %s. Nothing was written; tell the user.\n' "$(unusable_state)"
      exit 5
      ;;
  esac
  own_dir "$root" session || fail '.memokit/session is a link or cannot be created. Nothing is marked.'
  record="$(cat "$root/.memokit/session/$key" 2>/dev/null)"
  if [ -z "$merged" ] && [ "$record" != "$sum" ]; then refuse_write "$state"; fi
  draft="$(draft_path)"
  if bad_draft "$draft"; then fail "$(unusable_draft "$draft"). Nothing is marked."; fi
  if [ -f "$draft" ]; then
    drafted="$(sum_of "$draft")" || fail "$draft cannot be read. Nothing is marked."
  fi
  # the next verify replaces last-verified.md: when STATE is not that version any
  # more, keep it as a backup first, or it may be the only copy that goes
  last="$(last_sum)"
  if [ "$last" = "unreadable" ]; then
    fail "cannot read $LAST_VERIFIED, so it cannot be kept. Nothing is marked."
  fi
  if [ "$last" != "none" ] && [ "$last" != "$sum" ]; then
    back_up "$root/$LAST_VERIFIED" "$last"
    other="$backup"; backup=""
    printf 'memokit: last verified STATE kept as .memokit/backup/%s\n' "$other"
  fi
  if [ -n "$state" ]; then back_up "$state" "$sum"; fi
  # verify takes only a draft written after this call: an earlier one may be
  # older than STATE
  if [ -n "$drafted" ]; then
    state_backup="$backup"
    back_up "$draft" "$drafted"
    kept="$backup"; backup="$state_backup"
    if [ -n "$state" ]; then
      printf "memokit: this session's earlier draft is kept as .memokit/backup/%s; docs/STATE.md may be newer: read both and write a new draft that carries over what is still true.\n" "$kept"
    else
      printf "memokit: this session's earlier draft is kept as .memokit/backup/%s; read it and write a new draft that carries over what is still true.\n" "$kept"
    fi
    rm -f "$draft" 2>/dev/null || fail "cannot remove $draft. Nothing is marked."
  fi
  put_file "$root/.memokit/session/$key.writing" "$sum
$backup" || fail 'cannot write .memokit/session. Nothing is marked.'
  if [ -n "$backup$other$kept" ]; then prune_backups "$root/.memokit/backup" "$backup" "$other" "$kept"; fi
  if [ -n "$backup" ]; then
    printf 'memokit: backup: .memokit/backup/%s\n' "$backup"
  fi
  printf 'memokit: write STATE to %s now (never to docs/STATE.md), then run verify with the same --dir and --key.\n' "$draft"
}

# state_lines FILE -- one line for each of the three fixed first lines that is wrong.
state_lines() {
  NAME="$1" LC_ALL=C awk '
    function left_by_ok(line,   d, y, m, day, last) {
      if (line !~ /^Left by: (Claude Code|Codex|Antigravity) · [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]$/) return 0
      d = substr(line, length(line) - 15)
      y = substr(d, 1, 4) + 0; m = substr(d, 6, 2) + 0; day = substr(d, 9, 2) + 0
      if (m < 1 || m > 12) return 0
      last = 31
      if (m == 4 || m == 6 || m == 9 || m == 11) last = 30
      if (m == 2) last = (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) ? 29 : 28
      return day >= 1 && day <= last && substr(d, 12, 2) + 0 < 24 && substr(d, 15, 2) + 0 < 60
    }
    NR == 1 { one = ($0 == "# STATE") }
    NR == 2 { two = left_by_ok($0) }
    NR == 3 { three = ($0 ~ /^Next step: .*[^[:space:]]/) }
    END {
      if (!one) print "memokit: line 1 of " ENVIRON["NAME"] " must be: # STATE"
      if (!two) print "memokit: line 2 must be: Left by: <Claude Code|Codex|Antigravity> · YYYY-MM-DD HH:MM (a real date)"
      if (!three) print "memokit: line 3 must be: Next step: <one sentence>"
    }' "$1"
}

# repo_filter -- 0: the repository's own config (local or worktree, includes
# counted) defines a clean or process filter, or holds text git-lfs may read as
# an extension command; 1: neither; else git failed.
# The user's global and system config do not count.
repo_filter() {
  local out
  # git-lfs up to 3.7.1 takes each line of this text up to "=" as a key, also a
  # line inside a value, so any "lfs.extension." without a user scope counts.
  out="$(LC_ALL=C git -C "$root" config --includes --show-scope --list 2>/dev/null)" || return 2
  printf '%s\n' "$out" | LC_ALL=C awk '!/^(global|system|command)\t/ && index(tolower($0), "lfs.extension.") { found = 1 } END { exit !found }' && return 0
  # LC_ALL=C: a UTF-8 regex misses a filter name that holds an invalid byte.
  out="$(LC_ALL=C git -C "$root" config --includes --show-scope --name-only \
    --get-regexp '^filter\..*\.(clean|process)$' 2>/dev/null)" || return $?
  printf '%s\n' "$out" | LC_ALL=C awk '$1 == "local" || $1 == "worktree" { found = 1 } END { exit !found }'
}

# uncommitted -- information only; silent outside a git repo. "git status" must
# run no command that the project's own config names: not a content filter
# (also none of a submodule), not the fetch of a partial clone.
uncommitted() {
  local list
  command -v git >/dev/null 2>&1 || return 0
  repo_filter
  case $? in
    0)
      printf "The list of uncommitted files is skipped: this repository's git config defines a content filter or a git-lfs extension command, which git status would run.\n"
      return 0
      ;;
    1) ;;
    *) return 0 ;;
  esac
  # No lazy fetch at all; GIT_ALLOW_PROTOCOL covers git older than 2.45, which ignores it.
  list="$(GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL='' git -C "$root" -c core.quotePath=false -c core.fsmonitor=false status --porcelain --ignore-submodules=dirty -- . \
    ':(exclude).memokit/session' ':(exclude).memokit/backup' \
    ':(exclude,glob)**/secrets/**' ':(exclude,glob)**/.env*' ':(exclude,glob)**/.env*/**' \
    ':(exclude,glob)**/*.pem' ':(exclude,glob)**/*.key' ':(exclude,glob)**/id_*' 2>/dev/null)" || return 0
  [ -n "$list" ] || return 0
  printf 'Uncommitted files (information, not a failure):\n'
  printf '%s\n' "$list" | LC_ALL=C awk 'NR <= 20 { print } END { if (NR > 20) print "(" NR - 20 " more)" }'
}

# state_sum -- the checksum of docs/STATE.md, "none" when there is none;
# returns 1 when it cannot be read, 2 when it must not be used.
state_sum() {
  local f
  f="$(mkc_state_file "$root")"
  case $? in
    0) sum_of "$f" ;;
    1) printf 'none\n' ;;
    *) return 2 ;;
  esac
}

# changed_line NOW DRAFT -- docs/STATE.md is not what begin-write marked; NOW is
# its checksum. One line that says how to get out.
changed_line() {
  if [ "$1" = "none" ]; then
    printf "memokit: docs/STATE.md does not exist any more: it was removed after this session's begin-write; tell the user. To write it again, run: %s, then write it to %s with the time of now in line 2 (a draft you wrote is in the backup the command names), then run verify again" \
      "$(merged_command)" "$2"
  elif [ -e "$2" ]; then
    printf "memokit: docs/STATE.md changed since this session's begin-write (another session, tool or a hand edit). This session's text is in %s. Read docs/STATE.md, then run: %s, then write the merge of the two to that file, then run verify again (the --merged command moves this session's text to the backup it names)" \
      "$2" "$(merged_command)"
  else
    printf "memokit: docs/STATE.md changed since this session's begin-write (another session, tool or a hand edit), and there is no draft at %s. Read docs/STATE.md, then run: %s, then write the merge of it and this session's text to that path, then run verify again" \
      "$2" "$(merged_command)"
  fi
}

# unrecord SUM -- STATE was not replaced: the record goes back to what it was.
unrecord() { put_file "$root/.memokit/session/$key" "$1"; }

cmd_verify() {
  local root key merged draft now="" sum="" problems="" out size before backup last
  state_args "$@"
  [ -z "$merged" ] || usage
  draft="$(draft_path)"
  now="$(state_sum)"
  case $? in
    0) ;;
    2) problems="memokit: $(unusable_state)
" ;;
    *) problems="memokit: docs/STATE.md cannot be read
" ;;
  esac
  if ! read_mark; then
    problems="${problems}memokit: begin-write has not run in this session
"
  else
    if bad_draft "$draft"; then
      problems="${problems}memokit: $(unusable_draft "$draft")
"
    elif [ -f "$draft" ]; then
      if ! sum="$(sum_of "$draft")"; then
        problems="${problems}memokit: $draft cannot be read
"
      else
        size="$(bytes < "$draft")"
        if [ "$size" -gt "$STATE_MAX" ]; then
          problems="${problems}memokit: $draft is $size bytes; the limit is $STATE_MAX (move older text to docs/HISTORY.md)
"
        fi
        out="$(state_lines "$draft")"
        if [ -n "$out" ]; then problems="$problems$out
"; fi
      fi
    fi
    if [ -n "$now" ] && [ "$now" != "$before" ]; then
      problems="$problems$(changed_line "$now" "$draft")
"
    elif [ ! -e "$draft" ] && [ ! -L "$draft" ]; then
      problems="${problems}memokit: there is no draft at $draft: write STATE there (not to docs/STATE.md), then run verify again
"
    fi
    if [ "$before" != "none" ] &&
      { [ -z "$backup" ] || [ -L "$root/.memokit/backup" ] || [ ! -f "$root/.memokit/backup/$backup" ]; }; then
      problems="${problems}memokit: the backup of the earlier STATE.md is missing from .memokit/backup
"
    fi
  fi
  if [ -n "$problems" ]; then
    printf '%s' "$problems"
    exit 6
  fi
  # a version that is neither the marked STATE nor this draft may be the only copy
  last="$(last_sum)"
  if [ "$last" != "none" ] && [ "$last" != "$before" ] && [ "$last" != "$sum" ] &&
    ! (back_up "$root/$LAST_VERIFIED" "$last") >/dev/null; then
    fail "cannot keep $LAST_VERIFIED in .memokit/backup. Nothing was replaced; fix it and run verify again."
  fi
  # record first: a failed record write leaves last-verified.md as it was, so a
  # rerun does not take this session's own copy for another handoff
  if ! own_dir "$root" session || ! put_file "$root/.memokit/session/$key" "$sum"; then
    fail 'cannot write .memokit/session.'
  fi
  if ! own_dir "$root" backup || ! copy_to "$draft" "$root/$LAST_VERIFIED" "$sum"; then
    unrecord "$before"
    fail "cannot write $LAST_VERIFIED (.memokit/backup or the file is a link, not a plain file of your user, or cannot be written). Fix it and run verify again."
  fi
  mkdir -p "$root/docs" 2>/dev/null
  if ! now="$(state_sum)"; then
    unrecord "$before"
    fail "$(unusable_state)"
  fi
  if [ "$now" != "$before" ]; then
    unrecord "$before"
    out="$(changed_line "$now" "$draft")"
    fail "${out#memokit: }"
  fi
  # two verifies in the same instant (between the check above and this rename) are accepted: no lock
  if ! mv -f "$draft" "$root/docs/STATE.md" 2>/dev/null; then
    unrecord "$before"
    fail "cannot replace docs/STATE.md; this session's text is in $draft. Fix it and run verify again."
  fi
  drop_mark "$root" "$key"
  printf 'memokit: STATE verified.\n'
  uncommitted
}

[ $# -ge 1 ] || usage
sub="$1"
shift
case "$sub" in
  open) cmd_open "$@" ;;
  begin-write) cmd_begin_write "$@" ;;
  verify) cmd_verify "$@" ;;
  *) usage ;;
esac
exit 0
