import {collectProfiles} from './profiles.mjs';
import {boxJobs,boxDay,collectBox} from './boxes.mjs';
import {historySourceJobs,careerJobs,collectCareer} from './careers.mjs';
import {InvalidDataset} from './dataset-error.mjs';
import {fantasyJobs,collectFantasy} from './fantasy.mjs';
import {sportScope,sportSeason,teamGameRows,validateGames,validateStandings,validateRoster} from './sports.mjs';
import {currentStatsJobs,collectCurrentStats} from './current-stats.mjs';
import {isAdmissionWait} from './coordination.mjs';
import {CareerTotalsCache} from './career-totals-cache.mjs';

// League datasets are collected once; all admitted teams share each publication.
export class SportRefresh {
  constructor({sport,upstream,snapshots,coordination,now=()=>new Date()}) {
    Object.assign(this,{sport,upstream,snapshots,coordination,now});
    this.year=sportSeason(sport,now());
    if(coordination.scope!==sportScope(sport,this.year))throw Error('Wrong sport scope');
    this.careerTotalsCache=['nfl','mlb'].includes(sport)?new CareerTotalsCache(snapshots):null;
  }
  async seed() {
    await this.coordination.promotePublishedBoxes();
    for(const row of await this.coordination.garbage()) {
      const manifest=await this.snapshots.store.get(`manifests/${row.dataset}`,{type:'json',consistency:'strong'});
      if(manifest?.objectKey===row.object_key)continue;
      await this.snapshots.store.delete(row.object_key);
      await this.coordination.pool.query('DELETE FROM lab_artifacts WHERE object_key=$1',[row.object_key]);
    }
    // Admit the current visible cohort before historical boxes and routine
    // careers. A complete MLB season can add thousands of cold box jobs.
    // Current sources, live games and scores retain their higher priorities.
    await this.coordination.enqueueMany([['scoreboard',100],['standings',70],['games',80],['roster',60],['profiles',54],...currentStatsJobs(this.sport),...fantasyJobs(this.sport),...historySourceJobs(this.sport,this.year)]);
  }
  async seedBoxes(games) {
    const jobs=boxJobs(this.sport,games);
    for(let i=0;i<jobs.length;i+=1000)await this.coordination.enqueueMany(jobs.slice(i,i+1000));
    const live=games.filter(game=>['in_progress','suspended'].includes(game.status_state));
    const wake=live.map(game=>'box-'+game.id);
    if(this.sport==='nba') {
      const at=this.now();
      for(const game of games.filter(game=>game.status_state==='final'||live.includes(game))) {
        if(live.includes(game)||+at-Date.parse(game.datetime||game.date)<3*86400000)wake.push('box-day-'+boxDay('nba',game));
      }
    }
    for(let i=0;i<wake.length;i+=1000)await this.coordination.wakeBoxes(wake.slice(i,i+1000));
  }
  async seedProfiles(result) {
    const jobs=[...careerJobs({data:result.admissions}),...result.biographies.map(member=>['bio-'+member.id,53])];
    for(let i=0;i<jobs.length;i+=1000)await this.coordination.enqueueMany(jobs.slice(i,i+1000));
  }
  async collect(job) {
    return collectSportDataset({...this, key:this.coordination.logicalKey(job.key), job});
  }
  flush() {
    // The pump lanes share this refresh instance. Coalesce their publication
    // scans, but drain again when a caller finishes new work during a pass.
    // Merely sharing the first pass could miss a version committed after its
    // outbox query and report completion before that publication was visible.
    this.flushAgain=true;
    if(!this.flushPending)this.flushPending=Promise.resolve().then(async()=>{
      try {
        do {
          this.flushAgain=false;
          await this.flushPass();
        } while(this.flushAgain);
      } finally {this.flushPending=null;}
    });
    return this.flushPending;
  }
  async flushPass() {
    const publish=async row=>{
      await this.snapshots.publish(row);
      // Keep this outbox entry pending until both publication and dependent
      // wakeups succeed. A crash cannot silently lose the source-change event.
      const key=this.coordination.logicalKey(row.key);
      if(['nfl','mlb'].includes(this.sport)) {
        if(key==='totals')await this.coordination.wakeCareers('regular');
        else if(key===`history-source-${this.year}-playoffs`)await this.coordination.wakeCareers('playoffs');
        else if(this.sport==='nfl'&&key.startsWith('defense-')&&Array.isArray(row.metadata.gameLogPlayers))
          for(let i=0;i<row.metadata.gameLogPlayers.length;i+=1000)await this.coordination.wakeCareers('regular',row.metadata.gameLogPlayers.slice(i,i+1000));
      }
      await this.coordination.acknowledge(row);
    };
    const rows=await this.coordination.outbox();
    // Only small manifests and dependency wakeups run in parallel here. Body
    // staging remains in the six pump lanes. Drain both publications before
    // propagating an error so a retry cannot overlap an abandoned writer.
    for(let offset=0;offset<rows.length;offset+=2) {
      const results=await Promise.allSettled(rows.slice(offset,offset+2).map(publish));
      const failure=results.find(result=>result.status==='rejected');
      if(failure)throw failure.reason;
    }
  }
  async once(claimed) {
    await this.flush();
    const job=claimed??await this.coordination.claim();
    if(!job)return {idle:true,retryAfterMs:await this.coordination.nextDelay()};
    const key=this.coordination.logicalKey(job.key);
    let result;
    try {
      result=await this.collect(job);
      if(key==='profiles')await this.seedProfiles(result);
      if(['games','scoreboard'].includes(key))await this.seedBoxes(result.data);
      const completed=this.now(),fetched=new Date(result.data.fetchStartedAt);
      if(!Number.isFinite(+fetched))throw Error('Missing shared fetch time');
      const metadata={schemaVersion:1,sport:this.sport,season:this.year,complete:true,fetchStartedAt:fetched.toISOString(),
        fetchCompletedAt:completed.toISOString(),sourceUpdatedAt:null,freshUntil:new Date(+fetched+result.fresh*1000).toISOString(),
        usableUntil:new Date(+fetched+result.usable*1000).toISOString()};
      if(result.dates)metadata.dates=result.dates;
      Object.assign(metadata,result.extra??{},result.deadlines??{});
      const staged=await this.snapshots.stage(job,result.data,metadata,version=>this.coordination.register(job,version));
      await this.coordination.finish(job,staged,result.next);
    } catch(error){
      if(error instanceof InvalidDataset)await this.coordination.discardInvalidObservation(job);
      const retryAfterMs=await this.coordination.fail(job,error);
      return {key:job.key,deferred:true,reason:error.name,admissionWait:isAdmissionWait(error),retryAfterMs};
    }
    await this.flush();
    if(key==='roster'||key==='totals'||key.startsWith('totals-')||key.startsWith('metric-')||key.startsWith('fantasy-week-'))await this.coordination.wakeProfiles();
    return {key:job.key,complete:true};
  }
}

export async function collectSportDataset({sport,year,key,job,upstream,snapshots,coordination,now,careerTotalsCache}) {
  const base=`/${sport}/v1/`;
  const profiles=await collectProfiles({sport,key,year,job,upstream,snapshots,coordination,now});
  if(profiles)return profiles;
  const box=await collectBox({sport,key,year,job,upstream,snapshots,now});
  if(box)return box;
  const career=await collectCareer({sport,key,year,job,upstream,snapshots,coordination,now,totalsCache:careerTotalsCache});
  if(career)return career;
  const fantasy=await collectFantasy({sport,key,year,job,upstream,snapshots,now});
  if(fantasy)return fantasy;
  const stats=await collectCurrentStats({sport,key,year,job,upstream,snapshots,now});
  if(stats)return stats;
  if(key==='standings')return {data:validateStandings(sport,await upstream.pages(job,base+'standings',[['season',year]])),fresh:900,usable:86400,next:300};
  if(key==='roster') {
    const data=await upstream.pages(job,base+(sport==='nhl'?'players':'players/active'),sport==='nhl'?[['seasons[]',year]]:[]);
    return {data:validateRoster(sport,data,year),fresh:86400,usable:604800,next:3600};
  }
  let parameters;
  if(key==='games') {
    parameters=[['seasons[]',year]];
    if(sport==='nfl')parameters.push(['season_types[]',2],['season_types[]',3]);
  } else if(key==='scoreboard')parameters=[-1,0,1].map(offset=>['dates[]',new Date(+now()+offset*86400000).toISOString().slice(0,10)]);
  else throw Error('Unknown shared dataset');
  const source=await upstream.pages(job,base+'games',parameters);
  const data=validateGames(sport,teamGameRows(sport,source));
  if(key==='games'&&data.some(r=>r.season!==year))throw new InvalidDataset('Wrong shared game season');
  const live=data.some(r=>r.status_state==='in_progress'||r.game_state==='LIVE'||r.status==='In Progress');
  return {data,fresh:key==='games'?21600:live?60:120,usable:key==='games'?604800:300,next:key==='games'?21600:live?20:60,
    ...(key==='scoreboard'?{dates:parameters.map(([,value])=>value)}:{}),
    ...(sport==='mlb'?{extra:{unassignedGamesExcluded:source.length-data.length}}:{})};
}
