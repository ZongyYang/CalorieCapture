// Records are treated as atomic JSON values. Conflicting changes are surfaced
// to the caller rather than silently replacing either version.
function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value !== null && typeof value === 'object') {
    return Object.fromEntries(Object.keys(value).sort().map(key => [key, canonical(value[key])]));
  }
  return value;
}

export function equal(a, b) {
  if (a === undefined || b === undefined) return a === b;
  return JSON.stringify(canonical(a)) === JSON.stringify(canonical(b));
}

export class SyncConflict extends Error {
  constructor(recordIDs) {
    super('Concurrent changes require manual resolution');
    this.recordIDs = recordIDs.sort();
  }
}

export function mergeRecords(baseline, local, remote) {
  const ids = new Set([...Object.keys(baseline), ...Object.keys(local), ...Object.keys(remote)]);
  const result = Object.create(null);
  const conflicts = [];
  for (const id of ids) {
    const base = Object.hasOwn(baseline, id) ? baseline[id] : undefined;
    const ours = Object.hasOwn(local, id) ? local[id] : undefined;
    const theirs = Object.hasOwn(remote, id) ? remote[id] : undefined;
    let selected;
    if (equal(ours, theirs)) selected = ours;
    else if (equal(ours, base)) selected = theirs;
    else if (equal(theirs, base)) selected = ours;
    else { conflicts.push(id); continue; }
    if (selected !== undefined) result[id] = selected;
  }
  if (conflicts.length) throw new SyncConflict(conflicts);
  return result;
}
