import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { handleCors } from '../_shared/cors.ts';
import { getSupabaseClient, getSupabaseAdmin } from '../_shared/supabase.ts';
import { requireAuth, jsonResponse, errorResponse } from '../_shared/validation.ts';
import { MovePayload, mapDartPhaseToDb } from '../_shared/types.ts';
import { validateMove, applyMove } from '../_shared/game_rules/index.ts';
import { grantGameEndRewards } from '../_shared/rewards.ts';
import { reportTournamentMatchResult } from '../_shared/tournament_report.ts';
import { redactForViewer, splitState, writeHandRows } from '../_shared/redact.ts';

interface ValidateMoveRequest {
  room_id: string;
  move: MovePayload;
}

serve(async (req) => {
  const corsResponse = handleCors(req);
  if (corsResponse) return corsResponse;

  try {
    const supabase = getSupabaseClient(req);
    const admin = getSupabaseAdmin();
    const auth = await requireAuth(supabase);
    if (auth.error) return auth.error;
    const user = auth.user;

    const body: ValidateMoveRequest = await req.json();
    if (!body.room_id || !body.move) {
      return errorResponse('room_id and move are required', 400);
    }

    // ── Fetch game state ──────────────────────────────────────────────────
    const { data: gameState, error: stateErr } = await admin
      .from('game_states')
      .select('*')
      .eq('room_id', body.room_id)
      .single();

    if (stateErr || !gameState) {
      return errorResponse('Game not found', 404, 'GAME_NOT_FOUND');
    }

    // ── Fetch room for game_type ──────────────────────────────────────────
    const { data: room } = await admin
      .from('game_rooms')
      .select('game_type, status, config, created_by, current_host_id')
      .eq('id', body.room_id)
      .single();

    const bots: { id: string }[] =
      (room?.config as Record<string, unknown>)?.bots as { id: string }[] ?? [];
    const botIds = bots.map((b) => b.id);
    const hostId =
      (room?.current_host_id as string | null) ?? room?.created_by;
    const isHost = user.id === hostId;

    // Verify the move is from the authenticated user, or a bot in the room
    // driven by the HOST's client (#273: any member could move bots before).
    const movePlayerId = body.move.player_id;
    if (movePlayerId !== user.id) {
      if (!botIds.includes(movePlayerId)) {
        return errorResponse('Move player_id must match authenticated user or a bot in the room', 403, 'PLAYER_MISMATCH');
      }
      if (!isHost) {
        return errorResponse('Only the host drives bot moves', 403, 'NOT_HOST');
      }
    }

    if (!room) return errorResponse('Room not found', 404);
    // "Play Again": a newRound on a finished room restarts the session
    // (the engines reset scores/rounds when newRound arrives at gameEnd).
    // Tournament matches are one-shot — their result is already reported
    // to the bracket, so they stay locked.
    const isRestartAttempt =
      room.status === 'finished' && body.move.type === 'newRound';
    if (room.status !== 'playing' && !isRestartAttempt) {
      return errorResponse('Game is not in progress', 400, 'NOT_PLAYING');
    }
    if (isRestartAttempt) {
      const { data: tMatch } = await admin
        .from('tournament_matches')
        .select('id')
        .eq('room_id', body.room_id)
        .maybeSingle();
      if (tMatch) {
        return errorResponse(
          'Tournament matches cannot be replayed', 400, 'TOURNAMENT_MATCH');
      }
    }

    // ── Verify it's the player's turn ─────────────────────────────────────
    // C5 (#273): the full engine state (hands included) lives in the
    // server-only game_states_private table; state_data is the public
    // projection. Rooms started before the cutover have no private row and
    // keep everything in state_data.
    const { data: privRow } = await admin
      .from('game_states_private')
      .select('state')
      .eq('room_id', body.room_id)
      .maybeSingle();
    const stateData =
      (privRow?.state as Record<string, unknown> | undefined) ??
      (gameState.state_data as Record<string, unknown>);
    // Skip turn check for phase-transition moves (validated by game rules)
    const turnFreeMoves = ['newRound'];
    if (!turnFreeMoves.includes(body.move.type) &&
        stateData.currentPlayerId && stateData.currentPlayerId !== body.move.player_id) {
      return errorResponse('Not your turn', 400, 'NOT_YOUR_TURN');
    }

    // ── Normalize move: ensure `data` sub-object exists ─────────────────
    // Client may send fields flat (e.g. { type, player_id, bid_value })
    // or nested (e.g. { type, player_id, data: { bid_value } }).
    const rawMove = body.move as Record<string, unknown>;
    if (!rawMove.data || typeof rawMove.data !== 'object') {
      const { type, player_id, ...rest } = rawMove;
      rawMove.data = rest;
    }
    const move = rawMove as MovePayload;

    // ── Validate move ─────────────────────────────────────────────────────
    const validationResult = validateMove(room.game_type, stateData, move);

    if (!validationResult.valid) {
      console.warn(
        `Invalid move attempt: room=${body.room_id} player=${body.move.player_id} ` +
        `type=${body.move.type} error=${validationResult.error_code}`,
      );
      return jsonResponse(validationResult, 400);
    }

    // ── Apply move ────────────────────────────────────────────────────────
    const newState = applyMove(room.game_type, stateData, move);
    const newPhase = (newState.phase as string) || 'playing';
    const dbPhase = mapDartPhaseToDb(newPhase);
    const newRound = (newState.roundNumber as number) ?? gameState.round;

    // ── Update state with optimistic locking ──────────────────────────────
    // Public projection + full private state written in ONE transaction via
    // the apply_game_state function: a losing writer can never leave them
    // disagreeing. Returns false when updated_at moved under us.
    const { publicState, hands } = splitState(newState);
    const { data: applied, error: updateErr } = await admin.rpc(
      'apply_game_state',
      {
        p_room_id: body.room_id,
        p_expected_updated_at: gameState.updated_at,
        p_public: publicState,
        p_private: newState,
        p_phase: dbPhase,
        p_round: newRound,
      },
    );

    if (updateErr) throw updateErr;
    if (!applied) {
      return errorResponse('State conflict — retry', 409, 'VERSION_CONFLICT');
    }

    // Per-player hand delivery — strictly AFTER winning the lock, so a
    // rejected concurrent move can't clobber the rows. private_state stays
    // the source of truth if this lags.
    await writeHandRows(admin, body.room_id, hands, botIds, newRound);

    // ── Record valid move ─────────────────────────────────────────────────
    // 29's declareTrump names the face-down trump: game_moves is readable by
    // every room member, so the suit must not land there (#273).
    const auditData =
      move.type === 'declareTrump' ? { hidden: true } : move.data;
    const nextSeqNo = await getNextSequenceNo(admin, body.room_id);
    await admin.from('game_moves').insert({
      room_id: body.room_id,
      player_id: move.player_id,
      move_type: move.type,
      move_data: auditData,
      round: gameState.round,
      sequence_no: nextSeqNo,
    });

    // ── Handle session restart (Play Again from gameEnd) ──────────────────
    if (isRestartAttempt && newPhase !== 'gameEnd' && newPhase !== 'complete') {
      await admin
        .from('game_rooms')
        .update({ status: 'playing' })
        .eq('id', body.room_id);

      // Re-arm the exactly-once reward guard so the fresh session grants
      // rewards again when it finishes.
      await admin
        .from('game_reward_grants')
        .delete()
        .eq('room_id', body.room_id);

      // Players are back in a live game — restore their activity so
      // friends see them as in-game again.
      const { data: activePlayers } = await admin
        .from('room_players')
        .select('user_id')
        .eq('room_id', body.room_id);
      for (const p of activePlayers ?? []) {
        await admin
          .from('profiles')
          .update({
            current_activity: {
              type: 'in_game',
              game_type: room.game_type,
              room_id: body.room_id,
              spectatable: true,
              joinable: false,
            },
          })
          .eq('id', p.user_id);
      }
    }

    // ── Handle game end ───────────────────────────────────────────────────
    if (newPhase === 'gameEnd' || newPhase === 'complete') {
      await admin
        .from('game_rooms')
        .update({ status: 'finished' })
        .eq('id', body.room_id);

      // Grant coins + XP (+ season XP) to human players, exactly once per room.
      // Never fails the move response — the game already ended.
      try {
        await grantGameEndRewards(admin, body.room_id, room.game_type, newState);
      } catch (e) {
        console.error('grantGameEndRewards failed', e);
      }

      // If this room is a tournament match, report the result + advance the
      // bracket. No-op for non-tournament rooms.
      try {
        await reportTournamentMatchResult(admin, body.room_id);
      } catch (e) {
        console.error('reportTournamentMatchResult failed', e);
      }

      // Clear player activities
      const { data: players } = await admin
        .from('room_players')
        .select('user_id')
        .eq('room_id', body.room_id);

      if (players) {
        for (const p of players) {
          await admin
            .from('profiles')
            .update({ current_activity: null })
            .eq('id', p.user_id);
        }
      }
    }

    return jsonResponse({
      valid: true,
      // Redacted for the CALLER: their own hand, plus bot hands when they
      // are the host. Other humans' cards never leave the server (#273).
      new_state: redactForViewer(newState, user.id, { isHost, botIds }),
      events: (newState.events as unknown[]) || [],
    });
  } catch (error) {
    console.error('Validate move error:', error);
    return errorResponse('Internal server error', 500);
  }
});

async function getNextSequenceNo(
  admin: ReturnType<typeof getSupabaseAdmin>,
  roomId: string,
): Promise<number> {
  const { data } = await admin
    .from('game_moves')
    .select('sequence_no')
    .eq('room_id', roomId)
    .order('sequence_no', { ascending: false })
    .limit(1);

  return (data?.[0]?.sequence_no || 0) + 1;
}
