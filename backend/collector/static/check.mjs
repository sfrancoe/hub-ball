// Sample the same files nginx serves. Store measurements outside the public tree.
import {DatabaseSync} from 'node:sqlite';
import {readFileSync, readdirSync, statSync} from 'node:fs';
import {join, relative} from 'node:path';
import {sportTeams} from '../lib/sport-registry.mjs';
import {sports, sportSeason, gameTime} from '../lib/sports.mjs';

const [root, database] = process.argv.slice(2);
if (!root || !database) throw Error('Usage: check.mjs PUBLIC_DIRECTORY PRIVATE_MEASUREMENTS.sqlite');
const db = new DatabaseSync(database);
db.exec(`CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, stamp TEXT, metadata TEXT);
  CREATE TABLE IF NOT EXISTS final_games(path TEXT PRIMARY KEY, observed INTEGER, published INTEGER);
  CREATE TABLE IF NOT EXISTS samples(minute INTEGER PRIMARY KEY, result TEXT);`);
db.exec('PRAGMA busy_timeout=5000; PRAGMA journal_mode=WAL; BEGIN IMMEDIATE');
const files = db.prepare('SELECT * FROM files WHERE path=?');
const saveFile = db.prepare('INSERT OR REPLACE INTO files VALUES (?,?,?)');
const now = Date.now(), today = new Date(now).toISOString().slice(0,10);
const failures = [], seen = new Set(), fresh = {}, blanks = new Set();
const required = new Set(), gameDays = new Set(), scheduledSports = new Set();
const observedFinal = db.prepare('INSERT OR IGNORE INTO final_games(path,observed) VALUES (?,?)');
for (const sport of sports) {
  const base = 'v1/'+sport+'/seasons/'+sportSeason(sport)+'/';
  for (const name of ['stats','standings','scoreboard/'+today,...(sport==='nfl'?['fantasy']:[])])
    required.add(base+name+'.json');
  for (const {id} of sportTeams[sport]) for (const page of ['home','players']) required.add(base+'teams/'+id+'/'+page+'.json');
}
function walk(directory) {
  for (const entry of readdirSync(directory,{withFileTypes:true})) {
    const path=join(directory,entry.name);
    if (entry.isDirectory()) walk(path);
    else if (entry.isFile() && path.endsWith('.json')) inspect(path);
  }
}
function inspect(path) {
  const key = relative(root,path);
  seen.add(key);
  const old = files.get(key);
  try {
    const stat = statSync(path,{bigint:true});
    const stamp = stat.ino+':'+stat.mtimeNs+':'+stat.size;
    let meta;
    if (old?.stamp === stamp) meta=JSON.parse(old.metadata);
    else {
      const doc = JSON.parse(readFileSync(path,'utf8'));
      if (key !== 'v1/'+doc.sport+'/seasons/'+doc.season+'/'+doc.screen+'.json' || !Number.isFinite(Date.parse(doc.generatedAt))) throw Error('Invalid identity');
      meta={parts:{},games:[],finalBox:false};
      for (const [name,part] of Object.entries(doc.sections)) {
        const time=Date.parse(part.fetchStartedAt);
        if (part.resource!==name || !part.complete || !Array.isArray(part.data) || !Number.isFinite(time) || time>now+5000) throw Error('Invalid section '+name);
        meta.parts[name]={time,rows:part.data.length};
        if (doc.screen.startsWith('scoreboard/') && name===doc.screen) {
          meta.games=part.data.map(game=>({id:game.id,state:game.status_state,start:gameTime(doc.sport,game),end:Date.parse(game.end_time_utc ?? game.end_time)}));
        }
        if (doc.screen.endsWith('/box') && name===doc.screen) meta.finalBox=part.data[0]?.game?.status_state==='final';
      }
      if (!Object.keys(meta.parts).length) throw Error('No sections');
      // A rotating dated section legitimately leaves a Home file. Historical
      // scoreboards remain independently addressable, including days with no games.
      for (const [name,part] of Object.entries(old ? JSON.parse(old.metadata).parts : {})) {
        if (name.startsWith('scoreboard/') || name.startsWith('fantasy/weeks/') || name==='fantasy-live') continue;
        if (!meta.parts[name] && doc.screen === 'stats' && (
          doc.sport === 'mlb' && (name === 'players' || name.endsWith('/roster') || /^teams\/\d+\/player-totals\/regular$/.test(name)) ||
          doc.sport === 'nfl' && (name === 'players' || name === 'player-totals/regular' || name.endsWith('/roster')) ||
          doc.sport === 'nhl' && name.endsWith('/roster'))) continue;
        if (!meta.parts[name] || (part.rows && !meta.parts[name].rows)) throw Error('Lost section '+name);
      }
      saveFile.run(key,stamp,JSON.stringify(meta));
    }
    const [_,sport,,year,...suffix]=key.split('/');
    if (+year!==sportSeason(sport)) return;
    const name=suffix.join('/').slice(0,-5);
    if (name.endsWith('/box') && meta.finalBox) {
      db.prepare('UPDATE final_games SET published=coalesce(published,?) WHERE path=?').run(Number(stat.mtimeMs),key);
    }
    if (name.startsWith('scoreboard/')) {
      if (name === 'scoreboard/'+today && meta.games.some(game=>game.state!=='cancelled')) scheduledSports.add(sport);
      if (meta.games.some(game=>game.state==='in_progress' && game.start>now-86400000)) {
        const label=sport+'/live';
        fresh[label]=(fresh[label]??true) && now-meta.parts[name].time < 120000;
      }
      for (const game of meta.games) {
        if (game.state==='final' && game.start >= now-14*86400000 && game.start<=now) {
          const path='v1/'+sport+'/seasons/'+year+'/games/'+game.id+'/box.json';
          observedFinal.run(path,Number.isFinite(game.end)?game.end:now);
        }
        if (game.state==='in_progress' && game.start>now-86400000) gameDays.add(sport);
      }
    }
    if (!required.has(key)) return;
    let expected=[];
    if (name==='standings' || name.startsWith('scoreboard/')) expected=[name];
    if (sport==='nfl' && name==='fantasy') expected=['games'];
    if (name.endsWith('/home')) expected=['standings',name.replace(/home$/,'schedule'),'scoreboard/'+today];
    if (name.endsWith('/players')) {
      const prefix=name.slice(0,-7);
      expected=[prefix+'roster',...(sport==='nba'?['player-averages']:sport==='nhl'?['player-statistics/points']:[prefix+'player-totals/regular'])];
    }
    if (name==='stats') expected=sport==='nba'?['players','player-averages']:sport==='nhl'?['players','player-statistics/points']:
      sport==='mlb'?['player-totals/regular']:sportTeams.nfl.map(team=>'teams/'+team.id+'/player-totals/regular');
    for (const section of expected) if (!meta.parts[section]) blanks.add(key+' '+section);
    for (const [section,part] of Object.entries(meta.parts)) {
      let category='current',seconds=3600;
      if (section.startsWith('scoreboard/')) {
        if (section!=='scoreboard/'+today || name!==section) continue;
        category=meta.games.some(g=>g.state==='in_progress')?'live':'schedule';
        seconds=category==='live'?120:900;
      } else if (sport==='nfl' && name==='fantasy' && section==='games') {
        // Fantasy publishes every 30 minutes using a schedule polled every 10 minutes.
        // Allow five more minutes for collection and publication.
        category='fantasy-schedule'; seconds=45*60;
      } else if (section==='games' || section.endsWith('/schedule')) {
        category='schedule'; seconds=900;
      }
      const label=sport+'/'+category;
      fresh[label]=(fresh[label]??true) && now-part.time < seconds*1000;
    }
  } catch (error) { blanks.add(key); failures.push(key+' '+error.message); }
}
walk(root);
for (const {path} of db.prepare('SELECT path FROM files').iterate()) if (!seen.has(path)) blanks.add(path);
for (const path of required) if (!seen.has(path)) blanks.add(path);
for (const {path,observed,published} of db.prepare('SELECT * FROM final_games WHERE observed>=?').iterate(now-14*86400000)) {
  if (published===null && now-observed<1800000) continue;
  const label=path.split('/')[1]+'/final-box';
  fresh[label]=(fresh[label]??true) && published!==null && published-observed<1800000;
}
const result = {checkedAt:new Date(now).toISOString(), files:seen.size, blanks:blanks.size,
  fresh, gameDays:[...gameDays], scheduledSports:[...scheduledSports], examples:[...failures,...blanks].slice(0,6)};
const minute = Math.floor(now / 60000);
db.prepare('INSERT OR REPLACE INTO samples VALUES (?,?)').run(minute,JSON.stringify(result));
db.exec('COMMIT');
const samples = db.prepare('SELECT result FROM samples WHERE minute>? ORDER BY minute')
  .all(minute-4320).map(row => JSON.parse(row.result));
const misses = {}, observations = {}, scheduled = new Set(), observedLive = new Set();
for (const sample of samples) {
  for (const sport of sample.scheduledSports ?? []) scheduled.add(sport);
  for (const sport of sample.gameDays) observedLive.add(sport);
  for (const [kind, ok] of Object.entries(sample.fresh)) {
    observations[kind] = (observations[kind] ?? 0) + 1;
    if (!ok) misses[kind] = (misses[kind] ?? 0) + 1;
  }
}
const minutesWithBlanks = samples.filter(sample => sample.blanks > 0).length;
const unseenScheduledSports = [...scheduled].filter(sport => !observedLive.has(sport));
const meetsTargets = Object.entries(observations).every(([kind,count]) => (misses[kind] ?? 0) / count <= 0.01);
const passed = samples.length === 4320 && !minutesWithBlanks && meetsTargets &&
  scheduled.size > 0 && !unseenScheduledSports.length;
console.log(JSON.stringify({sample:result,last72Hours:{passed,minutesSampled:samples.length,minutesRequired:4320,
  minutesWithBlanks,observations,misses,unseenScheduledSports}}));
db.close();
