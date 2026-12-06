# Lab X snapshots

All 30 NBA teams have their own public Autumn Lane List in `config/nba-teams.json`.
The IDs were matched to the account's named team Lists on November 8, 2026.
`config/nba-x.json` retains the shared official-team List as a fallback if a team
List is ever unconfigured. This is private research only; the snapshots themselves are
public on `lab-data/nba-x`. Keep the unofficial-source gate in
place and replace the source with a permitted one before a store release.

## Droplet publisher

The existing Hub Ball Droplet runs `hub-ball-x.timer` every five minutes. It launches
`droplet.py` as the separate `hub-ball-x` service user. Its writable state is in
`/var/lib/hub-ball-x`. The Mac launch agent is disabled. The four-sport stats
collector and the Mac phone-alert job are independent.

The scheduler reserves at most one distinct X list per slot and 24 attempts per
rolling two hours. A rate limit preserves the last good data and delays the next
request according to Retry-After (30 minutes by default). A single MLB clubs
request can refresh several teams.

The server validates all 124 snapshots and atomically replaces each changed team file and the
combined `public/teams.json` bundle. Build 145 reads each team directly through
Cloudflare at `x/data/<sport>/<ABBR>/x-feed.json` under the beta feed prefix.
Build 144 reads the GitHub mirror. The **Publish
Droplet X feeds** workflow on GitHub main requests a check every ten minutes and can also
be dispatched manually. It validates team identities and timestamps before
committing newer feeds to `lab-data/nba-x`. GitHub schedule and CDN delays can
add time between collection and a phone seeing the update. The Droplet has no
GitHub write credentials. The read-only source address is held in the
`HUB_X_SNAPSHOT_URL` Actions secret.

Inspect the host with `systemctl list-timers hub-ball-x.timer` and
`journalctl -u hub-ball-x.service`. For a rollback, stop the Droplet timer,
wait for the active unit to finish, and pause the mirror. Transfer the latest
team files and scheduler state, including reservations and next-request time,
to the replacement writer before starting it. Keep one writer active.

Public ESPN scoreboards identify both teams from 30 minutes before a game until
three hours after its final play. When a final play time is unavailable, a recent
live-to-final observation can anchor the window. Kickoff and the first postgame
check take priority, with finals first. NBA and NFL teams are usually eligible
every 15 minutes in a game window and every two hours outside it. The Celtics,
Nets, Knicks, 76ers, Bills, Patriots, Giants, Jets, Eagles and Steelers are eligible
after 10 minutes in a game window or one hour outside it. Their time in the queue
counts double when ranking them against other teams in the same tier.

NHL lists are eligible every 15 minutes during confirmed live games and once
per 12 hours otherwise. They share the existing request limits. MLB lists are
eligible once per 24 hours from November through February outside an active game
window. A single check still serves the shared MLB clubs list. Once due, those NHL
and MLB checks rank behind game transitions and ahead of routine game-window
checks. Every sixth slot favors an eligible background list on the regular
rotation. Actual intervals depend on concurrent games, source availability and
rate limits.

The live scheduler state is `/var/lib/hub-ball-x/scheduler.json`. It retains game
windows, reservations, cooldown, per-team check times, newest matching posts
and readback observations. Readback uses the same GitHub URLs as build 144.
Run `python3 -m unittest discover -s scripts/nba_x` for the offline checks.
The older **Refresh four-sport Lab X feeds** workflow stays disabled.

## Other Lab leagues

NFL/NHL reuse this builder and the same guarded, private-Lab source adapter.
Reviewed public List IDs are in `config/lab-x-lists.json`; apply them offline with
`python3 scripts/sync_lab_x_lists.py`. Registry regeneration also reapplies this
manifest, so refreshing teams/divisions does not erase their List mappings.
Unlisted teams make no X requests. Empty Lists keep honest empty states.

Generate isolated snapshots for review without publishing:

```sh
HUB_LAB_ALLOW_UNOFFICIAL_X=1 python3 scripts/nba_x/build.py --sport nfl --all --data-dir dist/other-league-x/data/nfl
HUB_LAB_ALLOW_UNOFFICIAL_X=1 python3 scripts/nba_x/build.py --sport nhl --all --data-dir dist/other-league-x/data/nhl
```

The new snapshot payloads carry `sport`, `team_id`, and `source_url`; the app checks
all three for NFL/NHL because ESPN team IDs overlap across sports. Target URLs use
`lab-data/nba-x/data/nfl/<ABBR>/x-feed.json` and `data/nhl/<ABBR>/x-feed.json` on the
same existing branch. All 32 NFL teams and all 32 NHL teams are published and included
in the shared Droplet scheduler. Florida and Los Angeles use populated replacement
Lists; the other 19 previously missing NHL teams use reviewed team media Lists.
All 32 app URLs were verified on November 11, 2026, with 740 recent posts.
See [NHL X coverage](../../docs/nba/NHL_X_COVERAGE.md) for source ownership,
verification evidence and the shared-surname relevance correction.
NHL and NFL roster terms use BALLDONTLIE; NBA retains its existing roster source.
NFL has 651 verified recent posts across all 32 feeds. See [NFL X coverage](../../docs/nba/NFL_X_COVERAGE.md) for sources, browser bootstrap provenance and full-name matching.
NFL roster matching requires full player names; bare surnames can refer to players
on other teams or ordinary words such as Likely.
Exit code 75 means rate limited:
the job skips all remaining sports, preserves good snapshots, and still publishes
completed work. Other failures do not prevent an independent league refresh.

The Patriots use the public **New England Patriots beat** List owned by
`@janwillembol` (`1574085879840342016`). X refused to add `@Patriots` to the newly
created Autumn Lane List; that unused List (`2119615816802976217`) remains empty.
The initial eight-post snapshot was captured from the visible public List while
syndication returned HTTP 429. Its provenance is `browser-lab`, and its timestamps
remain the actual observation time. Normal scheduled updates use syndication.

A one-time browser capture can be imported with `--team NE --sport nfl --capture
<path>`. The JSON must contain `source_url` matching the configured public List,
timezone-aware `observed_at`, and `tweets` observed from the DOM (including exact
IDs, text, UTC `created_at`, authors, and observed counts; unknown counts are null).
This mode requires the Lab gate, makes no X request, and never fabricates an empty
feed. Both `browser-lab` and `syndication-lab` are blocked outside Lab builds.

MLB Lab uses this builder and the same branch at data/mlb/ABBR/x-feed.json.
It retains Boston's media List and exact official-account matching from the
shared MLB clubs timeline for the other 29 teams. One request serves those clubs.
Initial copies preserve original timestamps and published-snapshot provenance;
subsequent updates use syndication-lab. MLB source setup lives in mlb.py and the
existing registries. Production MLB workflows and routing remain unchanged.
