// Derive provisional totals from cumulative box statistics. Recompute from scratch
// each time so a reversed play or a scorer correction can reduce a total.
const formats = ['ppr','half_ppr','standard'];
const offensiveStats = ['passing_yards','passing_touchdowns','passing_interceptions','rushing_yards',
  'rushing_touchdowns','receptions','receiving_yards','receiving_touchdowns','fumbles_lost',
  'extra_points_made','kick_return_touchdowns','punt_return_touchdowns'];
const goalBands = [[0,39],[40,49],[50,59],[60,Infinity]];
function band(ranges, value) {
  return ranges.find(([low,high])=>value>=low && value<=high);
}
function fieldGoal(distance) {
  const range = band(goalBands,distance);
  if (!range) return null;
  return 'field_goals_made_'+(range[0]===60 ? '60_plus' : range.join('_to_'));
}
export function scoringFormats(rows, year) {
  const selected = formats.map(key=>rows.find(row=>row.key===key && row.season===year));
  if (selected.some(row=>row?.rules?.schema_version!==1 || !row.rules.items?.length ||
    row.rules.items.some(rule=>typeof rule.stat!=='string' || rule.is_reverse!==false ||
      !Number.isFinite(rule.points) || !rule.position_points ||
      Object.values(rule.position_points).some(weight=>!Number.isFinite(weight))))) throw Error('Invalid fantasy scoring rules');
  return selected;
}
function offense(row) {
  const stats = Object.fromEntries(offensiveStats.filter(key=>Number.isFinite(row[key])).map(key=>[key,row[key]]));
  if (!Object.keys(stats).length && !Number.isFinite(row.field_goal_attempts)) return null;
  stats.interception_return_touchdowns = row.interception_touchdowns;
  stats.fumble_return_touchdowns = row.fumbles_touchdowns;
  const made = row.field_goals_made;
  if (Number.isInteger(made) && made>=0) {
    if (Number.isInteger(row.field_goal_attempts)) stats.field_goals_missed = row.field_goal_attempts-made;
    // Only the longest make has a known distance. Other makes earn base credit
    // until the official weekly feed supplies the actual distance buckets.
    if (made) {
      const longest = fieldGoal(row.long_field_goal_made);
      stats.field_goals_made_0_to_39 = made-(longest ? 1 : 0);
      if (longest) stats[longest] = (stats[longest] ?? 0)+1;
    }
  }
  return stats;
}
function defense(box, team, opponent) {
  const yards = opponent.total_yards;
  const conceded = team.team.id===box.game.home_team.id ? box.game.visitor_team_score : box.game.home_team_score;
  if (!Number.isFinite(yards) || !Number.isFinite(conceded)) return null;
  const stats = {defensive_sacks:opponent.sacks, defensive_interceptions:opponent.interceptions_thrown,
    opponent_fumble_recoveries:opponent.fumbles_lost, fumble_return_touchdowns:team.defensive_touchdowns};
  for (const type of ['kick_return_touchdowns','punt_return_touchdowns']) {
    stats[type] = box.rows.filter(row=>row.team.id===team.team.id).reduce((sum,row)=>sum+(row[type] ?? 0),0);
  }
  const pointsBand = band([[0,0],[1,6],[7,13],[14,17],[18,21],[22,27],[28,34],[35,45],[46,Infinity]],conceded);
  const yardsBand = band([[-Infinity,99],[100,199],[200,299],[300,349],[350,399],[400,449],[450,499],[500,549],[550,Infinity]],yards);
  if (pointsBand) stats['points_allowed_'+(conceded===0?'0':conceded>=46?'46_plus':pointsBand.join('_to_'))]=1;
  if (yardsBand) stats['yards_allowed_'+(yards<100?'under_100':yards>=550?'550_plus':yardsBand.join('_to_'))]=1;
  return stats;
}
export function liveFantasyRows(box, rules, observed) {
  const {game} = box;
  const rows = [];
  function add(position, player, team, stats) {
    if (!stats) return;
    const fantasy_points = rules.map(({key,season,rules})=>{
      const score = rules.items.reduce((sum,rule)=>sum+(Number.isFinite(stats[rule.stat]) ? stats[rule.stat] : 0)*
        (rule.position_points[position] ?? rule.points),0);
      return {scoring_format:{key,season},total_points:Math.round(score*100)/100};
    });
    rows.push({position, player:player && {id:player.id,first_name:player.first_name,last_name:player.last_name},
      team,game:{id:game.id},week:game.week,season:game.season,collected_at:observed,fantasy_points});
  }
  for (const row of box.rows) {
    const pos = row.player.position_abbreviation;
    const position = pos==='PK'?'K':pos==='FB'?'RB':pos;
    if (['QB','RB','WR','TE','K'].includes(position)) add(position,row.player,row.team,offense(row));
  }
  if (box.teamStats.length===2) {
    for (const team of box.teamStats) add('DST',null,team.team,defense(box,team,box.teamStats.find(other=>other!==team)));
  }
  return rows;
}
