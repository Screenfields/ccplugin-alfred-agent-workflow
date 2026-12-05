# Per-agent threshold overrides

Baseline record for CCW-298 (version 2.57.0). The work item is
https://github.com/Screenfields/ccplugin-alfred-agent-workflow/issues/298. This file records the
design in short form (AP-ADR0035 item 7). The code in `lib/thresholds-resolve.sh` and the
"Per-agent overrides" part of the "Thresholds" section of `README.md` are the source of truth.

Precedent: none declared

## Problem

The owner asked for `wip-limit` 3 for motion, with every other lead at 2. `alfred-config` honours
`ALFRED_THRESHOLDS`, but `bin/alfred-loop-check` and `hooks/stop.sh` always read the plugin's own
file. Motion's skills would read 3 while its Stop check counted at 2.

## Decision (option B)

An optional key `overrides` in `config/thresholds.json`, keyed by `agent_id`, resolved by one
shared lib, `lib/thresholds-resolve.sh`. `bin/alfred-config`, `bin/alfred-loop-check` and the
deadline read of `hooks/stop.sh` call it. The release ships `{"motion": {"wip-limit": 3}}`.
A malformed override falls back to the global value for that key with one stderr line and never
turns the check off.

## Alternatives rejected

- (A) Every reader honours `ALFRED_THRESHOLDS`, a file the hub provides. The variable replaces the
  whole file, so motion's file would be a full copy that drifts from the plugin on each release,
  and missing keys make `alfred-config` exit 2 or silently turn off optional features. Readers fail
  differently on a bad file. Existing tests set the variable and then run `hooks/stop.sh`. It needs a
  plugin update and a devbox roll, and a roll that comes first reproduces the split.
- (C) A per-checkout overlay file in `.alfred/`. It needs the same resolver plus a new file format.
  A multi-repo lead can read different files from different cwds. Tracked, the file sits in motion's
  repo, outside the hub's reach. Untracked, nothing writes it and a fresh clone loses it. Readers
  still need a plugin update.

Why B: the override and the readers ship in one plugin version, so there is no mixed state inside a
session. Nothing is placed on a devbox. The cost is a plugin release for each later per-lead change.

## Pickup

The `install-alfred-plugin` init container on a cold restart after the pin bump in alfred-cc-tools.
No devbox roll and no gitops change.
