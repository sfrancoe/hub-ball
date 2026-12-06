// Fixed, bounded acceptance run against the dedicated Hub Ball CDN only.
import http2 from 'node:http2';
import {readFileSync} from 'node:fs';
import {setTimeout as sleep} from 'node:timers/promises';
import {sportSeason} from '../lib/sports.mjs';

const token = readFileSync(process.argv[2],'utf8').trim();
if (!/^[a-f0-9]{48}$/.test(token)) throw Error('Expected private feed key file');
const host = 'https://private.hubballfeeds.app';
const date = new Date().toISOString().slice(0,10);
const paths = Object.entries({nba:2,nfl:1,mlb:4,nhl:51}).flatMap(([sport,id]) =>
  ['standings','teams/'+id+'/home','teams/'+id+'/players','scoreboard/'+date].map(page =>
    '/private/'+token+'/v1/'+sport+'/seasons/'+sportSeason(sport)+'/'+page+'.json'));
const sessions = Array.from({length:8},()=>http2.connect(host));
let next = 0;
function read(path) {
  return new Promise((resolve,reject)=>{
    const session=sessions[next++ % sessions.length];
    const stream=session.request({':path':path,'accept-encoding':'gzip','user-agent':'HubBallPrivateAcceptance/1'});
    let result;
    stream.setTimeout(8000,()=>stream.destroy(new Error('Timed out')));
    stream.on('response',headers=>{
      result={status:headers[':status'],cache:headers['cf-cache-status'],edge:!!headers['cf-ray'],bytes:0};
    });
    stream.on('data',chunk=>{ if(result) result.bytes+=chunk.length; });
    stream.on('end',()=>resolve(result));
    stream.on('error',reject);
    stream.end();
  });
}
try {
  for(const path of paths) {
    await read(path);
    const warm=await read(path);
    if(warm?.status!==200 || warm.cache!=='HIT' || !warm.edge || !warm.bytes) throw Error('Warmup did not confirm a cached 200 at Cloudflare');
  }
  const start=performance.now(),pending=new Set(),duration=60000,rate=725;
  let sent=0,good=0,hits=0,failed=0;
  const latency=[], statusCounts={}, cacheCounts={};
  let transferred=0;
  while(performance.now()-start<duration) {
    const target=Math.min(rate*60,Math.ceil((performance.now()-start+5)*rate/1000));
    while(sent<target) {
      if(pending.size>=rate*2 || failed>10 || good>500 && good-hits>good*0.05) throw Error('Early stop '+JSON.stringify({sent,good,pending:pending.size,hits,failed,transferred,statusCounts,cacheCounts,seconds:(performance.now()-start)/1000}));
      const time=performance.now();
      const task=read(paths[sent++ % paths.length]).then(result=>{
        statusCounts[result?.status]=(statusCounts[result?.status]??0)+1;
        cacheCounts[result?.cache]=(cacheCounts[result?.cache]??0)+1;
        transferred+=result?.bytes??0;
        if(result?.status!==200 || !result.edge || !result.bytes) { failed++; return; }
        good++;
        if(result.cache==='HIT') hits++;
        latency.push(performance.now()-time);
      }).catch(()=>failed++).finally(()=>pending.delete(task));
      pending.add(task);
    }
    await sleep(5);
  }
  await Promise.all(pending);
  latency.sort((a,b)=>a-b);
  console.log(JSON.stringify({seconds:60,requested:sent,successful:good,failed,cacheHits:hits,offeredReadsPerSecond:sent/60,completedReadsPerSecond:good*1000/(performance.now()-start),p95Ms:latency[Math.floor(latency.length*0.95)]}));
  if(failed || good<rate*60*0.999) process.exitCode=1;
} finally { for(const session of sessions) session.destroy(); }
