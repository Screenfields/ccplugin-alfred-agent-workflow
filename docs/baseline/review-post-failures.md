# Review post failures

Baseline record for CCW-303 (version 2.57.1). The work item is
https://github.com/Screenfields/ccplugin-alfred-agent-workflow/issues/303. This file records the
design in short form (AP-ADR0035 item 7). The code in `bin/alfred-review` and the "Review gate"
section of `README.md` are the source of truth.

Precedent: none declared

## Problem

When GitHub answered a review POST with a 5xx and an empty body, `gh` printed only
`unexpected end of JSON input`. The HTTP status and the request id were lost, and the failure fell to
the transient class with no hint of the cause (cleartoon#1950: 8 failures with no status). Some of
those POSTs had landed, so a retry, or a caller that read exit 6 as "try again", could post a second
review at the same SHA. `verify_posted` (the list check before a retry, from CCW-145) already
existed, but it had no test for the empty-body shape, and an unreadable 2xx exited 6 with no check.

## Decision

(A) `--include` on the POST only. `gh_once` calls `split_include` for a call that has `--include`:

- The status line (`HTTP/<v> <code> ...`, any version) sets the status. It wins over a status
  read from stderr.
- `X-Github-Request-Id` is read in any case, with the CR removed, and must match a plain-id pattern.
- Only the body stays in the output buffer, so the message, the class map and the response parse
  see the body alone. The header block is never printed.
- The message is `posting the review failed (HTTP <code>), request id <id>: <gh text>`.
- `verify_posted` restores the POST's full state, including the request id, on every return.
- A 2xx whose body has no review id calls `verify_posted`: found gives exit 0, otherwise exit 6
  with a hint to look at the PR's reviews.

## Alternatives rejected

- (B) A second request after the failure to learn the status: it repeats a write in the failure
  window, or adds a call while GitHub is failing. Not viable.
- (C) `gh api --verbose` and a parse of the debug log. Dominated by A on measured points: the
  logger caps response bodies at 100,000 bytes, so a 130,040-byte review response (65,000
  two-byte characters) gives no review id; it puts the request and the review text in stdout; and it
  needs a larger parser. Status and request id are equal, and the token is masked in both.
- (D) `--include` on every call: outside the scope agreed with the hub, and every GET (PR read,
  reviews list, `check`) would need the splitter and tests.

## Behaviour

With the status known, the existing class map decides on the first occurrence:

| Status | Class | Result |
|---|---|---|
| 500 or 502 | transient | verify, then retry |
| 429 | transient | retry |
| 403 without "rate limit" | access | exit 5 with the widen ask |
| 404 | access | exit 5 with the widen ask |
| 401 or 422 | fatal | exit 6 at once, one POST |
| no status (timeout, network error) | transient | as before |

When the list check cannot run after a failed POST, there is no new POST: exit 6 with the POST's own
status and request id and the hint to look at the PR's reviews.

## Fixture

`tests/fixtures/review/gh-include-empty-500.txt` is the stdout of real `gh` 2.106.1 (`gh api -X POST
<url> --include --input -`) against a local TLS server that answers an empty-body 500 with a JSON
content type. No GitHub write. Shape: first line `HTTP/1.1 500 Internal Server Error` ending in LF,
header lines ending in CRLF, `X-Github-Request-Id`, a CRLF blank line at the end. gh exits 1 and
prints `unexpected end of JSON input`.

## Residual risks

- `gh --include` output is not a documented contract. If the status line changes, the split does
  nothing and a failure loses the status as before; a success then goes through the list check.
- A review that lands after the list check, under replication lag, can still be duplicated by the
  next retry.
- `verify_posted` matches login, SHA, state and a 120-second window, not the `Reviewed by:` line, so
  another lead's matching review under the shared login can count as found (separate item, CCW-304).
- `CLICOLOR_FORCE` or `GH_FORCE_TTY` would colour the header names and lose the request id.
- The skills read exit 6 as "try again". The messages and the runbook say to look at the PR's
  reviews first; the skills are not changed here.

## Not changed

Exit codes (0, 2, 3, 4, 5, 6, 10, 11), the retry count (3) and the backoff (1, 2, 4 s), the skills,
`check` and its GET calls, the `runs.jsonl` schema, `ALFRED_REVIEW_LOGIN`.
