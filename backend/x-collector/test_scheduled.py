"""Replay game windows and quota behavior without contacting X or the scoreboard."""
import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

import game_windows as gw
import scheduled as sched


def event(state, name, start='2026-11-15T14:30Z'):
    status = dict(name=name, state=state, completed=state == 'post')
    return dict(id='401873053', competitions=[dict(date=start, status=dict(type=status),
                competitors=[dict(team=dict(id='17')), dict(team=dict(id='8'))])])


class GameWindowsTests(unittest.TestCase):
    def test_patriots_final_uses_game_clock_even_on_cold_restart(self):
        final = gw.timestamp('2026-11-15T17:36:24Z')
        history = {}
        with patch.object(gw, 'last_play', return_value=final) as read:
            for now in (final + 15*60, final + 2*3600, final + 3*3600):
                gw.observe(event('post', 'STATUS_FINAL'), 'nfl', history, now)
                with patch.object(gw, 'LEAGUES', {}):
                    active = gw.windows(history, now)
                self.assertEqual(set(active), {'nfl/17','nfl/8'} if now < final + 3*3600 else set())
            read.assert_called_once()

    def test_kickoff_overtime_and_postponement(self):
        start = gw.timestamp('2026-11-15T14:30Z')
        history = {}
        gw.observe(event('pre','STATUS_SCHEDULED'), 'nfl', history, start - 1801)
        self.assertFalse(history)
        for offset, state, name, phase in [(-1800,'pre','STATUS_SCHEDULED','pregame'),
                                           (0,'in','STATUS_IN_PROGRESS','live'),
                                           (4*3600,'in','STATUS_IN_PROGRESS','live')]:
            gw.observe(event(state, name), 'nfl', history, start + offset)
            self.assertEqual(history['nfl/401873053']['phase'], phase)
        gw.observe(event('pre','STATUS_POSTPONED'), 'nfl', history, start)
        self.assertFalse(history)

    def test_busy_slate_reserves_background_and_rotates_among_live_lists(self):
        now = 1_790_000_000
        tasks = [(dict(id=str(i), abbreviation=str(i), x={'list_id': str(i)}), Path('/nfl'), None)
                 for i in range(21)]
        active = {f'nfl/{i}': dict(phase='live', since=now-3600) for i in range(16)}
        active['nfl/17'] = dict(phase='final', since=now-60)
        state = dict(attempts={}, slots=0)
        for i in range(24):
            t = now + i*300
            source, _ = sched.select(tasks, active, state, t)
            if i == 0:
                self.assertEqual(source,'17')
            if i % 6 == 5:
                self.assertNotIn(f'nfl/{source}', active)
            state['attempts'][source] = t
            state['slots'] += 1
        self.assertEqual(len(state['attempts']),21)

    def test_hockey_and_winter_baseball_keep_their_intervals(self):
        now = gw.timestamp('2026-11-21T17:00Z')
        cases = [('nhl', 'BOS', 12), ('mlb', 'BOS', 24)]
        for sport, abbreviation, hours in cases:
            with self.subTest(sport=sport):
                source = sport + '-list'
                task = (dict(id='1', abbreviation=abbreviation, x={'list_id': source}), Path(sport), None)
                state = dict(attempts={source: now}, slots=5)
                games = {'nhl/1': dict(phase='final', since=now + 60)}
                self.assertEqual(sched.select([task], games, state, now + hours * 3600 - 1), (None, []))
                self.assertEqual(sched.select([task], games, state, now + hours * 3600), (source, [task]))

    def test_live_hockey_uses_game_slots_then_returns_to_background_cadence(self):
        now = gw.timestamp('2026-11-29T22:00Z')
        task = (dict(id='1', abbreviation='BOS', x={'list_id': 'hockey'}), Path('nhl'), None)
        state = dict(attempts={'hockey': now - 899}, metrics={
            'nhl/BOS': dict(checked_at='2026-11-29T21:46Z')
        })
        games = {'nhl/1': dict(phase='live', since=now - 3600)}
        self.assertEqual(sched.select([task], games, state, now), (None, []))
        self.assertEqual(sched.select([task], games, state, now + 1), ('hockey', [task]))
        games['nhl/1'] = dict(phase='final', since=now)
        self.assertEqual(sched.select([task], games, state, now + 1), (None, []))

    def test_baseball_game_window_and_regular_season_can_use_normal_slots(self):
        task = (dict(id='1', abbreviation='BOS', x={'list_id': 'baseball'}), Path('mlb'), None)
        for date, games in [('2026-11-01T17:00Z', {'mlb/1': dict(phase='live', since=0)}),
                            ('2027-04-01T17:00Z', {})]:
            with self.subTest(date=date):
                now = gw.timestamp(date)
                state = dict(attempts={'baseball': now - 3 * 3600})
                self.assertEqual(sched.select([task], games, state, now), ('baseball', [task]))

    def test_northeast_teams_get_shorter_intervals_and_age_priority(self):
        now = gw.timestamp('2026-11-21T17:00Z')
        boston = (dict(id='2', abbreviation='BOS', x={'list_id': 'boston'}), Path('nba'), None)
        miami = (dict(id='14', abbreviation='MIA', x={'list_id': 'miami'}), Path('nba'), None)
        tasks = [boston, miami]
        state = dict(attempts={'boston': now - 3600, 'miami': now - 7200})
        self.assertEqual(sched.select(tasks, {}, state, now), ('boston', [boston]))
        self.assertEqual(sched.select(tasks, {}, state, now + 1), ('boston', [boston]))
        state['attempts']['miami'] -= 3600
        self.assertEqual(sched.select(tasks, {}, state, now), ('miami', [miami]))
        state['attempts'] = {'boston': now - 600, 'miami': now - 600}
        state['metrics'] = {key: dict(checked_at='2026-11-21T16:50Z') for key in ('nba/BOS', 'nba/MIA')}
        games = {key: dict(phase='live', since=now - 1800) for key in ('nba/2', 'nba/14')}
        self.assertEqual(sched.select(tasks, games, state, now), ('boston', [boston]))

    def test_retry_after_and_public_readback(self):
        self.assertEqual(sched.retry_seconds('4000',0),4000)
        self.assertEqual(sched.retry_seconds('Thu, 01 Jan 1970 01:00:00 GMT',0),3600)
        self.assertEqual(sched.retry_seconds(None,0),1800)
        state = dict(metrics={'nfl/NE':{}},pending={'nfl/NE':'new'})
        with patch.object(sched,'read_json',side_effect=[{'generated_at':'old'},{'generated_at':'new'}]):
            sched.verify(state, 100)
            self.assertTrue(state['pending'])
            sched.verify(state, 101)
            self.assertFalse(state['pending'])

    def test_final_metrics_keep_both_teams_including_one_still_waiting(self):
        game = dict(phase='final', since=1000, teams=['nfl/8', 'nfl/17'])
        state = dict(games={'nfl/401873053': game})
        sched.record_finals(state, 1100)
        teams = state['finals']['nfl/401873053']['teams']
        self.assertEqual(set(teams), {'nfl/8', 'nfl/17'})
        state.update(metrics={'nfl/NE': dict(event='nfl/401873053', team_key='nfl/17')},
                     pending={'nfl/NE': 'new'})
        with patch.object(sched,'read_json',return_value={'generated_at':'new'}):
            sched.verify(state, 1200)
        self.assertEqual(teams['nfl/17']['first_public_seen_at'],1200)
        self.assertIsNone(teams['nfl/8']['first_public_seen_at'])

    def test_successful_postgame_check_reaches_published_receipt(self):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(io.StringIO()):
            root = Path(tmp)
            path = root / 'state.json'
            team = dict(id='17', sportID='NFL', abbreviation='NE',
                        x=dict(list_id='1', match_terms=['patriots'], excluded_terms=[], link_terms=[]))
            task = (team, root / 'data/nfl', None)
            tweet = dict(id_str='42', text='Patriots postgame', user=dict(screen_name='reporter'),
                         created_at='Sun Nov 15 18:00:00 +0000 2026')

            def scoreboard(history, now):
                game = dict(phase='final', since=now - 60, teams=['nfl/17'], event_id='nfl/game')
                history['nfl/game'] = game
                return {'nfl/17': game}

            with patch.object(sched, 'require_lab'), patch.object(sched, 'windows', scoreboard), \
                 patch.object(sched, 'team_tasks', return_value=[task]), \
                 patch.object(sched, 'roster_terms', return_value=set()), \
                 patch.object(sched.SyndicationLabSource, 'list_posts', return_value=[tweet]):
                self.assertEqual(sched.tick(root, path), 0)
            feed = json.loads((root / 'data/nfl/NE/x-feed.json').read_text())
            state = json.loads(path.read_text())
            self.assertEqual(feed['recent'][0]['id'], '42')
            receipt = state['finals']['nfl/game']['teams']['nfl/17']
            self.assertIsNotNone(receipt['first_check_at'])
            self.assertIsNone(receipt['first_public_seen_at'])
            with patch.object(sched, 'read_json', return_value=feed):
                sched.verify(state, receipt['first_check_at'] + 12)
            self.assertEqual(receipt['first_public_seen_at'], receipt['first_check_at'] + 12)

    def test_rate_limit_reservation_persists_across_ticks(self):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(io.StringIO()):
            path = Path(tmp) / 'state.json'
            error = sched.RateLimitError('429')
            error.retry_after = '4000'
            task = (dict(id='17',abbreviation='NE',x={'list_id':'1'}),Path(tmp)/'nfl',None)
            with patch.object(sched,'require_lab'), patch.object(sched,'windows',return_value={}), \
                 patch.object(sched,'team_tasks',return_value=[task]), patch.object(sched.time,'time',return_value=100000), \
                 patch.object(sched.SyndicationLabSource,'list_posts',side_effect=error) as fetch:
                self.assertEqual(sched.tick(Path(tmp),path),75)
                self.assertEqual(json.loads(path.read_text())['next_request'],104000)
                self.assertEqual(sched.tick(Path(tmp),path),0)
                fetch.assert_called_once()
