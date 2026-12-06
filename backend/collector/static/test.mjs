import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,readdir,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {CollectorStore} from './store.mjs';
import {Collector} from './collector.mjs';
import {publishScreens} from './screens.mjs';
import {liveFantasyRows,scoringFormats} from './live-fantasy.mjs';
import {sportTeams} from '../lib/sport-registry.mjs';
import {sports} from '../lib/sports.mjs';
import {sportFixture,paginatedSportFixtureResponse} from '../test/sport-fixtures.mjs';

test('NFL broadcasts update team schedules and dated scoreboards independently of game refreshes',async t=>{
  const root=await mkdtemp(join(tmpdir(),'hub-nfl-broadcasts-'));
  const store=new CollectorStore(root);
  t.after(async()=>{store.close();await rm(root,{recursive:true,force:true});});
  const day='2026-11-22',section='scoreboard/'+day;
  let at=new Date(day+'T12:00:00Z'),network='CBS',requests=0;
  const game={id:9,season:2026,date:day+'T18:00:00.000Z',home_team:{id:3},visitor_team:{id:5}};
  const later={...game,id:10,date:day+'T21:00:00.000Z'};
  const snapshot={data:[game,later],generation:'4',sport:'nfl',season:2026,fetchStartedAt:at.toISOString(),
    freshUntil:new Date(+at+3600000).toISOString(),usableUntil:new Date(+at+86400000).toISOString()};
  const scope=store.scope('nfl',2026);
  scope.save('games',snapshot,+at+600000);
  scope.save('scoreboard',{...snapshot,dates:[day]},+at+30000);
  const worker=new Collector({sport:'nfl',store,now:()=>at,log:()=>{},
    fetcher:()=>assert.fail('Broadcast refresh must not contact the stats provider'),
    nflBroadcastFetcher:url=>{
      requests++;
      assert.equal(url.searchParams.get('dates'),'2026');
      if (!network) return new Response(null,{status:503});
      return Response.json({events:[{id:'401',season:{year:2026,type:2},
        competitions:[{date:day+'T18:00Z',competitors:[
          {homeAway:'home',team:{id:'2'}},{homeAway:'away',team:{id:'15'}}
        ],geoBroadcasts:[
          {region:'us',lang:'en',type:{shortName:'TV'},media:{shortName:network}},
          {region:'us',lang:'en',type:{shortName:'Radio'},media:{shortName:'Westwood One'}}
        ]}]}]});
    }});
  const read=async screen=>JSON.parse(await readFile(join(store.root,'v1/nfl/seasons/2026',screen+'.json')));
  const team='teams/3';
  async function assertNetwork(expected) {
    for (const [screen,key] of [[team+'/home',team+'/schedule'],[section,section]]) {
      const part=(await read(screen)).sections[key];
      assert.equal(part.fetchStartedAt,snapshot.fetchStartedAt);
      assert.match(part.generation,/^\d+(?::\d+)*$/);
      assert.deepEqual(part.data.map(row=>row.broadcast),[expected,undefined]);
    }
  }
  await worker.broadcasts();
  await assertNetwork('CBS');
  await worker.broadcasts();
  assert.equal(requests,1);
  at=new Date(+at+3*3600000);network='FOX';
  await worker.broadcasts();
  await assertNetwork('FOX');
  at=new Date(+at+3*3600000);network=null;
  await worker.broadcasts();
  await assertNetwork('FOX');
});

test('Bruins Home covers adjacent local dates after the UTC day rolls over',async t=>{
  const root=await mkdtemp(join(tmpdir(),'hub-nhl-home-rollover-'));
  const store=new CollectorStore(root);
  t.after(async()=>{store.close();await rm(root,{recursive:true,force:true});});
  const scope=store.scope('nhl',2026);
  const observed='2026-12-04T23:55:00.000Z';
  const row=(id,date,home=51)=>({id,season:2026,date,home_team:{id:home},away_team:{id:52}});
  const settled=row(1,'2026-12-03'),live=row(2,'2026-12-04'),upcoming=row(3,'2026-12-07');
  const receipt={sport:'nhl',season:2026,generation:'1',fetchStartedAt:observed,
    freshUntil:'2026-12-05T00:10:00.000Z',usableUntil:'2026-12-07T23:55:00.000Z'};
  scope.save('games',{...receipt,data:[settled,live,upcoming]},0);
  scope.save('scoreboard',{...receipt,generation:'2',dates:['2026-12-04','2026-12-05','2026-12-06'],data:[live]},0);
  const read=async name=>JSON.parse(await readFile(join(store.root,'v1/nhl/seasons/2026',name+'.json'),'utf8'));
  publishScreens(store,scope,'nhl',2026,new Date('2026-12-04T23:59:00Z'),{statistics:false});
  assert.ok((await read('teams/51/home')).sections['scoreboard/2026-12-03']);
  const at=new Date('2026-12-05T01:32:00Z'); // 8:32 p.m. December 4 in Boston.
  publishScreens(store,scope,'nhl',2026,at,{statistics:false});
  for(const id of [51,52]) {
    const home=(await read('teams/'+id+'/home')).sections;
    for(const [day,expected] of [['2026-12-03',[1]],['2026-12-04',[2]],['2026-12-05',[]],
                                 ['2026-12-06',[]],['2026-12-07',[3]]]) {
      const part=home['scoreboard/'+day];
      assert.ok(part,'Home must include '+day);
      assert.deepEqual(part.data.map(x=>x.id),expected);
      assert.equal(part.fetchStartedAt,observed);
      assert.equal(part.usableUntil,receipt.usableUntil);
    }
  }
  const calendar=await read('scoreboard/2026-12-05');
  assert.deepEqual(Object.keys(calendar.sections),['scoreboard/2026-12-04','scoreboard/2026-12-05','scoreboard/2026-12-06']);
});

test('all four sports keep published screens during an hour without collection and catch up after restart',async t=>{
  const root=await mkdtemp(join(tmpdir(),'hub-static-'));
  t.after(()=>rm(root,{recursive:true,force:true}));
  let at=new Date('2026-11-20T14:00:00Z'),store=new CollectorStore(root);
  const errors=[],fetched=new Map(),previous=new Map();
  for(const sport of sports) {
    const fixture=await sportFixture(sport,at);
    fixture.fullStress=true;
    const fetcher=url=>paginatedSportFixtureResponse(sport,fixture,url);
    fetched.set(sport,fetcher);
    const collector=new Collector({sport,store,fetcher,now:()=>at,log:(...msg)=>errors.push(msg)});
    await collector.scores(); await collector.stats(); await collector.boxes();
    for(const team of sportTeams[sport]) {
      const prefix='teams/'+team.id+'/';
      const read=async name=>JSON.parse(await readFile(join(store.root,'v1',sport,'seasons','2026',prefix+name+'.json')));
      const home=await read('home'),players=await read('players');
      assert.equal(home.sections.standings.data.length,sportTeams[sport].length);
      assert.ok(home.sections[prefix+'schedule']);
      assert.ok(home.sections['scoreboard/2026-11-20']);
      assert.ok(players.sections[prefix+'roster'].data.length);
    }
    const files=await readdir(store.root,{recursive:true});
    for(const file of files.filter(path=>path.endsWith('.json'))) previous.set(file,await readFile(join(store.root,file),'utf8'));
  }
  assert.deepEqual(errors,[]);
  store.close();
  at=new Date(+at+3600000);
  for(const [file,text] of previous) {
    assert.equal(await readFile(join(root,'public',file),'utf8'),text);
    assert.ok(+at-Date.parse(JSON.parse(text).sourceFetchedAt)>=3600000);
  }
  store=new CollectorStore(root);
  try {
    for(const sport of sports) {
      const worker=new Collector({sport,store,fetcher:fetched.get(sport),now:()=>at,log:(...msg)=>errors.push(msg)});
      await worker.scores(); await worker.stats();
      const file=join(store.root,'v1',sport,'seasons','2026','standings.json');
      const good=await readFile(file,'utf8');
      assert.equal(JSON.parse(good).sourceFetchedAt,at.toISOString());
      at=new Date(+at+3600000);
      const invalid=new Collector({sport,store,fetcher:async()=>Response.json({data:[]}),now:()=>at,log:()=>{}});
      await invalid.stats();
      assert.equal(await readFile(file,'utf8'),good);
    }
    assert.deepEqual(errors,[]);
  } finally {store.close();}
});

test('an NFL career miss prioritizes both phases, with complete season coverage and last-good retention',async t=>{
  const root=await mkdtemp(join(tmpdir(),'hub-nfl-careers-'));
  const store=new CollectorStore(root);
  t.after(async()=>{store.close();await rm(root,{recursive:true,force:true});});
  let at=new Date('2026-11-20T14:00:00Z'),badYear=null;
  const fixture=await sportFixture('nfl',at);
  const requests=[],errors=[];
  const fetcher=url=>{
    requests.push(new URL(url));
    if (badYear && url.searchParams.get('season')===badYear) return Response.json({data:[],meta:{}});
    return paginatedSportFixtureResponse('nfl',fixture,url);
  };
  const path=join(root,'demand');
  const [a,b]=fixture.players.slice(-2).map(player=>player.id);
  await writeFile(path,['2026 99999999 regular','2025 1 playoffs','bad line',
    '2026 '+a+' regular','2026 '+b+' regular','2026 '+a+' regular'].join('\n')+'\n');
  const worker=new Collector({sport:'nfl',store,fetcher,now:()=>at,careerMissLog:path,log:(...msg)=>errors.push(msg)});
  assert.equal(await worker.update('roster',1800),true);
  await worker.history();
  await worker.history();
  assert.deepEqual(errors,[]);
  const queries=requests.filter(url=>url.pathname.endsWith('/season_stats'));
  assert.equal(queries.length,50);
  for (const url of queries) assert.deepEqual(url.searchParams.getAll('player_ids[]').map(Number).sort(),[a,b].sort());
  const file=(id,phase)=>join(store.root,`v1/nfl/seasons/2026/players/${id}/career/${phase}.json`);
  for (const id of [a,b]) for (const phase of ['regular','playoffs']) {
    const screen=JSON.parse(await readFile(file(id,phase)));
    const section=screen.sections[screen.screen],value=section.data[0];
    assert.equal(value.phase,phase);assert.equal(value.player,id);
    assert.deepEqual(value.checkedYears,Array.from({length:25},(_,i)=>2002+i));
    assert.deepEqual(value.seasons[0],{year:2002,rows:[],games:[]});
    assert.equal(value.seasons.at(-1).rows[0].player.id,id);
    assert.equal(value.seasons.at(-1).games[0].game.postseason,phase==='playoffs');
    assert.equal(value.seasons.at(-1).games[0].team.abbreviation,fixture.players.find(p=>p.id===id).team.abbreviation);
  }
  const before=await readFile(file(a,'regular'),'utf8');
  await worker.history(); // Background publication continues after the requested profiles.
  assert.ok(worker.snapshots.keys('career-').length>4);
  at=new Date(+at+4*86400000);badYear='2012';
  await worker.history();
  assert.match(errors.at(-1).at(-1),/Incomplete pagination/);
  assert.equal(await readFile(file(a,'regular'),'utf8'),before);

  // Even fully paginated empty results cannot blank previously published seasons.
  at=new Date(+at+60000);badYear=null;
  fixture.totals=fixture.totals.filter(row=>row.player.id!==a);
  await worker.history();
  assert.match(errors.at(-1).at(-1),/Incomplete replacement/);
  assert.equal(await readFile(file(a,'regular'),'utf8'),before);
  await worker.history();
  assert.equal(worker.snapshots.read('career-'+b+'-regular').fetchStartedAt,at.toISOString());
});

test('NFL live estimates follow a changed box, a reversed play, and the first final observation',async t=>{
  const root=await mkdtemp(join(tmpdir(),'hub-live-fantasy-'));
  const store=new CollectorStore(root);
  t.after(async()=>{store.close();await rm(root,{recursive:true,force:true});});
  let at=new Date('2026-11-20T14:00:00Z');
  const fixture=await sportFixture('nfl',at);
  const game={...fixture.games.find(row=>row.postseason===false),date:at.toISOString(),status_state:'in_progress'};
  const team=game.home_team, player={id:101,first_name:'Live',last_name:'Receiver',position_abbreviation:'WR'};
  const row={game,player,team,receptions:1,receiving_yards:10,receiving_touchdowns:0};
  const rules=['ppr','half_ppr','standard'].map((key,i)=>({key,season:2026,rules:{schema_version:1,
    items:[['receptions',[1,0.5,0][i]],['receiving_yards',0.1],['receiving_touchdowns',6]].map(([stat,points])=>({stat,points,position_points:{},is_reverse:false}))}}));
  let rulesReads=0;
  const worker=new Collector({sport:'nfl',store,now:()=>at,fetcher:url=>{
    if(url.pathname.endsWith('scoring_formats')) {rulesReads++;return Response.json({data:rules,meta:{next_cursor:null}});}
    if(url.pathname.endsWith('/'+game.id)) return Response.json({data:game});
    return Response.json({data:url.pathname.endsWith('/team_stats')?[]:[row],meta:{next_cursor:null}});
  }});
  const save=key=>worker.snapshots.save(key,{sport:'nfl',season:2026,complete:true,schemaVersion:1,data:[game],
    fetchStartedAt:at.toISOString(),generation:String(+at),usableUntil:new Date(+at+86400000).toISOString()},+at+60000);
  const cycle=async()=>{
    save('games');save('scoreboard');
    assert.equal(await worker.update('box-'+game.id,20),true);
    await worker.liveFantasy();
    const document=JSON.parse(await readFile(join(store.root,'v1/nfl/seasons/2026/fantasy-live.json')));
    return document.sections['fantasy-live'].data[0];
  };
  const totals=data=>data.rows[0].fantasy_points.map(row=>row.total_points);
  assert.deepEqual(totals(await cycle()),[2,1.5,1]);
  at=new Date(+at+21000);row.receiving_touchdowns=1;
  assert.deepEqual(totals(await cycle()),[8,7.5,7]);
  at=new Date(+at+21000);row.receiving_touchdowns=0;game.status_state='final';
  const final=await cycle();
  assert.deepEqual(totals(final),[2,1.5,1]);assert.equal(final.finalObservedAt,at.toISOString());
  at=new Date(+at+30000);assert.equal((await cycle()).finalObservedAt,final.finalObservedAt);
  assert.equal(rulesReads,1);
});

test('live scoring applies the season weights to kick distances, turnovers and defensive tiers',()=>{
  const items=Object.entries({field_goals_made_0_to_39:3,field_goals_made_50_to_59:5,field_goals_missed:-1,
    extra_points_made:1,passing_interceptions:-2}).map(([stat,points])=>({stat,points,is_reverse:false,position_points:{}}));
  for (const [stat,weight] of Object.entries({defensive_sacks:1,defensive_interceptions:2,points_allowed_0:5,yards_allowed_under_100:5})) {
    items.push({stat,points:0,is_reverse:false,position_points:{DST:weight}});
  }
  const rules=scoringFormats(['ppr','standard','half_ppr'].map(key=>({key,season:2026,rules:{schema_version:1,items}})),2026);
  const team={id:1},away={id:3},game={id:17,season:2026,week:5,home_team:team,visitor_team:away,home_team_score:10,visitor_team_score:0};
  const box={game,rows:[{player:{id:1,position_abbreviation:'PK'},team,field_goal_attempts:3,field_goals_made:2,
    long_field_goal_made:54,extra_points_made:1},{player:{id:2,position_abbreviation:'QB'},team:away,passing_interceptions:2}],
    teamStats:[{team,total_yards:120},{team:away,total_yards:60,sacks:3,interceptions_thrown:2}]};
  const rows=liveFantasyRows(box,rules,'2026-10-16T16:00:00Z');
  assert.equal(rows.find(row=>row.position==='K').fantasy_points[0].total_points,8);
  assert.equal(rows.find(row=>row.position==='QB').fantasy_points[0].total_points,-4);
  assert.equal(rows.find(row=>row.position==='DST' && row.team.id===1).fantasy_points[0].total_points,17);
});
