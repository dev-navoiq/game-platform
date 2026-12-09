import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

final signupNudgeServiceProvider = Provider<SignupNudgeService>((ref) {
  return SignupNudgeService();
});

/// Once-per-day cap for the first-win sign-up nudge (#307).
///
/// Guests are never asked to register by time or game count — the nudge is
/// the single proactive exception, shown on the winner screen after a win,
/// at most once per calendar day, until they register. The cap is stored
/// per device (a convenience cap, not a right), so a reinstall simply
/// resetting it is fine.
class SignupNudgeService {
  static const _lastShownKey = 'signup_nudge_last_shown';

  String _today() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  /// True when the nudge has not yet been shown today. Caller is
  /// responsible for the guest + won gating.
  Future<bool> shouldShowToday() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastShownKey) != _today();
  }

  Future<void> markShownToday() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastShownKey, _today());
  }
}
