#!/usr/bin/env bats
load helpers

# The SessionStart additionalContext limit is 10,000 CHARACTERS per hook output.
# Count characters (wc -m) under a UTF-8 locale; bytes would over-count.
setup() {
  MK_UTF8=""
  for l in en_US.UTF-8 C.UTF-8 en_US.utf8 C.utf8; do
    if LC_ALL="$l" locale charmap 2>/dev/null | grep -qx 'UTF-8'; then MK_UTF8="$l"; break; fi
  done
  [ -n "$MK_UTF8" ] || { echo "no UTF-8 locale (tried en_US.UTF-8 C.UTF-8): cannot count characters, so the 10000-character limit would go unchecked"; false; }
}
chars() { LC_ALL="$MK_UTF8" wc -m | tr -d ' '; }
# wm_hook PART [PAYLOAD] [SCRIPT]: through $MK_BASH, never the shebang.
wm_hook() {
  local pl="${2:-}"; [ -n "$pl" ] || pl='{}'
  run "$MK_BASH" -c 'printf "%s" "$3" | "$0" "$1" $2' "$MK_BASH" "${3:-$HOOKS/session-start-wm.sh}" "$1" "$pl"
}

@test "session-start.sh output stays under 10000 characters with a ceiling-size STATE" {
  mk_project '{"version":1,"project":{"name":"Demo","tag":"DMO"},"language":"tr","guardedDirs":["src","tests"],"sessionStart":{"healthScript":"scripts/missing.sh","docs":["docs/A.md — notı","docs/B.md"]}}'
  : > "$PROJ/docs/HISTORY.md"
  { printf '# STATE\n'; i=1; while [ "$i" -lt 150 ]; do printf 'Adım %03d: şğüöçı İĞÜ ab\n' "$i"; i=$((i + 1)); done; } > "$PROJ/docs/STATE.md"
  [ "$(wc -l < "$PROJ/docs/STATE.md")" -le 150 ]
  [ "$(wc -c < "$PROJ/docs/STATE.md")" -le 5120 ]
  [ "$(wc -c < "$PROJ/docs/STATE.md")" -ge 4900 ]
  echo "STATE lines/bytes/chars: $(wc -l < "$PROJ/docs/STATE.md") $(wc -c < "$PROJ/docs/STATE.md") $(chars < "$PROJ/docs/STATE.md")"
  run_hook session-start.sh '{}'
  n="$(ctx | chars)"
  echo "session-start.sh chars: $n"
  [ "$n" -gt 3000 ]
  [ "$n" -le 10000 ]
}

@test "each working-model part is under 10000 characters; the parts add up to the file" {
  mk_project
  wm_hook 1; p1="$(ctx)"; n1="$(printf '%s' "$p1" | chars)"
  wm_hook 2; p2="$(ctx)"; n2="$(printf '%s' "$p2" | chars)"
  echo "part1 chars: $n1, part2 chars: $n2"
  [ "$n1" -le 10000 ]; [ "$n2" -le 10000 ]
  b1="$(printf '%s' "$p1" | sed '1,2d')"; b2="$(printf '%s' "$p2" | sed '1,2d')"
  [ "$(printf '%s\n\n%s' "$b1" "$b2")" = "$(cat "$MK_REPO/WORKING-MODEL.md")" ]
  printf '%s' "$p1" | head -1 | grep -qx '\[memokit WORKING-MODEL 1/2\]'
  printf '%s' "$p1" | sed -n 3p | grep -qx '# memokit working model'
}

@test "the working-model hook prints nothing in an inactive project" {
  mk_project none
  wm_hook 1; [ "$status" -eq 0 ]; [ -z "$output" ]
  wm_hook 2; [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "the working-model hook prints nothing for an unknown part" {
  mk_project
  wm_hook 3; [ "$status" -eq 0 ]; [ -z "$output" ]
  wm_hook "" '{}'; [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "the working-model hook injects on compact too, and survives a missing WORKING-MODEL.md" {
  mk_project
  wm_hook 1 '{"source":"compact"}'
  ctx | grep -q 'WORKING-MODEL 1/2'
  d="$(mktemp -d "${MK_FIXTMP}/plug.XXXXXX")"; mkdir "$d/hooks"
  cp -R "$HOOKS/lib" "$HOOKS/messages" "$HOOKS/session-start-wm.sh" "$d/hooks/"
  wm_hook 1 '{}' "$d/hooks/session-start-wm.sh"
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "worst case with long roles and the roles warning stays under 10000 characters" {
  m="$(printf '%064d' 0)"
  r="\"tool\":\"antigravity\",\"model\":\"$m\",\"effort\":\"$m\",\"web\":true,\"fallback\":false"
  long="$(printf '%0400d' 0)"
  mk_project "{\"version\":1,\"project\":{\"name\":\"Demo\",\"tag\":\"DMO\"},\"language\":\"tr\",\"guardedDirs\":[\"src\",\"tests\"],\"sessionStart\":{\"healthScript\":\"scripts/missing.sh\",\"docs\":[\"docs/A.md — notı\",\"docs/B.md\"]},\"roles\":{\"analyst\":{$r},\"reviewer\":{$r},\"coder\":5,\"x$long\":{},\"y$long\":{}}}"
  : > "$PROJ/docs/HISTORY.md"
  { printf '# STATE\n'; i=1; while [ "$i" -lt 150 ]; do printf 'Adım %03d: şğüöçı İĞÜ ab\n' "$i"; i=$((i + 1)); done; } > "$PROJ/docs/STATE.md"
  run_hook session-start.sh '{}'
  ctx | grep -qF 'memokit.json içindeki'
  ctx | grep -qF -- "- reviewer: antigravity $m"
  n="$(ctx | chars)"
  echo "session-start.sh chars: $n"
  [ "$n" -le 10000 ]
}
