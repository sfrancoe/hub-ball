import {InvalidDataset} from './dataset-error.mjs';
import {Deferred} from './coordination.mjs';
import {gameTeams,knownTeam} from './sports.mjs';
import {usableProfileInput} from './profiles.mjs';

// Current and derived weeks have short score deadlines. They must not wait
// behind the thousands of routine careers woken by a shared-source refresh.
export const fantasyJobs=sport=>sport==='nfl'?Array.from({length:18},(_,i)=>['fantasy-week-'+(i+1),65]):[];
export function fantasyResource(sport,path) {
  const match=/^fantasy\/weeks\/([1-9]|1[0-8])$/.exec(path);
  return sport==='nfl'&&match?'fantasy-week-'+match[1]:null;
}
export function validateFantasy(rows,year,week,games) {
  const seen=new Set();
  for(const row of rows) {
    const game=games.find(game=>game.id===row.game?.id);
    const player=row.position==='DST'?null:row.player?.id;
    const identity=[row.game?.id,row.team?.id,player??'DST'].join(':');
    if(!game||row.season!==year||row.week!==week||game.season!==year||game.postseason!==false||game.week!==week||
      !knownTeam('nfl',row.team?.id)||!gameTeams('nfl',game).includes(row.team.id)||
      !['QB','RB','WR','TE','K','DST'].includes(row.position)||
      (row.position==='DST'?row.player!=null:!Number.isSafeInteger(player)||player<1)||
      !Number.isFinite(Date.parse(row.collected_at))||seen.has(identity))throw new InvalidDataset('Invalid fantasy identity');
    seen.add(identity);
    const formats=new Set();
    if(!Array.isArray(row.fantasy_points))throw new InvalidDataset('Invalid fantasy scores');
    for(const points of row.fantasy_points) {
      const key=points.scoring_format?.key;
      if(!['ppr','half_ppr','standard'].includes(key))continue;
      if(points.scoring_format.season!==year||!Number.isFinite(points.total_points)||formats.has(key))throw new InvalidDataset('Invalid fantasy scoring format');
      formats.add(key);
    }
    if(!formats.size)throw new InvalidDataset('Missing fantasy scoring formats');
  }
  return rows;
}
export async function collectFantasy({sport,key,year,job,upstream,snapshots,now}) {
  if(sport!=='nfl'||!/^fantasy-week-([1-9]|1[0-8])$/.test(key))return null;
  const week=Number(key.slice(13)),at=now(),schedule=await snapshots.read('games');
  if(!usableProfileInput(schedule,'nfl',year,at))throw new Deferred('Fantasy schedule warming',60);
  const score=await snapshots.read('scoreboard'),all=new Map(schedule.data.map(row=>[row.id,row]));
  const scoreUsable=usableProfileInput(score,'nfl',year,at);
  if(scoreUsable)for(const game of score.data)if(game.season===year)all.set(game.id,game);
  const games=[...all.values()].filter(game=>game.postseason===false&&game.week===week);
  const active=games.some(game=>Date.parse(game.date)<=+at&&['final','in_progress'].includes(game.status_state));
  let data;
  if(active)data=validateFantasy(await upstream.pages(job,'/nfl/v1/fantasy/weekly_stats',[['season',year],['week',week]],{pageSize:25}),year,week,games);
  else {
    // An empty future week is a derivation of the prepared schedule, not a new
    // provider observation. Preserve its inputs' deadlines rather than expiring
    // it five minutes after a six-hour schedule's first fetch, or relabeling it.
    const relevant=scoreUsable&&score.data.some(game=>game.season===year&&game.postseason===false&&game.week===week);
    const inputs=[schedule,...(relevant?[score]:[])];
    data=[];Object.defineProperty(data,'fetchStartedAt',{value:new Date(Math.min(...inputs.map(input=>Date.parse(input.fetchStartedAt)))).toISOString()});
    return {data,fresh:300,usable:300,next:relevant?60:300,deadlines:{
      freshUntil:new Date(Math.min(...inputs.map(input=>Date.parse(input.freshUntil)))).toISOString(),
      usableUntil:new Date(Math.min(...inputs.map(input=>Date.parse(input.usableUntil)))).toISOString()
    }};
  }
  const live=games.some(game=>game.status_state==='in_progress'),recent=games.some(game=>Date.parse(game.date)>+at-14*86400000);
  const ttl=active&&!live&&!recent?86400:300;
  return {data,fresh:ttl,usable:active?604800:ttl,next:ttl};
}
