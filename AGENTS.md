# AGENTS.md — Hub Ball

Single source of truth for **Hub Ball** (`/Users/sfrancoe/Projects/Hub Ball`), a native Swift 6 / SwiftUI iPhone & iPad app covering MLB, NBA, NFL, and NHL (124 teams), paired with a zero-dependency Node.js static-file collector backend.

## Architecture

- **iOS/iPadOS App (`ios/Hub Ball/`):** Swift 6 (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`), SwiftUI, Observation, Foundation. Entry point: `HubBallApp.swift` -> `NBA/FourSportRoot.swift` -> `NBA/NBALabRoot.swift` (iPhone shell or `NBA/LabPadWorkspace.swift` on iPad).
- **Static Screen Collector (`backend/collector/`):** Always-on DigitalOcean Droplet Node.js service (`static/collector.mjs`, `static/screens.mjs`) that fetches BALLDONTLIE data within rate limits and writes static per-screen JSON files served behind Cloudflare CDN. Rule zero: **never hide data because it is old** — render cache-first (stale-while-revalidate) and display real age.
- **Social Collector (`backend/x-collector/`):** Paced Droplet social collector (transitioning to commercial-safe Bluesky inline posts + curated "See more on X" links for public App Store release).
- **Private Local Configs (`config/local/`):** Gitignored directory containing `production.xcconfig`, `feed.xcconfig`, and `.env`. Never commit secrets or private feed origins.

## Core Rules

1. **No unapproved dependencies:** Keep the iOS app native Apple frameworks only (SwiftUI, StoreKit 2, WidgetKit, ActivityKit, SafariServices, etc.) and keep `backend/collector/` zero-dependency Node.js ESM.
2. **Single source of truth:** All development, testing, and releases happen in `/Users/sfrancoe/Projects/Hub Ball` on `main`. Do not create long-lived sibling worktrees or commit `dist/`.
3. **Never make paid API calls in tests:** Unit and UI tests must use local fixtures (`HUB_UNIT_TESTS=1`, `NBA_UI_OFFLINE=1`, or loopback HTTP fixtures).
4. **Release discipline:** Keep `config/hub-ball-release.json` and both Xcode configurations (`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`) in sync. Validate with `python3 scripts/check_hub_ball_release.py` and `python3 scripts/app_store_preflight.py` before any TestFlight or App Store upload.
5. **Commercial App Store compliance:** Public App Store builds must use IP-safe custom team crests (no unlicensed official league logos), commercial-safe data/news/social sources, StoreKit 2 monetization with visible Privacy Policy & Terms links, and a complete `PrivacyInfo.xcprivacy` manifest (`UserDefaults` CA92.1 + `FileTimestamp` C617.1).

## Verification Commands

```bash
xcodebuild -project 'ios/Hub Ball/Hub Ball.xcodeproj' -scheme 'Hub Ball' \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build-for-testing
python3 scripts/test_hub_ball.py
(cd backend/collector && node --test static/test.mjs static/check.test.mjs)
(cd backend/x-collector && python3 -m unittest discover -s . -p "test_*.py")
```
