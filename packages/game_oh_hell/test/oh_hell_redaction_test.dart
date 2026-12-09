// #273 — private-hands cutover: the client must work from redacted states
// (own hand only + handCounts) and the engine must report the finished
// trick in the state so no hand-diff reconstruction is ever needed.

import 'package:flutter_test/flutter_test.dart';
import 'package:game_core/game_core.dart';
import 'package:game_oh_hell/game_oh_hell.dart';

void main() {
  const playerIds = ['p1', 'p2', 'p3', 'p4'];
  final rules = OhHellRules();

  OhHellState buildPlayingState({
    required String currentPlayerId,
    required Map<String, Hand> hands,
    List<TrickCard> trick = const [],
  }) {
    return OhHellState(
      phase: GamePhase.playing,
      currentPlayerId: currentPlayerId,
      playerOrder: playerIds,
      dealerIndex: 0,
      hands: hands,
      currentTrick: trick,
      cardsThisRound: 4,
      roundSequenceIndex: 0,
      totalRounds: 25,
      bids: const {'p1': 1, 'p2': 1, 'p3': 1, 'p4': 0},
      tricksWon: {for (final id in playerIds) id: 0},
      scores: {for (final id in playerIds) id: 0},
    );
  }

  group('lastCompletedTrick (#273)', () {
    test('completing a trick reports cards, winner, and turnNumber', () {
      final state = buildPlayingState(
        currentPlayerId: 'p4',
        hands: {
          'p1': Hand([const PlayingCard(Suit.clubs, Rank.two)]),
          'p2': Hand([const PlayingCard(Suit.clubs, Rank.three)]),
          'p3': Hand([const PlayingCard(Suit.clubs, Rank.four)]),
          'p4': Hand([const PlayingCard(Suit.hearts, Rank.two)]),
        },
        trick: const [
          TrickCard(
              playerId: 'p1',
              card: PlayingCard(Suit.clubs, Rank.ace),
              seatIndex: 0),
          TrickCard(
              playerId: 'p2',
              card: PlayingCard(Suit.clubs, Rank.king),
              seatIndex: 1),
          TrickCard(
              playerId: 'p3',
              card: PlayingCard(Suit.clubs, Rank.queen),
              seatIndex: 2),
        ],
      );

      final result = rules.applyMove(
        state,
        OhHellPlayCardMove(
          playerId: 'p4',
          card: const PlayingCard(Suit.hearts, Rank.two),
        ),
      );

      expect(result.isValid, isTrue);
      final s = result.newState!;
      final completed = s.lastCompletedTrick;
      expect(completed, isNotNull);
      // Hearts are always trump — p4's lone heart takes it.
      expect(completed!.winnerId, 'p4');
      expect(completed.cards, hasLength(4));
      expect(completed.turnNumber, s.turnNumber);
      expect(s.currentTrick, isEmpty);
    });
  });

  group('redacted state deserialization (#273)', () {
    test('fromJson tolerates empty hands + handCounts', () {
      final full = buildPlayingState(
        currentPlayerId: 'p1',
        hands: {
          for (final id in playerIds)
            id: Hand([const PlayingCard(Suit.clubs, Rank.two)]),
        },
      );
      // Simulate the server's public projection.
      final json = full.toJson();
      json['hands'] = <String, dynamic>{};
      json['handCounts'] = {for (final id in playerIds) id: 1};

      final redacted = OhHellState.fromJson(json);
      expect(redacted.hands, isEmpty);
      expect(redacted.handCounts['p3'], 1);
      expect(redacted.currentPlayerId, 'p1');
    });

    test('fromJson tolerates a missing hands key entirely', () {
      final full = buildPlayingState(
        currentPlayerId: 'p1',
        hands: {
          for (final id in playerIds)
            id: Hand([const PlayingCard(Suit.clubs, Rank.two)]),
        },
      );
      final json = full.toJson()..remove('hands');
      expect(() => OhHellState.fromJson(json), returnsNormally);
    });

    test('states differing only in hands are NOT equal (merge must emit)',
        () {
      final empty = buildPlayingState(currentPlayerId: 'p1', hands: {});
      final withHand = empty.copyWith(hands: {
        'p1': Hand([const PlayingCard(Suit.clubs, Rank.two)]),
      });
      expect(empty == withHand, isFalse);
    });

    test('lastCompletedTrick survives a toJson/fromJson round trip', () {
      final state = buildPlayingState(currentPlayerId: 'p1', hands: {})
          .copyWith(
        lastCompletedTrick: const CompletedTrick(
          cards: [
            TrickCard(
                playerId: 'p2',
                card: PlayingCard(Suit.hearts, Rank.ace),
                seatIndex: 1),
          ],
          winnerId: 'p2',
          turnNumber: 7,
        ),
      );
      final parsed = OhHellState.fromJson(state.toJson());
      expect(parsed.lastCompletedTrick, state.lastCompletedTrick);
    });
  });
}
