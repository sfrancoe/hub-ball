"""Run the existing paced collector and atomically publish its validated team feeds."""
from __future__ import annotations

import argparse
import fcntl
import json
import time
from datetime import datetime, timezone
from pathlib import Path

from audit import check_feed
from build import team_tasks
from mlb import source_url
from scheduled import tick, verify, write_state


def publish_json(output: Path, payload: dict) -> bool:
    content = json.dumps(payload, ensure_ascii=False, separators=(',', ':')).encode()
    if output.exists() and output.read_bytes() == content:
        return False
    output.parent.mkdir(parents=True, exist_ok=True)
    temp = output.with_suffix('.tmp')
    temp.write_bytes(content)
    temp.chmod(0o644)
    temp.replace(output)
    return True


def publish(root: Path, output: Path) -> None:
    now = datetime.now(timezone.utc)
    feeds = {}
    for team, directory, shared in team_tasks('all', None, root / 'data'):
        key = f"{directory.name}/{team['abbreviation']}"
        feed = json.loads((directory / team['abbreviation'] / 'x-feed.json').read_bytes())
        expected = source_url(team, team['x']['list_id'] or shared)
        # Quiet teams keep the last successful collection, with its original date.
        result = check_feed(feed, team, expected, now, float('inf'))
        if result['errors'] or key in feeds:
            raise ValueError(f'Invalid feed: {key}: {result["errors"]}')
        feeds[key] = feed
    if len(feeds) != 124:
        raise ValueError(f'Expected 124 feeds, found {len(feeds)}')
    for key, feed in feeds.items():
        publish_json(output.parent / 'data' / key / 'x-feed.json', feed)
    if publish_json(output, feeds):
        print(f'Published {len(feeds)} team feeds', flush=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--seed-only', action='store_true')
    parser.add_argument('--root', type=Path, default=Path('/var/lib/hub-ball-x'))
    args = parser.parse_args()
    root = args.root
    state = root / 'scheduler.json'
    with (root / 'scheduler.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not state.exists():
            raise RuntimeError('Missing scheduler history')
        status = 0 if args.seed_only else tick(root, state)
        publish(root, root / 'public' / 'teams.json')
        if not args.seed_only:
            saved = json.loads(state.read_bytes())
            if saved.get('pending'):
                verify(saved, time.time())
                write_state(state, saved)
        return status


if __name__ == '__main__':
    raise SystemExit(main())
