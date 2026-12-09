import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/core/services/signup_nudge_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SignupNudgeService once-per-day cap (#307)', () {
    test('shows when never shown before', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await SignupNudgeService().shouldShowToday(), isTrue);
    });

    test('does not show again the same day', () async {
      SharedPreferences.setMockInitialValues({});
      final service = SignupNudgeService();
      await service.markShownToday();
      expect(await service.shouldShowToday(), isFalse);
    });

    test('shows again on a later day', () async {
      SharedPreferences.setMockInitialValues(
          {'signup_nudge_last_shown': '2026-12-08'});
      expect(await SignupNudgeService().shouldShowToday(), isTrue);
    });
  });
}
