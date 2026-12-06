import {sportTeams} from '../lib/sport-registry.mjs';

const espnTeamIDs = new Map(sportTeams.nfl.map(team => [team.appID, team.id]));
const kickoffMinute = date => Math.floor(Date.parse(date) / 60000);
const matchup = (home, away, date) => JSON.stringify([home, away, kickoffMinute(date)]);

export function parseNFLBroadcasts(payload, season) {
  if (!Array.isArray(payload?.events) || !payload.events.length || payload.events.length > 400) {
    throw Error('Invalid ESPN NFL schedule');
  }
  const results = new Map();
  for (const event of payload.events) {
    if (event.season?.year !== season || ![2, 3].includes(event.season.type)) continue;
    const competition = event.competitions?.[0];
    const home = espnTeamIDs.get(competition?.competitors?.find(team => team.homeAway === 'home')?.team?.id);
    const away = espnTeamIDs.get(competition?.competitors?.find(team => team.homeAway === 'away')?.team?.id);
    const date = competition?.date ?? event.date;
    if (!home || !away || home === away || !Number.isFinite(kickoffMinute(date))) continue;
    if (typeof event.id !== 'string' || !/^\d+$/.test(event.id) || results.has(event.id)) {
      throw Error('Invalid ESPN NFL event identity');
    }
    const geo = competition.geoBroadcasts ?? [];
    const names = geo.length ? geo.filter(row => row.region === 'us' && row.lang === 'en' &&
      ['TV', 'Streaming'].includes(row.type?.shortName)).map(row => row.media?.shortName) :
      (competition.broadcasts ?? []).filter(row => row.market === 'national').flatMap(row => row.names ?? []);
    const broadcast = [...new Set(names.filter(name => typeof name === 'string' && name.trim() && name.length <= 48)
      .map(name => name.trim().replace(/^Fox$/, 'FOX')))].join(' / ');
    results.set(event.id, {id: event.id, matchup: matchup(home, away, date), broadcast});
  }
  if (!results.size) throw Error('Empty ESPN NFL schedule');
  return [...results.values()].sort((a,b) => a.id.localeCompare(b.id));
}

export function nflBroadcastsByMatchup(rows) {
  const matches = new Map();
  for (const {matchup, broadcast} of rows) {
    // Never choose between two source events that resolve to the same game.
    matches.set(matchup, matches.has(matchup) ? '' : broadcast);
  }
  return matches;
}

export function withNFLBroadcast(game, matches) {
  const broadcast = matches.get(matchup(game.home_team?.id, game.visitor_team?.id, game.date));
  return broadcast ? {...game, broadcast} : game;
}

export async function fetchNFLBroadcasts(fetcher, season) {
  const url = new URL('https://site.api.espn.com/apis/site/v2/sports/football/nfl/scoreboard');
  url.searchParams.set('dates', season);
  url.searchParams.set('limit', 1000);
  const response = await fetcher(url, {redirect: 'error', signal: AbortSignal.timeout(15000),
    headers: {'User-Agent': 'HubBallCollector/1', Accept: 'application/json'}});
  if (!response.ok) {
    await response.body?.cancel();
    throw Error('ESPN NFL schedule HTTP ' + response.status);
  }
  const chunks = [];
  let bytes = 0;
  for await (const chunk of response.body) {
    bytes += chunk.byteLength;
    if (bytes > 16*1024*1024) throw Error('ESPN NFL schedule exceeds size bound');
    chunks.push(chunk);
  }
  return parseNFLBroadcasts(JSON.parse(Buffer.concat(chunks)), season);
}
