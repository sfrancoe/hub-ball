#!/usr/bin/env python3
"""Read-only ESPN checks for MLB/NHL. NFL uses verify_nfl_bdl.py."""
import concurrent.futures
import json
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def check(job: tuple[str, dict]) -> dict:
    sport, team = job
    assert sport != 'nfl', 'Use verify_nfl_bdl.py for NFL'
    path = {'nhl': 'hockey/nhl', 'mlb': 'baseball/mlb'}[sport]
    result = {'sport': sport, 'team': team['city'] + ' ' + team['name'], 'checks': {}}
    for name, route in [('schedule', 'schedule'), ('players', 'athletes/statistics')]:
        url = f"https://site.api.espn.com/apis/site/v2/sports/{path}/teams/{team['id']}/{route}"
        if sport == 'mlb':
            url += '?seasontype=2'
        for attempt in range(3):
            try:
                with urllib.request.urlopen(url, timeout=25) as response:
                    data = json.load(response)
                assert data['team']['id'] == team['id']
                if name == 'schedule':
                    assert all(any(c['team']['id'] == team['id'] for c in e['competitions'][0]['competitors']) for e in data['events'])
                    detail = {'games': len(data['events'])}
                else:
                    expected = ['batting'] if sport == 'mlb' else ['team']
                    groups = {r['name']: r for r in data['results']}
                    assert all(g in groups for g in expected)
                    detail = {'groups': len(groups), 'players': sum(len(groups[g].get('leaders', [])) for g in expected)}
                    assert detail['players'] > 0
                result['checks'][name] = {'ok': True, **detail}
                break
            except Exception as error:
                if attempt == 2:
                    result['checks'][name] = {'ok': False, 'error': str(error)}
                else:
                    time.sleep(2 ** attempt)
    return result

def main() -> None:
    jobs = [(s, t) for s in ['nhl', 'mlb'] for t in json.loads((ROOT / ('config/mlb-lab-teams.json' if s == 'mlb' else f'config/{s}-teams.json')).read_text())]
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        rows = list(pool.map(check, jobs))
    path = ROOT / 'dist/four-sports/source-check.json'
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({'checked_at': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'teams': rows}, indent=2) + '\n')
    failures = [r for r in rows if any(not c['ok'] for c in r['checks'].values())]
    print(f'{len(rows)} teams, {len(rows)*2} checks, {len(failures)} failing teams')
    if failures:
        print(json.dumps(failures, indent=2))
        raise SystemExit(1)

if __name__ == '__main__':
    main()
