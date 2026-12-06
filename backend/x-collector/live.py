"""Observe live games through the Lab's existing BALLDONTLIE subscription."""
from __future__ import annotations

import json
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, build_opener
from zoneinfo import ZoneInfo

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
from nfl_bdl import NoRedirect, api_key

# Same provider-to-app identity mapping as BDLParse.teamIDs in the native app.
NBA_TEAM_IDS = dict(enumerate(
    ['1', '2', '17', '30', '4', '5', '6', '7', '8', '9', '10', '11', '12', '13',
     '29', '14', '15', '16', '3', '18', '25', '19', '20', '21', '22', '23', '24',
     '28', '26', '27'], start=1))
START_FIELDS = dict(nba='datetime', nfl='date', nhl='start_time_utc', mlb='date')


def game_page(url: str) -> dict:
    """Bounded retries, no redirects or credential-bearing error output."""
    request = Request(url, headers={'Authorization': api_key(),
                                   'User-Agent': 'HubBallLab/0.1', 'Accept': 'application/json'})
    opener = build_opener(NoRedirect())
    for attempt in range(3):
        try:
            with opener.open(request, timeout=15) as response:
                return json.load(response)
        except HTTPError as exc:
            if exc.code < 500 or attempt == 2:
                raise RuntimeError(f'Game status HTTP {exc.code}') from None
        except (URLError, TimeoutError):
            if attempt == 2:
                raise RuntimeError('Game status request failed') from None
        time.sleep(2 ** attempt)
    raise RuntimeError('Game status request failed')


def games(sport: str, now: datetime) -> list[dict]:
    if sport not in START_FIELDS:
        raise ValueError('Unknown game-status sport')
    # Cover games continuing after midnight, including UTC-dated NFL/MLB games.
    today = now.astimezone(ZoneInfo('America/New_York')).date()
    days = sorted({today - timedelta(days=1), today, now.astimezone(timezone.utc).date()})
    query = [('dates[]', day.isoformat()) for day in days] + [('per_page', '100')]
    rows, cursors = [], set()
    for _ in range(5):
        payload = game_page(f'https://api.balldontlie.io/{sport}/v1/games?' + urlencode(query))
        if not isinstance(payload, dict) or not isinstance(payload.get('data'), list):
            raise ValueError('Invalid game status response')
        rows.extend(payload['data'])
        meta = payload.get('meta') or {}
        if not isinstance(meta, dict):
            raise ValueError('Invalid game status pagination')
        cursor = meta.get('next_cursor')
        if cursor is None:
            return rows
        if not isinstance(cursor, int) or cursor in cursors:
            raise ValueError('Invalid game status pagination')
        cursors.add(cursor)
        query = [pair for pair in query if pair[0] != 'cursor'] + [('cursor', str(cursor))]
    raise ValueError('Game status pagination exceeded limit')


def live_ids(rows: list[dict], sport: str, teams: list[dict], now: datetime) -> set[tuple[str, str]]:
    mapping = NBA_TEAM_IDS if sport == 'nba' else {t['bdlID']: t['id'] for t in teams}
    known = {t['id'] for t in teams}
    live = set()
    for row in rows:
        if not isinstance(row, dict):
            raise ValueError('Invalid game row')
        if row.get('status_state') != 'in_progress' or row.get('postponed'):
            continue
        start = datetime.fromisoformat(row[START_FIELDS[sport]].replace('Z', '+00:00'))
        if start.tzinfo is None or not timedelta(0) <= now - start <= timedelta(hours=12):
            continue
        away = 'visitor_team' if sport in ('nba', 'nfl') else 'away_team'
        for side in ('home_team', away):
            app_id = mapping.get(row[side]['id'])
            if app_id not in known:
                raise ValueError('Unmapped live game team')
            live.add((sport, app_id))
    return live


def live_team_keys(teams: list[dict], now: datetime) -> set[tuple[str, str]]:
    live = set()
    for sport in sorted({t.get('sportID', 'NBA').lower() for t in teams}):
        league = [t for t in teams if t.get('sportID', 'NBA').lower() == sport]
        try:
            found = live_ids(games(sport, now), sport, league, now)
            live.update(found)
            labels = sorted(t['abbreviation'] for t in league if (sport, t['id']) in found)
            print(f'{sport.upper()} live priority: {", ".join(labels) or "none"}', flush=True)
        except (RuntimeError, OSError, ValueError, KeyError, TypeError) as exc:
            # A failed league must not block others or reuse yesterday's live flags.
            print(f'WARNING: {sport.upper()} game status unavailable ({exc}); '
                  'using normal feed-age priority for this league', file=sys.stderr, flush=True)
    return live
