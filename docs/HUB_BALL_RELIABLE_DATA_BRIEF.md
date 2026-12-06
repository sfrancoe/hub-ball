# Brief: Reliable, instant data for four-sport Hub Ball

Written 2026-11-20 for the Codex agent working in
`/Users/sfrancoe/Projects/Hub Ball NBA Prototype`. This brief **replaces** the
current direction in `HANDOFF.md` / `PROJECT_HANDOFF.md` for the data service.
Read it fully before doing anything.

## The goal (Scott's words, restated)

Every screen, for all four sports, shows data instantly — for 50 external
TestFlight testers now, and for paying App Store users after that. "Missing
data" on any screen is the failure we are fixing.

## Why the current design keeps showing missing data

1. **The service is off most of the time.** The Netlify database costs ~7,200
   credits/month if always on (see `docs/FOUR_SPORT_RELEASE_PLAN.md`), so every
   test is a short paid window with kill switches. When the window closes, every
   route returns 404. Testers cannot use an app whose backend is usually off.
2. **Data is deleted at read time when it ages.** `usableUntil` is a hard gate:
   - Server: `lab-stats/lib/sport-reader.mjs` returns 503 "Dataset unavailable"
     via `usableProfileInput` (`lab-stats/lib/profiles.mjs`) once `usableUntil`
     passes. Scoreboards are usable for only 300 s.
   - App: `ios/Hub Ball/Hub Ball/NBA/HubStatsTransport.swift`, `receipt()`
     throws `LabStatsError.unavailable` when `now() >= usableUntil` — even for
     the copy saved on disk.
   So a refresh that is a few minutes late produces a blank screen instead of
   slightly older data.
3. **Reads are not instant.** Each section is a separate request through a
   Netlify Function and storage with a 10-second CDN cache. The app goes to the
   network first instead of showing what it already has.
4. **Scope competes with what users see.** Preloading career histories for every
   player (11,148 jobs) competes with scores and schedules for the provider
   request budget, and the six-hour readiness check blocks on it.

## New direction

### Rule zero
**Never hide data because it is old.** Show the last good data with an
"Updated N min ago" label. Staleness is a label, never a reason to blank a
screen. The only reason to show "unavailable" is that we have never had the
data at all.

### Architecture: collector + static files
- **Collector:** one always-on, fixed-price server (the DigitalOcean $12/month
  Basic Droplet already rehearsed in `dist/four-sport-portable-origin`, commits
  `2e3bb8cbe`..`7f7ebc369`). It holds the BALLDONTLIE keys, calls BALLDONTLIE on
  a schedule within the existing 600 requests/minute ceiling, and is the only
  thing that ever talks to the provider. A local database or files on that server
  are fine for its own bookkeeping.
- **Output:** the collector writes **one JSON file per screen**, already shaped
  for that screen. Example layout (adjust as needed, keep it per-screen):
  - `v1/{sport}/teams/{id}/home.json` — schedule + today's score + standings
    row + leaders
  - `v1/{sport}/teams/{id}/players.json` — roster + current stats
  - `v1/{sport}/standings.json`, `v1/{sport}/scoreboard/{date}.json`
  - `v1/{sport}/games/{id}/box.json` (recent games)
  - `v1/{sport}/players/{id}/career-{phase}.json` (written when first requested
    or on a slow background schedule — not a launch blocker)
  Every file carries `generatedAt` and the source fetch time. A file is replaced
  only by a newer valid file; it is never deleted because it aged.
- **Delivery:** static files on a CDN (Cloudflare in front of the Droplet, or R2
  with Cloudflare, or similar). Phones read files only. No database and no
  function in the read path. Use `ETag`/`Cache-Control` so the CDN absorbs load;
  short CDN TTL for live score files (~15–30 s), longer for others.
- **Netlify:** keep it for the existing web stories. It is no longer required
  for the app's data. Do not spend more Netlify credits on the old data service.

### Refresh targets (replace all existing pass/fail gates with these)
| Data | Target age during normal operation |
| --- | --- |
| Live scores during a game | under 2 minutes |
| Today's schedule / scoreboard, not live | under 15 minutes |
| Standings, rosters, current season stats | under 1 hour |
| Recent box scores (14 days) | final box within 30 minutes of game end |
| Career histories | on demand; cached for days |

### App changes
- **Cache-first:** render the saved file immediately, then refresh in the
  background (stale-while-revalidate). Remove the `usableUntil` gate from
  rendering decisions in `HubStatsTransport.swift` and its callers; keep the
  dates only to drive the "Updated …" label and a stale badge.
- **One request per screen** using the per-screen files above.
- **Prefetch** favorite teams' files at launch and with `BGAppRefreshTask`.
- Career history: show a loading state, or "Not available yet" if the file
  doesn't exist. Never block the profile on it.
- Keep the existing original app identity `com.sfrancoe.HubBall` and the
  migration of existing MLB favorites.

## Delete or stop extending
Do not add more of these; remove them from the release path once the new
design passes the soak test:
- Paid-window machinery: billing meters, credit stops, shutdown jobs, signed
  approval windows, `beta-window`, `beta-controller`, `beta-meter`,
  `beta-shutdown`, deadline guards.
- Six-hour full-catalog readiness and the career quarantine/recovery
  accounting work from the old `HANDOFF.md` next steps.
- Per-step evidence receipts for local work. Keep normal test logs.

## Acceptance tests (what "done" means)
1. **Collector outage test:** stop the collector for 60 minutes. Every screen in
   all four sports still shows content, labeled with its real age. Restart; it
   catches up without manual steps.
2. **Speed:** with a warm cache, every screen shows content in under 1 second
   on an iPhone. Cold (fresh install, cellular), under 2 seconds.
3. **Freshness:** over a 72-hour soak covering game days in all active sports,
   the refresh targets above are met at least 99% of the time, measured by a
   simple checker that reads the published files.
4. **No blanks:** across the soak, zero screens show an empty state for data
   the collector has ever successfully published.
5. **Load:** a read load test against the CDN at 10,000-user peak levels (the
   existing model: ~725 reads/second) succeeds with no collector involvement.
6. **Cost:** a month-to-date bill projection under ~$200/month total including
   BALLDONTLIE subscriptions.

## Order of work
1. Commit or back up all uncommitted prototype work and `dist/` worktrees on a
   branch. Do not touch canonical `main` (`/Users/sfrancoe/Projects/Hub Ball`);
   it auto-deploys to production and is 511 commits behind its recorded remote.
2. Build the collector and per-screen file writer locally against fixtures;
   then against BALLDONTLIE with Scott's approval for the hosting account.
3. Change the app to cache-first, no-expiry rendering and per-screen files.
4. Run acceptance tests 1–5 on a private build (Scott + 2–3 family phones).
5. Prepare external TestFlight (see below) once Scott approves.

## Decisions reserved for Scott — ask, don't assume
- Creating the hosting account and any recurring charge (Droplet, Cloudflare,
  BALLDONTLIE plan changes).
- Any TestFlight upload, Beta App Review submission, tester group change, or
  App Store submission.
- Anything that merges to canonical `main`.
- Business items Scott handles himself: written confirmation from BALLDONTLIE
  that caching and redistributing data in a paid app is allowed; rights to use
  league/team names and logos; MLB Stats API commercial terms for the original
  baseball data; paid vs. subscription; Apple Paid Apps agreement, tax and
  banking.

Local implementation and local tests in the prototype do **not** need
per-step approval. Just do them and report results.

## External TestFlight checklist (after acceptance passes)
- New dedicated external group for ~50 testers. Do not reuse the 35-person
  Family group or its public link unless Scott says so.
- Rewrite Beta App Review notes and What to Test for four sports (current text
  describes baseball only).
- Collector and CDN running continuously from review submission onward, with an
  uptime/freshness alert going to Scott's phone.

## How to report back
Short updates: what changed, which acceptance tests pass, what's blocking, what
needs Scott's decision. No invented percentages or ETAs.
