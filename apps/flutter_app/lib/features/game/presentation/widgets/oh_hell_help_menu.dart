import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/colors.dart';
import '../../../../shared/widgets/glass_bottom_sheet.dart';
import '../../../lobby/models/room_member.dart';
import '../../../social/widgets/report_user_sheet.dart';

/// The HUD "…" menu for Oh Hell (#322): the button's first real job.
/// Entries: How scoring works · Report a player (humans only; second door
/// to the same sheet as the seat long-press).
class OhHellHelpMenu {
  OhHellHelpMenu._();

  static Future<void> show(
    BuildContext context, {
    required String roomId,
    required String localPlayerId,
    required Map<String, RoomMember> members,
  }) {
    // Human opponents only — never bots, never yourself. Spectators simply
    // get no Report entry (nothing to crash on).
    final reportable = members.entries
        .where((e) => e.key != localPlayerId && !e.value.isBot)
        .toList();

    return GlassBottomSheet.show<void>(
      context: context,
      title: 'Game menu',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.school_outlined,
                color: AppColors.textDark),
            title: Text('How scoring works',
                style: GoogleFonts.inter(
                    fontSize: 14, color: AppColors.textDark)),
            onTap: () {
              Navigator.pop(context);
              showScoringSheet(context);
            },
          ),
          if (reportable.isNotEmpty)
            ListTile(
              leading:
                  const Icon(Icons.flag_outlined, color: AppColors.textDark),
              title: Text('Report a player',
                  style: GoogleFonts.inter(
                      fontSize: 14, color: AppColors.textDark)),
              onTap: () {
                Navigator.pop(context);
                _showReportPicker(context, roomId, reportable);
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  static void _showReportPicker(
    BuildContext context,
    String roomId,
    List<MapEntry<String, RoomMember>> reportable,
  ) {
    GlassBottomSheet.show<void>(
      context: context,
      title: 'Report who?',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in reportable)
            ListTile(
              leading: const Icon(Icons.person_outline,
                  color: AppColors.textDark),
              title: Text(e.value.displayName,
                  style: GoogleFonts.inter(
                      fontSize: 14, color: AppColors.textDark)),
              onTap: () {
                Navigator.pop(context);
                ReportUserSheet.show(
                  context,
                  targetId: e.key,
                  targetName: e.value.displayName,
                  reportContext: 'game',
                  contextId: roomId,
                );
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// Plain-language scoring help — written for a first-time player.
  /// Doubles as the seed content for the How to Play decision (#26/#36).
  static void showScoringSheet(BuildContext context) {
    GlassBottomSheet.show<void>(
      context: context,
      title: 'How scoring works',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: const [
            _HelpRow('🎯',
                'Each round, predict EXACTLY how many tricks you will win. '
                'That prediction is your bid.'),
            _HelpRow('🏆',
                'Hit your bid exactly → 10 points + 11 per trick bid. '
                'Bid 2 and win exactly 2 → 32 points. Bid 0 and win none → 10.'),
            _HelpRow('❌',
                'Miss your bid — even by one trick, over OR under → 0 points '
                'for the round.'),
            _HelpRow('♥️',
                'Hearts are ALWAYS trump. Any heart beats any card of '
                'another suit.'),
            _HelpRow('🃏',
                'You must follow the suit that was led if you can. Out of '
                'that suit? Play anything — including a heart to trump.'),
            _HelpRow('🚫',
                "The dealer bids last and may not pick the number that would "
                'make everyone able to succeed — so at least one player must '
                'miss. That is the “Oh Hell”.'),
            _HelpRow('📈',
                'The Over/Under chip up top compares everyone’s bids with '
                'the tricks available this round — Over means players '
                'promised more tricks than exist.'),
          ],
        ),
      ),
    );
  }
}

class _HelpRow extends StatelessWidget {
  final String emoji;
  final String text;
  const _HelpRow(this.emoji, this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.inter(
                fontSize: 13,
                height: 1.45,
                color: AppColors.textOnFelt,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
