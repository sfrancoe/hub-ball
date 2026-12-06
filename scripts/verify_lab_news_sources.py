#!/usr/bin/env python3
"""Read-only audit of the Lab's public RSS sources; writes evidence, never app data."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime
import html
import json
from pathlib import Path
import re
import unicodedata
from urllib.parse import urlencode, urlparse, parse_qs
from urllib.request import Request, urlopen
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]


def fold(value: str) -> str:
    return ''.join(c for c in unicodedata.normalize('NFKD', value.lower()) if not unicodedata.combining(c))


def audit(job: tuple) -> dict:
    key, team, source = job
    result = {'team': key, 'name': team['teamName'], 'source': source['name'], 'host': source['key']}
    for google in (False, True):
        query = team.get('query', f'"{team["teamName"]}"')
        params = {'q': f'{query} site:{source["key"]}'}
        params.update({'hl': 'en-US', 'gl': 'US', 'ceid': 'US:en'} if google else {'format': 'rss', 'sortby': 'date'})
        url = ('https://news.google.com/rss/search' if google else 'https://www.bing.com/news/search') + '?' + urlencode(params)
        for headers in ({}, {'User-Agent': 'OpenAI File Downloader, XaiImageApiFetch/1.0'}):
            try:
                with urlopen(Request(url, headers=headers), timeout=20) as response:
                    raw = response.read(2_097_153)
                if len(raw) > 2_097_152:
                    raise ValueError('Oversized feed')
                root = ElementTree.fromstring(raw)
                if root.tag != 'rss':
                    raise ValueError('Not RSS')
                found = []
                for item in root.findall('./channel/item'):
                    link = item.findtext('link', '')
                    parsed = urlparse(link)
                    if parsed.hostname in ('www.bing.com', 'bing.com'):
                        link = parse_qs(parsed.query).get('url', [''])[0]
                    publisher = item.find('source')
                    host = urlparse(publisher.get('url', '') if google and publisher is not None else link).hostname or ''
                    host = host.removeprefix('www.')
                    title = html.unescape(item.findtext('title', ''))
                    description = '' if google else html.unescape(re.sub('<[^>]*>', ' ', item.findtext('description', '')))
                    text = fold(title + ' ' + description + (' ' + urlparse(link).path if not google else ''))
                    if team['teamName'] == 'Montréal Canadiens' and 'canadiens' in text and not any(t in text for t in ['hockey', 'nhl', 'lnh', 'montreal', 'canadien/', 'canadiens/', 'habs']):
                        continue
                    if not (host == source['key'] or host.endswith('.' + source['key'])):
                        continue
                    if not any(re.search(r'\b' + re.escape(fold(term)) + r'\b', text) for term in team['terms']):
                        continue
                    date = parsedate_to_datetime(item.findtext('pubDate', ''))
                    if not datetime.now(timezone.utc) - timedelta(days=30) <= date <= datetime.now(timezone.utc) + timedelta(hours=1):
                        continue
                    found.append({'title': title, 'url': link, 'summary': description, 'published': date.isoformat()})
                result.update(provider='google' if google else 'bing', articles=len(found), summaries=sum(bool(a['summary']) for a in found), sample=found[:1])
                if found:
                    return result
                break
            except Exception as exc:
                result['error'] = str(exc)
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'dist/lab-news/source-audit.json')
    args = parser.parse_args()
    registry = json.loads((ROOT / 'ios/Hub Ball/Hub Ball/NBA/lab-news-sources.json').read_text())
    jobs = [(key, team, source) for key, team in registry.items() for source in team['sources']]
    results = []
    with ThreadPoolExecutor(max_workers=6) as pool:
        for result in pool.map(audit, jobs):
            results.append(result)
            print(f"{result['team']} {result['host']}: {result.get('articles', 0)} articles / {result.get('summaries', 0)} summaries", flush=True)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps({'checked_at': datetime.now(timezone.utc).isoformat(), 'results': results}, indent=2) + '\n')
    covered = {r['team'] for r in results if r.get('articles', 0)}
    print(f'{len(covered)}/124 teams, {sum(bool(r.get("articles")) for r in results)}/233 sources returned recent team-matched stories.')
    print('No current indexed stories:', sorted(set(registry) - covered))
