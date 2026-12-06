import {Deferred} from './coordination.mjs';
import {InvalidDataset} from './dataset-error.mjs';
import {hockeyStatKeys,sportTeams} from './sport-registry.mjs';
import {sharedRefreshLead} from './cadence.mjs';

export function usableProfileInput(value,sport,year,at) {
  return value?.schemaVersion===1&&value.complete===true&&value.sport===sport&&value.season===year&&Array.isArray(value.data)&&
    /^\d+$/.test(String(value.generation))&&Date.parse(value.fetchStartedAt)<=+at+5000&&Date.parse(value.fetchStartedAt)<=Date.parse(value.freshUntil)&&
    Date.parse(value.freshUntil)<=Date.parse(value.usableUntil)&&Date.parse(value.usableUntil)>+at;
}
export function profileInputKeys(sport) {
  if(sport==='nfl')return ['totals',...sportTeams.nfl.map(team=>'totals-'+team.id),...Array.from({length:18},(_,i)=>'fantasy-week-'+(i+1))];
  if(sport==='mlb')return ['totals'];
  if(sport==='nhl')return hockeyStatKeys.map(key=>'metric-'+key);
  return []; // The existing NBA leaders intentionally use the active roster.
}

// Some current NHL statistics identities are absent from the player directory.
// Use only matching, complete prepared observations; never alias another ID or
// infer a team/history from a leader's name.
export async function nhlProfileObservation({id,year,at,read}) {
  const fields=['id','first_name','last_name','full_name','position_code','shoots_catches','height_in_inches','weight_in_pounds','birth_date','birth_place'];
  const inputs=[],rows=[];let player,identity;
  for(const metric of hockeyStatKeys) {
    const snapshot=await read('metric-'+metric);
    if(!usableProfileInput(snapshot,'nhl',year,at)||Date.parse(snapshot.freshUntil)<=+at)throw new Deferred('Hockey identity sources warming',60);
    inputs.push(snapshot);
    const matches=snapshot.data.filter(row=>row.player?.id===id);
    if(matches.length>1)throw new InvalidDataset('Wrong prepared biography',{sport:'nhl',expectedPlayer:id,rowCount:matches.length});
    if(!matches.length)continue;
    const row=matches[0],candidate=Object.fromEntries(fields.filter(key=>row.player[key]!==undefined).map(key=>[key,row.player[key]]));
    const fingerprint=JSON.stringify(candidate);
    if(row.season!==year||row.postseason!==false||row.name!==metric||
      row.value!==null&&(typeof row.value!=='number'||!Number.isFinite(row.value))||identity&&identity!==fingerprint)
      throw new InvalidDataset('Wrong prepared biography',{sport:'nhl',expectedPlayer:id,rowCount:rows.length+1});
    identity=fingerprint;player=candidate;
    rows.push({name:row.name,value:row.value,season:year,postseason:false});
  }
  const birth=player?.birth_date,birthYear=Number(String(birth).slice(0,4));
  if(!player||![player.first_name,player.last_name,player.full_name].some(value=>typeof value==='string'&&value.trim())||
    typeof birth!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(birth)||!Number.isFinite(Date.parse(birth))||
    new Date(birth).toISOString().slice(0,10)!==birth||Date.parse(birth)>+at||birthYear<1901||birthYear>year||year-birthYear>120||
    !['C','L','R','D','G'].includes(player.position_code))throw new InvalidDataset('Wrong prepared biography',{sport:'nhl',expectedPlayer:id,invalidName:!player});
  const deadlines=Object.fromEntries(['freshUntil','usableUntil'].map(key=>[key,new Date(Math.min(...inputs.map(row=>Date.parse(row[key])))).toISOString()]));
  const fetchStartedAt=new Date(Math.min(...inputs.map(row=>Date.parse(row.fetchStartedAt)))).toISOString();
  return {player,rows,birthYear,goalie:player.position_code==='G',fetchStartedAt,deadlines};
}

export async function collectProfiles({sport,key,year,job,upstream,snapshots,coordination,now}) {
  const bio=/^bio-([1-9]\d*)$/.exec(key);
  if(key!=='profiles'&&!bio)return null;
  const at=now(),roster=await snapshots.read('roster');
  if(!usableProfileInput(roster,sport,year,at))throw new Deferred('Profile inputs warming',60);
  const previous=await snapshots.read('profiles');
  if(bio) {
    const id=Number(bio[1]);
    if(!usableProfileInput(previous,sport,year,at)||!previous.data.some(player=>player.id===id))throw new Deferred('Profile admission warming',60);
    const data=sport==='nhl'?await upstream.pages(job,'/nhl/v1/players',[['player_ids[]',id]])
      :await upstream.pages(job,`/${sport}/v1/players/${id}`,[],{document:true,object:true});
    if(sport==='nhl'&&data.length===0) {
      const observation=await nhlProfileObservation({id,year,at,read:key=>snapshots.read(key)});
      const fetched=new Date(Math.min(Date.parse(data.fetchStartedAt),Date.parse(observation.fetchStartedAt))).toISOString();
      const deadlines=Object.fromEntries([['freshUntil',3600],['usableUntil',604800]].map(([key,seconds])=>
        [key,new Date(Math.min(Date.parse(observation.deadlines[key]),Date.parse(data.fetchStartedAt)+seconds*1000)).toISOString()]));
      if(Date.parse(deadlines.freshUntil)<=+at+sharedRefreshLead(key,1800)*1000)throw new Deferred('Hockey identity sources refreshing',60);
      const fallback=[observation.player];Object.defineProperty(fallback,'fetchStartedAt',{value:fetched});
      return {data:fallback,fresh:3600,usable:604800,next:1800,deadlines,
        extra:{player:id,biographySource:'prepared-season-statistics'}};
    }
    if(data.length!==1||data[0].id!==id||![data[0].first_name,data[0].last_name,data[0].full_name].some(value=>typeof value==='string'&&value.trim()))throw new InvalidDataset('Wrong prepared biography',{
      sport,rowCount:data.length,expectedPlayer:id,actualPlayer:data[0]?.id??null,
      invalidName:![data[0]?.first_name,data[0]?.last_name,data[0]?.full_name].some(value=>typeof value==='string'&&value.trim())
    });
    return {data,fresh:86400,usable:604800,next:86400,extra:{player:id}};
  }
  const active=new Set(roster.data.map(player=>player.id)),ids=new Set(active),prior=new Map();
  if(usableProfileInput(previous,sport,year,at))for(const member of previous.data) {
    if(!Number.isSafeInteger(member.id)||member.id<1)throw new InvalidDataset('Invalid profile admission');
    ids.add(member.id);prior.set(member.id,member);
  }
  let renewedAt=performance.now();
  for(const source of profileInputKeys(sport)) {
    if(performance.now()>=upstream.stopAt)throw new Deferred('Worker handover',1);
    if(coordination&&performance.now()-renewedAt>15000){await coordination.renew(job);renewedAt=performance.now();}
    const snapshot=await snapshots.read(source);
    // Independent outages do not revoke previously admitted current-season
    // players. A recovering source wakes this job to admit its newly visible IDs.
    if(!usableProfileInput(snapshot,sport,year,at))continue;
    for(const row of snapshot.data) {
      if(source.startsWith('fantasy-week-')&&row.position==='DST'&&row.player==null)continue;
      const id=row.player?.id;
      if(!Number.isSafeInteger(id)||id<1)throw new InvalidDataset('Invalid visible profile identity');
      ids.add(id);
    }
  }
  if(ids.size>10000)throw new InvalidDataset('Profile cohort bound exceeded');
  const data=[...ids].sort((a,b)=>a-b).map(id=>({id,active:active.has(id)}));
  Object.defineProperty(data,'fetchStartedAt',{value:at.toISOString()});
  const admissions=data.filter(member=>!prior.has(member.id)),biographies=data.filter(member=>!member.active&&prior.get(member.id)?.active!==false);
  return {data,fresh:3600,usable:604800,next:300,admissions,biographies};
}
