import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:game_core/game_core.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/colors.dart';
import '../../../../shared/widgets/glass_container.dart';
import '../../../../shared/widgets/social_mode_indicator.dart';
import '../../providers/game_provider.dart';

/// Top HUD bar for the game screen.
///
/// Decluttered per #322: round info + trump + status chip on the left,
/// conditional badges and the action icons on the right. The game-name
/// pill and cards-dealt text were removed (decorative); the menu button
/// renders only when a screen actually wires [onMenuTap].
class GameHud extends StatelessWidget {
  final int? roundNumber;
  final int? totalRounds;
  final String? trumpInfo;
  final RoomSocialMode socialMode;
  final bool isSpectator;
  /// Optional phase-dependent status segment appended to the round pill
  /// (e.g. a live "3/5 claimed" counter during bidding, or "Over +2" once
  /// bids close). Game-agnostic — the screen decides text and tint.
  final String? roundStatusText;
  final Color? roundStatusColor;
  /// When non-null the status segment is tappable (e.g. to explain what
  /// Over/Under means).
  final VoidCallback? onRoundStatusTap;
  final VoidCallback? onMenuTap;
  /// When non-null, render a scoreboard icon button in the HUD that opens
  /// the score sheet. Replaces the larger "Show scoreboard" button that
  /// used to live in the round-end ribbon.
  final VoidCallback? onScoreboardTap;
  /// When non-null, renders an exit icon button that triggers forfeit /
  /// leave. Moved here from the bottom GameActions row to free up vertical
  /// space near the player's hand.
  final VoidCallback? onForfeitTap;

  const GameHud({
    super.key,
    this.roundNumber,
    this.totalRounds,
    this.trumpInfo,
    this.socialMode = RoomSocialMode.full,
    this.isSpectator = false,
    this.roundStatusText,
    this.roundStatusColor,
    this.onRoundStatusTap,
    this.onMenuTap,
    this.onScoreboardTap,
    this.onForfeitTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          // Stream health: when the realtime subscription is reconnecting,
          // the table may be stale — say so instead of impersonating a live
          // view (#186). Consumer-scoped so every game's HUD gets it free.
          Consumer(builder: (context, ref, _) {
            final healthy = ref.watch(gameStreamHealthyProvider);
            if (healthy) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GlassContainer(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 9,
                      height: 9,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: AppColors.accentSoft,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Reconnecting…',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: AppColors.accentSoft,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),

          // Round info
          if (roundNumber != null)
            GlassContainer(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    // The engine advances roundNumber when a round COMPLETES,
                    // so at round end / game end it reads one past the total
                    // ("Round 8/7"). Clamp for display — there is no round 8.
                    switch ((roundNumber ?? 1, totalRounds)) {
                      (final int round, final int total) =>
                        'Round ${round > total ? total : round}/$total',
                      (final int round, null) => 'Round $round',
                    },
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textDark,
                    ),
                  ),
                  if (trumpInfo != null) ...[
                    const SizedBox(width: 5),
                    Text(
                      trumpInfo!,
                      style: const TextStyle(
                        fontSize: 15,
                        color: AppColors.cardRed,
                      ),
                    ),
                  ],
                  if (roundStatusText != null) ...[
                    const SizedBox(width: 5),
                    GestureDetector(
                      onTap: onRoundStatusTap,
                      child: Container(
                        key: const Key('hud-round-status'),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: (roundStatusColor ?? AppColors.textMuted)
                              .withOpacity(0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          roundStatusText!,
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: roundStatusColor ?? AppColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),

          const Spacer(),

          // Social mode (only shown when not Full)
          if (socialMode != RoomSocialMode.full) ...[
            SocialModeIndicator(mode: socialMode),
            const SizedBox(width: 6),
          ],

          // Spectator badge
          if (isSpectator) ...[
            GlassContainer(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                'Spectating',
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],

          // Scoreboard icon (sibling to the menu button)
          if (onScoreboardTap != null) ...[
            GestureDetector(
              onTap: onScoreboardTap,
              child: GlassContainer(
                borderRadius: 17,
                padding: EdgeInsets.zero,
                child: const SizedBox(
                  width: 34,
                  height: 34,
                  child: Icon(
                    Icons.leaderboard_outlined,
                    color: AppColors.textDark,
                    size: 18,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],

          // Forfeit / exit icon (sibling to scoreboard + menu)
          if (onForfeitTap != null) ...[
            GestureDetector(
              onTap: onForfeitTap,
              child: GlassContainer(
                borderRadius: 17,
                padding: EdgeInsets.zero,
                child: const SizedBox(
                  width: 34,
                  height: 34,
                  child: Icon(
                    Icons.exit_to_app,
                    color: AppColors.textDark,
                    size: 18,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],

          // Menu button — only when the screen wires a real menu (#322);
          // it rendered dead on every screen before.
          if (onMenuTap != null)
          GestureDetector(
            onTap: onMenuTap,
            child: GlassContainer(
              borderRadius: 17,
              padding: EdgeInsets.zero,
              child: const SizedBox(
                width: 34,
                height: 34,
                child: Icon(
                  Icons.more_horiz,
                  color: AppColors.textDark,
                  size: 20,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
