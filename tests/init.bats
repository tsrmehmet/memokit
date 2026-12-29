#!/usr/bin/env bats
load helpers
INIT() { "$MK_BASH" "$MK_REPO/skills/init/scripts/memokit-init.sh" "$@"; }

@test "detect: non-git" { d="$(mktemp -d)"; run INIT detect "$d"; printf '%s' "$output" | jq -e '.git == false'; }
@test "detect: dotnet + node stack, not configured" {
  mk_project none; touch "$PROJ/App.sln"; printf '{}' > "$PROJ/package.json"
  run INIT detect "$PROJ"
  printf '%s' "$output" | jq -e '.git and (.configured|not) and (.stack|index("dotnet")) and (.stack|index("node"))'
}
@test "0.7.1 detect: php from composer.json; vendor/ is not scanned" {
  mk_project none; printf '{}' > "$PROJ/composer.json"; mkdir -p "$PROJ/vendor/a"; printf '{}' > "$PROJ/vendor/a/package.json"
  run INIT detect "$PROJ"
  printf '%s' "$output" | jq -e '.stack == ["php"]'
}
@test "0.7.1 detect: docsSite names a site generator that publishes docs/" {
  mk_project none; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == null'
  mk_project none; printf 'site_name: x\n' > "$PROJ/mkdocs.yml"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == "mkdocs"'
  mk_project none; printf 'site_name: x\ndocs_dir: site-src\n' > "$PROJ/mkdocs.yml"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == null'
  mk_project none; printf 'site_name: x\ndocs_dir: "docs"\n' > "$PROJ/mkdocs.yaml"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == "mkdocs"'
  mk_project none; touch "$PROJ/docusaurus.config.ts"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == "docusaurus"'
  mk_project none; printf 'docs_dir: docs  # source\n' > "$PROJ/mkdocs.yml"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == "mkdocs"'
  mk_project none; printf "extensions = ['myst_parser']\n" > "$PROJ/docs/conf.py"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == "sphinx"'
  mk_project none; printf "extensions = ['sphinx.ext.autodoc']\n" > "$PROJ/docs/conf.py"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == null'
  mk_project none; mkdir -p "$PROJ/docs/.vitepress"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == "vitepress"'
  mk_project none; touch "$PROJ/docs/_config.yml"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.docsSite == "jekyll"'
}
@test "detect: legacy" { mk_project none; mkdir -p "$PROJ/.claude/hooks"; run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.legacy'; }
@test "detect: aiSetup false for a bare repo and for framework/personal/aux-only repos" {
  mk_project none
  run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.aiSetup == false and .sources == 0'
  for f in docs/superpowers/plans/p.md CLAUDE.local.md .mcp.json; do
    mk_project none; mkdir -p "$PROJ/$(dirname "$f")"; printf 'x\n' > "$PROJ/$f"
    run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.aiSetup == false and .sources == 0'
  done
}
@test "detect: aiSetup true for a lone CLAUDE.md, an AGENTS.md, a Cursor rule, legacy hooks" {
  mk_project none; printf 'x\n' > "$PROJ/CLAUDE.md"
  run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.aiSetup == true and .sources == 1'
  for f in AGENTS.md .cursor/rules/a.mdc .claude/hooks/x.sh; do
    mk_project none; mkdir -p "$PROJ/$(dirname "$f")"; printf 'x\n' > "$PROJ/$f"
    run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.aiSetup == true and .sources >= 1'
  done
}
@test "detect: aiSetup survives non-git and invalid settings.json" {
  d="$(mktemp -d)"; printf 'x\n' > "$d/CLAUDE.md"
  run INIT detect "$d"; [ "$status" -eq 0 ]; printf '%s' "$output" | jq -e '.git == false and .aiSetup == true'
  mk_project none; printf '{bad' > "$PROJ/.claude/settings.json"
  run INIT detect "$PROJ"; [ "$status" -eq 0 ]; printf '%s' "$output" | jq -e 'has("aiSetup") and has("sources")'
}
@test "detect: inventoryError is false when inventory runs (true only on garbled output)" {
  mk_project none
  run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.inventoryError == false'
  printf 'x\n' > "$PROJ/CLAUDE.md"
  run INIT detect "$PROJ"; printf '%s' "$output" | jq -e '.inventoryError == false and .aiSetup == true'
}
@test "detect: inventoryError true when inventory cannot run; an unreadable file does not break it" {
  run INIT detect /nonexistent-dir-memokit; printf '%s' "$output" | jq -e '.inventoryError == true and .aiSetup == false'
  [ "$(id -u)" -ne 0 ] || skip "root ignores file modes"
  d="$(mktemp -d)"; printf 'x\n' > "$d/AGENTS.md"; chmod 000 "$d/AGENTS.md"
  run INIT detect "$d"; chmod 600 "$d/AGENTS.md"
  printf '%s' "$output" | jq -e '.inventoryError == false and .aiSetup == true'
}
@test "detect: a command failing partway through the inventory sets inventoryError (errexit in the subshell)" {
  mk_project none
  printf 'real rule\n' > "$PROJ/target.md"; ln -s target.md "$PROJ/CLAUDE.md"
  shim="$BATS_TEST_TMPDIR/shim"; mkdir -p "$shim"
  printf '#!/bin/sh\nexit 1\n' > "$shim/readlink"; chmod +x "$shim/readlink"
  PATH="$shim:$PATH" run INIT detect "$PROJ"
  printf '%s' "$output" | jq -e '.inventoryError == true and .aiSetup == false'
}
@test "write-config validates and refuses overwrite" {
  mk_project none; f="$(mktemp)"; printf '%s' "$DEFAULT_CONFIG" > "$f"
  run INIT write-config "$PROJ" "$f"; [ "$status" -eq 0 ]; jq -e '.project.tag == "DMO"' "$PROJ/.claude/memokit.json"
  run INIT write-config "$PROJ" "$f"; [ "$status" -eq 3 ]
  printf '{"version":1,"project":{"name":"x","tag":"bad"}}' > "$f"; rm "$PROJ/.claude/memokit.json"
  run INIT write-config "$PROJ" "$f"; [ "$status" -ne 0 ]; [ ! -f "$PROJ/.claude/memokit.json" ]
}
@test "scaffold never overwrites" {
  mk_project none; printf 'MINE' > "$PROJ/CLAUDE.md"
  run INIT scaffold "$PROJ" tr
  [ "$(cat "$PROJ/CLAUDE.md")" = "MINE" ]
  printf '%s' "$output" | grep -q 'kept CLAUDE.md'
  [ -f "$PROJ/docs/DECISIONS.md" ] && [ -f "$PROJ/.claude/memokit/coder.md" ]
  printf '%s' "$output" | grep -q 'kept docs/STATE.md'
}
@test "scaffold creates the analyst and gates overlay skeletons and keeps existing ones" {
  mk_project none; mkdir -p "$PROJ/.claude/memokit"; printf 'MINE' > "$PROJ/.claude/memokit/gates.md"
  run INIT scaffold "$PROJ" en; [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qx 'created .claude/memokit/analyst.md'
  printf '%s' "$output" | grep -qx 'kept .claude/memokit/gates.md'
  [ "$(cat "$PROJ/.claude/memokit/gates.md")" = "MINE" ]
  cmp -s "$MK_REPO/skills/init/templates/analyst.md" "$PROJ/.claude/memokit/analyst.md"
  rm "$PROJ/.claude/memokit/gates.md"; run INIT scaffold "$PROJ" en
  printf '%s' "$output" | grep -qx 'created .claude/memokit/gates.md'
  grep -qF '## Tier 1' "$PROJ/.claude/memokit/gates.md"
}
@test "settings merge keeps other keys and drops legacy hooks" {
  mk_project none
  printf '%s' '{"permissions":{"allow":["Bash(git status)"]},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\"$CLAUDE_PROJECT_DIR/.claude/hooks/x.sh\""}]}],"Notification":[{"hooks":[{"type":"command","command":"say hi"}]}]}}' > "$PROJ/.claude/settings.json"
  run INIT settings "$PROJ" --drop-legacy-hooks; [ "$status" -eq 0 ]
  jq -e '.permissions.allow[0] == "Bash(git status)"' "$PROJ/.claude/settings.json"
  jq -e '.enabledPlugins == null and .extraKnownMarketplaces == null' "$PROJ/.claude/settings.json"   # drop never registers
  jq -e '(.hooks.Stop // []) | length == 0' "$PROJ/.claude/settings.json"
  jq -e '.hooks.Notification | length == 1' "$PROJ/.claude/settings.json"
}
@test "settings creates .claude/settings.json when absent" {
  mk_project none
  run INIT settings "$PROJ"; [ "$status" -eq 0 ]
  jq -e '.enabledPlugins["memokit@memokit"] == true' "$PROJ/.claude/settings.json"
  jq -e '.extraKnownMarketplaces.memokit.source.repo == "tsrmehmet/memokit"' "$PROJ/.claude/settings.json"
}
@test "settings --drop-legacy-hooks without settings.json creates nothing" {
  mk_project none
  run INIT settings "$PROJ" --drop-legacy-hooks; [ "$status" -eq 0 ]
  [ ! -e "$PROJ/.claude/settings.json" ]
}

# --- name substitution safety (sed metacharacters) ---

@test "scaffold substitutes a name containing sed metacharacters (& and /) safely" {
  mk_project none
  f="$(mktemp)"; printf '{"version":1,"project":{"name":"AT&T / Ops","tag":"ATT"},"language":"en"}' > "$f"
  run INIT write-config "$PROJ" "$f"; [ "$status" -eq 0 ]
  run INIT scaffold "$PROJ" en; [ "$status" -eq 0 ]
  grep -qF '# AT&T / Ops' "$PROJ/CLAUDE.md"
  lacks "$(cat "$PROJ/CLAUDE.md")" '{{NAME}}'
}

@test "scaffold refuses a name containing a pipe (sed delimiter) without writing partial files" {
  mk_project none
  f="$(mktemp)"; printf '{"version":1,"project":{"name":"Bad|Name","tag":"BAD"},"language":"en"}' > "$f"
  run INIT write-config "$PROJ" "$f"; [ "$status" -eq 0 ]
  run INIT scaffold "$PROJ" en
  [ "$status" -ne 0 ]
  [ ! -f "$PROJ/CLAUDE.md" ]
}

@test "scaffold treats dangling symlinks as existing" {
  mk_project none
  ln -s "/nonexistent/outside/path" "$PROJ/CLAUDE.md"
  [ -L "$PROJ/CLAUDE.md" ] && [ ! -e "$PROJ/CLAUDE.md" ]
  run INIT scaffold "$PROJ" tr; [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -q 'kept CLAUDE.md'
  [ -L "$PROJ/CLAUDE.md" ]
  [ ! -e "$PROJ/CLAUDE.md" ]
}

@test "write-config adds an empty careful.patterns when absent, keeps a given one" {
  mk_project none; f="$(mktemp)"; printf '%s' "$DEFAULT_CONFIG" > "$f"
  run INIT write-config "$PROJ" "$f"; [ "$status" -eq 0 ]
  jq -e '.careful.patterns == []' "$PROJ/.claude/memokit.json"
  rm "$PROJ/.claude/memokit.json"
  printf '{"version":1,"project":{"name":"D","tag":"DMO"},"careful":{"patterns":[{"match":"x","label":"y"}]}}' > "$f"
  run INIT write-config "$PROJ" "$f"; [ "$status" -eq 0 ]
  jq -e '.careful.patterns[0].label == "y"' "$PROJ/.claude/memokit.json"
}
@test "deny-tools merges bare tool names into settings.local.json, keeps other keys and ignores the file in git" {
  mk_project none
  printf '%s' '{"permissions":{"allow":["Bash(git status)"],"deny":["Workflow"]},"enabledPlugins":{"x@y":false}}' > "$PROJ/.claude/settings.local.json"
  # Claude Code puts **/.claude/settings.local.json in the user's global git
  # ignore; keep it out of this check.
  export GIT_CONFIG_GLOBAL=/dev/null XDG_CONFIG_HOME="$PROJ/.xdg"
  ! git -C "$PROJ" check-ignore -q .claude/settings.local.json || false
  run INIT deny-tools "$PROJ" Artifact Workflow; [ "$status" -eq 0 ]
  jq -e '.permissions.deny == ["Artifact","Workflow"] and .permissions.allow == ["Bash(git status)"] and .enabledPlugins["x@y"] == false' "$PROJ/.claude/settings.local.json"
  git -C "$PROJ" check-ignore -q .claude/settings.local.json
  printf '%s' "$output" | grep -qx 'ignored .claude/settings.local.json'
  run INIT deny-tools "$PROJ" Artifact; [ "$status" -eq 0 ]
  jq -e '.permissions.deny == ["Artifact","Workflow"]' "$PROJ/.claude/settings.local.json"
  [ "$(grep -c 'settings.local.json' "$PROJ/.gitignore")" -eq 1 ]
}
@test "deny-tools creates settings.local.json and refuses a non-bare tool name without writing" {
  mk_project none
  run INIT deny-tools "$PROJ" Artifact; [ "$status" -eq 0 ]
  jq -e '.permissions.deny == ["Artifact"]' "$PROJ/.claude/settings.local.json"
  for bad in 'Bash(rm *)' 'Art ifact' '' '9Tool'; do
    run INIT deny-tools "$PROJ" "$bad"; [ "$status" -eq 2 ]
  done
  run INIT deny-tools "$PROJ"; [ "$status" -eq 2 ]
  jq -e '.permissions.deny == ["Artifact"]' "$PROJ/.claude/settings.local.json"
}
@test "deny-tools leaves a tracked settings.local.json out of .gitignore and needs a root" {
  mk_project none
  export GIT_CONFIG_GLOBAL=/dev/null XDG_CONFIG_HOME="$PROJ/.xdg"
  printf '{}' > "$PROJ/.claude/settings.local.json"; git -C "$PROJ" add -f .claude/settings.local.json
  run INIT deny-tools "$PROJ" Artifact; [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -q '^tracked .claude/settings.local.json'
  ! grep -qs 'settings.local.json' "$PROJ/.gitignore" || false
  run INIT deny-tools; [ "$status" -eq 2 ]
  run INIT deny-tools "$PROJ/nope" Artifact; [ "$status" -eq 2 ]
}

GITC() { git -C "$PROJ" -c user.name=t -c user.email=t@t "$@"; }

@test "remove: stages tracked paths, never commits" {
  mk_project none
  mkdir -p "$PROJ/.claude/agents" "$PROJ/.claude/commands"
  printf a > "$PROJ/.claude/agents/dev.md"; printf b > "$PROJ/.claude/commands/x.md"
  GITC add -A; GITC commit -q -m files
  head_before="$(git -C "$PROJ" rev-parse HEAD)"
  run INIT remove "$PROJ" .claude/agents/dev.md .claude/commands/x.md; [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qx 'removed .claude/agents/dev.md'
  printf '%s' "$output" | grep -qx 'removed .claude/commands/x.md'
  [ ! -e "$PROJ/.claude/agents/dev.md" ] && [ ! -e "$PROJ/.claude/commands/x.md" ]
  staged="$(git -C "$PROJ" diff --cached --name-only)"
  printf '%s' "$staged" | grep -qx '.claude/agents/dev.md'
  printf '%s' "$staged" | grep -qx '.claude/commands/x.md'
  [ "$(git -C "$PROJ" rev-parse HEAD)" = "$head_before" ]
}
@test "remove: all-or-nothing on a dirty path" {
  mk_project none
  mkdir -p "$PROJ/.claude/agents"
  printf a > "$PROJ/.claude/agents/a.md"; printf b > "$PROJ/.claude/agents/b.md"
  GITC add -A; GITC commit -q -m files
  printf changed > "$PROJ/.claude/agents/b.md"
  run INIT remove "$PROJ" .claude/agents/a.md .claude/agents/b.md; [ "$status" -eq 4 ]
  printf '%s' "$output" | grep -q '.claude/agents/b.md'
  [ -f "$PROJ/.claude/agents/a.md" ] && [ -f "$PROJ/.claude/agents/b.md" ]
  [ -z "$(git -C "$PROJ" diff --cached --name-only)" ]
}
@test "remove: refuses untracked, outside-root and missing paths" {
  mk_project none
  mkdir -p "$PROJ/.claude/agents"
  printf a > "$PROJ/.claude/agents/a.md"; GITC add -A; GITC commit -q -m files
  printf u > "$PROJ/untracked.md"
  run INIT remove "$PROJ" .claude/agents/a.md untracked.md; [ "$status" -eq 4 ]
  for bad in ../x /etc/passwd a/../../x missing.md . ./ .claude/. ./.; do
    run INIT remove "$PROJ" .claude/agents/a.md "$bad"; [ "$status" -eq 2 ]
  done
  run INIT remove "$PROJ"; [ "$status" -eq 2 ]
  run INIT remove "$PROJ/nope" x; [ "$status" -eq 2 ]
  [ -f "$PROJ/.claude/agents/a.md" ] && [ -f "$PROJ/untracked.md" ]
  [ -z "$(git -C "$PROJ" diff --cached --name-only)" ]
}
@test "remove: path with spaces" {
  mk_project none
  mkdir -p "$PROJ/.claude/agents"
  printf a > "$PROJ/.claude/agents/my agent.md"; GITC add -A; GITC commit -q -m files
  run INIT remove "$PROJ" ".claude/agents/my agent.md"; [ "$status" -eq 0 ]
  [ ! -e "$PROJ/.claude/agents/my agent.md" ]
}
@test "remove: overlapping and duplicate paths are removed atomically" {
  mk_project none
  mkdir -p "$PROJ/.claude/agents"
  printf a > "$PROJ/.claude/agents/dev.md"; printf b > "$PROJ/x.md"; GITC add -A; GITC commit -q -m files
  run INIT remove "$PROJ" .claude/agents .claude/agents/dev.md x.md x.md; [ "$status" -eq 0 ]
  [ ! -e "$PROJ/.claude/agents/dev.md" ] && [ ! -e "$PROJ/x.md" ]
  [ -z "$(git -C "$PROJ" diff --name-only)" ]
}
@test "remove: glob characters in names are literal" {
  mk_project none
  printf a > "$PROJ/a.md"; printf b > "$PROJ/b.md"; GITC add -A; GITC commit -q -m files
  run INIT remove "$PROJ" '*.md'; [ "$status" -eq 2 ]
  [ -f "$PROJ/a.md" ] && [ -f "$PROJ/b.md" ]
}

@test "settings --drop-hook removes one entry and keeps the rest" {
  mk_project none; mkdir -p "$PROJ/.claude"
  printf '%s' '{"permissions":{"allow":["Bash(ls)"]},"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"bash scripts/remind.sh"}]}],"PostToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"prettier --write"}]}]}}' > "$PROJ/.claude/settings.json"
  run INIT settings "$PROJ" --drop-hook UserPromptSubmit remind.sh; [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -q 'dropped 1 hook entries'
  jq -e '.hooks.UserPromptSubmit == null' "$PROJ/.claude/settings.json"
  jq -e '.hooks.PostToolUse[0].hooks[0].command | contains("prettier")' "$PROJ/.claude/settings.json"
  jq -e '.permissions == {"allow":["Bash(ls)"]}' "$PROJ/.claude/settings.json"
  jq -e '.enabledPlugins == null and .extraKnownMarketplaces == null' "$PROJ/.claude/settings.json"   # drop never registers
}
@test "settings --drop-hook with no match exits 3 and writes nothing" {
  mk_project none; mkdir -p "$PROJ/.claude"
  printf '%s' '{"hooks":{"PostToolUse":[{"hooks":[{"type":"command","command":"prettier"}]}]}}' > "$PROJ/.claude/settings.json"
  cp "$PROJ/.claude/settings.json" "$BATS_TEST_TMPDIR/before.json"
  run INIT settings "$PROJ" --drop-hook PostToolUse prettier --drop-hook UserPromptSubmit nope; [ "$status" -eq 3 ]
  printf '%s' "$output" | grep -q 'UserPromptSubmit'
  cmp "$PROJ/.claude/settings.json" "$BATS_TEST_TMPDIR/before.json"
}
@test "settings --drop-hook repeated pairs and missing argument" {
  mk_project none; mkdir -p "$PROJ/.claude"
  printf '%s' '{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"a.sh"}]}],"Stop":[{"hooks":[{"type":"command","command":"b.sh"},{"type":"command","command":"keep.sh"}]}]}}' > "$PROJ/.claude/settings.json"
  run INIT settings "$PROJ" --drop-hook UserPromptSubmit a.sh --drop-hook Stop b.sh; [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -q 'dropped 2 hook entries'
  jq -e '(.hooks | keys) == ["Stop"] and (.hooks.Stop[0].hooks | length) == 1' "$PROJ/.claude/settings.json"
  run INIT settings "$PROJ" --drop-hook Stop; [ "$status" -eq 2 ]
}

@test "settings --drop-hook rejects empty args and spares non-command hooks" {
  mk_project none; mkdir -p "$PROJ/.claude"
  printf '%s' '{"hooks":{"Stop":[{"hooks":[{"type":"prompt","prompt":"p"},{"type":"command","command":"keep.sh"},{"type":"command","command":"x.sh"}]},{"matcher":"M"}]}}' > "$PROJ/.claude/settings.json"
  cp "$PROJ/.claude/settings.json" "$BATS_TEST_TMPDIR/before.json"
  run INIT settings "$PROJ" --drop-hook Stop ""; [ "$status" -eq 2 ]
  run INIT settings "$PROJ" --drop-hook "" x.sh; [ "$status" -eq 2 ]
  cmp "$PROJ/.claude/settings.json" "$BATS_TEST_TMPDIR/before.json"
  run INIT settings "$PROJ" --drop-hook Stop x.sh; [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -q 'dropped 1 hook entries'
  jq -e '.hooks.Stop[0].hooks | length == 2 and .[0].type == "prompt"' "$PROJ/.claude/settings.json"
}
@test "settings rejects combining --drop-legacy-hooks and --drop-hook" {
  mk_project none; mkdir -p "$PROJ/.claude"; printf '{}' > "$PROJ/.claude/settings.json"
  run INIT settings "$PROJ" --drop-legacy-hooks --drop-hook Stop x; [ "$status" -eq 2 ]
  run INIT settings "$PROJ" --drop-hook Stop x --drop-legacy-hooks; [ "$status" -eq 2 ]
  run INIT settings "$PROJ" --drop-legacy-hooks extra; [ "$status" -eq 2 ]
  [ "$(cat "$PROJ/.claude/settings.json")" = "{}" ]
}

@test "remove: refuses the project root itself and never stages anything" {
  mk_project none
  printf a > "$PROJ/a.md"; GITC add -A; GITC commit -q -m files
  for bad in . ./ .///; do
    run INIT remove "$PROJ" "$bad"; [ "$status" -eq 2 ]
  done
  [ -z "$(git -C "$PROJ" diff --cached --name-only)" ]
}

@test "init has no remote-config subcommand" {
  mk_project none
  printf '%s' '{"project":{"name":"p","tag":"PP"}}' > "$PROJ/.claude/memokit.json"
  run INIT remote-config "$PROJ" --branches deploy
  [ "$status" -ne 0 ]
  printf '%s' "$output" | grep -q '^usage:'
  case "$output" in *'|remote-config|'*) false ;; esac
  jq -e 'has("remote")|not' "$PROJ/.claude/memokit.json"
  [ ! -e "$PROJ/.claude/memokit/runbooks" ]
}
@test "init has no allow-tools subcommand" {
  mk_project none
  run INIT allow-tools "$PROJ" 'Bash(ssh prod *)'
  [ "$status" -ne 0 ]
  printf '%s' "$output" | grep -q '^usage:'
  case "$output" in *'allow-tools'*) echo "usage still names allow-tools: $output"; false ;; esac
  [ ! -e "$PROJ/.claude/settings.local.json" ]
}

# --- 0.9.0 new-project scaffold ---

@test "scaffold new-project creates decision list and backlog (tr, en)" {
  local lang row
  for lang in tr en; do
    mk_project none
    run INIT scaffold "$PROJ" "$lang" new-project; [ "$status" -eq 0 ]
    printf '%s' "$output" | grep -qx 'created docs/DECISION-LIST.md'
    printf '%s' "$output" | grep -qx 'created docs/BACKLOG.md'
    [ "$(grep -c '^## ' "$PROJ/docs/DECISION-LIST.md")" -eq 2 ]
    if [ "$lang" = en ]; then
      rows='frontend|backend|database|authentication|hosting/servers|deploy|CI|secrets management|logging/monitoring|API response|date/time|money/currency|ID strategy|delete model|pagination|scheduled jobs|i18n|test strategy|merge gate'
      heads='## Stack|## Conventions'
    else
      rows='frontend|backend|veritabanı|kimlik doğrulama|barındırma/sunucular|deploy|CI|gizli bilgi yönetimi|loglama/izleme|API yanıt|tarih/saat|para/döviz|ID stratejisi|silme modeli|sayfalama|birden çok örnekli zamanlanmış işler|i18n|test stratejisi|merge kapısı'
      heads='## Teknoloji (Stack)|## Kurallar (Conventions)'
    fi
    [ "$(printf '%s\n' "$rows" | tr '|' '\n' | wc -l | tr -d ' ')" -eq 19 ]
    # exact, case-sensitive table-cell match: "| <row>"
    while IFS= read -r row; do
      grep -qF "| $row" "$PROJ/docs/DECISION-LIST.md" || { echo "$lang: missing row $row"; return 1; }
    done <<EOF
$(printf '%s\n' "$rows" | tr '|' '\n')
EOF
    while IFS= read -r row; do
      grep -qxF "$row" "$PROJ/docs/DECISION-LIST.md" || { echo "$lang: missing heading $row"; return 1; }
    done <<EOF
$(printf '%s\n' "$heads" | tr '|' '\n')
EOF
    grep -qF 'decided' "$PROJ/docs/DECISION-LIST.md"
    grep -qF 'deferred' "$PROJ/docs/DECISION-LIST.md"
    grep -qF 'n/a' "$PROJ/docs/DECISION-LIST.md"
    grep -qF 'docs/DECISIONS.md' "$PROJ/docs/DECISION-LIST.md"
    grep -qF 'docs/BACKLOG.md' "$PROJ/docs/DECISION-LIST.md"
    if [ "$lang" = en ]; then
      grep -qF '| date | item | why deferred | until when / trigger | source |' "$PROJ/docs/BACKLOG.md"
    else
      grep -qF '| tarih | madde | neden ertelendi | ne zamana kadar / tetikleyici | kaynak |' "$PROJ/docs/BACKLOG.md"
    fi
  done
}

@test "scaffold new-project keeps existing backlog and decision list" {
  mk_project none; mkdir -p "$PROJ/docs"
  printf 'MY BACKLOG\n' > "$PROJ/docs/BACKLOG.md"; printf 'MY LIST\n' > "$PROJ/docs/DECISION-LIST.md"
  run INIT scaffold "$PROJ" en new-project; [ "$status" -eq 0 ]
  printf '%s' "$output" | grep -qx 'kept docs/BACKLOG.md'
  printf '%s' "$output" | grep -qx 'kept docs/DECISION-LIST.md'
  printf 'MY BACKLOG\n' | cmp -s - "$PROJ/docs/BACKLOG.md"
  printf 'MY LIST\n' | cmp -s - "$PROJ/docs/DECISION-LIST.md"
}

@test "scaffold new-project STATE starts in discovery with the talk-first stamp" {
  mk_project none; rm "$PROJ/docs/STATE.md"; run INIT scaffold "$PROJ" tr new-project; [ "$status" -eq 0 ]
  grep -qF '`discovery`' "$PROJ/docs/STATE.md"; grep -qF 'ÖNCE KONUŞ, KOD YAZMA' "$PROJ/docs/STATE.md"
  grep -qF '/memokit:discover' "$PROJ/docs/STATE.md"
  mk_project none; rm "$PROJ/docs/STATE.md"; run INIT scaffold "$PROJ" en new-project; [ "$status" -eq 0 ]
  grep -qF '`discovery`' "$PROJ/docs/STATE.md"; grep -qF 'TALK FIRST, NO CODE' "$PROJ/docs/STATE.md"
  grep -qF '/memokit:discover' "$PROJ/docs/STATE.md"
}

@test "scaffold without new-project behaves as before" {
  local lang
  for lang in tr en; do
    mk_project none; rm "$PROJ/docs/STATE.md"
    run INIT scaffold "$PROJ" "$lang"; [ "$status" -eq 0 ]
    [ ! -e "$PROJ/docs/DECISION-LIST.md" ]; [ ! -e "$PROJ/docs/BACKLOG.md" ]
    cmp -s "$MK_REPO/skills/init/templates/STATE.$lang.md" "$PROJ/docs/STATE.md"
  done
}

@test "scaffold rejects an unknown mode" {
  mk_project none
  run INIT scaffold "$PROJ" en adopt; [ "$status" -eq 2 ]
  [ ! -e "$PROJ/CLAUDE.md" ]
}

@test "0.9.1 detect: a lone CLAUDE.md template is not an AI setup" {
  mk_project none
  mkdir -p "$PROJ/templates"; printf '%s' $'# {{NAME}}\n' > "$PROJ/templates/CLAUDE.md"
  run INIT detect "$PROJ"
  printf '%s' "$output" | jq -e '.aiSetup == false and .sources == 0'
}

@test "0.9.1 detect: a CLAUDE.md with a real rule and a placeholder is an AI setup" {
  mk_project none
  printf '%s' $'# Rules\n\n- keep {{DATABASE_URL}} out of git\n' > "$PROJ/CLAUDE.md"
  run INIT detect "$PROJ"
  printf '%s' "$output" | jq -e '.aiSetup == true'
}

@test "0.9.1 detect: memory topic files alone make an AI setup" {
  mk_project none
  local MEM="$PROJ/../mem dir $RANDOM"
  mkdir -p "$MEM"; printf '%s' $'---\ntype: feedback\n---\nrule\n' > "$MEM/coding.md"
  run INIT detect "$PROJ" --memory-dir "$MEM"
  printf '%s' "$output" | jq -e '.aiSetup == true and .sources == 1 and .memoryError == false'
  rm -f "$MEM/coding.md"; printf '%s' '- x' > "$MEM/MEMORY.md"
  run INIT detect "$PROJ" --memory-dir "$MEM"
  printf '%s' "$output" | jq -e '.aiSetup == false'
  printf '%s' x > "$PROJ/afile"
  run INIT detect "$PROJ" --memory-dir "$PROJ/afile"
  printf '%s' "$output" | jq -e '.memoryError == true'
  run INIT detect "$PROJ"
  printf '%s' "$output" | jq -e '.memoryError == false'
  run "$MK_BASH" -c '"$1" detect "$2" --bogus 2>/dev/null' _ "$MK_REPO/skills/init/scripts/memokit-init.sh" "$PROJ"
  [ "$status" -eq 2 ]; [ -z "$output" ]
  run INIT detect "$PROJ" --bogus
  [ "$status" -eq 2 ]; [[ "$output" == *"usage: memokit-init.sh detect <root> [--memory-dir <dir>]"* ]]
}

@test "0.11.5 detect: an unreadable dir is listed, aiSetup and inventoryError unchanged, no stderr" {
  [ "$(id -u)" -ne 0 ] || skip "root can read mode 000 dirs"
  mk_project none
  mkdir -p "$PROJ/pkg"; printf 'x' > "$PROJ/pkg/AGENTS.md"
  chmod 000 "$PROJ/pkg"
  err="$BATS_TEST_TMPDIR/err"
  rc=0; out="$(INIT detect "$PROJ" 2>"$err")" || rc=$?
  chmod 755 "$PROJ/pkg"
  [ "$rc" -eq 0 ]
  [ ! -s "$err" ]
  printf '%s' "$out" | jq -e '.unreadableDirs == ["pkg"] and .aiSetup == false and .inventoryError == false and .sources == 0'
}
@test "0.11.5 detect: a readable repo has unreadableDirs []" {
  mk_project none
  run INIT detect "$PROJ"
  printf '%s' "$output" | jq -e 'has("unreadableDirs") and .unreadableDirs == []'
}

# ---- records: new projects start with the index -----------------------------

# rec_first ROOT -- one record, then the index script; the index lists it.
rec_first() {
  mkdir -p "$1/docs/decisions"
  printf -- '---\ndate: 2026-01-02\ntopic: T\nstatus: valid\n---\n# First\n' > "$1/docs/decisions/2026-01-02-first.md"
  run "$MK_BASH" "$MK_REPO/core/bin/memokit-records.sh" index --dir "$1"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qxF -- '- [First](decisions/2026-01-02-first.md) 2026-01-02' "$1/docs/DECISIONS.md"
}

@test "scaffold: a new code project holds the bare index, and the script accepts it after the first record" {
  local mode
  for mode in '' new-project; do
    mk_project none
    run INIT scaffold "$PROJ" en $mode; [ "$status" -eq 0 ]
    printf '%s\n' "$output" | grep -qx 'created docs/DECISIONS.md'
    cmp "$MK_REPO/core/templates/DECISIONS.md" "$PROJ/docs/DECISIONS.md"
    rec_first "$PROJ"
  done
}

@test "scaffold: an existing decision table is kept byte for byte" {
  mk_project none
  printf '| Date | Decision |\r\n|---|---|\r\n| 2026-01-01 | eski karar ş |' > "$PROJ/docs/DECISIONS.md"
  cp "$PROJ/docs/DECISIONS.md" "$BATS_TEST_TMPDIR/table"
  run INIT scaffold "$PROJ" en new-project; [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'kept docs/DECISIONS.md'
  cmp "$PROJ/docs/DECISIONS.md" "$BATS_TEST_TMPDIR/table"
}

@test "scaffold: no index over a project's own docs/decisions/; an empty folder or a dot file is no hindrance" {
  mk_project none; mkdir -p "$PROJ/docs/decisions"
  printf '# ADR 1\n' > "$PROJ/docs/decisions/0001-adr.md"
  run INIT scaffold "$PROJ" en; [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx 'kept docs/decisions/ (no index written)'
  [ ! -e "$PROJ/docs/DECISIONS.md" ]
  mk_project none; mkdir -p "$PROJ/docs/decisions"; : > "$PROJ/docs/decisions/.gitkeep"
  run INIT scaffold "$PROJ" en; [ "$status" -eq 0 ]
  cmp "$MK_REPO/core/templates/DECISIONS.md" "$PROJ/docs/DECISIONS.md"
}
