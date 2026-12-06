import {InvalidDataset} from './dataset-error.mjs';
import {sportTeams,hockeyStatKeys} from './sport-registry.mjs';
import {Deferred} from './coordination.mjs';

const uniquePlayers=rows=>{
  const ids=rows.map(row=>row.player?.id);
  if(ids.some(id=>!Number.isSafeInteger(id)||id<1)||new Set(ids).size!==ids.length)throw new InvalidDataset('Invalid statistics identities');
  return rows;
};
export function currentStatsJobs(sport) {
  if(sport==='nba')return [['averages',50]];
  if(sport==='nhl')return [...hockeyStatKeys.map(key=>['metric-'+key,50]),...sportTeams[sport].map(t=>['summary-'+t.id,55])];
  return [['totals',57],...sportTeams[sport].flatMap(t=>[
    ['summary-'+t.id,55],...(sport==='nfl'?[['totals-'+t.id,57],['defense-'+t.id,45]]:[])
  ])];
}
export function baseballSeasonTeam(row) {
  const team=sportTeams.mlb.find(team=>team.seasonNames.includes(row.team_name));
  if(!team)throw new InvalidDataset('Unknown MLB season-team attribution');
  return team.id;
}
export function currentStatsResource(sport,path) {
  if(sport==='nba'&&path==='player-averages')return 'averages';
  if(['mlb','nfl'].includes(sport)&&path==='player-totals/regular')return 'totals';
  const team=/^teams\/([1-9]\d*)\/(summary|player-totals\/regular|defense-games\/regular)$/.exec(path);
  if(team&&sportTeams[sport].some(t=>t.id===Number(team[1]))) {
    if(team[2]==='summary'&&sport!=='nba')return 'summary-'+team[1];
    if(team[2]==='player-totals/regular'&&['mlb','nfl'].includes(sport))return sport==='mlb'?'totals':'totals-'+team[1];
    if(team[2]==='defense-games/regular'&&sport==='nfl')return 'defense-'+team[1];
  }
  const metric=/^player-statistics\/([a-z_]+)$/.exec(path);
  if(sport==='nhl'&&metric&&hockeyStatKeys.includes(metric[1]))return 'metric-'+metric[1];
  return null;
}
export async function collectCurrentStats({sport,key,year,job,upstream,snapshots,now=()=>new Date()}) {
  const base=`/${sport}/v1/`;
  const get=(path,q,document=false)=>upstream.pages(job,base+path,q,{document});
  let data,extra;
  if(sport==='nba'&&key==='averages') {
    data=uniquePlayers(await get('season_averages/general',[['season',year],['season_type','regular'],['type','base']]));
    if(data.some(row=>!row.stats||!Number.isFinite(row.stats.gp)||!Number.isFinite(row.stats.pts)))throw new InvalidDataset('Invalid NBA averages');
  } else if(['mlb','nfl'].includes(sport)&&(key==='totals'||/^totals-\d+$/.test(key))) {
    const team=key==='totals'?null:Number(key.slice(7));
    if(team&&sport==='mlb')throw new InvalidDataset('MLB totals require the league season-team observation');
    if(team&&!sportTeams[sport].some(t=>t.id===team))throw new InvalidDataset('Unknown statistics team');
    data=uniquePlayers(await get('season_stats',[['season',year],...(team?[['team_id',team]]:[]),
      ...(sport==='nfl'?[['season_types[]',2]]:[['season_type','regular']])]));
    if(data.some(row=>row.season!==year||row.postseason!==false))throw new InvalidDataset('Wrong regular-season totals');
    if(sport==='mlb')for(const row of data)baseballSeasonTeam(row);
  } else if(/^summary-\d+$/.test(key)&&sport!=='nba') {
    const team=Number(key.slice(8));
    if(!sportTeams[sport].some(t=>t.id===team))throw new InvalidDataset('Unknown summary team');
    if(sport==='nhl')data=await get(`teams/${team}/season_stats`,[['season',year],['postseason','false']],true);
    else if(sport==='mlb')data=await get('teams/season_stats',[['season',year],['team_id',team],['season_type','regular']],true);
    else data=await get('team_season_stats',[['season',year],['team_ids[]',team],['season_types[]',2]]);
    if(sport!=='nhl'&&(data.length>1||data.some(row=>row.season!==year||row.team?.id!==team||
      (sport==='nfl'?row.season_type!==2:row.postseason!==false))))throw new InvalidDataset('Wrong team-summary scope',{
        sport,rowCount:data.length,expectedSeason:year,expectedTeam:team,actualSeason:data[0]?.season??null,
        actualTeam:data[0]?.team?.id??null,postseason:data[0]?.postseason??null,postseasonType:typeof data[0]?.postseason,seasonType:data[0]?.season_type??null});
  } else if(sport==='nhl'&&key.startsWith('metric-')&&hockeyStatKeys.includes(key.slice(7))) {
    const metric=key.slice(7);
    data=uniquePlayers(await get('player_stats/leaders',[['season',year],['type',metric],['postseason','false']],true));
    if(data.some(row=>row.season!==year||row.postseason!==false||row.name!==metric))throw new InvalidDataset('Wrong NHL metric scope');
  } else if(sport==='nfl'&&/^defense-\d+$/.test(key)) {
    const team=Number(key.slice(8));
    if(!sportTeams.nfl.some(t=>t.id===team))throw new InvalidDataset('Unknown defense team');
    const totals=await snapshots.read('totals-'+team);
    if(!totals?.complete||totals.sport!==sport||totals.season!==year||!Array.isArray(totals.data)||Date.parse(totals.usableUntil)<=+now())throw new Deferred('Team totals warming',60);
    const ids=new Set(uniquePlayers(totals.data).map(row=>row.player.id));
    extra={gameLogPlayers:[...ids].sort((a,b)=>a-b)};
    if(!ids.size){data=[];Object.defineProperty(data,'fetchStartedAt',{value:totals.fetchStartedAt});}
    else {
      data=await get('stats',[['seasons[]',year],['season_types[]',2],...[...ids].sort((a,b)=>a-b).map(id=>['player_ids[]',id])]);
      if(data.some(row=>!ids.has(row.player?.id)||row.game?.season!==year||row.game.postseason!==false))throw new InvalidDataset('Wrong defense-game scope');
    }
  } else return null;
  // Shared totals and covered NFL logs feed thousands of careers. Refresh their
  // source halfway through the one-hour freshness window, leaving time for
  // dependent publications; each retains the actual observation's deadlines.
  const sharedSource=['nfl','mlb'].includes(sport)&&(key==='totals'||/^totals-\d+$|^defense-\d+$/.test(key));
  return {data,fresh:3600,usable:604800,next:sharedSource?1800:3600,...(extra?{extra}:{})};
}
