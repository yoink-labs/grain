---
name: quality
description: >-
  Make the lane's code correct, clean and current. Opens the PR first so CI and
  any review bots run during the review, then runs two review tracks
  (correctness/security and maintainability), verifies each finding against
  the real code, and FIXES EVERY VERIFIED FINDING at any severity, re-reviewing
  only the fix delta, with a cap. Then harvests CI and bot comments. Only a
  finding that needs a product decision, or a behavior change the lane was not
  asked to make, reaches the merge-blocking gate. Grounded in Yoink's own bug
  classes (Swift concurrency, permissions, StoreKit, Worker auth, D1, cost).
---

# /quality — review and fix

Runs after the work is implemented (`/context → work → /quality`), before
`/test`. It opens the PR as its first step so CI and bots work in parallel,
and acts on their results before it finishes. Correctness and maintainability
only; tests, docs and surface parity belong to `/test`.

Print a one-line status as you go:

```
quality · Phase 1 Dual-Review → Synthesize + Fix · ACTIVE
```

## Execution

Autonomous: do not ask the user to confirm, choose or approve anything except
the gate decisions below. Both tracks run in parallel when you can start
subagents (one leaf agent per track; tell each "do not start subagents; review
this track yourself"); otherwise run them yourself one after the other.
Reviewers **return findings** (severity, `file:line`, evidence, proposed fix);
only the synthesis step edits code.

Each reviewer gets the same scope: `git diff "$BASE"` plus the full contents
of every changed file, **including untracked new files** from `git status`
(an unreviewed new file is the easiest place for a Blocker to hide).

```bash
git fetch origin main --quiet
BASE=$(git merge-base HEAD origin/main)
git diff "$BASE" --name-only; git status --short
git diff "$BASE" --stat | tail -20; git log "$BASE"..HEAD --oneline
```

## Step 0 — Open the PR early

Follow **Open** in `../ship/references/pr-loop.md`: checkpoint commit, push,
open the PR ready for review, write state `prepping`. Then start Phase 1 at
once. Skip only when on `main`, when the tree holds another lane's changes,
or when the user asked for no PR; say which. Do not push again while the
review runs.

## Phase 1 — Dual review → synthesize + fix

### Track A — Correctness & security (always)

Apply `references/review-checklist.md` → **Track A**. Trace every changed path
end to end: the happy path, every failure branch, and every other caller of
what changed. Also flag any new failure that disappears silently (a `catch`,
`try?` or fallback that neither reports to Sentry nor logs).

### Track B — Maintainability (always)

Apply `references/review-checklist.md` → **Track B**: structural
simplification, file size, no spaghetti, direct code, clear types and
boundaries, one canonical home for each piece of logic, and reuse of the app's
existing UI components. For each finding name the standard and the smallest
"judo move" that fixes it structurally.

### Synthesis (lead, after both tracks)

1. **Collect** and **dedupe** (both tracks on the same spot = stronger signal).
2. **Rank:** Blocker / High / Medium / Low.
3. **Verify before applying.** Confirm each finding in the real code and
   adjacent files. Drop what you cannot confirm, unrealistic edge cases, and
   fixes that over-complicate. Treat claims about permissions, timing, Apple
   or Cloudflare behavior as claims to check, not facts.
4. **Sweep the bug class.** When a finding is a pattern, fix its siblings in
   the diff scope in the same pass.
5. **Apply every accepted finding, at every severity.** Medium and Low are not
   a backlog. A large fix is still yours to do, in this run.
6. **Re-review the fix delta, with a cap.** Re-run both tracks on just the
   changes step 5 made. At most one full review plus two delta re-reviews;
   the cap limits reviewing, never fixing. If the last check still finds
   something, fix it and leave `qualityReviewedSha` at the commit before that
   fix, so `/ship`'s delta check covers it.
7. **One check pass, at the end.** Run the checks for each touched area from
   `../context/references/stack-map.md`: typecheck/build of touched packages
   and only the tests that cover the touched code. Never the full suite here;
   CI is the full gate. On a failure, fix it and rerun only what failed.
8. **Gate — the narrow exception.** Only two kinds of accepted finding may stay
   unfixed:
   - it needs a **product decision** you cannot make (which of two valid
     behaviors arul wants), or
   - the fix **changes behavior** and this lane was not asked to change it.

   "Large", "risky", "pre-existing" and "out of scope" are not gate reasons.
   Anything in the gate blocks `/ship`.
9. **Harvest the PR.** Follow **Harvest** in `../ship/references/pr-loop.md`.
10. **Commit and apply the push rule.** Commit `quality: apply review fixes`,
    record `qualityReviewedSha` and `qualityGate` in the state file, then push
    only if the push rule allows it; otherwise hold for `/test`.

## Completion

```markdown
## Quality Summary

### Dual review
- Findings: [total] (Blocker n / High n / Medium n / Low n)
- Applied: [n]   Re-review passes: [n]
- Reviewed head: `qualityReviewedSha` [sha]
- Leftovers (Low from the last capped check that could not be fixed, with reason): [list | none]
- Check pass: [commands] [PASS | FAIL]

### PR harvest
- PR: #[n] ([opened by this run | existing | skipped — reason])
- CI: [n failed → n fixed, n passed to /test | all green | n still running]
- Bots: [n comments → n fixed, n stale, n rejected | none installed/inactive | pending: names]
- Push: [pushed [sha] | held — [reason]]
- For /test: [test-caused failures and coverage gaps | none]

### Gate (MERGE-BLOCKING)
- Empty.
```

When the gate is not empty, replace `- Empty.` with a table: Severity,
file:line, Finding, Gate reason, Decision needed. Never leave a placeholder
row.

Next: `/test`.
