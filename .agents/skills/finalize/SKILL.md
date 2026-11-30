---
name: finalize
description: 'Optional final local gate before pushing: a last simplification sweep, docs check, and the full local mirror of CI (all tests, builds) for the stacks this repo has.'
---

# /finalize — full local CI gate (optional)

`/quality` and `/test` already reviewed and checked the touched code. Run
`/finalize` only when you want the whole suite locally before `/ship`, for
example after a large refactor or when CI minutes matter. It does not replace
`/ship`'s poll: remote checks and bot comments still need the loop.

Autonomous. Output is the summary and any fatal errors only.

## 1. Simplification sweep

For each source file the branch changed by more than ~10 lines (not tests,
config, generated or lock files): `git diff origin/main -- <file>`, then
simplify only the changed code. Before deleting anything that looks dead,
search for references, including its tests. When unsure, leave it and note it.

## 2. CI sync

Read `.github/workflows/*.yml`. New source folders and new test files must be
covered by what CI runs (for iOS, in a target in `project.yml`).

## 3. Full local checks (whichever stacks exist)

Check `memory_pressure | tail -1` first and wait while free memory is under
~30%.

- **iOS:** `xcodegen generate`, then `xcodebuild test` for the full scheme on
  the simulator CI uses. Confirm `git status` shows no `.xcodeproj` churn you
  did not intend.
- **Worker:** `npm ci` in `worker/` (lock file must not change), typecheck,
  test, migration guard.
- **Web:** `npm ci` (lock file must not change), then every CI step in order
  (for yoink-lab-web: `check:vinext`, `typecheck`, `lint`, `test`, `build`,
  `test:e2e`).
- **CLI:** `node --test cli/test/*.test.mjs`.

A dirty lock file after `npm ci`/`npm install` is a hard stop: stage it and
report it. If a step fails, fix and rerun only that step's failing files.

## 4. Docs

Links in changed `README.md` / `docs/**` resolve; commands in docs still match
`package.json` scripts and the CI file.

## 5. Cleanup

Stop any simulator, dev server or test runner this run started.

## Summary

```
## Finalize Summary
- Simplified: [n files — key changes]
- iOS tests: [PASS (n) | n/a]   Worker: [PASS | n/a]   Web: [PASS | n/a]   CLI: [PASS | n/a]
- Lock files in sync: [PASS]   Docs: [PASS]
- Cleanup: [what was stopped]
- Remote: post-push polling still required (/ship)
- Status: Ready to push | Issues found
```
