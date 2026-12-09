// C5 / #273 — private-hand redaction.
//
// The full engine state (every hand, undealt deck, hidden trump) lives ONLY
// in game_states.private_state, a column clients cannot SELECT (column
// privilege revoked; Realtime/WALRUS omits columns the subscriber lacks).
// game_states.state_data is the PUBLIC projection every room member streams:
// hands emptied to counts, secrets stripped. Each player's own cards are
// delivered through player_hands rows (RLS: own row; bot rows go to the room
// host, whose client drives bot turns).

type AnyState = Record<string, unknown>;

export interface SplitResult {
  /** What game_states.state_data may carry — safe for every room member. */
  publicState: AnyState;
  /** playerId → cards, for player_hands delivery. */
  hands: Record<string, unknown[]>;
}

/**
 * Split a full engine state into its public projection + per-player hands.
 * States without a `hands` map (ludo, chess, lobby placeholders) pass
 * through untouched.
 */
export function splitState(state: AnyState): SplitResult {
  const hands = state.hands as Record<string, unknown[]> | undefined;
  if (!hands || typeof hands !== 'object') {
    return { publicState: state, hands: {} };
  }

  const handCounts: Record<string, number> = {};
  for (const [pid, hand] of Object.entries(hands)) {
    handCounts[pid] = Array.isArray(hand) ? hand.length : 0;
  }

  const publicState: AnyState = { ...state, hands: {}, handCounts };

  // Bridge: the dummy's hand is public knowledge once revealed.
  const dummyId = state.dummyId as string | undefined;
  if (dummyId && state.dummyRevealed === true && hands[dummyId]) {
    publicState.hands = { [dummyId]: hands[dummyId] };
  }

  // Twenty-nine: the undealt second batch must never reach a client.
  if ('pendingDeck' in publicState) delete publicState.pendingDeck;
  // Twenty-nine: the declared trump stays face-down until revealed. The
  // bidder knows it (they chose it); everyone else sees null, exactly like
  // the pre-declaration phase.
  if (publicState.trumpSuit && publicState.trumpRevealed !== true) {
    publicState.trumpSuit = null;
  }

  return { publicState, hands };
}

/**
 * The state a specific caller may receive in a function RESPONSE
 * (start-game / validate-move): the public projection plus their own hand —
 * and every bot hand when the caller is the room host.
 */
export function redactForViewer(
  fullState: AnyState,
  viewerId: string,
  opts: { isHost: boolean; botIds: string[] },
): AnyState {
  const { publicState, hands } = splitState(fullState);
  if (Object.keys(hands).length === 0) return publicState;

  const visible: Record<string, unknown[]> = {
    ...(publicState.hands as Record<string, unknown[]>),
  };
  if (hands[viewerId]) visible[viewerId] = hands[viewerId];
  if (opts.isHost) {
    for (const botId of opts.botIds) {
      if (hands[botId]) visible[botId] = hands[botId];
    }
  }
  const out = { ...publicState, hands: visible };
  // Twenty-nine: the bidder chose the face-down trump — they may keep it.
  if (fullState.bidderId === viewerId && fullState.trumpSuit) {
    out.trumpSuit = fullState.trumpSuit;
  }
  return out;
}

/**
 * Persist the per-player hand rows for a room. `botIds` marks rows the
 * host may read. Called AFTER the authoritative game_states write wins its
 * optimistic lock — a losing writer must never clobber these.
 */
// deno-lint-ignore no-explicit-any
export async function writeHandRows(
  admin: any,
  roomId: string,
  hands: Record<string, unknown[]>,
  botIds: string[],
  round: number,
): Promise<void> {
  const entries = Object.entries(hands);
  if (entries.length === 0) return;
  const botSet = new Set(botIds);
  const rows = entries.map(([pid, hand]) => ({
    room_id: roomId,
    user_id: pid,
    hand,
    is_bot: botSet.has(pid),
    round,
    updated_at: new Date().toISOString(),
  }));
  const { error } = await admin
    .from('player_hands')
    .upsert(rows, { onConflict: 'room_id,user_id' });
  if (error) console.error('player_hands upsert failed:', error);
}
