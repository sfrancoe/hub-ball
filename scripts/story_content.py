"""Versioned editorial story contract. Standard library only; never executes content."""
import hashlib
import json
import math
import re
from datetime import datetime
from pathlib import Path
from urllib.parse import urlsplit

CATALOG_LIMIT = 128 * 1024
PAYLOAD_LIMIT = 512 * 1024
SLUG = re.compile(r'[a-z0-9]+(?:-[a-z0-9]+)*\Z')
HASH = re.compile(r'[a-f0-9]{64}\Z')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def text(value, limit=2000):
    require(isinstance(value, str) and 0 < len(value) <= limit and not any(ord(c) < 32 and c not in '\n\t' for c in value), 'Invalid text')


def identifier(value):
    require(isinstance(value, str) and len(value) <= 80 and SLUG.fullmatch(value), 'Invalid identifier')


def timestamp(value):
    require(isinstance(value, str) and value.endswith('Z'), 'Expected UTC timestamp')
    datetime.strptime(value, '%Y-%m-%dT%H:%M:%SZ')


def integer(value, lower=0, upper=100000):
    require(type(value) is int and lower <= value <= upper, 'Invalid integer')


def unique(items):
    require(len({row['id'] for row in items}) == len(items), 'Duplicate identifiers')


def decode(data, limit):
    require(len(data) <= limit, 'Content exceeds size limit')
    def no_duplicates(pairs):
        result = {}
        for key, value in pairs:
            require(key not in result, 'Duplicate JSON key')
            result[key] = value
        return result
    return json.loads(data, object_pairs_hook=no_duplicates, parse_constant=lambda _: (_ for _ in ()).throw(ValueError('Non-finite number')))


def entry_path(entry):
    identifier(entry['id'])
    require(isinstance(entry['revision'], str) and HASH.fullmatch(entry['revision']), 'Invalid revision hash')
    return f"stories/{entry['id']}/{entry['revision']}.json"


def validate_entry(entry):
    entry_path(entry)
    for field, limit in [('title', 160), ('summary', 400), ('fallback', 2000)]:
        text(entry[field], limit)
    identifier(entry['renderer'])
    integer(entry['rendererVersion'], 1, 100)
    integer(entry['minimumRendererVersion'], 1, 100)
    timestamp(entry['publishedAt'])
    teams = entry['teamIDs']
    require(isinstance(teams, list) and len(teams) <= 30 and len(set(teams)) == len(teams), 'Invalid team list')
    for team in teams:
        integer(team, 1, 1000)


def validate_catalog(catalog):
    require(type(catalog['schemaVersion']) is int and catalog['schemaVersion'] == 1, 'Unsupported catalog schema')
    identifier(catalog['revision'])
    timestamp(catalog['publishedAt'])
    require(isinstance(catalog['stories'], list) and len(catalog['stories']) <= 120, 'Too many stories')
    unique(catalog['stories'])
    for entry in catalog['stories']:
        validate_entry(entry)
    return catalog


def validate_payload(payload, entry=None):
    require(type(payload['schemaVersion']) is int and payload['schemaVersion'] == 1, 'Unsupported story schema')
    identifier(payload['id'])
    if payload['renderer'] == 'fact-card':
        return validate_fact_card(payload, entry)
    if payload['renderer'] == 'inning-out-grid':
        return validate_out_grid(payload, entry)
    if payload['renderer'] == 'chart-trajectory':
        return validate_trajectory(payload, entry)
    if payload['renderer'] == 'grouped-unit-grid':
        return validate_grouped_grid(payload, entry)
    require(payload['renderer'] == 'guess-reveal' and type(payload['rendererVersion']) is int and payload['rendererVersion'] == 1, 'Unsupported story renderer')
    for field, limit in [('title', 160), ('kicker', 160), ('intro', 2000), ('question', 300), ('answerTitle', 200), ('answer', 2000), ('conclusion', 2000)]:
        text(payload[field], limit)
    choices = payload['choices']
    require(2 <= len(choices) <= 4, 'Expected two to four choices')
    unique(choices)
    for choice in choices:
        identifier(choice['id'])
        for field in ['label', 'value', 'unit', 'detail']:
            text(choice[field], 300)
    require(payload['correctChoiceID'] in {c['id'] for c in choices}, 'Missing correct choice')
    require(len(payload['stats']) <= 6 and len(payload['bars']) <= 8, 'Too many chart values')
    for stat in payload['stats']:
        for field in ['label', 'value', 'note']:
            text(stat[field], 300)
    for bar in payload['bars']:
        text(bar['label'], 160)
        text(bar['unit'], 80)
        text(bar['detail'], 500)
        require(type(bar['value']) in [int, float] and math.isfinite(bar['value']) and 0 <= bar['value'] <= 100000, 'Invalid chart value')
    maximum = payload.get('barMaximum')
    if maximum is not None:
        require(type(maximum) in [int, float] and math.isfinite(maximum) and 1 <= maximum <= 100000 and all(b['value'] <= maximum for b in payload['bars']), 'Invalid chart maximum')
    passport = payload.get('passport')
    if passport is not None:
        text(passport['title'], 160)
        text(passport['intro'])
        require(1 <= len(passport['items']) <= 60, 'Invalid grid size')
        unique(passport['items'])
        for item in passport['items']:
            identifier(item['id'])
            for field in ['label', 'name', 'detail']:
                text(item[field], 1000)
            require(item['result'] in ['yes', 'no', 'unknown'], 'Invalid grid result')
    require(1 <= len(payload['methodology']) <= 12, 'Missing methodology')
    for paragraph in payload['methodology']:
        text(paragraph)
    require(1 <= len(payload['sources']) <= 12, 'Missing sources')
    unique(payload['sources'])
    for source in payload['sources']:
        identifier(source['id'])
        text(source['title'], 200)
        url = urlsplit(source['url'])
        require(url.scheme == 'https' and url.hostname and not url.username and not url.password and len(source['url']) <= 2000, 'Unsafe source URL')
        timestamp(source['retrievedAt'])
    if entry:
        require(payload['id'] == entry['id'] and payload['title'] == entry['title'], 'Story identity mismatch')
        require(payload['renderer'] == entry['renderer'] and payload['rendererVersion'] == entry['rendererVersion'], 'Renderer mismatch')
    return payload


def validate_trajectory(payload, entry=None):
    require(type(payload['rendererVersion']) is int and payload['rendererVersion'] == 1, 'Unsupported chart renderer')
    for field, limit in [('title', 160), ('kicker', 160), ('intro', 2000), ('conclusion', 2000)]:
        text(payload[field], limit)
    chart = payload['chart']
    presentation = payload.get('presentation')
    if presentation is not None:
        require(presentation['style'] == 'screening-room' and presentation['numberFormat'] in ['standard', 'innings'], 'Unknown screening presentation')
        text(presentation['headline'], 160); text(presentation['subheadline'], 400); timestamp(presentation['hookExpiresAt'])
        require(type(presentation['openingSeconds']) in [int,float] and math.isfinite(presentation['openingSeconds']) and 0 <= presentation['openingSeconds'] <= 3, 'Invalid opening timing')
        require(type(presentation['sweepSeconds']) in [int,float] and math.isfinite(presentation['sweepSeconds']) and 1 <= presentation['sweepSeconds'] and presentation['openingSeconds'] + presentation['sweepSeconds'] <= chart['durationSeconds'], 'Invalid sweep timing')
        require(len(presentation['intervals']) <= 6, 'Too many intervals')
        for interval in presentation['intervals']:
            text(interval['label'],80)
            require(all(type(interval[k]) in [int,float] and math.isfinite(interval[k]) for k in ['start','end']) and chart['xAxis']['minimum'] - .5 <= interval['start'] < interval['end'] <= chart['xAxis']['maximum'] + .5, 'Invalid interval bounds')
        if presentation['numberFormat'] == 'innings':
            require(chart['kind'] == 'bar' and chart['yAxis']['minimum'] == 0 and all(p['y'] >= 0 and abs(p['y']*3-round(p['y']*3)) < .000001 for r in chart['series'] for p in r['points']), 'Innings values must be exact outs divided by three')
    require(chart['kind'] in ['line', 'step', 'bar'], 'Unsupported chart kind')
    def number(value):
        require(type(value) in [int, float] and math.isfinite(value), 'Invalid finite chart number')
    number(chart['durationSeconds']); require(2 <= chart['durationSeconds'] <= 20, 'Invalid duration')
    for axis in [chart['xAxis'], chart['yAxis']]:
        text(axis['label'], 80)
        number(axis['minimum']); number(axis['maximum'])
        require(-1000000 <= axis['minimum'] < axis['maximum'] <= 1000000, 'Invalid axis range')
        ticks = axis['ticks']; require(2 <= len(ticks) <= 8 and len(set(ticks)) == len(ticks) and ticks == sorted(ticks), 'Invalid ticks')
        for tick in ticks:
            number(tick); require(axis['minimum'] <= tick <= axis['maximum'], 'Tick outside axis')
    xa, ya = chart['xAxis'], chart['yAxis']
    series = chart['series']; require(1 <= len(series) <= 6 and sum(len(r['points']) for r in series) <= 2000, 'Too many series or points'); unique(series)
    for row in series:
        identifier(row['id']); text(row['label'], 80)
        require(row['color'] in ['coral', 'navy', 'gold', 'teal', 'purple', 'gray'], 'Unknown palette color')
        points = row['points']; require(2 <= len(points) <= 600 and points[0]['x'] == xa['minimum'] and points[-1]['x'] == xa['maximum'], 'Invalid series bounds')
        for i, point in enumerate(points):
            number(point['x']); number(point['y'])
            require(xa['minimum'] <= point['x'] <= xa['maximum'] and ya['minimum'] <= point['y'] <= ya['maximum'] and (i == 0 or points[i-1]['x'] < point['x']), 'Invalid ordered point')
        if chart['kind'] == 'bar': require(len(points) <= 60 and ya['minimum'] <= 0 <= ya['maximum'], 'Bar chart requires bounded groups and zero baseline')
    beats = chart['emphasis']; require(len(beats) <= 8, 'Too many emphasis points'); unique(beats)
    require([b['x'] for b in beats] == sorted(b['x'] for b in beats) and len({b['x'] for b in beats}) == len(beats), 'Invalid emphasis order')
    for beat in beats:
        identifier(beat['id']); text(beat['title'], 160); text(beat['detail'], 500)
        for key in ['x', 'y', 'holdSeconds']: number(beat[key])
        require(xa['minimum'] <= beat['x'] <= xa['maximum'] and ya['minimum'] <= beat['y'] <= ya['maximum'] and 0 <= beat['holdSeconds'] <= 2, 'Invalid emphasis')
    require(chart['durationSeconds'] - sum(b['holdSeconds'] for b in beats) >= 1, 'Holds exceed duration')
    sequence = chart.get('sequence')
    if sequence is not None:
        require(type(sequence) is dict and 'secondsPerSeries' in sequence, 'Invalid sequence')
        number(sequence['secondsPerSeries'])
        require(1 <= sequence['secondsPerSeries'] <= 4 and abs(sequence['secondsPerSeries'] * len(series) + sum(b['holdSeconds'] for b in beats) - chart['durationSeconds']) < .001, 'Invalid sequence timing')
    for beat in beats:
        comparison = beat.get('comparison')
        if comparison is None: continue
        require(type(comparison) is dict and {'sourceSeriesID', 'targetSeriesID'} <= comparison.keys(), 'Invalid comparison')
        ids = [r['id'] for r in series]
        require(sequence and comparison['sourceSeriesID'] in ids and comparison['targetSeriesID'] in ids, 'Invalid comparison identity')
        source, target = ids.index(comparison['sourceSeriesID']), ids.index(comparison['targetSeriesID'])
        source_points = series[source]['points']
        lower = max(i for i,p in enumerate(source_points) if p['x'] <= beat['x'])
        value = source_points[lower]['y']
        if chart['kind'] == 'line' and source_points[lower]['x'] < beat['x']:
            a,b = source_points[lower:lower+2]; value += (b['y']-a['y']) * (beat['x']-a['x']) / (b['x']-a['x'])
        require(target < source and value == beat['y'] and series[target]['points'][-1]['y'] == beat['y'] and beat['holdSeconds'] >= 1.9, 'Comparison must join equal factual values on an earlier completed series')
    compact = payload.get('compactBars')
    if compact is not None:
        require(type(compact) is dict and compact['style'] == 'compact-grouped-bars' and compact['numberFormat'] == 'batting-average-points', 'Unknown compact presentation')
        require(presentation is None and sequence is None and not beats and chart['kind'] == 'bar' and len(series) == 2 and all(len(r['points']) == 2 for r in series), 'Compact bars require two pairs without other presentations')
        require(series[0]['color'] == 'navy' and series[1]['color'] == 'coral' and ya['minimum'] == 0 and ya['maximum'] <= 1000 and chart['durationSeconds'] == 2, 'Invalid compact colors, baseline or timing')
        text(compact['caveat'],140); require(len(compact['categories']) == 2, 'Compact bars require two categories')
        for index, category in enumerate(compact['categories']):
            text(category['label'],40); number(category['x'])
            for row, key in zip(series,['before','after']):
                sample=category[key]; integer(sample['atBats'],1,1000000); integer(sample['hits'],0,sample['atBats'])
                point=row['points'][index]
                require(point['x'] == category['x'] and 0 <= point['y'] <= 1000 and point['y'] == math.floor(sample['hits']/sample['atBats']*1000+.5), 'Compact value must match its factual count')
    require(1 <= len(payload['methodology']) <= 12 and 1 <= len(payload['sources']) <= 12, 'Missing methodology or sources'); unique(payload['sources'])
    for paragraph in payload['methodology']: text(paragraph)
    for source in payload['sources']:
        identifier(source['id']); text(source['title'], 200); timestamp(source['retrievedAt'])
        url = urlsplit(source['url'])
        require(url.scheme == 'https' and url.hostname and not url.username and not url.password and len(source['url']) <= 2000, 'Unsafe source URL')
    if entry:
        require(all(payload[k] == entry[k] for k in ['id', 'title', 'renderer', 'rendererVersion']) and entry['minimumRendererVersion'] >= 2, 'Chart capability or identity mismatch')
        require(entry['minimumRendererVersion'] >= (7 if compact else 5 if presentation else 3 if sequence or any(b.get('comparison') for b in beats) else 2), 'Presentation/sequence/comparison capability mismatch')
    return payload


def encoded(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2, allow_nan=False) + '\n').encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def validate_tree(root: Path):
    catalog = validate_catalog(decode((root / 'stories/catalog-v1.json').read_bytes(), CATALOG_LIMIT))
    for entry in catalog['stories']:
        data = (root / entry_path(entry)).read_bytes()
        require(digest(data) == entry['revision'], 'Payload hash mismatch')
        validate_payload(decode(data, PAYLOAD_LIMIT), entry)
    return catalog


def validate_out_grid(payload, entry=None):
    require(type(payload['rendererVersion']) is int and payload['rendererVersion'] == 1, 'Unsupported out-grid renderer')
    for field, limit in [('title', 160), ('heading', 160), ('commentary', 2000)]: text(payload[field], limit)
    duration = payload['durationSeconds']
    require(type(duration) in [int, float] and math.isfinite(duration) and 2 <= duration <= 20, 'Invalid duration')
    outs = payload['outs']; require(isinstance(outs, list) and len(outs) == 27, 'Expected exactly 27 batter outs')
    for index, out in enumerate(outs):
        integer(out['number'], 1, 27); integer(out['inning'], 1, 9)
        require(out['number'] == index + 1 and out['inning'] == index // 3 + 1 and out['result'] in ['strikeout', 'other'], 'Invalid chronological inning grid')
        text(out['pitcher'], 120); text(out['batter'], 120)
    require(1 <= len(payload['methodology']) <= 12 and 1 <= len(payload['sources']) <= 12, 'Missing provenance'); unique(payload['sources'])
    for paragraph in payload['methodology']: text(paragraph)
    for source in payload['sources']:
        identifier(source['id']); text(source['title'], 200); timestamp(source['retrievedAt'])
        url = urlsplit(source['url'])
        require(url.scheme == 'https' and url.hostname and not url.username and not url.password and len(source['url']) <= 2000, 'Unsafe source URL')
    if entry:
        require(all(payload[k] == entry[k] for k in ['id', 'title', 'renderer', 'rendererVersion']) and entry['minimumRendererVersion'] >= 4, 'Grid capability or identity mismatch')
    return payload


def validate_grouped_grid(payload, entry=None):
    require(type(payload['rendererVersion']) is int and payload['rendererVersion'] == 1 and payload['unit'] == 'at-bat', 'Unsupported grouped at-bat grid')
    for field, limit in [('title',160),('deck',800),('payoff',400),('caveat',2000),('groupedCaption',160),('finalCaption',160)]:
        text(payload[field], limit)
    opening, payoff, duration = (payload[k] for k in ['openingSeconds','payoffSeconds','durationSeconds'])
    for value in [opening, payoff, duration]:
        require(type(value) in [int,float] and math.isfinite(value), 'Non-finite grouped-grid timing')
    require(2 <= duration <= 20 and 0 <= opening <= 3 and opening < payoff <= duration - 1, 'Invalid grouped-grid timing')
    groups = payload['groups']; require(isinstance(groups,list) and 1 <= len(groups) <= 6, 'Invalid group count'); unique(groups)
    total = 0
    for group in groups:
        identifier(group['id']); text(group['label'],60); integer(group['atBats'],1,120); integer(group['hits'],0,group['atBats'])
        start,end = group['revealStartSeconds'],group['revealEndSeconds']
        require(all(type(v) in [int,float] and math.isfinite(v) for v in [start,end]) and opening <= start < end <= payoff, 'Invalid group reveal')
        total += group['atBats']
    require(total <= 120, 'Too many grouped at-bats')
    ordered = sorted(groups,key=lambda g:g['revealStartSeconds'])
    require(all(g['revealStartSeconds'] >= ordered[i-1]['revealEndSeconds'] for i,g in enumerate(ordered) if i), 'Overlapping group reveals')
    require(1 <= len(payload['methodology']) <= 12 and 1 <= len(payload['sources']) <= 12, 'Missing provenance'); unique(payload['sources'])
    for paragraph in payload['methodology']: text(paragraph)
    for source in payload['sources']:
        identifier(source['id']); text(source['title'],200); timestamp(source['retrievedAt'])
        url = urlsplit(source['url']); require(url.scheme == 'https' and url.hostname and not url.username and not url.password and len(source['url']) <= 2000,'Unsafe source URL')
    if entry:
        require(all(payload[k] == entry[k] for k in ['id','title','renderer','rendererVersion']) and entry['minimumRendererVersion'] >= 6, 'Grouped-grid capability or identity mismatch')
    return payload


def validate_fact_card(payload, entry=None):
    fields = {'schemaVersion','id','renderer','rendererVersion','title','kicker','headline','subheadline','body','footnote','methodology','sources'}
    require(set(payload) == fields, 'Fact cards accept prose and provenance only')
    require(type(payload['rendererVersion']) is int and payload['rendererVersion'] == 1, 'Unsupported fact-card renderer')
    for field, limit in [('title',160),('kicker',80),('headline',160),('subheadline',160),('body',800),('footnote',300)]: text(payload[field],limit)
    require(1 <= len(payload['methodology']) <= 12 and 1 <= len(payload['sources']) <= 12, 'Missing methodology or sources'); unique(payload['sources'])
    for paragraph in payload['methodology']: text(paragraph)
    for source in payload['sources']:
        identifier(source['id']); text(source['title'],200); timestamp(source['retrievedAt'])
        url=urlsplit(source['url'])
        require(url.scheme == 'https' and url.hostname and not url.username and not url.password and len(source['url']) <= 2000, 'Unsafe source URL')
    if entry:
        require(all(payload[k] == entry[k] for k in ['id','title','renderer','rendererVersion']) and entry['minimumRendererVersion'] >= 8, 'Fact-card capability or identity mismatch')
    return payload
