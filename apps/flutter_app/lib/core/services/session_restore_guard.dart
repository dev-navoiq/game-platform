import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/env_config.dart';

/// Outcome of a session-restore attempt (#329).
enum SessionRestoreResult {
  /// A previous session was restored — the user is signed in again.
  restored,

  /// No stored session exists: this really is a fresh device/first run.
  noStoredSession,

  /// A stored session exists but the server definitively rejected it
  /// (revoked/expired beyond refresh). Logging in fresh is the only path.
  invalid,

  /// A stored session exists but the server couldn't be reached — the
  /// session may well still be good. DO NOT let the user overwrite it
  /// without warning; offer retry.
  unreachable,
}

/// #329 — the wallet-killer guard.
///
/// `Supabase.initialize` is capped at 3s in main.dart so an unreachable
/// backend can't pin the splash. The deadly side effect: on slow launches
/// (first start after an update, cold caches, weak network) the app booted
/// "logged out", showed the login screen, and the user's next tap — Play as
/// Guest — silently OVERWROTE the stored session. For anonymous accounts
/// there are no credentials, so the previous wallet was stranded forever.
/// The owner lost three guest wallets this way before we caught it.
///
/// The login screen calls [attemptRestore] before offering any buttons when
/// [hasStoredSession] is true, and only falls through to the normal form on
/// a definitive answer.
class SessionRestoreGuard {
  SessionRestoreGuard._();

  /// The exact key supabase_flutter 2.x persists the session under.
  static String get _persistKey =>
      'sb-${Uri.parse(EnvConfig.supabaseUrl).host.split('.').first}-auth-token';

  static Future<bool> hasStoredSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.containsKey(_persistKey);
    } catch (_) {
      return false;
    }
  }

  /// Try to bring the stored session back to life, with retries for
  /// transient network failure. Safe to call when already signed in.
  static Future<SessionRestoreResult> attemptRestore({
    int attempts = 3,
  }) async {
    try {
      final auth = Supabase.instance.client.auth;
      if (auth.currentSession != null) return SessionRestoreResult.restored;

      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_persistKey);
      if (stored == null || stored.isEmpty) {
        return SessionRestoreResult.noStoredSession;
      }

      for (var i = 0; i < attempts; i++) {
        try {
          await auth.recoverSession(stored);
          return SessionRestoreResult.restored;
        } on AuthException catch (e) {
          // The server answered and said no: revoked/invalid refresh token.
          // (Session-missing style errors mean the payload itself is bad.)
          debugPrint('[SessionRestoreGuard] definitive reject: ${e.message}');
          return SessionRestoreResult.invalid;
        } catch (e) {
          // Network-ish: back off and retry — the session is likely fine.
          debugPrint('[SessionRestoreGuard] transient failure: $e');
          if (i < attempts - 1) {
            await Future<void>.delayed(Duration(seconds: 2 * (i + 1)));
          }
        }
      }
      return SessionRestoreResult.unreachable;
    } catch (e) {
      // Supabase not initialized at all (tests) — treat as fresh.
      debugPrint('[SessionRestoreGuard] unavailable: $e');
      return SessionRestoreResult.noStoredSession;
    }
  }
}
