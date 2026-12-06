#!/usr/bin/env python3
"""Validate the read-only spreadsheet snapshot and generate the Lab's source registry."""
import argparse
import json
import unicodedata
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[1]


def normalize(value: str) -> str:
    return ''.join(c for c in unicodedata.normalize('NFKD', value.casefold()) if not unicodedata.combining(c))


def generate() -> dict:
    sheet = json.loads((ROOT / 'config/lab-news-spreadsheet.json').read_text())
    result = {}
    for league, rows in sheet['sheets'].items():
        config = 'mlb-lab' if league == 'MLB' else league.lower()
        teams = json.loads((ROOT / f'config/{config}-teams.json').read_text())
        names = {normalize(t['name'] if t['city'] == t['name'] else t['city'] + ' ' + t['name']): t for t in teams}
        for row in rows[1:]:
            team = names[normalize(row[0])]
            key = f"{league.lower()}:{team['id']}"
            entry = result.setdefault(key, {'teamName': row[0], 'terms': [team['name']], 'sources': []})
            if key == 'nfl:27':
                entry['terms'] = ['Buccaneers', 'Bucs']
                entry['query'] = '("Tampa Bay Buccaneers" OR Bucs)'
            if key == 'nhl:14':
                entry['terms'] = ['Senators', 'Sénateurs']
                entry['query'] = '("Ottawa Senators" OR "Sénateurs")'
            if key == 'nhl:10':
                entry['terms'] = ['Canadiens', 'Canadien', 'Habs']
                entry['query'] = '("Montreal Canadiens" OR "Canadien de Montréal")'
            host = urlparse(row[3]).hostname.removeprefix('www.')
            assert urlparse(row[3]).scheme == 'https'
            assert host not in [s['key'] for s in entry['sources']], (key, host)
            entry['sources'].append({'key': host, 'name': row[2], 'url': row[3]})
        assert len([k for k in result if k.startswith(league.lower() + ':')]) == len(teams)
    assert len(result) == 124
    assert sum(len(t['sources']) for t in result.values()) == 233
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    path = ROOT / 'ios/Hub Ball/Hub Ball/NBA/lab-news-sources.json'
    content = json.dumps(generate(), ensure_ascii=False, indent=2) + '\n'
    if args.check:
        assert path.read_text() == content, 'Run scripts/generate_lab_news_sources.py'
    else:
        path.write_text(content)
    print('Validated 124 teams and 233 local newspaper mappings.')
