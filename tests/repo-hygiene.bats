#!/usr/bin/env bats
load helpers
# Single home of the project-name list; this file is excluded from the scan.
@test "no project names outside docs/" {
  run bash -c "cd '$MK_REPO' && git ls-files | grep -v '^docs/' | grep -v '^tests/repo-hygiene.bats\$' | xargs grep -Eil 'shiftbox|brightfuture|smartvision|insanvesirlari|sırları|shushadiamond|shusha|smartstore|redevents' || true"
  [ -z "$output" ]
}
@test "no legacy env prefixes" {
  run bash -c "cd '$MK_REPO' && git ls-files | grep -v '^docs/' | grep -v '^tests/repo-hygiene.bats\$' | xargs grep -En '\b(IVS|SBX|SD|BF)_[A-Z]' || true"
  [ -z "$output" ]
}
@test "README covers install, init, config, kill switch" {
  for s in '/plugin marketplace add tsrmehmet/memokit' '/plugin install memokit@memokit' 'claude plugin install memokit@memokit --scope user' '/memokit:init' 'memokit.json' 'MEMOKIT_GUARD_OFF' 'Türkçe'; do
    grep -q "$s" "$MK_REPO/README.md" || { echo "missing: $s"; false; }
  done
}
@test "README documents only env vars that exist in hooks" {
  for v in $(grep -oE 'MEMOKIT_[A-Z_]+' "$MK_REPO/README.md" | sort -u); do
    grep -rq "$v" "$MK_REPO/hooks" || { echo "unknown env var: $v"; false; }
  done
}
@test "README install is at user level, without the old per-project warning" {
  f="$MK_REPO/README.md"
  grep -qF 'enabledPlugins["memokit@memokit"]' "$f" || { echo "no enabledPlugins note"; false; }
  grep -qF '"defaultEnabled": true' "$f" || { echo "no defaultEnabled note"; false; }
  ! grep -qF -e 'Do not enable memokit at user level' -e '--scope local' -e 'etkinleştirmeyin' "$f" || { echo "old per-project install text left"; false; }
}
@test "README: MEMOKIT_INIT_HINT row describes when the hint fires (M1)" {
  row="$(grep -F '`MEMOKIT_INIT_HINT=1`' "$MK_REPO/README.md")"
  lacks "$row" 'once-per-session'
  printf '%s' "$row" | grep -qF 'every SessionStart' || { echo "row: $row"; false; }
  printf '%s' "$row" | grep -qF '.claude/hooks' || { echo "row: $row"; false; }
}
@test "version bump rule is documented in README and CHANGELOG (I5)" {
  grep -qF 'bumps `version` in `.claude-plugin/plugin.json`' "$MK_REPO/README.md"
  sed -n '1,4p' "$MK_REPO/CHANGELOG.md" | grep -qF '.claude-plugin/plugin.json'
}
@test "README has no Remote changes section and no zsh requirement" {
  run grep -n '^## Remote changes' "$MK_REPO/README.md"
  [ "$status" -eq 1 ]
  run grep -n -i 'zsh' "$MK_REPO/README.md"
  [ "$status" -eq 1 ]
  for w in 'change window' 'memokit-window' 'close-window' 'check-integrity' 'record-permission' 'remote.hosts' 'remote.windowMinutes'; do
    run grep -n -F -- "$w" "$MK_REPO/README.md"
    [ "$status" -eq 1 ] || { echo "README still names: $w"; false; }
  done
  # the replacement paragraph and the F3 residual are there
  grep -qxF '## What these guards are for' "$MK_REPO/README.md"
  sec="$(awk '/^## What these guards are for/{p=1;next} /^## /{p=0} p' "$MK_REPO/README.md")"
  printf '%s' "$sec" | grep -qF "Claude Code's sandbox"
  printf '%s' "$sec" | grep -qF '**Subdirectory launch.**'
}
@test "changelog: the entry matches plugin.json version, core manifests agree and are not ahead" {
  v="$(jq -r .version "$MK_REPO/.claude-plugin/plugin.json")"
  [ "$v" = "0.16.1" ]
  # core/ did not change since 0.16.0
  c="$(jq -r .version "$MK_REPO/core/.codex-plugin/plugin.json")"
  [ "$(jq -r .version "$MK_REPO/core/.antigravity-plugin/plugin.json")" = "$c" ]
  [ "$(printf '%s\n%s\n' "$c" "$v" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)" = "$c" ]
  sed -n '5,12p' "$MK_REPO/CHANGELOG.md" | grep -qF "## $v "
  sec="$(awk '/^## 0\.16\.0/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  for w in '### Changed' '### Copilot' '### Codex' '### Limits' 'asked for their roles once' 'stand-in' \
    'approval of the hooks' 'adapter'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
}
@test "README 0.16.0: a section per tool, updates, roles per tool without built-in models" {
  f="$MK_REPO/README.md"
  for h in '## Copilot CLI' '## VS Code (Copilot)' '## Grok Build' '## Updates'; do
    grep -qxF -- "$h" "$f" || { echo "missing: $h"; false; }
  done
  for h in 'Copilot CLI' 'VS Code (Copilot)' 'Grok Build'; do
    sec="$(awk -v h="## $h" '$0==h{p=1;next} /^## /{p=0} p' "$f")"
    for w in 'memokit init' 'Open a new session in your project' 'Measured with' 'Limits'; do
      printf '%s' "$sec" | grep -qF -- "$w" || { echo "$h missing: $w"; false; }
    done
  done
  sec="$(awk '/^## Copilot CLI$/{p=1;next} /^## /{p=0} p' "$f")"
  for w in 'copilot plugin marketplace add tsrmehmet/memokit' 'copilot plugin install memokit@memokit' \
    'copilot plugin update memokit@memokit' 'MEMOKIT_GUARD_OFF=1 copilot' '1.0.129' '1.0.15'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "missing: $w"; false; }
  done
  sec="$(awk '/^## Roles and external models/{p=1;next} /^## /{p=0} p' "$f")"
  for w in '"claude"' '"copilot"' 'stand-in' 'no built-in models'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "missing: $w"; false; }
  done
  for w in 'keeps its default' 'default `opus`' 'default: `opus`' 'always run on Opus' 'Opus batch review' \
    'varsayılan: `sonnet`' 'Opus ile tüm batch'; do
    run grep -n -F -- "$w" "$f"
    [ "$status" -eq 1 ] || { echo "README still says: $w"; false; }
  done
  tr="$(awk '/^## Türkçe/{p=1} p' "$f")"
  for w in 'Copilot CLI' 'VS Code' 'Grok Build' 'copilot plugin update memokit@memokit' 'MEMOKIT_GUARD_OFF=1 copilot'; do
    printf '%s' "$tr" | grep -qF -- "$w" || { echo "Turkish missing: $w"; false; }
  done
}
@test "changelog: 0.15.0 entry is still present" {
  sec="$(awk '/^## 0\.15\.0/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  for w in '### Orchestrator' '### Roles and external models' '### Content projects' '### Code projects' '### Codex' '### Limits' \
    'delegate.md' 'AGENTS.md' 'review.model' 'parallel.auto' 'approval of the hooks' 'macOS'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
}
@test "README 0.15.0: roles section, saving line, no fixed-model sentences" {
  f="$MK_REPO/README.md"
  grep -qxF '## Roles and external models' "$f"
  sec="$(awk '/^## Roles and external models/{p=1;next} /^## /{p=0} p' "$f")"
  for w in '"fallback": false' 'Fable' '.env' 'secrets/' 'macOS' 'not tokens in total' '216k' '57k'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "missing: $w"; false; }
  done
  for w in 'Sonnet `memokit:coder`' 'Opus `memokit:reviewer`' 'every review runs on Opus' 'non-Opus notice' 'not measured yet' 'henüz ölçülmedi'; do
    run grep -n -F -- "$w" "$f"
    [ "$status" -eq 1 ] || { echo "README still says: $w"; false; }
  done
}
@test "changelog: 0.14.0 entry is still present" {
  sec="$(awk '/^## 0\.14\.0/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  for w in '### Antigravity' '### Content projects' '### Codex' '### Limits'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
}
@test "changelog: 0.13.0 entry is still present" {
  sec="$(awk '/^## 0\.13\.0/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  for w in '### Content projects' '### Codex' '### Claude Code hooks and skills' '### Limits'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
}
@test "changelog: 0.12.0 entry is still present" {
  sec="$(awk '/^## 0\.12\.0/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  for w in '### Hooks' '### Working model'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
}
@test "changelog: 0.11.6 entry is still present" {
  sec="$(awk '/^## 0\.11\.6/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  for w in '### Discover' '### Temp'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
}
@test "changelog: 0.11.5 entry is still present" {
  sec="$(awk '/^## 0\.11\.5/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  printf '%s' "$sec" | grep -qF -- '### Init'
}
@test "changelog: 0.11.4 entry is still present" {
  sec="$(awk '/^## 0\.11\.4/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  printf '%s' "$sec" | grep -qF -- '### Init'
}
@test "changelog: 0.10.0 entry is still present" {
  sec="$(awk '/^## 0\.10\.0/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  for w in '### BREAKING' '### Kept' '### Known residuals'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
}
@test "changelog: 0.9.2 entry is still present" {
  sec="$(awk '/^## 0\.9\.2/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  printf '%s' "$sec" | grep -qF '### Handoff close check'
}
@test "changelog: 0.9.1 entry is still present" {
  sec="$(awk '/^## 0\.9\.1/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  printf '%s' "$sec" | grep -qF '### Init inventory'
}
@test "changelog: 0.9.0 entry is still present" {
  sec="$(awk '/^## 0\.9\.0/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  printf '%s' "$sec" | grep -qF '### New-project flow'
  printf '%s' "$sec" | grep -qF '### Review'
  printf '%s' "$sec" | grep -qF '### Session start'
  printf '%s' "$sec" | grep -qF '### CI and tests'
}
@test "changelog: 0.8.8 entry is still present" {
  sec="$(awk '/^## 0\.8\.8/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  printf '%s' "$sec" | grep -qF '### Guards'
  printf '%s' "$sec" | grep -qF '### Session start'
}
@test "changelog: 0.8.7 entry is still present" {
  sec="$(awk '/^## 0\.8\.7/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  printf '%s' "$sec" | grep -qF '### Guards'
  printf '%s' "$sec" | grep -qF '### Locks'
}
@test "changelog: 0.8.6 entry is still present" {
  awk '/^## 0\.8\.6/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md" | grep -qF '### Guards'
}
@test "changelog: 0.8.5 entry is still present" {
  awk '/^## 0\.8\.5/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md" | grep -qF '### Guards'
}
@test "changelog: 0.8.4 entry is still present" {
  awk '/^## 0\.8\.4/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md" | grep -qF '### Guards'
}
@test "changelog: 0.8.3 entry is still present" {
  awk '/^## 0\.8\.3/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md" | grep -qF '### Guards'
}
@test "changelog: 0.8.2 entry is still present" {
  sec="$(awk '/^## 0\.8\.2/{p=1;next} /^## /{p=0} p' "$MK_REPO/CHANGELOG.md")"
  for w in '### Guards' '### Integrity' '### CI' '### Learn'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
}
@test "changelog: 0.8.1 entry is still present" {
  grep -qF '## 0.8.1 ' "$MK_REPO/CHANGELOG.md"
}
@test "changelog: 0.8.0 entry is still present" {
  grep -qF '## 0.8.0 ' "$MK_REPO/CHANGELOG.md"
}
@test "no references into docs/ from shipped files" {
  run bash -c "cd '$MK_REPO' && git grep -n -e 'docs/specs' -e 'docs/plans' -- . ':!docs/' ':!tests/repo-hygiene.bats'; test \$? -eq 1"
  [ "$status" -eq 0 ]
}
@test "tests leave no memokit state in the real temp dir" {
  # Live sessions write memokit-* files there too, so count nothing: assert
  # that nothing carries THIS fixture project's hash (or the 'none' hash).
  mk_project
  run_hook guard-destructive.sh "$(bash_payload 'rm -rf src')"
  run_hook session-start.sh "$(jq -nc --arg cwd "$PROJ" '{source:"startup",session_id:"hyg1",cwd:$cwd}')"
  h="$(printf '%s' "$PROJ" | cksum | cut -d' ' -f1)"
  hn="$(printf '%s' none | cksum | cut -d' ' -f1)"
  run bash -c 'ls "$1" | grep -E "^memokit-($2|$3)-" || true' _ "$MK_REAL_TMPDIR" "$h" "$hn"
  [ -z "$output" ]
  # And the state really did land in the private per-test dir.
  [ -n "$(ls "$TMPDIR" | grep "^memokit-$h-")" ]
}
@test "test fixtures live in bats's run dir, never loose in the real temp dir" {
  # Earlier runs may have left mkproj.* there; judge only this test's own
  # fixtures, by name, and the helpers that make them.
  local f p rd bin
  rd="$(cd -P "$BATS_RUN_TMPDIR" && pwd -P)"
  mk_project; p="$PROJ"
  legacy_project
  wt_repo
  mk_temp_tree
  bin="$(path_without jq)"
  for f in "$p" "$PROJ" "$HOME" "$R" "$TROOT_LOGICAL" "$bin"; do
    case "$(cd -P "$f" && pwd -P)/" in "$rd"/*) ;; *) echo "fixture outside the bats run dir: $f"; false ;; esac
    [ ! -e "${MK_REAL_TMPDIR%/}/${f##*/}" ] || { echo "left in the real temp dir: $f"; false; }
  done
  # No test builds a path directly under BATS_TMPDIR (the real temp dir).
  run grep -nE '\$\{?BATS_TMPDIR(:-/tmp)?\}?/' "$MK_REPO"/tests/*.bats "$MK_REPO"/tests/*.bash
  [ -z "$output" ] || { echo "$output"; false; }
}
# GitHub Actions starts every step with SIGPIPE ignored: a writer feeding a
# reader that may stop early (grep -q/-m, head) then gets EPIPE and prints
# "write error: Broken pipe" into the hook output. tests/lint-pipe-writers.awk
# follows pipelines over several lines: every writer upstream of such a reader
# carries 2>/dev/null or sits inside a closer (} ) done) that does.
# Not modelled: awk `exit` readers, `while read ... break`; the `{` split also
# hits `${x}`; writers upstream of a mid-pipeline `{`, `(` or `$(` are dropped.
@test "repo-hygiene: the pipe-writer lint flags every bad shape in its fixture" {
  run awk -f "$MK_REPO/tests/lint-pipe-writers.awk" "$MK_REPO/tests/fixtures/lint/pipe-writers.sh"
  got="$(printf '%s\n' "$output" | cut -d: -f2 | sort -nu | tr '\n' ' ')"
  [ "$got" = "4 5 7 9 10 12 13 16 " ] || { echo "flagged: $got"; echo "$output"; false; }
}
# An apostrophe in a heredoc body opens a quote the awk never closes: it must
# say so (name the file, exit 1) instead of silently skipping what follows.
@test "repo-hygiene: the pipe-writer lint reports a file that ends inside a quote" {
  run awk -f "$MK_REPO/tests/lint-pipe-writers.awk" "$MK_REPO/tests/fixtures/lint/unbalanced.sh" "$MK_REPO/tests/fixtures/lint/pipe-writers.sh"
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -q 'unbalanced\.sh: unbalanced quote at end of file'
  # the next file is still linted
  printf '%s\n' "$output" | grep -q 'pipe-writers\.sh:4:'
}
@test "hooks: no writer piped into grep -q/-m or head is left loud" {
  cd "$MK_REPO"
  run awk -f tests/lint-pipe-writers.awk hooks/*.sh hooks/lib/*.sh skills/*/scripts/*.sh core/bin/*.sh core/lib/*.sh core/codex/*.sh core/antigravity/*.sh
  [ -z "$output" ] || { echo "$output"; false; }
}
# macOS bash 3.2 does not stop on a failing `[[ ... ]]` that is not the last
# command of a function, and a negated `! cmd` never stops any bash: such a
# line in the middle of a test stays green when it should be red. Every one
# carries `|| false` (or sits last in its test).
# Not modelled: `||`/`&&` inside quoted strings, inline `do ...; done` and
# `{ ...; }` forms, backslash continuations, and `[[ a ]]; cmd` where a
# trailing `|| false` would only cover `cmd`.
@test "repo-hygiene: no bare [[ ]] or ! assert sits in the middle of a bats test" {
  cd "$MK_REPO"
  run awk '
    function bare(l) {
      if (l ~ /\|\|/ || l ~ /\\[ \t]*$/) return 0
      if (l ~ /(^[ \t]+|;[ \t]*)(\[\[|!) /) {
        if (l ~ /&&/ && l !~ /&&[ \t]+(\[\[|!)[ \t]/) return 0
        return 1
      }
      return 0
    }
    FNR == 1 { intest = 0; pend = "" }
    /^@test / { intest = 1; pend = ""; next }
    intest && /^}/ { intest = 0; pend = ""; next }
    !intest { next }
    /^[ \t]*$/ || /^[ \t]*#/ { next }
    {
      if (pend != "") print pend
      pend = ""
      if (bare($0)) pend = FILENAME ":" FNR ": " $0
    }
  ' tests/*.bats
  [ -z "$output" ] || { echo "bare assert mid-test (append || false):"; echo "$output"; false; }
}
