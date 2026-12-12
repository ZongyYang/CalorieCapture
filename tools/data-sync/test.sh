#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/cc-sync-tests.XXXXXX")"
sources=(CalorieCop/Models/*.swift tools/data-sync/{SyncRecord,SyncModelAdapter,SyncDocument,SyncMerge,SyncDuplicateCheck,GitHubSyncTransport,GitHubSyncCoordinator}.swift)
for test in SyncMergeTests SyncModelAdapterTests GitHubSyncCoordinatorTests CipherInteropTests; do
  xcrun swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macosx14.0" -swift-version 5 \
    "${sources[@]}" "tools/data-sync/$test.swift" -o "$tmp/$test"
  if [[ "$test" != CipherInteropTests ]]; then "$tmp/$test"; fi
done
"$tmp/CipherInteropTests" create "$tmp/input.enc"
node --input-type=module - "$tmp" <<'JS'
import { readFileSync, writeFileSync } from 'node:fs';
import { importKey, toBase64, open, seal, validateRecords } from './tools/data-sync/github-store.mjs';
import { toHabit } from './web/data.mjs';
const key = await importKey(toBase64(new Uint8Array(32).fill(7)));
const dir = process.argv[2];
const doc = await open(readFileSync(dir + '/input.enc'), key);
const row = Object.values(doc.records)[0];
row.calories = 65;
const habit = toHabit({ ...row, foodName: '燕麦', grams: 50 });
doc.records['habit:' + habit.id] = habit;
validateRecords(doc.records);
writeFileSync(dir + '/output.enc', await seal(doc, key));
JS
"$tmp/CipherInteropTests" check "$tmp/output.enc"
