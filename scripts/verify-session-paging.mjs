// Self-check for the home session window/paging pure functions.
// Run: node scripts/verify-session-paging.mjs
import assert from 'node:assert/strict';
import {
  RECENT_WINDOW_MS,
  SESSION_PAGE_SIZE,
  hiddenOlderCount,
  isWithinRecentWindow,
  sessionRecencyMs,
  visibleFlags
} from '../entry/src/main/ets/orca/app/sessionWindow.ts';

const NOW = 1_800_000_000_000;

// Window boundaries.
assert.equal(isWithinRecentWindow(0, NOW), false, 'unknown timestamp is not recent');
assert.equal(isWithinRecentWindow(NOW, NOW), true, 'now is recent');
assert.equal(isWithinRecentWindow(NOW - RECENT_WINDOW_MS, NOW), true, 'exactly 24h is recent');
assert.equal(isWithinRecentWindow(NOW - RECENT_WINDOW_MS - 1, NOW), false, '24h + 1ms is older');
assert.equal(isWithinRecentWindow(NOW + 5000, NOW), true, 'future clock skew stays recent');

// Recency takes the newer of agent.updatedAt and row lastActivityAt.
assert.equal(sessionRecencyMs(100, 200), 200);
assert.equal(sessionRecencyMs(300, 200), 300);
assert.equal(sessionRecencyMs(0, 200), 200);
assert.equal(sessionRecencyMs(300, 0), 300);
assert.equal(sessionRecencyMs(0, 0), 0);

// Mixed list: 4 pinned (old), 3 recent, 55 older -> older only appear page by page.
const pinned = [];
const recent = [];
for (let i = 0; i < 62; i++) {
  pinned.push(i < 4);
  const isPinned = i < 4;
  const isRecent = !isPinned && i >= 4 && i < 7;
  recent.push(isRecent);
}
const olderTotal = 55;
assert.equal(hiddenOlderCount(pinned, recent, 0), olderTotal);

let revealed = 0;
let prevVisible = -1;
while (true) {
  const flags = visibleFlags(pinned, recent, revealed);
  const visibleCount = flags.filter((v) => v).length;
  assert.equal(visibleCount, 7 + Math.min(revealed, olderTotal), 'visible count exact');
  assert.ok(visibleCount > prevVisible, 'every page adds rows');
  assert.equal(hiddenOlderCount(pinned, recent, revealed), olderTotal - Math.min(revealed, olderTotal));
  prevVisible = visibleCount;
  if (hiddenOlderCount(pinned, recent, revealed) === 0) {
    // All indices visible exactly once when fully revealed.
    assert.ok(flags.every((v) => v));
    break;
  }
  revealed += SESSION_PAGE_SIZE;
}

// Pinned/recent rows stay visible at revealed = 0 even when they are the oldest entries.
const oldPinnedFlags = visibleFlags([true], [false], 0);
assert.deepEqual(oldPinnedFlags, [true]);

// Revealed past the end is harmless.
assert.equal(hiddenOlderCount(pinned, recent, 999), 0);
assert.ok(visibleFlags(pinned, recent, 999).every((v) => v));

// Flags never mutate the source arrays and align to input length.
assert.equal(visibleFlags(pinned, recent, 20).length, pinned.length);

console.log(`OK: window=${RECENT_WINDOW_MS}ms page=${SESSION_PAGE_SIZE} older=${olderTotal} pages=${Math.ceil(olderTotal / SESSION_PAGE_SIZE)}`);
