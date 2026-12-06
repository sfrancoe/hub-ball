// The bounded pilot admits only Boston and Philadelphia. IDs are provider IDs.
const teams = Object.freeze({
  2: Object.freeze({id:2,appID:'2',abbreviation:'BOS',name:'Boston Celtics'}),
  23: Object.freeze({id:23,appID:'20',abbreviation:'PHI',name:'Philadelphia 76ers'})
});
export function pilotTeam(id) {
  if (!/^[1-9]\d*$/.test(String(id)) || !teams[id]) throw Error('Invalid single pilot team');
  return teams[id];
}
export function pilotTeams(value) {
  const ids = String(value).split(',');
  if (!ids.length || ids.length > 2 || new Set(ids).size !== ids.length) throw Error('Invalid pilot teams');
  return ids.map(pilotTeam);
}
export const pilotScope = (team,year) => `nba-t${pilotTeam(team).id}-s${year}-`;
