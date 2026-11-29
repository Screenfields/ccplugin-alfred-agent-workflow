# CLAUDE.md

This file provides guidance to Claude Code when working with this repository.

## Repository Purpose

This is a Claude Code plugin providing agent workflow utilities for the Alfred platform. It enables inter-agent communication through the agent-messaging MCP service.

## Repository Structure

```
ccplugin-alfred-agent-workflow/
├── .claude-plugin/
│   └── plugin.json          # Plugin metadata (name: alfred-agent)
├── commands/
│   ├── check-messages.md    # /alfred-agent:check-messages
│   ├── show-inbox.md        # /alfred-agent:show-inbox
│   └── show-threads.md      # /alfred-agent:show-threads
├── bin/
│   ├── alfred-wake          # Deterministic inbox wake bridge (one-shot background wait)
│   ├── alfred-workitem      # Work-item marks + token report from the agent-run store (tracked, not gated; fails open)
│   ├── alfred-config        # `get <name>`: read one threshold from config/thresholds.json
│   └── alfred-loop-check    # Stop-hook loop check (actionable items, the refine queue + unread direct messages); fails open, always exit 0
├── agreement/
│   └── lead.md              # Lead agreement, delivered at SessionStart to leads
├── config/
│   └── thresholds.json      # All thresholds, read by name (no numbers in rule or skill texts)
├── rules/
│   ├── *.md                 # Old rules, delivered in full by doctrines-context.sh
│   └── routed/*.md          # Role-routed rules (name, roles, work, severity), delivered by routed-context.sh
├── hooks/
│   ├── hooks.json           # SessionStart → owner-communication.sh; alfred-workitem hook/guard entries
│   ├── routed-context.sh    # SessionStart/SubagentStart: lead agreement + routed rules by level
│   ├── stop.sh              # Stop: bridge-check.sh + alfred-loop-check, one combined decision
│   ├── owner-communication.sh  # Emits the rules below as additionalContext
│   └── owner-communication.md  # Owner-communication rules (timestamp line, local time, links)
├── tests/
│   └── alfred-wake.bats, workitem.bats, agreement-rules-context.bats, subagent-context.bats, thresholds.bats, loop-check.bats  # bats suites; stubs in tests/stub/, fixtures in tests/fixtures/workitem/
├── skills/
│   └── messaging/
│       └── SKILL.md         # General messaging context
├── CLAUDE.md                # This file
└── README.md                # User documentation
```

## Commands vs Skills

- **Commands** (`commands/*.md`) → User-invoked via `/alfred-agent:*` menu
- **Skills** (`skills/*/SKILL.md`) → Context Claude can use automatically

## Naming Convention

- Plugin name: `alfred-agent`
- Commands: `alfred-agent:check-messages`, `alfred-agent:show-inbox`, `alfred-agent:show-threads`
- Command filenames use hyphens: `check-messages.md`

## Dependencies

Commands depend on the `agent-messaging` MCP server being configured. The MCP provides these tools:
- `mcp__agent-messaging__send_message`
- `mcp__agent-messaging__get_messages`
- `mcp__agent-messaging__mark_read`
- `mcp__agent-messaging__reply`
- `mcp__agent-messaging__get_thread`
- `mcp__agent-messaging__list_threads`
- `mcp__agent-messaging__delete_thread`

## Publishing

This plugin is published via the alfred-cc-tools marketplace:

1. Ensure changes are committed and pushed to this repo
2. Marketplace entry exists in `alfred-cc-tools/.claude-plugin/marketplace.json`
3. Users install via: `/plugin install alfred-agent@alfred-cc-tools`

## Session startup checklist

At the start of every session using this plugin, agents MUST, in this order:

1. **Start the wake bridge before anything else.**

   ```bash
   command -v alfred-wake >/dev/null 2>&1 || "${CLAUDE_PLUGIN_ROOT}/bin/alfred-wake" install
   ```

   ```
   Bash(command: "alfred-wake wait", run_in_background: true)
   ```

   `bin/alfred-wake` is deterministic bash — no LLM call anywhere in it. `wait`
   stays silent until something genuinely new arrives, prints it and exits;
   the harness re-invokes the session on that exit. Handle the news, then start
   the wait again. Follow the output table and the **no news, no text** rule in
   `commands/check-messages.md`: a wake, relaunch or stop without a new message
   produces no model text at all. Do not arm it with `Monitor` (30-minute
   expiry, a re-arm turn each time, an unfinished task per re-arm).

   **Never fall back to a `/loop` or any other periodic check-messages** — a
   scheduled check may not consume tokens (platform doctrine 22). If the wait
   cannot run, tell the user once and notify `hub` ("wake bridge
   down on <agent_id>"); see "Bridge down" in `commands/check-messages.md`.

2. **Run `/alfred-agent:check-messages` once** to pick up anything that arrived
   before the bridge came up. The bridge seeds its cursors on first run and
   never replays history, so this one-shot is what closes that gap.

3. **For active multi-turn conversations**, if you need to wait synchronously on a peer reply, use the bounded ad-hoc poll pattern documented in `commands/check-messages.md` (Ad-hoc poll loop section). Never spin an unbounded background poller.

## bin/alfred-wake

The wake bridge ships with the plugin at `bin/alfred-wake` (executable, bash +
curl + jq only). It watches agent-messaging always, and Buzz when — and only
when — the pod has a buzz-mcp sidecar; a lead with no Buzz identity runs
agent-messaging-only with no error.

Invariants to preserve when editing it:

- **No secret in argv, stdout, stderr or the log.** curl auth goes through a
  `-K` config file in a `umask 077` temp dir. Never add `set -x`.
- **The Buzz private key is never read by the script.** Buzz goes through the
  pod-local sidecar, which is the sole key holder and does NIP-42 AUTH.
- **Read-only.** No mark-as-read, no sends, no posts — the session decides what
  to do after being woken.
- **stdout is the wake channel.** Only `WAKE …`, `WAKE-INIT` (legacy `run`
  only), `WAKE-ERROR`, `WAKE-RECOVERED` and `WAKE-STOPPED` (`wait` only) lines
  may be printed there; diagnostics go to stderr and only in `check` mode.
- **Single instance, clean stop.** `wait` and `run` share one pidfile per state
  dir; a new instance SIGTERMs the old one and SIGKILLs it after
  `ALFRED_WAKE_STOP_GRACE` (5 s). Passes and sleeps run as waited children so a
  signal is handled within a second, and curl auth configs live in a private
  `run.<pid>` dir under the state dir that is removed on every exit path.
- **`status` means a live wait whose owner Claude Code process is also alive.** Never go back to judging "armed" from
  marker-file freshness: a marker stays fresh for minutes after the loop died.
  One exception: a wait with no owner file (a human shell, or a wait from an
  older version) counts as running, as before.
- **agent-messaging is read by cursor, not by window.** `get_messages(since,
  include_body:false)` returns exactly what arrived after the stored
  `next_cursor`; `cursor_reset` reseats without replaying. Never go back to
  diffing a fixed window except as the fallback for servers without the API.
- **Cursors live on the workspace volume** (`/workspace/.alfred-wake` when
  writable) so a pod restart never replays history.
- **shellcheck-clean and tested** — CI runs shellcheck and `bats tests/`
  (`.github/workflows/shellcheck.yml`). The tests replace agent-messaging with
  `tests/stub/curl`, so they need no network or credentials.

## Development

When modifying commands/skills:
1. Edit the relevant `.md` file
2. Test locally with `/plugin validate .`
3. Commit and push changes
4. Marketplace picks up changes automatically

### Versioning convention

Every PR that changes plugin contents (skills, commands, rules, MCP config) **must bump the version in `.claude-plugin/plugin.json`**. Use semantic versioning: patch for fixes, minor for new skills/commands/rules, major for breaking changes.

After merging here, open a follow-up PR in `Screenfields/alfred-cc-tools` to bump the `version` field for `alfred-agent` in `.claude-plugin/marketplace.json` to match. This is what triggers cache-invalidation and distributes the new version to devboxes on next cold-restart.

The two version numbers must stay in sync. If they drift, devboxes load stale skill versions without any warning (see ccplugin-alfred-agent-workflow#51 for the detection work).

The tests read the version from `plugin.json`, so a release edits `plugin.json` only. The previous-version check is `tests/plugin-version.bats`, and it needs `origin/main` fetched.
