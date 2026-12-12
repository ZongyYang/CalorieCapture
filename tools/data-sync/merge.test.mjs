import assert from 'node:assert/strict';
import { mergeRecords, SyncConflict } from './merge.mjs';

const plain = value => ({ ...value });
assert.deepEqual(plain(mergeRecords({}, { a: 'one' }, { b: 'two' })), { a: 'one', b: 'two' });
assert.deepEqual(plain(mergeRecords({ a: 'old' }, { a: 'new' }, { a: 'old' })), { a: 'new' });
assert.deepEqual(plain(mergeRecords({ a: 'old' }, { a: 'old' }, { a: 'new' })), { a: 'new' });
assert.deepEqual(plain(mergeRecords({ a: 'old' }, {}, { a: 'old' })), {});
assert.deepEqual(plain(mergeRecords({ a: 'old' }, { a: 'old' }, {})), {});
assert.deepEqual(plain(mergeRecords({}, {}, { a: 'new' })), { a: 'new' });
assert.deepEqual(plain(mergeRecords({ a: { x: 1, y: 2 } }, { a: { y: 2, x: 1 } }, { a: { x: 3 } })), { a: { x: 3 } });
assert.throws(() => mergeRecords({ a: 'old' }, {}, { a: 'new' }), SyncConflict);
assert.throws(() => mergeRecords({ a: 'old' }, { a: 'local' }, { a: 'remote' }), SyncConflict);
console.log('JavaScript sync merge tests passed');
