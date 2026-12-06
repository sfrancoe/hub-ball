import {Deferred} from './coordination.mjs';
import {InvalidDataset} from './dataset-error.mjs';
import {career as nbaCareer} from './nba.mjs';
import {sportTeams} from './sport-registry.mjs';
import {projectHistoricalTeamRow} from './history-row.mjs';
import {CAREER_REFRESH_LEAD_SECONDS} from './cadence.mjs';
import {nhlProfileObservation} from './profiles.mjs';
import {verifiedNhlSeasonObservation} from './nhl-season-observation.mjs';

const phases=['regular','playoffs'];
const stamp=value=>Date.parse(value);
const observed=(rows,date)=>{Object.defineProperty(rows,'fetchStartedAt',{value:date});return rows;};
export function historySourceJobs(sport,year) {
  return ['nfl','mlb'].includes(sport)?Array.from({length:year-2001},(_,i)=>2002+i).flatMap(y=>phases
    .filter(phase=>y!==year||phase!=='regular').map(phase=>[`history-source-${y}-${phase}`,y===year?57:35])):[];
}
export function careerJobs(roster) {
  return (roster?.data??[]).flatMap(player=>phases.map(phase=>[`career-${player.id}-${phase}`,30]));
}
export function careerResource(path) {
  const match=/^players\/([1-9]\d*)\/career\/(regular|playoffs)$/.exec(path);
  return match&&Number.isSafeInteger(Number(match[1]))?{id:Number(match[1]),phase:match[2],key:`career-${match[1]}-${match[2]}`}:null;
}
export function validateSeasonTotals(rows,year,phase) {
  const ids=new Set();
  for(const row of rows) {
    const id=row.player?.id;
    if(!Number.isSafeInteger(id)||id<1||ids.has(id)||row.season!==year||row.postseason!==(phase==='playoffs'))throw new InvalidDataset('Invalid historical season scope');
    ids.add(id);
  }
  return rows;
}
export function validateNFLTeamGames(games,id,year,phase,currentOnly=false) {
  const seen=new Set();
  for(const row of games) {
    const g=row.game,code=row.team?.abbreviation;
    if(row.player?.id!==id||!Number.isSafeInteger(g?.id)||g.id<1||seen.has(g.id)||!Number.isInteger(g.season)||g.season<2002||g.season>year||
      g.postseason!==(phase==='playoffs')||(currentOnly&&g.season!==year)||typeof code!=='string'||!/^[A-Za-z]{2,3}$/.test(code))throw new InvalidDataset('Invalid historical team observation');
    seen.add(g.id);
  }
}
function usable(snapshot,sport,year,now) {
  return snapshot?.complete&&snapshot.schemaVersion===1&&snapshot.sport===sport&&snapshot.season===year&&stamp(snapshot.usableUntil)>+now;
}
function completeTotalsBaseline(value,sport,year) {
  if(!Array.isArray(value?.checkedYears)||!Array.isArray(value.seasons)||value.checkedYears.length!==year-2001||value.seasons.length!==year-2001)return false;
  return value.seasons.every((season,i)=>value.checkedYears[i]===2002+i&&season.year===2002+i&&Array.isArray(season.rows)&&
    (sport!=='nfl'||Array.isArray(season.games)));
}
function baseline(snapshot,sport,year,id,phase,now) {
  return snapshot?.complete&&snapshot.sport===sport&&snapshot.season===year&&snapshot.player===id&&snapshot.phase===phase&&
    Array.isArray(snapshot.data)&&snapshot.data.length===1&&snapshot.data[0]?.player===id&&snapshot.data[0]?.phase===phase&&snapshot.data[0]?.latestCheckedSeason===year&&
    (sport==='nba'?snapshot.data[0].seasons&&typeof snapshot.data[0].seasons==='object'&&!Array.isArray(snapshot.data[0].seasons):
      sport==='nhl'?Array.isArray(snapshot.data[0].seasons):completeTotalsBaseline(snapshot.data[0],sport,year))&&stamp(snapshot.historyCheckedAt)<=+now&&stamp(snapshot.historyCheckedAt)>+now-30*86400000?snapshot:null;
}
export async function collectCareer({sport,key,year,job,upstream,snapshots,coordination,now,totalsCache}) {
  const at=now(),source=/^history-source-(\d{4})-(regular|playoffs)$/.exec(key);
  if(source&&['nfl','mlb'].includes(sport)) {
    const y=Number(source[1]),phase=source[2];
    if(y<2002||y>year)throw new InvalidDataset('Invalid historical year');
    const data=validateSeasonTotals(await upstream.pages(job,`/${sport}/v1/season_stats`,[['season',y],
      sport==='nfl'?['season_types[]',phase==='regular'?2:3]:['season_type',phase==='regular'?'regular':'postseason']]),y,phase);
    const current=y===year;
    return {data,fresh:current?3600:30*86400,usable:current?604800:90*86400,next:current?1800:7*86400,extra:{historyYear:y,phase}};
  }
  const match=/^career-([1-9]\d*)-(regular|playoffs)$/.exec(key);
  if(!match)return null;
  const batched=['nfl','mlb'].includes(sport)&&typeof coordination?.publishedVersions==='function'&&typeof snapshots.publishedView==='function';
  let versions,readSnapshots=snapshots;
  if(batched) {
    versions=await coordination.publishedVersions(['roster','profiles',key]);
    if(!versions.has('roster')||!versions.has('profiles'))throw new Deferred('Career roster warming',60);
    readSnapshots=snapshots.publishedView(versions);
  }
  let renewedAt=performance.now();
  const checkWork=async()=>{
    if(performance.now()>=upstream.stopAt)throw new Deferred('Worker handover',1);
    if(coordination&&performance.now()-renewedAt>15000){await coordination.renew(job);renewedAt=performance.now();}
  };
  const read=async key=>{
    await checkWork();
    return readSnapshots.read(key);
  };
  const id=Number(match[1]),phase=match[2],roster=await read('roster');
  if(!usable(roster,sport,year,at))throw new Deferred('Career roster warming',60);
  const admitted=await read('profiles');
  if(!roster.data.some(player=>player.id===id)&&!(usable(admitted,sport,year,at)&&admitted.data.some(player=>player.id===id)))throw new InvalidDataset('Player outside prepared profile cohort');
  let previous=baseline(await read(key),sport,year,id,phase,at);
  if(previous&&sport==='nhl') {
    const value=previous.data[0],years=value.checkedYears;
    if(!Array.isArray(years)||!years.length||new Set(years).size!==years.length||
      years.some(y=>!Number.isInteger(y)||y<1900||y>year)||
      value.seasons.length!==years.length||value.seasons.some((row,i)=>row.year!==years[i]||!Array.isArray(row.rows)))previous=null;
  }
  const previousData=previous?.data[0],inputs=[];
  let value,historyCheckedAt=previous?.historyCheckedAt;
  if(sport==='nba') {
    const q=[['player_ids[]',id],['season_type',phase]];
    if(previous)q.push(['seasons[]',year]);
    const rows=await upstream.pages(job,'/nba/v1/stats',q);
    value=nbaCareer(rows,id,phase,year);
    if(previous)value.seasons={...Object.fromEntries(Object.entries(previousData.seasons).filter(([y])=>+y<year)),...value.seasons};
    inputs.push({fetchStartedAt:rows.fetchStartedAt,freshUntil:new Date(stamp(rows.fetchStartedAt)+3600000).toISOString(),usableUntil:new Date(stamp(rows.fetchStartedAt)+604800000).toISOString()});
  } else if(['nfl','mlb'].includes(sport)) {
    if(batched) {
      // A verified retained career needs only this year's observation. Cold
      // careers request their own phase's complete history, not both phases.
      const current=phase==='regular'?'totals':`history-source-${year}-${phase}`;
      const keys=previous?[current]:Array.from({length:year-2001},(_,i)=>i+2002)
        .map(y=>y===year&&phase==='regular'?'totals':`history-source-${y}-${phase}`);
      if(previous&&sport==='nfl'&&phase==='regular')keys.push(...sportTeams.nfl.map(team=>'defense-'+team.id));
      const inputs=await coordination.publishedVersions(keys,{player:id});
      readSnapshots=snapshots.publishedView(new Map([...versions,...inputs]));
    }
    const admittedUsable=usable(admitted,sport,year,at);
    const cohort=new Set([...roster.data,...(admittedUsable?admitted.data:[])].map(player=>player.id));
    // Membership depends on verified body content, not a renewed source date.
    const tag=JSON.stringify([sport,year,phase,roster.digest,admittedUsable?admitted.digest:null]);
    const seasons=[];
    for(let y=2002;y<=year;y++) {
      const saved=previousData?.seasons?.find(row=>row.year===y);
      if(previous&&y<year&&saved){seasons.push(saved);continue;}
      const sharedKey=y===year&&phase==='regular'?'totals':`history-source-${y}-${phase}`;
      await checkWork();
      const shared=totalsCache?await totalsCache.read({key:sharedKey,id,tag,cohort,read,manifest:key=>readSnapshots.manifest(key),
        eligible:value=>usable(value,sport,year,at)&&(sharedKey==='totals'||value.historyYear===y&&value.phase===phase),
        validate:rows=>validateSeasonTotals(rows,y,phase)}):await read(sharedKey);
      await checkWork();
      if(!usable(shared,sport,year,at)||(sharedKey!=='totals'&&(shared.historyYear!==y||shared.phase!==phase)))throw new Deferred('Historical season warming',60);
      if(y===year&&!(stamp(shared.freshUntil)>+at))throw new Deferred('Historical season refreshing',60);
      if(previous&&y===year&&stamp(shared.freshUntil)<=+at+CAREER_REFRESH_LEAD_SECONDS*1000)throw new Deferred('Historical season refreshing',60);
      const rows=totalsCache?shared.data:validateSeasonTotals(shared.data,y,phase).filter(row=>row.player.id===id);
      seasons.push({year:y,rows});inputs.push({fetchStartedAt:shared.fetchStartedAt,freshUntil:shared.freshUntil,usableUntil:shared.usableUntil});
    }
    if(sport==='nfl') {
      // The native parser uses game logs only to attribute a reported season
      // total to its historical teams. An empty totals season has no line to
      // attribute, including a verified empty current playoff season.
      const needsTeams=seasons.some(season=>(!previous||season.year===year)&&season.rows.length);
      let games=[];
      if(needsTeams) {
        // Regular current-season game logs are already fully paginated for the
        // team totals' player cohort by the defense job. Reuse that observation
        // only for a returning career with all earlier years checked, and only
        // when metadata proves this player was in that exact query. An omitted
        // covered player is verified empty; legacy coverage is never inferred.
        let shared;
        if(previous&&phase==='regular') {
          const candidates=new Set([roster.data.find(player=>player.id===id)?.team?.id,
            ...seasons.find(season=>season.year===year).rows.map(row=>row.player?.team?.id)]);
          for(const team of candidates)if(sportTeams.nfl.some(row=>row.id===team)) {
            const value=await read('defense-'+team);
            if(usable(value,sport,year,at)&&stamp(value.fetchStartedAt)<=+at&&stamp(value.freshUntil)>+at&&
              stamp(value.fetchStartedAt)<=stamp(value.freshUntil)&&stamp(value.freshUntil)<=stamp(value.usableUntil)&&Array.isArray(value.data)&&
              Array.isArray(value.gameLogPlayers)&&value.gameLogPlayers.includes(id)) {shared=value;break;}
          }
        }
        if(shared) {
          games=shared.data.filter(row=>row.player?.id===id).map(projectHistoricalTeamRow);
          inputs.push({fetchStartedAt:shared.fetchStartedAt,freshUntil:shared.freshUntil,usableUntil:shared.usableUntil});
        } else {
          const q=[['player_ids[]',id],['season_types[]',phase==='regular'?2:3],...(previous?[['seasons[]',year]]:[])];
          games=await upstream.pages(job,'/nfl/v1/stats',q);
          inputs.push({fetchStartedAt:games.fetchStartedAt,freshUntil:new Date(stamp(games.fetchStartedAt)+3600000).toISOString(),usableUntil:new Date(stamp(games.fetchStartedAt)+604800000).toISOString()});
        }
      }
      validateNFLTeamGames(games,id,year,phase,Boolean(previous));
      for(const season of seasons)if(!previous||season.year===year)season.games=games.filter(row=>row.game.season===season.year);
    }
    value={seasons,checkedYears:seasons.map(row=>row.year),latestCheckedSeason:year};
  } else if(sport==='nhl') {
    let years,goalie,fallback;
    if(previous) {
      years=[...new Set([...previousData.checkedYears,year])].sort((a,b)=>a-b);
      const active=roster.data.find(player=>player.id===id);
      goalie=active?active.position_code==='G':previousData.goalie;
      if(previousData.coverageStart!==undefined) {
        fallback=await nhlProfileObservation({id,year,at,read});
        const start=fallback.birthYear-1;
        if(previousData.coverageStart!==start||years.length!==year-start+1||years.some((y,i)=>y!==start+i))
          throw new InvalidDataset('Invalid career coverage',{sport,expectedPlayer:id,rowCount:years.length,expectedSeason:year});
        if(stamp(fallback.deadlines.freshUntil)<=+at+CAREER_REFRESH_LEAD_SECONDS*1000)throw new Deferred('Historical season refreshing',60);
        goalie=fallback.goalie;
      }
    } else {
      const detail=await upstream.pages(job,'/nhl/v1/players',[['player_ids[]',id]]);
      if(detail.length===0) {
        fallback=await nhlProfileObservation({id,year,at,read});
        // Search every possible season, starting before the verified birth
        // year. An empty year is kept only after its successful source read.
        // This is an exhaustive bound, not an inferred debut or team history.
        years=Array.from({length:year-fallback.birthYear+2},(_,i)=>fallback.birthYear-1+i);
        goalie=fallback.goalie;
      } else {
        if(detail.length!==1||detail[0].id!==id||!Array.isArray(detail[0].teams))throw new InvalidDataset('Invalid career biography',{
          sport,rowCount:detail.length,expectedPlayer:id,actualPlayer:detail[0]?.id??null,hasTeams:Array.isArray(detail[0]?.teams)
        });
        const recorded=detail[0].teams.map(team=>team.season);
        if(!recorded.length||recorded.some(y=>!Number.isInteger(y)||y<1900||y>year))throw new InvalidDataset('Invalid career coverage',{
          sport,expectedPlayer:id,rowCount:recorded.length,expectedSeason:year,invalidSeasons:recorded.some(y=>!Number.isInteger(y)||y<1900||y>year)
        });
        years=[...new Set([...recorded,year])].sort((a,b)=>a-b);
        goalie=detail[0].position_code==='G';
      }
      inputs.push({fetchStartedAt:detail.fetchStartedAt,freshUntil:new Date(stamp(detail.fetchStartedAt)+3600000).toISOString(),usableUntil:new Date(stamp(detail.fetchStartedAt)+604800000).toISOString()});
    }
    if(fallback)inputs.push({fetchStartedAt:fallback.fetchStartedAt,...fallback.deadlines});
    const seasons=[];
    for(const y of years) {
      const saved=previousData?.seasons?.find(row=>row.year===y);
      if(previous&&y<year&&saved){seasons.push(saved);continue;}
      const sourceRows=fallback&&y===year&&phase==='regular'?observed(fallback.rows,fallback.fetchStartedAt)
        :await upstream.pages(job,`/nhl/v1/players/${id}/season_stats`,[['season',y],['postseason',phase==='playoffs'?'true':'false']],{document:true});
      const observation=verifiedNhlSeasonObservation(sourceRows,{player:id,season:y,phase}),rows=observation.rows;
      const names=new Set();
      for(const [rowIndex,row] of rows.entries()) {
        const invalidName=typeof row?.name!=='string'||!row.name,duplicateName=names.has(row?.name),
          wrongSeason=row?.season!==undefined&&row.season!==y,
          wrongPostseason=row?.postseason!==undefined&&row.postseason!==(phase==='playoffs');
        if(invalidName||duplicateName||wrongSeason||wrongPostseason)throw new InvalidDataset('Invalid hockey season scope',{
          sport,expectedPlayer:id,expectedSeason:y,rowIndex,rowCount:rows.length,invalidName,duplicateName,wrongSeason,wrongPostseason,
          actualSeason:row?.season??null,seasonType:typeof row?.season,postseason:row?.postseason??null,postseasonType:typeof row?.postseason
        });
        names.add(row.name);
      }
      seasons.push({year:y,rows,...(observation.correction?{sourceCorrection:observation.correction}:{})});
      inputs.push({fetchStartedAt:rows.fetchStartedAt,freshUntil:new Date(stamp(rows.fetchStartedAt)+3600000).toISOString(),usableUntil:new Date(stamp(rows.fetchStartedAt)+604800000).toISOString()});
    }
    value={seasons,checkedYears:years,latestCheckedSeason:year,goalie,...(fallback?{coverageStart:fallback.birthYear-1}:{})};
  }
  if(!inputs.length)throw new InvalidDataset('Missing career observations');
  const fetched=new Date(Math.min(...inputs.map(row=>stamp(row.fetchStartedAt)))).toISOString();
  historyCheckedAt??=fetched;
  value.updated=fetched;value.player=id;value.phase=phase;
  const data=observed([value],fetched);
  const usableUntil=new Date(Math.min(stamp(historyCheckedAt)+30*86400000,...inputs.map(row=>stamp(row.usableUntil)))).toISOString();
  const freshUntil=new Date(Math.min(stamp(usableUntil),...inputs.map(row=>stamp(row.freshUntil)))).toISOString();
  return {data,fresh:3600,usable:604800,next:3600,deadlines:{freshUntil,usableUntil},extra:{player:id,phase,historyCheckedAt}};
}
