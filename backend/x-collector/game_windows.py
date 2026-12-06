"""Public scoreboard windows keyed by the ESPN team IDs used in the Lab registries."""
from __future__ import annotations

import json
from datetime import datetime, timedelta, timezone
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

LEAGUES = dict(nfl='football/nfl', nba='basketball/nba', nhl='hockey/nhl', mlb='baseball/mlb')
HOUR = 3600


def read_json(url: str) -> dict:
    with urlopen(Request(url, headers={'User-Agent': 'HubBallLab/0.1'}), timeout=10) as response:
        return json.load(response)


def timestamp(value: str) -> float:
    return datetime.fromisoformat(value.replace('Z', '+00:00')).timestamp()


def last_play(sport: str, event_id: str) -> float | None:
    summary = read_json(f'https://site.api.espn.com/apis/site/v2/sports/{LEAGUES[sport]}/summary?event={event_id}')
    official = (summary.get('meta') or {}).get('lastPlayWallClock')
    if official:
        return timestamp(official)
    plays = list(summary.get('plays') or [])
    for drive in (summary.get('drives') or {}).get('previous', []):
        plays.extend(drive.get('plays', []))
    return max((timestamp(p['wallclock']) for p in plays if p.get('wallclock')), default=None)


def observe(event: dict, sport: str, history: dict, now: float) -> None:
    comp = event['competitions'][0]
    start = timestamp(comp['date'])
    if not now - 18 * HOUR < start <= now + 1800:
        return
    key = sport + '/' + str(event['id'])
    old = history.get(key, {})
    status = comp['status']['type']
    teams = [sport + '/' + str(t['team']['id']) for t in comp['competitors']]
    name = status['name']
    if name == 'STATUS_SCHEDULED' and now <= start:
        phase, since, until = 'pregame', start - 1800, start
    elif status['state'] == 'in' and name not in ('STATUS_SUSPENDED', 'STATUS_POSTPONED') and start <= now:
        phase, since, until = 'live', start, now + 900
    elif status.get('completed') and name in ('STATUS_FINAL', 'STATUS_FULL_TIME', 'STATUS_FINAL_OVERTIME'):
        if old.get('phase') == 'final':
            return
        try:
            end = last_play(sport, str(event['id']))
        except (OSError, ValueError, KeyError, TypeError) as exc:
            print(f'{sport} final clock unavailable: {exc}', flush=True)
            end = None
        if end is None or not start <= end <= now:
            if old.get('phase') != 'live' or old['until'] < now:
                return
            end = now
        phase, since, until = 'final', end, end + 3 * HOUR
    else:
        history.pop(key, None)
        return
    history[key] = dict(phase=phase, since=since, until=until, start=start, teams=teams)


def windows(history: dict, now: float) -> dict:
    local = datetime.fromtimestamp(now, timezone.utc).astimezone(ZoneInfo('America/New_York'))
    days = {(local + timedelta(hours=h)).strftime('%Y%m%d') for h in (-18, 0, 0.5)}
    for key in list(history):
        if history[key]['start'] < now - 18 * HOUR:
            del history[key]
    for sport, league in LEAGUES.items():
        for day in sorted(days):
            try:
                data = read_json(f'https://site.api.espn.com/apis/site/v2/sports/{league}/scoreboard?dates={day}')
                for event in data['events']:
                    try:
                        observe(event, sport, history, now)
                    except (IndexError, KeyError, TypeError, ValueError, OSError) as exc:
                        print(f'{sport} game {event.get("id")} unavailable: {exc}', flush=True)
            except (IndexError, KeyError, TypeError, ValueError, OSError) as exc:
                print(f'{sport} scoreboard unavailable: {exc}', flush=True)
    active = {}
    for event_id, game in sorted(history.items(), key=lambda item: item[1]['start']):
        game['event_id'] = event_id
        if game['since'] <= now < game['until']:
            for team in game['teams']:
                active[team] = game
    return active
