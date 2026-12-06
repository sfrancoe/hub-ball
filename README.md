# Hub Ball

**Four sports. One daily ritual.**

Hub Ball is a native Swift 6 / SwiftUI iPhone and iPad sports companion for **MLB, NBA, NFL, and NHL** (124 teams), backed by an always-on static screen-file collector.

## Repository Layout

```
ios/Hub Ball/             Native SwiftUI iPhone & iPad app + HubBallTests + LargeTextUITests
backend/collector/        Zero-dependency Node.js Droplet static screen-file collector (BALLDONTLIE -> CDN)
backend/x-collector/      Droplet social feed collector (scheduled refresh + tests)
config/                   Four-sport team registries, news sources, and hub-ball-release.json
config/local/             Gitignored local private configs (.xcconfig, .env)
scripts/                  Build, test, generator, verification, and App Store preflight scripts
app-store/                App Store Connect metadata and icon archives
privacy/                  Privacy policy page
docs/                     Product & architecture docs
```

## Quick Verification

```bash
# 1. Build iOS app + tests
xcodebuild -project 'ios/Hub Ball/Hub Ball.xcodeproj' -scheme 'Hub Ball' \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build-for-testing

# 2. Run native Swift Testing suite
python3 scripts/test_hub_ball.py

# 3. Run backend static collector tests
(cd backend/collector && node --test static/test.mjs static/check.test.mjs)

# 4. Run social collector tests
(cd backend/x-collector && python3 -m unittest discover -s . -p "test_*.py")
```

> Legacy MLB 1.x website & Boston baseball stories were archived to `/Users/sfrancoe/Projects/Backups/hub-ball-legacy-web` on 2026-12-06.
