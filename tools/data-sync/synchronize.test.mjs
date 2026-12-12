import assert from 'node:assert/strict';
import { synchronize } from './synchronize.mjs';
import { RevisionConflict } from './github-store.mjs';
import { SyncConflict } from './merge.mjs';

let state = { schemaVersion: 1, records: { remote: 'r' }, futureField: 'preserved' };
let writes = 0;
const store = {
  async read() { return { sha: String(writes), document: state }; },
  async write(document, sha) {
    writes++;
    if (writes === 1) {
      state = { ...state, records: { ...state.records, another: 'a' } };
      throw new RevisionConflict('concurrent update');
    }
    assert.equal(sha, '1');
    assert.equal(document.futureField, 'preserved');
    state = document;
    return 'sha2';
  }
};
const result = await synchronize(store, {}, { local: 'l' });
assert.deepEqual({ ...result.records }, { local: 'l', remote: 'r', another: 'a' });
assert.equal(result.sha, 'sha2');
let conflictWrites = 0;
await assert.rejects(() => synchronize({
  async read() { return { sha: 's', document: { records: { a: 'remote' } } }; },
  async write() { conflictWrites++; }
}, { a: 'old' }, { a: 'local' }), SyncConflict);
assert.equal(conflictWrites, 0);
console.log('Sync retry and conflict tests passed');
