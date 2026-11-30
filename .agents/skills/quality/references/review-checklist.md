# Review checklist — Yoink bug classes

Severity: **Blocker** = data loss, a security or privacy hole, a crash on a
main path, money handled wrong, or a paid resource created. **High** = a main
feature broken for some users or states. **Medium** = a real bug on a side
path, or debt that will cause one. **Low** = small correctness or clarity
issue.

## Track A — Correctness & security

### Swift / iOS

- **Concurrency:** UI state mutated off the main actor; `@MainActor` missing on
  a view model; a `Task` that outlives its view and writes back; data races the
  Swift 6 checker would flag; blocking work (image decode, file IO, Core Image
  render) on the main thread.
- **Lifecycle:** retain cycles in closures (`[weak self]` where the closure is
  stored); observers, timers or capture sessions not stopped on disappear or
  background; work that does not survive backgrounding and foregrounding.
- **Permissions:** every state handled for camera, photos (including
  *limited*), microphone, location, notifications: not determined, denied,
  restricted, limited. The denied state explains and links to Settings, and
  never shows an empty screen as if there were no data.
- **Optionals and errors:** force unwraps and `try!` on anything that can fail
  at runtime; `try?` that swallows an error the user should see.
- **Capture / media:** session configuration on a background queue; format and
  device support checked before use (RAW, ProRAW, lenses differ per model);
  memory on full-resolution images (no unbounded buffers); color space and
  orientation preserved on save; metadata kept or stripped on purpose.
- **StoreKit 2:** transactions verified and `finish()`ed; `Transaction.updates`
  observed from launch; entitlements derived from current entitlements, not a
  stored flag alone; restore works; trial and price come from StoreKit, never
  hard-coded or invented.
- **Layout:** small and large phones, any special device the app targets (e.g.
  iPhone Duo), rotation if supported, Dynamic Type, dark mode, VoiceOver labels
  on controls.
- **Config:** no secret in a committed `.xcconfig`, plist or source file; only
  publishable values (API URL, Clerk publishable key).

### Worker / backend (Cloudflare)

- **Authorization is server code:** every route checks the caller (Clerk JWT
  verified, `CLERK_AUTHORIZED_PARTIES` checked) and their access to the exact
  row. No route trusts an id from the client.
- **D1:** parameterized queries only; migrations additive and numbered; the
  repo's migration guard passes; reads and writes that must be atomic use a
  batch.
- **Cost:** no new paid resource, plan or API; no per-request work that can
  blow the free tier (CPU per request, unbounded fan-out, R2 class-A ops in a
  loop). If a free limit could be hit, say so in the summary.
- **Secrets:** read from bindings, never logged, never returned in a response
  or error message.

### Web

- Server/client boundary: no secret in a `NEXT_PUBLIC_*` value or client
  bundle; no PostHog in production until the privacy page covers it; legal
  pages stay drafts.
- Forms validate on the server too; errors show a retry, never a false empty
  state.

### All stacks

- Never invent numbers (ratings, counts, prices, testimonials) in UI or copy.
- No trademarked third-party names in product copy (e.g. film stock names in
  Grain).
- New failure paths report: Sentry capture or a log line, except expected
  outcomes (user cancel, offline), which the summary names.
- Cross-surface contract: when a Worker response changes, every client (iOS,
  web, CLI) still decodes it; when a client sends something new, the Worker
  accepts and validates it.

## Track B — Maintainability

1. **Structural simplification** — the smallest shape that does the job; delete
   what the change made dead.
2. **File size** — a file passing ~600 lines (Swift) or ~800 (TS) that this
   lane grew is a finding; split by responsibility.
3. **No spaghetti** — no new cross-feature reach-ins; dependencies flow one way.
4. **Design over acceptance** — don't just make it work; make it the obvious
   design a newcomer would expect.
5. **Direct code** — no needless indirection, wrappers, flags or protocols with
   one conformer added "for later".
6. **Clear types and boundaries** — model state as enums, not loose bools; no
   `Any` / `any` leaks across module boundaries.
7. **One canonical home** — the same logic is not written twice; UI reuses the
   app's existing components, colors and type styles.
