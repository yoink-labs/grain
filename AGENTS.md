# Agent guide

This is a Yoink Labs repo. Before touching the backend, auth, email, analytics, payments, pricing, secrets, deploys, TestFlight or anything that could cost money, read [`.agents/skills/yoink-labs/SKILL.md`](.agents/skills/yoink-labs/SKILL.md). Pricing for this app is set in its brief/README; follow it without asking.


## Dev loop

Every lane follows the same loop. Each stage is a skill in `.agents/skills/`
(`.claude/skills` points at the same folder):

`/context` → work → `/quality` → `/test` → `/ship`

- **/context** — lane primer: reads this file, the Yoink Labs skill and only
  the docs for the area the lane touches; reports what is in flight.
- **/quality** — opens the PR first, reviews correctness/security and
  maintainability, fixes every verified finding, harvests CI and review bots.
- **/test** — keeps the suite small and truthful; adds a test only for a
  critical path; checks the Sentry/PostHog rules; harvests again.
- **/ship** — polls, fixes and merges the PR into `main` automatically as soon as checks pass (no human approval step).

**"Run the dev loop"** means: invoke `/quality`, then `/test`, then `/ship`,
in order, without stopping unless there is a real blocker.

**Merging to `main` ships to TestFlight.** The Yoink TestFlight workflow bumps
only the build number, keeps `MARKETING_VERSION`, uploads, and hands the build
to the internal and external groups. Never change `MARKETING_VERSION` or the
build number in a lane, and never submit for App Store review.

Utilities: `/audit` (hunt bugs in what you just did), `/finalize` (full local
CI before a push).
