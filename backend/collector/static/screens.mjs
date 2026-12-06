import {sportTeams, hockeyStatKeys} from '../lib/sport-registry.mjs';
import {gameTeams, playerTeams} from '../lib/sports.mjs';
import {baseballSeasonTeam} from '../lib/current-stats.mjs';
import {nflBroadcastsByMatchup, withNFLBroadcast} from './nfl-broadcasts.mjs';

function section(source, resource, data=source?.data) {
  if (!source) return null;
  const {sport,season,generation,fetchStartedAt,freshUntil,usableUntil} = source;
  return {schemaVersion:1,complete:true,sport,season,generation,fetchStartedAt,freshUntil,usableUntil,resource,data};
}
const isoDay = time => new Date(time).toISOString().slice(0,10);
const adjacentDays = (day,offsets) => offsets.map(offset => isoDay(Date.parse(day) + offset*86400000));

export function publishScreens(store, snapshots, sport, year, at, {daily=true, statistics=true, fantasy=statistics, details=[]}={}) {
  const read = snapshots.read;
  const write = (path,parts) => store.publish(sport,year,path,parts,at);
  for (const key of details) {
    const value = read(key);
    if (!value) continue;
    const resource = key.startsWith('box-') ? `games/${value.gameID}/box` :
      key.startsWith('career-') ? `players/${value.player}/career/${value.phase}` : `players/${value.player}/bio`;
    write(resource,{[resource]:section(value,resource)});
  }
  if (fantasy && sport === 'nfl') {
    const parts = {games:section(read('games'),'games')};
    for (let week=1;week<=18;week++) {
      const name = 'fantasy/weeks/'+week;
      parts[name] = section(read('fantasy-week-'+week),name);
    }
    write('fantasy',parts);
  }
  if (!daily && !statistics) return;
  const games = read('games'), scores = read('scoreboard'), roster = read('roster'), standings = read('standings');
  const scoreIDs = new Set((scores?.data ?? []).map(game => game.id));
  const byID = new Map((games?.data ?? []).map(game => [game.id,game]));
  for (const game of scores?.data ?? []) {
    if (game.season !== year) continue;
    const prior = byID.get(game.id);
    if (prior && gameTeams(sport,prior).some((team,i)=>team !== gameTeams(sport,game)[i])) throw Error('Conflicting game teams');
    if (!prior || scores.fetchStartedAt >= games.fetchStartedAt) byID.set(game.id,game);
  }
  const broadcasts = sport === 'nfl' ? read('broadcasts') : null;
  const lookup = broadcasts ? nflBroadcastsByMatchup(broadcasts.data) : null;
  const mergedGames = lookup ? [...byID.values()].map(game => withNFLBroadcast(game, lookup)) : [...byID.values()];
  const dated = Map.groupBy(mergedGames,game => String(game.date || game.start_time_utc || game.datetime).slice(0,10));
  const today = isoDay(at);
  const dateParts = (day,offsets=[-1,0,1]) => Object.fromEntries(adjacentDays(day,offsets).map(date => {
    const name = 'scoreboard/'+date;
    const rows = dated.get(date) ?? [];
    const covered = scores?.dates.includes(date);
    // A scheduled game omitted from the score poll retains its original age.
    const useScores = covered && (!games || (scores.fetchStartedAt >= games.fetchStartedAt && rows.every(game => scoreIDs.has(game.id))));
    const part = section(useScores ? scores : games,name,rows);
    if (part && !useScores && covered) part.generation += ':' + scores.generation;
    if (part && broadcasts && rows.length) part.generation += ':' + broadcasts.generation;
    return [name,part];
  }));
  // The NHL Home client reads the local day and both neighbors from this UTC-based file.
  // Around UTC midnight either edge can be two days away. Use the saved schedule
  // for those outer dates, with its original timestamps and without extra upstream polls.
  const todayParts = dateParts(today,sport === 'nhl' ? [-2,-1,0,1,2] : undefined);
  const standingsPart = section(standings,'standings');
  const league = ['nba','nhl'].includes(sport) ? {players:section(roster,'players')} : {};
  const metrics = new Map(hockeyStatKeys.map(metric=>[metric,read('metric-'+metric)]));
  const averages = read('averages'), totals = read('totals');
  if (sport === 'nba') league['player-averages'] = section(averages,'player-averages');
  if (sport === 'mlb') league['player-totals/regular'] = section(totals,'player-totals/regular');
  const addMetrics = (parts,ids) => {
    const active = new Set((roster?.data ?? []).map(player=>player.id));
    for (const [metric,src] of metrics) {
      if (!src) continue;
      const name = 'player-statistics/'+metric;
      const rows = src.data.filter(row => !ids || ids.has(row.player.id)).map(row => ({
        name:metric,season:year,postseason:false,value:row.value,
        player:active.has(row.player.id) ? {id:row.player.id} : row.player
      }));
      parts[name] = section(src,name,rows);
    }
  };
  if (sport === 'nhl' && statistics) addMetrics(league);
  if (statistics) {
    write('standings',{standings:standingsPart});
    for (const player of roster?.data ?? []) {
      const name = 'players/'+player.id+'/bio';
      write(name,{[name]:section(roster,name,[player])});
    }

  }
  if (daily) {
    // Selected local days can straddle provider days. Keep adjacent dates in the same file.
    const days = new Set([today,...(scores?.dates ?? []),...dated.keys()]);
    if (games?.data.length) {
      const sorted = [...days].sort();
      for (let t=Date.parse(sorted[0]);t<=Date.parse(sorted.at(-1));t+=86400000) days.add(isoDay(t));
    }
    for (const day of days) write('scoreboard/'+day,dateParts(day));
  }
  for (const {id} of sportTeams[sport]) {
    const prefix = 'teams/'+id+'/';
    const members = roster?.data.filter(row=>playerTeams(sport,row,year).includes(id)) ?? [];
    const ids = new Set(members.map(row=>row.id));
    const players = {[prefix+'roster']:section(roster,prefix+'roster',members)};
    let teamTotals;
    if (sport === 'mlb') teamTotals = section(totals,prefix+'player-totals/regular',totals?.data.filter(row=>baseballSeasonTeam(row)===id));
    if (sport === 'nfl') teamTotals = section(read('totals-'+id),prefix+'player-totals/regular');
    if (teamTotals) players[teamTotals.resource] = teamTotals;
    if (sport === 'nba') players['player-averages'] = section(averages,'player-averages',averages?.data.filter(row=>ids.has(row.player.id)));
    if (sport === 'nhl') {
      players.players = section(roster,'players',members);
      addMetrics(players,ids);
    }
    const teamStats = {...players,[prefix+'summary']:section(read('summary-'+id),prefix+'summary')};
    if (sport === 'nfl') teamStats[prefix+'defense-games/regular'] = section(read('defense-'+id),prefix+'defense-games/regular');
    if (statistics) {
      write(prefix+'players',sport === 'nfl' ? {...players,[prefix+'defense-games/regular']:teamStats[prefix+'defense-games/regular']} : players);
      for (const [name,part] of Object.entries(teamStats)) {
        if (!name.startsWith(prefix)) continue;
        if (sport === 'nba' && name.endsWith('/roster') || sport === 'nfl' && !name.endsWith('/roster') || name.endsWith('/summary')) league[name]=part;
      }
    }
    if (daily || statistics) {
      const schedule = section(games,prefix+'schedule',mergedGames.filter(game=>gameTeams(sport,game).includes(id)));
      if (schedule && scores) schedule.generation += ':'+scores.generation;
      if (schedule && broadcasts) schedule.generation += ':' + broadcasts.generation;
      write(prefix+'home',{...teamStats,...todayParts,[prefix+'schedule']:schedule,standings:standingsPart});
    }
  }
  if (statistics) write('stats',league);
}
