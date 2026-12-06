import { Deferred } from './coordination.mjs';
import { hash } from './snapshots.mjs';
import {InvalidUpstream} from './dataset-error.mjs';
import { projectCareerRow,projectDefenseRow,projectFantasyRow,projectHistoricalTeamRow } from './history-row.mjs';

export function retryAfter(value, now = Date.now()) {
  if (value && /^\d+$/.test(value)) return Math.max(1, Math.min(Number(value),31536000));
  if(!/^[A-Za-z]{3}, .+ GMT$/.test(value||''))return 65;
  const date = Date.parse(value);
  return Number.isFinite(date) ? Math.max(1,Math.min(31536000,Math.ceil((date-now)/1000))) : 65;
}
export class Upstream {
  constructor({ coordination, key, fetcher = fetch, origin = 'https://api.balldontlie.io', now = () => new Date() }) {
    Object.assign(this, { coordination, key, fetcher, origin, now });
    this.stopAt=Infinity;
  }
  async discard(job,path,parameters) {
    await this.coordination.discardCheckpoint(job,hash(JSON.stringify([job.key,path,parameters])));
  }
  async pages(job, path, parameters, {document=false,pageSize=100,object=false}={}) {
    if(!Number.isInteger(pageSize)||pageSize<1||pageSize>100)throw Error('Invalid page size');
    const checkpointKey = hash(JSON.stringify([job.key, path, parameters]));
    const dataset=this.coordination.logicalKey(job.key);
    const maxAge=dataset==='scoreboard'?20:dataset.startsWith('career-')?86400:3600;
    const saved = await this.coordination.checkpoint(checkpointKey,maxAge,{metadataOnly:true});
    const savedRows = saved?.rows ?? [];
    const project = path==='/nfl/v1/stats'&&dataset.startsWith('career-')?projectHistoricalTeamRow:path==='/nfl/v1/fantasy/weekly_stats'?projectFantasyRow:path === '/nba/v1/stats' ? projectCareerRow : path==='/nfl/v1/stats'&&dataset.startsWith('defense-')?projectDefenseRow:row=>row;
    const rows = savedRows.map(project), cursors = new Set();
    const hydrateAtEnd=saved&&saved.cursor!==null&&!Array.isArray(saved.rows);
    let cursor = saved?.cursor, bytes = saved?Math.max(Number(saved.source_bytes || 0),Number(saved.legacy_row_bytes || 0),Buffer.byteLength(JSON.stringify(savedRows))):0;
    const startedAt = saved?.started_at ?? this.now();
    if (saved && cursor===null) { Object.defineProperty(rows,'fetchStartedAt',{value:new Date(startedAt).toISOString()}); return rows; }
    if (cursor) cursors.add(Number(cursor));
    for (let page = saved?.pages ?? 0; page < 100; page++) {
      if(performance.now()>=this.stopAt)throw new Deferred('Worker handover',1);
      await this.coordination.renew(job);
      const url = new URL(path, this.origin);
      for (const [k,v] of parameters) url.searchParams.append(k, String(v));
      if(!document)url.searchParams.set('per_page', String(pageSize));
      if (cursor !== undefined) url.searchParams.set('cursor', cursor);
      const permit=await this.coordination.permit(job);
      // Waiting on coordination can cross the worker or operator deadline.
      // The reserved permit stays spent, but no late network request starts.
      if(performance.now()>=this.stopAt)throw new Deferred('Worker handover',1);
      const started=performance.now();let response;
      try {
        response = await this.fetcher(url, { headers: { Authorization: this.key, Accept: 'application/json', 'User-Agent': 'HubBallLabStats/1' },
          redirect: 'error', signal: AbortSignal.timeout(15000) });
      } catch(error) { await this.coordination.observe(permit,null,performance.now()-started);throw error; }
      await this.coordination.observe(permit,response,performance.now()-started);
      if (response.status === 429) {
        const seconds = retryAfter(response.headers.get('retry-after'));
        await this.coordination.block(seconds,seconds>=31536000);
        throw new Deferred('Provider cooldown', seconds);
      }
      if ([401,403].includes(response.status)) { await this.coordination.block(3600, true); throw new Deferred('Provider disabled', 3600); }
      if (!response.ok) throw Error('Upstream unavailable');
      const reader = response.body.getReader(); const chunks = []; let size = 0;
      try {
        while (true) {
          const { value, done } = await reader.read(); if (done) break;
          size += value.length; bytes += value.length;
          if (size > 2 * 1024 * 1024 || bytes > 32 * 1024 * 1024) throw Error('Upstream payload too large');
          chunks.push(value);
        }
      } finally { await reader.cancel(); }
      const payload = JSON.parse(Buffer.concat(chunks).toString('utf8'));
      if(object){if(!payload.data||typeof payload.data!=='object'||Array.isArray(payload.data))throw Error('Invalid object envelope');payload.data=[payload.data];}
      if (!Array.isArray(payload.data)) throw Error('Invalid pagination envelope');
      const terminal = payload.meta && Number(payload.meta.per_page)>=pageSize && payload.data.length<Number(payload.meta.per_page);
      const standings=/^\/(nba|nfl|mlb|nhl)\/v1\/standings$/.exec(path);
      const unpaginated = standings && payload.data.length===(['nba','mlb'].includes(standings[1])?30:32);
      if(document&&payload.meta?.next_cursor!=null)throw Error('Unexpected document pagination');
      if (!document && !Object.hasOwn(payload.meta||{},'next_cursor') && !terminal && !unpaginated) throw new InvalidUpstream('Missing pagination termination',{
        rowCount:payload.data.length,requestedPageSize:pageSize,returnedPageSize:payload.meta?.per_page??null,
        metaHasNextCursor:Object.hasOwn(payload.meta||{},'next_cursor'),nextCursorType:typeof payload.meta?.next_cursor});
      const pageRows=payload.data.map(project);
      rows.push(...pageRows);
      const next = payload.meta?.next_cursor ?? null;
      if (next === null) {
        await this.coordination.appendCheckpoint(job,checkpointKey,pageRows,null,startedAt,page+1,bytes);
        if(hydrateAtEnd) {
          const complete=await this.coordination.checkpoint(checkpointKey,maxAge);
          if(!complete||complete.cursor!==null||complete.pages!==page+1||+new Date(complete.started_at)!==+new Date(startedAt))throw new Deferred('Checkpoint progress changed',1);
          const result=complete.rows.map(project);
          Object.defineProperty(result,'fetchStartedAt',{value:new Date(startedAt).toISOString()});return result;
        }
        Object.defineProperty(rows, 'fetchStartedAt', { value: new Date(startedAt).toISOString() }); return rows;
      }
      if (!Number.isSafeInteger(next) || next <= 0 || cursors.has(next)) throw new InvalidUpstream('Invalid pagination cursor',{
        rowCount:payload.data.length,nextCursor:next,nextCursorType:typeof next,cursorAlreadySeen:cursors.has(next)});
      cursors.add(next); cursor = next;
      await this.coordination.appendCheckpoint(job, checkpointKey, pageRows, next, startedAt,page+1,bytes);
    }
    throw Error('Pagination bound exceeded');
  }
}
