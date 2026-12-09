import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/colors.dart';
import '../providers/block_providers.dart';
import '../providers/social_providers.dart';
import 'report_user_sheet.dart';

/// In-game safety sheet (#271): long-press an opponent's seat → Report /
/// Block. Deliberately lighter than [ProfilePeekSheet] — mid-game we only
/// need the safety actions, with zero game interruption (the table keeps
/// playing behind the sheet).
class PlayerActionsSheet extends ConsumerWidget {
  final String targetId;
  final String targetName;
  final String roomId;

  const PlayerActionsSheet({
    super.key,
    required this.targetId,
    required this.targetName,
    required this.roomId,
  });

  static Future<void> show(
    BuildContext context, {
    required String targetId,
    required String targetName,
    required String roomId,
  }) {
    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => PlayerActionsSheet(
        targetId: targetId,
        targetName: targetName,
        roomId: roomId,
      ),
    );
  }

  Future<void> _block(BuildContext context, WidgetRef ref) async {
    final currentUserId = ref.read(currentUserProvider)?.id;
    if (currentUserId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Block $targetName?'),
        content: const Text(
            "You won't see their chat, and they can't message, "
            'friend-request, or invite you. They are never told.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child:
                const Text('Block', style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(friendsRepositoryProvider).blockUser(
            blockerId: currentUserId,
            blockedId: targetId,
          );
      // Chat panels watch this — the block mutes them immediately.
      ref.invalidate(blockedUserIdsProvider);
      if (context.mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$targetName blocked')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't block — try again")),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.feltDark.withOpacity(0.97),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                targetName,
                style: GoogleFonts.poppins(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textOnFelt,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.flag_outlined,
                  color: AppColors.textOnFelt),
              title: Text('Report',
                  style: GoogleFonts.inter(color: AppColors.textOnFelt)),
              onTap: () {
                Navigator.pop(context);
                ReportUserSheet.show(
                  context,
                  targetId: targetId,
                  targetName: targetName,
                  reportContext: 'game',
                  contextId: roomId,
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.block, color: AppColors.danger),
              title: Text('Block',
                  style: GoogleFonts.inter(color: AppColors.danger)),
              onTap: () => _block(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}
