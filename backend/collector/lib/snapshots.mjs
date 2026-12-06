import { createHash } from 'node:crypto';
import {deflateRawSync,inflateRawSync} from 'node:zlib';
export const hash = text => createHash('sha256').update(text).digest('hex');

export class Snapshots {
  constructor(store, scope = '', {bodyCacheBytes=0,bodyCacheEntries=128} = {}) {
    if(!Number.isInteger(bodyCacheBytes)||bodyCacheBytes<0||bodyCacheBytes>64*1024*1024||
      !Number.isInteger(bodyCacheEntries)||bodyCacheEntries<1||bodyCacheEntries>1000)throw Error('Invalid snapshot cache bound');
    Object.assign(this,{store,scope,bodyCacheBytes,bodyCacheEntries});
    this.bodies=new Map();this.cachedBytes=0;
  }
  async stage(job, data, metadata, register = async()=>{}) {
    const text = JSON.stringify(data);
    if (Buffer.byteLength(text) > 32 * 1024 * 1024) throw Error('Dataset too large');
    const digest = hash(text), objectKey = `objects/${job.key}/${job.fence}/${digest}`;
    await register({objectKey,digest,metadata});
    await this.store.set(objectKey, text, { onlyIfNew: true });
    return { objectKey, digest, metadata };
  }
  async publish(row) {
    const key = `manifests/${row.key}`;
    for (let retry = 0; retry < 8; retry++) {
      const saved = await this.store.getWithMetadata(key, { type: 'json', consistency: 'strong' });
      if (saved && BigInt(saved.data.generation) >= BigInt(row.generation)) return;
      const value = { generation: String(row.generation), objectKey: row.object_key, digest: row.digest, ...row.metadata };
      const result = await this.store.setJSON(key, value, saved ? { onlyIfMatch: saved.etag } : { onlyIfNew: true });
      if (result.modified) return;
    }
    throw Error('Manifest contention');
  }
  async manifest(key) {
    return this.store.get(`manifests/${this.scope}${key}`, { type: 'json', consistency: 'strong' });
  }
  async read(key) {
    const m = await this.manifest(key);
    return this.readVersion(m);
  }
  publishedView(versions) {
    if(!(versions instanceof Map)||versions.size>128||!/^hub-v1-(nfl|mlb)-s\d{4}-$/.test(this.scope))throw Error('Bounded published source view required');
    const pinned=new Map();
    for(const [key,m] of versions) {
      if(typeof key!=='string'||!m||!/^\d{1,19}$/.test(m.generation)||BigInt(m.generation)<1n||
        !/^[a-f0-9]{64}$/.test(m.digest)||m.objectKey!==`objects/${this.scope}${key}/${m.generation}/${m.digest}`)
        throw Error('Invalid published source identity');
      pinned.set(key,structuredClone(m));
    }
    // Worker-only: these manifests came from one strong published-version
    // query. Public readers still call read() and observe Blob manifests.
    const manifest=async key=>structuredClone(pinned.get(key)??null);
    return {scope:this.scope,manifest,read:async key=>this.readVersion(await manifest(key))};
  }
  async readVersion(m) {
    if (!m) return null;
    // Always read the strongly consistent manifest. Only immutable, previously
    // digest-checked object bodies may be reused within this worker instance.
    const cacheKey=m.objectKey+'\0'+m.digest,cached=this.bodies.get(cacheKey);
    if(cached) {
      this.bodies.delete(cacheKey);this.bodies.set(cacheKey,cached);
      const text=cached.compressed?inflateRawSync(cached.compressed,{maxOutputLength:cached.rawBytes}).toString('utf8'):cached.text;
      return {...m,data:JSON.parse(text)};
    }
    const text = await this.store.get(m.objectKey, { type: 'text', consistency: 'strong' });
    if (text == null || hash(text) !== m.digest) throw Error('Incomplete snapshot');
    const data=JSON.parse(text),rawBytes=Buffer.byteLength(text);
    let entry={text,bytes:rawBytes};
    // Large shared season tables repeat the same fields for thousands of
    // players. Bound resident encoded bytes instead of evicting these hot
    // tables on every career. Compression is in-memory only; stored objects,
    // digests, source observations and public readers stay unchanged.
    if(this.bodyCacheBytes>0&&rawBytes>=65536&&rawBytes<=32*1024*1024) {
      const compressed=deflateRawSync(text,{level:1});
      if(compressed.byteLength<rawBytes)entry={compressed,rawBytes,bytes:compressed.byteLength};
    }
    if(entry.bytes<=this.bodyCacheBytes) {
      const duplicate=this.bodies.get(cacheKey);
      if(duplicate){this.cachedBytes-=duplicate.bytes;this.bodies.delete(cacheKey);}
      while(this.bodies.size&&(this.cachedBytes+entry.bytes>this.bodyCacheBytes||this.bodies.size>=this.bodyCacheEntries)) {
        const oldest=this.bodies.keys().next().value;
        this.cachedBytes-=this.bodies.get(oldest).bytes;this.bodies.delete(oldest);
      }
      this.bodies.set(cacheKey,entry);this.cachedBytes+=entry.bytes;
    }
    return { ...m, data };
  }
}
