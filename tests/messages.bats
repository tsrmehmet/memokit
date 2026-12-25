#!/usr/bin/env bats
load helpers

keys() { grep -o '^MK_T_[A-Z0-9_]*' "$HOOKS/messages/$1.sh" | sort; }

@test "en and tr define the same keys" {
  diff <(keys en) <(keys tr)
}

@test "every mk_msg call uses a defined key" {
  for k in $(grep -oh 'mk_msg [A-Z0-9_]*' "$HOOKS"/*.sh 2>/dev/null | awk '{print $2}' | sort -u); do
    grep -q "^MK_T_${k}=" "$HOOKS/messages/en.sh" || { echo "missing $k"; false; }
  done
}

@test "templates are safe" {
  for f in en tr; do
    run grep -nE '^MK_T_[A-Z0-9_]*=.*[$`]' "$HOOKS/messages/$f.sh"
    [ "$status" -ne 0 ]
    # _STATIC templates are printed into hand-written JSON: no backslash (hence no \") allowed.
    run grep -nE '^MK_T_[A-Z0-9_]*_STATIC=.*\\' "$HOOKS/messages/$f.sh"
    [ "$status" -ne 0 ]
  done
}

@test "no Turkish text in hook code outside messages" {
  shopt -s nullglob
  local files=("$HOOKS"/*.sh)
  shopt -u nullglob
  output=""
  # Under a C/POSIX locale GNU grep reads the bracket set as bytes (byte A7 of
  # a Turkish letter matches the section sign), so the grep needs a UTF-8
  # locale. Fail, never skip, when the machine has none.
  local loc
  loc="$(locale -a 2>/dev/null | grep -iE '^(C|en_US)\.utf-?8$' | head -n 1)"
  [ -n "$loc" ] || { echo "no UTF-8 locale (C.UTF-8 or en_US.UTF-8) in 'locale -a'"; false; }
  if [ "${#files[@]}" -gt 0 ]; then
    # -Hn (not -n): grep only prints a "file:" prefix when given multiple
    # files. With exactly one hooks/*.sh file, plain -n would omit the
    # filename and the "file:line:" exclusion regex below would never
    # match, silently breaking the comment exclusion. -H forces the prefix
    # regardless of file count.
    run env LC_ALL="$loc" bash -c "grep -Hn '[çğıöşüÇĞİÖŞÜ]' \"\$@\" | grep -v '^[^:]*:[0-9]*:[[:space:]]*#' | grep -v \"matches '\"" _ "${files[@]}"
  fi
  [ -z "$output" ]
}

@test "invalid-config hint gives a reachable recovery path (both guards, both languages)" {
  for lang in tr en; do
    for hook in guard-edit.sh guard-subagent-authority.sh guard-destructive.sh; do
      mk_project "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"DMO\"},\"language\":\"$lang\",\"guardedDirs\":[\"..\"]}"
      run_hook "$hook" "$(bash_payload 'ls' agent-1)"
      [ "$(decision)" = "deny" ] || { echo "$hook/$lang: not denied"; false; }
      r="$(reason)"
      printf '%s' "$r" | grep -qF '.claude/memokit.json' || { echo "$hook/$lang: no config path: $r"; false; }
      printf '%s' "$r" | grep -qF 'MEMOKIT_GUARD_OFF=1' || { echo "$hook/$lang: no kill switch: $r"; false; }
      printf '%s' "$r" | grep -qF '.claude/settings.local.json' || { echo "$hook/$lang: no settings.local.json: $r"; false; }
      lacks "$r" '/memokit:init'
    done
  done
}

@test "session-start invalid-config line does not send the user to /memokit:init" {
  for lang in tr en; do
    lacks "$(grep '^MK_T_SS_CONFIG_INVALID=' "$HOOKS/messages/$lang.sh")" '/memokit:init'
  done
}

@test "branch-switch message agrees with memokit:coder rule 0 (no git checkout -- <path> advice)" {
  for lang in tr en; do
    mk_project "{\"version\":1,\"project\":{\"name\":\"D\",\"tag\":\"DMO\"},\"language\":\"$lang\"}"
    run_hook guard-subagent-authority.sh "$(bash_payload 'git checkout -b other' agent-1)"
    [ "$(decision)" = "deny" ]
    r="$(reason)"
    lacks "$r" 'git checkout -- <path>'
    printf '%s' "$r" | grep -qF 'memokit:coder' || { echo "$lang: no rule reference: $r"; false; }
  done
  grep '^MK_T_GS_BRANCH_SWITCH=' "$HOOKS/messages/en.sh" | grep -qF 'by hand'
  grep '^MK_T_GS_BRANCH_SWITCH=' "$HOOKS/messages/tr.sh" | grep -qF 'elle'
}

@test "CF_STATE text keeps its marker and tells how to read the cache and word a commit message (A5)" {
  grep -q '^MK_T_CF_STATE=.*approval files are blocked' "$HOOKS/messages/en.sh"
  grep -q '^MK_T_CF_STATE=.*Read' "$HOOKS/messages/en.sh"
  grep -q '^MK_T_CF_STATE=.*git commit -F' "$HOOKS/messages/en.sh"
  grep -q '^MK_T_CF_STATE=.*onay dosyalarına dokunan komutlar engellenir' "$HOOKS/messages/tr.sh"
  grep -q '^MK_T_CF_STATE=.*Read' "$HOOKS/messages/tr.sh"
  grep -q '^MK_T_CF_STATE=.*git commit -F' "$HOOKS/messages/tr.sh"
}
@test "0.15.0: no message ties a role to a model or expects a session model" {
  run grep -rE 'SS_NOT_OPUS|\(Sonnet\)|SESSION_MODEL' "$HOOKS"
  [ "$status" -eq 1 ]
}
@test "0.16.0: the graph lines start the helper with bash, in both languages" {
  # a copy of the plugin can lose the exec bit
  for lang in en tr; do
    for k in IR_HINT_GRAPHIFY GR_MISSING GR_NO_MARKER GR_BAD_MARKER GR_STALE; do
      grep "^MK_T_$k=" "$HOOKS/messages/$lang.sh" | grep -qF 'bash %s refresh' || { echo "$lang $k"; false; }
    done
  done
}
@test "0.16.0: the roles warning ends right for reasons that are no bad role" {
  grep '^MK_T_SS_ROLES_BAD=' "$HOOKS/messages/en.sh" | grep -qF 'what is missing or bad is asked again'
  grep '^MK_T_SS_ROLES_BAD=' "$HOOKS/messages/tr.sh" | grep -qF 'eksik ya da hatalı olan yeniden sorulur'
}
