-- =============================================================================
-- Migration: Player safety — block enforcement on friend requests (#271)
-- Date: 2026-12-09
--
-- The block machinery (user_blocks, user_reports, DM/discovery enforcement)
-- shipped in the social milestone. One server-side hole remained: a blocked
-- user could still SEND a friend request — the insert policy checked
-- registered + rate cap but never user_blocks. The request was invisible in
-- practice (discovery excludes blocked pairs), but Apple 1.2 requires the
-- block to hold server-side, not cosmetically.
-- =============================================================================

drop policy if exists "friendships_insert_own" on friendships;
create policy "friendships_insert_own" on friendships
  for insert to authenticated
  with check (
    auth.uid() = user_id
    and exists (
      select 1 from profiles p
       where p.id = auth.uid() and p.account_type = 'registered'
    )
    -- H6/L2 — cap outgoing friend requests at 20/day to stop spam/enumeration.
    and (
      select count(*) from friendships f
       where f.user_id = auth.uid()
         and f.created_at > now() - interval '1 day'
    ) < 20
    -- #271 — a block kills the friend-request path in BOTH directions.
    and not exists (
      select 1 from user_blocks ub
       where (ub.blocker_id = user_id   and ub.blocked_id = friend_id)
          or (ub.blocker_id = friend_id and ub.blocked_id = user_id)
    )
  );
