#!/usr/bin/env bats
load helpers

@test "silent without config" {
  mk_project none
  run_hook guard-subagent-authority.sh "$(bash_payload 'git push' agent-1)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
@test "subagent push denied" {
  mk_project
  run_hook guard-subagent-authority.sh "$(bash_payload 'git push origin main' agent-1)"
  [ "$(decision)" = "deny" ]; reason | grep -q 'PUSH'
}
@test "main session push allowed" {
  mk_project
  run_hook guard-subagent-authority.sh "$(bash_payload 'git push origin main')"
  [ "$status" -eq 0 ]
  [ "$(decision)" = "allow" ]
}
@test "subagent delegation denied for Agent, Task and SendMessage" {
  mk_project
  for t in Agent Task SendMessage; do
    run_hook guard-subagent-authority.sh "$(tool_payload "$t" agent-1)"
    [ "$(decision)" = "deny" ]
  done
}
@test "subagent commit, rebase, reset, remote delete denied" {
  mk_project
  for c in 'git commit -m x' 'git rebase main' 'git reset HEAD~1' 'git push --delete origin x' 'git checkout -b other'; do
    run_hook guard-subagent-authority.sh "$(bash_payload "$c" agent-1)"
    [ "$(decision)" = "deny" ] || { echo "allowed: $c"; false; }
  done
}
@test "subagent read-only git allowed, single-file restore allowed" {
  mk_project
  for c in 'git status' 'git diff --stat' 'git log --oneline -3' 'git checkout -- src/a.cs'; do
    run_hook guard-subagent-authority.sh "$(bash_payload "$c" agent-1)"
    [ "$status" -eq 0 ] || { echo "nonzero status: $c"; false; }
    [ "$(decision)" = "allow" ] || { echo "denied: $c"; false; }
  done
}
@test "empty stdin denied" {
  mk_project
  run_hook guard-subagent-authority.sh ""
  [ "$(decision)" = "deny" ]
}
@test "messages reference memokit:coder, never coder.md" {
  mk_project
  run_hook guard-subagent-authority.sh "$(bash_payload 'git push' agent-1)"
  reason | grep -q 'memokit:coder'
  lacks "$(reason)" 'coder.md'
}
@test "english messages when language en" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en"}'
  run_hook guard-subagent-authority.sh "$(bash_payload 'git push origin main' agent-1)"
  [ "$(decision)" = "deny" ]
  reason | grep -q 'may NOT push'
}
@test "commit message with quotes, backslash and percent literals still yields valid json and denies" {
  mk_project
  cmd='git commit -m "it'"'"'s \"q\" \\ %s %n"'
  run_hook guard-subagent-authority.sh "$(bash_payload "$cmd" agent-1)"
  [ "$(decision)" = "deny" ]
  printf '%s' "$output" | jq -e . >/dev/null
}
@test "invalid json payload denied" {
  mk_project
  run_hook guard-subagent-authority.sh "not json"
  [ "$(decision)" = "deny" ]
}
sub_denied() { # $1 command, $2 reason fragment (optional)
  mk_project
  run_hook guard-subagent-authority.sh "$(bash_payload "$1" agent-1)"
  [ "$(decision)" = "deny" ] || { echo "allowed: $1"; false; }
  if [ -n "${2:-}" ]; then reason | grep -q -- "$2" || { echo "reason lacks '$2': $(reason)"; false; }; fi
}
sub_allowed() { # $1 command
  mk_project
  run_hook guard-subagent-authority.sh "$(bash_payload "$1" agent-1)"
  [ "$status" -eq 0 ] || { echo "nonzero status: $1"; false; }
  [ "$(decision)" = "allow" ] || { echo "denied: $1"; false; }
}
@test "subagent git revert denied" { sub_denied 'git revert HEAD' 'revert'; }
@test "subagent git pull denied" { sub_denied 'git pull' 'pull'; }
@test "subagent git pull --rebase denied" { sub_denied 'git pull --rebase' 'pull'; }
@test "subagent git am denied" { sub_denied 'git am < x.patch' 'git am'; }
@test "subagent gh pr merge denied" { sub_denied 'gh pr merge 1' 'gh pr merge'; }
@test "subagent gh pr merge with repo flag and path-qualified gh denied" { sub_denied '/usr/local/bin/gh pr merge 1 --squash -R o/r'; }
@test "subagent git branch -f denied" { sub_denied 'git branch -f main HEAD~3' 'branch'; }
@test "subagent git branch --force denied" { sub_denied 'git branch --force main HEAD~3'; }
@test "subagent git branch -M denied" { sub_denied 'git branch -M x'; }
@test "subagent git branch -m denied" { sub_denied 'git branch -m old new'; }
@test "subagent git branch --move denied" { sub_denied 'git branch --move old new'; }
@test "subagent git filter-branch denied" { sub_denied 'git filter-branch --tree-filter x HEAD' 'filter-branch'; }
@test "subagent git commit-tree denied" { sub_denied 'git commit-tree HEAD^{tree} -m x' 'commit-tree'; }
@test "subagent env -i git commit denied" { sub_denied 'env -i git commit -m x' 'COMMIT'; }
@test "subagent env -u VAR git commit denied" { sub_denied 'env -u HOME git commit -m x'; }
@test "subagent env with flags and assignment then git push denied" { sub_denied 'env -i PATH=/usr/bin git push'; }
@test "subagent git --git-dir <dir> commit (separated form) denied" { sub_denied 'git --git-dir .git commit -m x' 'COMMIT'; }
@test "subagent git --work-tree <dir> commit (separated form) denied" { sub_denied 'git --work-tree . commit -m x'; }
@test "subagent read-only: git branch allowed" { sub_allowed 'git branch'; }
@test "subagent read-only: git branch -a allowed" { sub_allowed 'git branch -a'; }
@test "subagent read-only: gh pr view allowed" { sub_allowed 'gh pr view 1'; }
@test "subagent read-only: git log allowed" { sub_allowed 'git log'; }
@test "subagent read-only: env -i git status allowed" { sub_allowed 'env -i git status'; }
@test "subagent read-only: git --git-dir .git log allowed" { sub_allowed 'git --git-dir .git log'; }

@test "keywords and wrappers before git are skipped" {
  sub_denied 'if true; then git push; fi' 'PUSH'
  sub_denied 'for f in a; do git commit -m x; done' 'COMMIT'
  sub_denied '! git stash' 'stash'
  sub_denied 'sudo git reset' 'reset'
  sub_denied 'xargs git clean' 'clean'
}
@test "a shell -c text is judged once" {
  sub_denied 'bash -c "git push origin x"' 'PUSH'
  sub_allowed "sh -c 'git status'"
}
@test "the deleted gates are gone" {
  for c in 'ls .claude/memokit.json' 'grep -n session-start.sh hooks/hooks.json' 'rm src/a.txt' 'mv src/a src/b' 'cat ~/.claude/settings.json' 'x=ls; $x'; do
    sub_allowed "$c"
  done
}
@test "file tools are not judged by this hook" {
  mk_project
  run_hook guard-subagent-authority.sh "$(write_payload "$PROJ/.claude/memokit.json" agent-1)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
@test "main session is never judged" {
  mk_project
  run_hook guard-subagent-authority.sh "$(bash_payload 'git push -f origin main')"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# The glob command word is expanded and judged (as git/gh when DIR/git or
# DIR/gh exists) against the payload cwd and every literal cd/pushd target.
sub_denied_with() { # KEY CMD (the project already exists)
  run_hook guard-subagent-authority.sh "$(bash_payload "$2" agent-1)"
  [ "$(decision)" = "deny" ] || { echo "allowed: $2"; false; }
  reason | grep -q "$1" || { echo "wrong reason: $(reason)"; false; }
}
glob_fixture() { # builds $d with bin/git, bin/gh and a project-relative g/bin/git
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en"}'
  d="$BATS_TEST_TMPDIR/g"
  mkdir -p "$d/bin" "$d/nomatch" "$PROJ/g/bin" "$PROJ/src/sub"
  mkdir -p "$PROJ/sp ace/bin"
  for f in "$d/bin/git" "$d/bin/gh" "$PROJ/g/bin/git" "$PROJ/sp ace/bin/git"; do printf '#!/bin/sh\n' > "$f"; chmod +x "$f"; done
  case "$d" in *[*?[]*) skip "temp path holds a glob character" ;; esac
}
@test "a glob command word is expanded and judged as git or gh" {
  local d c f
  glob_fixture
  for c in "$d/bin/g?t commit -m x" "$d/*/git push" "cd $d && bin/g[i]t commit -m x"; do
    sub_denied_with 'may NOT' "$c"
  done
  run_hook guard-subagent-authority.sh "$(jq -nc --arg c 'b*/gi? commit -m x' --arg cwd "$d" '{tool_name:"Bash",tool_input:{command:$c},cwd:$cwd,agent_id:"a1"}')"
  [ "$(decision)" = "deny" ] || { echo "relative glob allowed"; false; }
  reason | grep -q 'may NOT commit' || { echo "wrong reason: $(reason)"; false; }
  sub_denied_with 'merge a pull request' "$d/bin/g? pr merge 1"
  if [ -x /usr/bin/git ]; then
    for c in '/usr/bin/g?t commit -m x' '/usr/*/git push'; do sub_denied_with 'may NOT' "$c"; done
  fi
  run_hook guard-subagent-authority.sh "$(bash_payload "$d/nomatch/g?t commit -m x" agent-1)"
  [ "$(decision)" = "allow" ]
}
@test "a glob command word is judged against every cd target" {
  local d c f
  glob_fixture
  for c in 'cd g && bin/g[i]t commit -m x' 'cd g/bin && ./gi? push' 'cd g; b*/gi? commit -m x' \
    'pushd g && bin/g?t push' 'cd g* && bin/gi? push' 'cd -P g && bin/g?t push' '(cd g && bin/g?t push)' \
    'cd g
./bin/g?t push' 'cd $CLAUDE_PROJECT_DIR/g && bin/g?t push' 'cd src/sub && ../../g/bin/g?t push' \
    'cd "g" && bin/g?t push' 'if true; then cd g && bin/g?t push; fi' \
    "cd $PROJ/g && bin/g?t push" 'cd "sp ace" && bin/g?t push'; do
    sub_denied_with 'may NOT' "$c"
  done
  run_hook guard-subagent-authority.sh "$(bash_payload 'cd src && bin/g?t push' agent-1)"
  [ "$(decision)" = "allow" ]
}

# --- 0.10.0 (spec D): the config snapshot decides when the live file is gone --
# sid_payload JSON SID -- the payload with a session id added.
sid_payload() { printf '%s' "$1" | jq -c --arg s "$2" '. + {session_id:$s}'; }
# start_session SID -- session-start.sh as the main session: writes the snapshot.
start_session() {
  run_hook session-start.sh "$(jq -nc --arg s "$1" --arg c "$PROJ" '{session_id:$s,cwd:$c,source:"startup"}')"
  [ "$status" -eq 0 ]
  snap="$(ls "$TMPDIR"/memokit-*-careful-config-"$1")"
}

@test "subagent with deleted live config is judged by the snapshot" {
  mk_project
  start_session s1
  rm -f "$PROJ/.claude/memokit.json"
  run_hook guard-subagent-authority.sh "$(sid_payload "$(bash_payload 'git push origin main' agent-1)" s1)"
  [ "$(decision)" = "deny" ]; reason | grep -q 'PUSH'
  run_hook guard-subagent-authority.sh "$(sid_payload "$(bash_payload 'ls' agent-1)" s1)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "main session with deleted live config is inactive" {
  mk_project
  start_session s1
  rm -f "$PROJ/.claude/memokit.json"
  run_hook guard-destructive.sh "$(sid_payload "$(bash_payload 'rm -rf src')" s1)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_hook guard-subagent-authority.sh "$(sid_payload "$(bash_payload 'git push origin main')" s1)"
  [ -z "$output" ]
}

@test "no snapshot and no live config: silent" {
  mk_project
  start_session s1
  rm -f "$PROJ/.claude/memokit.json" "$snap"
  run_hook guard-subagent-authority.sh "$(sid_payload "$(bash_payload 'git push origin main' agent-1)" s1)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_hook guard-destructive.sh "$(sid_payload "$(bash_payload 'rm -rf src' agent-1)" s1)"
  [ -z "$output" ]
}

@test "deleted live config: a symlink at the snapshot path is not used" {
  mk_project
  start_session s1
  cp "$snap" "$PROJ/real.json"
  rm -f "$snap" "$PROJ/.claude/memokit.json"
  ln -s "$PROJ/real.json" "$snap"
  run_hook guard-subagent-authority.sh "$(sid_payload "$(bash_payload 'git push origin main' agent-1)" s1)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "every Bash PreToolUse hook allows a subagent ls on the snapshot (live config deleted)" {
  mk_project
  start_session s1
  rm -f "$PROJ/.claude/memokit.json"
  hooks="$(jq -r '.hooks.PreToolUse[] | select(.matcher | split("|") | index("Bash")) | .hooks[].command' "$MK_REPO/hooks/hooks.json" | sed 's|.*/hooks/||; s|"$||')"
  [ -n "$hooks" ]
  n=0
  for h in $hooks; do
    run_hook "$h" "$(sid_payload "$(bash_payload 'ls' agent-1)" s1)"
    [ "$status" -eq 0 ]
    [ "$(decision)" = "allow" ] || { echo "$h denied: $output"; return 1; }
    n=$((n+1))
  done
  [ "$n" -ge 3 ]
}

# 0.10.0 batch review F1: with the careful guard off, a broken awk or tr must
# not turn the subagent guard into an allow (v0.9.2 fail-closed behaviour).
sub_off_path() { # PATH CMD
  # stderr dropped: a missing awk prints "command not found" ahead of the JSON
  run env MEMOKIT_CAREFUL_OFF=1 PATH="$1" "$MK_BASH" -c 'printf "%s" "$2" | "$0" "$1" 2>/dev/null' "$MK_BASH" "$HOOKS/guard-subagent-authority.sh" "$(bash_payload "$2" agent-1)"
}
@test "subagent: a missing or silent awk or tr denies, it does not allow (careful guard off)" {
  mk_project
  local stub="$BATS_TEST_TMPDIR/stub" c tool bad="" p
  mkdir -p "$stub"
  for c in 'git push origin main' 'git commit -m x' 'git reset --hard' 'git stash' 'bash -c "git commit"'; do
    p="$(path_without awk)"
    ln -s "$(command -v sleep)" "$p/sleep"; ln -s "$(command -v pgrep)" "$p/pgrep" # the time budget needs both
    sub_off_path "$p" "$c"
    [ "$(decision)" = deny ] || bad="$bad|awk missing allowed: $c"
    for tool in awk tr; do
      printf '#!/bin/bash\ncat >/dev/null; exit 0\n' > "$stub/$tool"; chmod +x "$stub/$tool"
      sub_off_path "$stub:$PATH" "$c"
      [ "$(decision)" = deny ] || bad="$bad|silent $tool allowed: $c"
      rm -f "$stub/$tool"
    done
  done
  [ -z "$bad" ] || { printf '%s\n' "$bad" | tr '|' '\n'; false; }
}
@test "subagent: careful guard off, real tools: push denied with the push message, status allowed" {
  mk_project
  run env MEMOKIT_CAREFUL_OFF=1 "$MK_BASH" -c 'printf "%s" "$2" | "$0" "$1"' "$MK_BASH" "$HOOKS/guard-subagent-authority.sh" "$(bash_payload 'git push origin main' agent-1)"
  [ "$(decision)" = deny ]; reason | grep -q 'PUSH'
  run env MEMOKIT_CAREFUL_OFF=1 "$MK_BASH" -c 'printf "%s" "$2" | "$0" "$1"' "$MK_BASH" "$HOOKS/guard-subagent-authority.sh" "$(bash_payload 'git status' agent-1)"
  [ "$(decision)" = allow ]
}
@test "the command word is matched in any ASCII letter case (case-insensitive file systems)" {
  sub_denied 'GIT commit -m x' 'COMMIT'
  sub_denied 'Git push' 'PUSH'
  sub_denied '/usr/bin/GIT stash' 'stash'
  sub_denied '/USR/BIN/git push' 'PUSH'
  sub_denied 'ENV git commit -m x' 'COMMIT'
  sub_denied 'SUDO git push' 'PUSH'
  sub_denied 'GH pr merge 1'
  sub_denied 'BASH -c "git commit -m x"' 'COMMIT'
}
@test "an upper-case command word that is not a write stays allowed" {
  sub_allowed 'echo GIT commit is a phrase'
  sub_allowed 'GIT status'
  sub_allowed 'GIT log'
}
@test "every wrapper word is matched in upper case" {
  for w in ENV SUDO NOHUP TIME COMMAND BUILTIN XARGS Env Sudo Nohup Time Command Builtin Xargs; do
    sub_denied "$w git push" 'PUSH'
  done
}
@test "a combined shell option cluster holding c runs the inner text" {
  sub_denied 'bash -lc "git commit -m x"' 'COMMIT'
  sub_denied 'sh -ec "git push"' 'PUSH'
  sub_denied 'bash -xc "git push"' 'PUSH'
  sub_denied 'bash -lic "git push"' 'PUSH'
  sub_denied 'BASH -lc "git stash"' 'stash'
  sub_allowed 'bash -lc "git status"'
  sub_allowed 'bash -l script.sh'
}

@test "an earlier option cluster holding c does not hide the shell -c inner text" {
  sub_denied 'ls -lc x; bash -c "git commit -m x"' 'COMMIT'
  sub_denied 'grep -ic p f; sh -c "git push"' 'PUSH'
  sub_denied 'wc -c f; bash -c "git commit -m x"' 'COMMIT'
  sub_denied 'ls -lc x; bash -lc "git push"' 'PUSH'
  sub_allowed 'ls -lc x; bash -c "git status"'
  sub_allowed 'ssh -c aes128-ctr host ls'
}

@test "every shell -c layer of the command is read, not only the first" {
  sub_denied 'bash -lc true; bash -c "git push"' 'PUSH'
  sub_denied "bash -ec 'make'; sh -c 'git commit -m x'" 'COMMIT'
  sub_denied 'sh -xc ls && sh -c "git push"' 'PUSH'
  sub_denied 'cd x && sh -ec "npm test" && sh -c "git commit -m x"' 'COMMIT'
  sub_denied './deploy.sh -fc x; bash -c "git push"' 'PUSH'
  sub_denied 'echo "use bash -lc x"; bash -c "git push"' 'PUSH'
  sub_denied 'ssh -Nc aes host; bash -c "git push"' 'PUSH'
  sub_denied 'bash -c true; bash -c "git push"' 'PUSH'
  sub_denied 'ssh -c aes host; bash -c "git push"' 'PUSH'
}
@test "options between the shell and its -c cluster are skipped" {
  sub_denied 'bash -e -c "git commit -m x"' 'COMMIT'
  sub_denied 'bash -l -c "git push"' 'PUSH'
  sub_denied 'bash --login -c "git push"' 'PUSH'
  sub_denied 'bash --norc -c "git push"' 'PUSH'
  sub_denied 'bash -o pipefail -c "git push"' 'PUSH'
  sub_denied 'sh -x -e -c "git push"' 'PUSH'
  sub_allowed 'bash -c true'
  sub_allowed 'bash -l -c "git status"'
}
@test "an unquoted -c word that holds a backslash or a quote takes the rest of the line" {
  sub_denied 'bash -c "a" ; bash -c git\ push' 'PUSH'
  sub_denied "bash -c true; bash -c git' push'" 'PUSH'
  sub_allowed 'bash -c true; bash -c git\ status'
}
@test "the layer cap: 1024 shell -c layers are read, 1025 deny the command" {
  local c="" i
  for i in $(seq 1 1024); do c="${c}bash -c true; "; done
  sub_allowed "${c}git status"
  c="${c}bash -c true; "
  sub_denied "${c}git status"
}
@test "a layer inside a quoted layer is read, also over several lines" {
  local nl=$'\n' tb=$'\t'
  sub_denied "bash -c \"a; sh -c 'b'${nl}git push\"" 'PUSH'
  sub_denied "bash -c \"cd x${nl}sh -c 'make'${nl}git push\"" 'PUSH'
  sub_denied "bash -c \"${nl}echo hi${nl}sh -c 'x'${nl}git push\"" 'PUSH'
  sub_denied "sh -c 'cd x${nl}bash -c \"make\"${nl}git push'" 'PUSH'
  sub_denied "bash -c \"a; sh -c 'b${nl}c'${nl}git push\"" 'PUSH'
  sub_denied "${tb}bash${tb}-c \"a;${tb}sh${tb}-c 'b${nl}${tb}c'${nl}${tb}git push\"" 'PUSH'
  sub_denied "${tb}sh -c \"git push\"" 'PUSH'
  sub_allowed "bash -c \"a; sh -c 'b'${nl}git status\""
  sub_allowed "bash -c \"a; sh -c 'b${nl}c'${nl}git status\""
}
@test "options that take an argument, + clusters and -- are skipped before the -c text" {
  sub_denied 'bash -O extglob -c "git push"' 'PUSH'
  sub_denied 'bash +O extglob -c "git push"' 'PUSH'
  sub_denied 'bash --rcfile x -c "git push"' 'PUSH'
  sub_denied 'bash --init-file x -c "git push"' 'PUSH'
  sub_denied 'bash +e -c "git push"' 'PUSH'
  sub_denied 'bash -c -- "git push"' 'PUSH'
  sub_allowed 'bash -O extglob script.sh'
  sub_allowed 'bash +e script.sh'
  sub_allowed 'bash -c -- "git status"'
}
