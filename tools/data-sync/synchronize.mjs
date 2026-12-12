import { equal, mergeRecords, SyncConflict } from './merge.mjs';
import { RevisionConflict } from './github-store.mjs';

// Does not mutate or persist a caller's baseline. The caller must only advance
// its baseline after it has durably applied the returned records locally.
export async function synchronize(store, baseline, local, attempts = 3) {
  for (let attempt = 0; attempt < attempts; attempt++) {
    const { sha, document } = await store.read();
    let records;
    try { records = mergeRecords(baseline, local, document.records); }
    catch (error) {
      if (error instanceof SyncConflict) error.remote = document.records;
      throw error;
    }
    if (equal(records, document.records)) return { records, sha };
    const nextDocument = { ...document, records };
    try {
      const newSha = await store.write(nextDocument, sha);
      return { records, sha: newSha };
    } catch (error) {
      if (!(error instanceof RevisionConflict) || attempt === attempts - 1) throw error;
    }
  }
  throw new Error('No sync attempts available');
}
