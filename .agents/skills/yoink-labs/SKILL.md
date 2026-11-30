---
name: yoink-labs
description: What Yoink Labs is and how every Yoink Labs app plugs into the shared stack (Cloudflare Workers/D1/R2/KV/Queues, the shared Clerk app, Resend, Sentry, PostHog), how each app is priced (free unless its brief says paid), and how iOS builds ship (push to main = TestFlight). Read before adding a backend, auth, email, analytics, payments, pricing, secrets, a deploy, a TestFlight build, or anything that costs money.
---

# Yoink Labs

Yoink Labs (GitHub org `yoink-labs`, site https://yoinklabs.dev) is arul
(GitHub `arul28`) and Harris building a portfolio of small apps, mostly iOS
utilities. Most are free (see Pricing). This file is the same in every Yoink Labs repo (synced from
`yoink-labs/.github`); keep it generic and put app-specific detail in that repo's README.

## Product rule

- Pick categories where people already pay. Wanderlog is the model.
- In paid apps, premium features are **software locks**: things that cost us
  nothing to serve. Avoid features whose cost grows per user (paid APIs, AI calls on our
  bill, live data feeds) unless the user's own subscription or device pays.
- Never invent numbers: no made-up ratings, user counts, prices, revenue or
  testimonials, in the app, the site or the docs.
- Legal pages (privacy, terms) stay drafts until a human approves them.
- There is no admin role and no staff area. Every account is a normal user.
  The team changes published content by changing code or data and pushing.
  (App-specific exception: yoink-lab-web has a private Clerk capability for
  the Ledger running-cost editor. Don't copy it to other apps.)

## Pricing / monetization

**Each app's price is decided in that app's brief or README, not here. Follow
it and don't ask.** If the brief says free, build it free: no StoreKit, no
paywall, no trial, no unlock, no "Pro" tier. Don't propose one either. Use
StoreKit 2 (and RevenueCat) **only** when the app's brief says the app is
paid, and then build exactly the model the brief describes. A tip jar (StoreKit 2
consumables that unlock nothing) exists only where the app already has one.
Don't add one unasked. Never invent a price. If a brief truly says nothing,
build the app free and write "pricing: not decided" in the PR. Don't stop to ask.

| App | Pricing (from the repo) | Source |
|---|---|---|
| Grain | **Free.** No trial, no purchase, no StoreKit, no paywall, no ads | arul, 2026-11-29; `docs/SPEC.md` §12 |
| Split | Free with nothing locked. Optional StoreKit 2 tips (`dev.yoinklabs.split.tip.*`) unlock nothing | `README.md` "Tip the devs" |
| Wanderer | Free. No paywall, Pro tier or subscription. Optional StoreKit 2 tip jar that unlocks nothing | `README.md` |
| Flashback | Free, no paywall, no Pro tier. Optional StoreKit 2 tips (`dev.yoinklabs.flashback.tip.*`) unlock nothing | `README.md`, `docs/SPEC.md` |
| Clicker | README says: StoreKit 2 subscription, premium features as software locks. Price: see the repo brief | `README.md` |
| Sweep | README says: StoreKit 2 subscription, premium features as software locks. Price: see the repo brief | `README.md` |
| Receipts | See the repo brief | none found |
| yoink-lab-web | Website, not an app. Tips are described in `docs/tips.md` | `docs/tips.md` |

When an app's pricing changes, update its brief and this table in the same PR
(edit the canonical copy in `yoink-labs/.github`).

## Cost rule

Zero infrastructure cost until there is traction. Everything runs on free
tiers. Do not create paid resources, enable paid plans or add a paid API.
If a free limit is about to be hit, say so and stop; arul decides.
The first expected paid step is Cloudflare Workers Paid ($5/mo) if the 10 ms
CPU-per-request limit is exceeded (see yoink-lab-web `docs/MIGRATION.md`).

## Shared accounts (one per provider, all named "Yoink Labs")

| Job | Service | Notes |
| --- | --- | --- |
| Backend API, web apps | Cloudflare Workers | account `2bc9c3c136a62ea9dcbddaa6f59edca4`, zone `yoinklabs.dev` |
| Database | Cloudflare D1 | one database per app |
| Files / media | Cloudflare R2 | one bucket per purpose per app; keep buckets private, serve through the Worker |
| Rate limits, small cache | Cloudflare KV | per app |
| Background jobs | Cloudflare Queues | per app |
| Sign-in | Clerk, shared app "Yoink Labs" (`app_3Lt7t81PyHTTMtIsxbptC675uqs`), production instance `ins_3Lt7xKsnFA9BxgJD0u433Ub0RLZ`, frontend API `https://clerk.yoinklabs.dev` | one Yoink Labs account per person across every app |
| Transactional email | Resend, domain `yoinklabs.dev` verified | |
| Errors | Sentry org `yoink-labs` (free Developer plan) | one project per app, errors only |
| Product analytics | PostHog org "Yoink Labs" (free) | one project per app; no autocapture/replay, no cookies |
| In-app purchases | StoreKit 2 (RevenueCat only if a paid app's brief asks for it) | **only for apps whose brief says paid**, plus existing tip jars. See Pricing |
| Code, CI | GitHub org `yoink-labs` (Free plan); GitHub Actions. iOS TestFlight builds run on the Mac Studio self-hosted runner | see TestFlight below |

Never change the shared Clerk instance's SSO providers, Apple/Google sign-in
or native-app settings without arul. Never mix Clerk development and
production keys. Do not enable PostHog in production until the privacy page
covers it.

## How a new app plugs in

1. **Worker.** One Worker per app backend, on a subdomain of `yoinklabs.dev`
   (custom-domain route). Existing: `yoink-lab-web` serves `yoinklabs.dev`;
   `wanderer-api` serves `api.yoinklabs.dev`. New apps pick their own
   subdomain (e.g. `<app>.yoinklabs.dev` or `<app>-api.yoinklabs.dev`).
2. **Resources, named after the app:** D1 `<app>`, R2 `<app>-media` (and
   `<app>-<purpose>` for anything else), KV and Queues `<app>-<purpose>`.
   Pin resource ids in the Worker config once created so a rename can't
   create a second, empty resource.
3. **Auth.** Use the shared Clerk app. Native apps get their own native
   application/bundle id and callback inside the same production instance
   (added by arul). The Worker verifies Clerk session JWTs itself
   (RS256 via JWKS, or networkless with `CLERK_JWT_KEY`) and checks
   `CLERK_AUTHORIZED_PARTIES`. Map Clerk `sub` to an internal id.
4. **Authorization is server code.** D1 has no row-level security; the Worker
   is the security boundary. Browsers and apps never talk to D1 directly.
5. **Sentry project and PostHog project** per app, created when the app is
   ready for them; both stay off when their key/DSN is empty.
6. **Email** through Resend from a sender on `yoinklabs.dev`. yoinklabs.dev
   has no inbox; replies and internal notifications go to
   `operations@undrift.dev`.
7. **iOS apps**: SwiftUI, XcodeGen (`project.yml` is the source of truth;
   don't hand-edit the generated `.xcodeproj`), Apple team `64PUT29XZ8`.
   Only publishable values (API URL, Clerk publishable key) go in committed
   `.xcconfig`; local overrides in gitignored `*.local.xcconfig`. New apps
   start from `yoink-labs/ios-app-template` via `new-yoink-app.sh`; TestFlight
   is then automatic (see below).

## Secrets

Values never go in the repo, in chat, in logs or in commit messages. They live
in three places:

- **ADE project secrets** (`ade secrets list --text` shows names only). Agents
  read one with `ade secrets get NAME --text` only inside a command, e.g.
  `CLOUDFLARE_API_TOKEN="$(ade secrets get CLOUDFLARE_API_TOKEN --text)" npx wrangler deploy`.
  Never print it. If one is missing, use `ade secrets request NAME --reason "..."`;
  never ask a person to paste a secret into chat.
- **Worker secrets** (Cloudflare dashboard → Worker → Variables and Secrets,
  or `wrangler secret put`). Local dev uses gitignored `.dev.vars`.
- **Workers Builds build variables** for anything inlined at build time
  (`NEXT_PUBLIC_*`).

Shared Yoink stack secret names (same values in every app's ADE project):

| Name | What it is |
| --- | --- |
| `CLOUDFLARE_ACCOUNT_ID` | Yoink Labs Cloudflare account id |
| `CLOUDFLARE_API_TOKEN` | Cloudflare API token for wrangler/cf (Workers, D1, R2, KV, Queues) |
| `CLERK_SECRET_KEY` | Clerk production secret key (server only, never `NEXT_PUBLIC_`) |
| `CLERK_JWT_KEY` | Clerk production PEM public key for networkless JWT verification |
| `NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY` | Clerk production publishable key (public; safe in client builds) |
| `RESEND_FULL_ACCESS_KEY` | Resend full-access API key for the Yoink Labs team. Inside a Worker the Resend key is the secret `RESEND_API_KEY` (yoink-lab-web and Wanderer both use that name) |
| `EMAIL_FROM` | Verified Resend sender on yoinklabs.dev |
| `NEXT_PUBLIC_POSTHOG_HOST` | PostHog ingest host (US cloud) |

Per-app secret names (different value per app, never copied between apps):
`SENTRY_DSN`, `NEXT_PUBLIC_POSTHOG_KEY` (or the app's PostHog project key),
`NEXT_PUBLIC_SITE_URL` / the app's public URL, app-specific salts and signing secrets (e.g. `NOMINATION_IP_SALT`,
`MEDIA_SIGNING_SECRET`), Resend audience ids, bundle ids.

## Deploy

- Production from the start: deploy to the real account and domain, not a
  throwaway sandbox.
- yoink-lab-web: Cloudflare Workers Builds deploys every push to `main`
  (`npm run build`, then `npx cf deploy --prebuilt`). Other branches build
  only. GitHub Actions run checks only and hold no deploy credentials.
  Merge to deploy; don't deploy from a laptop.
- The Cloudflare GitHub app is installed on all `yoink-labs` repos, so new
  app Workers should use a Workers Builds trigger on `main` the same way.
  (Wanderer's `worker/` is currently deployed with `npx wrangler deploy`.)
- D1 schema changes are numbered SQL files in the app's `migrations/`,
  applied with `wrangler d1 migrations apply <db> --remote` before the deploy
  that needs them.
- iOS: push to `main` makes a TestFlight build automatically (next section).
  Xcode Cloud is not used; leave it off so builds don't double up.

## TestFlight (iOS builds)

**Push to `main` = a new TestFlight build.** No buttons, no Xcode Cloud, no
manual build-number bumps.

How it works:

- Every iOS repo has `.github/workflows/testflight.yml`, a 10-line caller of
  the shared workflow in `yoink-labs/.github`. The job runs on arul's Mac
  Studio (self-hosted GitHub Actions runner, label `yoink-ios`), so it costs
  nothing.
- The pipeline finds the project, scheme, bundle id, team and version by
  itself (it runs `xcodegen generate` when `project.yml` exists), then looks up
  the App Store Connect app by bundle id.
- **Build number:** CI sets it to one above the highest build already in App
  Store Connect for that app (or above the committed `CURRENT_PROJECT_VERSION`,
  whichever is higher). It is stamped at archive time and **not committed**, so
  never bump `CURRENT_PROJECT_VERSION` by hand and never expect CI to push a
  commit.
- **Version:** `MARKETING_VERSION` in `project.yml` is never changed by CI.
  Change it by hand only when you want a new version. A new version means a
  full TestFlight beta review for external testers (often about a day). Builds
  of a version Apple has already approved usually don't need a full review,
  but Apple doesn't promise that.
- After upload and processing, the build goes to **Yoink Internal** (internal,
  every build, available right away) and **Public Beta** (external). For the
  external group, the pipeline submits the build for **TestFlight beta review**,
  which is not App Store review. Missing groups are created automatically.
  "What to Test" is filled from the commit message.
- The pipeline never submits anything for App Store (production) review.
  Don't add that.
- The external step only warns and doesn't fail the job when Apple refuses
  it. Common reasons: another build of the same version is still waiting for
  beta review (only one can be in review at a time), the limit of 6 beta-review
  submissions per 24 hours was hit, or the app's Beta App Review contact info
  is missing. Internal testers still get the build.

Controls:

- `[skip testflight]` in the commit message skips that push. Changes that
  only touch docs, `web/`, `worker/`, `cli/`, `.agents/` or `*.md` don't build.
- **Actions → TestFlight → Run workflow** builds on demand.
- Optional inputs in the caller (`with:`): `scheme`, `external: false`,
  `internal_group`, `external_group`. Leave them unset unless you have to.

Credentials (never in git, chat or GitHub secrets):

- The App Store Connect API key (Undrift LLC team `64PUT29XZ8`, Admin role)
  lives only on the Mac Studio at
  `~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8`. Its key id and issuer
  id are in `~/.yoink-ci/asc.env` (mode 600). Check it with `ls`, never `cat`.
  The yoink-labs org is on GitHub Free, where org secrets don't reach private
  repos, so the design uses no GitHub secrets.
- Signing is Xcode automatic signing with that key
  (`-allowProvisioningUpdates`). No certificates or profiles are committed.
- The key is `QUC787P3AH` ("Yoink ADE Admin", Admin) with issuer
  `50bc5a89-eed6-447b-9d44-7f35e6c8fea7`. The backup Admin key is
  `2WQU7C7456` ("Wanderer CI Admin"). Always pass the key id, issuer id and
  key path explicitly. The `asc` CLI's default profile `ade` is arul's
  personal-team key (WRRA7YU7RA), which can't see any Yoink app. Using it by
  accident makes it look as if the Yoink key doesn't work.

New app checklist:

1. Create the repo with `yoink-labs/.github` `scripts/new-yoink-app.sh <Name>
   [bundle.id]`. It starts from `yoink-labs/ios-app-template`, which already has
   the caller, this skill, XcodeGen config and
   `ITSAppUsesNonExemptEncryption = NO`.
2. The one step Apple has no API for: create the app record in App Store
   Connect (Apps → + → New App) with that bundle id. Then run
   `new-yoink-app.sh --review-info-only <bundle.id> <Name>`.
3. Push to `main`.

If a build fails, check the job log in GitHub Actions first. Then check the
App Store Connect email to operations@undrift.dev for ITMS errors.

## Who owns what

Michael Scott (arul's Yoink Labs bot) handles every Yoink Labs repo. The
one-bot-per-app agents (Wanderer Worker, Receipts, Clicker, Sweep) were
retired on 2026-11-29. Repos: `yoink-lab-web` (yoinklabs.dev), `Wanderer`,
`split`, `flashback`, `grain`, `receipts`, `clicker`, `sweep`.

Humans: arul (owner, all accounts) and Harris (partner).

<!-- Canonical copy: yoink-labs/.github skills/yoink-labs/SKILL.md. Don't edit
per repo; yoink-labs/.github scripts/retrofit.sh syncs every repo. -->
