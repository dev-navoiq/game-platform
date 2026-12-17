import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/lobby/models/room_member.dart';

final supabaseServiceProvider = Provider<SupabaseService>((ref) {
  return SupabaseService(Supabase.instance.client);
});

/// Merge the public `hands` projection with the locally-cached per-player
/// private hands for a game-state row, returning a Map<String,dynamic> safe
/// for the game engine's `fromJson`.
///
/// Two subtleties this guards, both learned the hard way:
///  - #339: keys are rebuilt as String. Realtime delivers nested jsonb as
///    Map<dynamic,dynamic>, and spreading a `dynamic` map made Dart infer
///    Map<dynamic,dynamic>, which then threw in OhHellState.fromJson's
///    `as Map<String,dynamic>` cast — breaking the load for every joiner.
///  - #342: a private hand is injected only when its size agrees with the
///    public [handCounts] for that player. The server writes game_states
///    BEFORE player_hands (validate-move), so a public update can land while
///    a cached hand is a move behind — injecting that stale (larger) hand
///    flashed a wrong card count until the hand row caught up. On a mismatch
///    the player is left count-only (handCounts drives the UI, so the number
///    is right and no wrong cards show) until the fresh hand arrives.
Map<String, dynamic> mergeHandsRespectingCounts(
  dynamic publicHands,
  Map<String, dynamic> privateHands,
  dynamic handCounts,
) {
  final merged = <String, dynamic>{};
  if (publicHands is Map) {
    publicHands.forEach((k, v) => merged['$k'] = v);
  }
  privateHands.forEach((pid, hand) {
    final expected = handCounts is Map ? handCounts[pid] : null;
    final actual = hand is List ? hand.length : null;
    if (expected is int && actual != null && expected != actual) {
      return; // stale — skip; render count-only for this player
    }
    merged[pid] = hand;
  });
  return merged;
}

/// Handle for a self-healing game-state subscription (see
/// [SupabaseService.subscribeToGameState]). Cancel to stop the stream,
/// reconnect attempts, and the staleness watchdog together.
class GameStateSubscription {
  GameStateSubscription._();

  /// Inert handle for tests/mocks — carries no stream, timers, or watchdog.
  GameStateSubscription.inert() : _disposed = true;
  bool _disposed = false;
  StreamSubscription<dynamic>? _sub;
  StreamSubscription<dynamic>? _handsSub;
  Timer? _reconnectTimer;
  Timer? _handsRefetchTimer;
  Timer? _watchdog;

  void cancel() {
    _disposed = true;
    _sub?.cancel();
    _handsSub?.cancel();
    _reconnectTimer?.cancel();
    _handsRefetchTimer?.cancel();
    _watchdog?.cancel();
  }
}

/// Server-side rejection of a move (validate-move 4xx). Carries the
/// structured `code` (e.g. NOT_YOUR_TURN, WRONG_PHASE, VERSION_CONFLICT,
/// FORBIDDEN_BID) so the bot move controller can decide whether to retry
/// vs. log-and-skip, and so the UI can show actionable text.
class MoveRejection implements Exception {
  final String code;
  final String message;
  const MoveRejection({required this.code, required this.message});

  @override
  String toString() => 'MoveRejection($code): $message';
}

class SupabaseService {
  final SupabaseClient _client;

  SupabaseService(this._client);

  SupabaseClient get client => _client;

  // ── Auth ──────────────────────────────────────────────────────────────────

  User? get currentUser => _client.auth.currentUser;

  Future<String> signInAsGuest() async {
    final response = await _client.auth.signInAnonymously();
    return response.user!.id;
  }

  Future<String> signInWithEmail({
    required String email,
    required String password,
  }) async {
    final response = await _client.auth.signInWithPassword(
      email: email,
      password: password,
    );
    return response.user!.id;
  }

  Future<Map<String, dynamic>> getProfile({String? userId}) async {
    final uid = userId ?? _client.auth.currentUser!.id;
    final response =
        await _client.from('profiles').select().eq('id', uid).single();
    return response;
  }

  // ── Rooms (via edge functions) ────────────────────────────────────────────

  Future<Map<String, dynamic>> createRoom({
    required String gameType,
    required String socialMode,
    int maxPlayers = 4,
    bool isPrivate = false,
    String? password,
    Map<String, dynamic>? config,
  }) async {
    final response = await _client.functions.invoke(
      'create-room',
      body: {
        'game_type': gameType,
        'social_mode': socialMode,
        'max_players': maxPlayers,
        'is_private': isPrivate,
        if (password != null) 'password': password,
        if (config != null) 'config': config,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> joinRoom({
    String? roomId,
    String? roomCode,
    String? password,
    bool asSpectator = false,
  }) async {
    final response = await _client.functions.invoke(
      'join-room',
      body: {
        if (roomId != null) 'room_id': roomId,
        if (roomCode != null) 'room_code': roomCode,
        if (password != null) 'password': password,
        'as_spectator': asSpectator,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  /// Leave a room via the `leave-room` edge function.
  ///
  /// The edge function handles the lifecycle correctly: in a lobby room it
  /// removes the row; in a 'playing' room it parks the slot (sets
  /// `disconnected_at`) and appends a substitute bot inheriting the user's
  /// ID so the table keeps moving. It also transfers host if needed and
  /// abandons the room when no live humans remain.
  ///
  /// [reason] is forwarded as analytics + future UX hint. Default `'left'`
  /// covers voluntary lobby exits; the Forfeit button passes `'forfeited'`.
  Future<void> leaveRoom({
    required String roomId,
    String reason = 'left',
  }) async {
    await _client.functions.invoke(
      'leave-room',
      body: {
        'room_id': roomId,
        'reason': reason,
      },
    );
  }

  /// Fetch the shareable 6-character room code for a given room UUID.
  /// Used after create-room (where the code is in the response anyway, but
  /// we may not have plumbed it through) and after join-by-code where we
  /// only know the code, not the UUID.
  Future<String> getRoomCode({required String roomId}) async {
    final row = await _client
        .from('game_rooms')
        .select('code')
        .eq('id', roomId)
        .single();
    return row['code'] as String;
  }

  /// Add a bot player to the room via server-side RPC.
  /// Inserts into room_players so the bot counts toward the player total.
  /// Returns the generated bot UUID.
  Future<String> addBot({
    required String roomId,
    required String difficulty,
  }) async {
    final botId = await _client.rpc('add_bot_to_room', params: {
      'p_room_id': roomId,
      'p_difficulty': difficulty,
    });
    return botId as String;
  }

  Future<void> updateRoomSocialMode({
    required String roomId,
    required String mode,
  }) async {
    await _client.from('game_rooms').update({
      'social_mode': mode,
    }).eq('id', roomId);
  }

  void subscribeToRoom({
    required String roomId,
    required Function onUpdate,
  }) {
    _client
        .from('game_rooms')
        .stream(primaryKey: ['id'])
        .eq('id', roomId)
        .listen((data) {
          if (data.isNotEmpty) {
            onUpdate(data.first);
          }
        });
  }

  /// One-shot reconciliation: pulls room metadata + roster and stitches
  /// humans (room_players) + bots (game_rooms.config.bots) into a single
  /// ordered member list.
  Future<RoomSnapshot> fetchRoomSnapshot({required String roomId}) async {
    final room = await _client
        .from('game_rooms')
        .select(
            'code, social_mode, status, created_by, config, game_type, max_players')
        .eq('id', roomId)
        .single();

    // Disambiguate the embedded join: as of the 2026-06-09 migration,
    // room_players has TWO foreign keys to profiles — user_id (the seat
    // owner) and original_user_id (set when a bot subs in). PostgREST
    // returns PGRST201 if we ask for `profiles(...)` without naming which
    // relationship to follow. Force the user_id FK.
    final players = await _client
        .from('room_players')
        .select(
          'user_id, seat_index, is_ready, is_spectator, '
          'profiles!room_players_user_id_fkey(display_name, username)',
        )
        .eq('room_id', roomId)
        .order('seat_index');

    final hostId = room['created_by'] as String;
    final currentUserId = _client.auth.currentUser?.id;
    final config = room['config'] as Map<String, dynamic>?;
    final bots = (config?['bots'] as List?)
            ?.cast<Map<String, dynamic>>() ??
        const <Map<String, dynamic>>[];

    final members = <RoomMember>[];

    for (final p in players as List) {
      final row = p as Map<String, dynamic>;
      final userId = row['user_id'] as String;
      final profile = row['profiles'] as Map<String, dynamic>?;
      final name = (profile?['display_name'] as String?) ??
          (profile?['username'] as String?) ??
          'Player';
      members.add(RoomMember(
        id: userId,
        displayName: name,
        seatIndex: row['seat_index'] as int,
        isHost: userId == hostId,
        isBot: false,
        isReady: (row['is_ready'] as bool?) ?? false,
        isCurrentUser: userId == currentUserId,
        isSpectator: (row['is_spectator'] as bool?) ?? false,
      ));
    }

    for (final b in bots) {
      members.add(RoomMember(
        id: b['id'] as String,
        displayName: 'Bot',
        seatIndex: (b['seat_index'] as int?) ?? members.length,
        isHost: false,
        isBot: true,
        isReady: true,
        isCurrentUser: false,
        botDifficulty: b['difficulty'] as String?,
      ));
    }

    members.sort((a, b) => a.seatIndex.compareTo(b.seatIndex));

    return RoomSnapshot(
      roomCode: room['code'] as String,
      socialMode: room['social_mode'] as String,
      status: room['status'] as String,
      gameType: room['game_type'] as String,
      maxPlayers: (room['max_players'] as int?) ?? 4,
      members: members,
      tournamentId: config?['tournament_id'] as String?,
    );
  }

  /// Streams realtime changes affecting the room roster. Fires the callback
  /// whenever either `room_players` (humans joining/leaving/readying) or
  /// `game_rooms` (host changing social mode, bot list updating, status
  /// transitioning) changes for this room. The caller reloads the snapshot
  /// inside the callback.
  ///
  /// Returns a dispose function that tears down both underlying subscriptions.
  /// Must be invoked from the screen's `dispose()`.
  void Function() subscribeToRoomMembership({
    required String roomId,
    required void Function() onChanged,
  }) {
    final playersSub = _client
        .from('room_players')
        .stream(primaryKey: ['id'])
        .eq('room_id', roomId)
        .listen((_) => onChanged());

    final roomSub = _client
        .from('game_rooms')
        .stream(primaryKey: ['id'])
        .eq('id', roomId)
        .listen((_) => onChanged());

    return () {
      playersSub.cancel();
      roomSub.cancel();
    };
  }

  // ── Game ──────────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> startGame({required String roomId}) async {
    final response = await _client.functions.invoke(
      'start-game',
      body: {'room_id': roomId},
    );
    return response.data as Map<String, dynamic>;
  }

  GameStateSubscription subscribeToGameState({
    required String roomId,
    required Function onUpdate,
    void Function(bool healthy)? onHealth,
  }) {
    final handle = GameStateSubscription._();
    var attempt = 0;

    // ── Private-hand merge (C5/#273) ────────────────────────────────────
    // game_states.state_data is the PUBLIC projection (hands empty, counts
    // only). Each player's own cards — and the bots', when this client is
    // the host — arrive as player_hands rows (RLS decides which rows we can
    // see). We cache both sides and hand the game provider a merged row.
    Map<String, dynamic>? publicRow;
    final handsByPlayer = <String, dynamic>{};
    final roundByPlayer = <String, int>{};
    var handsRefetchesLeft = 0;

    void emitMerged() {
      final row = publicRow;
      if (row == null || handle._disposed) return;
      final stateData = row['state_data'];
      if (stateData is! Map) {
        onUpdate(row);
        return;
      }
      final mergedState = Map<String, dynamic>.from(stateData);
      mergedState['hands'] = mergeHandsRespectingCounts(
        mergedState['hands'],
        handsByPlayer,
        mergedState['handCounts'],
      );
      onUpdate({...row, 'state_data': mergedState});
    }

    void applyHandRows(List<dynamic> rows) {
      for (final r in rows) {
        if (r is! Map) continue;
        final pid = r['user_id'] as String?;
        if (pid == null) continue;
        final round = (r['round'] as int?) ?? 1;
        // A hand row can arrive out of order — never let an older deal
        // overwrite a newer one.
        if ((roundByPlayer[pid] ?? 0) > round) continue;
        handsByPlayer[pid] = r['hand'];
        roundByPlayer[pid] = round;
      }
    }

    Future<void> fetchHands() async {
      try {
        final rows = await _client
            .from('player_hands')
            .select('user_id, hand, round')
            .eq('room_id', roomId);
        if (!handle._disposed) {
          applyHandRows(rows);
          emitMerged();
        }
      } catch (_) {/* transient — watchdog retries */}
    }

    // At a new deal the public row (round N+1) can land a beat before the
    // hand rows: rather than show last round's cards, refetch briefly.
    void checkHandFreshness() {
      if (publicRow == null || handsByPlayer.isEmpty) return;
      final stateRound = publicRow?['round'] as int?;
      final roundStale = stateRound != null &&
          roundByPlayer.values.any((r) => r < stateRound);
      // #342: also stale when a cached hand's size disagrees with the public
      // handCounts (the mid-round, same-round case the round check misses) —
      // refetch so the fresh cards land fast and the count-only gap is brief.
      final stateData = publicRow?['state_data'];
      final counts = stateData is Map ? stateData['handCounts'] : null;
      final countStale = counts is Map &&
          handsByPlayer.entries.any((e) {
            final expected = counts[e.key];
            final actual = e.value is List ? (e.value as List).length : null;
            return expected is int && actual != null && expected != actual;
          });
      if (!roundStale && !countStale) {
        handsRefetchesLeft = 0;
        return;
      }
      if (handle._handsRefetchTimer != null) return;
      if (handsRefetchesLeft <= 0) handsRefetchesLeft = 4;
      handle._handsRefetchTimer =
          Timer(const Duration(milliseconds: 150), () {
        handle._handsRefetchTimer = null;
        handsRefetchesLeft--;
        if (handle._disposed || handsRefetchesLeft < 0) return;
        fetchHands().then((_) => checkHandFreshness());
      });
    }

    // One-shot catch-up read. Run on every (re)connect and by the watchdog:
    // realtime rows missed while the socket was down are unrecoverable from
    // the stream itself, so the current row is the source of truth.
    Future<void> fetchCurrent() async {
      try {
        final rows = await _client
            .from('game_states')
            .select()
            .eq('room_id', roomId)
            .limit(1);
        if (!handle._disposed && rows.isNotEmpty) {
          onHealth?.call(true);
          publicRow = Map<String, dynamic>.from(rows.first);
          emitMerged();
          checkHandFreshness();
        }
      } catch (_) {
        // Transient REST failure — the watchdog will try again.
      }
      await fetchHands();
    }

    late void Function() connect;
    void scheduleReconnect() {
      if (handle._disposed || handle._reconnectTimer != null) return;
      // Tell the UI the table may be stale — players deserve to know they
      // are looking at a reconnecting view, not a live one (#186).
      onHealth?.call(false);
      attempt++;
      final delay = Duration(seconds: attempt < 5 ? 1 << attempt : 30);
      handle._reconnectTimer = Timer(delay, () {
        handle._reconnectTimer = null;
        connect();
        fetchCurrent();
      });
    }

    connect = () {
      if (handle._disposed) return;
      handle._sub?.cancel();
      handle._sub = _client
          .from('game_states')
          .stream(primaryKey: ['id'])
          .eq('room_id', roomId)
          .listen(
            (data) {
              attempt = 0;
              onHealth?.call(true);
              if (data.isNotEmpty) {
                publicRow = Map<String, dynamic>.from(data.first);
                emitMerged();
                checkHandFreshness();
              }
            },
            // A dead channel used to end the stream silently and the table
            // froze until re-login (#180). Any error/close now reconnects
            // with backoff and catches up via REST.
            onError: (_) => scheduleReconnect(),
            onDone: scheduleReconnect,
            cancelOnError: false,
          );

      // Own-hand (and host: bot-hand) delivery. Errors here are non-fatal:
      // the watchdog's fetchHands keeps the cards fresh over REST.
      handle._handsSub?.cancel();
      handle._handsSub = _client
          .from('player_hands')
          .stream(primaryKey: ['room_id', 'user_id'])
          .eq('room_id', roomId)
          .listen(
            (rows) {
              applyHandRows(rows);
              emitMerged();
            },
            onError: (_) {/* fetchHands covers it */},
            cancelOnError: false,
          );
    };

    connect();
    // Watchdog: some socket deaths emit neither error nor done — the stream
    // just goes quiet. A slow poll guarantees the table can never stay stale
    // for more than ~25s no matter how the channel died.
    // 10s (was 25s): in a live card game a stale view for 25 seconds meant
    // missing a whole trick or more (#186).
    handle._watchdog = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!handle._disposed) fetchCurrent();
    });
    return handle;
  }

  Future<Map<String, dynamic>> sendMove({
    required String roomId,
    required dynamic move,
  }) async {
    final body = {
      'room_id': roomId,
      'move': move is Map ? move : (move as dynamic).toJson(),
    };
    try {
      final response = await _client.functions.invoke(
        'validate-move',
        body: body,
      );
      final data = (response.data as Map<String, dynamic>?) ?? const {};
      // Rule-level validation rejections (validate-move returns 400 with
      // jsonResponse(validationResult)) carry `error_code` rather than
      // `code`. Detect & raise so the bot path retries / logs / surfaces.
      if (data['valid'] == false ||
          data['error_code'] is String ||
          data['code'] is String) {
        throw MoveRejection(
          code: (data['error_code'] as String?) ??
              (data['code'] as String?) ??
              'UNKNOWN',
          message: (data['error'] as String?) ?? 'Move rejected',
        );
      }
      return data;
    } on FunctionException catch (e) {
      // supabase_flutter throws FunctionException for non-2xx responses
      // from edge functions. The body is in e.details. Normalize to
      // MoveRejection so callers don't have to special-case the transport.
      final details = e.details;
      if (details is Map) {
        throw MoveRejection(
          code: (details['error_code'] as String?) ??
              (details['code'] as String?) ??
              'HTTP_${e.status}',
          message:
              (details['error'] as String?) ?? e.reasonPhrase ?? 'Move rejected',
        );
      }
      throw MoveRejection(
        code: 'HTTP_${e.status}',
        message: e.reasonPhrase ?? 'Move rejected',
      );
    }
  }

  Future<Map<String, dynamic>> reconcileState({
    required String roomId,
  }) async {
    final response = await _client.functions.invoke(
      'reconcile-state',
      body: {'room_id': roomId},
    );
    return response.data as Map<String, dynamic>;
  }

  // ── Matchmaking ───────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> findMatch({
    required String gameType,
    int? playerCount,
  }) async {
    final response = await _client.functions.invoke(
      'matchmaking',
      body: {
        'game_type': gameType,
        if (playerCount != null) 'player_count': playerCount,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  // ── Voice ─────────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> requestVoiceToken({
    required String roomId,
  }) async {
    final response = await _client.functions.invoke(
      'voice-token',
      body: {'room_id': roomId},
    );
    return response.data as Map<String, dynamic>;
  }

  // ── Economy ───────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> claimDailyBonus() async {
    final response = await _client.functions.invoke(
      'claim-daily-bonus',
      body: {},
    );
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> claimChallengeReward({
    required String challengeId,
  }) async {
    final response = await _client.functions.invoke(
      'claim-challenge-reward',
      body: {'challenge_id': challengeId},
    );
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> recordReferral({
    required String referralCode,
  }) async {
    final response = await _client.functions.invoke(
      'record-referral',
      body: {'referral_code': referralCode},
    );
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> claimSeasonReward({
    required String seasonId,
    required int level,
  }) async {
    final response = await _client.functions.invoke(
      'grant-season-reward',
      body: {'season_id': seasonId, 'level': level},
    );
    return response.data as Map<String, dynamic>;
  }

  // ── Chat ──────────────────────────────────────────────────────────────────

  Future<void> insertChatMessage({
    required String roomId,
    required String message,
    required String senderId,
  }) async {
    await _client.from('chat_messages').insert({
      'room_id': roomId,
      'content': message,
      'user_id': senderId,
    });
  }

  void subscribeToRoomMessages({
    required String roomId,
    required Function onMessage,
  }) {
    _client
        .from('chat_messages')
        .stream(primaryKey: ['id'])
        .eq('room_id', roomId)
        .listen((data) {
          for (final msg in data) {
            onMessage(msg);
          }
        });
  }
}
