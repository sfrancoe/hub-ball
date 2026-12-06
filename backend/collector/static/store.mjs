import {DatabaseSync} from 'node:sqlite';
import {mkdirSync, existsSync, readFileSync, writeFileSync, renameSync} from 'node:fs';
import {join, dirname} from 'node:path';

export class CollectorStore {
  constructor(root) {
    mkdirSync(root, {recursive:true});
    // OS releases the lock even after SIGKILL. Keep bookkeeping outside public/.
    this.lock = new DatabaseSync(join(root,'collector-lock.sqlite'));
    this.lock.exec('BEGIN EXCLUSIVE');
    this.db = new DatabaseSync(join(root,'collector.sqlite'));
    this.db.exec(`PRAGMA journal_mode=WAL;
      CREATE TABLE IF NOT EXISTS sources (scope TEXT, key TEXT, due INTEGER, body TEXT, PRIMARY KEY(scope,key));
      CREATE TABLE IF NOT EXISTS screens (path TEXT PRIMARY KEY, version TEXT);`);
    this.root = join(root,'public');
  }
  close() { this.db.close(); this.lock.close(); }
  scope(sport, season) {
    const scope = sport + '/' + season;
    const cache = new Map();
    // Keep only the working set of season tables. Thousands of player and game
    // documents can be read during replay without retaining them in the heap.
    let cachedBytes = 0;
    const remember = (key, value, bytes) => {
      if (cache.has(key)) {
        cachedBytes -= cache.get(key).bytes;
        cache.delete(key);
      }
      if (bytes > 16 * 1024 * 1024) return value;
      while (cachedBytes + bytes > 16 * 1024 * 1024 || cache.size >= 256) {
        const oldest = cache.keys().next().value;
        cachedBytes -= cache.get(oldest).bytes;
        cache.delete(oldest);
      }
      cache.set(key, {value, bytes});
      cachedBytes += bytes;
      return value;
    };
    const read = key => {
      if (!cache.has(key)) {
        const row = this.db.prepare('SELECT body FROM sources WHERE scope=? AND key=?').get(scope,key);
        return remember(key, row?.body ? JSON.parse(row.body) : null, Buffer.byteLength(row?.body ?? ""));
      }
      return cache.get(key).value;
    };
    return {read, due:(key,at) => (this.db.prepare('SELECT due FROM sources WHERE scope=? AND key=?').get(scope,key)?.due ?? 0) <= +at,
      schedule:prefix => new Map(this.db.prepare('SELECT key,due FROM sources WHERE scope=? AND key LIKE ?')
        .all(scope,prefix+'%').map(row=>[row.key,row.due])),
      save:(key,value,due) => {
        const previous = read(key);
        if (previous && previous.fetchStartedAt > value.fetchStartedAt) throw Error('Older observation');
        const text = JSON.stringify(value);
        this.db.prepare('INSERT OR REPLACE INTO sources VALUES (?,?,?,?)').run(scope,key,due,text);
        remember(key,value,Buffer.byteLength(text));
      },
      defer:(key,due) => this.db.prepare('INSERT INTO sources VALUES (?,?,?,NULL) ON CONFLICT(scope,key) DO UPDATE SET due=excluded.due').run(scope,key,due),
      keys:prefix => this.db.prepare('SELECT key FROM sources WHERE scope=? AND key LIKE ? AND body IS NOT NULL').all(scope,prefix+'%').map(row=>row.key)};
  }
  publish(sport, season, screen, sections, now) {
    const entries = Object.entries(sections).filter(([,part]) => part);
    if (!entries.length) return;
    const path = `v1/${sport}/seasons/${season}/${screen}.json`;
    const dest = join(this.root,path);
    const version = "3/" + JSON.stringify(entries.map(([name,value]) => [name,value.generation]));
    if (this.db.prepare('SELECT version FROM screens WHERE path=?').get(path)?.version === version && existsSync(dest)) return;
    const previous = existsSync(dest) ? JSON.parse(readFileSync(dest,'utf8')) : null;
    if (previous && Date.parse(previous.generatedAt) > +now) return;
    const merged = Object.fromEntries(entries);
    for (const [name,part] of Object.entries(previous?.sections ?? {})) {
      // Dated score sections roll through a window. Their permanent files live under scoreboard/.
      if (!merged[name] && (name.startsWith('scoreboard/') || screen === 'stats' && !Object.hasOwn(sections,name))) continue;
      if (!merged[name] || part.fetchStartedAt > merged[name].fetchStartedAt) merged[name] = part;
    }
    const sourceFetchedAt = Object.values(merged).map(part => part.fetchStartedAt).sort()[0];
    const value = {schemaVersion:1,sport,season,screen,generatedAt:now.toISOString(),sourceFetchedAt,sections:merged};
    const text = JSON.stringify(value);
    if (Buffer.byteLength(text) > 32*1024*1024) throw Error('Screen exceeds phone size limit: '+path);
    mkdirSync(dirname(dest), {recursive:true});
    writeFileSync(dest+'.tmp',text);
    renameSync(dest+'.tmp',dest);
    this.db.prepare('INSERT OR REPLACE INTO screens VALUES (?,?)').run(path,version);
  }
}
