import {Deferred} from './coordination.mjs';

// A worker-local index of already verified immutable season tables. Charge
// UTF-16 string storage and per-row/map overhead, not just compressed bytes.
// This supplements the encoded-body cache; it never caches a manifest.
export class CareerTotalsCache {
  constructor(snapshots,{maxBytes=64*1024*1024,maxEntries=64}={}) {
    if(!Number.isSafeInteger(maxBytes)||maxBytes<0||maxBytes>64*1024*1024||
      !Number.isSafeInteger(maxEntries)||maxEntries<1||maxEntries>128)throw Error('Invalid career index bound');
    Object.assign(this,{snapshots,maxBytes,maxEntries});
    this.entries=new Map();this.pending=new Map();this.cachedBytes=0;
    this.buildTail=Promise.resolve();
  }
  identity(key,manifest,tag) {
    return JSON.stringify([this.snapshots.scope,key,manifest.objectKey,manifest.digest,tag]);
  }
  select(entry,id) {
    // Each consumer owns its rows. Mutating one career cannot corrupt another.
    const data=entry.rows?JSON.parse(entry.rows.get(id)??'[]'):
      JSON.parse(JSON.stringify((entry.uncachedRows??[]).filter(row=>row.player?.id===id)));
    return {...entry.metadata,data};
  }
  retain(key,entry) {
    if(entry.bytes>this.maxBytes)return;
    const old=this.entries.get(key);
    if(old){this.cachedBytes-=old.bytes;this.entries.delete(key);}
    while(this.entries.size&&(this.cachedBytes+entry.bytes>this.maxBytes||this.entries.size>=this.maxEntries)) {
      const oldest=this.entries.keys().next().value;
      this.cachedBytes-=this.entries.get(oldest).bytes;this.entries.delete(oldest);
    }
    this.entries.set(key,entry);this.cachedBytes+=entry.bytes;
  }
  async read({key,id,tag,cohort,eligible,validate,read,manifest:readManifest=key=>this.snapshots.manifest(key)}) {
    // Each use observes either a strong Blob manifest or its career's atomic
    // published-version view. Source timestamps are never supplied by a cache.
    const manifest=await readManifest(key);
    if(!manifest)return null;
    if(!eligible(manifest))return {...manifest,data:[]};
    const identity=this.identity(key,manifest,tag),cached=this.entries.get(identity);
    if(cached) {
      this.entries.delete(identity);this.entries.set(identity,cached);
      return this.select({...cached,metadata:manifest},id);
    }
    let pending=this.pending.get(identity);
    if(!pending) {
      if(this.pending.size>=8)throw new Deferred('Career index busy',1);
      // One large source is decoded at a time in this sport. Six career lanes
      // share a build instead of retaining six parsed copies of the table.
      pending=this.buildTail.then(async()=>{
        const snapshot=await read(key);
        if(!snapshot)return null;
        const {data,...metadata}=snapshot;
        if(!eligible(metadata))return {metadata,rows:new Map(),bytes:0};
        validate(data); // Validate every source row, including outsiders.
        const actualIdentity=this.identity(key,metadata,tag),rows=new Map();
        let bytes=2*actualIdentity.length+512;
        for(const row of data)if(cohort.has(row.player.id)) {
          const text=JSON.stringify([row]);bytes+=2*text.length+128;
          if(bytes>this.maxBytes)return {metadata,uncachedRows:data};
          rows.set(row.player.id,text);
        }
        const entry={metadata,rows,bytes};this.retain(actualIdentity,entry);return entry;
      });
      // The queue tail must not retain a large uncacheable result or an error.
      this.buildTail=pending.then(()=>undefined,()=>undefined);
      this.pending.set(identity,pending);
    }
    try {const entry=await pending;return entry?this.select(entry,id):null;}
    finally {if(this.pending.get(identity)===pending)this.pending.delete(identity);}
  }
}
