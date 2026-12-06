import {readFile} from 'node:fs/promises';
import {sportTeams,hockeyStatKeys} from '../lib/sport-registry.mjs';
import {sportSeason} from '../lib/sports.mjs';
import {boxDay} from '../lib/boxes.mjs';

const read=async name=>JSON.parse(await readFile(new URL('../../../ios/Hub Ball/HubBallTests/Fixtures/NBA/'+name+'.json',import.meta.url),'utf8'));
export async function sportFixture(sport,at=new Date(),{rosterSize,historyGamesPerSeason=1}={}) {
  if(rosterSize!==undefined&&(!Number.isInteger(rosterSize)||rosterSize<1||rosterSize>100))throw Error('Invalid synthetic roster size');
  if(!Number.isInteger(historyGamesPerSeason)||historyGamesPerSeason<1||historyGamesPerSeason>100)throw Error('Invalid synthetic history size');
  let result;
  if(sport==='nba')result={games:(await read('bdl-schedule')).data,standings:(await read('bdl-standings')).data};
  else if(sport==='nfl')result={games:(await read('bdl-nfl-schedule')).data,standings:(await read('bdl-nfl-standings')).data};
  else if(sport==='mlb')result={games:[(await read('bdl-mlb-game')).data],standings:(await read('bdl-mlb-standings')).data};
  else {
    const sample=await read('bdl-nhl-sample');
    result={games:sample['/nhl/v1/games?game_ids[]=3328325&per_page=100'].data,standings:sample['/nhl/v1/standings?season=2026'].data};
  }
  const season=sportSeason(sport,at);
  // Explicit local fixtures: recorded score/standings fields, synthetic dates
  // and one/two synthetic biographies per team. Never published as real live data.
  for(const row of result.games) {
    row.season=season;row.date=at.toISOString();
    if(sport==='nhl')row.start_time_utc=at.toISOString();
    if(sport==='nba')row.datetime=at.toISOString();
  }
  for(const row of result.standings)row.season=season;
  const richTeams=new Map(result.standings.map(row=>[row.team.id,row.team]));
  result.historyGamesPerSeason=historyGamesPerSeason;
  result.players=sportTeams[sport].flatMap(team=>Array.from({length:rosterSize??(sport==='nba'?1:2)},(_,index)=>({
    id:team.id*10000+index+1,first_name:'Fixture',last_name:team.abbreviation+(index?' Second':''),
    position:sport==='nfl'?index%2?'Linebacker':'Quarterback':sport==='mlb'?index%2?'P':'SS':'G',
    position_abbreviation:sport==='nfl'?index%2?'LB':'QB':undefined,position_code:sport==='nhl'?index%2?'G':'C':undefined,
    ...(sport==='nhl'?{teams:[{...richTeams.get(team.id),season}]}:{team:richTeams.get(team.id)})
  })));
  result.inactivePlayers=sport==='nba'?[]:[{...result.players[0],id:990000001,first_name:'Former',last_name:'Season Leader'},
    ...(sport==='nfl'?[{...result.players[0],id:990000002,first_name:'Former',last_name:'Fantasy Player'}]:[])];
  if(sport==='nba'){result.box=(await read('bdl-box')).data[0];result.lineups=(await read('bdl-lineups')).data;}
  if(sport==='nba')result.averages=result.players.map((player,i)=>({player,stats:{gp:10,team_count:1,pts:20+i,reb:5,ast:6,stl:1,blk:1,fg3m:3,fg_pct:.5,fg3_pct:.4,ft_pct:.8}}));
  if(['nfl','mlb'].includes(sport)) {
    const source=(await read('bdl-'+sport+'-season')).data;
    result.totals=result.players.map((player,i)=>({...(source.find(row=>sport==='mlb'?(i%2?row.pitching_gp>0:row.batting_gp>0):row.player?.position_abbreviation===(i%2?'LB':'QB'))??source[0]),
      player,season,postseason:false,...(sport==='mlb'?{season_type:'regular',team_name:sportTeams.mlb.find(t=>t.id===player.team.id).seasonNames[0]}:{})}));
    result.totals.push({...result.totals[0],player:result.inactivePlayers[0]});
    result.summaries=new Map(sportTeams[sport].map(team=>[team.id,[{...result.totals.find(row=>row.player.team.id===team.id),team:richTeams.get(team.id),season,...(sport==='nfl'?{season_type:2}:{})}]]));
    if(sport==='nfl') {
      result.boxRows=(await read('bdl-nfl-game-stats')).data;
      const source=result.boxRows[0];
      result.defense=[...result.players,result.inactivePlayers[0]].flatMap(player=>Array.from({length:historyGamesPerSeason},(_,game)=>({...source,id:player.id*100+game,player,team:player.team,
        game:{...source.game,id:(player.id*10000+season)*100+game,season,postseason:false,status_state:'final'}})));
      result.fantasy=result.games.filter(game=>game.postseason===false).flatMap(game=>[game.home_team,game.visitor_team].flatMap(team=>{
        const player=result.players.find(player=>player.team.id===team.id);
        return [false,true].map(defense=>({id:game.id*100+team.id+(defense?10000:0),season,week:game.week,team,game:{id:game.id},
          position:defense?'DST':'QB',player:defense?null:player,collected_at:at.toISOString(),
          fantasy_points:['ppr','half_ppr','standard'].map(key=>({scoring_format:{key,season},total_points:defense?-2:12}))}));
      }));
      if(result.fantasy.length)result.fantasy.push({...result.fantasy.find(row=>row.player),id:990000002,player:result.inactivePlayers[1]});
    }
  }
  if(sport==='mlb')result.boxRows=(await read('bdl-mlb-box')).data;
  if(sport==='nhl') {
    const sample=await read('bdl-nhl-sample');
    result.boxRows=sample['/nhl/v1/box_scores?game_ids[]=3328325&per_page=100'].data;
    result.periodRows=sample['/nhl/v1/team_period_stats?game_ids[]=3328325&per_page=100'].data;
    result.metrics=new Map(hockeyStatKeys.map(metric=>[metric,[...result.players,...result.inactivePlayers].map((player,i)=>({player,name:metric,value:metric==='save_pct'?.91:metric==='goals_against_average'?2.5:i+1,season,postseason:false}))]));
    result.summaries=new Map(sportTeams.nhl.map(team=>[team.id,[{name:'goals',value:32,season}]]));
  }
  return result;
}

export function sportFixtureResponse(sport,data,url) {
  const path=url.pathname.slice(`/${sport}/v1/`.length),q=url.searchParams;
  let rows;
  let object=false;
  const allPlayers=[...data.players,...(data.inactivePlayers??[])];
  const gameID=Number(q.get('game_ids[]')??path.split('/')[1]);
  const selected=data.games.find(row=>row.id===gameID);
  if(/^games\/\d+$/.test(path)){rows=selected?[selected]:[];object=true;}
  else if(path==='games')rows=q.has('game_ids[]')?data.games.filter(row=>q.getAll('game_ids[]').includes(String(row.id))):data.games;
  else if(sport==='nba'&&path==='box_scores')rows=data.games.filter(row=>['final','in_progress','suspended'].includes(row.status_state)&&(!q.has('date')||boxDay(sport,row)===q.get('date'))).map(game=>({
    ...game,...Object.fromEntries(['home_team','visitor_team'].map(side=>[side,{...game[side],players:(data.fullStress?data.players.filter(player=>player.team.id===game[side].id):[data.players.find(player=>player.team.id===game[side].id)])
      .map(player=>({...data.box[side].players[0],player}))}]))
  }));
  else if(sport==='nba'&&path==='lineups')rows=selected?['home_team','visitor_team'].map(side=>({
    ...data.lineups[0],game_id:selected.id,team:selected[side],player:data.players.find(player=>player.team.id===selected[side].id)
  })):[];
  else if(sport==='nfl'&&path==='team_stats')rows=selected?[selected.home_team,selected.visitor_team].map(team=>({team,game:selected,
    total_yards:300,net_passing_yards:200,rushing_yards:100,first_downs:20,turnovers:1,penalty_yards:30,possession_time:'30:00'})):[];
  else if(sport==='nfl'&&path==='stats'&&q.has('game_ids[]'))rows=selected?[selected.home_team,selected.visitor_team].flatMap(team=>data.players.filter(player=>player.team.id===team.id).map(player=>({
    ...(data.boxRows.find(row=>row.player.position_abbreviation===player.position_abbreviation)??data.boxRows[0]),player,team,game:selected
  }))):[];
  else if(sport==='mlb'&&path==='stats')rows=data.fullStress&&selected?[selected.home_team,selected.away_team].flatMap(team=>
    data.players.filter(player=>player.team.id===team.id).map(player=>({...data.boxRows[0],game_id:selected.id,team,player}))):data.boxRows;
  else if(sport==='nhl'&&path==='box_scores')rows=data.fullStress&&selected?[selected.home_team,selected.away_team].flatMap(team=>data.players.filter(player=>player.teams.some(row=>row.id===team.id)).map(player=>({
    ...(data.boxRows.find(row=>(row.position==='G')===(player.position_code==='G'))??data.boxRows[0]),player,team,game:selected
  }))):data.boxRows;
  else if(sport==='nhl'&&path==='team_period_stats')rows=data.fullStress&&selected?[selected.home_team,selected.away_team].flatMap(team=>[1,2,3].map(period=>({
    ...data.periodRows[0],game_id:selected.id,team,period
  }))):data.periodRows;
  else if(path==='standings')rows=data.standings;
  else if(/^players\/\d+$/.test(path)){rows=allPlayers.filter(player=>player.id===Number(path.split('/')[1]));object=true;}
  else if(path==='players'||path==='players/active') {
    rows=q.has('player_ids[]')?allPlayers:data.players;
    if(q.has('player_ids[]'))rows=rows.filter(player=>q.getAll('player_ids[]').includes(String(player.id))).map(player=>sport==='nhl'?{...player,teams:[...player.teams,...player.teams.map(team=>({...team,season:team.season-1}))]}:player);
  }
  else if(path==='fantasy/scoring_formats')rows=['ppr','half_ppr','standard'].map((key,index)=>({
    key,season:Number(q.get('season')),rules:{schema_version:1,items:[{stat:'receptions',points:[1,0.5,0][index],position_points:{},is_reverse:false}]}
  }));
  else if(path==='fantasy/weekly_stats')rows=data.fantasy.filter(row=>row.week===Number(q.get('week')));
  else if(path==='season_averages/general')rows=data.averages;
  else if(path==='season_stats') {
    const year=Number(q.get('season')),phase=sport==='nfl'?q.get('season_types[]')==='3':q.get('season_type')==='postseason';
    rows=year>=data.games[0].season-1?data.totals.map(row=>({...row,season:year,postseason:phase,...(sport==='mlb'?{season_type:phase?'postseason':'regular'}:{})})):[];
    if(q.has('team_id'))rows=rows.filter(row=>row.player.team.id===Number(q.get('team_id')));
    if(q.has('player_ids[]'))rows=rows.filter(row=>q.getAll('player_ids[]').includes(String(row.player.id)));
  }
  else if(path==='teams/season_stats'||path==='team_season_stats')rows=data.summaries.get(Number(q.get('team_id')??q.get('team_ids[]')));
  else if(/^teams\/\d+\/season_stats$/.test(path))rows=data.summaries.get(Number(path.split('/')[1]));
  else if(path==='player_stats/leaders')rows=data.metrics.get(q.get('type'));
  else if(sport==='nfl'&&path==='stats') {
    const ids=q.getAll('player_ids[]').map(Number),years=q.getAll('seasons[]').map(Number),phase=q.get('season_types[]')==='3';
    if(ids.length===1 || !years.length) {
      rows=allPlayers.filter(player=>ids.includes(player.id)).flatMap(player=>[data.games[0].season,data.games[0].season-1].filter(y=>!years.length||years.includes(y)).flatMap(y=>Array.from({length:data.historyGamesPerSeason??1},(_,game)=>({
        player,team:player.team,game:{id:(player.id*10000+y)*100+game,season:y,postseason:phase},passes_defended:1
      }))));
    } else rows=data.defense.filter(row=>ids.includes(row.player.id));
  }
  else if(sport==='nba'&&path==='stats') {
    const ids=q.getAll('player_ids[]').map(Number),years=q.getAll('seasons[]').map(Number),phase=q.get('season_type')==='playoffs';
    rows=data.players.filter(player=>ids.includes(player.id)).flatMap(player=>phase&&player.team.id%2===0?[]:[data.games[0].season,data.games[0].season-1].filter(y=>!years.length||years.includes(y)).flatMap(y=>Array.from({length:data.historyGamesPerSeason??1},(_,game)=>({
      id:(player.id*10000+y)*100+game,player,team:player.team,game:{id:(player.id*10000+y)*100+game,season:y,postseason:phase,status:'Final',status_state:'final'},
      min:'32:30',pts:25,reb:5,ast:7,stl:1,blk:1,fgm:10,fga:20,fg3m:3,fg3a:8,ftm:2,fta:3,oreb:1,dreb:4,turnover:2,pf:2,plus_minus:4
    }))));
  }
  else if(sport==='nhl'&&/^players\/\d+\/season_stats$/.test(path)) {
    const id=Number(path.split('/')[1]),year=Number(q.get('season')),phase=q.get('postseason')==='true';
    rows=phase&&id%10000===2?[]:[...data.metrics.values()].flatMap(rows=>rows.filter(row=>row.player.id===id).map(row=>({...row,season:year,postseason:phase})));
  }
  if(!Array.isArray(rows))throw Error('Unknown local fixture dataset');
  return Response.json({data:object?rows[0]:rows,...(path==='standings'||path==='player_stats/leaders'||(sport==='nhl'&&path.endsWith('/season_stats'))?{}:{meta:{next_cursor:null,per_page:100}})});
}

export async function paginatedSportFixtureResponse(sport,data,url) {
  const body=await sportFixtureResponse(sport,data,url).json();
  if(Array.isArray(body.data)&&body.meta&&!(sport==='nba'&&url.pathname.endsWith('/box_scores'))) {
    const cursor=Number(url.searchParams.get('cursor')??0),size=Number(url.searchParams.get('per_page')??100),total=body.data.length;
    if(!Number.isInteger(cursor)||cursor<0||!Number.isInteger(size)||size<1||size>100)throw Error('Invalid synthetic page request');
    body.data=body.data.slice(cursor,cursor+size);body.meta={per_page:size,next_cursor:cursor+size<total?cursor+size:null};
  }
  return Response.json(body);
}
