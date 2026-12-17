/**
 * Session recency window and display-layer paging pure functions, shared by the home
 * sessions list, the overview feed and the Node self-check. No UI or host dependencies.
 */

/** Sessions updated/active longer ago than this go behind 「加载更多」. */
export const RECENT_WINDOW_MS: number = 24 * 3600 * 1000;

/** How many older sessions one tap on 「加载更多」 reveals. */
export const SESSION_PAGE_SIZE: number = 20;

/** Recency of one session: the newer of its own updatedAt and its workspace row's lastActivityAt. */
export function sessionRecencyMs(updatedAt: number, rowActivityAt: number): number {
  const rowAt = rowActivityAt > 0 ? rowActivityAt : 0;
  const own = updatedAt > 0 ? updatedAt : 0;
  return own > rowAt ? own : rowAt;
}

/** True when the timestamp falls inside the trailing window; unknown (0) is never recent. */
export function isWithinRecentWindow(at: number, now: number): boolean {
  return at > 0 && now - at <= RECENT_WINDOW_MS;
}

/**
 * Visibility flags aligned to a newest-first list. Pinned (needs-you/running) and recent rows
 * always show; older rows show only for the first `revealed` of them. Returns a fresh array.
 */
export function visibleFlags(pinned: boolean[], recent: boolean[], revealed: number): boolean[] {
  const flags: boolean[] = [];
  let olderShown = 0;
  for (let i = 0; i < pinned.length; i++) {
    if (pinned[i] || recent[i]) {
      flags.push(true);
    } else if (olderShown < revealed) {
      olderShown++;
      flags.push(true);
    } else {
      flags.push(false);
    }
  }
  return flags;
}

/** Count of older-than-window rows still hidden behind 「加载更多」. */
export function hiddenOlderCount(pinned: boolean[], recent: boolean[], revealed: number): number {
  let older = 0;
  for (let i = 0; i < pinned.length; i++) {
    if (!pinned[i] && !recent[i]) {
      older++;
    }
  }
  const hidden = older - revealed;
  return hidden > 0 ? hidden : 0;
}
