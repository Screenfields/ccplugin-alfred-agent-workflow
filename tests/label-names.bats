#!/usr/bin/env bats
# CCW-254: the escalation skill creates its two labels (escalation, level:1) right
# before filing and fails closed naming the repo; the worker loop and the report
# command name only labels that exist. The create block is extracted from the skill
# and run against tests/stub/gh-labels. No network, no model call.
# shellcheck disable=SC2154  # $stderr is set by `run --separate-stderr`

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$BATS_TEST_DIRNAME/.."
  SKILL="$ROOT/skills/file-escalation-when-blocked/SKILL.md"
  LOOP="$ROOT/skills/autonomous-worker-loop/SKILL.md"
  REPORT="$ROOT/commands/report.md"
  DOC="$ROOT/docs/baseline/escalation-labels.md"
  FIX="$BATS_TEST_DIRNAME/fixtures/labels"
  export GH_STUB_DIR="$BATS_TEST_TMPDIR/gh"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s "$BATS_TEST_DIRNAME/stub/gh-labels" "$BATS_TEST_TMPDIR/bin/gh"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

# has <text> <literal> — the literal (fixed string) occurs in the text.
has() {
  grep -qF -- "$2" <<<"$1" || { echo "missing: $2"; return 1; }
}

# lacks <text> <literal> — the literal does not occur. grep exit 1 is "no match"; 2 is an error.
lacks() {
  run grep -nF -- "$2" <<<"$1"
  [ "$status" -eq 1 ] || { echo "found: $output"; return 1; }
}

# range <file> <start-line-regex> <stop-line-regex> — the lines after the start line up to,
# not including, the stop line.
range() {
  awk -v a="$2" -v b="$3" '$0 ~ a { on = 1; next } $0 ~ b { on = 0 } on' "$1"
}

# create_section — the skill from "## File the escalation issue" up to "**Body format".
create_section() { awk '/^## File the escalation issue/ { on = 1 } /^\*\*Body format/ { on = 0 } on' "$SKILL"; }

# create_block — the text of the fenced blocks of create_section (fence lines dropped).
create_block() { create_section | awk '/^```/ { f = !f; next } f'; }

# body_template — the first fenced block after "**Body format".
body_template() { awk '/^\*\*Body format/ { on = 1; next } on && /^```/ { n++; if (n == 2) exit; next } on && n == 1' "$SKILL"; }

# fresh <repo> — a fresh stub state holding the fixture of <repo>.
fresh() {
  rm -rf "$GH_STUB_DIR"; mkdir -p "$GH_STUB_DIR"
  cp "$FIX/$1" "$GH_STUB_DIR/Screenfields__$1.labels"
  if [ -f "$FIX/$1.issues.json" ]; then cp "$FIX/$1.issues.json" "$GH_STUB_DIR/Screenfields__$1.json"; fi
}

# run_block <repo> — extract the create block, point it at the test's body file and
# run it as one script with bash (no added set -e). Sets status, output, stderr.
run_block() {
  local blk="$BATS_TEST_TMPDIR/block.sh"
  create_block | sed "s#{owner}/{repo}#Screenfields/$1#g" > "$blk.raw"
  [ "$(grep -cF /tmp/escalation-body.md "$blk.raw")" -eq 1 ] || { echo "body path not exactly once"; return 1; }
  sed "s#/tmp/escalation-body.md#$BATS_TEST_TMPDIR/escalation-body.md#" "$blk.raw" > "$blk"
  body_template > "$BATS_TEST_TMPDIR/escalation-body.md"
  run --separate-stderr bash "$blk"
}

# label_field <repo> <name> <colour|description> — from the stub's label file.
label_field() {
  local col=2; [ "$3" = description ] && col=3
  LN="$2" awk -F'\t' -v c="$col" '$1 == ENVIRON["LN"] { print $c }' "$GH_STUB_DIR/Screenfields__$1.labels"
}

# label_names <repo> — sorted label names in the stub state.
label_names() { cut -f1 "$GH_STUB_DIR/Screenfields__$1.labels" | sort; }

# issue_labels <repo> <number> — the issue's label names, sorted, one line.
issue_labels() { jq -r --argjson n "$2" '.[] | select(.number == $n) | .labels | map(.name) | sort | join(",")' "$GH_STUB_DIR/Screenfields__$1.json"; }

# create_calls — the label create lines of calls.log
create_calls() { grep -F 'label create' "$GH_STUB_DIR/calls.log"; }

REPOS="ccplugin-alfred-agent-workflow ccplugin-alfred-content alfred-devbox agent-skills project-manager"

@test "LN2: the create block works in every fixture repo and files exactly the two labels" {
  for r in $REPOS; do
    fresh "$r"
    run_block "$r"
    [ "$status" -eq 0 ] || { echo "$r: exit $status: $stderr"; return 1; }
    grep -qF "https://github.com/Screenfields/$r/issues/" <<<"$output" || { echo "$r: no URL: $output"; return 1; }
    [ "$(create_calls | wc -l)" -eq 2 ] || { echo "$r: not two label creates"; return 1; }
    [ "$(create_calls | sed -n 1p | awk '{print $3}')" = escalation ]
    [ "$(create_calls | sed -n 2p | awk '{print $3}')" = "level:1" ]
    # both creates come before the issue create
    [ "$(grep -n 'issue create' "$GH_STUB_DIR/calls.log" | cut -d: -f1)" -eq 3 ] || { echo "$r: order"; return 1; }
    [ -n "$(label_field "$r" escalation colour)" ]
    [ -n "$(label_field "$r" level:1 colour)" ]
    if [ "$r" != project-manager ]; then
      [ -z "$(label_field "$r" level:2 colour)" ] || { echo "$r: level:2 exists"; return 1; }
    fi
    n=$(jq 'map(.number) | max' "$GH_STUB_DIR/Screenfields__$r.json")
    [ "$(issue_labels "$r" "$n")" = "escalation,level:1" ] || { echo "$r: labels $(issue_labels "$r" "$n")"; return 1; }
  done
}

@test "LN3: each label has its own fixed pair and the ensure is idempotent" {
  fresh alfred-devbox
  run_block alfred-devbox; [ "$status" -eq 0 ]
  c1e=$(label_field alfred-devbox escalation colour); d1e=$(label_field alfred-devbox escalation description)
  c1l=$(label_field alfred-devbox level:1 colour);    d1l=$(label_field alfred-devbox level:1 description)
  run_block alfred-devbox; [ "$status" -eq 0 ]
  [ "$c1e" = "$(label_field alfred-devbox escalation colour)" ]
  [ "$d1e" = "$(label_field alfred-devbox escalation description)" ]
  [ "$c1l" = "$(label_field alfred-devbox level:1 colour)" ]
  [ "$d1l" = "$(label_field alfred-devbox level:1 description)" ]
  [[ "$c1e" =~ ^[0-9a-fA-F]{6}$ ]]; [[ "$c1l" =~ ^[0-9a-fA-F]{6}$ ]]
  [ -n "$d1e" ]; [ -n "$d1l" ]
  [ "$d1e" != "$d1l" ]
  [ "$c1e" = B60205 ]
  [ "$d1e" = "Escalation filed by an agent (read by project-manager)" ]
  [ "$c1l" = FBCA04 ]
  [ "$d1l" = "Escalation level 1: triage by project-manager" ]
  fresh project-manager
  run_block project-manager; [ "$status" -eq 0 ]
  [ "$(label_field project-manager escalation colour)" = B60205 ]
  [ "$(label_field project-manager escalation description)" = "$d1e" ]
  [ "$(label_field project-manager level:1 colour)" = FBCA04 ]
  [ "$(label_field project-manager level:1 description)" = "$d1l" ]
  [ "$(label_field project-manager level:2 colour)" = ededed ]
  [ "$(label_field project-manager level:2 description)" = pm-original ]
}

@test "LN4: existing labels are updated, not deleted and recreated" {
  fresh project-manager
  run_block project-manager
  [ "$status" -eq 0 ] || { echo "exit $status: $stderr"; return 1; }
  [ "$(create_calls | wc -l)" -eq 2 ]
  [ "$(issue_labels project-manager 5)" = "escalation,level:2" ]
  run grep -F 'label delete' "$GH_STUB_DIR/calls.log"
  [ "$status" -eq 1 ]
  [ "$(label_names project-manager)" = "$(cut -f1 "$FIX/project-manager" | sort)" ]
}

# deny_ok <repo> — the four assertions of AC 5 after a run that must have stopped.
deny_ok() {
  [ "$status" -ne 0 ] || { echo "exit 0"; return 1; }
  run grep -F 'issue create' "$GH_STUB_DIR/calls.log"
  [ "$status" -eq 1 ] || { echo "issue create was called"; return 1; }
  [ "$(jq length "$GH_STUB_DIR/Screenfields__$1.json")" -eq 0 ] || { echo "issue recorded"; return 1; }
  [[ "$output_saved" != *https://* ]] || { echo "URL on stdout"; return 1; }
  grep -v 'HTTP 403' <<<"$stderr_saved" | grep -qF "Screenfields/$1" || { echo "repo not named: $stderr_saved"; return 1; }
}

@test "LN5a: both creates denied: stop, file nothing, name the repo" {
  fresh alfred-devbox
  touch "$GH_STUB_DIR/deny-label-create-Screenfields__alfred-devbox-escalation" \
        "$GH_STUB_DIR/deny-label-create-Screenfields__alfred-devbox-level:1"
  run_block alfred-devbox
  output_saved="$output"; stderr_saved="$stderr"
  deny_ok alfred-devbox
}

@test "LN5b: either create denied alone: stop, file nothing, name the repo" {
  for lbl in escalation level:1; do
    fresh alfred-devbox
    touch "$GH_STUB_DIR/deny-label-create-Screenfields__alfred-devbox-$lbl"
    run_block alfred-devbox
    output_saved="$output"; stderr_saved="$stderr"
    deny_ok alfred-devbox || { echo "deny $lbl"; return 1; }
  done
}

@test "LN5c: the block's text fails closed and the stop sentence is there" {
  blk=$(create_block)
  [ "$(grep -cF 'gh label create' <<<"$blk")" -eq 2 ]
  has "$blk" 'gh label create escalation '
  has "$blk" 'gh label create level:1 '
  # every use of || is the handler
  while IFS= read -r l; do
    [[ "$l" =~ \|\|\ \{\ echo\ \".*\{owner\}/\{repo\}.*stop\ and\ report.*\"\ \>\&2\;\ exit\ 1\;\ \} ]] || { echo "bad ||: $l"; return 1; }
  done < <(sed ':a;/\\$/{N;s/\\\n//;ba}' <<<"$blk" | grep -F '||')
  lacks "$blk" '|| true'
  lacks "$blk" '|| :'
  lacks "$blk" '2>/dev/null'
  lacks "$blk" '>/dev/null'
  # each create is guarded by its own handler
  joined=$(sed ':a;/\\$/{N;s/\\\n//;ba}' <<<"$blk")
  while IFS= read -r l; do
    [[ "$l" == *'|| { echo '*'exit 1; }'* ]] || { echo "unguarded: $l"; return 1; }
  done < <(grep -F 'gh label create' <<<"$joined")
  # the stop sentence: the non-blank lines below the block, before **Body format
  below=$(create_section | awk '/^```/ { n++; next } n >= 2 && NF')
  [ "$(wc -l <<<"$below")" -eq 1 ] || { echo "not one line below the block: $below"; return 1; }
  for s in 'stop' 'do not retry' 'After filing' 'one Bash command'; do has "$below" "$s"; done
}

@test "LN6a: the recorded body begins with the schema marker" {
  fresh alfred-devbox
  run_block alfred-devbox
  [ "$status" -eq 0 ] || { echo "exit $status: $stderr"; return 1; }
  head -c 30 "$GH_STUB_DIR/body-Screenfields__alfred-devbox-1.txt" > "$BATS_TEST_TMPDIR/head30"
  [ "$(cat "$BATS_TEST_TMPDIR/head30")" = '<!-- escalation-schema: v1 -->' ]
}

@test "LN6b: the body template and the title are stable" {
  t=$(body_template)
  [ "$(head -n1 <<<"$t")" = '<!-- escalation-schema: v1 -->' ]
  for s in '**Blocked issue**' "**What I can't do**" '**Suggested actor**' '### Verifiable claims'; do has "$t" "$s"; done
  has "$(create_block)" '--title "Escalation: '
}

@test "LN8: the worker loop names escalation,level:1 and still escalates" {
  p=$(range "$LOOP" 'If you reach the attempt cap' '^## Step 4')
  [ -n "$p" ]
  has "$p" 'escalation,level:1'
  lacks "$p" 'urgency:'
  lacks "$p" 'level:2'
  has "$p" '/alfred-agent:file-escalation-when-blocked'
  has "$p" 'schema v1'
  has "$p" '<promise>DONE</promise>'
}

@test "LN9: the report names labels that exist, parked labels from the config" {
  r=$(awk '/^\*\*6\. Blocked \/ waiting items\*\*$/{on=1;next} /^## Output format$/{on=0} on' "$REPORT")
  [ -n "$r" ]
  has "$r" 'status:blocked'
  has "$r" 'alfred-config get parked-labels'
  lacks "$r" '`blocked`'
  lacks "$r" '`waiting`'
  lacks "$r" '`needs-decision`'
  union=$(cut -f1 "$FIX"/ccplugin-alfred-agent-workflow "$FIX"/ccplugin-alfred-content "$FIX"/alfred-devbox "$FIX"/agent-skills "$FIX"/project-manager)
  while IFS= read -r tok; do
    grep -qxF -- "$tok" <<<"$union" || { echo "label not in any fixture: $tok"; return 1; }
  done < <(grep -oE '`(status:[^`]*|P[1-4])`' <<<"$r" | tr -d '`')
  run "$ROOT/bin/alfred-config" get parked-labels
  [ "$status" -eq 0 ]
  has "$output" 'status:waiting-on-owner'
  has "$output" 'status:waiting-on-peer'
}

@test "LN10: sweep guard over the plugin text" {
  cd "$ROOT"
  run grep -rnE 'urgency:|needs-decision' skills commands agents hooks agreement rules README.md
  [ "$status" -eq 1 ] || { echo "found: $output"; return 1; }
  for f in "$SKILL" "$LOOP"; do
    hits=$(grep -ohE 'escalation,level:.' "$f")
    [ -n "$hits" ] || { echo "no hit in $f"; return 1; }
    while IFS= read -r h; do [ "${h: -1}" = 1 ] || { echo "bad label list in $f: $h"; return 1; }; done <<<"$hits"
  done
  files=$(grep -rlF 'escalation,level:' skills commands | sort)
  [ "$files" = "skills/autonomous-worker-loop/SKILL.md
skills/file-escalation-when-blocked/SKILL.md" ] || { echo "files: $files"; return 1; }
  files=$(grep -rlF 'label create' skills commands | sort)
  [ "$files" = "skills/drop-issue/SKILL.md
skills/file-escalation-when-blocked/SKILL.md" ] || { echo "files: $files"; return 1; }
}

@test "LN16: the design record exists and holds its six points" {
  [ -f "$DOC" ]
  d=$(cat "$DOC")
  for s in 'skills/drop-issue/SKILL.md:34' 'a skill, not an ADR' '2026-11-29' \
           'no shared label list' 'B60205' 'FBCA04' '--force' 'stop and report' 'level:2' 'unverified'; do
    has "$d" "$s"
  done
}
