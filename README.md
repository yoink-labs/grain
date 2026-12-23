# Grain

A premium RAW film-look camera for iPhone (and iPhone Duo) from Yoink Labs.

Point, shoot, pick a style. Grain captures single-frame Bayer RAW (or ProRAW where it helps), skips Apple's computational look, and develops every shot with its own looks: **Cream**, **Punch** and **Night**. For people who want more, simple sliders (tone, color, texture) and a few extra toggles.

- Product brief: [docs/PRODUCT_BRIEF.md](docs/PRODUCT_BRIEF.md)
- Research: [docs/RESEARCH.md](docs/RESEARCH.md)
- MVP: [docs/MVP.md](docs/MVP.md)
- Spec / architecture / plan (written by the scoping agent): `docs/SPEC.md`, `docs/ARCHITECTURE.md`, `docs/PLAN.md`
- Yoink Labs guide: [.agents/skills/yoink-labs/SKILL.md](.agents/skills/yoink-labs/SKILL.md)

Business model: free. No trial, no in-app purchase, no ads, no backend, zero infra cost. Crash reporting via Sentry (free plan).

## Development

Requirements: Xcode 27.2+, XcodeGen (`brew install xcodegen`).

```bash
scripts/fetch-fixtures.sh            # download test RAWs (gitignored, sha256-pinned; see Fixtures/README.md)
scripts/bootstrap.sh                 # generate Camera.xcodeproj from project.yml
swift test --package-path Packages/DevelopKit   # look + pipeline + library tests (macOS)
scripts/render-looks.sh              # re-render docs/look-tests/ and run fixture checks
```

- `Packages/DevelopKit`: shared pipeline (DevelopCore look math, DevelopKit Core Image develop, CaptureKit capture + library, `look-render` CLI).
- `App/`: the iOS app (target `CameraApp`). In the Simulator it uses the mock camera (Debug builds bundle three fixture DNGs).
- Renaming the product: change `APP_DISPLAY_NAME` in `Config/Brand.xcconfig`. Nothing else holds the name.
- Look tests: `docs/look-tests/README.md`. Layout screenshots: `docs/layout/`.

## License

Open source under the [MIT License](LICENSE). Three sample photos in
`docs/look-tests/` are CC BY-SA 4.0 instead; their credits are in
[`Fixtures/README.md`](Fixtures/README.md#licenses).
