// Career reads on the phone stay static. nginx records only the season, player
// and phase of a miss. File rotation or a missing log cannot block backfill.
import {open} from 'node:fs/promises';
import {validateSeasonTotals,validateNFLTeamGames} from '../lib/careers.mjs';

export async function recentCareerMisses(path,year) {
  if (!path) return [];
  let file;
  try {
    file = await open(path,'r');
    const {size} = await file.stat();
    const buffer = Buffer.alloc(Math.min(size,64*1024));
    const {bytesRead} = await file.read(buffer,0,buffer.length,size-buffer.length);
    const lines = buffer.toString('utf8',0,bytesRead).split('\n');
    if (size > buffer.length) lines.shift();
    return [...new Set(lines.reverse().filter(line=>/^\d{4} [1-9]\d{0,9} (regular|playoffs)$/.test(line))
      .filter(line=>line.startsWith(year+' ')))].map(line=>{
        const [,id,phase] = line.split(' ');
        return {id:Number(id),phase};
      });
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    return [];
  } finally {await file?.close();}
}

// Verify each year for the requested cohort. One season request covers every
// player in the batch, including those with a genuinely empty season.
export async function nflCareerBatch(upstream,year,ids,phase) {
  const years = Array.from({length:year-2001},(_,i)=>2002+i);
  const members = new Map(ids.map(id=>[id,years.map(year=>({year,rows:[],games:[]}))]));
  const params = [['season_types[]',phase==='regular' ? 2 : 3],...ids.map(id=>['player_ids[]',id])];
  const job = {key:'career-nfl-batch'};
  let oldest = Infinity;
  for (const season of years) {
    const rows = await upstream.pages(job,'/nfl/v1/season_stats',[['season',season],...params]);
    oldest = Math.min(oldest,Date.parse(rows.fetchStartedAt));
    for (const row of validateSeasonTotals(rows,season,phase)) {
      const player = members.get(row.player.id);
      if (!player) throw Error('Season total outside requested NFL cohort');
      player[season-2002].rows.push(row);
    }
  }
  const withTotals = ids.filter(id=>members.get(id).some(season=>season.rows.length));
  if (withTotals.length) {
    const logs = await upstream.pages(job,'/nfl/v1/stats',[
      params[0],...withTotals.map(id=>['player_ids[]',id])
    ]);
    oldest = Math.min(oldest,Date.parse(logs.fetchStartedAt));
    const gamesByPlayer = new Map(withTotals.map(id=>[id,[]]));
    for (const row of logs) {
      const games = gamesByPlayer.get(row.player?.id);
      if (!games) throw Error('Game outside requested NFL cohort');
      games.push(row);
    }
    for (const [id,games] of gamesByPlayer) {
      validateNFLTeamGames(games,id,year,phase);
      for (const row of games) members.get(id)[row.game.season-2002].games.push(row);
    }
  }
  const updated = new Date(oldest).toISOString();
  return [...members].map(([player,seasons])=>({player,phase,seasons,checkedYears:years,latestCheckedSeason:year,updated}));
}
