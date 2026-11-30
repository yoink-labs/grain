---
name: ship
description: >-
  Autonomous PR-to-merge loop for a Yoink Labs lane. Adopts the early PR that
  /quality opened, polls CI and any review bots, fixes failures and verified
  comments in one batched push per iteration, rebases only on a real conflict,
  and merges into main. Merging ships: iOS apps get a new TestFlight build
  (build number only, internal + external groups); web and Worker deploy
  through Workers Builds. Cap of 5 iterations plus one CI-only force-finalize.
  Run /quality and /test first.
---

# /ship — merge loop

Drive the lane from "work is ready" to "merged on main". **Pure loop:** it
assumes `/quality` and `/test` ran. It normally adopts an open PR in state
`prepping`, polls, fixes, and merges. It does not exit until the PR is merged
or genuinely blocked.

Print one status line per iteration:

```
ship · iter 2/5 · PR #18 · POLL → DECIDE → FIX → MERGE · FIXING CI (ios) + 2 comments
```

**Invocation:** `/ship` or `/ship <pr-number>`.

Autonomous: do not ask to confirm, choose or approve. Apply, verify, commit.
The only output is the status line per iteration and the final summary.

Shared procedures (state file, poll, harvest, push rule, proof):
`references/pr-loop.md`.

## Preconditions

- Not on `main`; the tree is clean or holds only this lane's work.
- A `/quality` result exists with an **empty gate**. A non-empty gate, or no
  quality result at all, → stop with `blocked` and state the decision needed.
  Unknown is not empty.
- No `MARKETING_VERSION` change on the branch unless the user asked for one in
  this lane. If there is one, stop with `blocked`: a new marketing version
  starts a new external TestFlight beta review, and that is arul's call.

## The loop

**Phase 0 — Setup (first run).** Read the state file. With `prepping` and an
open PR, adopt it: held commits become fix work; go to Phase 1. With no PR:
checkpoint commit → quality delta check → push → open the PR (see **Open** in
the reference) → state `running`.

**Phase 1 — Poll.** Run the full poll from the reference. Wait while any check
or started bot is running (see cadence below). Never fix on a partial signal.

**Phase 2 — Decide.**

| State | Next |
| --- | --- |
| merged | Phase 3e confirm → `done-clean` |
| conflicting | Phase 3a rebase |
| checks or started bots running | wait |
| all terminal, work exists, `iteration < 5` | Phase 3b fix |
| all terminal, nothing left | Phase 3c merge |
| `iteration >= 5`, not merged | Phase 3d force-finalize |

**Phase 3a — Rebase (only on a real conflict).**
`git fetch origin main && git rebase origin/main`, resolve, rerun the touched
checks, then the quality delta check, then
`git push --force-with-lease`. A rebase refunds 2 iterations (floor 0).

**Phase 3b — Fix.** Fix every failed check and every unhandled thread,
review-body finding and comment, together, after both CI and bots are
terminal. Verify each comment like a quality finding; reject with a one-line
reply when it is wrong. Rerun only the failing test file or the touched
package's check, once. Then the quality delta check, then **one** push,
reply to and resolve the handled threads, `iteration += 1`.

**Phase 3c — Merge (automatic).** arul's rule: /ship merges on its own as soon
as every check passes and the gate is empty. Do not wait for a human approval.
Run the poll one last time; it must show nothing left. Then:

```bash
gh pr merge "$PR" --squash --match-head-commit "$(git rev-parse HEAD)"
```

If branch protection blocks it only because it requires the branch to be up
to date, and your account has admin on the repo, retry with `--admin` added.
Never use `--admin` to get past failing checks or a requested review; if the
plain merge and that retry both fail, stop with `blocked`. Do not
pass `--delete-branch` from a worktree; delete the head ref after the merge:
`gh api -X DELETE "repos/{owner}/{repo}/git/refs/heads/<branch>"`.

**Phase 3d — Force-finalize (once).** Ignore remaining review comments (list
them in the summary), fix only CI, never skip or delete tests or weaken lint,
then merge on green.

**Phase 3e — Confirm and report the ship.**

- `gh pr view "$PR" --json state,mergeCommit` shows `MERGED`.
- **iOS app:** the caller file is `.github/workflows/testflight.yml`
  (workflow name "TestFlight", which calls
  `yoink-labs/.github/.github/workflows/ios-testflight.yml`). Find the run the
  merge commit started:
  `gh run list --branch main --workflow testflight.yml --commit "$(gh pr view "$PR" --json mergeCommit --jq .mergeCommit.oid)" --limit 3 --json databaseId,headSha,status,conclusion,url`.
  If there is none, the push may only have touched skipped paths (docs, `web/`,
  `worker/`, `cli/`, `.agents/`, `*.md`) or used `[skip testflight]`: say so.
  Report the run link and, when it has finished, the build number from the run
  summary ("TestFlight: <version> (<build>)") and whether both the internal and
  external groups got it (an external-step warning means internal only). If
  `.github/workflows/testflight.yml` does not exist, say "merged; this repo has
  no TestFlight caller yet (run yoink-labs/.github scripts/retrofit.sh)".
  Never submit for App Store review.
- **Web / Worker:** find the Workers Builds check on the merge commit
  (`gh api "repos/{owner}/{repo}/commits/<sha>/check-runs"`) and report its
  result. Never deploy by hand.
- A failed post-merge build or deploy is not `done-clean`: report it with the
  log link; fix it forward in a new lane if the cause is in this change.

## Quality delta check (before every push after /quality)

Review only `git diff "$qualityReviewedSha"..HEAD` with both `/quality`
tracks. Fix what they find (same rules: every verified finding). Then set
`qualityReviewedSha` to the new HEAD. An empty delta is just a bind.

## Visual proof gate

Before merging, ask: would this change make a good demo? A new feature or a
visible improvement does. If so, the PR must carry clean simulator/browser
screenshots or a short video (see **Visual proof** in the reference); "could
be posted as is" is the bar. Do not merge without it.

## Waiting (harness-dependent)

Cadence: poll right after a push; wait ~4 min if CI has not started, ~12 min
while CI or a bot runs, ~30 min when only a human review is left.

- **Claude Code CLI:** use `ScheduleWakeup` with that cadence.
- **DAEX Work chat:** prefer `daex prs watch <pr>` (see `daex-pr-workflows`):
  DAEX wakes this chat on a failed check, checks passing, new comments, a
  conflict, or merge/close; act on each wake and end the turn. If watches are
  unavailable, poll inside the turn with one bounded `until …; do sleep N;
  done`, or arm `daex chat scheduled-work create --in 12m --prompt "/ship"`
  before ending the turn (`--in 4m` after a push, `--in 30m` when only a
  person is left). Ending a turn with none of these leaves the lane idle.
  `daex prs unwatch <pr>` after a terminal status.

## Exit states

| Status | Meaning |
| --- | --- |
| `done-clean` | merged on main, and the TestFlight run / deploy was found and reported |
| `done-max` | 5 iterations + force-finalize spent; merge genuinely blocked |
| `blocked` | non-empty or missing quality gate, unresolvable conflict, a marketing-version change awaiting arul, CI failing after force-finalize, or an API/permission error |

Always print the final summary: PR, branch, iterations, status, reason, a
one-line log per iteration, unaddressed comments, and the ship result
(TestFlight run + build number, or deploy result). Do not schedule a wake
after a terminal status.
