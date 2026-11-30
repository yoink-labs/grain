---
name: context
description: >-
  Session primer for work in a Yoink Labs repo: what this app is, the dev loop,
  the tools you can reach (the `daex` CLI, the iOS simulator through
  `daex apple`, the browser, Linear, proof), and what is in flight on this lane.
  Detects the lane's area from its changes (or keywords) and loads only the
  matching docs. Run it once at the start of a lane, before any edit.
---

# /context — lane primer

Run once at the start of a session to learn what this repo is, how we work, the
tools you have, and what (if anything) is already in flight on this lane. Load
only what the work needs; never dump the whole repo into context.

**Invocation:** `/context` or `/context <keywords>` (e.g. `/context paywall`,
`/context worker auth`, `/context duo camera`).

---

## Step 1 — Determine scope

**Keywords given:** map them to an area with `references/stack-map.md`.

**No keywords:** detect it from the lane.

```bash
git fetch origin main --quiet
git diff origin/main --name-only     # tracked changes vs main
git status --short                   # NEW (untracked) files the diff misses
git log origin/main..HEAD --oneline  # commits unique to this lane
```

`git diff` does not list untracked files. On a lane whose point is new files
(a new screen, a new Worker route, a new skill) the work is invisible without
`git status`, so always fold both in. Then pick the area and docs from
`references/stack-map.md`.

---

## Step 2 — Baseline (always read)

1. `AGENTS.md` (and `CLAUDE.md` if it says more) — the repo's own rules.
2. `.agents/skills/yoink-labs/SKILL.md` — the shared Yoink Labs rules: product
   rule, **zero-cost rule**, shared accounts, secrets, deploys, who owns what.
   Read it in full before touching a backend, auth, email, analytics,
   payments, secrets, a deploy or anything that could cost money.
3. `README.md` — what this app is and its app-specific details.
4. Any spec the README points to (`docs/SPEC.md`, `docs/ARCHITECTURE.md`,
   `docs/PLAN.md`, `ROADMAP.md`). Read the **section** for the touched area,
   not the whole file.

Detect the repo's shape from files at the root; more than one can apply
(Split and Wanderer are an iOS app + a Worker + a web app):

| File present | Stack | Where its rules live |
| --- | --- | --- |
| `project.yml`, `*.xcodeproj`, an app folder of Swift | iOS app (SwiftUI, XcodeGen) | `references/stack-map.md` → iOS |
| `worker/` with `wrangler.*` | Cloudflare Worker backend (D1/R2/KV/Queues) | → Worker |
| `web/` or a root `package.json` with vinext/Next | Web app on Cloudflare Workers | → Web |
| `cli/` | Node CLI | → CLI |

---

## Step 2b — Before you build, run or simulate (always check)

- **Work only inside this lane's worktree.** DAEX runs the session in a lane
  worktree. Every edit targets a path under it, never the project's main
  checkout or any other folder on the machine. If `git status` is empty right
  after you "edited", you wrote to the wrong tree.
- **Mind memory on the Mac Studio.** Several lanes share it. Check
  `memory_pressure | tail -1` before a simulator, `xcodebuild`, a dev server or
  Playwright, and wait while free memory is under ~30%. One simulator and one
  dev server per lane, only while you use them; shut them down when done.
- **iOS: use `daex apple`, not raw `simctl`.** Read the `daex-apple` skill
  before you touch `xcodebuild`, `xcrun` or `simctl` by hand. Call it as
  `"$DAEX_CLI_PATH" apple …` (a bare `daex` can reach another install).
  `apple launch` builds, installs and starts the app on the lane's own
  simulator; `apple test --only <Target/Class>` runs tests there; screenshots
  and recordings through it land in the proof drawer. Never open or script
  Simulator.app.
- **XcodeGen owns the project.** After adding or moving files, run
  `xcodegen generate`. Never hand-edit the generated `.xcodeproj`.
- **Web: run the dev server detached**, on its own port, and stop it when done
  (see `references/stack-map.md` → Web).
- **Secrets.** `daex secrets list --text` shows names only (`ade` is the same
  command). Read a value only inside the command that needs it, never print
  it, never paste it into chat, a file, a log or a commit. Missing one:
  `daex secrets request NAME --reason "..."`.

---

## Step 3 — Area docs

Match the changed paths or keywords against `references/stack-map.md` and load
that doc set only. Note each area's fragile spots (listed there and in the
repo's docs) before editing; a flagged invariant usually deserves care and,
later in `/test`, maybe a test.

If the lane touches UI, also read the app's design notes (README or
`docs/DESIGN.md` when present). Yoink apps should feel premium, clean and
consistent; reuse the app's existing components, colors and type styles
instead of inventing new ones.

---

## Step 4 — In-flight work (the *why*, not just filenames)

```bash
git log origin/main..HEAD --stat
git diff origin/main
git status --short
gh pr list --head "$(git branch --show-current)" --state all --json number,state,title,url
```

- Read the diff to understand the purpose of the in-flight work.
- If a branch or commit names a Linear issue, read it for intent
  (`daex linear`, see the `daex-linear` skill).
- If an open PR exists for this branch, read its description and open
  review threads.
- Fresh lane with no commits and no diff → say **"Fresh lane — no in-flight
  work."** Don't invent context.

---

## Step 5 — Summarize

Print this and nothing more:

```markdown
## Context Loaded

**Repo:** [yoink-labs/<repo>] — [one line from the README]
**Stack:** [iOS app · Worker · Web · CLI — whichever apply]
**Branch:** [name] · [N changed files | fresh lane] · PR: [#n | none]
**Area:** [feature] — [iOS / Worker / Web / CLI / cross-cutting]
**Docs:** [loaded list]

**In flight:** [what the work does and why, or "Fresh lane — no in-flight work"]
**Tracking:** [Linear ids or none · open questions]

**Tools (configured — use them for live state, don't ask):** `daex` CLI ·
iOS simulator via `daex apple` · browser · Linear via `daex linear` · proof
drawer. Depth → the matching `daex-*` skill.
**Dev loop:** /context → work → /quality → /test → /ship.
Utilities: /audit, /finalize. Open each skill when you reach it.
**Ships via:** [iOS: merge to main → TestFlight build (build number only) |
Web/Worker: merge to main → Workers Builds deploy]
**Checks:** [the commands for this area, from `references/stack-map.md`]

Ready to work on [feature].
```

---

## The dev loop (what happens after the work)

`/context` → work → `/quality` → `/test` → `/ship`

- **/quality** opens the PR first, then reviews and fixes every verified
  finding, then harvests CI and any review-bot comments.
- **/test** keeps the test suite small and truthful, adds a test only for a
  critical path, checks logging/analytics/Sentry rules, and harvests again.
- **/ship** polls, fixes, and merges the PR into `main`. Merging is shipping:
  - **iOS apps:** a push to `main` runs the shared Yoink TestFlight workflow,
    which bumps only the build number (`CURRENT_PROJECT_VERSION`), keeps the
    marketing version (`MARKETING_VERSION`), uploads, and hands the build to
    the internal and external TestFlight groups. Keeping the marketing version
    is what lets external testers get it without a new beta review.
  - **Web / Worker:** Cloudflare Workers Builds deploys every push to `main`.

When the user says **"run the dev loop"** (or "dev loop") after work is done,
that names one task: invoke `/quality`, then `/test`, then `/ship`, in that
order, printing each summary and continuing without stopping. Stop early only
for a genuine blocker (a non-empty gate, a decision only a human can make) and
name it. Approximating a skill (running tests is not `/test`, green CI is not
`/quality`) does not count.

## Tooling you have

DAEX ships its capabilities as Agent Skills. Open one only when a task needs it.

- **`daex` CLI** — lanes, chats, PRs, proof, project secrets. Ground truth is
  `daex help <command>`, not memory. → `daex-cli-control-plane`.
- **Lanes & git** → `daex-lanes-git`. **PRs** → `daex-pr-workflows`.
- **iOS simulator / devices** → `daex-apple`. **Browser** → `daex-browser`.
  **App control / computer use** → `daex-app-control`, `daex-computer-use`.
- **Proof** (screenshots, video → proof drawer and PR) → `daex-proof-artifacts`.
- **Linear** → `daex-linear`.
