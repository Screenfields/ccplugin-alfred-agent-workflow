# Refine queue

Baseline record for CCW-287 (version 2.56.0). The work item is
https://github.com/Screenfields/ccplugin-alfred-agent-workflow/issues/287; this file records
the design in short form (AP-ADR0035 item 7). The code in `bin/alfred-loop-check` and the
"Loop check at the end of every turn" section of `README.md` are the source of truth.

## Problem

A follow-up filed with plain `gh issue create` and a `quick-log` label has no state label, so
the loop check did not see it. A lead whose only open work was such follow-ups ended its turn
with the Stop hook silent and read the silence as "nothing left" (the Cleartoon stall, about
1.5 hours).

## Decisions of 2026-11-29

1. A queue-only state blocks the stop, like an actionable item: one block per signature per
   chase interval.
2. Queue items are counted and chased. At `chase-max-tries` the line says `refine it, close it
   or defer it`, with no hub escalation.
3. Deferral uses the optional key `refine-skip-labels` (start value `["status:backlog"]`). A
   deferred item is counted (CLI `deferred`, and the line `Refine queue N, deferred M.` in a
   block) and never blocks. The key leaves `actionable()`, `parked-labels` and the parked logic
   alone: parking a stale note with a waiting label would create an owner question that does
   not exist and put the item in the owner's `/alfred-agent:waiting` walkthrough. The verb is
   `defer`, not `park`.
4. No author or age filter.
5. The hub owns `agreement/lead.md`; its Endings sentence merges in the same release, never
   before it, and reads `defer it`.
6. The queue is off unless the thresholds file names `refine-label` (hub answer 2, as with the
   evidence lookup of CCW-213). The plugin's own `config/thresholds.json` names it, so a lead's
   default is on; the hub and Alfred opt in explicitly. The script holds no default and no
   label literal (the convention of CCW-176).

## Behaviour

- Queue: an open issue in `repos` with the `refine-label`, no label of `workable-states`, no
  parked label and no label of `refine-skip-labels`. Membership is computed from the labels of
  each run, not stored. A comment alone does not remove an item.
- One `jq` call over the items the single `gh issue list` per repo already returns; no extra
  `gh` call. It does not touch `actionable()`, so the queue never enters the busy count that
  `wip-limit` reads and is never listed under "continue with the next one".
- The queue is merged after the actionable set for the signature, the chase state, the
  evidence lookup and the stored note. Deferred items are in none of these, so they never
  block and never change a signature.
- The CLI prints `{items, refine, deferred, direct_unread, warnings}`; `items` is unchanged.
- A bad `refine-label` (not a non-empty string) or `refine-skip-labels` (not a list of strings)
  makes the thresholds file malformed: stop allowed, warning.
- If the queue filter fails, the check uses the actionable set only (today's behaviour) and
  prints one `info` line to stderr, never a warning to the owner.

## Release

Lead checklist on the issue: handle the lead's own queue items by closing or deferring them,
merge hub PR 289 in the same release, then the pin PR in `alfred-cc-tools` with the canary.
