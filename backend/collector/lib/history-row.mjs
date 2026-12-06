// Career aggregation consumes these counts; keep checkpoint projection in sync.
export const careerStatKeys = Object.freeze([
  'pts','reb','ast','stl','blk','fgm','fga','fg3m','fg3a','ftm','fta','oreb','dreb','turnover','pf','plus_minus'
]);

function pick(value, keys) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return value;
  return Object.fromEntries(keys.filter(key => Object.hasOwn(value,key)).map(key => [key,value[key]]));
}

// A game log repeats large player, team and game descriptions on every row.
// Retain every field used for identity, final-state validation and aggregation.
// Missing/invalid values stay missing/invalid; projection never repairs a feed.
export function projectCareerRow(row) {
  if (!row || typeof row !== 'object' || Array.isArray(row)) return row;
  const result=pick(row,['id','min',...careerStatKeys]);
  for (const [key,fields] of Object.entries({
    player:['id'],team:['abbreviation'],
    game:['id','season','postseason','postponed','status_state','status']
  })) if (Object.hasOwn(row,key)) result[key]=pick(row[key],fields);
  return result;
}
export function projectDefenseRow(row) {
  if(!row||typeof row!=='object'||Array.isArray(row))return row;
  return {...pick(row,['id','passes_defended']),player:pick(row.player,['id']),
    team:pick(row.team,['abbreviation']),
    game:pick(row.game,['id','season','postseason','status_state'])};
}

// The app consumes totals, not repeated scoring definitions in every row.
export function projectFantasyRow(row) {
  return {id:row.id,season:row.season,week:row.week,position:row.position,collected_at:row.collected_at,
    team:row.team,game:row.game&&{id:row.game.id},player:row.player&&{id:row.player.id,first_name:row.player.first_name,last_name:row.player.last_name},
    fantasy_points:row.fantasy_points?.filter(points=>['ppr','half_ppr','standard'].includes(points.scoring_format?.key)).map(points=>({
      scoring_format:{key:points.scoring_format.key,season:points.scoring_format.season},total_points:points.total_points}))};
}

export function projectHistoricalTeamRow(row) {
  if(!row||typeof row!=='object'||Array.isArray(row))return row;
  return {player:pick(row.player,['id']),game:pick(row.game,['id','season','postseason']),team:pick(row.team,['abbreviation'])};
}
