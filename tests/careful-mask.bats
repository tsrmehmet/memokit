#!/usr/bin/env bats
load helpers

# 0.11.0 (narrowed design): quoted text is data. A command built from a small
# syntax set (plain words, quoted strings, ; && || | newline, a few
# redirections, at most one quoted-delimiter heredoc) whose every segment
# starts with a text tool (cd pwd ls cat tee echo printf grep egrep fgrep jq
# head tail wc uniq cut tr diff cmp mkdir touch date stat true test python
# python3) is also read on a masked view: quoted strings that hold a blank are
# replaced by MKQ and the body of a quoted-delimiter heredoc is dropped, so
# "rm -rf" as prose no longer reads as a recursive delete. Everything else
# (awk, sed, rg, sort, git, any $( ) backquote ( ) [ ] { } * ? ! # & < \ outside
# quotes, ...) keeps today's views: the tests below pin both sides.

labels() {
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; mk_resolve_root '{}'; mk_load_config >/dev/null; mk_careful_labels \"\$1\"" _ "$1"
}
mask() {
  run "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; mk_careful_mask \"\$1\"" _ "$1"
}

# no_labels: each argument is one command; none may be labelled.
no_labels() {
  local cmd
  for cmd in "$@"; do
    labels "$cmd"
    [ -z "$output" ] || { echo "false positive: $cmd -> [$output]"; return 1; }
  done
}
# has_label LABEL: each further argument is one command; each must carry LABEL.
has_label() {
  local want="$1" cmd
  shift
  for cmd in "$@"; do
    labels "$cmd"
    printf '%s\n' "$output" | grep -qx "$want" || { echo "missed $want: $cmd -> [$output]"; return 1; }
  done
}
# masked CMD EXPECTED -- the masked view is EXPECTED.
masked() {
  mask "$1"
  [ "$status" -eq 0 ] && [ "$output" = "$2" ] || { echo "mask of: $1 -> status $status [$output], wanted [$2]"; return 1; }
}
# no_mask CMD... -- no masked view (status 1).
no_mask() {
  local cmd
  for cmd in "$@"; do
    mask "$cmd"
    [ "$status" -eq 1 ] || { echo "masked, wanted none: $cmd -> [$output]"; return 1; }
  done
}

@test "observed shapes 1, 2 and 6 carry no label" {
  mk_project
  no_labels \
    $'python3 - <<\'EOF\'\nimport os\nprint("... `rm -rf` ...")\n# note\nEOF' \
    $'cd /x; python3 - <<\'EOF\'\nx = "rm -rf y"\nEOF' \
    "grep -n -E '<<|rm -r' f"
}

@test "observed shapes 3, 4, 5 and 7 stay labelled (pinned: a loosening shows here)" {
  mk_project
  has_label rm-recursive \
    $'cd /x; cat >> f <<\'EOF\'\n- rm -r note\nEOF\necho "- $(date +%Y) note (rm -r hook)" >> f' \
    "cd /x && sed -i '' 's#^rm -rf \"\$S/a\"\$#[ -n \"\$K\" ] || rm -rf \"\$S/a\"#' f.sh" \
    "awk '/^  CMD: rm -r?f? \\/[^ ;&|\$*]*\$/{print}' f" \
    $'python3 - a "$(date +%Y)" <<\'EOF\'\nL.append(f"... rm -rf ...")\nEOF'
}

@test "quoted rm -rf text for a listed tool carries no label" {
  mk_project
  no_labels \
    "grep -n 'rm -rf' f" \
    'echo "rm -rf x"' \
    "echo 'rm -rf x' >> notes.md" \
    "echo 'it''s a rm -rf b'" \
    "echo a 2>&1 | grep 'rm -rf'" \
    "echo a >&2; echo 'rm -rf x' &> o.log" \
    "ls 'a b' && echo 'rm -rf x' | tee 'o p'" \
    "printf '%s\\n' 'rm -rf x' | uniq" \
    "FOO='a b' echo 'rm -rf x'" \
    "FOO=bar jq -r '.a | rm -rf' f" \
    "echo 'rm -rf x' 2>/dev/null" \
    $'cat <<\'E\'OF\nrm -rf x\nEOF\necho done' \
    $'cat <<E"OF"\nrm -rf x\nEOF\necho done' \
    $'cat <<\\EOF\nrm -rf x\nEOF' \
    $'cat <<"EOF"\nrm -rf x\nEOF' \
    $'cat <<-\'EOF\'\n\trm -rf x\n\tEOF\necho ok' \
    $'cat <<\'EOF\' | tr a b\nrm -rf x\nEOF'
}

@test "still labelled: the quoted text is run, or the command is not a text tool" {
  mk_project
  has_label rm-recursive \
    "ssh h 'rm -rf x'" \
    "bash -c 'rm -rf x'" \
    "echo 'rm -rf x' | sh" \
    "xargs sh -c 'rm -rf x'" \
    '"rm" -rf x' \
    "r''m -rf x" \
    'echo "$(rm -rf x)"' \
    'echo "a $(rm -rf x) b"' \
    'echo "a `rm -rf x` b"' \
    'echo "${x:-$(rm -rf y)}"' \
    "echo 'rm -rf x" \
    "\$X 'rm -rf y'" \
    'git commit -m "rm -rf x"' \
    "grep -c 'a b' f && rm -rf x" \
    "echo a&bash -c 'rm -rf x'" \
    "bash <<<'rm -rf x'" \
    "cat <<<'rm -rf x'" \
    "echo it\\'s; rm -rf x" \
    'echo \" ; rm -rf x ; echo "a b"' \
    $'cat <<EOF\n$(rm -rf x)\nEOF' \
    $'cat <<-EOF\n\t$(rm -rf x)\n\tEOF' \
    $'cat <<\'EOF\'\nrm -rf x' \
    $'echo a # it\'s\nrm -rf x\necho \'y z\''
}

@test "still labelled: substitutions, comments and the removed tools (awk sed rg sort)" {
  mk_project
  has_label rm-recursive \
    "echo \$(bash -c 'rm -rf x')" \
    "cat <(sh -c 'rm -rf x')" \
    "echo \`sh -c 'rm -rf x'\`" \
    "awk 'BEGIN{system(\"rm -rf x\")}'" \
    "awk 'BEGIN{\"rm -rf x\" | getline}' f" \
    "awk '{print | \"rm -rf x\"}' f" \
    "sed '1e rm -rf x' f" \
    "sed 's/a/rm -rf x/e' f" \
    "sed -n '/a/w rm -rf x' f" \
    "sed --expression='s/a/rm -rf x/w o' f" \
    "rg --pre 'sh -c \"rm -rf x\"' p" \
    "rg --pre='sh -c \"rm -rf x\"' p" \
    "sort --compress-program='sh -c \"rm -rf x\"' f" \
    "grep -n 'a b' f | sed -n '/rm -rf/p'" \
    "sed -n '/rm -rf/p' f" \
    "echo 'rm -rf x' | sed e" \
    "echo 'rm -rf x' | awk '{ print | \"sh\" }'"
}

@test "still labelled: round-1 bypasses F1 to F9 (HEAD labels them)" {
  mk_project
  # F1: a redirection in front of awk or sed, awk with a pipe to a shell
  has_label rm-recursive \
    "echo 'rm -rf x' | awk <f '{ print | \"sh\" }'" \
    "echo 'rm -rf x' | 2>/dev/null awk '{ print | \"sh\" }'" \
    "echo 'rm -rf x' | 2>&1 awk '{ print | \"sh\" }'" \
    "echo 'rm -rf x' | >&2 awk '{ print | \"sh\" }'" \
    "echo 'rm -rf x' | awk >o '{ print | \"sh\" }'" \
    "echo 'rm -rf x' | awk -v x=1 2>/dev/null '{ print | \"sh\" }'" \
    "echo 'rm -rf x' | sed 2>/dev/null e" \
    "echo 'rm -rf x' | sed <f e"
  # F2: the program text comes from an expansion; printf -v; quoted NAME=
  has_label rm-recursive \
    "P='BEGIN{system(\"rm -rf x\")}'; awk \"\$P\"" \
    "printf -v P '%s' 'BEGIN{system(\"rm -rf x\")}'; awk \"\$P\"" \
    "t=te; awk \"BEGIN{sys\${t}m(\\\"rm -rf x\\\")}\"" \
    "echo 'rm -rf x' | sed \"\$d\"" \
    "printf -v 'a[\$(rm -rf x)]' '%s' 1" \
    "test -v 'a[\$(rm -rf x)]'" \
    "test -R 'a[\$(rm -rf x)]'"
  # F3: arithmetic runs text through array subscripts
  has_label rm-recursive \
    "a=1; echo \$[a[\$(rm -rf x)]]" \
    "echo \$[\${x:-'a[\$(rm -rf x)]'}]" \
    "((z=a[\$(rm -rf x)]))" \
    "echo \"\$[a[\$(rm -rf x)]]\""
  # F4: zsh forms that run quoted text
  has_label rm-recursive \
    "echo *(e:'rm -rf x':)" \
    "echo \${(e)\${:-'\$(rm -rf x)'}}" \
    "cat =(rm -rf x)" \
    "echo \${x:offset}'a b' \$(rm -rf x)"
  # F5: << that is no heredoc
  has_label rm-recursive \
    "((x=1<<\"2\")); echo 'a b'; rm -rf x" \
    "echo \$[1<<\"2\"]; rm -rf x" \
    "echo \${x/<<'E'/}; rm -rf x"
  # F6: awk ++ / hides a pipe to sh
  has_label rm-recursive \
    "echo 'rm -rf x' | awk '{ i++ / 2; print | \"sh\" }'" \
    "echo 'rm -rf x' | awk '{ i-- / 2; print | \"sh\" }'"
}

@test "still labelled: a plain \$NAME in double quotes is fine, but not as a command" {
  mk_project
  has_label rm-recursive \
    "P='rm -rf x'; \$P" \
    "P='rm -rf x'; eval \"\$P\"" \
    "P='rm -rf x'; sh -c \"\$P\"" \
    "P='rm -rf x'; \"\$P\"" \
    "A='rm -rf x' echo 'a b'; bash -c 'rm -rf x'"
}

@test "still labelled: G1 a quoted value or argument that a shell evaluates as arithmetic" {
  mk_project
  has_label rm-recursive \
    "OPTIND='a[\$(rm -rf x)]'" \
    "HISTCMD='a[\$(rm -rf x)]'" \
    "OPTIND='a[\`rm -rf x\`]'" \
    'OPTIND="a[\$(rm -rf x)]"' \
    "cd . && HISTCMD='a[\$(rm -rf x)]' && pwd" \
    "SECONDS='path[\$(rm -rf x)]'" \
    "OPTIND='path[\$(rm -rf x)]' true" \
    "y='path[\$(rm -rf x)]'; echo \"\$PWD[y]\"" \
    "echo 'a b \${x:-\$(rm -rf x)}'" \
    "echo 'a b \$[\$(rm -rf x)]'" \
    "echo 'a b \$((a[\$(rm -rf x)]))'"
}

@test "still labelled: H1 \$( split across quoted strings, H2 pieces joined at run time" {
  mk_project
  has_label rm-recursive \
    "OPTIND='a[''\$''(rm -rf x)]'" \
    "OPTIND='a['\"\\\$\"'(rm -rf x)]'" \
    "OPTIND=a'[''\$''(rm -rf x)]'" \
    "cd . && HISTCMD='a[''\$''(rm -rf x)]' && pwd" \
    "y='path[''\$''(rm -rf x)]'; OPTIND=y" \
    "SECONDS='path[''\$''(rm -rf x)]'" \
    "OPTIND='path[''\$''(rm -rf x)]' true" \
    "printf %d 'path[''\$''(rm -rf x)]'" \
    "y='path[''\$''(rm -rf x)]'; echo \"\$PWD[y]\"" \
    "'[' -v 'path[''\$''(rm -rf x)]' ']'" \
    "a='path['; b='\$'; c='(rm -rf x)]'; printf %d \"\$a\$b\$c\"" \
    "a='path['; b=\"\\\$\"; c='(rm -rf x)]'; printf %d \"\$a\$b\$c\"" \
    "a='path['; b='\$'; c='(rm -rf x)]'; printf '%*s' \"\$a\$b\$c\" z" \
    "a='path['; b='\$'; c='(rm -rf x)]'; '[' -v \"\$a\$b\$c\" ']'"
}

@test "still labelled: H3 a segment without a command word (zsh runs NULLCMD), H4 [ -v" {
  mk_project
  has_label rm-recursive \
    $'NULLCMD=sh; <<\'E\'\nrm -rf x\nE' \
    $'NULLCMD=sh; <<\'E\' | cat\nrm -rf x\nE' \
    $'cd . && NULLCMD=sh && <<\'E\' && echo ok\nrm -rf x\nE' \
    $'echo \'a b\'; NULLCMD=sh; <<-\'E\'\n\trm -rf x\n\tE' \
    $'READNULLCMD=sh; <<\'E\'\nrm -rf x\nE' \
    $'NULLCMD=sh <<\'E\'\nrm -rf x\nE' \
    $'<<\'E\'\nrm -rf x\nE' \
    "NULLCMD=sh; >o; echo 'a b'; rm -rf x" \
    "echo 'a b' | >o; rm -rf x"
}

@test "still labelled: G2 zsh reads quoted arguments as arithmetic" {
  mk_project
  has_label rm-recursive \
    "printf %d 'path[\$(rm -rf x)]'" \
    "printf '%*s' 'path[\$(rm -rf x)]' y" \
    'printf %d "path[\$(rm -rf x)]"' \
    'printf %d "path[\`rm -rf x\`]"' \
    'echo "$PWD[path[\$(rm -rf x)]]"' \
    'echo "a \$(rm -rf x) b"' \
    "echo 'a [b] \$c d; rm -rf x'"
}

@test "still labelled: G3 quoted text that python runs from another segment" {
  mk_project
  has_label rm-recursive \
    "echo 'import os; os.system(\"rm -rf x\")' | python3" \
    "printf '%s\\n' 'import os; os.system(\"rm -rf x\")' | python3 -" \
    "echo 'import os; os.system(\"rm -rf x\")' > p.py && python3 p.py" \
    "echo 'rm -rf x' > s.sh && python3 -c 'import os; os.system(\"sh s.sh\")'" \
    $'cat <<\'EOF\' | python3\nimport os\nos.system("rm -rf x")\nEOF'
}

@test "the masker awk runs in the C locale even when LC_ALL is unset" {
  local out
  out="$(unset LC_ALL; LANG=tr_TR.UTF-8 "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; mk_careful_mask \"\$1\"" _ "echo 'ışık b'")"
  [ "$out" = "echo MKQ" ] || { echo "[$out]"; false; }
  # a multibyte word outside quotes is outside the syntax set in any locale
  out="$(unset LC_ALL; LANG=C.UTF-8 "$MK_BASH" -c ". '$HOOKS/lib/common.sh'; . '$HOOKS/lib/careful.sh'; mk_careful_mask \"\$1\"" _ "echo 'ışık b' é" || true)"
  [ -z "$out" ]
}

@test "heredoc: two on one line or in the command, an unquoted or odd delimiter, no end" {
  mk_project
  has_label rm-recursive \
    $'cat <<\'A\'; cat <<\'B\'\nrm -rf x\nA\nrm -rf y\nB' \
    $'cat <<\'A\'\nx\nA\ncat <<\'B\'\nrm -rf y\nB' \
    $'cat <<\'EOF\'\nrm -rf x\nEOF2' \
    $'cat <<$D\nrm -rf x\n$D' \
    $'cat <<EOF\nrm -rf x\nEOF' \
    $'cat <<-EOF\n\trm -rf x\n\tEOF' \
    $'cat <<\'EOF\'\nrm -rf x\n\tEOF'
}

@test "gap (user decision): python3 is a text tool, its program is not read" {
  mk_project
  no_labels \
    $'python3 - <<\'EOF\'\nimport os\nos.system("rm -rf x")\nEOF'
  # only a heredoc body is data for python: a quoted argument is read as before
  has_label rm-recursive \
    "python3 -c 'import os; os.system(\"rm -rf x\")'" \
    "python -c 'x = \"rm -rf y\"'" \
    "python3 -c 'a b' - <<'EOF'; echo 'rm -rf x' | sh
x
EOF"
}

@test "X1: only the recursive-delete rule reads the masked view; SQL stays on the raw text" {
  mk_project
  has_label sql-destructive \
    $'python3 - <<\'EOF\'\nimport sqlite3\nc = sqlite3.connect(\'probe.db\')\nc.execute(\'DROP TABLE users\')\nc.commit()\nEOF' \
    $'cd db && python3 - <<\'EOF\'\nimport sqlite3\ncon = sqlite3.connect(\'probe.db\')\ncon.execute("DELETE FROM users")\ncon.commit()\nEOF'
}

@test "X1: git text in a python heredoc body is labelled as before" {
  mk_project
  has_label git-force-push \
    $'python3 - <<\'EOF\'\nimport subprocess\nprint("x y")\ngit push -f origin main\nEOF'
  has_label git-reset-hard \
    $'python3 - <<\'EOF\'\nprint("x y")\ngit reset --hard HEAD\nEOF'
}

@test "X1: ef, kubectl, helm and docker text in a python heredoc body is labelled as before" {
  mk_project
  has_label ef-database-drop \
    $'python3 - <<\'EOF\'\nprint("x y")\ndotnet ef database drop\nEOF'
  has_label kubectl-delete \
    $'python3 - <<\'EOF\'\nprint("x y")\nkubectl delete pod web\nEOF'
  has_label helm-uninstall \
    $'python3 - <<\'EOF\'\nprint("x y")\nhelm uninstall web\nEOF'
  has_label docker-prune \
    $'python3 - <<\'EOF\'\nprint("x y")\ndocker system prune\nEOF'
}

@test "X1: a quoted string with git text, with rm text beside it, keeps the git label only for the git rule" {
  mk_project
  has_label git-force-push \
    $'python3 - <<\'EOF\'\ngit push -f origin main\nos.system("rm -rf x")\nEOF'
  labels $'python3 - <<\'EOF\'\ngit push -f origin main\nos.system("rm -rf x")\nEOF'
  ! printf '%s\n' "$output" | grep -qx rm-recursive
}

@test "mask: quoted strings with a blank become MKQ, one-word strings stay" {
  masked "echo 'a b'" 'echo MKQ'
  masked "echo 'ab'" "echo 'ab'"
  masked "echo ''" "echo ''"
  masked 'echo "a b"' 'echo MKQ'
  masked 'echo "ab"' 'echo "ab"'
  masked $'echo \'a\nrm -rf x\nb\'' 'echo MKQ'
  masked "echo 'a'\"b c\"'d'" "echo 'a'MKQ'd'"
  masked "echo 'r' 'm' '-rf' x" "echo 'r' 'm' '-rf' x"
  masked "echo \"a \\\" b\"" 'echo MKQ'
  masked $'echo "a b \\\nrm -rf x" c' 'echo MKQ c'
  masked "echo 'a b' 2>&1 | grep 'c d'" 'echo MKQ 2>&1 | grep MKQ'
  masked "echo 'a b' >&2" 'echo MKQ >&2'
  masked "echo 'a b' &>o.log" 'echo MKQ &>o.log'
  masked "A=b X='c d' cat 'e f' >> g" 'A=b X=MKQ cat MKQ >> g'
}

@test "mask: python segments keep their quoted arguments" {
  masked "python3 -c 'a b'; echo 'c d'" "python3 -c 'a b'; echo 'c d'"
  masked "echo 'c d' | python3" "echo 'c d' | python3"
  masked $'python3 - \'a b\' <<\'EOF\'\nx y\nEOF\necho \'c d\'' $'python3 - \'a b\' <<\'EOF\'\necho \'c d\''
  # with a python segment, a heredoc fed to another tool is not masked either
  masked $'cat <<\'EOF\' | python3\nx y\nEOF' $'cat <<\'EOF\' | python3\nx y\nEOF'
}

@test "mask: heredoc bodies" {
  masked $'cat <<\'EOF\' | tr a b\nx y\nEOF\nls' $'cat <<\'EOF\' | tr a b\nls'
  masked $'cat <<"EOF"\nx y\nEOF\nls' $'cat <<"EOF"\nls'
  masked $'cat <<\\EOF\nx y\nEOF\nls' $'cat <<\\EOF\nls'
  masked $'cat <<\'E\'OF\nx y\nEOF\nls' $'cat <<\'E\'OF\nls'
  masked $'cat <<E"OF"\nx y\nEOF\nls' $'cat <<E"OF"\nls'
  masked $'cat <<-\'EOF\'\n\tx y\n\tEOF\nls' $'cat <<-\'EOF\'\nls'
  masked $'cat <<\'EOF\'\nx y\nEOF' "cat <<'EOF'"
  masked $'cat <<\'EOF\'\n\nEOF\nls' $'cat <<\'EOF\'\nls'
  # a delimiter line with leading tabs is a delimiter only after <<-
  masked $'cat <<\'EOF\'\nx\n\tEOF\nEOF\nls' $'cat <<\'EOF\'\nls'
  # a quote in the heredoc line, a quote in the body
  masked $'cat <<\'EOF\' "a b"\nit\'s\nEOF\nls' $'cat <<\'EOF\' MKQ\nls'
}

@test "mask: no masked view for what is outside the syntax set" {
  no_mask \
    "echo 'a b" \
    'echo "a b' \
    $'cat <<\'EOF\'\nx y' \
    $'cat <<\'EOF\'\nx y\nEOFX' \
    $'cat <<\'A\'; cat <<\'B\'\nx\nA\ny\nB' \
    $'cat <<\'A\'\nx\nA\ncat <<\'B\'\ny\nB' \
    'cat <<EOF' \
    'cat <<$D' \
    'cat <<' \
    "cat <<<'a b'" \
    'echo $(date)' \
    'echo `date`' \
    'echo $x "a b"' \
    'echo ${x} "a b"' \
    "echo \$'a b'" \
    'echo "$(date)"' \
    'echo "a `date` b"' \
    'echo "${x:-b}"' \
    'echo "$[1+2] a"' \
    'echo "$((1+2)) a"' \
    'cat <(ls)' \
    'tee >(cat)' \
    'cat =(ls)' \
    'echo a # c' \
    'echo "a b" #c' \
    'echo a#b' \
    'echo a\ b "c d"' \
    'echo "a b" \' \
    'echo * "a b"' \
    'echo ? "a b"' \
    'echo ! "a b"' \
    'echo { "a b"' \
    'echo } "a b"' \
    'echo [a] "a b"' \
    'echo (a) "a b"' \
    '(echo "a b")' \
    '{ echo "a b"; }' \
    'echo "a b" &' \
    'echo "a b" & echo c' \
    'echo "a b" |& cat' \
    'cat < f "a b"' \
    'cat <> f "a b"' \
    'echo "a b" >| f' \
    'echo "a b" > "f g"' \
    'echo "a b" >' \
    'echo "a b" > $f' \
    'echo "a b" 1> f' \
    'echo "a b" 3>&1' \
    'echo "a b" ;; echo c' \
    'echo é "a b"' \
    'echo a; sed -n "a b" f' \
    'awk "a b" f' \
    'rg "a b" f' \
    'sort "a b"' \
    'git status "a b"' \
    'ssh h "a b"' \
    'sh -c "a b"' \
    'bash <<"EOF"
a b
EOF' \
    'echo "a b" | sh' \
    '"rm" "a b"' \
    '$X "a b"' \
    '"$X" "a b"' \
    '-n "a b"' \
    '>f echo "a b"; true | rm "a b"' \
    'PATH=. echo "a b"' \
    'IFS=x echo "a b"' \
    'path=. echo "a b"' \
    'fpath=. echo "a b"' \
    'cdpath=. echo "a b"' \
    'manpath=. echo "a b"' \
    'module_path=. echo "a b"' \
    'LD_PRELOAD=x echo "a b"' \
    'DYLD_INSERT_LIBRARIES=x echo "a b"' \
    'BASH_ENV=x echo "a b"' \
    'X="$a" echo "a b"' \
    'X+=1 echo "a b"' \
    'X=1 Y= "a b"' \
    'echo "$HOME b"' \
    'echo "a b $"' \
    "echo 'a b \$'" \
    "echo 'a b \`'" \
    'echo "a b \$"' \
    "'[' -v 'a b' ']'" \
    "test -v 'a b'; echo 'c d'" \
    "X=1; echo 'a b'" \
    "X='a b'" \
    "echo 'a b' | >o" \
    $'<<\'E\'\nx y\nE' \
    $'cat <<\'$D\'\nx y\n$D' \
    "printf -v x 'a b'" \
    "printf -vx '%s' 'a b'" \
    "test -v 'a b'" \
    "test -R 'a b'" \
    "'cd pwd' 'a b'"
}

@test "mask: plain syntax still masks (words, redirections, prefixes, separators)" {
  masked "cd /x/y-z_1.2 && ls 'a b' | wc -l; true || echo 'c d'" 'cd /x/y-z_1.2 && ls MKQ | wc -l; true || echo MKQ'
  masked $'echo \'a b\'\n\necho c' $'echo MKQ\n\necho c'
  masked "echo a:b,c@d%e^f~g+h=i 'x y'" "echo a:b,c@d%e^f~g+h=i MKQ"
  masked "A=1 B=2 cat 'a b'" "A=1 B=2 cat MKQ"
  masked "echo 'a b' 2>> log" "echo MKQ 2>> log"
  masked "echo 'a b' &>> log" "echo MKQ &>> log"
  masked "test -n 'a b' && true" "test -n MKQ && true"
  masked "echo 'a b'; echo 2" "echo MKQ; echo 2"
}

@test "approval, state and project patterns stay on the raw text" {
  mk_project '{"version":1,"project":{"name":"D","tag":"DMO"},"language":"en","guardedDirs":["src"],"careful":{"patterns":[{"match":"flyctl deploy","label":"fly"}]}}'
  # a project pattern inside quoted text is still seen (raw views)
  has_label fly "echo 'flyctl deploy now'"
  # a state file written by a masked command is still careful-state
  has_label careful-state "echo 'a b' > /tmp/x/careful-grants"
  has_label careful-state $'cat >> /tmp/x/careful-pending <<\'EOF\'\nx y\nEOF'
}

now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }

@test "a 60 KiB command of quoted prose is decided inside the guard budget" {
  mk_project
  if locale -a 2>/dev/null | grep -qi '^tr_TR\.utf-\{0,1\}8$'; then
    export LANG=tr_TR.UTF-8 LC_ALL=tr_TR.UTF-8
  else
    export LANG=C.UTF-8 LC_ALL=C.UTF-8
  fi
  local prose cmd t0 t1 ms
  prose="$(awk 'BEGIN { for (i = 0; i < 2100; i++) printf "%s", "never rm -rf the lorem ipsum " }')"
  cmd="echo '$prose'"
  [ "${#cmd}" -gt 60000 ] && [ "${#cmd}" -lt 65536 ]
  t0="$(now_ms)"
  run_hook guard-destructive.sh "$(bash_payload "$cmd")"
  t1="$(now_ms)"
  ms=$((t1 - t0))
  echo "60 KiB prose: ${ms} ms" >&3
  [ "$status" -eq 0 ]
  [ "$(decision)" = allow ] || { echo "decision $(decision): ${output:0:200}"; false; }
  [ "$ms" -lt 3000 ] || { echo "${ms} ms"; false; }
  # the same text in front of a real delete is still denied, in time
  t0="$(now_ms)"
  run_hook guard-destructive.sh "$(bash_payload "$cmd; rm -rf x")"
  t1="$(now_ms)"
  ms=$((t1 - t0))
  [ "$(decision)" = deny ] || { echo "decision $(decision)"; false; }
  [ "$ms" -lt 3000 ] || { echo "${ms} ms"; false; }
}

@test "a 64 KiB command of 4600 quoted heredocs is decided as before, inside the guard budget" {
  mk_project
  local cmd t0 t1 ms
  cmd="$(awk 'BEGIN { for (i = 0; i < 4600; i++) printf "cat <<%sE%s\nx\nE\n", "\047", "\047" }')"
  [ "${#cmd}" -gt 64000 ] && [ "${#cmd}" -lt 65536 ]
  t0="$(now_ms)"
  run_hook guard-destructive.sh "$(bash_payload "$cmd")"
  t1="$(now_ms)"
  ms=$((t1 - t0))
  echo "4600 heredocs: ${ms} ms" >&3
  [ "$status" -eq 0 ]
  [ "$(decision)" = allow ] || { echo "decision $(decision): ${output:0:200}"; false; }
  [ "$ms" -lt 3000 ] || { echo "${ms} ms"; false; }
  # a real delete after them is denied, in time
  cmd="${cmd:0:65000}
rm -rf x"
  t0="$(now_ms)"
  run_hook guard-destructive.sh "$(bash_payload "$cmd")"
  t1="$(now_ms)"
  ms=$((t1 - t0))
  [ "$(decision)" = deny ] || { echo "decision $(decision)"; false; }
  [ "$ms" -lt 3000 ] || { echo "${ms} ms"; false; }
}
