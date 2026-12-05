#!/usr/bin/env bats
# config/thresholds.json and bin/alfred-config (ccplugin#127): thresholds are
# read by name; the new texts name them and never carry a literal number.

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$BATS_TEST_DIRNAME/.."
  CFG="$ROOT/bin/alfred-config"
  unset ALFRED_THRESHOLDS
  # The new texts: the agreement and the routed rules (the 12 old rules in
  # rules/ are out of scope, they contain digits such as "mode-600"), and the
  # refine skill (ccplugin#155).
  TEXTS=("$ROOT/agreement/lead.md" "$ROOT"/rules/routed/*.md "$ROOT/skills/refine/SKILL.md")
}

# literals_in <file> — digits or % left after removing the allowed references
# (AP-ADRnnnn, AP-nnnn, AP#nnnn, doctrine NN). The frontmatter is not text.
literals_in() {
  awk '/^---$/ && !seen {inside = !inside; if (!inside) seen = 1; next} !inside' "$1" \
    | sed -E 's/AP-ADR[0-9]{4}//g; s/AP-[0-9]+//g; s/AP#[0-9]+//g; s/[Dd]octrines? [0-9]+//g' \
    | grep -nE '[0-9%]' || true
}

# names_in <file> — threshold-looking names used in a text.
names_in() {
  grep -oE '\b[a-z]+(-[a-z]+)*-(pct|limit|max|minutes|days|min|label)\b' "$1" | sort -u
}

@test "the appendix C names all resolve, with their start values" {
  [ "$("$CFG" get overrun-pct)" = "50" ]
  [ "$("$CFG" get wip-limit)" = "2" ]
  [ "$("$CFG" get worker-limit)" = "4" ]
  [ "$("$CFG" get failed-review-max)" = "2" ]
  [ "$("$CFG" get recovery-inform-minutes)" = "30" ]
  [ "$("$CFG" get unread-flag-minutes)" = "30" ]
  [ "$("$CFG" get inactive-flag-days)" = "7" ]
  [ "$("$CFG" get several-leads-min)" = "2" ]
  [ "$("$CFG" get model-setting-per-role | jq -r .builder.tier)" = "medium" ]
  [ "$("$CFG" get model-setting-per-role | jq -r '.["incident-reviewer"].effort')" = "highest" ]
}

@test "the status name resolves (AC 9)" {
  [ "$("$CFG" get waiting-label)" = "status:waiting-on-owner" ]
}

@test "parked-labels resolves" {
  "$CFG" get parked-labels | jq -e 'index("status:waiting-on-peer") and index("status:waiting-on-owner")'
  [ "$("$CFG" get waiting-label)" = "status:waiting-on-owner" ]
}

@test "the loop-check names resolve" {
  for n in ready-state workable-states loop-check-enabled loop-check-timeout-seconds loop-check-deadline-seconds \
           chase-interval-minutes chase-max-tries loop-check-max-blocks-per-hour parked-labels owner-note-max-age-minutes \
           loop-check-evidence-timeout-seconds; do
    run "$CFG" get "$n"
    [ "$status" -eq 0 ] || { echo "no $n"; return 1; }
  done
  [ "$("$CFG" get workable-states | jq -r length)" = "5" ]
}

@test "reply-time-idle-minutes resolves to a whole number (CCW-180), start value 15" {
  run "$CFG" get reply-time-idle-minutes
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^[0-9]+$ ]]
  [ "$output" = "15" ]
}

@test "loop-check-evidence-timeout-seconds resolves to a whole number (CCW-213), start value 2" {
  run "$CFG" get loop-check-evidence-timeout-seconds
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^[0-9]+$ ]]
  [ "$output" = "2" ]
}

@test "an unknown name exits 2 and prints nothing on stdout" {
  out=$("$CFG" get no-such-threshold 2>/dev/null) && return 1
  [ -z "$out" ]
  run "$CFG" get no-such-threshold
  [ "$status" -eq 2 ]
  run "$CFG" get
  [ "$status" -eq 2 ]
  run "$CFG"
  [ "$status" -eq 2 ]
}

@test "a missing or malformed file exits 2; --file and ALFRED_THRESHOLDS override" {
  run "$CFG" get wip-limit --file "$BATS_TEST_TMPDIR/none.json"
  [ "$status" -eq 2 ]
  echo 'not json' > "$BATS_TEST_TMPDIR/bad.json"
  run "$CFG" get wip-limit --file "$BATS_TEST_TMPDIR/bad.json"
  [ "$status" -eq 2 ]
  echo '{"wip-limit": 9}' > "$BATS_TEST_TMPDIR/own.json"
  run "$CFG" get wip-limit --file "$BATS_TEST_TMPDIR/own.json"
  [ "$output" = "9" ]
  ALFRED_THRESHOLDS="$BATS_TEST_TMPDIR/own.json" run "$CFG" get wip-limit
  [ "$output" = "9" ]
}

@test "names lists every key" {
  run "$CFG" names
  [ "$status" -eq 0 ]
  [[ "$output" == *"overrun-pct"* && "$output" == *"waiting-label"* ]]
}

@test "the new texts carry no literal threshold (AC 3)" {
  for f in "${TEXTS[@]}"; do
    out=$(literals_in "$f")
    [ -z "$out" ] || { echo "$f: $out"; return 1; }
  done
}

@test "the literal check does catch a planted number and a percent sign" {
  printf -- '---\nname: x\n---\nStop after 3 rounds.\n' > "$BATS_TEST_TMPDIR/a.md"
  printf 'Stop at 50%%, see AP-ADR0022 and doctrine 10.\n' > "$BATS_TEST_TMPDIR/b.md"
  printf 'Stop at the limit, see AP-ADR0022, AP-1161, AP#5 and doctrine 10.\n' > "$BATS_TEST_TMPDIR/c.md"
  [ -n "$(literals_in "$BATS_TEST_TMPDIR/a.md")" ]
  [ -n "$(literals_in "$BATS_TEST_TMPDIR/b.md")" ]
  [ -z "$(literals_in "$BATS_TEST_TMPDIR/c.md")" ]
}

@test "every threshold name used in the new texts resolves in the config (AC 3)" {
  seen=0
  for f in "${TEXTS[@]}"; do
    for n in $(names_in "$f"); do
      "$CFG" get "$n" >/dev/null || { echo "$f: $n does not resolve"; return 1; }
      seen=$((seen + 1))
    done
  done
  [ "$seen" -ge 6 ]
}

@test "the agreement and the pairs rule name the thresholds they depend on" {
  for n in overrun-pct wip-limit worker-limit failed-review-max waiting-label; do
    grep -q "\b$n\b" "$ROOT/agreement/lead.md" || { echo "agreement lacks $n"; return 1; }
  done
  grep -q 'failed-review-max' "$ROOT/rules/routed/work-and-review-in-pairs.md"
}

@test "the waiting walkthrough reads the status name from the config and records the decision (AC 9)" {
  f="$ROOT/commands/waiting.md"
  grep -q 'alfred-config get waiting-label' "$f"
  grep -q -- '--remove-label' "$f"
  grep -q 'post the decision as a comment' "$f"
  grep -q 'action:jochem' "$f"
  grep -q 'alfred-config get' "$f"
  grep -q -- '--add-label "<ready-state>"' "$f"
  grep -q 'no label from `workable-states`' "$f"
}

@test "model-setting-per-role holds reviewer-light with tier medium and effort medium (ccplugin#129)" {
  s=$("$CFG" get model-setting-per-role)
  [ "$(jq -r 'has("reviewer-light")' <<<"$s")" = "true" ]
  [ "$(jq -r '.["reviewer-light"].tier' <<<"$s")" = "medium" ]
  [ "$(jq -r '.["reviewer-light"].effort' <<<"$s")" = "medium" ]
  # next to the existing reviewer setting, which is unchanged
  [ "$(jq -r '.reviewer.tier' <<<"$s")" = "medium" ]
  [ "$(jq -r '.reviewer.effort' <<<"$s")" = "high" ]
}

@test "model-setting-per-role holds the designer row, strong and high (ccplugin#158)" {
  s=$("$CFG" get model-setting-per-role)
  [ "$(jq -c '.designer' <<<"$s")" = '{"tier":"strong","effort":"high"}' ]
}

@test "designer-enabled is a boolean switch, false by default (ccplugin#158)" {
  run "$CFG" get designer-enabled
  [ "$status" -eq 0 ]
  [ "$output" = "false" ]
  [ "$(jq -r '.["designer-enabled"] | type' "$ROOT/config/thresholds.json")" = boolean ]
}

@test "the designer and its skill carry no percent sign and name only thresholds that resolve (ccplugin#158)" {
  for f in "$ROOT/agents/designer.md" "$ROOT/skills/platform-design-basis/SKILL.md"; do
    if grep -q '%' "$f"; then echo "percent sign in $f"; return 1; fi
    for n in $(names_in "$f"); do
      "$CFG" get "$n" >/dev/null || { echo "$f: $n does not resolve"; return 1; }
    done
  done
  grep -q 'failed-review-max' "$ROOT/skills/platform-design-basis/SKILL.md"
}

@test "reply-time-tolerance-minutes resolves to 2 and is a number (CCW-184)" {
  run "$CFG" get reply-time-tolerance-minutes
  [ "$status" -eq 0 ]
  [ "$output" = "2" ]
  [ "$(jq -r '.["reply-time-tolerance-minutes"] | type' "$ROOT/config/thresholds.json")" = number ]
}

@test "the ECR cost names resolve: ecr-run-cost-cap-usd to 1 and ecr-bytes-per-token to 3, both numbers, the second an integer (CCW-193)" {
  [ "$("$CFG" get ecr-run-cost-cap-usd)" = "1" ]
  [ "$("$CFG" get ecr-bytes-per-token)" = "3" ]
  [ "$(jq -r '.["ecr-run-cost-cap-usd"] | type' "$ROOT/config/thresholds.json")" = number ]
  [ "$(jq -r '.["ecr-bytes-per-token"] | type' "$ROOT/config/thresholds.json")" = number ]
  jq -e '.["ecr-bytes-per-token"] | . == floor and . >= 1 and . <= 4' "$ROOT/config/thresholds.json" >/dev/null
}

@test "RQ2: refine-label and refine-skip-labels resolve, and the older lists are untouched (CCW-287)" {
  # Catches: a key missing from the file; status:backlog added to parked-labels or workable-states.
  [ "$("$CFG" get refine-label)" = "quick-log" ]
  [ "$("$CFG" get refine-skip-labels)" = '["status:backlog"]' ]
  [ "$("$CFG" get workable-states | jq -r length)" = "5" ]
  "$CFG" get parked-labels | jq -e 'index("status:backlog") | not'
}

# --- CCW-298: per-agent overrides ----------------------------------------------

# mkproj <dir> <agent>: a checkout whose .alfred/config.json names the agent.
mkproj() { mkdir -p "$1/.alfred"; jq -cn --arg a "$2" '{agent_id: $a}' > "$1/.alfred/config.json"; }

# fx <overrides-json>: FX is the shipped file with its overrides replaced.
fx() { FX="$BATS_TEST_TMPDIR/fx.json"; jq --argjson o "$1" 'del(.overrides) | .overrides = $o' "$ROOT/config/thresholds.json" > "$FX"; }

# cget <dir> <file> <name>: alfred-config get from <dir>, stdout in $output, stderr in $stderr.
cget() { run --separate-stderr bash -c 'cd "$1" && "$2" get "$4" --file "$3"' _ "$1" "$CFG" "$2" "$3"; }

# glob <name>: the global value of <name> in the shipped file.
glob() { jq -r --arg n "$1" '.[$n] | if type == "string" then . else tojson end' "$ROOT/config/thresholds.json"; }

nlines() { if [ -z "$1" ]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }

@test "AC1: alfred-config get returns the override for agent-m and the global for lead-x" {
  jq --version
  fx '{"agent-m": {"wip-limit": 3}}'
  mkproj "$BATS_TEST_TMPDIR/m" agent-m; mkproj "$BATS_TEST_TMPDIR/x" lead-x
  cget "$BATS_TEST_TMPDIR/m" "$FX" wip-limit
  [ "$status" -eq 0 ]; [ "$output" = 3 ]
  cget "$BATS_TEST_TMPDIR/x" "$FX" wip-limit
  [ "$status" -eq 0 ]; [ "$output" = 2 ]
}

# git_proj: $PROJ is a git checkout of agent-m (committed), plus a worktree $WT.
git_proj() {
  PROJ="$BATS_TEST_TMPDIR/gp"; WT="$BATS_TEST_TMPDIR/wt"
  mkproj "$PROJ" agent-m; mkdir -p "$PROJ/sub/deep"
  git -C "$PROJ" init -q
  git -C "$PROJ" add -A
  git -C "$PROJ" -c user.email=t@example.invalid -c user.name=t commit -q -m c
  git -C "$PROJ" worktree add -q "$WT"
}

@test "AC2: the same value from a subdirectory of the checkout and from the worktree" {
  fx '{"agent-m": {"wip-limit": 3}}'; git_proj
  cget "$PROJ/sub/deep" "$FX" wip-limit; [ "$output" = 3 ]
  cget "$WT" "$FX" wip-limit; [ "$output" = 3 ]
}

@test "AC2: no config anywhere, and outside any git repository, give the global value and no read of /.alfred/config.json" {
  fx '{"agent-m": {"wip-limit": 3}}'
  REALJQ=$(command -v jq); REALCAT=$(command -v cat)
  SHIM="$BATS_TEST_TMPDIR/shim"; LOG="$BATS_TEST_TMPDIR/args.log"; mkdir -p "$SHIM"; : > "$LOG"
  for t in jq cat; do
    printf '#!/bin/sh\nfor a in "$@"; do printf "%%s\\n" "$a" >> "%s"; done\nexec %s "$@"\n' "$LOG" "$([ $t = jq ] && echo "$REALJQ" || echo "$REALCAT")" > "$SHIM/$t"
    chmod +x "$SHIM/$t"
  done
  mkdir -p "$BATS_TEST_TMPDIR/bare"
  PATH="$SHIM:$PATH" cget "$BATS_TEST_TMPDIR/bare" "$FX" wip-limit
  [ "$output" = 2 ]
  PATH="$SHIM:$PATH" cget / "$FX" wip-limit
  [ "$output" = 2 ]
  grep -qF "$FX" "$LOG"                          # the shim does log file arguments
  run grep -qxF /.alfred/config.json "$LOG"
  [ "$status" -eq 1 ]
}

@test "AC2: the AGENT_ID env is not used" {
  fx '{"agent-m": {"wip-limit": 3}}'; mkproj "$BATS_TEST_TMPDIR/x" lead-x
  AGENT_ID=agent-m cget "$BATS_TEST_TMPDIR/x" "$FX" wip-limit
  [ "$output" = 2 ]
}

@test "AC2: a nested config in a subdirectory wins over the checkout; one without agent_id falls through" {
  fx '{"agent-m": {"wip-limit": 3}}'; git_proj
  mkproj "$PROJ/sub" lead-x
  cget "$PROJ/sub" "$FX" wip-limit; [ "$output" = 2 ]
  echo '{}' > "$PROJ/sub/.alfred/config.json"
  cget "$PROJ/sub" "$FX" wip-limit; [ "$output" = 3 ]
}

@test "AC8: other agents and other keys are unchanged, and overrides is not a threshold" {
  fx '{"agent-m": {"wip-limit": 3}}'
  mkproj "$BATS_TEST_TMPDIR/m" agent-m; mkproj "$BATS_TEST_TMPDIR/x" lead-x
  jq 'del(.overrides)' "$FX" > "$BATS_TEST_TMPDIR/plain.json"
  run bash -c 'cd "$1" && "$2" names --file "$3"' _ "$BATS_TEST_TMPDIR/x" "$CFG" "$FX"
  [ "$status" -eq 0 ]
  [ "$output" = "$(jq -r 'keys_unsorted[]' "$BATS_TEST_TMPDIR/plain.json")" ]
  [[ "$output" != *overrides* ]]
  for n in $(jq -r 'keys_unsorted[]' "$BATS_TEST_TMPDIR/plain.json"); do
    cget "$BATS_TEST_TMPDIR/x" "$FX" "$n"; a=$output
    cget "$BATS_TEST_TMPDIR/x" "$BATS_TEST_TMPDIR/plain.json" "$n"
    [ "$a" = "$output" ] || { echo "lead-x $n"; return 1; }
    if [ "$n" != wip-limit ]; then
      cget "$BATS_TEST_TMPDIR/m" "$FX" "$n"
      [ "$a" = "$output" ] || { echo "agent-m $n"; return 1; }
    fi
  done
  cget "$BATS_TEST_TMPDIR/m" "$FX" wip-limit; [ "$output" = 3 ]
  cget "$BATS_TEST_TMPDIR/x" "$FX" overrides
  [ "$status" -eq 2 ]; [[ "$stderr" == *"unknown threshold"* ]]
}

@test "AC11: --file and ALFRED_THRESHOLDS both honour the overlay" {
  fx '{"agent-m": {"wip-limit": 3}}'; mkproj "$BATS_TEST_TMPDIR/m" agent-m
  run bash -c 'cd "$1" && ALFRED_THRESHOLDS="$3" "$2" get wip-limit' _ "$BATS_TEST_TMPDIR/m" "$CFG" "$FX"
  [ "$output" = 3 ]
  run bash -c 'cd "$1" && "$2" get wip-limit --file "$3"' _ "$BATS_TEST_TMPDIR/m" "$CFG" "$FX"
  [ "$output" = 3 ]
}

# bad_case <key> <json-value> <agent-name>: alfred-config for the bad key falls back to the global value with one line naming the key.
bad_case() {
  fx "$(jq -cn --arg k "$1" --argjson v "$2" '{"agent-m": {($k): $v}}')"
  mkproj "$BATS_TEST_TMPDIR/m" agent-m
  cget "$BATS_TEST_TMPDIR/m" "$FX" "$1"
  [ "$status" -eq 0 ]
  [ "$output" = "$(glob "$1")" ]
  [ "$(nlines "$stderr")" = 1 ]
  [[ "$stderr" == "alfred-config: "*"$1"* ]]
  [[ "$stderr" != *"stop allowed"* ]]
}

@test "AC9: wip-limit as a string falls back" {
  bad_case wip-limit '"3"';
}
@test "AC9: wip-limit null falls back" {
  bad_case wip-limit null;
}
@test "AC9: wip-limit -1 falls back" {
  bad_case wip-limit -1;
}
@test "AC9: wip-limit -0 falls back" {
  bad_case wip-limit -0;
}
@test "AC9: wip-limit 1e400 falls back" {
  bad_case wip-limit 1e400;
}
@test "AC9: wip-limit as an array falls back" {
  bad_case wip-limit '[3]';
}
@test "AC9: workable-states [1] (right type, bad elements) falls back" {
  bad_case workable-states '[1]';
}
@test "AC9: refine-label as an empty string falls back" {
  bad_case refine-label '""';
}
@test "AC9: loop-check-deadline-seconds above the global falls back" {
  bad_case loop-check-deadline-seconds 11;
}
@test "AC9: ready-state as an empty string falls back" {
  bad_case ready-state '""'
}
@test "AC9: waiting-label as an empty string falls back" {
  bad_case waiting-label '""'
}
@test "AC9: loop-check-timeout-seconds 0 falls back" {
  bad_case loop-check-timeout-seconds 0;
}
@test "AC9: loop-check-deadline-seconds 0.5 falls back" {
  bad_case loop-check-deadline-seconds 0.5;
}

@test "AC9: an override of a name that does not exist globally, and of overrides itself: get wip-limit is quiet" {
  mkproj "$BATS_TEST_TMPDIR/m" agent-m
  for pair in 'no-such-name:1' 'overrides:{"x":1}'; do
    fx "$(jq -cn --arg k "${pair%%:*}" --argjson v "${pair#*:}" '{"agent-m": {($k): $v, "wip-limit": 3}}')"
    cget "$BATS_TEST_TMPDIR/m" "$FX" wip-limit
    [ "$status" -eq 0 ]; [ "$output" = 3 ]; [ -z "$stderr" ]
  done
  fx '{"agent-m": {"no-such-name": 1}}'
  cget "$BATS_TEST_TMPDIR/m" "$FX" wip-limit
  [ "$output" = 2 ]; [ -z "$stderr" ]
}

@test "AC9: overrides not an object: one line naming the agent and overrides, global value" {
  fx '"x"'; mkproj "$BATS_TEST_TMPDIR/m" agent-m
  cget "$BATS_TEST_TMPDIR/m" "$FX" wip-limit
  [ "$status" -eq 0 ]; [ "$output" = 2 ]
  [ "$(nlines "$stderr")" = 1 ]; [[ "$stderr" == *overrides*agent-m* ]]
}

@test "AC9: the agent entry not an object: one line naming the agent and overrides, global value" {
  fx '{"agent-m": 5}'; mkproj "$BATS_TEST_TMPDIR/m" agent-m
  cget "$BATS_TEST_TMPDIR/m" "$FX" wip-limit
  [ "$status" -eq 0 ]; [ "$output" = 2 ]
  [ "$(nlines "$stderr")" = 1 ]; [[ "$stderr" == *overrides*agent-m* ]]
}

@test "AC9: an empty agent id and a non-object overrides: one line saying the agent is unknown" {
  fx '"x"'
  mkdir -p "$BATS_TEST_TMPDIR/bare"; cget "$BATS_TEST_TMPDIR/bare" "$FX" wip-limit
  [ "$output" = 2 ]; [ "$(nlines "$stderr")" = 1 ]; [[ "$stderr" == *"agent unknown"* ]]
}

@test "AC9: a bad key and a valid key on the same agent: the valid one applies, quietly" {
  fx '{"agent-m": {"chase-interval-minutes": "x", "wip-limit": 3}}'; mkproj "$BATS_TEST_TMPDIR/m" agent-m
  cget "$BATS_TEST_TMPDIR/m" "$FX" wip-limit; [ "$output" = 3 ]; [ -z "$stderr" ]
  cget "$BATS_TEST_TMPDIR/m" "$FX" chase-interval-minutes
  [ "$output" = 10 ]; [ "$(nlines "$stderr")" = 1 ]; [[ "$stderr" == *chase-interval-minutes* ]]
}

@test "AC9: lead-x is quiet next to a malformed agent-m entry" {
  fx '{"agent-m": {"wip-limit": "x"}}'; mkproj "$BATS_TEST_TMPDIR/x" lead-x
  cget "$BATS_TEST_TMPDIR/x" "$FX" wip-limit; [ "$output" = 2 ]; [ -z "$stderr" ]
  fx '{"agent-m": 5}'
  cget "$BATS_TEST_TMPDIR/x" "$FX" wip-limit; [ "$output" = 2 ]; [ -z "$stderr" ]
}

@test "AC9: overrides not an object warns for every agent, lead-x included" {
  fx '[1]'; mkproj "$BATS_TEST_TMPDIR/x" lead-x
  cget "$BATS_TEST_TMPDIR/x" "$FX" wip-limit
  [ "$output" = 2 ]; [ "$(nlines "$stderr")" = 1 ]; [[ "$stderr" == *overrides*lead-x* ]]
}

# --- AC12: the shipped file -------------------------------------------------

@test "AC12: the shipped file gives 3 for motion and 2 for every other id" {
  for id in lead-x motion-2 Motion; do
    mkproj "$BATS_TEST_TMPDIR/$id" "$id"
    cget "$BATS_TEST_TMPDIR/$id" "$ROOT/config/thresholds.json" wip-limit
    [ "$output" = 2 ] || { echo "$id"; return 1; }
  done
  mkproj "$BATS_TEST_TMPDIR/motion" motion
  run bash -c 'cd "$1" && env -u ALFRED_THRESHOLDS "$2" get wip-limit' _ "$BATS_TEST_TMPDIR/motion" "$CFG"
  [ "$output" = 3 ]
  [ "$(jq -c '.overrides | keys' "$ROOT/config/thresholds.json")" = '["motion"]' ]
  [ "$(jq -c '.overrides.motion | keys' "$ROOT/config/thresholds.json")" = '["wip-limit"]' ]
}

# --- AC13 -------------------------------------------------------------------

@test "AC13: agreement/lead.md is byte-identical to main and still names wip-limit by key" {
  if git -C "$ROOT" rev-parse --verify -q 'refs/remotes/origin/main^{commit}' >/dev/null 2>&1; then
    git -C "$ROOT" show refs/remotes/origin/main:agreement/lead.md | cmp - "$ROOT/agreement/lead.md"
  elif [ "${CI:-}" = true ]; then
    echo "origin/main does not resolve in CI"; return 1
  else
    skip "no origin/main"
  fi
  grep -qF 'wip-limit' "$ROOT/agreement/lead.md"
}

# --- AC14: docs -------------------------------------------------------------

@test "AC14: the README names overrides, the pickup path and that ALFRED_THRESHOLDS does not affect the Stop check" {
  grep -qF '`overrides`' "$ROOT/README.md"
  grep -qF 'cold restart, or new session after plugin update' "$ROOT/README.md"
  grep -qF '`ALFRED_THRESHOLDS` does not affect the Stop check' "$ROOT/README.md"
  grep -qF 'agent unknown' "$ROOT/README.md"
  sec=$(awk '/^## Thresholds/ {f=1; next} /^## / {f=0} f' "$ROOT/README.md")
  [[ "$sec" == *overrides* && "$sec" == *'/tmp'* && "$sec" == *note-turn* && "$sec" == *motion* ]]
  hub=$(awk '/^### Reusing the check from the hub and Alfred/ {f=1; next} /^##+ / {f=0} f' "$ROOT/README.md")
  [[ "$hub" == *overrides* ]]
}

@test "AC14: the baseline record carries the Precedent line and the A and C alternatives" {
  f="$ROOT/docs/baseline/thresholds-overrides.md"
  grep -q '^Precedent: none declared' "$f"
  grep -qF 'ALFRED_THRESHOLDS' "$f"
  grep -qiF 'overlay' "$f"
}

# --- AC15: time budget --------------------------------------------------------

# jq_shim: a jq on PATH that counts its calls in $CNT.
jq_shim() {
  REALJQ=$(command -v jq); SHIM="$BATS_TEST_TMPDIR/cshim"; CNT="$BATS_TEST_TMPDIR/jq.count"
  mkdir -p "$SHIM"; : > "$CNT"
  printf '#!/bin/sh\necho x >> "%s"\nexec %s "$@"\n' "$CNT" "$REALJQ" > "$SHIM/jq"; chmod +x "$SHIM/jq"
}

@test "AC15: alfred-config get makes at most 4 jq calls, with and without overrides, and stays fast" {
  jq_shim; mkproj "$BATS_TEST_TMPDIR/motion" motion
  jq 'del(.overrides)' "$ROOT/config/thresholds.json" > "$BATS_TEST_TMPDIR/plain.json"
  for f in "$ROOT/config/thresholds.json" "$BATS_TEST_TMPDIR/plain.json"; do
    : > "$CNT"
    PATH="$SHIM:$PATH" cget "$BATS_TEST_TMPDIR/motion" "$f" wip-limit
    [ "$status" -eq 0 ]
    echo "jq calls: $(wc -l < "$CNT")"
    [ "$(wc -l < "$CNT")" -le 4 ]
  done
  # the git-toplevel fall-through, the worst case
  git_proj; mkdir -p "$PROJ/sub/.alfred"; echo '{}' > "$PROJ/sub/.alfred/config.json"
  : > "$CNT"
  PATH="$SHIM:$PATH" cget "$PROJ/sub" "$ROOT/config/thresholds.json" wip-limit
  [ "$(wc -l < "$CNT")" -le 4 ]
  ts=()
  for i in 1 2 3 4 5; do
    a=$(date +%s%N); "$CFG" get wip-limit --file "$ROOT/config/thresholds.json" >/dev/null; b=$(date +%s%N)
    ts+=($(( (b - a) / 1000000 )))
  done
  med=$(printf '%s\n' "${ts[@]}" | sort -n | sed -n 3p)
  echo "median ms: $med"
  [ "$med" -lt 300 ]
}

# --- AC16: the resolver contract -------------------------------------------------

LIB() { echo "$ROOT/lib/thresholds-resolve.sh"; }

@test "AC16: thr_effective applies the agent's valid overrides, drops the overrides key, warns once per bad key" {
  fx '{"agent-m": {"wip-limit": 3, "chase-max-tries": "x"}}'
  run --separate-stderr bash -c '. "$1"; thr_effective "$2" agent-m pfx' _ "$(LIB)" "$FX"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.["wip-limit"]' <<< "$output")" = 3 ]
  [ "$(jq -r '.["chase-max-tries"]' <<< "$output")" = "$(glob chase-max-tries)" ]
  [ "$(jq -r 'has("overrides")' <<< "$output")" = false ]
  [ "$(nlines "$stderr")" = 1 ]; [[ "$stderr" == "pfx: "*chase-max-tries* ]]
}

@test "AC16: thr_effective on a structural fault prints the global object and one prefixed line" {
  fx '"x"'
  run --separate-stderr bash -c '. "$1"; thr_effective "$2" agent-m pfx' _ "$(LIB)" "$FX"
  [ "$status" -eq 0 ]
  [ "$(jq -S 'del(.overrides)' "$FX")" = "$(jq -S . <<< "$output")" ]
  [ "$(nlines "$stderr")" = 1 ]; [[ "$stderr" == "pfx: "* ]]
}

@test "AC16: thr_effective on a non-object or missing file returns 1 and prints nothing" {
  echo '[1]' > "$BATS_TEST_TMPDIR/arr.json"
  for f in "$BATS_TEST_TMPDIR/arr.json" "$BATS_TEST_TMPDIR/none.json"; do
    run --separate-stderr bash -c '. "$1"; thr_effective "$2" agent-m pfx' _ "$(LIB)" "$f"
    [ "$status" -eq 1 ]; [ -z "$output" ]
  done
}

@test "AC16: thr_get prints what thr_effective has, and returns 1 with no output for an unknown name" {
  fx '{"agent-m": {"wip-limit": 3, "refine-label": ""}}'
  eff=$(bash -c '. "$1"; thr_effective "$2" agent-m pfx 2>/dev/null' _ "$(LIB)" "$FX")
  for n in $(jq -r 'keys_unsorted[]' <<< "$eff"); do
    run --separate-stderr bash -c '. "$1"; thr_get "$2" agent-m "$3" pfx' _ "$(LIB)" "$FX" "$n"
    [ "$status" -eq 0 ]
    [ "$output" = "$(jq -r --arg n "$n" '.[$n] | if type == "string" then . else tojson end' <<< "$eff")" ] || { echo "$n"; return 1; }
  done
  for n in nope overrides; do
    run --separate-stderr bash -c '. "$1"; thr_get "$2" agent-m "$3" pfx' _ "$(LIB)" "$FX" "$n"
    [ "$status" -eq 1 ]; [ -z "$output" ]
  done
}

@test "AC16: thr_get complains about the requested key only" {
  fx '{"agent-m": {"wip-limit": "x", "chase-max-tries": "y"}}'
  run --separate-stderr bash -c '. "$1"; thr_get "$2" agent-m wip-limit pfx' _ "$(LIB)" "$FX"
  [ "$output" = 2 ]; [ "$(nlines "$stderr")" = 1 ]; [[ "$stderr" == *wip-limit* ]]
}

@test "AC16: the lib holds no exit, no set -e, no set -u, and is sourced under set -u" {
  run grep -nE '\bexit\b|^\s*set\s+-' "$(LIB)"
  [ "$status" -eq 1 ]
  fx '{"agent-m": {"wip-limit": 3}}'
  run bash -c 'set -u; . "$1"; thr_get "$2" agent-m wip-limit pfx' _ "$(LIB)" "$FX"
  [ "$status" -eq 0 ]; [ "$output" = 3 ]
}

@test "AC16: the shellcheck workflow lists the lib in the exit-code audit" {
  grep -E 'for f in .*lib/thresholds-resolve\.sh' "$ROOT/.github/workflows/shellcheck.yml"
}

@test "AC16: alfred-config still works on the raw file when the lib is missing" {
  P="$BATS_TEST_TMPDIR/plug"; mkdir -p "$P"; cp -r "$ROOT/bin" "$ROOT/config" "$P/"
  mkproj "$BATS_TEST_TMPDIR/motion" motion
  run bash -c 'cd "$1" && "$2" get wip-limit' _ "$BATS_TEST_TMPDIR/motion" "$P/bin/alfred-config"
  [ "$status" -eq 0 ]; [ "$output" = 2 ]
  run "$P/bin/alfred-config" get overrides
  [ "$status" -eq 2 ]
  run "$P/bin/alfred-config" names
  [[ "$output" != *overrides* ]]
}
