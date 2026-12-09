-- =============================================================================
-- Migration: Move server secrets to side tables; restore full table grants
-- Date: 2026-12-09 (same-day follow-up to 20261209020000)
--
-- The explicit column-grant approach (20261209020000) hides columns
-- correctly, but Postgres then refuses ANY `select *` on the table for that
-- role — and the shipped app (plus create-room's own insert...select())
-- queries game_rooms/game_states with `*` everywhere. Rather than rewrite
-- every client call site (requires a new app build), the secrets move into
-- side tables with NO client access at all, and the main tables get their
-- normal full-table SELECT back:
--   * game_states_private(room_id, state)  — the full engine state (#273)
--   * game_rooms_private(room_id, password_hash)
-- RLS is enabled with no policies on both: clients get nothing; edge
-- functions use the service role. A SECURITY DEFINER function makes the
-- public+private state write atomic under the existing optimistic lock.
-- =============================================================================

-- ── 1. Restore normal reads on the main tables ───────────────────────────────
grant select on game_states to authenticated, anon;
grant select on game_rooms  to authenticated, anon;

-- ── 2. Side tables (server-only: RLS on, zero policies) ──────────────────────
create table if not exists game_states_private (
  room_id    uuid primary key references game_rooms(id) on delete cascade,
  state      jsonb not null,
  updated_at timestamptz not null default now()
);
alter table game_states_private enable row level security;

create table if not exists game_rooms_private (
  room_id       uuid primary key references game_rooms(id) on delete cascade,
  password_hash text
);
alter table game_rooms_private enable row level security;

-- Supabase's default privileges grant table access to client roles on new
-- tables; strip it. RLS-with-no-policies already blocks every row, but the
-- grants should not exist either (defense in depth).
revoke all on game_states_private from authenticated, anon;
revoke all on game_rooms_private  from authenticated, anon;

-- ── 3. Move existing secrets over ────────────────────────────────────────────
insert into game_states_private (room_id, state)
  select room_id, private_state from game_states where private_state is not null
  on conflict (room_id) do update set state = excluded.state, updated_at = now();

insert into game_rooms_private (room_id, password_hash)
  select id, password_hash from game_rooms where password_hash is not null
  on conflict (room_id) do update set password_hash = excluded.password_hash;

-- ── 4. Drop the secret columns from the client-visible tables ────────────────
alter table game_states drop column if exists private_state;
alter table game_rooms  drop column if exists password_hash;

-- ── 5. Atomic public+private state write under the optimistic lock ──────────
-- validate-move previously updated one row guarded by updated_at; with the
-- private state in a second table that guarantee needs a transaction, which
-- a single function call provides. Returns false on a version conflict.
create or replace function apply_game_state(
  p_room_id uuid,
  p_expected_updated_at timestamptz,
  p_public jsonb,
  p_private jsonb,
  p_phase text,
  p_round integer
) returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count int;
begin
  update game_states
     set state_data = p_public,
         phase      = p_phase::game_phase,
         round      = p_round
   where room_id = p_room_id
     and updated_at = p_expected_updated_at;
  get diagnostics v_count = row_count;
  if v_count = 0 then
    return false;
  end if;

  insert into game_states_private (room_id, state, updated_at)
  values (p_room_id, p_private, now())
  on conflict (room_id) do update
    set state = excluded.state, updated_at = now();

  return true;
end;
$$;

revoke all on function apply_game_state(uuid, timestamptz, jsonb, jsonb, text, integer)
  from public, anon, authenticated;
grant execute on function apply_game_state(uuid, timestamptz, jsonb, jsonb, text, integer)
  to service_role;
