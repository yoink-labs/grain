# Stack map — area → docs → checks

The CI workflow (`.github/workflows/*.yml`) is the ground truth for check
commands. When this file and CI disagree, CI wins; fix this file in the same
lane.

---

## iOS app (SwiftUI, XcodeGen)

**Detect:** `project.yml` at the root; Swift sources in `<App>/`, tests in
`<App>Tests/`.

| Path pattern | Read first |
| --- | --- |
| `project.yml`, `*.xcconfig`, `Config/` | README build section; `.agents/skills/yoink-labs/SKILL.md` → "iOS apps". Only publishable values in committed `.xcconfig`; local overrides in gitignored `*.local.xcconfig`. |
| Capture / media / PhotoKit / camera (`AVFoundation`, `CoreImage`, `Metal`) | the app's `docs/ARCHITECTURE.md` section for the pipeline; permission states (not determined, denied, limited, restricted) |
| Purchases (`StoreKit`, paywall, trial, unlock) | the app's spec for pricing and trial rules; never invent prices |
| Auth (Clerk) | yoink-labs skill → "Auth"; never touch the shared Clerk instance's SSO or native-app settings |
| Networking to the app's Worker | the Worker section below (both sides change together) |
| Analytics / crash reporting | yoink-labs skill → Sentry/PostHog rows; both stay off when the DSN/key is empty |
| `docs/TESTFLIGHT.md`, `.github/workflows/testflight.yml`, `ci_scripts/` | the TestFlight section below |

**Checks (the branch's one check pass):**

```bash
xcodegen generate
"$DAEX_CLI_PATH" apple test --only <App>Tests/<TouchedTestClass> --text   # touched tests, lane's simulator
```

Outside DAEX (or to mirror CI exactly), the equivalent is
`xcodebuild test -project <App>.xcodeproj -scheme <App> -destination
'platform=iOS Simulator,name=<the device CI uses>' -only-testing:<App>Tests/<Class>`.
Run the whole scheme only in `/finalize`. CI's device and OS are in the
repo's workflow file.

**Seeing a change:** `"$DAEX_CLI_PATH" apple launch --text` (see `daex-apple`). Check the change
on a small phone, a large phone, and any special device the app targets (for
example Grain's iPhone Duo layouts), in light and dark mode, and with a large
Dynamic Type size when text changed.

**TestFlight (how a merge ships):** the shared Yoink TestFlight workflow runs on
every push to `main`. It:

1. bumps only the build number (`CURRENT_PROJECT_VERSION`) to a new unique
   value; it never changes `MARKETING_VERSION`;
2. archives and uploads the build;
3. hands it to the internal group and the external group.

Rules for agents:

- Never change `MARKETING_VERSION` in a lane. A new marketing version starts a
  new external beta review; that is arul's call.
- Never submit anything for App Store (production) review.
- Never bump the build number by hand in a lane; the workflow owns it.
- Until this repo has the workflow, TestFlight uploads are manual: follow the
  repo's `docs/TESTFLIGHT.md` if it exists, otherwise report that the merge
  did not produce a build.

---

## Cloudflare Worker backend

**Detect:** `worker/` with `wrangler.toml` / `wrangler.jsonc`, `migrations/`.

| Path pattern | Read first |
| --- | --- |
| `worker/src/**` routes, auth | yoink-labs skill → "Authorization is server code". The Worker is the security boundary: every query checks the caller's access. |
| `migrations/*.sql` | yoink-labs skill → D1 rules. Migrations are additive and numbered; a repo guard such as `scripts/check-migrations.mjs` must pass. |
| `wrangler.*` bindings | yoink-labs skill → resource naming; pin resource ids; no paid resources |

**Checks:** the Worker's own scripts, for example
`npm run typecheck --prefix worker` and `npm test --prefix worker`, plus any
migration guard CI runs.

---

## Web app (Cloudflare Workers, vinext / Next)

**Detect:** root `package.json` (yoink-lab-web) or `web/package.json`.

| Path pattern | Read first |
| --- | --- |
| `src/app/**`, `components/**` | the README design section; existing components |
| `worker/`, `cloudflare.config.ts`, `wrangler.*` | `docs/MIGRATION.md` (yoink-lab-web) |
| Legal pages (privacy, terms) | stay drafts until a human approves them |
| Analytics | no PostHog in production until the privacy page covers it |

**Dev server (detached, own port):**

```bash
PORT=31$((RANDOM % 90 + 10))
nohup npm run dev -- --port "$PORT" > /tmp/web-dev-$PORT.log 2>&1 &
echo $! > /tmp/web-dev-$PORT.pid
```

Stop it with `kill "$(cat /tmp/web-dev-$PORT.pid)"` when done.

**Checks (yoink-lab-web, from its CI):** `npm run check:vinext`,
`npm run typecheck`, `npm run lint`, `npx vitest run <touched test files>`,
`npm run build`. Playwright (`npm run test:e2e`) only for touched flows, or in
`/finalize`.

**How a merge ships:** Cloudflare Workers Builds deploys every push to `main`.
GitHub Actions run checks only and hold no deploy credentials. Never deploy
from a laptop or a lane.

---

## CLI

**Detect:** `cli/` (Split). **Checks:** `node --test cli/test/*.test.mjs`
(touched files only outside `/finalize`).

---

## Known Yoink repos

| Repo | Shape | Notes |
| --- | --- | --- |
| `yoink-labs/yoink-lab-web` | Web | yoinklabs.dev; vinext on Workers; Playwright e2e |
| `yoink-labs/split` | iOS + Worker + web + CLI | money is integer cents; `docs/TESTFLIGHT.md` |
| `yoink-labs/Wanderer` | iOS + Worker + web | `api.yoinklabs.dev` |
| `yoink-labs/flashback` | iOS + Worker + web | party game |
| `yoink-labs/grain` | iOS | RAW film-look camera; iPhone Duo layouts; spec in `docs/` |
| `yoink-labs/clicker`, `sweep`, `receipts` | docs only so far | follow the iOS section once code lands |
