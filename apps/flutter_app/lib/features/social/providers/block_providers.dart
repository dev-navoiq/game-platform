import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import 'social_providers.dart';

/// Blocked user IDs for the current user.
///
/// Fails to an empty list: chat panels watch this on every table (#271), and
/// a transient auth/network failure must degrade to "nothing hidden", never
/// to a broken chat. Widget tests without Supabase land here too.
final blockedUserIdsProvider = FutureProvider<List<String>>((ref) async {
  try {
    final userId = ref.watch(currentUserProvider)?.id;
    if (userId == null) return [];
    return ref
        .watch(friendsRepositoryProvider)
        .getBlockedUserIds(userId: userId);
  } catch (_) {
    return [];
  }
});

/// Whether a specific user is blocked.
final isUserBlockedProvider =
    Provider.family<bool, String>((ref, targetUserId) {
  final blocked = ref.watch(blockedUserIdsProvider).valueOrNull ?? [];
  return blocked.contains(targetUserId);
});
