---
name: test
description: >-
  Prove the lane's code works and leave the test suite smaller and more
  truthful: check the logging, Sentry and PostHog rules, prune dead tests,
  consolidate fragments, and add a test only for a critical path no existing
  test catches (the default is zero new tests). Keeps the README/docs and the
  app's other surfaces (iOS ↔ Worker ↔ web ↔ CLI) in step, runs only the
  touched test files, then harvests the PR. Runs after /quality, before /ship.
---

# /test — test steward

Your job is **not** "add tests for the new code". It is to leave the suite
more truthful and smaller. Every run does **PRUNE → CONSOLIDATE → ADD**, and
you may stop after any pass.

Autonomous: make judgment calls and note assumptions in the summary. Stop only
on a fatal blocker. Do the work yourself; do not start parallel tester agents.

## Inputs

- A **non-empty `/quality` gate blocks this skill.** Resume after the decision.
- From the quality summary take the **"For /test" list** and the accepted
  correctness findings. For each finding, stop at the first match:
  1. **Already caught** — an existing test fails on the pre-fix code. Name it.
  2. **Almost caught** — extend that test with this input.
  3. **Genuine behavior gap** on a critical path — add one test through the
     public seam that fails on the pre-fix code.
  4. **No test** — structural, visual, a typo, or only testable by pinning the
     implementation. Record why in one line.
- No quality result → derive findings from the diff and say so.

## Test value rules

**The default is no new test.** Add one only for a critical path: data loss
or corruption; security or privacy; money (purchases, entitlements, Split's
cent math); a race or lifecycle seam (capture session, background/foreground,
StoreKit transaction updates); a Worker auth or data contract; a D1 migration.
Validate everything else by hand (simulator, browser, CLI) and add no test.

Never write: tests that read source files; pins of exact copy, colors, pixel
sizes or call order; mock echoes; render-then-find-text with no interaction;
tests of constants; a one-bug "regression" test beside the test that owns the
contract; tests that depend on the machine (clock, speed, ports, file order).
Snapshot tests are allowed only where the repo already uses them on purpose
(e.g. Grain's look renders), and they compare output, not code.

**Double-check every test you wrote:** break the behavior on purpose and
confirm it fails. A test that still passes proves nothing; delete it.

## Logging, analytics and Sentry gate (always)

Using `.agents/skills/yoink-labs/SKILL.md` as the ground truth:

1. New failure paths report (Sentry capture or log), except expected outcomes,
   which you name.
2. Sentry and PostHog stay off when their DSN/key is empty; no PostHog in
   production until the privacy page covers it; no autocapture or replay.
3. Nothing personal or private crosses: no photo contents, file paths, user
   text, emails, tokens or raw ids in events, tags or breadcrumbs.
4. New events are coarse (one event with properties beats many events) and
   bounded; nothing per frame, keystroke or poll.
5. If nothing in the diff is analytics-relevant, give the concrete reason.

## Pass 1 — PRUNE (always)

In the touched feature's test folders: delete tests whose source is gone;
committed `skip`/`only`/`XCTSkip` without a reason; tests that pass even when
the behavior is broken; trivial-assertion files.

## Pass 2 — CONSOLIDATE

One feature, one test file (or a small set) organized by behavior. Merge tiny
sibling files; no new sibling file when an owner file exists; use
parameterized cases (`it.each`, Swift Testing `arguments:`) for trivial
variations.

## Pass 3 — ADD (only if needed)

Only items from step 3 of Inputs or a real gap you found. Through public
seams; real types over mocks; at most a handful per lane, each justified in
one line.

## Parity passes

- **Surfaces:** when one side of a contract changed (Worker route, shared
  model, deep link, CLI command), every other client in this repo matches.
- **Docs:** README / `docs/` / `AGENTS.md` updated when behavior, setup,
  commands or user-facing flows changed. Do not touch legal pages beyond
  keeping them drafts.
- **Release notes for testers (iOS):** if the repo keeps a TestFlight
  "What to Test" file (e.g. `docs/TESTFLIGHT_NOTES.md`), add one plain line
  for a tester-visible change. Never change `MARKETING_VERSION`.

## Verification

Run only the new and edited test files once (commands in
`../context/references/stack-map.md`), plus the typecheck/build of any
package `/test` changed. Confirm new test files are in a target or glob CI
actually runs (for iOS: listed under the test target in `project.yml`, then
`xcodegen generate`).

## Harvest and push

Follow **Harvest** and **Push rule** in `../ship/references/pr-loop.md`. Before
pushing, run `/ship`'s quality delta check on what `/test` changed.

## Summary (the only output)

```markdown
## /test summary
- Quality findings: [each finding → already caught (test) | extended (test) | added (test) | no test (reason)]
- Analytics/Sentry gate: [result or concrete not-applicable reason]
- Pruned: [n files / n tests — list]
- Consolidated: [list | none]
- Added: [list with one-line justification | none]
- Parity: surfaces [ok | fixed: …] · docs [ok | updated: …]
- Ran: [files] [PASS | FAIL]
- PR harvest: CI [..] · bots [..] · push [pushed sha | held — reason]

Next: /ship
```
