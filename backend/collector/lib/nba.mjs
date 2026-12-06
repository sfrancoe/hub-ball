import {pilotTeam} from './pilot.mjs';
import {Deferred} from './coordination.mjs';
import {hash} from './snapshots.mjs';
import {careerStatKeys} from './history-row.mjs';
export const season = (now = new Date()) => now.getUTCFullYear() - (now.getUTCMonth() < 9 ? 1 : 0);
export const phases = ['regular', 'playoffs'];
const positive = n => Number.isSafeInteger(n) && n > 0;
export function unique(rows, key = r => r.id) {
  const ids = rows.map(key);
  if (ids.some(id => !positive(id)) || new Set(ids).size !== ids.length) throw Error('Invalid or duplicate identity');
  return rows;
}
export function games(rows, team) {
  unique(rows);
  for (const r of rows) {
    if (!positive(r.home_team?.id) || !positive(r.visitor_team?.id) ||
        !Number.isFinite(Date.parse(r.datetime || r.date)) ||
        (team && ![r.home_team.id, r.visitor_team.id].includes(team))) throw Error('Invalid game');
  }
  return rows;
}
export function career(rows, player, phase, year) {
  unique(rows);
  const seasons = {};
  for (const r of rows) {
    const g = r.game;
    if (r.player?.id !== player || !positive(g?.id) || !Number.isInteger(g.season) || g.season > year || g.season < 1946 ||
        typeof g.postseason !== 'boolean' || g.postseason !== (phase === 'playoffs')) throw Error('Invalid career scope');
    if (g.postponed || !(g.status_state === 'final' || g.status === 'Final')) continue;
    const counts = {}, missing = [];
    for (const key of careerStatKeys) {
      if (Number.isInteger(r[key])) counts[key] = r[key]; else missing.push(key);
    }
    const minutes = /^(\d{1,3})(?::([0-5]\d))?$/.exec(String(r.min ?? ''));
    if (minutes && +minutes[1] <= 100) counts.min = +minutes[1] * 60 + +(minutes[2] || 0); else missing.push('min');
    if (!Object.values(counts).some(n => n !== 0)) continue;
    const line = seasons[g.season] ??= { games: 0, teams: [], counts: {}, missing: [] };
    line.games++;
    if (r.team?.abbreviation && !line.teams.includes(r.team.abbreviation)) line.teams.push(r.team.abbreviation);
    for (const [k,v] of Object.entries(counts)) line.counts[k] = (line.counts[k] || 0) + v;
    line.missing = [...new Set([...line.missing, ...missing])];
  }
  return { seasons, latestCheckedSeason: year, updated: new Date().toISOString() };
}

export class NBARefresh {
  constructor({ upstream, snapshots, coordination, year = season(), now = () => new Date(), team = 2, batchHistories = true }) {
    Object.assign(this, { upstream, snapshots, coordination, year, now, batchHistories });
    this.team=pilotTeam(team).id;
  }
  candidateRosterKey() { return hash(`${this.coordination.scope || ''}leaders:candidate-roster`); }
  historyReady(value,id,phase) {
    return value?.schemaVersion===1 && value.sport==='nba' && value.complete && value.player===id && value.phase===phase &&
      value.season===this.year && value.team===String(this.team) && Date.parse(value.freshUntil)>+this.now();
  }
  historyBaseline(previous,id,phase) {
    const checked=Date.parse(previous?.historyCheckedAt||previous?.fetchStartedAt),at=+this.now();
    return previous?.schemaVersion===1 && previous.sport==='nba' && previous.complete &&
      previous.team===String(this.team) && previous.season===this.year && previous.player===id && previous.phase===phase &&
      Number.isInteger(previous.data?.latestCheckedSeason) && previous.data.latestCheckedSeason>=1946 &&
      previous.data.latestCheckedSeason<=this.year && previous.data.seasons && typeof previous.data.seasons==='object' && !Array.isArray(previous.data.seasons) &&
      Number.isFinite(checked) && checked<=at && at-checked<30*86400000 ? previous:null;
  }
  async batchedHistory(job,id,phase,candidate,leaders) {
    const existing=new Set(leaders?.data.players.map(p=>p.id)||[]);
    const ids=unique(candidate.rows).filter(p=>p.team?.id===this.team&&!existing.has(p.id)).map(p=>p.id).sort((a,b)=>a-b);
    const index=ids.indexOf(id);if(index<0)return null;
    let group=ids.slice(Math.floor(index/3)*3,Math.floor(index/3)*3+3);
    if(group.length<2)return null;
    const cacheKey=group=>hash(JSON.stringify(['complete-history-batch-v1',this.coordination.scope||'',this.team,this.year,phase,group]));
    // Look up complete subgroup responses before considering newly published
    // sibling baselines. Publishing the owner must not hide its shared response.
    const choices=[group,...(group.length===3?group.filter(other=>other!==id).map(other=>[id,other].sort((a,b)=>a-b)):[])];
    let saved,key;
    for(const choice of choices) {
      key=cacheKey(choice);saved=await this.coordination.checkpoint(key,3600);
      if(saved){group=choice;break;}
    }
    let rows,started;
    if(saved) {
      if(saved.cursor!==null || !(+new Date(saved.retain_until)>+this.now()) || +new Date(saved.started_at)>+this.now())throw Error('Invalid history batch');
      rows=saved.rows;started=new Date(saved.started_at).toISOString();
    } else {
      // Do not redownload old seasons for a returning player who already has a
      // verified baseline. Batch only genuinely cold members of this cohort.
      const previous=await Promise.all(group.map(player=>this.snapshots.read(`career-${player}-${phase}`)));
      group=group.filter((player,i)=>!this.historyReady(previous[i],player,phase)&&!this.historyBaseline(previous[i],player,phase));
      if(group.length<2)return null;
      key=cacheKey(group);
      // One existing career job owns the paginated walk. Siblings wait without
      // permits; their independent leases/fences still guard their publication.
      if(id!==group[0])throw new Deferred('History batch warming',60);
      rows=await this.upstream.pages(job,'/nba/v1/stats',[...group.map(player=>['player_ids[]',player]),['season_type',phase]]);
      started=rows.fetchStartedAt;
    }
    try {
      unique(rows);
      if(rows.some(row=>!group.includes(row.player?.id)))throw Error('Wrong history batch player');
      // Validate every member before retaining anything, even if this job needs
      // only one member. An omitted member of a fully walked query is verified empty.
      for(const player of group)career(rows.filter(row=>row.player.id===player),player,phase,this.year);
    } catch(error) {
      // A fully paginated but invalid body must not poison retries for a day.
      // Removing this owner's temporary checkpoint does not refund its permits.
      if(!saved)await this.upstream.discard(job,'/nba/v1/stats',[...group.map(player=>['player_ids[]',player]),['season_type',phase]]);
      throw error;
    }
    if(!saved)await this.coordination.retainHistory(job,key,rows,new Date(started),group.map(player=>`${this.coordination.scope||''}career-${player}-${phase}`));
    const own=rows.filter(row=>row.player.id===id);
    Object.defineProperty(own,'fetchStartedAt',{value:started});
    return own;
  }
  async seed() {
    for(const row of await this.coordination.garbage()) {
      const manifest=await this.snapshots.store.get(`manifests/${row.dataset}`,{type:'json',consistency:'strong'});
      if(manifest?.objectKey===row.object_key)continue;
      await this.snapshots.store.delete(row.object_key);
      await this.coordination.pool.query('DELETE FROM lab_artifacts WHERE object_key=$1',[row.object_key]);
    }
    for (const [key,p] of [['scoreboard',100],['schedule',80],['standings',70],['leaders',60]]) await this.coordination.enqueue(key,p);
    const leaders = await this.snapshots.read('leaders');
    for (const p of leaders?.data.players ?? []) for (const phase of phases) await this.coordination.enqueue(`career-${p.id}-${phase}`,50);
  }
  async collect(job) {
    const y = this.year, TEAM = this.team;
    const key = this.coordination.logicalKey(job.key);
    const fetch = (path, q) => this.upstream.pages(job, '/nba/v1/' + path, q);
    if (key === 'schedule') {
      const rows = games(await fetch('games', [['team_ids[]',TEAM],['seasons[]',y]]), TEAM);
      if (rows.some(r => r.season !== y)) throw Error('Wrong schedule season');
      return { data: rows, fresh: 21600, usable: 604800, next: 21600,fetchStartedAt:rows.fetchStartedAt };
    }
    if (key === 'scoreboard') {
      const dates = [-1,0,1].map(d => new Date(+this.now()+d*86400000).toISOString().slice(0,10));
      const rows = games(await fetch('games', dates.map(d => ['dates[]',d])));
      const live = rows.some(r => r.status_state === 'in_progress');
      return { data: rows, fresh: live?60:120, usable: 300, next: live ? 20 : 60,fetchStartedAt:rows.fetchStartedAt };
    }
    if (key === 'standings') {
      const rows = unique(await fetch('standings', [['season',y]]), r => r.team?.id);
      if (rows.length !== 30 || rows.some(r => !Number.isInteger(r.wins) || !Number.isInteger(r.losses) || !positive(r.conference_rank))) throw Error('Incomplete standings');
      return { data: rows, fresh: 900, usable: 86400, next: 300,fetchStartedAt:rows.fetchStartedAt };
    }
    if (key === 'leaders') {
      const all = unique(await fetch('players/active', [['team_ids[]',TEAM]]));
      if (all.some(p=>p.team?.id!==TEAM)) throw Error('Wrong roster scope');
      const players = all.filter(p => p.team?.id === TEAM);
      if (!players.length || players.length>40 || players.some(p => !p.first_name || !p.last_name)) throw Error('Incomplete roster');
      const ids = new Set(players.map(p => p.id));
      const rows = await fetch('season_averages/general', [['season',y],['season_type','regular'],['type','base'],...players.map(p=>['player_ids[]',p.id])]);
      unique(rows, r => r.player?.id);
      const averages = rows.filter(r => ids.has(r.player.id));
      if (!averages.length || averages.some(r => !r.stats || !Number.isFinite(r.stats.pts) || !Number.isFinite(r.stats.gp))) throw Error('Incomplete averages');
      const previous=await this.snapshots.read('leaders');
      const existing=new Set(previous?.data.players.map(p=>p.id) || []);
      const newcomers=players.filter(p=>!existing.has(p.id));
      // Initial distribution is guarded by readiness. For later roster changes,
      // retain the published roster until every new link opens a complete profile.
      if(previous && newcomers.length) {
        await this.coordination.saveCheckpoint(job,this.candidateRosterKey(),players,null,new Date(all.fetchStartedAt),1);
        let pending=false;
        for(const p of newcomers)for(const phase of phases) {
          const key=`career-${p.id}-${phase}`;
          const history=await this.snapshots.read(key);
          if(!this.historyReady(history,p.id,phase)) {
            // New profile links need preparation before routine hourly histories.
            // Scores, schedules, standings and roster observations still rank higher.
            await this.coordination.enqueue(key,55);
            pending=true;
          }
        }
        if(pending)throw new Deferred('Roster profiles warming',10);
      }
      return { data: { players, averages }, fresh: 7200, usable: 604800, next: 3600,
        fetchStartedAt:[all.fetchStartedAt,rows.fetchStartedAt].sort()[0] };
    }
    const match = /^career-([1-9]\d*)-(regular|playoffs)$/.exec(key);
    if (!match) throw Error('Unknown dataset');
    const id = +match[1], phase = match[2];
    const leaders = await this.snapshots.read('leaders');
    let candidate;
    if (!leaders?.data.players.some(p => p.id === id)) {
      candidate=await this.coordination.checkpoint(this.candidateRosterKey(),3600);
      if(!candidate?.rows.some(p=>p.id===id && p.team?.id===TEAM))throw Error('Player outside pilot');
    }
    const previous=await this.snapshots.read(key);
    const historyAt=Date.parse(previous?.historyCheckedAt||previous?.fetchStartedAt);
    const baseline=this.historyBaseline(previous,id,phase);
    const parameters=[['player_ids[]',id],['season_type',phase]];
    if(baseline)for(let s=baseline.data.latestCheckedSeason;s<=y;s++)parameters.push(['seasons[]',s]);
    const batched=this.batchHistories && !baseline && candidate ? await this.batchedHistory(job,id,phase,candidate,leaders):null;
    const rows = batched??await fetch('stats',parameters),value=career(rows,id,phase,y);
    if(baseline)value.seasons={...Object.fromEntries(Object.entries(baseline.data.seasons).filter(([s])=>+s<baseline.data.latestCheckedSeason)),...value.seasons};
    return { data:value, fresh:3600,usable:604800,next:3600,fetchStartedAt:rows.fetchStartedAt,
      historyCheckedAt:baseline?new Date(historyAt).toISOString():rows.fetchStartedAt };
  }
  async flush() {
    for (const row of await this.coordination.outbox()) { await this.snapshots.publish(row); await this.coordination.acknowledge(row); }
  }
  async once(claimedJob) {
    await this.flush();
    const job = claimedJob ?? await this.coordination.claim();
    if (!job) return { idle: true, retryAfterMs: await this.coordination.nextDelay() };
    const key = this.coordination.logicalKey(job.key);
    try {
      const started = this.now();
      const result = await this.collect(job);
      const completed = this.now();
      const observed = new Date(result.fetchStartedAt || started);
      if (key.startsWith('career-')) result.data.updated=observed.toISOString();
      const metadata = { schemaVersion: 1, sport: 'nba', team: String(this.team), season: this.year, complete: true,
        fetchStartedAt: result.fetchStartedAt || started.toISOString(), fetchCompletedAt: completed.toISOString(), sourceUpdatedAt: null,
        freshUntil: new Date(+observed + result.fresh*1000).toISOString(), usableUntil: new Date(+observed + result.usable*1000).toISOString() };
      if (key.startsWith('career-')) { metadata.player = +key.split('-')[1]; metadata.phase=key.split('-')[2]; }
      if(result.historyCheckedAt)metadata.historyCheckedAt=result.historyCheckedAt;
      const staged = await this.snapshots.stage(job, result.data, metadata,version=>this.coordination.register(job,version));
      // A cold history walk can spend minutes collecting pages. Refresh relative
      // to the first page's freshness deadline. First pages from a cold roster
      // can cluster even when their completed walks are spread out. Leave twenty
      // minutes for a multi-page refresh of the roster under the pilot's quota;
      // five minutes only covered the earlier one-page warm fixture.
      const next=key.startsWith('career-')
        ?Math.max(1,Math.min(result.next,Math.floor((+observed+result.fresh*1000-+completed)/1000-1200)))
        :result.next;
      await this.coordination.finish(job, staged, next);
    } catch (error) {
      await this.coordination.fail(job,error);
      return { key: job.key, deferred: true, reason: error.name };
    }
    await this.flush();
    if (key === 'leaders') {
      const snapshot = await this.snapshots.read('leaders');
      for (const p of snapshot.data.players) for (const phase of phases) await this.coordination.enqueue(`career-${p.id}-${phase}`,50);
    }
    return { key: job.key, complete: true };
  }
}
