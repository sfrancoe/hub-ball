"""Pace the X publisher across game windows; one shared list request per slot."""
from __future__ import annotations

import argparse
import fcntl
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from pathlib import Path
from zoneinfo import ZoneInfo

from build import make_feed, refresh_priority, save_feed, team_tasks
from game_windows import read_json, timestamp, windows
from rosters import roster_terms
from sources import RateLimitError, SyndicationLabSource, require_lab

PUBLIC = 'https://raw.githubusercontent.com/sfrancoe/hub-ball/lab-data/nba-x/data'
STATE = Path.home() / 'Library/Application Support/Hub Ball Lab X/scheduler.json'
SLOT = 300
HOUR = 3600
NORTHEAST = {
    'nba': {'BOS', 'BKN', 'NY', 'PHI'},
    'nfl': {'BUF', 'NE', 'NYG', 'NYJ', 'PHI', 'PIT'},
}


def write_state(path: Path, state: dict) -> None:
    tmp = path.with_suffix('.tmp')
    tmp.write_text(json.dumps(state, indent=2) + '\n')
    tmp.replace(path)


def retry_seconds(header: str | None, now: float) -> float:
    if header:
        if header.isdecimal():
            return max(SLOT, int(header))
        try:
            return max(SLOT, parsedate_to_datetime(header).timestamp() - now)
        except (TypeError, ValueError, OverflowError):
            pass
    return 1800


def select(tasks: list, games: dict, state: dict, now: float) -> tuple:
    groups = {}
    ranked = []
    background_turn = state.get('slots', 0) % 6 == 5
    mlb_winter = datetime.fromtimestamp(now, ZoneInfo('America/New_York')).month in (11, 12, 1, 2)
    for task in tasks:
        team, directory, shared = task
        sport = directory.name
        source = team['x']['list_id'] or shared
        if not source:
            continue
        groups.setdefault(source, []).append(task)
        matches, stamp, abbr = refresh_priority(*task)
        observed = stamp.timestamp() if matches and stamp.year > 1970 else 0
        attempted = state.get('attempts', {}).get(source, 0)
        checked = max(observed, attempted)
        game = games.get(sport + '/' + team['id'])
        # Keep the 12-hour hockey background cadence; a confirmed live game
        # can compete for the same existing slots as the other leagues.
        limited_interval = 12 * HOUR if sport == 'nhl' and (not game or game['phase'] != 'live') else 0
        if sport == 'mlb' and mlb_winter and not game:
            limited_interval = 24 * HOUR
        if limited_interval:
            game = None
        preferred = abbr in NORTHEAST.get(sport, ())
        interval = (1 if preferred else 2) * HOUR
        if game:
            interval = 600 if preferred else 900
        elif limited_interval:
            interval = limited_interval
        metric = state.get('metrics', {}).get(sport + '/' + abbr, {})
        success = max(observed, timestamp(metric['checked_at']) if metric.get('checked_at') else 0)
        transition = game and game['phase'] in ('final', 'live') and max(success, attempted) < game['since']
        if attempted and now - attempted < 900 and attempted > success:
            continue
        age = now - checked
        if not transition and age < interval:
            continue
        if background_turn and not game and not limited_interval:
            tier = -1
        elif transition:
            tier = 0 if game['phase'] == 'final' else 1
        elif limited_interval:
            tier = 2
        else:
            tier = 3 if game else 4
        # Age keeps every eligible list moving. Northeast lists gain priority faster.
        priority = age - interval if limited_interval else age * (2 if preferred else 1)
        ranked.append((tier, -priority, abbr, source))
    if not ranked:
        return None, []
    source = min(ranked)[-1]
    return source, groups[source]


def record_finals(state: dict, now: float) -> None:
    # Include teams which never got a slot so a busy slate cannot look healthier
    # just because the slowest teams are missing from the measurements.
    finals = state.setdefault('finals', {})
    for key in list(finals):
        if finals[key]['final_at'] < now - 8 * 86400:
            del finals[key]
    for event_id, game in state['games'].items():
        if game['phase'] == 'final':
            finals.setdefault(event_id, dict(final_at=game['since'], first_observed_at=now, teams={
                team: dict(first_check_at=None, first_public_seen_at=None) for team in game['teams']
            }))


def final_receipt(state: dict, metric: dict) -> dict | None:
    event = state.get('finals', {}).get(metric.get('event'))
    return event['teams'].get(metric['team_key']) if event else None


def verify(state: dict, now: float) -> None:
    for key, expected in list(state.get('pending', {}).items()):
        try:
            payload = read_json(f'{PUBLIC}/{key}/x-feed.json')
            if payload['generated_at'] != expected:
                continue
            metric = state['metrics'][key]
            metric['public_seen_at'] = now
            receipt = final_receipt(state, metric)
            if receipt and receipt['first_public_seen_at'] is None:
                receipt['first_public_seen_at'] = now
            del state['pending'][key]
            print(f'{key} public_seen_at={datetime.fromtimestamp(now, timezone.utc).isoformat()} '
                  f'snapshot={expected} newest_post={state["metrics"][key].get("newest_post")}', flush=True)
        except (ValueError, KeyError, OSError) as exc:
            print(f'{key} public readback pending: {exc}', flush=True)


def tick(repo: Path, path: Path) -> int:
    require_lab()
    state = json.loads(path.read_text()) if path.exists() else {}
    now = time.time()
    games = windows(state.setdefault('games', {}), now)
    record_finals(state, now)
    write_state(path, state)
    recent = [stamp for stamp in state.get('reservations', []) if stamp > now - 7200]
    if now < state.get('next_request', 0) or len(recent) >= 24:
        print('Waiting for next X slot', flush=True)
        return 0
    source_id, tasks = select(team_tasks('all', None, repo / 'data'), games, state, now)
    if not tasks:
        return 0
    state.setdefault('attempts', {})[source_id] = now
    state['slots'] = state.get('slots', 0) + 1
    state['reservations'] = recent + [now]
    # Allow minor launch/scoreboard timing jitter; the rolling ceiling is strict.
    state['next_request'] = now + SLOT - 10
    write_state(path, state)
    source = SyndicationLabSource()
    try:
        tweets = source.list_posts(source_id)
    except RateLimitError as exc:
        state['next_request'] = time.time() + retry_seconds(getattr(exc, 'retry_after', None), time.time())
        write_state(path, state)
        print(f'X rate limited; next eligible {datetime.fromtimestamp(state["next_request"], timezone.utc)}', flush=True)
        return 75
    observed = datetime.now(timezone.utc)
    for team, directory, shared in tasks:
        folder = directory / team['abbreviation']
        key = directory.name + '/' + team['abbreviation']
        terms = roster_terms(team, folder / 'roster.json') if team['x']['list_id'] else set()
        feed = make_feed(team, source_id, source, tweets, terms, observed)
        metric = state.setdefault('metrics', {}).setdefault(key, {})
        metric.update(checked_at=observed.isoformat(), matched=bool(feed))
        team_key = directory.name + '/' + team['id']
        game = games.get(team_key)
        metric['team_key'] = team_key
        final_event = game['event_id'] if game and game['phase'] == 'final' else None
        if final_event:
            receipt = state['finals'][final_event]['teams'][team_key]
            if receipt['first_check_at'] is None:
                receipt['first_check_at'] = observed.timestamp()
                delay = observed.timestamp() - game['since']
                print(f'{key} first postgame check {delay:.0f}s after final', flush=True)
        print(f'{observed.isoformat()} {key} {game["phase"] if game else "background"} matched={bool(feed)}', flush=True)
        if feed:
            save_feed(folder / 'x-feed.json', feed)
            metric.update(event=final_event, newest_post=feed['recent'][0]['published'], public_seen_at=None)
            state.setdefault('pending', {})[key] = feed['generated_at']
    write_state(path, state)
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--tick', type=Path)
    args = parser.parse_args()
    path = Path(os.environ.get('HUB_X_SCHEDULER_STATE', STATE))
    path.parent.mkdir(parents=True, exist_ok=True)
    if args.tick:
        return tick(args.tick, path)
    # Keep the reservation, checkout changes and push under one process lock.
    with path.with_suffix('.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 0
        script = Path(__file__).with_name('refresh.sh')
        result = subprocess.run(['/bin/bash', str(script), '--locked'])
        if path.exists() and result.returncode in (0, 75):
            state = json.loads(path.read_text())
            if state.get('pending'):
                verify(state, time.time())
                write_state(path, state)
        return result.returncode


if __name__ == '__main__':
    sys.exit(main())
