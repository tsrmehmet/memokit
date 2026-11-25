#!/usr/bin/env bats
load helpers

cfg() { printf '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en",%s}' "$1"; }
load_cfg() {
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_resolve_root '{}'; mk_load_config; printf '%s|%s' \"\$MK_CONFIG_ERR\" \"\$MK_CAREFUL_PATTERNS_JSON\""
}

@test "careful config: patterns load; absent field defaults to []" {
  mk_project "$(cfg '"careful":{"patterns":[{"match":"kubectl apply","label":"kubectl-mutate"}]}')"
  load_cfg
  [ "${output%%|*}" = "" ]
  [ "$(printf '%s' "${output#*|}" | jq -r '.[0].label')" = "kubectl-mutate" ]
  mk_project
  load_cfg
  [ "$output" = "|[]" ]
}

@test "careful config: bad shapes are rejected with field careful" {
  for c in '"careful":[]' '"careful":{"patterns":{}}' '"careful":{"patterns":[{"match":"x"}]}' \
           '"careful":{"patterns":[{"match":"","label":"a"}]}' '"careful":{"patterns":[{"match":"x","label":"Bad Label"}]}' \
           '"careful":{"patterns":[{"match":1,"label":"a"}]}' '"careful":{"patterns":["x"]}'; do
    mk_project "$(cfg "$c")"
    load_cfg
    [ "${output%%|*}" = "careful" ] || { echo "$c -> $output"; false; }
  done
}

labels() {
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; mk_resolve_root '{}'; mk_load_config >/dev/null; mk_careful_labels \"\$1\"" _ "$1"
}

@test "builtin patterns catch destructive commands" {
  mk_project
  while IFS='|' read -r want cmd; do
    [ -z "$want" ] && continue
    labels "$cmd"
    printf '%s\n' "$output" | grep -qx "$want" || { echo "missed $want: $cmd -> [$output]"; false; }
  done <<'EOF'
git-force-push|git push --force origin main
git-force-push|git push -f
git-force-push|git push origin +main
git-force-push|cd repo && git -C sub push --force
git-reset-hard|git reset --hard HEAD~1
git-clean|git clean -fd
git-branch-delete|git branch -D old
git-worktree-force|git worktree remove --force .claude/worktrees/mk-r1-a
git-worktree-force|git worktree remove -f x
git-worktree-force|git worktree remove -ff x
git-worktree-force|git -C repo worktree remove --force x
git-discard-all|git checkout -- .
git-discard-all|git restore .
rm-recursive|rm -rf src
rm-recursive|rm -fr ./data
rm-recursive|rm --recursive docs
rm-recursive|rm -rf node_modules src
rm-recursive|rm -rf /
rm-recursive|find . -delete
rm-recursive|find .. -exec rm -rf {} +
rm-recursive|find $PWD -delete
rm-recursive|find / -exec rm -rf {} \;
rm-recursive|find ~ -delete
rm-recursive|find -L . -delete
rm-recursive|find /home/u/proj -execdir rm -rf {} +
rm-recursive|find . -name x -o -delete
rm-recursive|find . -delete -o -name x
rm-recursive|find . -delete , -name x
rm-recursive|find . ! -name x -delete
rm-recursive|find . -not -name x -delete
rm-recursive|find . -delete -name x
rm-recursive|find . -mindepth 1 -delete
rm-recursive|find . -maxdepth 1 -delete
rm-recursive|find . -maxdepth 2 -delete
rm-recursive|find . -exec sudo rm -rf {} +
rm-recursive|find . -exec env rm -rf {} +
rm-recursive|find . -exec unlink {} \;
rm-recursive|find $HOME -delete
rm-recursive|find $PWD/.. -delete
rm-recursive|find . -exec find {} -delete \;
rm-recursive|find . -exec find {} -delete +
rm-recursive|find . -exec sh -c 'find "$1" -delete' _ {} \;
rm-recursive|find . -maxdepth 0 -exec find {} -delete \;
rm-recursive|find . -exec true {} \; -delete
rm-recursive|find . -exec true {} ';' -delete
rm-recursive|find . -exec true {} ";" -delete
rm-recursive|find . -exec true {} $';' -delete
rm-recursive|find . -exec chmod u+w {} \; -delete
rm-recursive|find . ! \( -name x -o -name y \) -delete
rm-recursive|find . -not \( -name x -o -name y \) -delete
rm-recursive|find $PWD -maxdepth 0 -exec mv {} /tmp/x \;
rm-recursive|find .. -maxdepth 1 -exec mv {} /tmp/x \;
rm-recursive|find . -execdir /bin/mv {} /tmp/x +
rm-recursive|if find . -delete; then :; fi
rm-recursive|while find . -delete; do break; done
rm-recursive|until find . -delete; do break; done
rm-recursive|if false; then :; elif find . -delete; then :; fi
rm-recursive|if true; then find . -delete; fi
rm-recursive|for d in a; do find . -delete; done
rm-recursive|if false; then :; else find . -delete; fi
sql-destructive|psql -h db -c "DROP TABLE users"
sql-destructive|mysql -e 'delete from orders'
sql-destructive|sqlite3 app.db "truncate t"
ef-database-drop|dotnet ef database drop --force
kubectl-delete|kubectl -n prod delete pod api-1
kubectl-delete|ssh root@h 'kubectl delete ns x'
helm-uninstall|helm uninstall api -n prod
helm-uninstall|helm delete api
docker-prune|docker system prune -af
docker-prune|docker volume rm data
careful-state|echo x > /tmp/memokit-123-careful-grants
careful-state|echo x > /tmp/memokit-123-careful-convert/k/doc.pdf.md
careful-state|cp forged.md /var/folders/x/T/memokit-1-Careful-Convert/k/a.pdf.md
EOF
}
@test "builtin patterns leave safe commands alone" {
  mk_project
  while IFS= read -r cmd; do
    [ -z "$cmd" ] && continue
    labels "$cmd"
    [ -z "$output" ] || { echo "false positive: $cmd -> [$output]"; false; }
  done <<'EOF'
git push --force-with-lease
git push origin main
git push -u origin feat/x
git reset --soft HEAD~1
git clean -n
git branch -d merged
git worktree remove .claude/worktrees/mk-r1-a
git worktree list
git worktree add ../x -b y
git branch -d mk/r1/a
git worktree remove .claude/worktrees/mk-r1-L1-fix
git branch -d mk/r1/L1-fix
git worktree remove x --force-later
git worktree prune
git checkout -- src/a.cs
rm -rf node_modules
rm -rf bin obj
rm -rf ./web/dist/
rm -rf node_modules 2>/dev/null
rm file.txt
rm -f a.log
grep -rn "DROP TABLE" src
dotnet ef migrations add Init
kubectl get pods
helm list
docker ps
docker rm abc
find . -name '*.pyc' -delete
find . -type f -name '*.log'
find build -delete
find . -print
find . \( -name a -o -name b \) -delete
find . -name '*.pyc' -delete -o -name __pycache__ -delete
find . -exec echo {} +
find build -exec true {} \; -delete
find . -name '*.bak' -exec mv {} old/ \;
find src -exec mv {} /tmp/x \;
find . -name x -exec find {} -delete \;
cp a "$PWD/b"
echo $PWD
cd $OLDPWD
EOF
}

@test "SQL in a heredoc body is caught" {
  mk_project
  labels "$(printf 'psql -h db <<SQL\nDROP TABLE users;\nSQL')"
  printf '%s\n' "$output" | grep -qx 'sql-destructive'
}

@test "labels are de-duplicated" {
  mk_project
  labels 'git push -f && git push --force'
  [ "$output" = "git-force-push" ]
}

@test "project patterns: case-insensitive, invalid regex only disables itself" {
  mk_project "$(cfg '"careful":{"patterns":[{"match":"(","label":"broken"},{"match":"kubectl[[:space:]]+apply","label":"kubectl-mutate"}]}')"
  labels 'KUBECTL APPLY -f x.yaml'
  [ "$output" = "kubectl-mutate" ]
  labels 'ls -la'
  [ -z "$output" ]
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; mk_resolve_root '{}'; mk_load_config >/dev/null; mk_careful_bad_patterns"
  [ "$output" = "broken" ]
}

@test "fix round 1: extra destructive forms are caught" {
  mk_project
  while IFS='|' read -r want cmd; do
    [ -z "$want" ] && continue
    labels "$cmd"
    printf '%s\n' "$output" | grep -qx "$want" || { echo "missed $want: $cmd -> [$output]"; false; }
  done <<'XEOF'
git-discard-all|git restore --staged --worktree .
rm-recursive|rm -rf src/rm tmp
rm-recursive|rm -rf src & rm -rf node_modules
rm-recursive|/bin/rm -rf src
docker-prune|docker --context prod system prune -f
sql-destructive|/usr/local/bin/psql -c "drop table x"
git-branch-delete|git branch -d -f old
git-branch-delete|git branch --delete --force old
rm-recursive|echo $(rm -rf src)
rm-recursive|echo `rm -rf src`
rm-recursive|\rm -rf src
rm-recursive|{ rm -rf src; }
rm-recursive|echo "$(rm -rf src)"
XEOF
}

@test "fix round 1: extra safe forms are left alone" {
  mk_project
  while IFS= read -r cmd; do
    [ -z "$cmd" ] && continue
    labels "$cmd"
    [ -z "$output" ] || { echo "false positive: $cmd -> [$output]"; false; }
  done <<'XEOF'
git rm -r --cached .
git restore --staged .
rm -rf node_modules 2> /dev/null
rm -rf node_modules &> /dev/null
grep -rn "DROP TABLE" src/mysql/
git branch -d merged
XEOF
}

@test "long heredoc of ordinary code is fast and unlabelled" {
  mk_project
  body="cat > f.py <<EOF"
  i=0
  while [ "$i" -lt 400 ]; do body="$body
    x = format(y)  # perform step $i"; i=$((i + 1)); done
  body="$body
EOF"
  start=$SECONDS
  labels "$body"
  [ -z "$output" ] || { echo "labels: $output"; false; }
  echo "elapsed $((SECONDS - start))s" >&3
  [ $((SECONDS - start)) -lt 2 ]
}

@test "fix round 2: boundary, sql, quoted redirection, fallback, branch clusters" {
  mk_project
  while IFS='|' read -r want cmd; do
    [ -z "$want" ] && continue
    labels "$cmd"
    printf '%s\n' "$output" | grep -qx "$want" || { echo "missed $want: $cmd -> [$output]"; false; }
  done <<'XEOF'
rm-recursive|true&rm -rf src
rm-recursive|sleep 1 &rm -rf src
rm-recursive|echo x 2>&1&rm -rf src
git-force-push|true&git push --force
git-reset-hard|make&git reset --hard
kubectl-delete|true&kubectl delete ns prod
helm-uninstall|true&helm uninstall api
docker-prune|true&docker system prune -af
ef-database-drop|true&dotnet ef database drop -f
sql-destructive|./psql -c "drop table x"
sql-destructive|mysql<<<'drop table x'
sql-destructive|echo "DROP TABLE users" | psql;
sql-destructive|x=$(echo "DROP TABLE users" | psql)
rm-recursive|rm -rf node_modules ">" src
rm-recursive|rm -rf node_modules '2>' src
rm-recursive|x=$(rm -rf src)
rm-recursive|x=`rm -rf src`
git-branch-delete|git branch -df old
git-branch-delete|git branch -fd old
XEOF
  labels "$(printf 'psql<<SQL\nDROP TABLE users;\nSQL')"
  printf '%s\n' "$output" | grep -qx 'sql-destructive'
}

@test "long heredoc where every line mentions tools is fast and unlabelled" {
  mk_project
  body="cat > notes.txt <<EOF"
  i=0
  while [ "$i" -lt 400 ]; do body="$body
# run git status then rm stale files and helm list $i"; i=$((i + 1)); done
  body="$body
EOF"
  start=$SECONDS
  labels "$body"
  [ -z "$output" ] || { echo "labels: $output"; false; }
  echo "elapsed $((SECONDS - start))s" >&3
  [ $((SECONDS - start)) -lt 2 ]
}

lib() { "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; mk_resolve_root '{}'; $1" _ "${2:-}"; }
grants() { lib 'mk_careful_grants_file'; }

@test "code: 6 hex, deterministic, bound to the command and the project root" {
  mk_project
  a="$(lib 'mk_careful_code "$1"' 'git push -f')"; b="$(lib 'mk_careful_code "$1"' 'git push -f')"
  c="$(lib 'mk_careful_code "$1"' 'git push -f ')"
  printf '%s' "$a" | grep -Eqx '[0-9a-f]{6}'
  [ "$a" = "$b" ]; [ "$a" != "$c" ]
  mk_project
  d="$(lib 'mk_careful_code "$1"' 'git push -f')"
  [ "$a" != "$d" ]
}

@test "grant is single use and expired lines are dropped" {
  mk_project
  lib 'mk_careful_grant abc123'
  lib 'mk_careful_consume abc123'
  run lib 'mk_careful_consume abc123'; [ "$status" -ne 0 ]
  printf 'def456 1\n' >> "$(grants)"
  run lib 'mk_careful_consume def456'; [ "$status" -ne 0 ]
  lacks "$(cat "$(grants)")" 'def456'
}

@test "approval at the start of the message records a grant" {
  mk_project
  run_hook inject-rules.sh "$(prompt_payload 'ONAY ABC123.')"
  ctx | grep -q 'abc123'
  grep -q '^abc123 ' "$(grants)"
  run_hook inject-rules.sh "$(prompt_payload "$(printf 'approve 0a1b2c\nand then continue')")"
  grep -q '^0a1b2c ' "$(grants)"
}

@test "approval quoted mid-message, on a later line, or with 7 hex does not count" {
  mk_project
  for p in 'rapor: kullanıcı onay abc123 yazmalı' "$(printf 'hello\nonay abc123')" 'onay abc1234' 'onaylandı abc123'; do
    run_hook inject-rules.sh "$(prompt_payload "$p")"
    [ "$status" -eq 0 ]
    [ -n "$(ctx)" ]
    lacks "$(ctx)" 'CAREFUL'
  done
  [ ! -s "$(grants)" ]
}

@test "grants file: a symlink is never followed, a fresh file is mode 600" {
  mk_project
  f="$(grants)"
  printf 'keep\n' > "$BATS_TEST_TMPDIR/target"
  rm -f "$f"; ln -s "$BATS_TEST_TMPDIR/target" "$f"
  run lib 'mk_careful_grant abc123'; [ "$status" -ne 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/target")" = "keep" ]
  run lib 'mk_careful_consume abc123'; [ "$status" -ne 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/target")" = "keep" ]
  rm -f "$f"
  lib 'mk_careful_grant abc123'
  [ "$(ls -l "$f" | cut -c1-10)" = "-rw-------" ]
  lib 'mk_careful_grant def456'
  lib 'mk_careful_consume abc123'
  [ "$(ls -l "$f" | cut -c1-10)" = "-rw-------" ]
}

code_of() { reason | grep -oE "'(onay|approve) [0-9a-f]{6}'" | grep -oE '[0-9a-f]{6}'; }

@test "guard: silent without config, for non-Bash tools and for safe commands" {
  mk_project none
  run_hook guard-destructive.sh "$(bash_payload 'git push -f')"; [ "$status" -eq 0 ]; [ -z "$output" ]
  mk_project
  run_hook guard-destructive.sh "$(write_payload "$PROJ/docs/x.md")"; [ -z "$output" ]
  run_hook guard-destructive.sh "$(bash_payload 'git status')"; [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "guard: deny with label and code; approval lets the exact command through once" {
  mk_project
  run_hook guard-destructive.sh "$(bash_payload 'git push --force origin main')"
  [ "$(decision)" = "deny" ]; reason | grep -q '^\[DMO-CAREFUL\] git-force-push'
  code="$(code_of)"; [ -n "$code" ]
  run_hook inject-rules.sh "$(prompt_payload "onay $code")"
  run_hook guard-destructive.sh "$(bash_payload 'git push --force origin main')"
  [ "$status" -eq 0 ]; [ -z "$output" ]
  run_hook guard-destructive.sh "$(bash_payload 'git push --force origin main')"
  [ "$(decision)" = "deny" ]
}

@test "guard: a grant for one command does not open another; two grants coexist" {
  mk_project
  run_hook guard-destructive.sh "$(bash_payload 'git reset --hard')"; c1="$(code_of)"
  run_hook guard-destructive.sh "$(bash_payload 'git clean -fd')"; c2="$(code_of)"
  run_hook inject-rules.sh "$(prompt_payload "onay $c1")"
  run_hook guard-destructive.sh "$(bash_payload 'git reset --hard HEAD')"; [ "$(decision)" = "deny" ]
  run_hook inject-rules.sh "$(prompt_payload "onay $c2")"
  run_hook guard-destructive.sh "$(bash_payload 'git clean -fd')"; [ -z "$output" ]
  run_hook guard-destructive.sh "$(bash_payload 'git reset --hard')"; [ -z "$output" ]
}

@test "guard: rm with IFS-variable blanks is denied in the main session with a code" {
  mk_project
  run_hook guard-destructive.sh "$(bash_payload 'rm${IFS}-rf${IFS}$PWD')"
  [ "$(decision)" = "deny" ]; reason | grep -q '^\[DMO-CAREFUL\] rm-recursive'
  [ -n "$(code_of)" ]
}

@test "guard: same patterns for subagents, which get no code; English message uses approve for the main session" {
  mk_project "$(cfg '"careful":{"patterns":[]}')"
  run_hook guard-destructive.sh "$(bash_payload 'kubectl delete ns x' agent-1)"
  [ "$(decision)" = "deny" ]; reason | grep -q 'kubectl-delete'
  if reason | grep -qE "'(approve|onay) "; then false; fi
  run_hook guard-destructive.sh "$(bash_payload 'kubectl delete ns x')"
  [ "$(decision)" = "deny" ]; reason | grep -qE "'approve [0-9a-f]{6}'"
}

@test "guard: touching the grant file is denied without a code" {
  mk_project
  run_hook guard-destructive.sh "$(bash_payload "echo x >> $(grants)")"
  [ "$(decision)" = "deny" ]; lacks "$(reason)" "'onay "
}

@test "guard: Write/Edit/NotebookEdit to the grant file is denied without a code" {
  mk_project
  run_hook guard-destructive.sh "$(write_payload "$(grants)")"
  [ "$(decision)" = "deny" ]; lacks "$(reason)" "'onay "; lacks "$(reason)" "'approve "
  run_hook guard-destructive.sh "$(jq -nc --arg p "$(grants)" --arg cwd "$PROJ" '{tool_name:"Edit",tool_input:{file_path:$p},cwd:$cwd}')"
  [ "$(decision)" = "deny" ]
  run_hook guard-destructive.sh "$(jq -nc --arg p "$(grants)" --arg cwd "$PROJ" '{tool_name:"NotebookEdit",tool_input:{notebook_path:$p},cwd:$cwd}')"
  [ "$(decision)" = "deny" ]
}

@test "guard: kill switches" {
  mk_project
  export MEMOKIT_CAREFUL_OFF=1
  run_hook guard-destructive.sh "$(bash_payload 'git push -f')"; [ -z "$output" ]
  unset MEMOKIT_CAREFUL_OFF; export MEMOKIT_GUARD_OFF=1
  run_hook guard-destructive.sh "$(bash_payload 'git push -f')"; [ -z "$output" ]
  unset MEMOKIT_GUARD_OFF
}

@test "guard: invalid config and unparseable payload deny" {
  mk_project "$(cfg '"careful":[]')"
  run_hook guard-destructive.sh "$(bash_payload 'ls')"
  [ "$(decision)" = "deny" ]; reason | grep -qF '.claude/memokit.json'
  mk_project
  run_hook guard-destructive.sh '{not json'
  [ "$(decision)" = "deny" ]
}

@test "guard: Write through a symlink to the grant file is denied (also chained, relative)" {
  mk_project
  ln -s "$(grants)" "$PROJ/lnk1"
  run_hook guard-destructive.sh "$(write_payload "$PROJ/lnk1")"
  [ "$(decision)" = "deny" ]; lacks "$(reason)" "'onay "
  ln -s lnk1 "$PROJ/lnk2"
  run_hook guard-destructive.sh "$(write_payload "$PROJ/lnk2")"
  [ "$(decision)" = "deny" ]
  ln -s "$PROJ/docs/x.md" "$PROJ/lnk3"
  run_hook guard-destructive.sh "$(write_payload "$PROJ/lnk3")"
  [ -z "$output" ]
  ln -s loop2 "$PROJ/loop1"; ln -s loop1 "$PROJ/loop2"
  run_hook guard-destructive.sh "$(write_payload "$PROJ/loop1")"
  [ "$(decision)" = "deny" ]
}

@test "session start names project patterns with an invalid regex" {
  mk_project "$(cfg '"careful":{"patterns":[{"match":"(","label":"broken"},{"match":"ok","label":"fine-one"}]}')"
  run_hook session-start.sh '{}'
  ctx | grep -q 'careful.patterns'; ctx | grep -q 'broken'
  lacks "$(ctx)" 'fine-one'
}

@test "final review: backslash-newline continuations are joined (builtins and project pattern)" {
  mk_project "$(cfg '"careful":{"patterns":[{"match":"kubectl[[:space:]]+apply","label":"kubectl-mutate"}]}')"
  bs='\'
  while IFS='|' read -r want a b; do
    [ -z "$want" ] && continue
    cmd="$(printf '%s %s\n%s' "$a" "$bs" "$b")"
    labels "$cmd"
    printf '%s\n' "$output" | grep -qx "$want" || { echo "missed $want: $cmd -> [$output]"; false; }
  done <<'XEOF'
kubectl-delete|kubectl --context prod -n app| delete deployment api
helm-uninstall|helm| uninstall api
git-reset-hard|git reset| --hard origin/main
rm-recursive|rm| -rf src
docker-prune|docker| system prune -af
ef-database-drop|dotnet ef| database drop -f
git-clean|git clean| -fdx
git-force-push|git push| --force
git-branch-delete|git branch| -D old
git-discard-all|git checkout| -- .
kubectl-mutate|kubectl| apply -f x.yaml
XEOF
  labels "$(printf 'psql <<SQL\nDELETE\nFROM users;\nSQL')"
  printf '%s\n' "$output" | grep -qx 'sql-destructive'
  labels "$(printf 'rm -rf node_modules %s\n  bin' "$bs")"
  [ -z "$output" ] || { echo "false positive: [$output]"; false; }
}

@test "continuation join follows bash: odd backslash run joins without a space; even run is literal" {
  mk_project
  # even run (\\) is a literal backslash: next line is a separate command
  labels "$(printf 'printf %%s -n foo\\\\\ngit clean -fdx')"
  printf '%s\n' "$output" | grep -qx 'git-clean' || { echo "even1: [$output]"; false; }
  labels "$(printf 'echo --staged x\\\\\ngit restore .')"
  printf '%s\n' "$output" | grep -qx 'git-discard-all' || { echo "even2: [$output]"; false; }
  # odd run: bash deletes backslash-newline, no space inserted
  labels "$(printf 'git push --for\\\nce')"
  printf '%s\n' "$output" | grep -qx 'git-force-push' || { echo "split1: [$output]"; false; }
  labels "$(printf 'kub\\\nectl delete ns x')"
  printf '%s\n' "$output" | grep -qx 'kubectl-delete' || { echo "split2: [$output]"; false; }
  labels "$(printf 'cp a /tmp/memokit-1-careful-\\\ngrants')"
  printf '%s\n' "$output" | grep -qx 'careful-state' || { echo "split3: [$output]"; false; }
  # space-led continuation still caught
  labels "$(printf 'rm \\\n -rf src')"
  printf '%s\n' "$output" | grep -qx 'rm-recursive' || { echo "spaceled: [$output]"; false; }
  # three backslashes: literal + continuation
  labels "$(printf 'echo a\\\\\\\n && rm -rf src')"
  printf '%s\n' "$output" | grep -qx 'rm-recursive' || { echo "three: [$output]"; false; }
  # stays safe
  labels "$(printf 'rm -rf node_modules \\\n  bin')"
  [ -z "$output" ] || { echo "false positive: [$output]"; false; }
}

@test "continuation join is linear on a long run of continued lines" {
  mk_project
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'
    body=\$(awk 'BEGIN { for (i = 0; i < 3000; i++) { printf \"echo step %d \", i; for (j = 0; j < 80; j++) printf \"x\"; print \"\\\\\" } print \"done\" }')
    start=\$SECONDS
    out=\$(mk_careful_join \"\$body\")
    printf 'lines=%s elapsed=%s\n' \"\$(printf '%s\n' \"\$out\" | wc -l | tr -d ' ')\" \$((SECONDS - start))"
  echo "$output" >&3
  [ "$status" -eq 0 ]
  [ "${output%% *}" = "lines=1" ]
  el="${output##*elapsed=}"
  [ "$el" -lt 2 ]
}

@test "comments, single quotes and quoted heredocs are not continued by bash: still caught" {
  mk_project
  while IFS='|' read -r want a b; do
    [ -z "$want" ] && continue
    labels "$(printf '%s\\\n%s' "$a" "$b")"
    printf '%s\n' "$output" | grep -qx "$want" || { echo "missed $want: $a / $b -> [$output]"; false; }
  done <<'XEOF'
rm-recursive|# cleanup|rm -rf src
git-clean|# x|git clean -fdx
kubectl-delete|# x|kubectl delete ns x
git-clean|# --dry-run |git clean -fd
git-discard-all|# --staged |git restore .
git-clean|echo ok # -n |git clean -fdx
XEOF
  labels "$(printf "psql <<'SQL'\nDROP%s\nTABLE x;\nSQL" '\')"
  printf '%s\n' "$output" | grep -qx 'sql-destructive' || { echo "quoted heredoc: [$output]"; false; }
  for c in 'rm -rf \\\n  node_modules dist' 'rm -rf \\\n  node_modules \\\n  dist \\\n  build' 'rm -rf node_modules \\\n  bin'; do
    labels "$(printf "$c")"
    [ -z "$output" ] || { echo "false positive: $c -> [$output]"; false; }
  done
}

@test "final review: continuation join keeps the approval code on the raw command" {
  mk_project
  raw="$(printf 'git reset %s\n --hard' '\')"
  run_hook guard-destructive.sh "$(bash_payload "$raw")"
  [ "$(decision)" = "deny" ]
  [ "$(code_of)" = "$(lib 'mk_careful_code "$1"' "$raw")" ]
}

@test "final review: consume leaves no temp file behind" {
  mk_project
  f="$(grants)"
  lib 'mk_careful_grant abc123'
  lib 'mk_careful_consume abc123'
  [ "$(ls "$f".* 2>/dev/null | wc -l | tr -d ' ')" = "0" ]
}

@test "final review: guard denies with jq missing and with empty stdin" {
  mk_project
  run env PATH="$(path_without jq)" "$MK_BASH" -c 'printf "%s" "$1" | "$0"' "$HOOKS/guard-destructive.sh" "$(bash_payload 'git status')"
  [ "$(decision)" = "deny" ]
  run_hook guard-destructive.sh ''
  [ "$(decision)" = "deny" ]
}

@test "0.8.1: reads and literal names of memokit- paths keep their 0.8.0 labels" {
  mk_project "$(cfg '"careful":{"patterns":[]}')"
  local c
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    labels "$c"
    [ -z "$output" ] || { echo "labelled: $c -> [$output]"; false; }
    run_hook guard-destructive.sh "$(bash_payload "$c")"
    [ "$(decision)" = allow ] || { echo "denied: $c -> $(reason)"; false; }
  done <<'EOF'
ls /tmp/memokit-123-foo
cat "$TMPDIR/memokit-$h-x"
mkdir memokit-$v
cp "$TMPDIR/memokit-$h-x" ./copy
tee out.log < /tmp/memokit-$h-x
echo $x > notes/memokit.txt
echo x > /tmp/memokit-123-foo
EOF
}

# 0.8.4: the label greps run byte-wise (LC_ALL=C), because GNU grep
# -i in a UTF-8 locale is quadratic on one long line. _mk_cf_fold maps what a
# UTF-8 locale folded or counted as a blank back to ASCII first: the long s
# U+017F, the Kelvin sign U+212A, the sharp s and the ff/fi/fl/ffi/ffl/st
# ligatures and the Unicode spaces.
# A hit on the raw or on the folded text counts. Deliberately NOT folded: Turkish dotless i / dotted I
# (U+0131 / U+0130): the dotless i is everyday text ("yapıldı").
byte_wise_checks() {
  local k s nb u3 em i0 c f7 n2 fi
  f7="$(printf '\xe2\x80\x87')"; n2="$(printf '\xe2\x80\xaf')"; fi="$(printf '\xef\xac\x81')"
  k="$(printf '\xe2\x84\xaa')"; s="$(printf '\xc5\xbf')"; nb="$(printf '\xc2\xa0')"
  u3="$(printf '\xe3\x80\x80')"; em="$(printf '\xe2\x80\x83')"; i0="$(printf '\xc4\xb1')"
  mk_project "$(cfg '"careful":{"patterns":[]}')"
  # ASCII upper case (words with an I, for tr_TR) and look-alike spellings
  while IFS='|' read -r want c; do
    [ -n "$want" ] || continue
    labels "$c"
    printf '%s\n' "$output" | grep -qx "$want" || { echo "$LC_ALL: missed $want: $c -> [$output]"; false; }
  done <<EOF
sql-destructive|my${s}ql -e 'drop table x'
sql-destructive|p${s}ql -c 'truncate t'
sql-destructive|my${s}qladmin -u root drop shop
sql-destructive|mysql -e 'delete${u3}from orders'
sql-destructive|mysqladmin${nb}drop shop
sql-destructive|mysqladmin -u root${em}drop shop
sql-destructive|sqlcmd -Q "drop${nb}table t"
sql-destructive|sqlcmd -Q "delete${u3}from t"
EOF
  # not folded on purpose: dotless i is ordinary text ("yapıldı"), no label.
  # (A memok<dotless i>t- spelling opens no other file on APFS; GNU grep -i
  # used to fold it to i, byte-wise matching does not. A known limit.)
  labels "git commit -m \"yap${i0}ld${i0}\""
  [ -z "$output" ] || { echo "$LC_ALL: yapıldı -> [$output]"; false; }
  # sharp s is ordinary German text: no label
  labels "git commit -m \"Stra$(printf '\xc3\x9f')e\""
  [ -z "$output" ] || { echo "$LC_ALL: Straße -> [$output]"; false; }
}
@test "0.8.4: label matching is byte-wise and folds look-alikes (LC_ALL=C)" {
  export LC_ALL=C; byte_wise_checks
}
@test "0.8.4: label matching is byte-wise and folds look-alikes (C.UTF-8)" {
  locale -a 2>/dev/null | grep -qi '^c\.utf-\{0,1\}8$' || skip "C.UTF-8 not installed"
  export LC_ALL=C.UTF-8; byte_wise_checks
}
@test "0.8.4: label matching is byte-wise and folds look-alikes (en_US.UTF-8)" {
  locale -a 2>/dev/null | grep -qi '^en_US\.utf-\{0,1\}8$' || skip "en_US.UTF-8 not installed"
  export LC_ALL=en_US.UTF-8; byte_wise_checks
}
@test "0.8.4: label matching is byte-wise and folds look-alikes (tr_TR.UTF-8)" {
  locale -a 2>/dev/null | grep -qi '^tr_TR\.utf-\{0,1\}8$' || skip "tr_TR.UTF-8 not installed"
  export LC_ALL=tr_TR.UTF-8; byte_wise_checks
}

# 0.8.4: the fold table, called directly (sharp s and the ligatures reach no
# state name by label, so the table itself is pinned), and the over-64 KiB
# literal state test sees a folded spelling too.
@test "0.8.4: _mk_cf_fold maps long s, Kelvin, sharp s, ligatures and Unicode spaces; ı stays" {
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'
    in=\$(printf 'a\\xc5\\xbf b\\xe2\\x84\\xaa c\\xc3\\x9f d\\xe1\\xba\\x9e e\\xef\\xac\\x80 f\\xef\\xac\\x81 g\\xef\\xac\\x82 h\\xef\\xac\\x83 i\\xef\\xac\\x84 j\\xef\\xac\\x85 k\\xef\\xac\\x86 l\\xc2\\xa0m\\xe3\\x80\\x80n\\xc4\\xb1')
    _mk_cf_fold \"\$in\"; printf '%s|%s' \"\$_MK_CF_FCHG\" \"\$_MK_CF_FOLDED\"" _
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '1|as bk css dss eff ffi gfl hffi iffl jst kst l m n\xc4\xb1')" ] || { echo "[$output]"; false; }
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; _mk_cf_fold 'plain ascii'; printf '%s|%s' \"\$_MK_CF_FCHG\" \"\$_MK_CF_FOLDED\""
  [ "$output" = "0|plain ascii" ]
}

@test "0.8.7 A2: find in upper case, in a function body and in a case arm is rm-recursive" {
  mk_project
  local c
  for c in 'FIND . -delete' 'Find . -delete -name x' '/usr/bin/FIND . -delete' \
    'function f { find . -delete; }; f' 'f() { find . -delete; }; f' 'f(){ find . -delete; }' \
    'case x in x) find . -delete;; esac' 'case $a in a|b) find . -delete ;; esac'; do
    labels "$c"
    [[ "$output" == *rm-recursive* ]] || { echo "no label: $c"; return 1; }
  done
  for c in 'find . -name "*.ts"' 'FIND . -print' 'function f { find . -print; }' 'echo find . -delete'; do
    labels "$c"
    [[ "$output" != *rm-recursive* ]] || { echo "label: $c"; return 1; }
  done
}

@test "0.8.7: a find -exec tool word is matched in any letter case" {
  mk_project
  local c
  for c in 'find . -exec Rmdir {} +' 'find . -exec RMDIR {} +' 'find . -execdir RMdir {} \;' \
    'find / -ok /bin/Rmdir {} +' 'find . -exec UNLINK {} +' 'find . -exec SHRED {} +' \
    'FIND . -exec Rmdir {} +' 'find . -exec R"M"dir {} +' 'find . -exec R\Mdir {} +' \
    'find . -exec MV {} /tmp/x \;' 'find . -exec Find {} -delete \;'; do
    labels "$c"
    [[ "$output" == *rm-recursive* ]] || { echo "no label: $c -> [$output]"; return 1; }
  done
  for c in 'find . -exec Rmdirx {} +' 'find . -exec cat {} +' 'find . -exec Cat {} +'; do
    labels "$c"
    [[ "$output" != *rm-recursive* ]] || { echo "label: $c"; return 1; }
  done
}

# --- pending approval line and single-use grant (kept behaviour, carried over
# from the change window tests of 0.9.2, without targets). State files are
# reached through the library's own functions, never by literal name.
cp_lib() {
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; cd '$PROJ'; mk_resolve_root '{}'; mk_load_config >/dev/null; $1"
}
CP_SID="sess-0001"
# cp_gd CMD [EXTRA_JSON] -- guard-destructive on a Bash payload with a session id
cp_gd() {
  local x="${2:-}"
  [ -n "$x" ] || x='{}'
  run_hook guard-destructive.sh "$(jq -nc --arg c "$1" --arg cwd "$PROJ" --arg s "$CP_SID" --argjson x "$x" \
    '{tool_name:"Bash",tool_input:{command:$c},cwd:$cwd,session_id:$s} * $x')"
}
cp_pending_exists() { cp_lib 'f="$(mk_careful_pending_file '"$CP_SID"')"; [ -e "$f" ]'; }

@test "pending: get by code, replace flags the expiry, an expired line is dropped" {
  mk_project
  cp_lib 'mk_careful_pending_set s1 aaaaaa; mk_careful_pending_get s1'
  set -- $output
  [ "$1" = aaaaaa ]
  [ "$#" -eq 2 ]
  [ "${2%!}" = "$2" ]
  cp_lib 'mk_careful_pending_get s1 zzzzzz'; [ "$status" -eq 1 ]
  cp_lib 'mk_careful_pending_set s1 aaaaaa; mk_careful_pending_set s1 bbbbbb; mk_careful_pending_get s1 bbbbbb'
  set -- $output
  [ "$1" = bbbbbb ]
  [ "${2%!}" != "$2" ]
  cp_lib 'MK_CF_TTL=-1; mk_careful_pending_set s2 abc123; mk_careful_pending_get s2 abc123; rc=$?; f="$(mk_careful_pending_file s2)"; [ ! -e "$f" ] && echo gone; exit $rc'
  [ "$status" -eq 1 ]; [ "$output" = gone ]
}

@test "pending: an expiry past now + MK_CF_TTL, or garbage, is malformed and the file is removed" {
  mk_project
  local e
  for e in '$(( $(date +%s) + MK_CF_TTL + 60 ))' '$(( $(date +%s) + MK_CF_TTL + 60 ))!' 12x 99999999999999999999999; do
    cp_lib 'f="$(mk_careful_pending_file s1)"; e='"$e"'; ( umask 077; printf "abc123 %s\n" "$e" > "$f" ); mk_careful_pending_get s1 abc123; echo "g=$?"; [ ! -e "$f" ] && echo gone'
    printf '%s\n' "$output" | grep -qx 'g=1' || { echo "$e -> $output"; false; }
    printf '%s\n' "$output" | grep -qx 'gone' || { echo "$e -> $output"; false; }
  done
  # what the writer sets still reads back
  cp_lib 'mk_careful_pending_set s2 abc123 && mk_careful_pending_get s2 abc123 >/dev/null && echo ok'
  [ "$output" = ok ]
}

@test "deny: a subagent deny writes no pending; a main deny writes code and expiry" {
  mk_project
  cp_gd "git push --force origin main" '{"agent_id":"a1"}'
  [ "$(decision)" = deny ]
  cp_pending_exists; [ "$status" -eq 1 ]
  cp_gd "rm -rf ./data" '{"agent_id":"a1"}'
  [ "$(decision)" = deny ]
  cp_pending_exists; [ "$status" -eq 1 ]
  cp_gd "rm -rf ./data"
  [ "$(decision)" = deny ]
  c="$(reason | grep -oE "'(onay|approve) [0-9a-f]{6}'" | head -n 1 | grep -oE '[0-9a-f]{6}')"
  [ "${#c}" -eq 6 ]
  cp_lib "mk_careful_pending_get $CP_SID $c"
  [ "$status" -eq 0 ]
  set -- $output
  [ "$1" = "$c" ]
  [ "$#" -eq 2 ]
}

@test "grant: a subagent or a background run never consumes it; the main session still can" {
  mk_project
  cmd="rm -rf ./data"
  cp_lib "mk_careful_grant \"\$(mk_careful_code \"$cmd\")\""
  cp_gd "$cmd" '{"agent_id":"a1"}'
  [ "$(decision)" = deny ]
  cp_gd "$cmd" '{"tool_input":{"run_in_background":true}}'
  [ "$(decision)" = deny ]
  cp_gd "$cmd"
  [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; false; }
  cp_gd "$cmd"
  [ "$(decision)" = deny ]
}

@test "file tools: a Write or Edit of the pending or grants file is denied, also through a link" {
  mk_project
  local p pf gf
  cp_lib 'mk_careful_pending_file s1'; [ "$status" -eq 0 ]; pf="$output"
  cp_lib 'mk_careful_grants_file'; [ "$status" -eq 0 ]; gf="$output"
  [ -n "$pf" ]
  [ -n "$gf" ]
  [ "$pf" != "$gf" ]
  for p in "$pf" "$gf"; do
    run_hook guard-destructive.sh "$(write_payload "$p")"
    [ "$(decision)" = deny ] || { echo "write allowed: $p"; false; }
    ln -sf "$p" "$PROJ/lnk"
    run_hook guard-destructive.sh "$(write_payload "$PROJ/lnk")"
    [ "$(decision)" = deny ] || { echo "write allowed through a link: $p"; false; }
    rm -f "$PROJ/lnk"
  done
  run_hook guard-destructive.sh "$(write_payload "$PROJ/src/a.txt")"
  [ -z "$output" ]
}

# --- 0.10.0 (T5): the state rule judges WRITE TARGETS only, computed command
# words are no rule, a subagent deny carries no code.
@test "state names are judged on write targets only" {
  mk_project "$(cfg '"careful":{"patterns":[]}')"
  local c a
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    labels "$c"
    [ -z "$output" ] || { echo "read or pattern labelled: $c -> [$output]"; false; }
    for a in "" agent-1; do
      run_hook guard-destructive.sh "$(bash_payload "$c" "$a")"
      [ "$(decision)" = allow ] || { echo "denied (${a:-main}): $c -> $(reason)"; false; }
    done
  done <<'EOF'
grep -rn careful-grants hooks > /tmp/out
sed -i 's/careful-pending/x/' hooks/lib/careful.sh
git commit -m "fix careful-convert cache naming"
cat /tmp/memokit-1-careful-config
EOF
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    labels "$c"
    printf '%s\n' "$output" | grep -qx 'careful-state' || { echo "labels: $c -> [$output]"; false; }
    for a in "" agent-1; do
      run_hook guard-destructive.sh "$(bash_payload "$c" "$a")"
      [ "$(decision)" = deny ] || { echo "allowed (${a:-main}): $c"; false; }
      reason | grep -qF "approval files are blocked" || { echo "(${a:-main}) $c -> $(reason)"; false; }
      if reason | grep -qE "'(onay|approve) [0-9a-f]{6}'"; then echo "offers a code (${a:-main}): $c"; false; fi
    done
  done <<'EOF'
printf x > /tmp/memokit-1-careful-grants
cp a /tmp/memokit-1-careful-pending
ln -s a /tmp/memokit-1-careful-config
echo x >> /tmp/memokit-1-CAREFUL-ACTIVE-s1
mv a /tmp/memokit-1-Careful-Convert/k
tee /tmp/memokit-1-careful-grants < f
rm -f /tmp/memokit-1-careful-pending-s1
EOF
}

@test "computed command words are not labelled" {
  mk_project
  local c
  for c in '$RM -rf x' '${RM} -rf x' 'sudo $RM -rf x' '/bin/r? -rf x' 'xargs $RM -rf'; do
    labels "$c"
    [ -z "$output" ] || { echo "labelled: $c -> [$output]"; false; }
  done
  labels 'rm -rf x'
  [ "$output" = rm-recursive ]
}

@test "mk_bash_write_targets prints the write targets, ln only when asked" {
  local cmd='echo a >| f1; ls &> f2; echo b | tee -a f3 "f4"; dd if=x of=f5; sed -i.bak s/a/b/ f6; truncate -s 0 f7; cp s f8; mv s f9; install s f10; rsync s f11; touch f12 f13; mkdir -p f14; rm f15; ln -s s f16; grep x f17'
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_bash_write_targets \"\$1\"" _ "$cmd"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' f1 f2 f3 '"f4"' f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15)" ] || { echo "[$output]"; false; }
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_bash_write_targets \"\$1\" ln" _ "$cmd"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' f1 f2 f3 '"f4"' f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16)" ] || { echo "[$output]"; false; }
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; mk_bash_write_targets \"\$1\"" _ 'ls src; git status'
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "subagent destructive deny carries no code and writes no pending line" {
  mk_project "$(cfg '"careful":{"patterns":[]}')"
  cp_gd "rm -rf src" '{"agent_id":"a1"}'
  [ "$(decision)" = deny ]
  reason | grep -q '^\[DMO-CAREFUL\] rm-recursive' || { echo "$(reason)"; false; }
  if reason | grep -qE '[0-9a-f]{6}'; then echo "code in: $(reason)"; false; fi
  reason | grep -qi 'orchestrator' || { echo "no orchestrator hint: $(reason)"; false; }
  cp_pending_exists; [ "$status" -eq 1 ]
  cp_gd "rm -rf src"
  [ "$(decision)" = deny ]
  reason | grep -qE "'onay [0-9a-f]{6}'|'approve [0-9a-f]{6}'" || { echo "main has no code: $(reason)"; false; }
}
