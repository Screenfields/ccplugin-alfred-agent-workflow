# Escalation labels

Baseline record for CCW-254 (version 2.55.4). The work item is
https://github.com/Screenfields/ccplugin-alfred-agent-workflow/issues/254; this file records
the result in short form (AP-ADR0035 item 7). The skill text in
`skills/file-escalation-when-blocked/SKILL.md` is the source of truth.

## Precedent and decision

The precedent is `skills/drop-issue/SKILL.md:34`, which creates its label inline, in the
skill's own step right before `gh issue create`. This is a skill, not an ADR and not a
baseline rule: no ADR or baseline doc covers label creation. The owner, the hub and Alfred
decided on 2026-11-29 that the escalation skill does the same, with one difference: it
fails closed, with no `|| true` and no `2>/dev/null`.

## Why the skill creates the labels

The create step named `escalation,level:1,urgency:p3`, and none of the three existed in any
readable repo, so `gh issue create` failed with `could not add label: 'escalation' not found`
and filed nothing. There is no shared label list in the plugin (the only other label
creation is the drop-issue line), so the skill creates the two labels it needs, in the same
fenced block, right before filing. `urgency:p3` is dropped: project-manager only displays it.
The issue carries exactly `escalation` and `level:1`, the pair project-manager filters on.

## Fixed colours and descriptions

`gh label create` without `--color` gives a random colour, so each label has a fixed pair.

| Label | Colour | Description |
|---|---|---|
| `escalation` | `B60205` | Escalation filed by an agent (read by project-manager) |
| `level:1` | `FBCA04` | Escalation level 1: triage by project-manager |

## Effect of --force

`--force` updates the colour and description of an existing label and never deletes it. In
a repo where the labels already exist (project-manager's), the first run overwrites their
colour and description. Names and the labels on issues are unchanged. Project-manager reads
names only, so the overwrite is cosmetic and accepted. A second run changes nothing.

## Stop decision

Each create has its own handler that prints the repo and exits 1. If a create is denied, the
skill stops, files nothing and prints `escalation not filed: cannot create label ... in
{owner}/{repo}; stop and report`. It never files an unlabelled issue, and the after-filing
step does not run. gh's own 403 text does not name the repo, so the skill echoes it. Whether
spoke and worker tokens may create labels is not verified; this decision covers a denial.

## level:2

The skill neither creates nor applies `level:2`. Project-manager's swap from `level:1` to
`level:2` stays with project-manager. Whether its add-labels call creates a missing `level:2`
is unverified by this item.

## Not changed

The body schema v1 and the title prefix, the after-filing step (`--add-label blocked`, with
CCW-227), `skills/drop-issue/SKILL.md` and `config/thresholds.json`.
