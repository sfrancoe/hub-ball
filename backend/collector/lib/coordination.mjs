import {sharedRefreshLead} from './cadence.mjs';
import {refreshFailureDescription} from './dataset-error.mjs';

export class Deferred extends Error {
  constructor(reason, seconds = 2) { super(reason); this.seconds = seconds; }
}

export const isAdmissionWait=error=>error instanceof Deferred&&
  ['Provider pacing','Score capacity reserved','Higher priority capacity reserved'].includes(error.message);

// All instances and processes use these rows. No network work runs in a transaction.
export class Coordination {
  constructor(pool, { limit = 12, windowSeconds = 61, spacingMs = 1000, leaseSeconds = 45, scope = '', activeScopes = [scope] } = {}) {
    Object.assign(this, { pool, limit, windowSeconds, spacingMs, leaseSeconds, scope, activeScopes });
    const pilot=s=>typeof s==='string'&&(s===''||/^nba-t[1-9]\d*-s\d{4}-$/.test(s));
    const shared=s=>typeof s==='string'&&/^hub-v1-(nba|nfl|mlb|nhl)-s\d{4}-$/.test(s);
    if(scope && !pilot(scope)&&!shared(scope))throw Error('Invalid job scope');
    if(!Array.isArray(activeScopes)||!activeScopes.length||new Set(activeScopes).size!==activeScopes.length||
      !((activeScopes.length<=2&&activeScopes.every(pilot))||(activeScopes.length<=4&&activeScopes.every(shared)))||
      (scope&&!activeScopes.includes(scope)))throw Error('Invalid active job scopes');
    const ceiling=activeScopes.every(shared)?600:180;
    if (!Number.isInteger(limit) || limit < 1 || limit > ceiling) throw Error('Invalid provisional limit');
  }
  async transaction(fn) {
    const c = await this.pool.connect();
    try { await c.query('BEGIN'); const value = await fn(c); await c.query('COMMIT'); return value; }
    catch (error) { await c.query('ROLLBACK'); throw error; }
    finally { c.release(); }
  }
  logicalKey(key) {
    if(this.scope && !key.startsWith(this.scope))throw Error('Wrong job scope');
    return key.slice(this.scope.length);
  }
  async enqueue(key, priority = 10) {
    key=this.scope+key;
    // A newly observed roster member (55) outranks routine history (50), but
    // stays below Home work. Promote once; repeated admission preserves retry
    // delays and never changes an existing worker's lease.
    await this.pool.query(`INSERT INTO lab_jobs(key,priority) VALUES($1,$2)
      ON CONFLICT(key) DO UPDATE SET priority=excluded.priority,
        due_at=CASE WHEN excluded.priority=55 THEN least(lab_jobs.due_at,clock_timestamp()) ELSE lab_jobs.due_at END
      WHERE lab_jobs.priority<excluded.priority`, [key, priority]);
  }
  async enqueueMany(entries) {
    if(!Array.isArray(entries)||entries.length>1000||entries.some(([key,priority])=>typeof key!=='string'||!key||
      !Number.isInteger(priority)||priority<0||priority>100)||new Set(entries.map(([key])=>key)).size!==entries.length)throw Error('Invalid seed batch');
    if(!entries.length)return;
    await this.pool.query(`INSERT INTO lab_jobs(key,priority) SELECT * FROM unnest($1::text[],$2::integer[])
      ON CONFLICT(key) DO UPDATE SET priority=excluded.priority,
        due_at=CASE WHEN excluded.priority=55 THEN least(lab_jobs.due_at,clock_timestamp()) ELSE lab_jobs.due_at END
      WHERE lab_jobs.priority<excluded.priority`,[entries.map(([key])=>this.scope+key),entries.map(([,priority])=>priority)]);
  }
  async promotePublishedBoxes() {
    const scope=/^hub-v1-(nba|nfl|mlb|nhl)-s(\d{4})-$/.exec(this.scope);
    if(!scope)throw Error('Shared sport scope required');
    // Cold boxes remain below profile/career preparation. Once published, final
    // boxes share the routine refresh class so their real deadlines participate
    // in both claim ordering and provider-slot reservations. Recover the older
    // 48/49 priorities without advancing a due time, retry or active owner's work.
    await this.pool.query(`UPDATE lab_jobs j SET priority=50 FROM lab_versions v
      WHERE j.key=v.key AND starts_with(j.key,$1) AND j.priority IN (48,49)
      AND j.completed_at IS NOT NULL AND j.fresh_until IS NOT NULL AND v.published
      AND (j.lease_until IS NULL OR j.lease_until<clock_timestamp())
      AND v.metadata @> $2::jsonb
      AND ((j.key ~ $3 AND v.metadata->>'gameState'='final')
        OR (j.key ~ $4 AND v.metadata->'dayHadLive'='false'::jsonb))`,
    [this.scope,{schemaVersion:1,sport:scope[1],season:Number(scope[2]),complete:true},
      '^'+this.scope+'box-[1-9][0-9]*$','^'+this.scope+'box-day-[0-9]{4}-[0-9]{2}-[0-9]{2}$']);
  }
  async publishedVersions(keys,{player=null}={}) {
    const scope=/^hub-v1-(nfl|mlb)-s(\d{4})-$/.exec(this.scope);
    if(!scope||player!==null&&(!Number.isSafeInteger(player)||player<1)||!Array.isArray(keys)||keys.length>128||keys.some(key=>typeof key!=='string'||
      !/^(?:roster|profiles|totals|history-source-\d{4}-(?:regular|playoffs)|career-[1-9]\d*-(?:regular|playoffs)|defense-[1-9]\d*)$/.test(key)))
      throw Error('Bounded shared career sources required');
    const requested=new Set(keys.map(key=>this.scope+key));
    // A single committed database snapshot observes the exact versions whose
    // Blob publication has been acknowledged. In-flight versions are omitted;
    // callers defer instead of mixing them with older source observations.
    const {rows}=await this.pool.query(`SELECT key,generation,object_key,digest,metadata
      FROM lab_versions WHERE key=ANY($1::text[]) AND published
      AND ($2::bigint IS NULL OR NOT starts_with(key,$3) OR metadata->'gameLogPlayers' @> jsonb_build_array($2::bigint))`,
    [[...requested],player,this.scope+'defense-']);
    const versions=new Map();
    for(const row of rows) {
      const generation=String(row.generation),metadata=row.metadata;
      if(!requested.has(row.key)||!/^\d{1,19}$/.test(generation)||BigInt(generation)<1n||
        !/^[a-f0-9]{64}$/.test(row.digest)||row.object_key!==`objects/${row.key}/${generation}/${row.digest}`||
        !metadata||Array.isArray(metadata)||metadata.schemaVersion!==1||metadata.complete!==true||
        metadata.sport!==scope[1]||metadata.season!==Number(scope[2])||
        ['objectKey','digest','generation'].some(key=>Object.hasOwn(metadata,key)))throw Error('Invalid published career source');
      versions.set(row.key.slice(this.scope.length),{...metadata,generation,objectKey:row.object_key,digest:row.digest});
    }
    return versions;
  }
  async wakeProfiles() {
    await this.pool.query(`UPDATE lab_jobs SET due_at=least(due_at,clock_timestamp())
      WHERE key=$1 AND (lease_until IS NULL OR lease_until<clock_timestamp())
      AND (failures=0 OR last_error IN ('Profile inputs warming','Profile admission warming'))`,[this.scope+'profiles']);
  }
  async wakeBoxes(keys) {
    if(!Array.isArray(keys)||keys.length>1000||keys.some(key=>!/^box-(?:[1-9]\d*|day-\d{4}-\d{2}-\d{2})$/.test(key)))throw Error('Invalid box wake batch');
    if(!keys.length)return;
    await this.pool.query(`UPDATE lab_jobs SET due_at=least(due_at,clock_timestamp())
      WHERE key=ANY($1::text[]) AND (lease_until IS NULL OR lease_until<clock_timestamp())
      AND (last_error IS NULL OR last_error IN ('Daily box warming','Box statistics warming','Game schedule warming'))`,[[...new Set(keys)].map(key=>this.scope+key)]);
  }
  async wakeCareers(phase,players=null) {
    if(!/^hub-v1-(nfl|mlb)-s\d{4}-$/.test(this.scope)||!['regular','playoffs'].includes(phase)||
      players!==null&&(!Array.isArray(players)||players.length>1000||players.some(id=>!Number.isSafeInteger(id)||id<1)))throw Error('Invalid career wake');
    if(players?.length===0)return;
    await this.pool.query(`UPDATE lab_jobs SET due_at=least(due_at,clock_timestamp())
      WHERE starts_with(key,$1) AND key LIKE $2 AND ($3::text[] IS NULL OR key=ANY($3::text[]))
      AND (lease_until IS NULL OR lease_until<clock_timestamp())
      AND (last_error IS NULL OR last_error IN ('Historical season warming','Historical season refreshing','Career roster warming'))`,
    [this.scope,this.scope+'career-%-'+phase,players===null?null:[...new Set(players)].map(id=>this.scope+'career-'+id+'-'+phase)]);
  }
  async claim(key = null) {
    if(key!==null)key=this.scope+key;
    const scopes=this.scope?[this.scope]:this.activeScopes;
    // If history would have to leave an open slot idle for an imminent score,
    // run that healthy score up to two seconds early. Do not advance retry
    // backoffs, poll an otherwise idle queue, steal leases or bypass the gate.
    // Within one priority, honor published deadlines before cold jobs. Their
    // old enqueue times must not outrank fresh data's actual refresh deadline.
    const { rows } = await this.pool.query(`UPDATE lab_jobs SET
      fence=nextval('lab_generation'), lease_until=clock_timestamp()+make_interval(secs=>$1)
      WHERE key=(SELECT key FROM lab_jobs WHERE (due_at<=clock_timestamp() OR
        ($2::text IS NULL AND key=ANY($4::text[]) AND failures=0 AND last_error IS NULL
          AND due_at<=clock_timestamp()+($5 * interval '1 millisecond')
          AND EXISTS(SELECT 1 FROM lab_gate WHERE id=1 AND NOT disabled
            AND blocked_until<=clock_timestamp() AND next_start<=clock_timestamp())
          AND (SELECT count(*) FROM lab_permits WHERE issued_at>clock_timestamp()-make_interval(secs=>$6))<$7
          AND EXISTS(SELECT 1 FROM lab_jobs waiting WHERE waiting.key<>lab_jobs.key
            AND waiting.due_at<=clock_timestamp() AND waiting.priority<lab_jobs.priority
            AND (waiting.lease_until IS NULL OR waiting.lease_until<clock_timestamp())
            AND waiting.last_error IS DISTINCT FROM 'Roster profiles warming'
            AND waiting.last_error IS DISTINCT FROM 'History batch warming'
            AND waiting.key NOT LIKE 'diagnostic-%'
            AND EXISTS(SELECT 1 FROM unnest($3::text[]) s(scope) WHERE starts_with(waiting.key,s.scope)))))
        AND (lease_until IS NULL OR lease_until<clock_timestamp()) AND ($2::text IS NULL OR key=$2)
        AND ($2::text IS NOT NULL OR key NOT LIKE 'diagnostic-%')
        AND EXISTS(SELECT 1 FROM unnest($3::text[]) s(scope) WHERE starts_with(key,s.scope))
        ORDER BY priority DESC,
          fresh_until ASC NULLS LAST,
          due_at,key FOR UPDATE SKIP LOCKED LIMIT 1)
      RETURNING *`, [this.leaseSeconds,key,scopes,scopes.map(s=>s+'scoreboard'),Math.min(2000,this.spacingMs),this.windowSeconds,this.limit]);
    return rows[0];
  }
  async nextDelay() {
    const {rows:[row]}=await this.pool.query(`SELECT extract(epoch FROM(min(greatest(due_at,
      coalesce(lease_until,'-infinity'::timestamptz)))-clock_timestamp()))*1000 AS ms
      FROM lab_jobs WHERE key NOT LIKE 'diagnostic-%'
      AND EXISTS(SELECT 1 FROM unnest($1::text[]) s(scope) WHERE starts_with(key,s.scope))`,[this.scope?[this.scope]:this.activeScopes]);
    return row.ms===null?1000:Math.max(10,Math.min(1000,Number(row.ms)));
  }
  async renew(job) {
    const r = await this.pool.query(`UPDATE lab_jobs SET lease_until=clock_timestamp()+make_interval(secs=>$3)
      WHERE key=$1 AND fence=$2 AND lease_until>clock_timestamp() RETURNING key`, [job.key, job.fence, this.leaseSeconds]);
    if (!r.rowCount) throw new Deferred('Lease lost');
  }
  async permit(job) {
    const started = performance.now();
    const permit = await this.transaction(async c => {
      const { rows: [gate] } = await c.query(`SELECT *, clock_timestamp() AS now FROM lab_gate WHERE id=1 FOR UPDATE`);
      if (!gate || gate.disabled) throw new Deferred('Provider disabled', 3600);
      if (new Date(gate.blocked_until) > gate.now) throw new Deferred('Provider cooldown', Math.max(2, (gate.blocked_until - gate.now) / 1000));
      // Retry at the shared gate's actual opening. Repeated one-second retries
      // create thousands of no-work transactions and overshoot available slots.
      // This is only a wake-up time; every retry still takes the gate lock and
      // rechecks pacing, quota, cooldown, priority and ownership before spending.
      if (new Date(gate.next_start) > gate.now) throw new Deferred('Provider pacing', (gate.next_start-gate.now)/1000);
      const lease = await c.query('SELECT key,priority FROM lab_jobs WHERE key=$1 AND fence=$2 AND lease_until>clock_timestamp()', [job.key, job.fence]);
      if (!lease.rowCount) throw new Deferred('Lease lost');
      if(this.logicalKey(job.key)!=='scoreboard' && this.spacingMs>0) {
        const due=await c.query(`SELECT j.key,extract(epoch FROM(j.due_at-clock_timestamp())) AS seconds FROM lab_jobs j
          WHERE (j.priority>$3 OR (j.priority=$3 AND
            j.fresh_until < coalesce((SELECT fresh_until FROM lab_jobs WHERE key=$4),'infinity'::timestamptz)))
          AND EXISTS(SELECT 1 FROM unnest($2::text[]) s(scope) WHERE starts_with(j.key,s.scope)) AND j.key NOT LIKE 'diagnostic-%'
          AND j.last_error IS DISTINCT FROM 'Roster profiles warming'
          AND j.last_error IS DISTINCT FROM 'History batch warming'
          AND NOT (coalesce(j.lease_until>clock_timestamp(),false) AND EXISTS(SELECT 1 FROM lab_permits p
            WHERE p.job_key=j.key AND p.job_fence=j.fence))
          AND j.due_at<=clock_timestamp()+($1 * interval '1 millisecond')
          ORDER BY j.priority DESC,j.fresh_until,j.due_at,j.key LIMIT 1`,
        [this.spacingMs,this.activeScopes,lease.rows[0].priority,job.key]);
        // A lower-priority job can win a slot while an urgent job is briefly
        // deferred for pacing. Reserve the next slot for that urgent work, not
        // just scores. Within a priority class, preserve the earliest published
        // freshness deadline so repeated pacing retries cannot starve older data.
        // A roster waiting only on prepared profiles uses saved checkpoints and
        // needs no upstream slot. Reserving one for every readiness poll would
        // repeatedly take capacity away from the very profiles it is waiting on.
        if(due.rowCount)throw new Deferred(/(?:^|-)scoreboard$/.test(due.rows[0].key)
          ?'Score capacity reserved':'Higher priority capacity reserved',Math.max(0.01,Number(due.rows[0].seconds)));
      }
      const count = await c.query(`SELECT count(*)::int AS n,
        extract(epoch FROM(min(issued_at)+make_interval(secs=>$1)-clock_timestamp())) AS wait
        FROM lab_permits WHERE issued_at>clock_timestamp()-make_interval(secs=>$1)`, [this.windowSeconds]);
      if (count.rows[0].n >= this.limit) throw new Deferred('Provider budget', Math.max(1,Math.ceil(Number(count.rows[0].wait))));
      const { rows: [p] } = await c.query('INSERT INTO lab_permits(job_key,job_fence) VALUES($1,$2) RETURNING id', [job.key,job.fence]);
      await c.query(`UPDATE lab_gate SET next_start=clock_timestamp()+($1 * interval '1 millisecond') WHERE id=1`, [this.spacingMs]);
      return p;
    });
    // A delayed permit is consumed, never sent late or refunded.
    if (performance.now() - started > 900) throw new Deferred('Permit expired');
    return permit;
  }
  async block(seconds, disabled = false) {
    await this.pool.query(`UPDATE lab_gate SET blocked_until=greatest(blocked_until,clock_timestamp()+make_interval(secs=>$1)),
      disabled=disabled OR $2 WHERE id=1`, [seconds, disabled]);
  }
  async observe(permit,response,ms) {
    const integer=value=>/^\d{1,9}$/.test(value||'')?Number(value):null;
    await this.pool.query(`UPDATE lab_permits SET status=$2,headers_ms=$3,observed_limit=$4,observed_remaining=$5
      WHERE id=$1 AND status IS NULL`,[permit.id,response?.status||0,ms,
      integer(response?.headers.get('x-ratelimit-limit')),integer(response?.headers.get('x-ratelimit-remaining'))]);
  }
  async finish(job, version, nextSeconds) {
    const key=this.logicalKey(job.key),metadata=version.metadata;
    const freshUntil=Number.isFinite(Date.parse(metadata.freshUntil))?metadata.freshUntil:null;
    const priority=key.startsWith('career-')?50:
      /^defense-[1-9]\d*$/.test(key)&&metadata.sport==='nfl'&&Array.isArray(metadata.gameLogPlayers)?51:
      /^box-day-\d{4}-\d{2}-\d{2}$/.test(key)&&typeof metadata.dayHadLive==='boolean'?(metadata.dayHadLive?91:50):
      /^box-[1-9]\d*$/.test(key)&&['final','in_progress','suspended'].includes(metadata.gameState)?(metadata.gameState==='final'?50:90):null;
    return this.transaction(async c => {
      const shared=this.scope.startsWith('hub-v1-')&&freshUntil!==null;
      // Mixed inputs can have an old earliest fetch but a short current-score
      // deadline. Base the lead on intended cadence, not that misleading span.
      const lead=sharedRefreshLead(key,nextSeconds);
      const r = await c.query(`UPDATE lab_jobs SET completed_at=clock_timestamp(),failures=0,last_error=NULL,fresh_until=$7::timestamptz,
        due_at=CASE WHEN $5::timestamptz IS NULL THEN clock_timestamp()+make_interval(secs=>$3)
          ELSE greatest(clock_timestamp()+interval '1 second',least(clock_timestamp()+make_interval(secs=>$3),
            $5::timestamptz-make_interval(secs=>$6))) END,lease_until=NULL,
        priority=coalesce($4,priority)
        WHERE key=$1 AND fence=$2 AND lease_until>clock_timestamp() RETURNING key`,
      [job.key, job.fence, nextSeconds, priority,shared?freshUntil:null,lead,freshUntil]);
      if (!r.rowCount) throw new Deferred('Stale publisher rejected');
      await c.query(`INSERT INTO lab_versions(key,generation,object_key,digest,metadata) VALUES($1,$2,$3,$4,$5)
        ON CONFLICT(key) DO UPDATE SET generation=excluded.generation,object_key=excluded.object_key,
        digest=excluded.digest,metadata=excluded.metadata,published=false`,
      [job.key, job.fence, version.objectKey, version.digest, version.metadata]);
      await c.query('DELETE FROM lab_checkpoints WHERE job_key=$1 AND retain_until IS NULL', [job.key]);
    });
  }
  async fail(job, error) {
    const seconds = error instanceof Deferred ? error.seconds : job.failures>=2?3600:30*2**job.failures;
    // A relative delay measured before rollback would put the owner behind
    // the actual shared opening. Preserve that absolute gate time instead.
    const pacing=error instanceof Deferred&&error.message==='Provider pacing';
    const result=await this.pool.query(`UPDATE lab_jobs SET lease_until=NULL,
      due_at=CASE WHEN $6 THEN greatest(clock_timestamp(),coalesce((SELECT next_start FROM lab_gate WHERE id=1),clock_timestamp()))
        ELSE clock_timestamp()+make_interval(secs=>$3) END,
      failures=failures+$4,last_error=$5 WHERE key=$1 AND fence=$2
      RETURNING greatest(0,extract(epoch FROM(due_at-clock_timestamp()))*1000) AS retry_after_ms`,
    [job.key, job.fence, seconds, error instanceof Deferred ? 0 : 1, error instanceof Deferred ? error.message : refreshFailureDescription(error),pacing]);
    return result.rows[0]?Number(result.rows[0].retry_after_ms):null;
  }
  async outbox() { return (await this.pool.query('SELECT * FROM lab_versions WHERE NOT published AND ($1::text=\'\' OR starts_with(key,$1)) ORDER BY generation LIMIT 100', [this.scope])).rows; }
  async acknowledge(row) { await this.pool.query('UPDATE lab_versions SET published=true WHERE key=$1 AND generation=$2', [row.key, row.generation]); }
  async register(job, version) {
    const r=await this.pool.query(`INSERT INTO lab_artifacts(object_key,dataset,generation,digest,metadata)
      SELECT $3,$1,$2,$4,$5 WHERE EXISTS(SELECT 1 FROM lab_jobs WHERE key=$1 AND fence=$2 AND lease_until>clock_timestamp())
      RETURNING object_key`,[job.key,job.fence,version.objectKey,version.digest,version.metadata]);
    if(!r.rowCount)throw new Deferred('Lease lost');
  }
  async garbage() {
    const claim=await this.pool.query("UPDATE lab_maintenance SET due_at=clock_timestamp()+interval '30 minutes' WHERE id=1 AND due_at<=clock_timestamp() RETURNING id");
    if(!claim.rowCount)return [];
    await this.pool.query("DELETE FROM lab_permits WHERE issued_at<clock_timestamp()-interval '1 day'");
    await this.pool.query("DELETE FROM lab_checkpoints WHERE updated_at<clock_timestamp()-interval '1 day' OR retain_until<=clock_timestamp()");
    await this.pool.query("DELETE FROM lab_invocations WHERE received_at<clock_timestamp()-interval '3 minutes'");
    return (await this.pool.query(`SELECT object_key,dataset FROM (
      SELECT *,row_number() OVER(PARTITION BY dataset ORDER BY generation DESC) AS rank FROM lab_artifacts
    ) a WHERE a.rank>3 AND a.created_at<clock_timestamp()-interval '1 hour'
      AND NOT EXISTS(SELECT 1 FROM lab_versions v WHERE v.object_key=a.object_key)
      ORDER BY a.created_at LIMIT 100`)).rows;
  }
  async checkpoint(key, maxAge, {metadataOnly=false}={}) {
    // One SQL snapshot keeps cursor, byte budget and rows from the same committed
    // observation even when an old worker overlaps a newly fenced owner.
    return (await this.pool.query(`SELECT c.key,c.job_key,c.cursor,c.pages,c.started_at,c.updated_at,c.retain_until,c.source_bytes,c.chunked,
      CASE WHEN c.source_bytes>0 THEN 0 WHEN c.chunked THEN
        (SELECT coalesce(sum(octet_length(p.rows::text)),0) FROM lab_checkpoint_pages p WHERE p.checkpoint_key=c.key)
        ELSE octet_length(c.rows::text) END AS legacy_row_bytes,
      CASE WHEN $3 AND c.cursor IS NOT NULL THEN NULL WHEN c.chunked THEN (SELECT coalesce(jsonb_agg(e.value ORDER BY p.page,e.ordinal),'[]'::jsonb)
        FROM lab_checkpoint_pages p CROSS JOIN LATERAL jsonb_array_elements(p.rows) WITH ORDINALITY e(value,ordinal)
        WHERE p.checkpoint_key=c.key) ELSE c.rows END AS rows
      FROM lab_checkpoints c WHERE c.key=$1 AND c.started_at>clock_timestamp()-make_interval(secs=>$2)
      AND (c.retain_until IS NULL OR c.retain_until>clock_timestamp())`, [key,maxAge,metadataOnly])).rows[0];
  }
  async retainHistory(job,key,rows,startedAt,siblings=[]) {
    if(!Array.isArray(rows)||rows.length>10000||Buffer.byteLength(JSON.stringify(rows))>32*1024*1024)throw Error('History cache bound exceeded');
    // Only the live owner may retain a validated, fully walked response. Expiry
    // is fixed to its first page, never to this write or a sibling cache read.
    return this.transaction(async client=>{
      const r=await client.query(`INSERT INTO lab_checkpoints(key,job_key,rows,cursor,started_at,pages,retain_until)
        SELECT $1,$2,$3,NULL,$5,0,$5::timestamptz+interval '1 hour'
        WHERE EXISTS(SELECT 1 FROM lab_jobs WHERE key=$2 AND fence=$4 AND lease_until>clock_timestamp())
        ON CONFLICT(key) DO UPDATE SET job_key=excluded.job_key,rows=excluded.rows,cursor=NULL,
          started_at=excluded.started_at,retain_until=excluded.retain_until,chunked=false,updated_at=clock_timestamp()
        WHERE lab_checkpoints.started_at<=excluded.started_at RETURNING key`,
      [key,job.key,JSON.stringify(rows),job.fence,startedAt]);
      if(!r.rowCount)throw new Deferred('History cache ownership lost');
      await client.query('DELETE FROM lab_checkpoint_pages WHERE checkpoint_key=$1',[key]);
      // Complete data wakes only dependency waits. Upstream errors/backoffs and
      // active leases are untouched; readers never perform this operation.
      await client.query(`UPDATE lab_jobs SET due_at=least(due_at,clock_timestamp())
        WHERE key=ANY($1::text[]) AND last_error='History batch warming'
        AND (lease_until IS NULL OR lease_until<clock_timestamp())`,[siblings]);
    });
  }
  async discardCheckpoint(job,key) {
    await this.pool.query(`DELETE FROM lab_checkpoints WHERE key=$1 AND job_key=$2 AND retain_until IS NULL
      AND EXISTS(SELECT 1 FROM lab_jobs WHERE key=$2 AND fence=$3 AND lease_until>clock_timestamp())`,[key,job.key,job.fence]);
  }
  async discardInvalidObservation(job) {
    await this.pool.query(`DELETE FROM lab_checkpoints WHERE job_key=$1 AND retain_until IS NULL
      AND EXISTS(SELECT 1 FROM lab_jobs WHERE key=$1 AND fence=$2 AND lease_until>clock_timestamp())`,[job.key,job.fence]);
  }
  async saveCheckpoint(job, key, rows, cursor, startedAt, pages, sourceBytes) {
    const text=JSON.stringify(rows);
    sourceBytes ??= Buffer.byteLength(text);
    if(!Number.isSafeInteger(sourceBytes)||sourceBytes<0||sourceBytes>32*1024*1024)throw Error('Checkpoint byte bound exceeded');
    const r = await this.pool.query(`WITH saved AS (INSERT INTO lab_checkpoints(key,job_key,rows,cursor,started_at,pages,source_bytes)
      SELECT $1,$2,$3,$4,$6,$7,$8 WHERE EXISTS(SELECT 1 FROM lab_jobs WHERE key=$2 AND fence=$5 AND lease_until>clock_timestamp())
      ON CONFLICT(key) DO UPDATE SET rows=excluded.rows,cursor=excluded.cursor,started_at=excluded.started_at,pages=excluded.pages,source_bytes=excluded.source_bytes,chunked=false,updated_at=clock_timestamp()
      RETURNING key), removed AS (DELETE FROM lab_checkpoint_pages p USING saved WHERE p.checkpoint_key=saved.key)
      SELECT key FROM saved`, [key, job.key, text, cursor, job.fence, startedAt,pages,sourceBytes]);
    if (!r.rowCount) throw new Deferred('Lease lost');
  }
  async appendCheckpoint(job,key,rows,cursor,startedAt,pages,sourceBytes) {
    const text=JSON.stringify(rows);
    if(!Array.isArray(rows)||!Number.isInteger(pages)||pages<1||pages>100||
      !Number.isSafeInteger(sourceBytes)||sourceBytes<0||sourceBytes>32*1024*1024||Buffer.byteLength(text)>32*1024*1024)throw Error('Checkpoint page bound exceeded');
    // Single-page feeds keep the existing compact representation and one write.
    if(pages===1)return this.saveCheckpoint(job,key,rows,cursor,startedAt,pages,sourceBytes);
    return this.transaction(async client=>{
      const {rows:[prior]}=await client.query(`SELECT pages,started_at,source_bytes,chunked,retain_until FROM lab_checkpoints
        WHERE key=$1 AND job_key=$2 AND EXISTS(SELECT 1 FROM lab_jobs WHERE key=$2 AND fence=$3 AND lease_until>clock_timestamp())
        FOR UPDATE`,[key,job.key,job.fence]);
      if(!prior)throw new Deferred('Checkpoint ownership lost');
      if(prior.retain_until!==null||prior.pages!==pages-1||+new Date(prior.started_at)!==+new Date(startedAt))throw new Deferred('Checkpoint progress changed',1);
      if(sourceBytes<Number(prior.source_bytes))throw Error('Checkpoint byte counter regressed');
      // A resumed legacy prefix is copied inside PostgreSQL, never downloaded
      // merely to write it back. Page zero may contain several legacy pages.
      if(!prior.chunked)await client.query(`INSERT INTO lab_checkpoint_pages(checkpoint_key,page,rows)
        SELECT key,0,rows FROM lab_checkpoints WHERE key=$1`,[key]);
      await client.query('INSERT INTO lab_checkpoint_pages(checkpoint_key,page,rows) VALUES($1,$2,$3)',[key,pages,text]);
      const result=await client.query(`UPDATE lab_checkpoints SET rows='[]'::jsonb,chunked=true,cursor=$4,pages=$5,
        source_bytes=$6,updated_at=clock_timestamp() WHERE key=$1 AND job_key=$2
        AND EXISTS(SELECT 1 FROM lab_jobs WHERE key=$2 AND fence=$3 AND lease_until>clock_timestamp()) RETURNING key`,
      [key,job.key,job.fence,cursor,pages,sourceBytes]);
      if(!result.rowCount)throw new Deferred('Lease lost');
    });
  }
}
