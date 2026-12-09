import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/colors.dart';
import '../providers/block_providers.dart';
import '../providers/social_providers.dart';

/// A blocked player as the management list shows them.
class BlockedProfile {
  final String id;
  final String username;
  final String displayName;
  final String? avatarUrl;

  const BlockedProfile({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatarUrl,
  });
}

/// Profiles of everyone the current user has blocked.
final blockedProfilesProvider =
    FutureProvider<List<BlockedProfile>>((ref) async {
  final ids = await ref.watch(blockedUserIdsProvider.future);
  if (ids.isEmpty) return const [];
  final client = ref.read(supabaseProvider);
  final rows = await client
      .from('profiles')
      .select('id, username, display_name, avatar_url')
      .inFilter('id', ids);
  return rows
      .map((r) => BlockedProfile(
            id: r['id'] as String,
            username: (r['username'] ?? '') as String,
            displayName:
                (r['display_name'] ?? r['username'] ?? 'Player') as String,
            avatarUrl: r['avatar_url'] as String?,
          ))
      .toList();
});

/// Settings → Blocked players (#271): see everyone you've blocked and
/// unblock them. Unblocking restores DMs, friend requests, invites, and
/// their table chat.
class BlockedPlayersScreen extends ConsumerWidget {
  const BlockedPlayersScreen({super.key});

  Future<void> _unblock(
      BuildContext context, WidgetRef ref, BlockedProfile p) async {
    final currentUserId = ref.read(currentUserProvider)?.id;
    if (currentUserId == null) return;
    try {
      await ref.read(friendsRepositoryProvider).unblockUser(
            blockerId: currentUserId,
            blockedId: p.id,
          );
      ref.invalidate(blockedUserIdsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${p.displayName} unblocked')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't unblock — try again")),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profilesAsync = ref.watch(blockedProfilesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Blocked players')),
      body: profilesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => const Center(
          child: Text("Couldn't load your blocked list"),
        ),
        data: (profiles) {
          if (profiles.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  "You haven't blocked anyone.\n\nLong-press a player at "
                  'the table, or open their profile, to block them.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            );
          }
          return ListView.separated(
            itemCount: profiles.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final p = profiles[i];
              return ListTile(
                leading: CircleAvatar(
                  backgroundImage:
                      p.avatarUrl != null ? NetworkImage(p.avatarUrl!) : null,
                  child: p.avatarUrl == null
                      ? Text(p.displayName.isNotEmpty
                          ? p.displayName[0].toUpperCase()
                          : '?')
                      : null,
                ),
                title: Text(p.displayName),
                subtitle: Text('@${p.username}'),
                trailing: TextButton(
                  onPressed: () => _unblock(context, ref, p),
                  child: const Text('Unblock'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
