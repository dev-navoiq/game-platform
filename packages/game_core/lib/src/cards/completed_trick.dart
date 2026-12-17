import 'package:equatable/equatable.dart';

import 'trick_card.dart';

/// The last trick that completed, as the server engine reports it (#273).
///
/// Before hand redaction, clients reconstructed a cleared trick by diffing
/// opponents' hands between frames — impossible once opponents' cards no
/// longer leave the server. The engines now emit the finished trick
/// directly; [turnNumber] uniquely identifies the completion so a remount
/// never replays an old one.
class CompletedTrick extends Equatable {
  final List<TrickCard> cards;
  final String winnerId;
  final int turnNumber;

  const CompletedTrick({
    required this.cards,
    required this.winnerId,
    required this.turnNumber,
  });

  Map<String, dynamic> toJson() => {
        'cards': cards.map((c) => c.toJson()).toList(),
        'winnerId': winnerId,
        'turnNumber': turnNumber,
      };

  static CompletedTrick? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final winnerId = json['winnerId'] as String?;
    if (winnerId == null) return null;
    return CompletedTrick(
      cards: (json['cards'] as List?)
              ?.map((c) => TrickCard.fromJson(Map<String, dynamic>.from(c as Map)))
              .toList() ??
          const [],
      winnerId: winnerId,
      turnNumber: (json['turnNumber'] as int?) ?? 0,
    );
  }

  @override
  List<Object?> get props => [cards, winnerId, turnNumber];
}
