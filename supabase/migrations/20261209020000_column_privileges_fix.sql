-- =============================================================================
-- Migration: Make column-level hiding actually work (#273 follow-up)
-- Date: 2026-12-09
--
-- Postgres gotcha caught during the #273 staging verify: `REVOKE SELECT
-- (column)` is a NO-OP while the role still holds a table-level SELECT grant
-- (a table grant is not a bundle of column grants, so there is nothing to
-- revoke). That means BOTH previous column revokes never took effect:
--   * game_rooms.password_hash (security_hardening M5, 2026-07-08)
--   * game_states.private_state (private_hands_cutover, earlier today)
-- Verified live: has_column_privilege('authenticated', ..., 'SELECT') was
-- true for both.
--
-- The working pattern: revoke the TABLE grant, grant back an EXPLICIT column
-- list. RLS continues to gate rows; WALRUS builds realtime payloads from
-- column privileges, so the hidden columns stay out of realtime too.
-- Note: future columns on these two tables are now client-invisible until
-- explicitly granted — that is fail-closed and deliberate.
-- =============================================================================

-- ── game_states: clients may read everything except private_state ───────────
revoke select on table game_states from authenticated, anon;
grant select (id, room_id, phase, state_data, round, created_at, updated_at)
  on game_states to authenticated, anon;

-- ── game_rooms: clients may read everything except password_hash ────────────
revoke select on table game_rooms from authenticated, anon;
grant select (id, code, game_type, status, social_mode, created_by,
              max_players, current_players, is_private, config,
              created_at, updated_at, turn_seconds, auto_bot_on_disconnect,
              auto_bot_on_timeout, auto_bot_difficulty,
              disconnect_grace_seconds, current_host_id)
  on game_rooms to authenticated, anon;
