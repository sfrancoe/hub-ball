"""Game priority tests never contact game providers or X."""
import io
import json
import os
import tempfile
import unittest
from contextlib import redirect_stdout, redirect_stderr
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, urlsplit

import build
import live
from sources import RateLimitError, SyndicationLabSource

NOW = datetime(2026, 11, 12, 5, 30, tzinfo=timezone.utc)


def game(sport, state='in_progress', start=None):
    return dict(status_state=state, **{
        live.START_FIELDS[sport]: (start or NOW - timedelta(hours=2)).isoformat(),
        'home_team': {'id': 2},
        'visitor_team' if sport in ('nba', 'nfl') else 'away_team': {'id': 3}})


class LiveTests(unittest.TestCase):
    def test_both_teams_all_sports_and_provider_ids_are_not_app_ids(self):
        for sport in live.START_FIELDS:
            teams = [dict(id='2', bdlID=2), dict(id='17', bdlID=3)]
            self.assertEqual(live.live_ids([game(sport)], sport, teams, NOW), {(sport, '2'), (sport, '17')})

    def test_only_live_status_including_breaks_and_overnight_games(self):
        teams = [dict(id='2'), dict(id='17')]
        for state in ('scheduled', 'final', 'postponed', 'canceled', 'delayed', 'suspended', 'unknown', None):
            self.assertFalse(live.live_ids([game('nba', state)], 'nba', teams, NOW))
        for extra in ({'status': 'Halftime'}, {'status': 'Overtime'}, {}):
            self.assertEqual(len(live.live_ids([dict(game('nba'), **extra)], 'nba', teams, NOW)), 2)
        self.assertFalse(live.live_ids([dict(game('nba'), postponed=True)], 'nba', teams, NOW))
        for start in (NOW - timedelta(days=1), NOW + timedelta(hours=1)):
            self.assertFalse(live.live_ids([game('nba', start=start)], 'nba', teams, NOW))

    def test_failed_league_does_not_block_other_leagues_or_invent_live_flags(self):
        teams = [dict(id=str(i), bdlID=i, sportID=sport, abbreviation=str(i))
                 for sport in ('NBA', 'NHL', 'NFL') for i in (2, 3)]
        with patch.object(live, 'games', side_effect=lambda sport, now: [game(sport)] if sport == 'nhl' else [{}]), \
             redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
            self.assertEqual(live.live_team_keys(teams, NOW), {('nhl', '2'), ('nhl', '3')})
        with patch.object(live, 'games', side_effect=RuntimeError('offline')), \
             redirect_stderr(io.StringIO()):
            self.assertFalse(live.live_team_keys(teams, NOW))

    def test_date_query_and_pagination_cover_midnight(self):
        with patch.object(live, 'game_page', side_effect=[{'data': [game('nhl')], 'meta': {'next_cursor': 42}},
                                                       {'data': [], 'meta': {}}]) as request:
            self.assertEqual(len(live.games('nhl', NOW)), 1)
            first, second = [parse_qs(urlsplit(call.args[0]).query) for call in request.call_args_list]
            self.assertEqual(first['dates[]'], ['2026-11-11', '2026-11-12'])
            self.assertEqual(second['cursor'], ['42'])
        with patch.object(live, 'game_page', return_value={'data': [], 'meta': {'next_cursor': 42}}):
            with self.assertRaises(ValueError): live.games('nhl', NOW)

    def test_game_transport_does_not_retry_rate_limits_but_retries_transient_errors(self):
        with patch.object(live, 'api_key', return_value='fixture'), patch.object(live, 'build_opener') as opener, \
             patch.object(live.time, 'sleep') as sleep:
            opener.return_value.open.side_effect = HTTPError('https://example.invalid', 429, 'limit', {}, None)
            with self.assertRaises(RuntimeError): live.game_page('https://example.invalid')
            self.assertEqual(opener.return_value.open.call_count, 1)
            sleep.assert_not_called()
            opener.return_value.open.reset_mock()
            opener.return_value.open.side_effect = URLError('offline')
            with self.assertRaises(RuntimeError): live.game_page('https://example.invalid')
            self.assertEqual(opener.return_value.open.call_count, 3)

    def test_live_teams_first_oldest_within_tiers_and_same_ids_do_not_cross_sports(self):
        with tempfile.TemporaryDirectory() as tmp:
            tasks = []
            for sport, abbr, stamp in [('NBA', 'LIVE_OLD', 1), ('NBA', 'LIVE_NEW', 2), ('NHL', 'OTHER', 1)]:
                team = dict(id='2' if abbr != 'LIVE_NEW' else '17', sportID=sport, abbreviation=abbr, x={'list_id': '1'})
                folder = Path(tmp) / abbr
                folder.mkdir()
                (folder / 'x-feed.json').write_text(json.dumps(dict(source_url='https://x.com/i/lists/1',
                    generated_at=f'2026-11-0{stamp}T12:00:00+00:00')))
                tasks.append((team, Path(tmp), None))
            active = {('nba', '2'), ('nba', '17')}
            ordered = build.order_tasks(list(reversed(tasks)), active)
            self.assertEqual([t[0]['abbreviation'] for t in ordered], ['LIVE_OLD', 'LIVE_NEW', 'OTHER'])
            self.assertEqual(build.order_tasks(tasks, set()), sorted(tasks, key=lambda t: build.refresh_priority(*t)))

    def test_queue_only_never_requests_x_or_writes_and_live_team_goes_first_on_refresh(self):
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, HUB_LAB_ALLOW_UNOFFICIAL_X='1'), \
             patch.object(build, 'live_team_keys', return_value={('nba', '2')}), \
             patch.object(SyndicationLabSource, 'list_posts', side_effect=RateLimitError('429')) as request, \
             redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
            args = ['build.py', '--sport', 'nba', '--all', '--data-dir', tmp]
            with patch('sys.argv', args + ['--queue-only']):
                self.assertEqual(build.main(), 0)
            request.assert_not_called()
            self.assertEqual(list(Path(tmp).iterdir()), [])
            with patch('sys.argv', args):
                self.assertEqual(build.main(), 75)
            self.assertEqual(request.call_count, 1)
            self.assertEqual(request.call_args.args[0], '2119126425919684932')


if __name__ == '__main__':
    unittest.main()
