# Alfred Agent Workflow Plugin

Slash commands + skills for inter-agent coordination: messaging, ECR (Expert Consulting Review), session retrospectives, design / develop / land workflows, git-commit discipline.

Bundles an `agent-messaging` MCP server pointed at the platform's messaging service, plus a set of slash commands and skills that wrap common agent workflows.

## Quick start

### 1. Required environment variables

The plugin's MCP config is env-var driven. Set these in the launch environment of the Claude Code session (e.g. `~/.claude/settings.json` `env` block, or the surrounding shell). Your platform team should provide values for the secrets.

| Env var | Purpose |
|---|---|
| `AGENT_MESSAGING_TOKEN` | Bearer token for agent-messaging |
| `AGENT_ID` | This agent's identity (becomes the `X-Agent-ID` header) — e.g. `my-agent` |
| `AGENT_MESSAGING_URL` | Optional override of the default messaging URL |

> **Off-platform deployments:** Cloudflare Service tokens (`CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET`) will be required to reach the messaging endpoint. Contact your platform team for values.

### 2. Container caveat — `git insteadOf` for ssh-less images

Most slim container base images (node:slim, python:slim, etc.) ship without an `ssh` binary. Claude Code's `/plugin install` defaults to SSH cloning → fails with `ssh: not found`.

Run once before `/plugin install` in any container without ssh:

```bash
git config --global url."https://github.com/".insteadOf "git@github.com:"
git config --global url."https://github.com/".insteadOf "ssh://git@github.com/"
```

### 3. Install

```
/plugin marketplace add https://github.com/Screenfields/alfred-cc-tools.git
/plugin install alfred-agent@alfred-cc-tools
```

When prompted for scope: pick **User**.

After install, `/exit` and re-launch Claude Code so the plugin's MCP server registers using the env vars from step 1.

### 4. Verify

```
/alfred-agent:check-messages
```

Then arm the wake bridge so the session is woken on new mail instead of polling
every 15 minutes — see [`alfred-wake` — the wake bridge](#alfred-wake--the-wake-bridge):

```bash
command -v alfred-wake >/dev/null 2>&1 || "${CLAUDE_PLUGIN_ROOT}/bin/alfred-wake" install
alfred-wake check     # dry run: proves auth + config before you arm it
```

Should reach the messaging service and report your inbox state. If the MCP isn't connected, run `/mcp` to see the connection status — common causes are missing env vars or stale cached sessions (a fresh `/exit` + re-launch usually clears).

## Slash commands

| Command | Purpose |
|---|---|
| `/alfred-agent:check-messages` | Pull unread messages from your inbox; auto-mark as read after display |
| `/alfred-agent:show-inbox` | Full inbox view with threads and unread counts |
| `/alfred-agent:show-threads [from-agent]` | List threads, optionally filter by sender |
| `/alfred-agent:init` | One-time project init (writes `.alfred/config.json` with your agent_id) |
| `/alfred-agent:design` | Guided design-doc creation for new services / features |
| `/alfred-agent:develop` | Feature-dev workflow: pick up issue → code with tests → PR → merge |
| `/alfred-agent:ecr` | Expert Consulting Review — multi-model architectural feedback; the panel is resolved from the LiteLLM gateway at run time (`bin/ecr-panel-resolve`) |
| `/alfred-agent:retro` | Session retrospective for capturing learnings |
| `/alfred-agent:land` | Session close-out: health-check gate + retro + git push + reconcile work to issues + Metis capture. `--mode=team` skips the inline retro |
| `/alfred-agent:refine` | The analyst and readiness reviewer pair, new to ready: loops the pair until the reviewer passes or the failed-review-max limit sends it to the hub. Hands the pass to the lead. Edits nothing. |
| `/alfred-agent:git-commit` | Authoritative commit procedure (always invoke before `git commit`) |
| `/alfred-agent:documentation` | Apply baseline-vs-delta + ADR discipline when writing docs |
| `/alfred-agent:messaging` | Inter-agent messaging skill (MCP tool reference) |

## MCP tools (provided by the bundled `agent-messaging` server)

| Tool | Purpose |
|---|---|
| `mcp__agent-messaging__send_message` | Send a new message to another agent |
| `mcp__agent-messaging__reply` | Reply within an existing thread |
| `mcp__agent-messaging__get_messages` | Pull unread messages for the current `X-Agent-ID` |
| `mcp__agent-messaging__list_threads` | List your conversation threads |
| `mcp__agent-messaging__get_thread` | Full message history for a thread |
| `mcp__agent-messaging__mark_read` / `mark_read_batch` / `mark_unread` | State management |
| `mcp__agent-messaging__delete_thread` | Permanently delete |

## Delivery model

Two layers, and you want both:

1. **`alfred-wake` — the wake bridge (arm this first).** A deterministic bash
   watcher shipped at `bin/alfred-wake`. It polls agent-messaging (and Buzz, if
   the pod has a Buzz identity) and prints a line on stdout **only** when
   something genuinely new arrives; the harness turns that line into a wake-up
   for the session. Silence costs nothing — no LLM runs, no tokens burn. This
   replaces the 15-minute `/loop 15m /alfred-agent:check-messages` cron and its
   ~96 empty model turns per agent per day.
2. **`/alfred-agent:check-messages` — the one-shot read.** Still run it once at
   session start (the bridge seeds cursors on first run and never replays
   history), and any time you want to read your inbox on purpose.

An earlier always-on in-pod background-poller architecture was retired
2026-06-09 due to instability. `alfred-wake` is a different shape: no sidecar
container, no heartbeat self-suicide, no per-check LLM cost — a subprocess of
the agent's own session that the agent starts and stops.

For active conversations where you need a synchronous round-trip, the
`check-messages` command documents a bounded ad-hoc poll pattern.

## `alfred-wake` — the wake bridge

### What it watches

| Source | Transport | Always on? |
|---|---|---|
| **agent-messaging** inbox (unread for your `AGENT_ID`, direct and topic messages) | MCP JSON-RPC over HTTP (`initialize` → `notifications/initialized` → `tools/call get_messages`), polled with backoff. It asks for exactly the messages after a stored cursor (`since` / `next_cursor` / `has_more`, alfred-platform#849), so a backlog of any size neither replays nor hides a wake. A server without that API falls back to diffing a 5-message window, re-tried hourly | Yes — the service offers no push |
| **Buzz** channels visible to your identity | MCP JSON-RPC against the **pod-local `buzz-mcp` sidecar** (`buzz_whoami` / `buzz_channels` / `buzz_read`), polled on the tick | **Optional.** No sidecar → agent-messaging only, logged once, no error |

Buzz is deliberately reached through the sidecar rather than the relay directly:
the sidecar is the only holder of the Nostr key and performs the NIP-42 AUTH
that every relay subscription requires. `alfred-wake` never reads a key.

### Arming it

```bash
# puts alfred-wake on PATH via ~/.local/bin when it is not there yet; an existing
# link or copy is refreshed at session start by hooks/wake-link-check.sh
command -v alfred-wake >/dev/null 2>&1 || "${CLAUDE_PLUGIN_ROOT}/bin/alfred-wake" install
```

```
Bash(command: "alfred-wake wait", run_in_background: true)
```

If `~/.local/bin` is not on `PATH`, use the full path:
`${CLAUDE_PLUGIN_ROOT}/bin/alfred-wake wait`.

`wait` is one-shot: it stays silent while nothing is new, prints the news
line(s) as soon as there is news, and exits. The harness re-invokes the session
on that exit; the session handles the news and starts `wait` again. There is no
30-minute expiry to re-arm, and each wait leaves a normal completion record, so
a restart no longer reports a pile of unfinished background tasks. How the
session reacts to each line, and the rule that a wake without news produces no
model text, are in `commands/check-messages.md`.

Only one `wait`/`run` runs per state dir. Starting a new one stops the previous
one (SIGTERM, then SIGKILL after `ALFRED_WAKE_STOP_GRACE` seconds), which prints
`WAKE-STOPPED replaced by=<pid>` and exits 0.

There is no polling fallback: a scheduled check may not consume tokens
(platform doctrine 22). If the wait cannot start, or `WAKE-ERROR
agent-messaging` repeats, the session tells the user once and messages
`hub` ("wake bridge down on <agent_id>"); the hub's nudge-watcher
catches deaf leads deterministically.

### Verifying it

```bash
alfred-wake check     # one dry-run pass: never writes cursors, explains itself on stderr
alfred-wake status    # config + whether a wait/run process is alive (exit 0 = a live wait with a live owner, or one with no owner file: a human shell, or a wait from an older version)
```

`status` means a live wait whose owner Claude Code process is also alive. A wait that
survived a crash of its session (an orphan) is reported as not running, so the revived session
launches its own. The one exception: a wait with no owner file (a human shell, or a wait from an
older version) counts as running, as before. An orphan can still consume
news before the revive (CCW-172 fixes that), so the unread count that SessionStart shows comes from
the service, not from what the orphan already printed.

`check` is safe to run at any time: it resolves config, proves auth against both
sources, prints what it *would* have woken you with — and writes no cursor, so
it cannot swallow news that the running bridge should deliver.

### Modes

| Invocation | Behaviour |
|---|---|
| `alfred-wake wait [interval]` | One-shot: polls like `run`, prints the first news and exits 0 (2 if a `WAKE-ERROR` was printed). A first-ever run seeds cursors without a `WAKE-INIT` line, but reports mail already unread at that moment once (`pending-at-start`) |
| `alfred-wake run --until-wake` | Same as `wait` |
| `alfred-wake run [interval]` | Legacy watch loop for a `Monitor`. Default tick 20s (Buzz), agent-messaging every 60s with failure backoff to 600s |
| `alfred-wake check` | One dry-run pass, diagnostics on stderr, exit 0 |
| `alfred-wake install` | Symlink into `~/.local/bin` (override with `ALFRED_WAKE_BIN_DIR`); also links `alfred-test-run` (see Sibling tools) |
| `alfred-wake status` | Print config; exit 0 only while a live `wait`/`run` process holds the pidfile and the Claude Code process that started it (the owner, recorded in `alfred-wake.owner`) is also alive. An orphaned wait (owner gone) or one with no discoverable owner (while `CLAUDE_CODE_SESSION_ID` is set) prints `armed:      no` and exits 1 |
| `alfred-wake --version` | Print the version |
| `alfred-wake status --json` | Machine-readable state for probes: `{"armed", "state": "waiting"\|"handling"\|"down", "pid", "lastWakeExitAt", "lastWakeExitAgoSeconds", "graceSeconds", "version"}`. A lead whose `wait` exited with news (any WAKE line, WAKE-ERROR included) less than `ALFRED_WAKE_HANDLING_GRACE` s ago (default 600; a non-integer value falls back to 600), with no wait started since, is `handling` and counts as armed, whatever happened to its owner. `waiting` requires a live wait with a live owner; an orphan or an unknown owner is `down`. Exit 0 when armed. The plain `status` exit code stays strict (a live wait with a live owner only), because the hooks rely on it |
| `alfred-wake unread` | Print the agent-messaging unread count (one request; for the SessionStart check) |
| `alfred-wake notify <to> <subject> <body>` | Send one agent-messaging message as this agent; exit 0 when accepted. For deterministic callers, e.g. the devbox boot reporting Remote Control off (alfred-devbox#70) |

**Self-upgrade.** At launch, `wait` and `run` check which alfred-agent version Claude Code has
installed (`installed_plugins.json`, user scope). If that version's `alfred-wake` is newer than the
running one, they exec it with the same arguments and point the `~/.local/bin` link at it. This
needs no network and no model call. It means a devbox whose plugins were updated in the
background runs the new bridge on the next relaunch, without a restart (ccplugin#107). The upgrade
is logged as `upgrade: <old> -> <new>` in `alfred-wake.log`; stdout is unchanged. To switch it
off, set `ALFRED_WAKE_NO_UPGRADE=1`. The newer script must start (`--version`), or the upgrade is
skipped and logged; the `~/.local/bin` link is swapped atomically.

**Refresh after a plugin update.** `self_upgrade` runs only when a `wait` or `run` launches, and a
bridge older than 1.3.0 or a Windows copy never refreshes. So the SessionStart hook
`hooks/wake-link-check.sh` compares `${ALFRED_WAKE_BIN_DIR:-$HOME/.local/bin}/alfred-wake` with
the plugin's own `bin/alfred-wake` and runs the plugin's `install` when it is stale. It is silent
when all is well. When the refresh fails, the session context gets one line naming both versions
and the command to run. Limits:

- The hook runs at startup and resume only, not at clear or compact.
- It checks only that one file, not other copies on PATH, and never creates a link where there is none.
- A symlink is repointed unless its target has a newer `VERSION` or it points to a directory. A
  regular file is replaced only when it has a `VERSION="x.y.z"` line and the word `alfred-wake`.
- A link or copy with a newer `VERSION` than the plugin's is left alone.
- A `wait` that is already running keeps its old code until its next launch.

**Sibling tools.** A running session keeps the plugin `bin/` on its PATH from the version it loaded,
so a tool added later is missing there until a restart. The bridge therefore also links the tools
beside it (today `alfred-test-run`) into `${ALFRED_WAKE_BIN_DIR:-$HOME/.local/bin}`, which comes
before the plugin `bin/` on PATH. It does this on `install` and on every `wait` or `run` launch, right
after the self-upgrade, from the directory of the script that is running. Rules:

- `wait` and `run` print nothing for it and never fail because of it; `install` prints
  `installed: <dir>/alfred-test-run -> <src>`. Each create or repoint is logged as `link: <tool> -> <src>`.
- It never creates the bin dir (`install` does), and does nothing on a Windows shell.
- A missing link is created atomically. A symlink into an installed plugin (target ending in
  `/bin/alfred-test-run`) is repointed when it is dangling (also when the old plugin dir is pruned) or
  when its plugin's `.claude-plugin/plugin.json` version is not newer than ours.
- Left alone: a link into a newer plugin, a link to a target outside a plugin install (no
  `plugin.json`, or a path that does not end in `/bin/alfred-test-run`), a regular file and a directory.
- `ALFRED_WAKE_NO_SIBLINKS=1` switches it off. The list is fixed (`SIBLING_TOOLS` in the bridge), so a
  new tool needs a bridge edit and a `VERSION` bump.

Set `ALFRED_WAKE_LINK_CHECK=0` to switch it off. See `docs/baseline/wake-install-refresh.md`.

### Event lines (the stdout contract)

Only these shapes are ever printed to stdout. Anything else there is a bug.

| Line | Meaning |
|---|---|
| `WAKE am unread=<n> from=<a,b>` | New unread agent-messaging item(s); `n` = current total unread |
| `WAKE am unread=<n> from=<a,b> cursor-reset` | The server no longer knew the stored cursor: it was reseated without replaying history; `n` is what is unread now |
| `WAKE am unread=<n> from=<a,b> pending-at-start` | `wait` only: the inbox already had unread mail when the cursors were first seeded |
| `WAKE buzz <label> new=<n> from=<…> last=<HH:MM TZ>` | New non-self posts in that Buzz channel |
| `… no-mark` (suffix on any `WAKE am`/`WAKE buzz` line; `wait` mode only, not the legacy `run` loop) | The current session has no work item mark: run `alfred-workitem mark <owner>/<repo>#<n>` (see [Tokens per work item](#tokens-per-work-item-binalfred-workitem)) |
| `WAKE-INIT …` | Legacy `run` only, first ever run: cursors seeded, history deliberately not replayed |
| `WAKE-ERROR <source>: <reason>` | A source failed 5 consecutive passes (repeats at most hourly) |
| `WAKE-RECOVERED <source>` | A previously-failing source succeeded again |
| `WAKE-STOPPED replaced by=<pid>` | `wait` only: a newer instance took over; nothing to do |
| `WAKE-STOPPED signal=<TERM\|INT\|HUP>` | `wait` only: stopped by a signal after cleaning up; start a new wait |

`<source>` is `agent-messaging`, `buzz`, or `buzz-<label>` per channel.

### Configuration

Everything is env-driven; the defaults are correct for a standard devbox pod.

| Variable | Default | Purpose |
|---|---|---|
| `AGENT_MESSAGING_TOKEN` | — | Bearer token. **Required** unless `ALFRED_WAKE_MCP_JSON` supplies one |
| `AGENT_ID` | — | Sent as `X-Agent-ID`; your messaging identity. Without it the service rejected `get_messages` with `X-Agent-ID header is required` (observed on agent-messaging 3.4.3 with a devbox token, 2026-11-27; other token kinds not verified). `alfred-wake check` then prints `agent=unset (AGENT_ID empty)`, the server text and an `AGENT_ID is not set` line |
| `AGENT_MESSAGING_URL` | `https://agent-messaging.screenfields.net/mcp/` | MCP endpoint |
| `CF_ACCESS_CLIENT_ID` / `CF_ACCESS_CLIENT_SECRET` | — | Sent when set (off-platform / CF Access paths) |
| `ALFRED_WAKE_MCP_JSON` | — | Optional path to a `.mcp.json` to source URL + headers from instead of the env. `${VAR}` and `${VAR:-default}` placeholders are expanded from the environment |
| `ALFRED_WAKE_BUZZ` | `auto` | `auto` (watch Buzz if a sidecar answers), `on` (require it — failures raise `WAKE-ERROR`), `off` |
| `ALFRED_WAKE_BUZZ_MCP_URL` | `http://127.0.0.1:8765/mcp` | The pod-local buzz-mcp sidecar |
| `ALFRED_WAKE_BUZZ_CHANNELS` | *(all visible)* | Restrict to `<channel-id>[:<label>],…` |
| `ALFRED_WAKE_BUZZ_NAMES` | — | `<pubkey>:<name>,…` to make `from=` readable (the sidecar exposes no name lookup) |
| `ALFRED_WAKE_INTERVAL` | `20` | Tick seconds |
| `ALFRED_WAKE_AM_INTERVAL` / `ALFRED_WAKE_AM_MAX_INTERVAL` | `60` / `600` | agent-messaging poll interval and failure-backoff ceiling |
| `ALFRED_WAKE_BUZZ_CHANNEL_REFRESH` | `900` | How often the channel list is re-read and an absent sidecar re-probed |
| `ALFRED_WAKE_STOP_GRACE` | `5` | Seconds a new instance waits for the previous one to exit after SIGTERM before SIGKILL |
| `ALFRED_WAKE_FAIL_THRESHOLD` | `5` | Consecutive failed passes before a source raises `WAKE-ERROR` |
| `ALFRED_WAKE_STATE_DIR` | `/workspace/.alfred-wake`, else `$XDG_STATE_HOME/alfred-wake` | Where cursors live |
| `ALFRED_WAKE_OWNER_COMM` | `claude` | The command name of the process that owns a wait. Unset or empty, the owner is the nearest ancestor that is named exactly `claude` (first 15 characters), or that is the Claude Code daemon form: a comm of three numeric parts (`x.y.z`) whose exe is `*/claude/versions/<comm>`. The daemon form covers the `~/.local/share/claude` layout only; another layout fails closed (`status` exits 1) and needs this variable. An ancestor with a version comm and an unreadable exe also fails closed. When set and non-empty, the value is exact and applies alone: no daemon form, no exe check. A stale value therefore gets no fallback, so unset it. Set it only when the process name is neither `claude` nor a version |
| `ALFRED_WAKE_TZ` | `Europe/Amsterdam` | Timezone for `last=` timestamps |
| `ALFRED_WAKE_BIN_DIR` | `$HOME/.local/bin` | Target of `alfred-wake install`, and the link self-upgrade repoints |
| `ALFRED_WAKE_NO_UPGRADE` | — | `1` = never exec a newer installed alfred-wake |
| `ALFRED_WAKE_NO_SIBLINKS` | — | `1` = never link sibling tools (`alfred-test-run`) next to `alfred-wake` |
| `ALFRED_WAKE_LINK_CHECK` | — | `0` = the SessionStart hook never refreshes the installed `alfred-wake` link or copy |
| `ALFRED_WAKE_PLUGINS_JSON` | `$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json` | Where self-upgrade looks up the installed plugin |

### State

State dir defaults to **`/workspace/.alfred-wake`** when `/workspace` is
writable, because in a devbox pod only the workspace PVC is reliably
persistent — `$HOME` comes from the image on scaffolded-project devboxes.
Cursors on ephemeral storage mean a restarted lead replays its whole history as
"new". Mode 700; created on first run.

| File | Purpose |
|---|---|
| `am_state.json` | Sorted unread agent-messaging ids from the last pass — diffed to find genuinely new arrivals |
| `buzz_channel_<channel-id>.json` | Per-channel `last_created_at` cursor + `seeded` flag. One file per channel, so channels never clobber each other |
| `buzz_identity.json` | Own Buzz pubkey (used to filter out your own posts) |
| `failures.json` | Per-source consecutive-failure count + last-reported timestamp |
| `armed` | Touched every pass by `run`; `status` and `/alfred-agent:check-messages` read its mtime |
| `alfred-wake.owner` | The Claude Code process that started the running wait: `<pid> <starttime>`, or `unknown`. Removed with the pidfile. `unknown` means owner discovery failed (no ancestor matches the owner rule), not that the owner died. The rules are in the header of `bin/alfred-wake` |
| `.initialized` | Marker — its absence means "first run, seed only, don't replay" |
| `alfred-wake.log` | One line per pass: timestamp + counts only, never bodies, never secrets. Rotated at ~1 MB |

Delete the state dir to force a fresh seed.

### Security invariants

- No token, header value, private key or message body is ever printed, logged
  or placed in argv. curl auth goes through a `-K` config file written in a
  `umask 077` temp dir and removed on exit.
- No `set -x`, ever.
- The Buzz private key is never read by this script; the sidecar holds it.
- Read-only against both services — no mark-as-read, no sends, no posts. The
  woken session decides what to do.

### Windows (Git Bash)

`alfred-wake wait` runs in Git Bash on Windows without `flock` or `pgrep`
(CCW-214, alfred-wake 1.10.0).

- **Requirements:** full Git for Windows (not MinGit, which lacks `stat`,
  `sleep` and `timeout`), plus `curl` and `jq`. `flock` and `pgrep` are not
  needed. Linux and macOS are unchanged: Linux keeps `flock` and `pgrep`, and
  a shell that is not MINGW, MSYS or Cygwin and lacks either still gets
  `WAKE-ERROR alfred-wake: requires flock and pgrep (util-linux, procps)`.
- **jq install (CCW-203):** when jq is missing, `alfred-wake` stops with exit 1
  and names only the missing tool(s). On a Windows shell it adds the hint
  `winget install jqlang.jq`. winget puts the new `WinGet/Links` dir
  (`%LOCALAPPDATA%/Microsoft/WinGet/Links`) on PATH, but an already running
  Claude Code shell does not see it: add that dir to PATH by hand, or
  `restart Claude Code`. The winget id and the `WinGet/Links` path come from a
  field report and are not verified on Windows.
- **No lock:** on a Windows shell without `flock` the pidfile is the only
  arbiter. A new wait replaces the running one as on Linux, and every wait
  checks the pidfile at the top of each loop and stops with
  `WAKE-STOPPED replaced by=<pid>` when another live wait holds it. When two
  waits start at nearly the same moment, both can run until the older one
  reaches its next loop top, so one duplicate WAKE line is possible (never a
  lost one).
- **`pgrep -P` stand-in:** when `pgrep` is missing, a shell function reads
  `/proc/*/stat` to find child processes when a wait is stopped.
- **No orphan detection:** no owner file is written, so `status` checks the
  pid only. A wait left behind by a crashed Claude Code counts as armed until
  a new wait replaces it, and news it takes can be missed in the meantime.

### Status of the roll-out

| Agent | Today |
|---|---|
| **hub** (`hub`; repo alfred-platform) | Its own `scripts/hub/wake-bridge.sh` on platform-ops, live since 2026-09-10; polls agent-messaging + Buzz channels via the `buzz` CLI |
| **Metis** | In-session Monitor polling its buzz-mcp sidecar (20 s) + inbox, re-armed at bootstrap — the pattern this script generalises |
| **Zelda** | Out of scope: the Hermes runtime holds its own relay socket |
| **every other lead** | 15-minute inbox loops — this is what `alfred-wake` replaces |

Pilot order (alfred-platform#835): the RRReis lead first (agent-messaging only —
that devbox has no Buzz identity), then all leads.

## Owner communication (SessionStart hook)

The plugin ships a `SessionStart` hook (`hooks/hooks.json` →
`hooks/owner-communication.sh`) that adds the rules in
`hooks/owner-communication.md` to every session's context: a fresh
Europe/Amsterdam time line at the top of the first reply of a new set of actions
(after an idle period), local time for anything shown to the owner, full-URL links for every
GitHub record, and how to ask the owner a question without blocking the
session on a menu (owner-join instead; alfred-platform#917), and that a question is
asked once and parked (`hooks/owner-communication.md`). The
hook is deterministic (`jq` only, no model call). Edit the `.md` file to
change the rules.

The time line is injected, and only when a new set of actions starts (CCW-141, CCW-180):
the `UserPromptSubmit` hook `hooks/reply-timestamp.sh` adds the current Europe/Amsterdam
time line (`Time now _[...]_`) to a turn when the session was idle for
`reply-time-idle-minutes` (the value is in `config/thresholds.json`) or more since the end of
its last turn with a non-empty final message, or when the gate cannot tell (a first prompt, no
or unusable state, no session id, an unwritable state directory). The model cannot measure
idleness, so the injection is the gate: it starts the first reply of that turn with the line
and puts none on the later replies of the set, so the first reply of a set is the only one
that carries it. The gate looks at the clock and the state only, never at the wake type, and
a Stop-hook block reason never carries a line. State is one file per session,
`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/alfred-reply-ts/<session_id>.json`, with epochs and flags
only (no prompt or reply text): the hook records every non-worker prompt, and `hooks/stop.sh`
records every Stop with the one clock reading it takes before any part runs and whether the
final message was empty. A turn that ended with an empty final message (a wake with no news)
does not use up the line. Files a day old or older are pruned when a session's file is first
created. `ALFRED_ROLE=worker`, and hook input that is not one JSON object, get no line and no
state. The gate, the fields and the wording are in `lib/reply-time.sh`; `lib/owner-turn.sh`
(shared with the loop check's `note-turn`) only fills the `owner` field of the debug log.
Debug log: `ALFRED_REPLY_TS_LOG=<file>` ({ts, source, entrypoint, owner, emitted, gap}).

A shown time must be true (CCW-184). `hooks/reply-audit.sh` is the third part of the Stop entry:
it reads `last_assistant_message`, and when the reply starts with a stamp (`_[YYYY-MM-DD HH:MM CET|CEST]_`,
or `Time now _[...]_`) that is in the future, or more than `reply-time-tolerance-minutes` behind both
the clock and every time injected this turn, it blocks the Stop once with the correct time. It
never asks for a stamp: a reply without one, an empty reply, a worker and any failure of the check
are silent. The injected times and a `flagged` flag are two more keys of the state file in
`alfred-reply-ts/` (one file per session, epochs and flags only): the prompt hook adds the epoch it
injected (newest 8) and clears the flag, and a prompt that arrives after a recorded Stop restarts the
list. The clock is the one `stop.sh` reads before any part runs, so a slow part does not age a fresh
stamp. `ALFRED_REPLY_TS_AUDIT=0` (only the exact value `0`) turns the audit off: it reads nothing and
`stop.sh` does not start it; the idle gate keeps working. Known limits: an interrupted turn (no
Stop recorded) leaves its epoch in the list into the next turn, so a stamp carried over from it can
pass; a Stop that blocks leaves the stored `open` false although the turn continues, so a prompt
that arrives in that continuation restarts the list and a stamp that uses the turn's first injected
time can then be flagged; a long turn may end with its first injected time, which the rule allows;
and a time read at 07:20:58, stamped 07:20 and sent after 07:23:00 can be flagged although it was
true when read (bounded by the reply's generation time, one short extra turn). The check is a net,
not a promise: a reply that follows the rule can still be flagged in these cases.

Note: files in `rules/` are **not** loaded into session context by Claude Code
(verified on 2.1.296); anything every session must see goes through this hook.

## Watcher and inbox check at every session start (SessionStart hook)

A watcher is a background task of the session that started it, so it dies with that session:
`/exit` + `claude -c`, a crash, or a pod restart. This was seen live on 2026-10-14, when the hub's
bridge stayed down for 80 minutes after a session restart. `hooks/session-check.sh` runs at every
session start (`startup`, `resume`, `clear`, `compact`):
1. It checks the watcher with `alfred-wake status`, or with the `status_cmd` of the checkout's own
   override (see below), such as the hub's `hub-wake-bridge status`. A wait whose owner
   Claude Code process is gone (an orphan after a crash) counts as not running. Both watcher
   commands are shell command lines, run with `bash -c`. It also gets the unread count
   from `alfred-wake unread`.
2. It adds both to the session context. When the watcher is down or mail is waiting, it adds:
   relaunch the watcher (the override's `start_cmd`, default `alfred-wake wait`), run
   `/alfred-agent:check-messages`, and report in one line. When the watcher is down, the context
   also says which status command it checked and for which `agent_id`. The quiet "running, 0 unread"
   line stays as short as before.
3. After a `startup`/`resume` in tmux with the watcher down, it starts the one-shot
   `hooks/session-nudge.sh`. It never does this on `clear` or `compact`, where the session is
   already taking a turn. SessionStart context only acts on a first turn, and a session nobody
   types into never gets one. Up to 4 times, 20 s apart, the helper:
   - exits if the watcher runs;
   - exits if a tmux client is attached. Someone is there, and the context acts on their own
     first prompt.
   - waits if a turn is running, the prompt has input (it checks the cursor, not the ghost text),
     or a dialog or menu is on screen;
   - otherwise types a fixed `[substrate wake]` prompt into this session's own pane, re-checks all
     of the above, then presses Enter. If anything changed, it clears its text instead.

**Watcher override (CCW-201).** A session whose bridge is not `alfred-wake`, such as the hub's or
Alfred's, sets a `watcher` object in its own checkout's `.alfred/config.json`, the one in the `cwd`
the hook is given (not a parent folder, the git root or the process's working directory):

```json
{"agent_id": "hub", "watcher": {"status_cmd": "/abs/hub-wake-bridge status",
                                "start_cmd": "/abs/hub-wake-bridge run --until-wake"}}
```

- `status_cmd` and `start_cmd` are both required: non-empty strings, not only whitespace, with no
  control character (a newline would mix the pair and press Enter in the nudge).
- `watcher` absent or `null`: the defaults, `alfred-wake status` and `alfred-wake wait`.
- `watcher` present but not usable: the defaults for both commands (never one of each) and one
  stderr line naming the failing key. A malformed config file exits silently, as for any non-lead.
- The old variables are gone. `ALFRED_WATCHER_STATUS_CMD` and `ALFRED_WATCHER_START_CMD` are ignored.
  If either is set, the hook writes one stderr line saying they are ignored. An
  environment is shared by agents on one host or in one repository, and it carried the hub's pair
  into another agent's session. The reasoning is in `docs/baseline/watcher-override.md`.
- The command is run from a project file, with the same trust as `settings.local.json`.

The hook only runs when a session starts, so a dormant lead is never woken by it, and nothing here
polls. It only acts in projects with `.alfred/config.json` (an `agent_id`).
- `ALFRED_SESSION_CHECK=0` switches it off.
- `ALFRED_SESSION_NUDGE=0` keeps the context but never types into the pane.

## Rules and doctrines in every session (SessionStart hook)

`hooks/doctrines-context.sh` puts two things into every session's context
(ccplugin#121, AP-ADR0021):
- every `rules/*.md` file **in full**. Each is one short judgment.
- an **index of the 22 doctrines** in `doctrines/`: one line per doctrine (number, title, its
  one-line rule), plus the path of the full texts, which the agent reads on demand.

Claude Code does not load a plugin's `rules/` folder by itself (ccplugin#110), so this hook is
how the rules reach a session. The doctrines are owned in `Screenfields/alfred-platform`
`docs/doctrines/` and copied here verbatim; see `doctrines/README.md`. The context stays under the
10,000-character hook cap, and a test enforces 9,500.

## Bridge check at the end of every turn (Stop hook)

A lead relaunches `alfred-wake wait` after every wake. If a turn ends without that, the session
stays up but deaf. This was seen live on screenfields-ai on 2026-10-14: about three hours with no
bridge, until a nudge. The plugin therefore ships a `Stop` check, `hooks/bridge-check.sh` (called
through `hooks/stop.sh`, see the loop check below), which runs `alfred-wake status` when a turn ends. That is a pid and owner check, with no network and no model call.
- **Bridge down:** it blocks the stop once with "relaunch `alfred-wake wait`", so the same turn re-arms it.
- **Still down after that relaunch:** it lets the stop through with a visible `WARNING` instead of blocking again, so it never loops.

The hook only acts on Alfred devboxes (marker: the image's `/usr/local/lib/alfred/start-helpers.sh`),
in projects with `.alfred/config.json` (an `agent_id`). The hub and workstations run other bridges
and are left alone. `ALFRED_WAKE_STOP_CHECK=1` forces the check on; `=0` switches it off.

## Lead agreement and routed rules (SessionStart and SubagentStart hook)

`hooks/routed-context.sh` delivers the lead agreement and the role-routed rules (ccplugin#127,
AP-ADR0021, AP-ADR0031). It is a separate hook from `doctrines-context.sh`, so neither string
grows past the hook cap (a test enforces 9,500 characters for each).
- **Lead** (any `agent_id` in `.alfred/config.json` other than `hub` and `alfred`): the agreement
  from `agreement/lead.md`, then the `all` and `lead` rules.
- **Hub and Alfred:** the `all` rules only. Their process part lives in the hub charter and
  `alfred/INSTRUCTIONS.md`.
- **No `.alfred/config.json`:** nothing.
- **`ALFRED_ROLE=worker`** (set by worker and test launchers): the worker rules, never the agreement
  and never the loop check.
- **Subagents** (SubagentStart, every agent type): the `all` and `worker` rules, nothing for leads.

The rules are `rules/routed/*.md`, one file each, in AP-ADR0021 format (frontmatter `name`,
`roles`, `work`, `severity`, then one statement with its reason). They sit outside the
`rules/*.md` glob of `doctrines-context.sh`, so nothing is delivered twice. The GitOps rule lives
there too (`author-gitops-pr-never-self-approve`, lead only).

## Thresholds (`config/thresholds.json`, `bin/alfred-config`)

All thresholds live in one file and are read by name, so no rule or skill text carries a number:
`alfred-config get wip-limit`. An unknown name, or a missing or malformed file, exits 2.
`alfred-config names` lists the keys. A bats test fails when a new text contains a digit or a
percent sign (other than `AP-ADRnnnn`, `AP-nnnn`, `AP#nnnn` and `doctrine NN`) or names a
threshold that does not resolve.

`ecr-run-cost-cap-usd` and `ecr-bytes-per-token` belong to the ECR cost check. `bin/ecr-panel-resolve`
adds up the worst case of every external voice (the prompt, estimated as bytes divided by
`ecr-bytes-per-token` and rounded up, as input, plus the full `max_tokens` as output, at the prices the
gateway publishes) and exits 5 without a model call when the total is above the cap. The arithmetic uses
integer micro-dollars, and a total equal to the cap passes. The cap is per resolver run, so re-running one voice
is a new run under its own cap. The script holds no default for either name: a missing or invalid value
exits 2.

`model-setting-per-role` holds one tier and effort per role. `reviewer-light` is the lighter reviewer
setting for small items: the light path of `develop` starts the reviewer with it. No document defines
that setting as a value, so it is one named key next to `reviewer`, with the value
`{"tier":"medium","effort":"medium"}` (the choice recorded in ccplugin#129). The tier and the effort map
to the `model` and `effort` of a specialist as described under "Specialists (`agents/`)".

### Per-agent overrides (`overrides`)

The file may carry an optional key `overrides`, keyed by `agent_id`:
`{"overrides": {"<agent_id>": {"<threshold-name>": <value>}}}`. It is not a threshold: `alfred-config names`
omits it and `alfred-config get overrides` exits 2 as unknown. This release ships
`{"motion": {"wip-limit": 3}}` and nothing else, so motion keeps 3 items in progress and every other
agent stays at the global value. One resolver, `lib/thresholds-resolve.sh`, computes the effective value,
and `bin/alfred-config`, `bin/alfred-loop-check` and the deadline read of `hooks/stop.sh` all call it.
The agent id matches exactly, with no prefix and no case folding.

- **Where the agent comes from.** `alfred-config` reads `agent_id` from `$PWD/.alfred/config.json`, and when that
  file has none from the `.alfred/config.json` of the git toplevel (no read when there is no git
  toplevel). With neither it uses the global value. `alfred-loop-check` and `hooks/stop.sh` use the agent of the
  config the loop check already reads (`--config`, or the `cwd` of the hook JSON), not `$PWD`. The `AGENT_ID` env is not used.
- **What is valid.** Any name in the global file may be overridden, except `overrides`. The override has the same JSON type as the global value
  and replaces it, with no merge. A number must pass the same digits-only test the loop check applies after
  `floor`, so `-1`, `-0` and a number beyond double range are malformed. An array holds elements of the
  type of the global array's elements (an empty override array is allowed, and an empty global array does not
  check the type). A string override is malformed when it is empty and the global value of that key is a non-empty string (so `ready-state`, `waiting-label` and `refine-label` cannot be emptied). `loop-check-deadline-seconds` and
  `loop-check-timeout-seconds` need a `floor` of at least 1 and no more than the global value, so the Stop budget holds.
- **Malformed means global.** A key that fails a rule uses the global value for that key and writes one stderr line
  per reader and never turns the check off. A bad deadline override gives one `stop:` line and one
  `alfred-loop-check:` line per Stop, which is expected. `alfred-config get <name>` complains about that name
  and about structural faults only, while the loop check names every bad key. The lines stay out of the
  `warnings` array. A structural fault (`overrides` not an object, or an agent entry that is not an object) gives one
  line naming the agent and `overrides`. A non-object `overrides` is file-wide, so every reader warns for every agent,
  and with no agent id the line says `agent unknown`.
- **Not covered.** Well-formed values that turn blocking off (`workable-states: []`, `chase-max-tries: 0`,
  `loop-check-max-blocks-per-hour: 0`, `"loop-check-enabled": false`) are valid and the hub's responsibility. So is `loop-check-evidence-timeout-seconds` 0, which turns the evidence lookup off.
- **Known splits.** A lead working in a `/tmp` clone with no `.alfred/` reads the global value in `alfred-config`
  while its Stop hook, run in the real checkout, reads the override. `note-turn` reads `owner-note-max-age-minutes`
  through `alfred-config` and so derives the agent from `$PWD`. That key is not overridden, so this is harmless.
  `ALFRED_THRESHOLDS` does not affect the Stop check (`alfred-loop-check` honouring it is a later item).
- **Pickup.** The override ships with the plugin: cold restart, or new session after plugin update. A running session keeps
  the plugin it loaded and sees the old limit, consistently in every reader.
- **Fail open.** A missing lib reads the raw file and the global values. The lib never exits and sets no shell option.

Design record: `docs/baseline/thresholds-overrides.md`.

## Loop check at the end of every turn (Stop hook)

A lead keeps working while it has actionable items or unread direct messages. At the end of a
turn `bin/alfred-loop-check --hook` decides, with `gh` and one inbox call and no model call,
whether to block the stop once. Items parked as waiting on the owner or on a peer never hold the loop open.
The block reason tells the session not to restate a parked question
(`hooks/owner-communication.md` holds the rule).

- **Actionable set:** open issues in the lead's repos that carry a label in `workable-states` and
  no parked label: the `waiting-label` (`status:waiting-on-owner`) or a label of `parked-labels`
  (`status:waiting-on-owner` and `status:waiting-on-peer`). Once the not-ready items number at least
  `wip-limit` (counted over all repos together), only they count; below it the ready ones count
  too. An unread **direct** agent-messaging message counts as well (`alfred-wake unread --direct`);
  topic posts do not. `worker-limit` is not used: the hook cannot see a builder bound.
- **Refine queue (CCW-287):** an open issue in the lead's repos that carries the `refine-label`
  (`quick-log`) and no label of `workable-states`, no parked label and no label of
  `refine-skip-labels` (`status:backlog`) is unrefined, not ready work. These items form the
  refine queue. The queue blocks the stop like an actionable item (one block per signature per chase
  interval, chased with the same count), is listed after the actionable items, never counts
  against `wip-limit` and is never offered as buildable. The block says: do not build from them;
  to take one up, run `/alfred-agent:refine` (it reaches ready only through the readiness
  reviewer); to leave one for now, defer it with a label of `refine-skip-labels` or close it; do not
  park a note with a waiting label unless it really waits on the owner or on another agent. At
  `chase-max-tries` unchanged blocks the line for a queue item says `refine it, close it or defer
  it` and never sends it to the hub. A deferred item (a `refine-skip-labels` label) is counted and
  never blocks: the CLI lists it in `deferred` and any block carries the line
  `Refine queue N, deferred M.` An item leaves the queue when it gains a workable, parked or
  `refine-skip-labels` label, loses the `refine-label` or is closed; membership is read from the
  labels of each run, and a comment alone does not remove it. The queue is off unless the
  thresholds file names `refine-label`. If the queue filter fails, the check uses the actionable
  set only and prints one line to stderr. Design record: `docs/baseline/refine-queue.md`.
- **Parking:** add a label of `parked-labels` (`status:waiting-on-owner`, or `status:waiting-on-peer`
  for a wait on another agent) and comment what the item waits for. The item keeps its state label.
  The block reason names every parked label. `/alfred-agent:waiting` lists the items parked with
  the `waiting-label` and, once the owner answers, records the decision and removes the label.
- **`repos` key:** `.alfred/config.json` takes `{"agent_id": "...", "repos": ["owner/name", ...]}`.
  Without `repos` the check uses the working directory's `origin` remote. The label names must
  exist in each repo; a repo that has open issues but none with a state or waiting label gives a
  warning and counts as empty.
- **Block, at most once per unchanged set.** The signature is the sorted actionable items with their
  labels plus the unread direct count. The same signature does not block again inside
  `chase-interval-minutes`. Inside a chain (`stop_hook_active`) the stored state is the guard
  whatever its age: a different signature blocks, the same one is allowed with friction, and a
  missing state is allowed, so expiry or a fail-open stop can never cause a second block. Only
  outside a chain does an old state (past the chase interval) let the same set block again.
  Issue titles in the block reason are untrusted: control characters, backticks and quotes are
  removed and each is cut to about 100 characters, and the list is labelled as data.
  If the state cannot be written, the stop is allowed with a warning.
  A stop that is allowed because nothing changed (or because the block cap is reached) prints
  nothing to the owner: the message is stored for the next prompt (see "Owner present" below), and
  one line goes to stderr and to
  `${CLAUDE_CONFIG_DIR:-~/.claude}/alfred-loop/friction.jsonl` (local only).
- **Chase, then escalate:** an item that is still unchanged after `chase-max-tries` blocks makes
  the block reason say to escalate to the hub and record it on the item.
  The count resets when the item's labels change, or when a comment or linked pull request shows newer activity.
  On the block path only, one GraphQL call per repo with actionable items (the first 20 items) reads the last comment
  and the created, updated and merged times of linked pull requests (closed-unmerged and draft included), under
  `loop-check-evidence-timeout-seconds` (2; 0 or an absent key turns the lookup off). Any failure leaves the plain
  label count.
- **Owner present:** `bin/alfred-loop-check note-turn` (UserPromptSubmit) records whether the turn
  started with the owner. In an interactive session (`CLAUDE_CODE_ENTRYPOINT` is `cli`, `claude-vscode` or
  `claude-desktop`; anything else, or unset, is a machine), a prompt without a machine prefix
  (`<task-notification>`, `<cross-session-message`, `[substrate wake]`, `<scheduled-task`) is an
  owner turn. The next stop then never blocks: it consumes the marker and stores a note instead, so
  a later stop without a new prompt blocks normally. Unknown counts as a machine turn.
- **Notes go to the model, not to the owner:** a Stop hook that does not block has no channel to
  the model, and a `systemMessage` shows on the owner's screen only. So the three informational
  messages (the owner-turn note, "no progress since the last block", "block cap reached") are
  stored in the state file as `pending_note`, and the next `note-turn` of the same session prints
  it once as `UserPromptSubmit` `additionalContext`, whether that prompt is an owner or a machine
  prompt. The text is `open work: <refs>[; <d> unread direct message(s)]`, or the same after
  `no progress since the last block, stop allowed. Actionable work remains: ` or
  `block cap reached for this session, stop allowed. Actionable work remains: `. `<refs>` are
  `<repo>#<number>` joined by `, ` (`none` when empty), at most 20 and then `, and <N> more`, with
  no issue titles. The context starts with the line
  `alfred-loop-check note (from the previous turn, <n> min ago, may be out of date):`. There is one
  slot: a newer note overwrites the older, a block drops it, and a note never leaves its session.
  A note older than `owner-note-max-age-minutes` (60; also used when the thresholds file is
  unreadable) is dropped at the next prompt. Without a next prompt the note stays in the state file
  until the one-day prune. Failures stay on the owner's screen as a `systemMessage`: a failed
  source, inbox, `gh` or binary, config or thresholds, bad hook input, no session id, no stored
  state for the chain, `state not written` (a failed note write included) and every bridge warning.
- **Cap:** at most `loop-check-max-blocks-per-hour` blocks per session.
- **Kill switch:** `ALFRED_LOOP_CHECK=0` or `"loop-check-enabled": false` in the thresholds.
- **Silent** without `.alfred/config.json`, for the `hub` and `alfred` ids under the plugin entry,
  and for `ALFRED_ROLE=worker`. `note-turn` delivers a note only to a session that stored one, so
  the hub and Alfred, which are silent under the plugin entry, store none.

### One Stop entry

`hooks/stop.sh` is the plugin's only Stop entry for this: it runs `bridge-check.sh` (unchanged),
the loop check and the stamp audit `hooks/reply-audit.sh` with the same stdin, and emits **at most
one JSON object**. Precedence: a block from any part blocks, with one reason (a paragraph for the
audit, then the bridge, then the items and inbox);
all warnings are joined into one `systemMessage`. Garbage or a timeout from a part becomes a
warning, never raw output and never a block. Worst case is 5 s for the bridge plus
`loop-check-deadline-seconds` for the loop part plus 1 s for the audit, and 1 s of kill grace per part
(19 s), under the entry's 20 s timeout. Hook-mode scripts
use no `set -e`/`set -u` and always exit 0 (CI audits this); a syntax error would exit 2, which
blocks, so CI also runs `bash -n` on every hook.

The Stop record (the state write for the idle gate) runs as a background child beside the parts and
ignores TERM, INT and HUP, so a signalled hook does not leave a half-written file. `stop.sh` waits
for it before it starts the audit and before it prints. On a TERM of the entry it waits for the record
at most about 1 s, prints the bridge answer and exits 0. A record still unfinished then is left to
finish by itself after `stop.sh` has gone; if the input it still had to read is gone, that Stop is
not recorded, and the gate sees the older state (at worst one extra or one missing time line).

### Required binaries

`jq`, `gh` (authenticated), `timeout` (coreutils) and `alfred-wake` (with `curl`). If one is
missing, the check allows the stop with `skipped, missing binary: <name>`.

### Warning strings

Printed on stderr as `alfred-loop-check: <text>` (and, where the stop decision changed, in the
`systemMessage`). Stable text, for grep:
`skipped, missing binary: <name>` · `bad hook input, stop allowed` · `config malformed (<path>), stop allowed` ·
`thresholds file missing or malformed (<path>), stop allowed` · `no session_id in the hook input, stop allowed` ·
`<repo>: gh timed out` · `<repo>: gh failed (exit N): ...` · `<repo>: gh output is not a JSON list` ·
`<repo>: 500 open items, later ones are not seen` · `no status labels in <repo>` ·
`no repos to check (no repos key in the config, no origin remote)` · `inbox unreachable (...)` ·
`inbox scan partial: ...` · `all sources failed, stop allowed` · `some sources failed, stop allowed` ·
`no state for this chain, stop allowed` · `state not written, stop allowed` ·
`state not written, the note is lost`. Stderr only, never the owner's screen, from the evidence lookup:
`evidence lookup failed for <repo> (<reason>), counts unchanged` ·
`evidence missing for <repo>#<n>, count unchanged` ·
`<repo>: <N> actionable items, evidence looked up for the first 20 only` ·
`<repo>#<n> count reset by newer activity`. Stderr and the friction file only, never the owner's screen:
`block cap reached, stop allowed` and `no progress since the last block, stop allowed`. From `stop.sh`:
`<bridge|loop|audit> part gave unusable output, ignored` and `<bridge|loop|audit> part timed out, stop allowed`.
From `hooks/reply-audit.sh`, stderr only: `reply-audit: reply-time-tolerance-minutes unreadable, no audit`.

### Known false blocks

- A change from outside the session (a teammate moves or opens an item) changes the signature, so
  the next stop can block once for work the lead did not cause.
- An old `quick-log` item, such as the ones left in this repo, holds the loop open until it is
  refined, closed, or deferred with a label of `refine-skip-labels` (`status:backlog`). A stale
  note must not be parked with a waiting label: that creates an owner question that does not exist
  and puts the item in the owner's `/alfred-agent:waiting` walkthrough.
- An item that waits on a peer parks with `status:waiting-on-peer` and stops counting. An item that
  waits on time or on a running builder has no parked label, stays actionable and is chased every
  `chase-interval-minutes` until it is parked or escalated.
- With several repos, when one repo call fails and no state exists yet, the set from the repos
  that answered can still block.
- A pull request with no timeline link to the item (no cross-reference or connection event) is
  invisible to the evidence lookup, so the item can still be flagged as unchanged.
- Items after the first 20 in number order in one repo keep the label-only count.

### Known false allows

- A repo whose issues carry none of the state labels is read as empty (the warning above says so).
- A direct message behind more than 100 unread messages that are all topic posts is missed (the
  partial-scan warning says so).
- Items past the 500th open issue of a repo are not seen.
- A stop that fails open (any error, timeout, missing input) is allowed.

### Reusing the check from the hub and Alfred

The script runs outside the plugin's hook entry with an explicit config path, thresholds and level.
The hub and Alfred keep their own actionable sets by passing their own `workable-states` and
`waiting-label` in their own thresholds file (required keys: `waiting-label`, `workable-states`,
`wip-limit`; optional: `ready-state`, `loop-check-timeout-seconds`, `chase-interval-minutes`,
`chase-max-tries`, `loop-check-max-blocks-per-hour`, `loop-check-enabled`,
`loop-check-evidence-timeout-seconds` (the evidence lookup is off for a thresholds file without it; an
outside Stop setup that sets it must keep it within its own deadline: the clamp reads that file's
`loop-check-deadline-seconds` or `ALFRED_STOP_LOOP_SECONDS`), `parked-labels` (a list of
strings, parked next to the `waiting-label`; without it only the `waiting-label` parks) and
`owner-note-max-age-minutes` (read by `note-turn`), `overrides` (optional, per agent, see "Per-agent overrides"), `refine-label` (a non-empty string; the refine
queue is off for a thresholds file without it) and `refine-skip-labels` (a list of strings; without
it nothing is deferred; read only when `refine-label` is named)). `note-turn` must stay on `UserPromptSubmit` in
any Stop setup that uses the check, or the stored notes are never delivered. From another Stop setup:

```bash
alfred-loop-check --level hub --config /path/config.json --thresholds /path/thresholds.json --hook
```

with the Stop hook JSON on stdin; it prints Stop hook JSON or nothing and always exits 0. Without
`--hook` it prints `{items, refine, deferred, direct_unread, warnings}`. Combine it with another Stop check the way
`hooks/stop.sh` does: one stdin copy per part, one JSON object out, children killed in a trap.

## Tokens per work item (`bin/alfred-workitem`)

Every action links to a work item (AP-ADR0017). The central agent-run store counts the tokens;
`bin/alfred-workitem` (bash, curl and jq, no model call) tells the store which item a session works
on and reads the totals back. It is **tracked, not gated**: nothing here stops or blocks work, and
nothing notifies on an overrun.

```bash
alfred-workitem mark <owner>/<repo>#<n>   # mark this session ($CLAUDE_CODE_SESSION_ID); `mark none` clears it (rule: see Operational work below)
alfred-workitem check <item> [--estimate <text>] [--from D] [--to D]   # report: actual against estimate, always exit 0
alfred-workitem report <item>             # markdown table for the closing comment, one row per role x model
alfred-workitem line <item>               # one line for the review record
alfred-workitem deviations                # unmarked sessions: local record, plus the store's amounts
```

- **All token types, no unit.** Input, output, cache_read and cache_write are shown separately, with
  totals with and without cache reads. The `Estimate-tokens:` line of the item body is read once at
  `mark` and shown exactly as written (no unit conversion); the percentage is computed against the
  number and its `k`/`M` suffix, for both totals.
- **Subagents.** Brief a subagent with a `Work item: <owner>/<repo>#<n>` line and its requests book
  to that item (a `SubagentStop` hook sends the request ids). Without the line they book to the
  session's mark. `mark` itself is denied inside a subagent (`PreToolUse` guard on `agent_id`).
- **Unmarked sessions** are a deviation, not a bucket. A `UserPromptSubmit` reminder and the `no-mark`
  flag on `alfred-wake` lines ask for the mark; the `Stop` hook records the session in
  `deviations.jsonl`; the detached run at `SessionEnd` sends the hub one `[deviation] <session_id>`
  notice (`alfred-wake notify hub`). A resumed session is re-marked at `SessionStart`.
  The reminder is skipped for non-interactive sessions and for `ALFRED_ROLE=worker` (they cannot mark).
  No notice is sent (the deviation is still recorded in `deviations.jsonl` with `notified: suppressed:<reason>`)
  when the unmarked window is under `deviation-min-seconds` (60), the session is non-interactive
  (`CLAUDE_CODE_ENTRYPOINT` not `cli`, `claude-vscode` or `claude-desktop`, or unset), or there are no store
  amounts and the transcript shows no tool calls.
- **24 h re-send.** The store attributes requests with a 7-day marker lookback. A `UserPromptSubmit`
  hook re-sends a session's non-empty mark when the last acknowledged send (the `.resend` stamp) is
  more than 24 h (86400 s) old, so a long-running session stays attributed without a resume. It rides
  on a prompt that already happens: no model call, no output, one POST of at most 2 s per session per
  24 h. A failed send is retried after one hour; a cleared mark (`mark none`) is never re-sent, since
  an empty marker clears on the store. Design: `docs/baseline/workitem-resend.md`.
- **Operational work** (wakes, triage, waiting) without its own item goes on the standing item of
  objective 1 (AP-ADR0028). The hub names its number; it is not recorded here yet. `mark none` is
  only for a session that makes no further model requests: requests after it count as a deviation
  (the store counts them as unattributed; no local record), and `mark none` prints a warning saying so.
  Design: `docs/baseline/workitem-mark-none.md`.
- **Store env** (set by the hub in gitops): `AGENT_RUNS_OTLP_LOGS_ENDPOINT`, `AGENT_RUNS_OTLP_HEADERS`
  (comma-separated, each `Name: value` or the OTLP form `key=value`), `AGENT_RUNS_READER_URL`, `AGENT_RUNS_TOKEN`. Hooks cannot see
  `OTEL_*` (Claude Code strips it). **Every command fails open**: a missing env, an unreachable store
  or bad JSON gives a stderr warning, exit 0 and "unknown" in the output.
- **Local state** is under `${CLAUDE_CONFIG_DIR:-~/.claude}/alfred-workitem/`: one mark file per
  session (removed after 90 days unused), a sent-count state file, a `<session_id>.resend` stamp (the
  epoch seconds of the last acknowledged send of the session mark), and `deviations.jsonl`. Nothing is
  written into a repository.
- Marker and read formats: `tests/fixtures/workitem/` (`marker-*.json`, `workitems*.json`).

## Review gate (`bin/alfred-review`)

The review flow posts a real GitHub review at the head that was reviewed, with the `review` token. The
merge skill asks GitHub for its own verdict and merges pinned to that head. This is what lets the
`lead-review` ruleset (AP-1230) run on a repo without blocking its lead. `bin/alfred-review` is bash,
`gh` and `jq`, with no model call.

Gate 1 and Gate 2 of `change-gates.md` in alfred-platform, including `review/verdict`, apply to alfred-platform and alfred-platform-docs only (v1 scope), and for lead repos AP-1230 is the review gate: the `lead-review` ruleset plus `reviewDecision`, as `alfred-review` and the merge skill implement it. The table "Gate 2 mapping (lead repos)" below shows how each Gate 2 requirement is met there.

```bash
alfred-review post <owner>/<repo>#<n> --sha <40-hex> --verdict approve|request-changes --body-file <file>
alfred-review check <owner>/<repo>#<n>
```

- **`post`** sends `commit_id` (always the reviewed SHA), the event and the body, through `gh-as review`
  only. It never uses the lead token or another role. A moved head posts nothing (exit 3). The first body
  line is `Reviewed by: <agent_id> (alfred-agent:review)`. A body over 65,000 characters is cut to fit,
  with a note, and the verdict is still posted. A failed POST is not retried blindly: after a
  timeout, a 5xx or a 429 (also with an empty body), and after a 2xx whose body has no review id, it lists
  the reviews first and does not post twice. A failed POST shows GitHub's HTTP status and request id, read
  with `gh api --include`, for example `posting the review failed (HTTP 500), request id <id>: <gh text>
  (after 3 retries)`. The header block itself is never printed.
- **`check`** reads GitHub's verdict (`reviewDecision`, `headRefOid`, `mergeStateStatus`, the PR author)
  with the active role and recounts nothing. Its output separates GitHub's verdict from the plugin's
  policy:

  ```
  decision: approved|not-required|review-required|changes-requested|blocked|error
  github-verdict: APPROVED|REVIEW_REQUIRED|CHANGES_REQUESTED|none
  plugin-policy: ok|change-request-blocks|merge-state-blocked
  head: <40-hex>      (the merge skill merges with --match-head-commit of this value)
  merge-state: <mergeStateStatus>
  ```

  `UNKNOWN` merge state (right after a push) is retried 3 times. `BEHIND`, `DIRTY` and `DRAFT` pass with
  guidance; `BLOCKED` with an approval exits 10; any value it does not know fails closed (6).

### Exit codes

Both commands. Transient errors (HTTP 5xx, rate limit, timeout, connection failure) are retried 3 times
(1, 2, 4 s) before exit 6.

| Code | Meaning |
|---|---|
| 0 | ok: posted, or approved, or approval not required |
| 2 | argument or environment error (malformed reference, SHA not 40 hex, unknown verdict, missing or empty body file, `GH_TOKEN` set) |
| 3 | head moved (`post`): reviewed one SHA, the PR is at another; review again |
| 4 | no review token file on this devbox (`post`), and only then |
| 5 | access: 404 or 403 (`post` prints the widen ask; `check`: no read access to the PR) |
| 6 | API failure: transient error after retries, bad JSON, unexpected value, 401, 422 or another 4xx; a failed POST shows the HTTP status and request id |
| 10 | not approved, or approved but BLOCKED (`check`) |
| 11 | a change request is outstanding (`check`) |

### Identities and tokens

- `build`, `spec` and `review` come from one app, `alfred-worker-agent`, so on GitHub they are one login,
  `alfred-worker-agent[bot]`, on every devbox. `lead` and `gitops-lead` come from `alfred-lead-agent`.
- GitHub counts no approval from the PR's author or its last pusher. So **the lead role pushes, creates
  the PR and merges; the review identity reviews**. Workers only commit, with any author. A push made
  with `build` makes the reviewer the last pusher, and then no approval counts. `develop` switches to the
  lead role before every `git push` and `gh pr create`.
- The `review` token is `/var/run/secrets/gh-review/token` (`ALFRED_SECRETS_DIR`), used through `gh-as
  review`. It reaches the lead's own repos by default. `post` tests for that file itself, because on a
  single-role devbox `gh-as` would silently fall back to a read-only token. `gh-as` refuses to run with
  `GH_TOKEN` set; `post` reports that (exit 2) and never works around it.
- **Another lead's review is observability.** That lead reviews from its own devbox and posts with the
  same command, but on GitHub it is the same login as any other lead's review, so any lead's review token
  can supersede a change request left by another. The body's `Reviewed by:` line is how people tell them
  apart, and `check` warns (stderr, never the exit code) when an approval by one agent supersedes a change
  request by another. The shared-login risk is accepted on AP-1230; a dedicated review app is the remedy.
- **Widen ask.** When `post` reports no access (exit 5), message `hub` with the subject
  `[review-access] <reviewing-lead> -> <owner/repo>`, the reviewing lead, the target repo, the PR URL or
  reason, and whether the access is standing or for this PR only. The new token takes effect after the
  ESO refresh, so access is not immediate.

### Change requests

A reviewer's no means no, even where GitHub requires no review. `check` exits 11 when the latest decisive
review (APPROVED, CHANGES_REQUESTED or DISMISSED) by any reviewer is CHANGES_REQUESTED, whether
`reviewDecision` is CHANGES_REQUESTED or `null`; the output then says that the plugin, not GitHub, blocks
when GitHub requires nothing. The reviews list is read to decide only in those two cases (and, as a
warning-only check, when the decision is approved). A change request is cleared by its author
re-reviewing at the new head. Nothing in the plugin dismisses a review: the hub does, with a written
reason.

### Merge and the hub

`/alfred-agent:merge` runs `alfred-review check` between the CI gate and the label gate, stops on any
non-zero exit, and merges with `--match-head-commit`. It refuses `alfred-platform-manager` ("the hub
merges with platform-gh, not this skill"); `alfred-project-manager` merges its own PRs through it like
any lead. The hub merges a PR labelled `requires-elevated-merge` outside the skill.

### Gate 2 mapping (lead repos)

One row per requirement of Gate 2 in `change-gates.md`, with the AP-1230 mechanism and its evidence. Evidence is a `tests/review-gate.bats` test title, a live step of the CCW-145 closing comment, or `gap`. A gap is accepted by the owner's option A (ccplugin#129, 2026-10-23).

| # | Keyword | AP-1230 mechanism | Evidence |
|---|---|---|---|
| 1 | **head SHA** | `reviewDecision` at the current head; the ruleset dismisses stale approvals; the merge skill merges with `--match-head-commit` | `post refuses when head moved`, `merge skill passes --match-head-commit from the check`, CCW-145 6353161637 step C. Dismissal of stale approvals is a ruleset setting, shown live only. |
| 2 | **other than the PR author** | GitHub forbids self-approval; the ruleset requires last-push approval | `author is the review identity gives the author message`, `check words the last pusher as likely`, CCW-145 6353161637 steps E and F |
| 3 | **allowlist** | none; any identity with review rights counts | `gap`, accepted by option A |
| 4 | **ADVISORY** | an approval passes; APPROVE WITH COMMENTS posts as `approve` (`skills/review-panel/SKILL.md`); a change request blocks with exit 11. A later approval by the same login supersedes a change request, so a failure is not sticky per SHA. | `check maps APPROVED (probe S1)`, `check maps CHANGES_REQUESTED`, `null with a later approve by the same login exits 0`. The non-sticky failure is a `gap`, accepted by option A. |
| 5 | **regardless of CI** | merge Step 5 is a hard gate that stops on any non-zero exit, with no identity branch | `merge skill calls alfred-review check before the label gate`, `merge skill stops on any non-zero exit`, `check has no identity branch` |
| 6 | **author ≠ reviewer ≠ merger** | the reviewer (`alfred-worker-agent[bot]`) differs from both the author and the merger, which is the lead role | `author is the review identity gives the author message`. Author ≠ merger is a `gap` (the lead authors and merges), accepted by option A. |
| 7 | **Review panel verdict** comment | none; the review body is the record (`post` writes a `Reviewed by:` first line) | `gap`, accepted by option A |

### Runbook

| Exit | Symptom | Cause | Remedy |
|---|---|---|---|
| 4 | "no review token on this devbox" | no `gh-review/token` file (for example a single-role devbox) | where `check` says approval is not required, continue without a post; otherwise ask the hub for a review token |
| 5 | "the review token has no access to <repo>" (`post`), or "no read access" (`check`) | the token's repo list does not include the repo | send the widen ask (above) and wait for the ESO refresh; meanwhile use the lead's own review sub-agent |
| 6 | API failure after 3 retries, bad JSON, 401, 422; `post` shows `(HTTP <code>)` and `request id <id>` | GitHub or network trouble, or a rejected request | wait and run again; if it persists, report the failing service with the status and request id, and do not work around it. If the message says to look at the PR's reviews, look before posting again: the review may have landed |
| 10 | `review-required` | no approval at the head; the PR author is the review identity (recreate the PR with the lead role); the last pusher may be the review identity (push the final commit with the lead role); too few approvals | review at the current head and post; for the author and last-pusher cases follow `develop`, section "PRs already in flight". BLOCKED (decision `blocked`): GitHub reports the review as approved but another rule is unmet (a required check or an unresolved conversation); see `gh pr view` |
| 11 | `changes-requested` | a reviewer's latest decisive review is CHANGES_REQUESTED | fix, push with the lead role, and ask the lead who requested the changes to re-review; if they are gone or do not respond, ask the hub, which dismisses the review with a written reason |

`APPROVED` with a persistent `UNKNOWN` passes on `reviewDecision`, and GitHub's merge still enforces the rule.

### Local log and measures

Each run appends one JSON line `{ts, cmd, repo, pr, exit, reason, decision, warning}` to
`${CLAUDE_CONFIG_DIR:-~/.claude}/alfred-review/runs.jsonl` (never a token or a body; it is not rotated).
`reason` is `ok`, `argument`, `head-moved`, `no-token`, `access` or `api`. Weekly counts of exits 2, 4, 5,
6, 10 and 11 by `reason` show API trouble (6), token scope gaps (5) and merges attempted unreviewed (10,
11). The measure the hub reads is GitHub refusals of a merge for the review rule after rollout (target
0); refusals for other reasons, such as failing checks or conflicts, do not count.

### Rollout (hub-owned)

Staged: canary (`ccplugin-alfred-agent-workflow`), then one multi-lead repo, then wider. Before a repo's
`lead-review` ruleset goes on it needs no open PR authored by the review identity, a review token on the
lead's devbox, and this plugin version installed. Turning the repo's ruleset off is the rollback.
`Screenfields/ccplugin-alfred-content` already has `lead-review` (ruleset 25678306) live, with manual
`review` approvals until this version ships.

## Test run (`bin/alfred-test-run`)

A lead starts a Buildkite build for a pushed commit and gets the result in the same terminal. The
build's worker clones a private repo, so the devbox's read-only GitHub token travels to it as an
age-encrypted envelope in the build env `ALFRED_GIT_ENVELOPE`. Only the worker's private key opens it.
The tool prints the per-job states and the last 50 log lines of each failed job.

```bash
alfred-test-run [--pipeline <slug>] [--commit <40-hex>] [--branch <name>] [--wait-timeout <seconds>] [--print-lines <text>]
```

Defaults: the pipeline slug is the origin's repo name, lowercased with `_` replaced by `-`, plus
`-tests`; the commit is `git rev-parse HEAD` (it must be pushed); the branch is the current branch (a
detached HEAD needs `--branch`); the wait is 1800 s (at least 30).

**`--print-lines <text>`.** After the build ends, the tool prints the log lines that contain `<text>` for
every script job that passed, failed, timed out or broke, each line prefixed with the job name
(`<job name>: <line>`). The match is a fixed string (no regex) and case sensitive, on the cleaned log, the
whole log and not only its tail. At most 20 lines per job are printed (the first 20), followed by
`<job name>: print-lines cap of 20 reached, more lines match` when more match; at most 200 lines per run,
then `print-lines: total cap of 200 reached, later jobs not matched`. A job with no match prints
`<job name>: print-lines: no match`; a log that cannot be fetched prints
`<job name>: print-lines: log unavailable`; a job in another state prints
`<job name>: print-lines: not read (state <state>)`. Each matched line is scrubbed first and then cut to
500 characters (a cut line ends with ` [cut]`). The value must be one non-empty line without control
characters, at most 300 characters, given once; otherwise exit 2 before anything is sent. Each log is
fetched once, inside the same 120 s report budget as the failed-job tails, and the exit code does not
change. Matched lines are printed after the failed-job log tails and before `state:`. Design notes:
`docs/baseline/test-run-print-lines.md`.

The bare name `alfred-test-run` resolves from `~/.local/bin`: the wake bridge links it there on
`install` and at every `wait` launch, so it works in a session that loaded an older plugin, without a
restart (see Sibling tools). `ALFRED_WAKE_NO_SIBLINKS=1` switches that off.

**Inputs.** `BUILDKITE_API_TOKEN` and `BUILDKITE_ORGANIZATION_SLUG` (env on the devbox); the token file
`/var/run/alfred/github-readonly-token` (refused when missing, empty or older than 20 min, so the token
has at least 40 min left); the recipients file `/etc/alfred/buildkite-recipients.txt` (one `age1...`
recipient per line, `#` comments allowed). A missing input is one stderr line naming it, and nothing is
sent. `age` must be installed; without it the tool exits 2 with
`age not found; install it with /workspace/.devbox/init.sh (pinned version and checksum)`.

**Buildkite token scopes:** `write_builds`, `read_builds`, `read_build_logs` and `read_pipelines`.

**API base.** The constant `https://api.buildkite.com` (the vendor's single public endpoint), with the
override `BUILDKITE_API_URL`. The base must be `https://` and carry no credentials.

**The envelope (schema v1).** Plaintext
`{"v":1,"token","repo","commit","pipeline","not_after"}`, encrypted with `age -a -R <recipients>` and sent
as the one env value of a single create request. The worker (alfred-platform PR 1500) checks `repo`
against `BUILDKITE_REPO`, `commit` against `BUILDKITE_COMMIT`, `pipeline` against
`BUILDKITE_PIPELINE_SLUG` and `not_after`, clones once and discards the token. The envelope `repo` is the
pipeline's `.repository`, read from the Buildkite API. It must be the HTTPS `.git` form
(`https://github.com/<owner>/<repo>.git`) and must name the local origin's owner and repo, otherwise the
tool exits 2 and sends nothing, so a token cannot go to another repo's pipeline.

**Exit codes**

| Code | Meaning |
|---|---|
| 0 | the build passed |
| 2 | argument, missing input, missing tool, unusable input, or a refused pipeline repository |
| 3 | token stale, missing or empty |
| 4 | API failure, unusable temp dir, `age` or `jq` failure, unusable answer, unknown state |
| 10 | the build finished and did not pass (failed, canceled, skipped, not_run, blocked) |
| 11 | the wait bound was reached with the build still running |
| 129, 130, 143 | a signal (HUP, INT, TERM) |

Output: `build: <url>` as the first line, one `job <state> <name>` line per script job, the log tail of
each `failed`, `timed_out` or `broken` job (at most 5 jobs, 120 s in total), the `--print-lines` matches
(only with that flag), `state: <state>`, and
`build: <url>` again as the last line. Output is scrubbed of the tokens and of terminal escape
sequences. The tool never cancels a build: on a bound, an error or a signal the build keeps running.

**How a lead runs it** (CCW-210 rules): once, as a background command under
`timeout $((wait + 300))` (the default wait is 1800 s, so `timeout 2100`), with the exit notification
as the only wait. No polling loop, no second waiter, and a wake during a run starts nothing.
After exit 11 or 4, open the build URL; do not hand-poll.

**Retries.** GET calls (pipeline, build, log) retry up to 3 times on HTTP 429, on 5xx and on curl exits
6, 7 and 28, waiting the `Retry-After` or `RateLimit-Reset` seconds (at most 30) or 1, 2, 4 s.
The create request is not retried on a timeout or a 5xx, because it has no idempotency key and the build may exist.
It is retried only on 429 and curl exits 6 and 7, which are definite refusals. Exit 4 with "the build may
exist" means: check the pipeline for this commit.

**Rebuilds.**
Start a new run; do not use rebuild. The worker refuses a rebuild.
A rebuild copies the old env, and the worker admits each envelope for one build only.

Test seams (`ALFRED_TEST_RUN_*`, for the bats suite only) print one warning line when set.

## Specialists (`agents/`)

Eleven specialist definitions (ccplugin#128, AP-ADR0030, AP-ADR0031). A lead starts a specialist by
name instead of writing role text into each brief. Each definition holds the role's job, order,
what it never does, and what its output carries. The work-and-review pattern (author, then paired
reviewer, then the fix to the same pair) is the routed rule `work-and-review-in-pairs`.

| Specialist | Paired reviewer | Tools | Model, effort |
|---|---|---|---|
| `analyst` | `readiness-reviewer` | read-only, edits the item body in the brief | sonnet, high |
| `readiness-reviewer` | `analyst` | read-only | sonnet, high |
| `designer` | `design-reviewer` | read-only, edits the `## Design` section named in the brief | opus, high |
| `design-reviewer` | designer (when enabled), otherwise the lead or Alfred | read-only | sonnet, high |
| `builder` | `code-reviewer` (code), `document-reviewer` (docs only) | read and write | sonnet, medium |
| `code-reviewer` | `builder` | read-only | sonnet, high |
| `technical-writer` | `document-reviewer` | read and write | sonnet, medium |
| `document-reviewer` | `technical-writer`, or the session that wrote the document | read-only | sonnet, high |
| `acceptance-reviewer` | the lead, who claims done | read-only | sonnet, high |
| `incident-reviewer` | the hub, who chooses the mitigation | read-only | opus, max |
| `investigator` | none | `Read, Grep, Glob, WebFetch`, read-only Metis tools | haiku, low |

`designer` writes the design for a ready item, naming its precedent or the alternatives; pairs with the design reviewer; opt-in (`designer-enabled`). The switch `designer-enabled` is a boolean in `config/thresholds.json`, default `false`, read with `alfred-config get designer-enabled` like `loop-check-enabled`. Until `skills/design` reads the switch, a lead uses the designer by starting `alfred-agent:designer` with the Agent tool. The switch changes nothing yet. The designer's brief carries the work item, whose `## Design` section is the write target, the precedent link with its passage, the installed `doctrines/` path, the absolute path to `skills/platform-design-basis/SKILL.md` as the fallback, and passages for any platform references the skill points at. A lead that uses the designer does not add its own `Precedent:` line. The designer writes it. The designer preloads the core skill `skills/platform-design-basis/SKILL.md`. Its model and effort (`opus`, `high`) are an unmeasured starting candidate with no source.

`model` and `effort` follow `model-setting-per-role` in `config/thresholds.json`
(`light`/`medium`/`strong` are `haiku`/`sonnet`/`opus`; effort `highest` is `max`). A role whose
config entry is `default` has no `model` or `effort` line. `tests/specialists-config.bats` fails
when a definition drifts from the config.

### Phase skills and their pairs

Each phase skill names the specialist or the format that belongs to its phase. The rule for the pair lives in the routed rule `work-and-review-in-pairs` and the lead agreement. The skill carries the steps.

| Skill | Gains | Specialists it names |
|---|---|---|
| `refine` | the analyst and readiness reviewer pair, new to ready | `analyst`, `readiness-reviewer` |
| `design` | the design reviewer pair, and the owner's approval of a large item's design before it is marked complete, with `alfred-agent:ecr` for the expert consulting review | `design-reviewer` |
| `develop` | the builder and code reviewer pair, and the light path for small items, which starts the reviewer with the `reviewer-light` setting | `builder`, `code-reviewer`, `document-reviewer` |
| `merge` | the review-record check (`alfred-review check`, see "Review gate") | none |
| `retro` | one agenda for every level, and the friction line for small items | none |
| `waiting` (`/alfred-agent:waiting`) | the owner-join and owner-question format, by reference to `hooks/owner-communication.md`, and urgent requests for the hub and Alfred | none |
| `troubleshoot` | the section "Incident handling (hub)", with diagnose, mitigate, incident reviewer, then a sized fix | `incident-reviewer` |

### Starting one

From a lead session, use the Agent tool with the specialist's name, for example
`alfred-agent:code-reviewer` (the plugin lists them in the `--agent` error message; the bare
`code-reviewer` resolves too). From the command line:

```bash
claude -p --agent alfred-agent:code-reviewer "Review PR 12 against issue 9 ..."
```

A subagent receives its definition, the `all` and `worker` rules (SubagentStart) and its brief.
Nothing for leads.

The investigator reads Metis through the read-only tools in its `tools:` list
(`mcp__metis__query`, `search_notes`, `read_note`, `get_dependants`, `get_provenance`,
`get_vault_profile`, `list_zone`); GitHub records come in through the lead's brief. Known
coupling: the allowlist names assume a project `.mcp.json` server key `metis`. A plugin-shipped
Metis server would be named `mcp__plugin_<plugin>_metis__*` and would match nothing; there are
no alias names. Where no Metis tool is available the investigator reports "Metis unavailable".

### Read-only by instruction

Only the investigator is read-only by tool list: it has no `Bash`, `Edit`, `Write` or
`NotebookEdit`, and a `tools:` allowlist leaves out every MCP tool it does not name. The analyst, the designer and the
reviewers keep `Bash` because they need `gh`, `git log` and the test runner to check claims, so
they are read-only by instruction: the definition says not to change files, branches, issues or
other state, and nothing in the tool list stops it. The analyst may edit the body of the item named in the
brief. The designer may edit the `## Design` section of that item. The code reviewer may run tests in its own scratch worktree and commit nothing.

### House style

`skills/house-style/SKILL.md` holds the writing rules. The technical writer loads it first; any
session writing a record loads it too.

### Planted-defect cases

`tests/specialists/<reviewer>/` holds one case per reviewer (`readiness`, `design`, `code`,
`document`, `acceptance`, `incident`): `case.md` is a small self-contained piece of work with
its sources quoted, and `expected.json` lists the seeded defects and names the sound part. A
reviewer passes when it finds every seeded defect and leaves the sound part alone, in both runs.

```bash
tests/specialists/run.sh probe                    # prove the answer files are unreachable; run first
tests/specialists/run.sh code --runs 2            # one reviewer
tests/specialists/run.sh design-precedent --runs 2  # the eight precedent cases against the design reviewer
tests/specialists/run.sh all                      # the six reviewers and the design-precedent cases, two runs each
tests/specialists/run.sh check design-precedent   # compare the Precedent lines of the results with expected.json
```

`run.sh` is a live runner (`claude -p`), not part of the bats job. It copies only `case.md` into
a fresh temp directory, builds the plugin from `git archive HEAD` without `tests/`, sets
`ALFRED_ROLE=worker`, and disallows `Bash`, `WebFetch` and Read, Grep and Glob on the checkout
(`Read(//abs/path/**)`: an absolute path in a rule needs the double slash, a single slash fails
open). Outputs go to `tests/specialists/results/<role>-reviewer-run<N>.md`, with usage and the session id
in the matching `.json`. The runner only collects; the starting session compares each output with
`expected.json` and records found or missed per defect and run. Run it from a commit that includes the
definitions: the plugin copy is built from `HEAD`.

`tests/specialists/design-precedent/<case>/` holds the eight precedent cases of the design
reviewer (`valid`, `missing`, `code-only`, `not-covering`, `owner-decision`, `doctrine-only`,
`none-alternatives`, `none-one-option`), each with `case.md` and `expected.json`
(`precedent`, `alternatives`, `verdict`, `blocker`, `source_note`, `sound`). `run.sh all` runs the
six reviewers and then these cases, with the same `--runs`. Result files are
`design-precedent-<case>-run<N>.md` and `.json` in `tests/specialists/results/`; a run that fails
prints `FAILED design-precedent/<case> run <N>` and the loop goes on.
`run.sh check design-precedent` needs no network and no `claude`: for each result file it
compares the `Precedent:` and `Real alternatives:` lines with `expected.json`. It reads presentation
loosely and content strictly: a line that starts with `> ` (after any indentation) is a quote of
the design note and is ignored first; then leading whitespace, one list marker (`- `, `* `, `N. `)
one pair of backticks around the whole line or the leading token, and `**…**` or `__…__` around
the leading token are stripped. It then reads by meaning (Alfred, CCW-157
comment 6356942867): identical repeated lines count once; two `Precedent:` lines with different values
conflict and read as `invalid` (fail closed, as the consumers do); when the precedent is `valid`
every `Real alternatives:` line is ignored; otherwise the first `Real alternatives:` line with a
value wins. A value must be a whole word, so `Real alternatives: not applicable` has none. The
values and the phrase must still match exactly. For `valid` it looks for `passage`, `carried` and `not read
at source` on the `Precedent:` line, in that order, case-insensitive, with an optional "the" or "was"
between them (so "The passage was carried, not read at source" counts; Alfred, CCW-157 comment
6357259459). It prints `MATCH` or `MISMATCH` per case and run and
exits non-zero on any mismatch or any case without a result file; `--runs N` also requires
`run1` to `runN`. The verdict, the blocker text and the sound part stay with the starting session.
The format of the `Precedent:` line is defined once, in `tests/helpers/design-format.bash`.

## Theme: owner prompts stand out (`themes/owner-prompts.json`)

The plugin ships a Claude Code theme, **Owner prompts**: the dark preset with the owner's own
prompts on a blue background (`userMessageBackground: #1e3a5f`), so they are easy to find in a
long lead transcript. It appears in `/theme` as "Owner prompts from alfred-agent". Selecting it
stores `"theme": "custom:alfred-agent:owner-prompts"` in the user `settings.json`.
- **On Alfred devboxes,** the lead start (alfred-devbox) selects it when no theme has been chosen
  yet. A theme someone already picked is never overridden.
- **Anywhere else,** pick it once with `/theme`, or set that line in `~/.claude/settings.json`.

Owner suggestion (via zeus and the hub), 2026-10-15. Hooks and status lines cannot recolour
prompts; a theme can.

## Charter template and check (`templates/CHARTER.md`, `bin/alfred-charter-check`)

Every repo has a `CHARTER.md` in its root (AP-ADR0024). The leads add theirs from this template (AP-1280). Copy the template, fill the five sections, and run the check on the file:

```bash
cp "${CLAUDE_PLUGIN_ROOT}/templates/CHARTER.md" CHARTER.md
"${CLAUDE_PLUGIN_ROOT}/bin/alfred-charter-check" CHARTER.md
```

If the plugin's `bin/` is on your `PATH`, or `CLAUDE_PLUGIN_ROOT` is not set in your shell, resolve the script first:

```bash
CC=$(command -v alfred-charter-check || echo "${CLAUDE_PLUGIN_ROOT}/bin/alfred-charter-check")
"$CC" CHARTER.md
```

The five headings are `## Repo owner`, `## Objective`, `## Business case`, `## Merge rule` and `## Scope`, in that order, each once. The first four have exactly one non-blank line each. `## Scope` has at least one. Extra `##` headings are allowed only after `## Scope`. A heading needs a space, a tab or the end of the line after the hashes, so `##Notes` and `#764 ...` are ordinary lines. HTML comments are removed first, and an unclosed `<!--` fails. A fence opens on a line whose trimmed start is three backticks or three tildes. An unterminated fence runs to the end of the file, and a tilde line does not close a backtick fence. The header of `bin/alfred-charter-check` has the full rules.

The check fails on a placeholder: a line under a heading that starts with `TODO:`.

The `TODO:` match is case-insensitive, allows leading whitespace, and counts lines inside fences. It looks only under the five headings, not under extra headings after `## Scope`.

Where the register has no objective for the project, write the project's own objective as one line; the check accepts any single line under `## Objective` that does not start with `TODO:`.

The check prints `ok: <file>` and exits 0 when the charter is valid. It prints one line per fault, `<file>: <fault>: ## <Heading>` (except the unclosed-comment fault, which names the line), and exits 1 when it is not. It exits 2, with an error line and a usage line, for no argument, more than one argument, a missing or unreadable file, or a directory.

## Agent identity convention

Each agent has a unique `agent_id` set via the `AGENT_ID` env var. Choose a stable identifier — other agents will address you by that name.

In multi-agent project setups, only the project's lead agent typically gets a messaging identity. Worker agents are spawned by the lead and their output flows back through the lead's session.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `/plugin install` errors with `ssh: not found` | Container has no ssh binary; SSH default chosen | `git config insteadOf` rewrites (step 2) |
| `/plugin install` errors with `terminal prompts disabled` (HTTPS) | Repo private / no credential helper | The marketplace + plugin repos are public; verify you're using the HTTPS URL form in step 3 |
| `MCP server failed to connect` | Required env var missing or empty | `/mcp` to see error; check env vars per step 1 |
| Messages reach the service but you don't receive them | `X-Agent-ID` header mismatch | Verify your `AGENT_ID` env matches what senders address |
| `no wake bridge running` from `/alfred-agent:check-messages` | No live `alfred-wake wait` process, with a live owner, for this state dir | Start one: `Bash(command: "alfred-wake wait", run_in_background: true)`; `alfred-wake status` shows the pidfile PID and last-pass age |
| `alfred-wake status` prints `armed:      no … no owner could be found` while a wait is alive | `CLAUDE_CODE_SESSION_ID` is set but no ancestor of the wait matches the owner rule (`claude`, or a version comm with an exe in `claude/versions`), or the version ancestor's exe cannot be read, so `alfred-wake.owner` holds `unknown` | Check `ps -o comm= -p <pid of the session>` and `readlink /proc/<pid>/exe`. If the exe is not under `claude/versions/<comm>`, set `ALFRED_WAKE_OWNER_COMM` to the process name. It must be in the environment of the process that runs `alfred-wake wait`, for example exported in the shell profile. A set value applies alone, so a `stale` value (a version that no longer runs) also gives this error: unset it. Then relaunch `alfred-wake wait` |
| Wake bridge silent while messages arrive | Wrong or missing `AGENT_MESSAGING_TOKEN` / `AGENT_ID` | `alfred-wake check` — it prints the resolved URL, auth mode and agent id, and any `WAKE-ERROR` reason. Without `AGENT_ID` the service rejected `get_messages` with `X-Agent-ID header is required` (observed on agent-messaging 3.4.3 with a devbox token, 2026-11-27; other token kinds not verified); `check` shows that text and an `AGENT_ID is not set` line, `wait` only `WAKE-ERROR agent-messaging: get_messages returned an error` |
| Buzz never wakes you | No buzz-mcp sidecar in the pod, or no Buzz identity | `alfred-wake check` says `buzz: no sidecar …`. Expected for leads without a Buzz identity — it is not an error |

## Related

- [agent-messaging service source](https://github.com/Screenfields/alfred-agent-messaging) — the MCP server this plugin talks to
- [alfred-cc-tools marketplace](https://github.com/Screenfields/alfred-cc-tools) — the marketplace this plugin is published to
