#!/usr/bin/env bash
# The saving line of a handoff. bash 3.2-safe.
#   memokit-saving.sh --tool claude|codex|antigravity --session ID --lang tr|en [--external N]
# Over the session's own subagents (a child's child too) it adds up the largest
# context of each minus its first one, and prints one line:
#   2 subagents · about 0.2M tokens of context kept out of this session · this session: 210k
# "This session" is the context of the last call in the session's own file. The
# context of a call is its input, the part that came from the cache included.
# ID is the full session id or its last 12 letters and digits.
# Numbers are cut, never rounded up: whole thousands with k; with M and one
# decimal from 100,000 on for the context kept out and from 1,000,000 on for
# this session. Turkish has a decimal comma.
# N external runs are named by number only; without an own subagent there is no
# line.
# A subagent is: for claude a file agent-a + 16 hex digits + .jsonl under the
# session's subagents/; for codex a spawned thread that names its parent; for
# antigravity a record in subagents/. A call that the session's file holds too
# is a copy, not a subagent's own.
# No estimate: when anything is unclear (no such session or two, no subagent, a
# file that cannot be read, a context that is no count of tokens, a call that
# two subagents hold, a link below the session folder, a broken line that is
# not the last one) nothing is printed and the exit is 0.
# Exit: 0 line or nothing; 2 wrong call. Transcripts are read, never printed.

# byte-wise patterns, the same line under any locale
LC_ALL=C
export LC_ALL

usage() {
  printf 'usage: memokit-saving.sh --tool claude|codex|antigravity --session ID --lang tr|en [--external N]\n' >&2
  exit 2
}

tool="" session="" lang="" external=0
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$1" in
    --tool) tool="$2" ;;
    --session) session="$2" ;;
    --lang) lang="$2" ;;
    --external) external="$2" ;;
    *) usage ;;
  esac
  shift 2
done
case "$tool" in claude|codex|antigravity) ;; *) usage ;; esac
case "$lang" in tr|en) ;; *) usage ;; esac
case "$session" in ''|*[!A-Za-z0-9-]*) usage ;; esac
case "$external" in ''|*[!0-9]*) usage ;; esac
[ "${#external}" -le 6 ] || usage
external=$((10#$external))

# from here on nothing but the line is ever written
exec 2>/dev/null
command -v jq >/dev/null || exit 0
want="${session//-/}"
[ -n "$want" ] || exit 0

# is_session NAME -- NAME (a file or folder name without its end) is of ID.
is_session() {
  local name="${1//[!A-Za-z0-9]/}"
  if [ "${#want}" -lt 12 ]; then [ "$name" = "$want" ]; return; fi
  case "$name" in *"$want") return 0 ;; esac
  return 1
}
safe_id() { case "$1" in ''|*[!A-Za-z0-9-]*) return 1 ;; esac; }
# plain FILE -- a regular file that can be read and is no link.
plain() { [ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ]; }

# The session's own file and, one per line, those of its subagents. Each sets
# main and children, or ends the script.
main=""
children=""
nl=$'\n'
add_child() { plain "$1" || exit 0; children="$children$1$nl"; }

claude_files() {
  local base d f name found=0 dir="" id="" list
  base="$(CDPATH='' cd -P -- "${CLAUDE_CONFIG_DIR:-${HOME:?}/.claude}/projects" && pwd -P)" || exit 0
  for d in "$base"/*/; do
    d="${d%/}"
    [ ! -L "$d" ] || continue
    for f in "$d"/*.jsonl; do
      name="${f##*/}"
      is_session "${name%.jsonl}" || continue
      found=$((found + 1)); main="$f"; dir="$d"; id="${name%.jsonl}"
    done
  done
  [ "$found" -eq 1 ] && plain "$main" || exit 0
  [ ! -L "$dir/$id" ] && [ ! -L "$dir/$id/subagents" ] && [ -d "$dir/$id/subagents" ] || exit 0
  # a folder that cannot be listed, or a link in it, may hide a subagent
  list="$(find "$dir/$id/subagents" \( -type l -o -name 'agent-*.jsonl' \) -print)" || exit 0
  # other agent-*.jsonl files are helpers of the tool itself
  local agent='^agent-a[0-9a-f]{16}\.jsonl$'
  while IFS= read -r f; do
    [ ! -L "$f" ] || exit 0
    [[ "${f##*/}" =~ $agent ]] || continue
    add_child "$f"
  done <<EOF
$list
EOF
}

# shellcheck disable=SC2016  # jq program text
CODEX_TREE='
([1] | implode) as $mark
| reduce inputs as $l ({all: []};
  if $l | startswith($mark) then .f = $l[1:]
  else [$l | fromjson?] as $r
    | if $r == [] then .bad = true
      else .f as $f
        | .all += [$r[0].payload?
            | select([.source | objects | .subagent | objects | .thread_spawn | objects] != [])
            | {f: $f, id: (.id | strings), up: (.parent_thread_id | strings)}]
      end
  end)
| select(.bad | not)
| (.all | group_by(.up) | map({(.[0].up): .}) | add) as $kids
| def down($id): $kids[$id][]? | .f, down(.id);
  down($root)
'

codex_files() {
  local base list f name found=0 root tree
  base="$(CDPATH='' cd -P -- "${CODEX_HOME:-${HOME:?}/.codex}/sessions" && pwd -P)" || exit 0
  list="$(find "$base" \( -type l -o -type f -name 'rollout-*.jsonl' \) -print)" || exit 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ ! -L "$f" ] || exit 0
    name="${f##*/}"
    is_session "${name%.jsonl}" || continue
    found=$((found + 1)); main="$f"
  done <<EOF
$list
EOF
  [ "$found" -eq 1 ] && plain "$main" || exit 0
  root="$(head -n 1 "$main" | jq -Rr 'fromjson? | objects | select(.type == "session_meta") | .payload.id | strings')"
  # only the first record of a rollout says whose child it is
  tree="$(set -o pipefail
    find "$base" -type f -name 'rollout-*.jsonl' -exec awk '
      FNR == 1 { if (index($0, "\"parent_thread_id\"")) { print "\001" FILENAME; print }; nextfile }' {} + |
      jq -nRr --arg root "$root" "$CODEX_TREE")" || exit 0
  while IFS= read -r f; do
    [ -z "$f" ] || add_child "$f"
  done <<EOF
$tree
EOF
}

# ag_log ID -- the transcript of a conversation in ag_base, if it is reached
# without a link.
ag_log() {
  local d="$ag_base/$1"
  [ ! -L "$d" ] && [ ! -L "$d/.system_generated" ] && [ ! -L "$d/.system_generated/logs" ] &&
    plain "$d/.system_generated/logs/transcript.jsonl" || return 1
  printf '%s\n' "$d/.system_generated/logs/transcript.jsonl"
}

antigravity_files() {
  local d f found=0 root="" queue seen id child log sub
  ag_base="$(CDPATH='' cd -P -- "${HOME:?}/.gemini/antigravity-cli/brain" && pwd -P)" || exit 0
  for d in "$ag_base"/*/; do
    d="${d%/}"
    is_session "${d##*/}" || continue
    found=$((found + 1)); root="${d##*/}"
  done
  [ "$found" -eq 1 ] && safe_id "$root" || exit 0
  main="$(ag_log "$root")" || exit 0
  queue="$root" seen=" $root "
  while [ -n "$queue" ]; do
    id="${queue%% *}"
    case "$queue" in *' '*) queue="${queue#* }" ;; *) queue="" ;; esac
    sub="$ag_base/$id/.system_generated/subagents"
    [ ! -L "$ag_base/$id/.system_generated" ] && [ ! -L "$sub" ] || exit 0
    [ -e "$sub" ] || continue
    [ -d "$sub" ] && [ -r "$sub" ] && [ -x "$sub" ] || exit 0
    for f in "$sub"/*.json; do
      [ -e "$f" ] || [ -L "$f" ] || continue
      plain "$f" || exit 0
      child="$(jq -r -s 'if length == 1 then .[0].conversationId | strings else empty end' < "$f")" || exit 0
      safe_id "$child" || exit 0
      case "$seen" in *" $child "*) continue ;; esac
      seen="$seen$child "
      queue="${queue:+$queue }$child"
      log="$(ag_log "$child")" || exit 0
      add_child "$log"
    done
  done
}

case "$tool" in
  claude) claude_files ;;
  codex) codex_files ;;
  *) antigravity_files ;;
esac
[ -n "$children" ] || exit 0

# every file behind a line with the byte 1, the session's own first
feed() {
  local f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '\001\n'
    cat -- "$f"
    printf '\n'
  done <<EOF
$main
$children
EOF
  printf '\001\n'
}

# calls: {k: what tells a call apart, c: its context}; a c that is null is no
# count of tokens. n: the file, 0 the session's own. ids: the file that had a
# call first.
# shellcheck disable=SC2016  # jq program text
SUM='
def total($parts):
  if all($parts[]; type == "number" and . >= 0 and . <= 1e12 and . == floor) then $parts | add else null end;
def calls($n):
  if $tool == "claude" then
    select(.type == "assistant" and ($n > 0 or .isSidechain != true))
    | .message | objects | ((.id | strings) // null) as $k | .usage | objects
    | {k: $k, c: total([.input_tokens, .cache_read_input_tokens // 0, .cache_creation_input_tokens // 0])}
  elif $tool == "codex" then
    select(.type == "event_msg") | .payload | objects | select(.type == "token_count")
    | .info | select(. != null)
    | {k: tojson, c: (try total([.last_token_usage.input_tokens]) catch null)}
  else
    select(.source == "MODEL" and has("input_tokens"))
    | {k: null, c: total([.input_tokens, .cache_read_tokens // 0])}
  end;
([1] | implode) as $mark
| reduce inputs as $l (
  {n: -1, ids: {}, first: null, max: 0, last: null, sum: 0, broken: false, bad: false};
  if $l == $mark then
    (if .n > 0 then
       (if .first == null then .bad = true else .sum += .max - .first end)
     else . end)
    | .n += 1 | .first = null | .max = 0 | .broken = false
  elif $l == "" or $l == "\r" then .
  # a broken line that is followed by another one hides what it held
  elif .broken then .bad = true
  else [$l | fromjson?] as $r
    | if $r == [] then .broken = true
      else reduce ($r[0] | objects) as $o (.;
          .n as $n
          | reduce ($o | calls($n)) as $call (.;
              if $call.c == null then .bad = true
              elif $call.c == 0 then .
              else (if $call.k then .ids[$call.k] // $n else $n end) as $owner
                | if $call.k then .ids[$call.k] = $owner else . end
                | if $n == 0 then .last = $call.c
                  elif $owner == $n then .first = (.first // $call.c) | .max = ([.max, $call.c] | max)
                  elif $owner == 0 then .
                  else .bad = true end
              end))
      end
  end)
| select((.bad | not) and .last != null and .n > 0)
# the last mark closed the last file and counted one more
| "\(.n - 1) \(.sum) \(.last)"
'
result="$(feed | jq -nRr --arg tool "$tool" "$SUM")" || exit 0
read -r count kept now <<EOF
$result
EOF
for n in "$count" "$kept" "$now"; do
  case "$n" in ''|*[!0-9]*) exit 0 ;; esac
done

# amount TOKENS FROM -- with M from FROM on, else whole thousands.
amount() {
  local mark=.
  [ "$lang" = en ] || mark=,
  if [ "$1" -lt "$2" ]; then printf '%sk' "$(($1 / 1000))"; return; fi
  printf '%s%s%sM' "$(($1 / 1000000))" "$mark" "$(($1 % 1000000 / 100000))"
}
kept="$(amount "$kept" 100000)"
now="$(amount "$now" 1000000)"

more=""
if [ "$lang" = tr ]; then
  [ "$external" -eq 0 ] || more=" · $external dış model çalıştırması"
  printf '%s alt ajan · bu oturuma girmeyen yaklaşık %s token · bu oturum: %s%s\n' "$count" "$kept" "$now" "$more"
else
  agents=subagents
  [ "$count" -ne 1 ] || agents=subagent
  if [ "$external" -eq 1 ]; then more=" · 1 external run"
  elif [ "$external" -gt 1 ]; then more=" · $external external runs"
  fi
  printf '%s %s · about %s tokens of context kept out of this session · this session: %s%s\n' \
    "$count" "$agents" "$kept" "$now" "$more"
fi
exit 0
