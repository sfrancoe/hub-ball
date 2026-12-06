import {InvalidDataset} from './dataset-error.mjs';
import {sportTeams} from './sport-registry.mjs';

export const sports=Object.freeze(['nba','nfl','mlb','nhl']);
export function admittedSports(value) {
  const result=String(value).split(',');
  if(!result.length||result.length>4||new Set(result).size!==result.length||result.some(s=>!sports.includes(s)))throw Error('Invalid shared sports');
  return result;
}
export function sportSeason(sport,now=new Date()) {
  if(!sports.includes(sport))throw Error('Invalid sport');
  const parts=new Intl.DateTimeFormat('en-US',{timeZone:'America/New_York',year:'numeric',month:'numeric'}).formatToParts(now);
  const year=Number(parts.find(p=>p.type==='year').value),month=Number(parts.find(p=>p.type==='month').value);
  return year-(sport==='nba'?month<10:sport==='nhl'?month<9:month<3);
}
export const sportScope=(sport,year)=>{
  if(!sports.includes(sport)||!Number.isInteger(year)||year<1900||year>2200)throw Error('Invalid shared scope');
  return `hub-v1-${sport}-s${year}-`;
};
export function knownTeam(sport,id) { return sportTeams[sport]?.some(t=>t.id===id)??false; }
export function gameTeams(sport,row) {
  return sport==='mlb'||sport==='nhl'?[row.home_team?.id,row.away_team?.id]:[row.home_team?.id,row.visitor_team?.id];
}
// The MLB league response includes clubless events with the provider's -1
// sentinel on both sides. They cannot belong to any of the 30 club feeds.
// Keep unknown positive IDs and one-sided unknowns for strict validation.
export function teamGameRows(sport,rows) {
  if(sport!=='mlb'||!rows.some(row=>row.home_team?.id===-1&&row.away_team?.id===-1))return rows;
  const result=rows.filter(row=>!(row.home_team?.id===-1&&row.away_team?.id===-1));
  const observation=Object.getOwnPropertyDescriptor(rows,'fetchStartedAt');
  if(observation)Object.defineProperty(result,'fetchStartedAt',observation);
  return result;
}
export function gameTime(sport,row) { return Date.parse(sport==='nhl'?row.start_time_utc:row.datetime||row.date); }
export function validateGames(sport,rows) {
  const ids=new Set();
  for(const row of rows) {
    if(!Number.isSafeInteger(row.id)||row.id<1||ids.has(row.id)||!Number.isFinite(gameTime(sport,row))||
      gameTeams(sport,row).some(id=>!knownTeam(sport,id))||gameTeams(sport,row)[0]===gameTeams(sport,row)[1])throw new InvalidDataset('Invalid shared game identity',{
        sport,rowIndex:ids.size,rowCount:rows.length,id:row.id,homeTeam:gameTeams(sport,row)[0]??null,awayTeam:gameTeams(sport,row)[1]??null,
        invalidID:!Number.isSafeInteger(row.id)||row.id<1,duplicateID:ids.has(row.id),invalidTime:!Number.isFinite(gameTime(sport,row)),
        unknownTeams:gameTeams(sport,row).some(id=>!knownTeam(sport,id)),sameTeam:gameTeams(sport,row)[0]===gameTeams(sport,row)[1]});
    ids.add(row.id);
  }
  return rows;
}
export function validateStandings(sport,rows) {
  const ids=rows.map(r=>r.team?.id);
  if(ids.length!==sportTeams[sport].length||new Set(ids).size!==ids.length||ids.some(id=>!knownTeam(sport,id))||
    rows.some(row=>!Number.isInteger(row.wins)||row.wins<0||!Number.isInteger(row.losses)||row.losses<0))throw new InvalidDataset('Incomplete shared standings');
  return rows;
}
export function playerTeams(sport,row,season) {
  // Unassigned active MLB players remain visible in the league catalog and
  // retain their original data; they do not belong to a club roster.
  if(sport==='mlb'&&row.team?.id===-1)return [];
  return sport==='nhl'?(row.teams??[]).filter(t=>t.season===season).map(t=>t.id):row.team?.id?[row.team.id]:[];
}
export function validateRoster(sport,rows,season) {
  const ids=new Set(),represented=new Set();
  for(const row of rows) {
    const name=row.full_name||[row.first_name,row.last_name].filter(Boolean).join(' '),teams=playerTeams(sport,row,season);
    if(!Number.isSafeInteger(row.id)||row.id<1||ids.has(row.id)||typeof name!=='string'||!name.trim()||teams.some(id=>!knownTeam(sport,id)))throw new InvalidDataset('Invalid shared player identity',{
      sport,rowIndex:ids.size,rowCount:rows.length,id:row.id,actualTeam:teams[0]??null,invalidID:!Number.isSafeInteger(row.id)||row.id<1,
      duplicateID:ids.has(row.id),invalidName:typeof name!=='string'||!name.trim(),unknownTeams:teams.some(id=>!knownTeam(sport,id))});
    ids.add(row.id);for(const id of teams)represented.add(id);
  }
  if(rows.length>10000||sportTeams[sport].some(t=>!represented.has(t.id)))throw new InvalidDataset('Incomplete league roster',{
    sport,rowCount:rows.length,missingTeams:sportTeams[sport].filter(t=>!represented.has(t.id)).map(t=>t.id)});
  return rows;
}
