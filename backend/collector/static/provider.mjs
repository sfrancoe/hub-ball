import {setTimeout as sleep} from 'node:timers/promises';
import {retryAfter} from '../lib/upstream.mjs';
import {projectCareerRow, projectDefenseRow, projectFantasyRow, projectHistoricalTeamRow} from '../lib/history-row.mjs';

// A single collector owns the database. Persist the next permit before sending
// a request so a restart or a provider cooldown cannot reset the rate limit.
export function liveFetcher(db, key) {
  if (!key) throw Error('BALLDONTLIE_API_KEY is required');
  db.exec('CREATE TABLE IF NOT EXISTS pacing (id INTEGER PRIMARY KEY, next INTEGER NOT NULL)');
  const read = db.prepare('SELECT next FROM pacing WHERE id=1');
  const reserve = db.prepare('INSERT OR REPLACE INTO pacing VALUES (1, ?)');
  return async url => {
    for (;;) {
      const wait = (read.get()?.next ?? 0) - Date.now();
      if (wait <= 0) break;
      if (wait > 1000) throw Error('Provider cooldown');
      await sleep(Math.min(wait, 60000));
    }
    reserve.run(Date.now() + 110);
    const response = await fetch(url, {redirect:'error', signal:AbortSignal.timeout(15000),
      headers:{Authorization:key, Accept:'application/json', 'User-Agent':'HubBallCollector/1'}});
    if (response.status === 429 || [401, 403].includes(response.status)) {
      const seconds = response.status === 429 ? retryAfter(response.headers.get('retry-after')) : 3600;
      reserve.run(Date.now() + seconds * 1000);
    }
    return response;
  };
}

export function provider(fetcher, now) {
  return {async pages(job, path, parameters, {document=false, object=false, pageSize=100}={}) {
    const started = now().toISOString();
    const url = new URL(path, 'https://api.balldontlie.io');
    for (const [key,value] of parameters) url.searchParams.append(key, value);
    if (!document) url.searchParams.set('per_page', pageSize);
    const rows = [], seen = new Set();
    let bytes = 0;
    for (let page = 0; page < 100; page++) {
      const response = await fetcher(url);
      if (!response.ok) {
        await response.body?.cancel();
        throw Error(`Provider HTTP ${response.status}`);
      }
      const chunks = [];
      for await (const chunk of response.body) {
        bytes += chunk.length;
        if (bytes > 32*1024*1024) throw Error('Provider observation exceeds size bound');
        chunks.push(chunk);
      }
      const payload = JSON.parse(Buffer.concat(chunks));
      const list = object && payload.data && !Array.isArray(payload.data) ? [payload.data] : payload.data;
      if (!Array.isArray(list)) throw Error('Invalid provider envelope');
      const project = path === '/nba/v1/stats' ? projectCareerRow :
        path === '/nfl/v1/stats' && job.key.startsWith('defense-') ? projectDefenseRow :
        path === '/nfl/v1/stats' && job.key.startsWith('career-') ? projectHistoricalTeamRow :
        path === '/nfl/v1/fantasy/weekly_stats' ? projectFantasyRow : row => row;
      rows.push(...list.map(project));
      const next = payload.meta?.next_cursor;
      if (next == null) {
        if (!document && !path.endsWith('/standings') && !Object.hasOwn(payload.meta ?? {}, 'next_cursor') &&
            !(payload.meta?.per_page >= pageSize && list.length < payload.meta.per_page)) throw Error('Incomplete pagination');
        return Object.defineProperty(rows, 'fetchStartedAt', {value:started});
      }
      if (document || !Number.isSafeInteger(next) || next <= 0 || seen.has(next)) throw Error('Invalid cursor');
      seen.add(next);
      url.searchParams.set('cursor', next);
    }
    throw Error('Pagination exceeds bound');
  }};
}
