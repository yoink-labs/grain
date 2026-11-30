# PR loop — open, poll, harvest, push

Shared procedure for `/quality`, `/test` and `/ship`. Yoink repos have no
`ship-poll` script, so the poll is the `gh` commands below. Run all of them
every time; a CI-only check is how review comments get merged over.

## State file

One per lane, inside the worktree's git dir, so it is never committed:

```bash
STATE="$(git rev-parse --git-dir)/yoink-ship.json"
```

Fields: `status` (`prepping` | `running` | `done-clean` | `done-max` |
`blocked`), `prNumber`, `branch`, `iteration`, `lastPushSha`, `lastPushAt`,
`localAhead`, `qualityReviewedSha`, `qualityGate` (`empty` | the rows),
`addressedCommentIds`, `harvests` (point, head SHA, failed jobs, comment
counts). Read it first on every run; keep what is there.

## Open (first step of `/quality`)

1. Refuse to run on `main`. If the tree holds changes that are not this
   lane's, skip the early PR and say so.
2. Commit the lane's own uncommitted work: `wip: checkpoint before quality`.
3. `git push -u origin "$(git branch --show-current)"`.
4. If no PR exists, open one **ready for review, not a draft** (bots skip
   drafts). Prefer `daex prs create` (see `daex-pr-workflows`) so DAEX links
   the PR to the lane; fallback:
   `gh pr create --base main --head "$(git branch --show-current)" --fill`.
   PR text: what changed and why, how it was checked so far, and "Still to
   run: /quality, /test".
5. Write the state file with `status: "prepping"`, `iteration: 0`,
   `lastPushSha`, `lastPushAt`, empty `qualityReviewedSha`.

Do not wait for CI. Start the review immediately.

## Poll

```bash
PR=<n>
gh pr view "$PR" --json number,state,mergeable,mergeStateStatus,headRefOid,baseRefName,reviewDecision,url
gh pr checks "$PR" --json name,state,bucket,link            # every check, incl. pending
gh api "repos/{owner}/{repo}/pulls/$PR/comments" --paginate \
  --jq '.[] | {id, user: .user.login, path, line, body, in_reply_to_id}'   # inline review comments
gh api "repos/{owner}/{repo}/issues/$PR/comments" --paginate \
  --jq '.[] | {id, user: .user.login, created_at, body}'                   # conversation comments
gh api "repos/{owner}/{repo}/pulls/$PR/reviews" --paginate \
  --jq '.[] | {id, user: .user.login, state, body}'                        # review bodies (bots put findings here too)
gh api graphql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){reviewThreads(first:100){nodes{id isResolved comments(first:1){nodes{databaseId author{login} path body}}}}}}}' \
  -F o=yoink-labs -F r="$(basename "$(git rev-parse --show-toplevel)")" -F n="$PR"   # unresolved threads
```

Decide from all of it:

- **merged** → done.
- **conflicting** (`mergeable: CONFLICTING` / `mergeStateStatus: DIRTY`) →
  rebase (ship Phase 3a).
- **any check pending, or a review bot with start evidence still running** →
  wait.
- **all terminal, work exists** (a failed check, an unresolved thread, an
  unhandled review-body finding or comment) → fix.
- **all terminal, nothing left** → merge.

**Review bots are optional.** Greptile, CodeRabbit, Cursor Bugbot or Codex may
or may not be installed on a Yoink repo. A bot blocks only when there is
evidence it started on the current head (a pending check, an acknowledgement,
a review or comment on that head). After one 12-minute grace window from the
last push with no evidence, treat it as off and continue. Never ping Copilot
or `@codex`; never ping any bot on an ordinary push.

Being behind `main` is normal and is not a reason to rebase. Rebase only on a
real conflict.

## Harvest (end of `/quality`, end of `/test`)

Run the poll once and act on whatever has finished. Do not wait for anything
still running.

- Finished CI jobs: rerun each failing test file locally (only that file) and
  fix real failures. At `/quality`'s harvest, a failure caused by the test
  itself goes to the `/test` list instead.
- Close out every thread you handle in the same turn: `daex prs reply <pr>
  --thread <id> --body "Fixed in <sha>. …"` then `daex prs resolve-thread
  <pr> --thread <id>` (gh GraphQL `resolveReviewThread` as fallback).
- Posted comments and review bodies: drop what this phase already fixed
  (record the id as stale). Treat each remaining one as a finding: verify it
  against the real code, then fix or reject it with a one-line reply. Never
  trust a bot finding as fact. Record every handled id.
- A request for a test is not a reason for a test: apply the critical-path
  rule in `/test`; if it fails, reply "No test: <reason>; validated by <how>."
  and resolve the thread.
- Add a `harvests` entry to the state file.

## Push rule

A push restarts every in-flight bot review. So after a harvest:

- **Push** only when at least 12 minutes have passed since `lastPushAt` and
  every check and every started bot on the remote head is terminal. Update
  `lastPushSha`, `lastPushAt`, `localAhead: false`.
- Otherwise **hold**: commit locally, set `localAhead: true`, and let the next
  harvest or `/ship` push everything together in one push.
- Before any push, run the poll again and act on all of it, then run the
  quality delta check (`/ship` → "Quality delta check").
- Batch all fixes for an iteration into **one** push.

## Visual proof

When the lane changes something a person can see, the PR carries proof before
it merges: simulator or browser screenshots or a short video of the change,
published with `daex proof publish --pr <n> <artifact-id>...` (see
`daex-proof-artifacts`). Before/after for a visible fix; a clean demo for a new
feature. Post the final set once, near the end; delete scratch proof.
