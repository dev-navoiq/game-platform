import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/routing/routes.dart';
import '../../../../core/services/auth_service.dart';
import '../../../../core/services/signup_nudge_service.dart';
import '../../../../core/theme/colors.dart';
import '../../../../shared/theme/glass_tokens.dart';

/// First-win sign-up nudge (#307): a small card on the winner screen for
/// GUEST players only, leading with the instant gain (50 welcome gems).
///
/// Shape locked by the owner (Product Foundation doc §2.2):
/// - win-only trigger, at most once per day, repeating until registered
/// - two short buttons: "Register now" / "Later"
/// - "Later" closes quietly — no confirm-shaming second popup (declining
///   loses nothing, and saying otherwise would be dishonest)
///
/// The card gates itself: drop it into any winner UI and it renders only
/// when the local player is a guest who hasn't seen it today. It marks the
/// daily cap as consumed when it appears, not when it's dismissed.
class SignupNudgeCard extends ConsumerStatefulWidget {
  const SignupNudgeCard({super.key});

  @override
  ConsumerState<SignupNudgeCard> createState() => _SignupNudgeCardState();
}

class _SignupNudgeCardState extends ConsumerState<SignupNudgeCard> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _evaluate();
  }

  Future<void> _evaluate() async {
    // Fail closed: any trouble reading auth state (e.g. Supabase not up in
    // widget tests) means no nudge, never a crash on the winner screen.
    bool isGuest;
    try {
      isGuest = ref.read(authServiceProvider).isGuest;
    } catch (_) {
      return;
    }
    if (!isGuest) return;
    final nudge = ref.read(signupNudgeServiceProvider);
    if (!await nudge.shouldShowToday()) return;
    if (!mounted) return;
    setState(() => _visible = true);
    await nudge.markShownToday();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: const Color(0xFF9C27B0).withOpacity(0.10),
          border: Border.all(
            color: const Color(0xFF9C27B0).withOpacity(0.30),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.diamond,
                    size: 18, color: Color(0xFF9C27B0)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Sign up and get 50 free gems — and your '
                    'coins stay yours forever.',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textDark,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => setState(() => _visible = false),
                  child: Text(
                    'Later',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => context.push(AppRoutes.register),
                  style: FilledButton.styleFrom(
                    backgroundColor: GlassTokens.warning,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    'Register now',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
