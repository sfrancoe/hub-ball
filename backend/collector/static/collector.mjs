import {pathToFileURL} from 'node:url';
import {setTimeout as sleep} from 'node:timers/promises';
import {collectSportDataset} from '../lib/sport-refresh.mjs';
import {currentStatsJobs} from '../lib/current-stats.mjs';
import {sports, sportSeason, gameTime} from '../lib/sports.mjs';
import {boxJobs, playedGame} from '../lib/boxes.mjs';
import {historySourceJobs} from '../lib/careers.mjs';
import {CollectorStore} from './store.mjs';
import {provider,liveFetcher} from './provider.mjs';
import {publishScreens} from './screens.mjs';
import {nflCareerBatch,recentCareerMisses} from './nfl-careers.mjs';
import {fetchNFLBroadcasts} from './nfl-broadcasts.mjs';

import {scoringFormats,liveFantasyRows} from './live-fantasy.mjs';

const day = 86400000;
export class Collector {
  constructor({store,sport,fetcher,now=()=>new Date(),log=console.error,careerMissLog,nflBroadcastFetcher}) {
    Object.assign(this,{store,sport,now,log,careerMissLog,nflBroadcastFetcher});
    this.nextNFLPhase = 'regular';
    this.individualRetries = new Set();
    this.busyBoxes = new Set();
    this.year = sportSeason(sport,now());
    this.snapshots = store.scope(sport,this.year);
    this.upstream = provider(fetcher,now);
  }
  async update(key,seconds) {
    const {sport,year,now,upstream,snapshots} = this;
    if (!snapshots.due(key,now())) return false;
    try {
      const result = await collectSportDataset({sport,year,key,job:{key},upstream,snapshots,now});
      const fetched = Date.parse(result.data.fetchStartedAt);
      if (!Number.isFinite(fetched) || fetched > +now()+5000) throw Error('Invalid observation time');
      if (!result.data.length && snapshots.read(key)?.data.length && key!=='scoreboard') throw Error('Empty replacement for populated dataset');
      let target = 3600;
      if (key === 'games') target = 900;
      if (key === 'scoreboard') target = result.data.some(g=>g.status_state==='in_progress'||g.game_state==='LIVE') ? 120 : 900;
      if (key.startsWith('career-')) target = 7*86400;
      const value = {schemaVersion:1,complete:true,sport,season:year,data:result.data,
        generation:String(+now()),fetchStartedAt:new Date(fetched).toISOString(),
        freshUntil:new Date(fetched+target*1000).toISOString(),usableUntil:new Date(fetched+Math.max(target,result.usable)*1000).toISOString(),
        ...(result.dates ? {dates:result.dates} : {}),...result.extra};
      if (sport==='nfl' && value.gameID && ['in_progress','final','suspended'].includes(value.gameState)) {
        const previous = snapshots.read(key);
        if (previous?.data[0]?.rows?.length && !value.data[0].rows.length) throw Error('Empty replacement for populated NFL box');
        value.fantasyTracked = value.gameState==='in_progress' || previous?.fantasyTracked===true;
        if (value.fantasyTracked && value.gameState==='final') value.fantasyFinalAt = previous?.fantasyFinalAt ?? value.fetchStartedAt;
      }
      snapshots.save(key,value,+now()+(seconds ?? result.next)*1000);
      return true;
    } catch (error) {
      snapshots.defer(key,+now()+30000);
      this.log(sport,key,error.message);
      return false;
    }
  }
  async scores() {
    const changed = await this.update('scoreboard',30);
    const schedule = await this.update('games',600);
    if (changed || schedule) this.publish({daily:true,statistics:false});
  }
  async broadcasts() {
    const key = 'broadcasts', at = this.now();
    if (!this.nflBroadcastFetcher || !this.snapshots.due(key,at)) return;
    let rows;
    try { rows = await fetchNFLBroadcasts(this.nflBroadcastFetcher,this.year); }
    catch (error) {
      this.snapshots.defer(key,+at+15*60000);
      this.log('nfl',key,error.message);
      return;
    }
    const previous = this.snapshots.read(key);
    if (JSON.stringify(previous?.data) === JSON.stringify(rows)) {
      this.snapshots.defer(key,+at+3*3600000);
      return;
    }
    this.snapshots.save(key,{data:rows,generation:String(+at),fetchStartedAt:at.toISOString()},+at+3*3600000);
    this.publish({daily:true,statistics:false});
  }
  async stats() {
    let changed = false;
    const keys = ['standings','roster',...currentStatsJobs(this.sport).map(([key])=>key)];

    for (const key of keys) if (await this.update(key,1800)) changed=true;
    if (changed) this.publish({daily:false,statistics:true});
  }
  async fantasyWeeks() {
    const weeks = Array.from({length:18},(_,i)=>i+1);
    const recent = new Set((this.snapshots.read('scoreboard')?.data ?? [])
      .filter(game=>game.season===this.year && game.postseason===false && playedGame(game) &&
        (game.status_state!=='final' || Date.parse(game.date)>+this.now()-8*3600000))
      .map(game=>game.week));
    weeks.sort((a,b)=>Number(recent.has(b))-Number(recent.has(a)));
    let batchChanged = false;
    for (const week of weeks) {
      const key = 'fantasy-week-'+week;
      if (recent.has(week) && !this.recentFantasyWeeks?.has(week)) this.snapshots.defer(key,0);
      if (await this.update(key,recent.has(week) ? 120 : 1800)) {
        if (recent.has(week)) this.publish({daily:false,statistics:false,fantasy:true});
        else batchChanged = true;
      }
    }
    if (batchChanged) this.publish({daily:false,statistics:false,fantasy:true});
    this.recentFantasyWeeks = recent;
  }
  async liveFantasy() {
    const at = this.now(), schedule = this.snapshots.read('games'), scores = this.snapshots.read('scoreboard');
    if (!schedule || !scores) return;
    const games = new Map(schedule.data.map(game=>[game.id,game]));
    for (const game of scores.data) if (scores.fetchStartedAt>=schedule.fetchStartedAt || !games.has(game.id)) games.set(game.id,game);
    const data = [], generations = [scores.generation,schedule.generation];
    for (const game of games.values()) {
      if (game.postseason!==false || game.season!==this.year || !playedGame(game) || Date.parse(game.date)<+at-7*day) continue;
      const box = this.snapshots.read('box-'+game.id);
      if (!box?.fantasyTracked) continue;
      let rules = this.snapshots.read('fantasy-rules');
      if (this.snapshots.due('fantasy-rules',at)) {
        try {
          const rows = await this.upstream.pages({key:'fantasy-rules'},'/nfl/v1/fantasy/scoring_formats',[['season',this.year]]);
          rules = {data:scoringFormats(rows,this.year),fetchStartedAt:rows.fetchStartedAt,generation:String(+at)};
          this.snapshots.save('fantasy-rules',rules,+at+day);
        } catch (error) { this.snapshots.defer('fantasy-rules',+at+60000); this.log('nfl','fantasy rules',error.message); }
      }
      if (!rules) return;
      generations.push(box.generation,rules.generation);
      data.push({game:box.data[0].game,finalObservedAt:box.fantasyFinalAt,
        observed:box.fetchStartedAt,rows:liveFantasyRows(box.data[0],rules.data,box.fetchStartedAt)});
    }
    const resource='fantasy-live', observed=this.now();
    this.store.publish('nfl',this.year,resource,{[resource]:{schemaVersion:1,complete:true,sport:'nfl',
      season:this.year,resource,data,generation:generations.join(':'),fetchStartedAt:observed.toISOString(),
      freshUntil:new Date(+observed+60000).toISOString(),usableUntil:new Date(+observed+day).toISOString()}},observed);
  }
  liveBoxes() { return this.boxes('live'); }
  finalBoxes() { return this.boxes('final'); }
  async boxes(mode='all') {
    const games = new Map();
    for (const key of ['games','scoreboard']) for (const game of this.snapshots.read(key)?.data ?? []) {
      if (game.season === this.year && playedGame(game) && gameTime(this.sport,game)>=+this.now()-14*day) games.set(game.id,game);
    }
    for (const [key] of boxJobs(this.sport,[...games.values()]).sort((a,b)=>b[1]-a[1])) {
      const live = key.startsWith('box-day-') || games.get(Number(key.slice(4)))?.status_state!=='final';
      if (mode==='live' && !live || mode==='final' && live || this.busyBoxes.has(key)) continue;
      this.busyBoxes.add(key);
      try {
        const seconds = live ? (this.sport==='nfl' ? 20 : 60) : 900;
        const changed = await this.update(key,seconds);
        if (changed && !key.startsWith('box-day-')) this.publish({daily:false,statistics:false,details:[key]});
      } finally { this.busyBoxes.delete(key); }
    }
  }
  async nflHistory(roster,profiles) {
    const at = +this.now();
    const due = this.snapshots.schedule('career-');
    const ids = new Set([...roster.data,...profiles].map(player=>player.id));
    const keyFor = (id,phase)=>`career-${id}-${phase}`;
    const isDue = (id,phase)=>(due.get(keyFor(id,phase)) ?? 0) <= at;
    const otherPhase = phase=>phase==='regular' ? 'playoffs' : 'regular';
    let misses = [];
    try { misses = await recentCareerMisses(this.careerMissLog,this.year); }
    catch (error) { this.log('nfl','career demand log',error.code); }
    const admitted = misses.filter(({id})=>ids.has(id));
    const wanted = [...admitted,...admitted.map(({id,phase})=>({id,phase:otherPhase(phase)}))]
      .filter(({id,phase})=>isDue(id,phase));
    let phase = wanted[0]?.phase ?? this.nextNFLPhase;
    let batch = [...new Set(wanted.filter(row=>row.phase===phase).map(row=>row.id))].slice(0,16);
    if (!batch.length) {
      for (const candidate of [phase,otherPhase(phase)]) {
        batch = [...ids].filter(id=>isDue(id,candidate))
          .sort((a,b)=>(due.get(keyFor(a,candidate)) ?? 0)-(due.get(keyFor(b,candidate)) ?? 0)).slice(0,16);
        if (batch.length) {phase=candidate;break;}
      }
    }
    if (!batch.length) return;
    this.nextNFLPhase = otherPhase(phase);
    const retry = batch.find(id=>this.individualRetries.has(keyFor(id,phase)));
    if (retry !== undefined) batch = [retry];
    let records;
    try { records = await nflCareerBatch(this.upstream,this.year,batch,phase); }
    catch (error) {
      for (const id of batch) {
        const key = keyFor(id,phase);
        if (batch.length>1) this.individualRetries.add(key);
        this.snapshots.defer(key,+this.now()+(batch.length>1 ? 30000 : 300000));
      }
      this.log('nfl','career batch '+phase,error.message);
      return;
    }
    const active = new Set(roster.data.map(player=>player.id));
    for (const record of records) {
      const key = keyFor(record.player,phase);
      this.individualRetries.delete(key);
      const prior = this.snapshots.read(key)?.data[0]?.seasons ?? [];
      if (prior.some(old=>{
        const season = record.seasons[old.year-2002];
        return old.rows.length && !season.rows.length || old.games.length && !season.games.length;
      })) {
        this.snapshots.defer(key,+this.now()+300000);
        this.log('nfl',key,'Incomplete replacement for a published season');
        continue;
      }
      const observed = Date.parse(record.updated);
      if (!Number.isFinite(observed) || observed>+this.now()+5000) throw Error('Invalid NFL career observation time');
      this.snapshots.save(key,{schemaVersion:1,complete:true,sport:'nfl',season:this.year,
        player:record.player,phase,historyCheckedAt:record.updated,generation:String(+this.now()),
        fetchStartedAt:record.updated,freshUntil:new Date(observed+7*day).toISOString(),
        usableUntil:new Date(observed+30*day).toISOString(),data:[record]},+this.now()+3*day);
      this.publish({daily:false,statistics:false,details:[key]});
      if (!active.has(record.player) && await this.update('bio-'+record.player,86400)) {
        this.publish({daily:false,statistics:false,details:['bio-'+record.player]});
      }
    }
  }
  async history() {
    // Core refresh loops run independently of historical collection.
    const roster = this.snapshots.read('roster');
    if (!roster) return;
    await this.update('profiles',1800);
    const profiles = this.snapshots.read('profiles')?.data ?? roster.data;
    if (this.sport === 'nfl') return this.nflHistory(roster,profiles);
    const keys = profiles.flatMap(({id})=>['regular','playoffs'].map(phase=>`career-${id}-${phase}`));
    const key = keys.find(key=>this.snapshots.due(key,this.now()));
    if (!key) return;
    const phase = key.split('-').at(-1);
    for (const [source] of historySourceJobs(this.sport,this.year).filter(([source])=>source.endsWith(phase))) {
      if (this.snapshots.due(source,this.now())) {
        await this.update(source,source.includes(String(this.year)) ? 1800 : 7*86400);
        return;
      }
    }
    const id = Number(key.split('-')[1]);
    if (!roster.data.some(row=>row.id===id) && await this.update('bio-'+id,86400)) {
      this.publish({daily:false,statistics:false,details:['bio-'+id]});
    }
    if (await this.update(key,3*86400)) this.publish({daily:false,statistics:false,details:[key]});
  }
  publish(options) { publishScreens(this.store,this.snapshots,this.sport,this.year,this.now(),options); }
}

async function main() {
  const [mode,root,once] = process.argv.slice(2);
  if (!['fixture','live'].includes(mode) || !root || (once && !['--once','--core-once'].includes(once))) throw Error('Usage: collector.mjs fixture|live OUTPUT_DIRECTORY [--once]');
  const store = new CollectorStore(root);
  const modeRow = store.db.prepare('PRAGMA user_version').get().user_version;
  const marker = mode==='fixture' ? 1 : 2;
  if (modeRow && modeRow!==marker) throw Error('Use separate fixture and live output directories');
  store.db.exec('PRAGMA user_version='+marker);
  const live = mode==='live' && liveFetcher(store.db,process.env.BALLDONTLIE_API_KEY);
  const workers = [];
  for (const sport of sports) {
    let fetcher = live;
    if (!live) {
      const {sportFixture,paginatedSportFixtureResponse} = await import('../test/sport-fixtures.mjs');
      const fixture = await sportFixture(sport);
      fixture.fullStress=true;
      fetcher = url=>paginatedSportFixtureResponse(sport,fixture,url);
    }
    const worker = new Collector({sport,store,fetcher,nflBroadcastFetcher:live && sport==='nfl' ? fetch : undefined,
      careerMissLog:live ? '/var/log/nginx/hub-ball-nfl-careers.access' : undefined});
    // Replay after an interruption between a successful source commit and file rename.
    worker.publish({details:[...worker.snapshots.keys('box-').filter(k=>/^box-\d+$/.test(k)),
      ...worker.snapshots.keys('career-'),...worker.snapshots.keys('bio-')]});
    workers.push(worker);
  }
  if (once) {
    for (const worker of workers) {
      await worker.scores();
      if (worker.sport==='nfl') await worker.broadcasts();
      if (once==='--core-once') {
        await worker.update('standings',1800);
        worker.publish({daily:false,statistics:true});
      } else {
        await worker.stats(); await worker.boxes();
        if (worker.sport==='nfl') { await worker.fantasyWeeks(); await worker.liveFantasy(); }
        await worker.history();
      }
    }
    store.close();
    return;
  }
  await Promise.all(workers.flatMap(worker=>['scores','stats','history',...(worker.sport==='nfl' ? ['broadcasts','liveBoxes','finalBoxes','fantasyWeeks','liveFantasy'] : ['boxes'])].map(async lane=>{
    for (;;) {
      if (sportSeason(worker.sport)!==worker.year) process.exit(0); // service manager restarts in the new season
      try { await worker[lane](); } catch (error) { console.error(worker.sport,lane,error.message); }
      await sleep(lane==='history' && worker.sport!=='nfl' ? 60000 : 5000);
    }
  })));
}
if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) await main();
