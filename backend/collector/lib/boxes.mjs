import {Deferred} from './coordination.mjs';
import {InvalidDataset} from './dataset-error.mjs';
import {gameTeams,gameTime,validateGames} from './sports.mjs';

export const playedGame=row=>['final','in_progress','suspended'].includes(row.status_state);
export function boxDay(sport,row) {
  const parts=new Intl.DateTimeFormat('en-US',{timeZone:'America/New_York',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date(gameTime(sport,row)));
  return ['year','month','day'].map(key=>parts.find(part=>part.type===key).value).join('-');
}
export function boxJobs(sport,games) {
  const played=games.filter(playedGame),days=new Map();
  if(sport==='nba')for(const row of played) {
    const day=boxDay(sport,row),priority=row.status_state==='final'?49:91;
    days.set(day,Math.max(days.get(day)??0,priority));
  }
  // Live boxes must run ahead of routine career waves (50). The NBA day is
  // their dependency and runs first. Final boxes return to their normal
  // priority only after a fenced publication confirms the observed state.
  return [...[...days].map(([day,priority])=>['box-day-'+day,priority]),
    ...played.map(row=>['box-'+row.id,row.status_state==='final'?48:90])];
}
export function boxResource(path) {
  const match=/^games\/([1-9]\d*)\/box$/.exec(path);
  return match&&Number.isSafeInteger(Number(match[1]))?{id:Number(match[1]),key:'box-'+match[1]}:null;
}
export function boxRefreshPolicy(sport,games,at,prior={}) {
  const played=games.filter(playedGame),live=played.some(game=>game.status_state!=='final');
  if(live)return {fresh:60,usable:300,next:20};
  const transitioned=prior.dayHadLive===true||typeof prior.gameState==='string'&&prior.gameState!=='final';
  const retained=Date.parse(prior.recentFinalUntil);
  const recentFinalUntil=transitioned?new Date(+at+2*86400000).toISOString():Number.isFinite(retained)&&retained<=+at+2*86400000?prior.recentFinalUntil:undefined;
  const times=played.map(game=>gameTime(sport,game));
  if(times.some(time=>!Number.isFinite(time)))throw new InvalidDataset('Invalid box refresh time');
  const age=Date.parse(recentFinalUntil)>+at?0:Math.min(...times.map(time=>Math.max(0,+at-time)));
  // Keep every completed box available, but do not re-fetch an entire season
  // hourly. Corrections remain observable on an explicit age-based schedule.
  const policy=!played.length||age<2*86400000?{fresh:3600,usable:604800,next:3600}:
    age<14*86400000?{fresh:86400,usable:30*86400,next:86400}:{fresh:7*86400,usable:90*86400,next:7*86400};
  return {...policy,...(recentFinalUntil?{recentFinalUntil}:{})};
}
export async function preparedGames(sport,year,snapshots,at) {
  const valid=value=>value?.schemaVersion===1&&value.complete&&value.sport===sport&&value.season===year&&Array.isArray(value.data)&&Date.parse(value.usableUntil)>+at;
  const schedule=await snapshots.read('games'),scores=await snapshots.read('scoreboard'),all=new Map();
  if(valid(schedule))for(const row of schedule.data)if(row.season===year)all.set(row.id,row);
  if(valid(scores))for(const row of scores.data)if(row.season===year) {
    const previous=all.get(row.id);
    if(previous&&gameTeams(sport,previous).some((id,i)=>id!==gameTeams(sport,row)[i]))throw new InvalidDataset('Conflicting shared game identity');
    all.set(row.id,row);
  }
  return [...all.values()];
}
function sameGame(sport,row,known,year) {
  validateGames(sport,[row]);
  if(row.id!==known.id||row.season!==year||gameTeams(sport,row).some((id,i)=>id!==gameTeams(sport,known)[i]))throw new InvalidDataset('Wrong box game scope');
  return row;
}
function playerRows(sport,rows,known) {
  const teams=gameTeams(sport,known),seen=new Set();
  for(const row of rows) {
    const game=sport==='mlb'?row.game_id:row.game?.id,id=row.player?.id,key=row.team?.id+':'+id;
    if(game!==known.id||!teams.includes(row.team?.id)||!Number.isSafeInteger(id)||id<1||seen.has(key))throw new InvalidDataset('Wrong box player scope');
    seen.add(key);
  }
}
export async function collectBox({sport,key,year,job,upstream,snapshots,now}) {
  const daily=/^box-day-(\d{4}-\d{2}-\d{2})$/.exec(key),single=/^box-([1-9]\d*)$/.exec(key);
  if(!daily&&!single)return null;
  const games=await preparedGames(sport,year,snapshots,now());
  if(!games.length)throw new Deferred('Game schedule warming',60);
  const previous=await (snapshots.manifest?snapshots.manifest(key):snapshots.read(key));
  const prior=previous?.sport===sport&&previous.season===year&&(daily?previous.boxDate===daily[1]:previous.gameID===Number(single[1]))?previous:{};
  if(daily) {
    if(sport!=='nba'||!games.some(row=>playedGame(row)&&boxDay(sport,row)===daily[1]))throw new InvalidDataset('Box day outside prepared schedule');
    const data=await upstream.pages(job,'/nba/v1/box_scores',[['date',daily[1]]],{document:true});
    validateGames(sport,data);
    for(const row of data) {
      if(row.season!==year||boxDay(sport,row)!==daily[1])throw new InvalidDataset('Wrong daily box scope');
      for(const side of ['home_team','visitor_team']) {
        const rows=row[side].players;
        if(!Array.isArray(rows))throw new InvalidDataset('Missing box player list');
        const ids=rows.map(value=>value.player?.id);
        if(ids.some(id=>!Number.isSafeInteger(id)||id<1)||new Set(ids).size!==ids.length)throw new InvalidDataset('Invalid box player identity');
      }
    }
    const policy=boxRefreshPolicy(sport,data,now(),prior);
    return {data,...policy,extra:{boxDate:daily[1],dayHadLive:data.some(row=>['in_progress','suspended'].includes(row.status_state)),
      ...(policy.recentFinalUntil?{recentFinalUntil:policy.recentFinalUntil}:{})}};
  }
  const id=Number(single[1]),known=games.find(row=>row.id===id);
  if(!known||!playedGame(known))throw new InvalidDataset('Game outside played schedule');
  const observations=[],get=async(path,q,options)=>{
    const rows=await upstream.pages(job,`/${sport}/v1/`+path,q,options);observations.push(rows.fetchStartedAt);return rows;
  };
  let value,dailyDeadlines;
  if(sport==='nba') {
    const date=boxDay(sport,known),daily=await snapshots.read('box-day-'+date);
    if(!daily?.complete||daily.sport!==sport||daily.season!==year||daily.boxDate!==date||
      !(Date.parse(daily.fetchStartedAt)<=Date.parse(daily.freshUntil)&&Date.parse(daily.freshUntil)<=Date.parse(daily.usableUntil))||Date.parse(daily.usableUntil)<=+now())throw new Deferred('Daily box warming',60);
    const box=daily.data.find(row=>row.id===id);
    if(!box)throw new Deferred('Box statistics warming',60);
    sameGame(sport,box,known,year);observations.push(daily.fetchStartedAt);
    dailyDeadlines=daily;
    // Starter reporting is optional. Incomplete pagination and exhausted permits
    // defer the job; an upstream lineup outage leaves participation unknown.
    let lineups=[];
    try {lineups=await get('lineups',[['game_ids[]',id]]);}
    catch(error){if(error instanceof Deferred)throw error;}
    if(lineups.some(row=>row.game_id!==id||!gameTeams(sport,box).includes(row.team?.id)))throw new InvalidDataset('Wrong lineup scope');
    value={game:box,lineups};
  } else {
    const details=sport==='nhl'?await get('games',[['game_ids[]',id]]):await get('games/'+id,[],{document:true,object:true});
    if(details.length!==1)throw new InvalidDataset('Missing game detail');
    const game=sameGame(sport,details[0],known,year);
    const rows=await get(sport==='nhl'?'box_scores':'stats',[['game_ids[]',id]]);playerRows(sport,rows,known);
    value={game,rows};
    if(sport==='nfl') {
      value.teamStats=await get('team_stats',[['game_ids[]',id]]);
      const seen=new Set();
      if(value.teamStats.some(row=>row.game?.id!==id||!gameTeams(sport,game).includes(row.team?.id)||seen.has(row.team.id)||!seen.add(row.team.id)))throw new InvalidDataset('Wrong team box scope');
    }
    if(sport==='nhl') {
      value.periods=await get('team_period_stats',[['game_ids[]',id]]);
      const seen=new Set();
      if(value.periods.some(row=>row.game_id!==id||!gameTeams(sport,game).includes(row.team?.id)||!Number.isInteger(row.period)||row.period<1||row.period>20||seen.has(row.team.id+':'+row.period)||!seen.add(row.team.id+':'+row.period)))throw new InvalidDataset('Wrong period box scope');
    }
  }
  const fetched=new Date(Math.min(...observations.map(Date.parse))).toISOString(),data=[{...value,gameID:id}];
  Object.defineProperty(data,'fetchStartedAt',{value:fetched});
  const policy=boxRefreshPolicy(sport,[value.game],now(),prior);
  const deadlines=dailyDeadlines?{
    freshUntil:new Date(Math.min(Date.parse(dailyDeadlines.freshUntil),Date.parse(fetched)+policy.fresh*1000)).toISOString(),
    usableUntil:new Date(Math.min(Date.parse(dailyDeadlines.usableUntil),Date.parse(fetched)+policy.usable*1000)).toISOString()
  }:undefined;
  return {data,...policy,...(deadlines?{deadlines}:{}),extra:{gameID:id,gameState:value.game.status_state,
    ...(policy.recentFinalUntil?{recentFinalUntil:policy.recentFinalUntil}:{})}};
}
