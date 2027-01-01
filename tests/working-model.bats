#!/usr/bin/env bats
load helpers
@test "sections referenced by hooks exist" {
  for s in '## §1' '## §2' '## §3' '## §4' '## §5' '## §6' '## §7'; do grep -q "^$s" "$MK_REPO/WORKING-MODEL.md"; done
}
@test "session start injects the working model" {
  mk_project
  run_hook session-start.sh '{}'
  if ctx | grep -q 'Measure, don'"'"'t assume'; then echo "WM still in session-start.sh"; false; fi
  run "$MK_BASH" -c 'printf "%s" "{}" | "$0" "$1" "$2"' "$MK_BASH" "$HOOKS/session-start-wm.sh" 1
  ctx | grep -q '^\[memokit WORKING-MODEL 1/2\]'
  ctx | grep -q 'Measure, don'"'"'t assume'
  run "$MK_BASH" -c 'printf "%s" "{}" | "$0" "$1" "$2"' "$MK_BASH" "$HOOKS/session-start-wm.sh" 2
  ctx | grep -q '^\[memokit WORKING-MODEL 2/2\]'
  ctx | grep -q '^## §7 '
  if ctx | grep -q 'Measure, don'"'"'t assume'; then echo "rule text in part 2"; false; fi
}
@test "hook messages only cite existing sections" {
  for n in $(grep -oh 'WORKING-MODEL.md §[0-9]' "$HOOKS"/messages/*.sh | sort -u | sed 's/.*§//'); do
    grep -q "^## §$n" "$MK_REPO/WORKING-MODEL.md"
  done
}
@test "§2 defines the decision format" {
  sec="$(sed -n '/^## §2/,/^## §3/p' "$MK_REPO/WORKING-MODEL.md")"
  for s in '**Recommendation**' '**Stakes**' '**Reversibility**' 'one-way door' '**Options**' 'Completeness X/10'; do
    printf '%s' "$sec" | grep -qF "$s" || { echo "missing: $s"; false; }
  done
  grep -qF 'triage.md' "$MK_REPO/WORKING-MODEL.md"
}
@test "rule block points at the §2 format in both languages" {
  for l in en tr; do grep '^MK_T_IR_RULES_BASE=' "$HOOKS/messages/$l.sh" | grep -qF 'WORKING-MODEL.md §2' || { echo "$l"; false; }; done
}
@test "§7 exists and the rule block cites it in both languages" {
  grep -q '^## §7' "$MK_REPO/WORKING-MODEL.md"
  for l in en tr; do grep '^MK_T_IR_RULES_BASE=' "$HOOKS/messages/$l.sh" | grep -qF 'WORKING-MODEL.md §7' || { echo "$l"; false; }; done
}
@test "0.11.0: §7 starts session-outliving processes detached, never run_in_background" {
  l="$(grep -F 'meant to outlive the session' "$MK_REPO/WORKING-MODEL.md")"
  [ -n "$l" ]
  for w in 'nohup <cmd> > <log> 2>&1 &' 'adb devices' 'xcrun simctl list devices booted' 'never `run_in_background`' 'The handoff leaves it alone'; do printf '%s' "$l" | grep -qF -- "$w" || { echo "$w"; false; }; done
}
@test "§8 and §9 exist and the rule block cites §9 in both languages" {
  grep -q '^## §8 Design quality' "$MK_REPO/WORKING-MODEL.md"
  grep -q '^## §9 Test tiers' "$MK_REPO/WORKING-MODEL.md"
  for l in en tr; do grep '^MK_T_IR_RULES_BASE=' "$HOOKS/messages/$l.sh" | grep -qF 'WORKING-MODEL.md §9' || { echo "$l"; false; }; done
}
@test "§8 states the pragmatic SOLID/KISS/YAGNI balance" {
  sec="$(sed -n '/^## §8/,/^## §9/p' "$MK_REPO/WORKING-MODEL.md")"
  for w in SOLID KISS YAGNI 'second real use' 'docs/PATTERNS.md'; do printf '%s' "$sec" | grep -qF "$w" || { echo "$w"; false; }; done
}
@test "§9 states tiers, approval question, gate-pending and gates.md" {
  sec="$(sed -n '/^## §9/,$p' "$MK_REPO/WORKING-MODEL.md")"
  for w in 'Tier 1' 'Tier 2' 'Tier-2 gates next, or more work first?' 'gate-pending' '.claude/memokit/gates.md' 'never guess'; do printf '%s' "$sec" | grep -qF "$w" || { echo "$w"; false; }; done
}
@test "0.7.1: Tier 1 may exec into a running dev container, never start one" {
  sec="$(sed -n '/^## §9/,$p' "$MK_REPO/WORKING-MODEL.md")"
  for w in 'exec into an already running dev container' 'never start, build or recreate a container' 'Testcontainers' 'sees the files under test'; do printf '%s' "$sec" | grep -qF "$w" || { echo "$w"; false; }; done
  run grep -F 'Never Docker' "$MK_REPO/WORKING-MODEL.md"; [ "$status" -ne 0 ]
}
@test "final M5: overlays cannot loosen any section" {
  grep -F '## §5' -A2 "$MK_REPO/WORKING-MODEL.md" | grep -qF 'They cannot loosen §1–§10.'
}
@test "working-model: §10 Remote changes exists and forbids handing commands to the user" {
  grep -q '^## §10 Remote changes' "$MK_REPO/WORKING-MODEL.md"
  sec="$(sed -n '/^## §10/,$p' "$MK_REPO/WORKING-MODEL.md")"
  for w in 'never hand the user a command' 'docs/DEPLOYS.md' 'a failed step stops the plan' 'Read-only on a server is free' '| date-time | approved | targets | plan title (runbook name + hash) | result | verified by |'; do
    printf '%s' "$sec" | grep -qiF -- "$w" || { echo "$w"; false; }
  done
}
@test "WORKING-MODEL has no change window and no lane force exemption" {
  run grep -n -i 'window' "$MK_REPO/WORKING-MODEL.md"
  [ "$status" -eq 1 ]
  for w in 'worktree remove [--force]' 'branch -D' 'chained or quoted command' 'cd <one plain path>'; do
    run grep -n -F -- "$w" "$MK_REPO/WORKING-MODEL.md"
    [ "$status" -eq 1 ] || { echo "WORKING-MODEL still holds: $w"; false; }
  done
  # one plain literal rm per call stays
  grep -qF 'rm -rf <scratchpad>/<role>-<slice>' "$MK_REPO/WORKING-MODEL.md"
}
@test "0.15.0: §1 starts /memokit:parallel for two or more remaining tasks outside resume, without asking" {
  sec="$(sed -n '/^## §1/,/^## §2/p' "$MK_REPO/WORKING-MODEL.md")"
  for w in 'two or more remaining tasks' '/memokit:resume' '/memokit:parallel' 'starts' 'says so' 'without asking' 'lane table'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
  run grep -F 'or one at a time' "$MK_REPO/WORKING-MODEL.md"; [ "$status" -ne 0 ]
}
@test "0.15.0: §1 hands work out by default and takes each role's model from the role table" {
  sec="$(sed -n '/^## §1/,/^## §2/p' "$MK_REPO/WORKING-MODEL.md")"
  for w in 'describing it takes longer than doing it' 'depends on this conversation' 'does not read large output' \
           'role table' '`session`' 'core/procedures/code/external.md' \
           'outside Claude Code, leave the model out of the call' "A job that fits no role names the coder's model" \
           'Roles missing for this tool are asked before the first subagent' 'A model the tool refuses stops the job' 'never take a substitute' 'core/procedures/roles.md' \
           'its path stands under the role table at session start' \
           'its path stands under the role table at session start or, after a role change in this session, in the plugin folder that init named' 'never start that tool any other way' \
           'No default, fallback or escalation starts Fable by itself' 'set to `fable` in the table' 'in parallel'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
  printf '%s' "$sec" | grep -F 'MEMOKIT_GUARD_OFF' | grep -qF 'in Copilot that file does not reach the hooks' || { echo override; false; }
  # no model is tied to a role outside the table
  run grep -E 'subagent \((Sonnet|Opus)\)|\*\* \((Sonnet|Opus)\)' "$MK_REPO/WORKING-MODEL.md"; [ "$status" -eq 1 ]
}
@test "0.8.1 karpathy: §8 forbids speculative options and impossible-case handling" {
  sec="$(sed -n '/^## §8/,/^## §9/p' "$MK_REPO/WORKING-MODEL.md")"
  for w in 'unrequested option' 'configurability' 'cannot happen'; do
    printf '%s' "$sec" | grep -qiF -- "$w" || { echo "$w"; false; }
  done
}
@test "0.9.0: superpowers is the base; plan headers map to memokit; Fable needs approval" {
  sec="$(sed -n '/^## §1/,/^## §2/p' "$MK_REPO/WORKING-MODEL.md")"
  for w in 'superpowers:brainstorming' 'superpowers:writing-plans' 'superpowers:test-driven-development' \
           'superpowers:subagent-driven-development' 'one `memokit:coder` slice at a time' 'Fable' 'only after the user approves each one'; do
    printf '%s' "$sec" | grep -qF -- "$w" || { echo "$w"; false; }
  done
  printf '%s' "$sec" | grep -F 'superpowers:subagent-driven-development' | grep -qF '/memokit:parallel' || { echo map; false; }
}
@test "companion skills: §1 says init offers superpowers per project; the short model has the new-kind-of-work sentence once" {
  holds "$(grep -F 'is the base practice' "$MK_REPO/WORKING-MODEL.md")" '(init offers it per project)'
  [ "$(grep -cF 'A new kind of work without a fitting skill: go by `procedures/skills.md` (Search) of the memokit folder; never install a skill unasked or at user level.' "$MK_REPO/core/WORKING-MODEL-CODE.md")" -eq 1 ]
}
@test "0.21.4: §2 says only a handoff sends a phone push" {
  sec="$(sed -n '/^## §2/,/^## §3/p' "$MK_REPO/WORKING-MODEL.md")"
  printf '%s' "$sec" | grep -qF -- '**Phone push:** only a handoff sends one (`PushNotification`), as its procedure says; a question, an approval request or a long turn sends none, because the app notifies the user itself.'
  run grep -nE 'Push on wait|push-on-wait|pushAfterSeconds|pushOnWait' "$MK_REPO/WORKING-MODEL.md"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}

@test "0.21.4: every text that lists a brief's content asks for the why and for what counts as done" {
  grep -qF -- '- A brief holds the goal, why it is needed, what counts as done (a check that passes or fails where there is one), the inputs as paths,' "$MK_REPO/WORKING-MODEL.md"
  grep -qF -- '- A brief holds the goal, why, what counts as done, the inputs as paths,' "$MK_REPO/core/WORKING-MODEL-CODE.md"
  grep -qF -- '5. A brief holds the goal, why it is needed, what counts as done (a check, a length, a form or a source per claim),' "$MK_REPO/core/procedures/delegate.md"
  grep -qF -- '(task text, why it is needed, what counts as done, the user'"'"'s decisions,' "$MK_REPO/core/procedures/code/parallel.md"
}
@test "0.21.4: §6 gives the order of a report to the user and leaves the fixed forms" {
  sec="$(sed -n '/^## §6 Language and reports$/,/^## §7/p' "$MK_REPO/WORKING-MODEL.md")"
  printf '%s\n' "$sec" | grep -qxF -- 'Reports to the user: the result in the first line; then what was not done or could not be verified, if anything; then short detail; last, in a paragraph of its own, a decision the user must make; fixed forms (the handoff'"'"'s final text with its closing sentence last, the §2 decision question) stay as they are.'
  sed -n '/^## §1/,/^## §2/p' "$MK_REPO/core/WORKING-MODEL-CODE.md" | grep -qxF -- '- Reports to the user: result first, then what is undone or unverified, short detail, a decision last and alone; fixed forms stay.'
}

SHORT="$MK_REPO/core/WORKING-MODEL-CODE.md"
# 3000 bytes until 0.21.4; raised so the report-order line fits (the 10,000-byte opening limit still holds).
@test "short model: at most 3200 bytes, sections 1 to 4 and 7 to 10 with the headings of the long one" {
  [ "$(LC_ALL=C wc -c < "$SHORT" | tr -d ' ')" -le 3200 ]
  [ "$(grep '^## ' "$SHORT")" = "$(grep -E '^## §([1-4]|7|8|9|10) ' "$MK_REPO/WORKING-MODEL.md")" ] || { grep '^## ' "$SHORT"; false; }
}
@test "short model: only subagent reports end with temp left" {
  local sec
  sec="$(sed -n '/^## §7/,/^## §8/p' "$SHORT")"
  grep -qF 'End each subagent report with `temp left: <size>`.' <<< "$sec"
  grep -qF 'The orchestrator omits that line from answers to the user.' <<< "$sec"
}
@test "short model: the sentences the trials proved necessary" {
  grep -qF 'The user has chosen these subagents and explicitly requests them' "$SHORT"
  grep -qF 'Wait for the coder, then start the reviewer' "$SHORT"
  grep -qF 'Nothing stops a wrong command here, so before a commit compare `git status` with what the report names.' "$SHORT"
}
@test "no text for Codex and Antigravity promises protection" {
  run grep -niE 'sandbox (protects|stops|blocks|keeps)|(guard|hook)s? (protects|stops|blocks|enforces)|will (ask|stop|block) (you )?(first|before)' \
    "$SHORT" "$MK_REPO/core/procedures/code/agent-override.md" "$MK_REPO/core/bin/memokit-code-open.sh" "$MK_REPO/core/codex/skills"/*/SKILL.md "$MK_REPO/core/skills"/*/SKILL.md
  # the override says that there is no hook: a denial, not a promise
  output="$(printf '%s\n' "$output" | grep -v 'No hook enforces anything here' || true)"
  [ -z "$output" ] || { echo "$output"; false; }
}
@test "short model: no file outside core/, and what a section number there means" {
  lacks "$(cat "$SHORT")" 'The long form'
  grep -qF '`WORKING-MODEL.md §N` in a procedure or agent text means section N here.' "$SHORT"
}
@test "short model: keeping secrets closed is a rule for the reader" {
  grep -qF 'You and your subagents do not open secrets (`.env`, `secrets/`).' "$SHORT"
  lacks "$(cat "$SHORT")" 'stay closed'
}
@test "records: the working models name the lookup command" {
  local f="$MK_REPO/WORKING-MODEL.md"
  sed -n '/^## §4/,/^## §5/p' "$f" | grep -qF '`mk-find <word> …` looks one up.'
  sed -n '/^## §8/,/^## §9/p' "$f" | grep -qF 'when it is an index, run `mk-find <word> …` and open only the files that fit.'
  sed -n '/^## §4/,/^## §7/p' "$SHORT" | grep -qF '`bin/memokit-find.sh` there looks one up.'
  grep -qF '`bin/memokit-find.sh` of memokit looks one up.' "$MK_REPO/core/WORKING-MODEL-CONTENT.md"
}
@test "records: deferred work gets its BACKLOG row, code models only; §4 names records.md" {
  local f sec s='Work put off in a design, a plan or a decision gets its `docs/BACKLOG.md` row in the same commit.'
  for f in "$MK_REPO/WORKING-MODEL.md" "$MK_REPO/core/WORKING-MODEL-CODE.md"; do
    sec="$(sed -n '/^## §4/,/^## §[5-9]/p' "$f")"
    printf '%s' "$sec" | grep -qF -- "$s" || { echo "${f##*/}"; false; }
    printf '%s' "$sec" | grep -qF 'procedures/records.md' || { echo "${f##*/}: records.md"; false; }
  done
  lacks "$(cat "$MK_REPO/core/WORKING-MODEL-CONTENT.md")" 'BACKLOG'
}
