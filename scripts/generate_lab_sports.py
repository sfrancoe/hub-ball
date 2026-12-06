#!/usr/bin/env python3
"""Refresh private Lab registries from BALLDONTLIE (MLB/NFL/NHL)."""
import argparse
import json
import time
import urllib.request
from pathlib import Path
from sync_lab_x_lists import apply_list_mappings

ROOT = Path(__file__).resolve().parents[1]

# Division membership verified against https://www.nfl.com/standings/division/2026/REG.
# Keep alignment separate from the provider's changing standings/seed order.
NFL_DIVISIONS = {
    'AFC East': ['BUF', 'MIA', 'NE', 'NYJ'],
    'AFC North': ['BAL', 'CIN', 'CLE', 'PIT'],
    'AFC South': ['HOU', 'IND', 'JAX', 'TEN'],
    'AFC West': ['DEN', 'KC', 'LAC', 'LV'],
    'NFC East': ['DAL', 'NYG', 'PHI', 'WSH'],
    'NFC North': ['CHI', 'DET', 'GB', 'MIN'],
    'NFC South': ['ATL', 'CAR', 'NO', 'TB'],
    'NFC West': ['ARI', 'LAR', 'SF', 'SEA'],
}

# Verified against https://www.nhl.com/info/teams/ (November 8, 2026).
NHL_DIVISIONS = {
    'East Atlantic': ['BOS', 'BUF', 'DET', 'FLA', 'MTL', 'OTT', 'TB', 'TOR'],
    'East Metropolitan': ['CAR', 'CBJ', 'NJ', 'NYI', 'NYR', 'PHI', 'PIT', 'WSH'],
    'West Central': ['CHI', 'COL', 'DAL', 'MIN', 'NSH', 'STL', 'UTAH', 'WPG'],
    'West Pacific': ['ANA', 'CGY', 'EDM', 'LA', 'SJ', 'SEA', 'VAN', 'VGK'],
}

def fetch(url: str) -> dict:
    for attempt in range(3):
        try:
            with urllib.request.urlopen(url, timeout=30) as response:
                return json.load(response)
        except Exception:
            if attempt == 2:
                raise
            time.sleep(2 ** attempt)
    raise RuntimeError(url)

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sport', choices=['nfl', 'nhl', 'mlb'])
    parser.add_argument('--mlb-teams-file', type=Path, help='Recorded BALLDONTLIE teams response for offline registry generation')
    parser.add_argument('--nhl-teams-file', type=Path, help='Recorded BALLDONTLIE teams for offline generation')
    args = parser.parse_args()
    for sport, path in [('nfl', 'football'), ('nhl', 'hockey'), ('mlb', 'baseball')]:
        if args.sport and sport != args.sport:
            continue
        if sport == 'mlb':
            from mlb_bdl import MLBClient
            rows = json.loads((ROOT / 'config/mlb-lab-teams.json').read_text())
            teams = json.loads(args.mlb_teams_file.read_text())['data'] if args.mlb_teams_file else MLBClient().pages('/mlb/v1/teams')
            assert len(rows) == len(teams) == 30
            aliases = {'ATH': 'OAK'}
            for row in rows:
                matches = [t for t in teams if t['abbreviation'] == aliases.get(row['abbreviation'], row['abbreviation'])]
                assert len(matches) == 1, row['abbreviation']
                team = matches[0]
                row.update(bdlID=team['id'], division=team['division'], conference={'American': 'AL', 'National': 'NL'}[team['league']])
            assert len({r['bdlID'] for r in rows}) == 30
            rows = apply_list_mappings(rows, sport)
            text = json.dumps(sorted(rows, key=lambda t: t['city'] + t['name']), indent=2) + '\n'
            for directory in [ROOT / 'config', ROOT / 'ios/Hub Ball/Hub Ball/NBA']:
                (directory / 'mlb-lab-teams.json').write_text(text)
            print(f'MLB: {len(rows)} teams from BALLDONTLIE; stable app IDs and presentation retained')
            continue
        if sport == 'nfl':
            from nfl_bdl import NFLClient
            rows = json.loads((ROOT / 'config/nfl-teams.json').read_text())
            teams = NFLClient().pages('/nfl/v1/teams')
            assert len(teams) == len(rows) == 32
            for row in rows:
                team = next(t for t in teams if t['id'] == row['bdlID'])
                row.update(name=team['name'], city=team['location'], conference=team['conference'], division=team['division'].title())
            rows = apply_list_mappings(rows, sport)
            text = json.dumps(sorted(rows, key=lambda t: t['city'] + t['name']), indent=2) + '\n'
            for directory in [ROOT / 'config', ROOT / 'ios/Hub Ball/Hub Ball/NBA']:
                (directory / 'nfl-teams.json').write_text(text)
            print(f'NFL: {len(rows)} teams from BALLDONTLIE')
            continue
        if sport == 'nhl':
            from nhl_bdl import NHLClient
            rows = json.loads((ROOT / 'config/nhl-teams.json').read_text())
            teams = json.loads(args.nhl_teams_file.read_text())['data'] if args.nhl_teams_file else NHLClient().pages('/nhl/v1/teams?per_page=100')
            aliases = {'TB': 'TBL', 'NJ': 'NJD', 'LA': 'LAK', 'SJ': 'SJS', 'UTAH': 'UTA'}
            for row in rows:
                matches = [t for t in teams if t['tricode'] == aliases.get(row['abbreviation'], row['abbreviation'])]
                exact = [t for t in matches if t['full_name'] == row['city'] + ' ' + row['name']]
                matches = exact or [t for t in matches if t.get('conference_name')]
                assert len(matches) == 1, (row['abbreviation'], matches)
                team = matches[0]
                row.update(bdlID=team['id'], division=team.get('division_name', row['division']), conference={'Eastern':'East','Western':'West'}.get(team.get('conference_name'), row['conference']))
            assert len(rows) == len({r['bdlID'] for r in rows}) == 32
            rows = apply_list_mappings(rows, sport)
            text = json.dumps(sorted(rows, key=lambda t: t['city'] + t['name']), indent=2) + '\n'
            for directory in [ROOT / 'config', ROOT / 'ios/Hub Ball/Hub Ball/NBA']:
                (directory / 'nhl-teams.json').write_text(text)
            print('NHL: 32 current teams mapped; stable app IDs, artwork and X lists retained')

if __name__ == '__main__':
    main()
