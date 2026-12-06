import test from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdirSync, mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {sportSeason} from '../lib/sports.mjs';

test('NFL Fantasy schedule freshness is independent of team schedules and live scores', t => {
  const temp = mkdtempSync(join(tmpdir(), 'hub-check-'));
  t.after(() => rmSync(temp, {recursive: true, force: true}));
  const root = join(temp, 'public');
  const now = new Date();
  const season = sportSeason('nfl', now);
  const scoreboard = 'scoreboard/' + now.toISOString().slice(0, 10);
  const schedule = 'teams/17/schedule';
  const home = 'teams/17/home';
  const liveGame = {id: 100, status_state: 'in_progress', date: now.toISOString()};
  const checker = fileURLToPath(new URL('./check.mjs', import.meta.url));
  function section(resource, ageMinutes, data = []) {
    return {resource, complete: true, fetchStartedAt: new Date(+now - ageMinutes * 60000), data};
  }
  function publish(screen, parts) {
    const path = join(root, 'v1/nfl/seasons', String(season), screen + '.json');
    mkdirSync(dirname(path), {recursive: true});
    writeFileSync(path, JSON.stringify({sport: 'nfl', season, screen, generatedAt: now,
      sections: Object.fromEntries(parts.map(part => [part.resource, part]))}));
  }
  // Start each case with a clean cache, as a newly installed checker would.
  let run = 0;
  function sample() {
    return JSON.parse(execFileSync(process.execPath, [checker, root, join(temp, ++run + '.sqlite')])).sample;
  }
  publish('fantasy', [section('games', 40)]);
  publish(home, [section(schedule, 9), section('standings', 12), section(scoreboard, 0)]);
  publish(scoreboard, [section(scoreboard, 0, [liveGame])]);
  const normal = sample();
  assert.equal(normal.fresh['nfl/fantasy-schedule'], true);
  assert.equal(normal.fresh['nfl/schedule'], true);
  assert.equal(normal.fresh['nfl/live'], true);

  publish('fantasy', [section('games', 46)]);
  const lateFantasy = sample();
  assert.equal(lateFantasy.fresh['nfl/fantasy-schedule'], false);
  assert.equal(lateFantasy.fresh['nfl/schedule'], true);

  publish('fantasy', [section('fantasy/weeks/1', 10)]);
  publish(home, [section(schedule, 16), section('standings', 12), section(scoreboard, 0)]);
  publish(scoreboard, [section(scoreboard, 3, [liveGame])]);
  const late = sample();
  assert.equal(late.blanks, normal.blanks + 1);
  assert.equal(late.fresh['nfl/schedule'], false);
  assert.equal(late.fresh['nfl/live'], false);
});
