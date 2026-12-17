import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/core/services/supabase_service.dart';

void main() {
  group('mergeHandsRespectingCounts', () {
    test('injects a private hand whose size matches handCounts', () {
      final merged = mergeHandsRespectingCounts(
        <String, dynamic>{}, // public hands redacted away
        {
          'p1': ['AS', 'KD', '7C'],
        },
        {'p1': 3, 'p2': 3},
      );
      expect(merged['p1'], ['AS', 'KD', '7C']);
    });

    test('#342: drops a stale (larger) private hand that disagrees with count',
        () {
      // Public state already advanced to 1 card for p1, but the cached
      // private hand is a move behind with 3. The stale hand must NOT be
      // injected — p1 is left count-only so no wrong card count flashes.
      final merged = mergeHandsRespectingCounts(
        <String, dynamic>{},
        {
          'p1': ['AS', 'KD', '7C'],
        },
        {'p1': 1},
      );
      expect(merged.containsKey('p1'), isFalse);
    });

    test('injects once the private hand catches up to the count', () {
      final merged = mergeHandsRespectingCounts(
        <String, dynamic>{},
        {
          'p1': ['7C'],
        },
        {'p1': 1},
      );
      expect(merged['p1'], ['7C']);
    });

    test('passes hands through when there are no handCounts (e.g. ludo/chess)',
        () {
      final merged = mergeHandsRespectingCounts(
        <String, dynamic>{},
        {
          'p1': ['AS', 'KD', '7C'],
        },
        null,
      );
      expect(merged['p1'], ['AS', 'KD', '7C']);
    });

    test('#339: rebuilds String keys from a Map<dynamic,dynamic> public map',
        () {
      final dynamicPublic = <dynamic, dynamic>{
        'dummy': ['AS'],
      };
      final merged = mergeHandsRespectingCounts(
        dynamicPublic,
        <String, dynamic>{},
        {'dummy': 1},
      );
      // The result must be a true Map<String,dynamic> so fromJson's cast holds.
      expect(merged, isA<Map<String, dynamic>>());
      expect(merged['dummy'], ['AS']);
    });
  });
}
