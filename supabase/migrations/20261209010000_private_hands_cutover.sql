-- =============================================================================
-- Migration: Private-hands cutover (C5 / #273)
-- Date: 2026-12-09
--
-- Closes SECURITY-GUIDELINES §7 item 2: clients must never be able to read
-- opponents' cards. The design:
--   * game_states.private_state (new, column-SELECT revoked) holds the FULL
--     engine state — hands, undealt deck, hidden trump. One row, updated
--     atomically with the public projection under the existing optimistic
--     lock, so server reads can never desync from public state.
--   * game_states.state_data becomes the PUBLIC projection: hands emptied to
--     handCounts, secrets stripped (edge-function change, same PR).
--   * player_hands (scaffolded 2026-07-08) delivers each player their own
--     cards over RLS'd Realtime; bot rows are readable by the live room host,
--     whose client drives bot turns.
-- Precedent for the column revoke: game_rooms.password_hash (M5) — WALRUS
-- omits columns the subscriber lacks SELECT privilege on.
-- =============================================================================

-- ── 1. Server-only full state ────────────────────────────────────────────────
alter table game_states add column if not exists private_state jsonb;
revoke select (private_state) on game_states from authenticated, anon;

-- ── 2. player_hands: fit bots, host visibility, staleness guard ─────────────
-- Bot ids are generated uuids with no profiles row — the FK must go.
alter table player_hands drop constraint if exists player_hands_user_id_fkey;

alter table player_hands add column if not exists is_bot boolean not null default false;
-- Round the hand belongs to: lets the client detect "public state moved to a
-- new deal but my hand row hasn't arrived yet" and refetch instead of
-- rendering last round's cards.
alter table player_hands add column if not exists round integer not null default 1;

-- Own row stays readable; the LIVE host (transfers included — evaluated per
-- query) also reads bot rows so the bot controller can keep driving them.
drop policy if exists player_hands_select_own on player_hands;
create policy player_hands_select_own on player_hands
  for select to authenticated
  using (
    auth.uid() = user_id
    or (
      is_bot
      and exists (
        select 1 from game_rooms r
         where r.id = player_hands.room_id
           and coalesce(r.current_host_id, r.created_by) = auth.uid()
      )
    )
  );

-- ── 3. Realtime ──────────────────────────────────────────────────────────────
do $$
begin
  if not exists (
    select 1
      from pg_publication_tables
     where pubname    = 'supabase_realtime'
       and schemaname = 'public'
       and tablename  = 'player_hands'
  ) then
    execute 'alter publication supabase_realtime add table player_hands';
  end if;
end$$;
