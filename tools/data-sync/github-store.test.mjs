import assert from 'node:assert/strict';
import { GitHubStore, GitHubSyncError, RevisionConflict, seal, importKey, toBase64, fromBase64, open } from './github-store.mjs';

const key = await importKey(toBase64(crypto.getRandomValues(new Uint8Array(32))));
const document = { schemaVersion: 1, records: { future: '鸡蛋' } };
const response = (status, data) => ({ ok: status >= 200 && status < 300, status, json: async () => data });
let privateRepo = true;
let file;
let writes = 0;
const fakeFetch = async (url, options) => {
  assert.equal(options.cache, 'no-store');
  if (url.includes('/git/blobs/')) return response(200, file);
  if (!url.endsWith('/records.enc')) return response(200, { private: privateRepo, archived: false });
  if (options.method === 'PUT') {
    writes++;
    const body = JSON.parse(options.body);
    if (body.sha !== file.sha) return response(409, {});
    file = { encoding: 'base64', content: body.content, size: fromBase64(body.content).length, sha: 'b'.repeat(40) };
    return response(200, { content: { sha: file.sha } });
  }
  return file ? response(200, { ...file, encoding:'none', content:'' }) : response(404, {});
};
const store = new GitHubStore('test-token', key, fakeFetch);
await assert.rejects(store.read(), GitHubSyncError);
const data = await seal(document, key);
assert.notDeepEqual(await seal(document, key), data);
await assert.rejects(open(data, key, 'wrong-domain'), GitHubSyncError);
file = { sha: 'a'.repeat(40), size:data.length, encoding:'base64', content:toBase64(data) };
assert.deepEqual((await store.read()).document, document);
assert.equal(await store.write(document, file.sha), 'b'.repeat(40));
await assert.rejects(store.write(document, 'stale-sha'), RevisionConflict);
await assert.rejects(store.write({records:{'food:1':{}}}, file.sha), GitHubSyncError);
const corrupt = fromBase64(file.content);
corrupt[20] ^= 1;
file.content = toBase64(corrupt);
await assert.rejects(store.read(), GitHubSyncError);
privateRepo = false;
await assert.rejects(store.read(), GitHubSyncError);
await assert.rejects(store.write(document, file.sha), GitHubSyncError);
assert.equal(writes, 2);
console.log('Private repository, encryption, blob and revision checks passed');
