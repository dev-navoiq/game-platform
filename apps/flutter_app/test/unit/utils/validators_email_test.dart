import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/core/utils/validators.dart';

void main() {
  group('Validators.email (#319)', () {
    test('accepts plus-aliases', () {
      expect(Validators.email('name+tag@gmail.com'), isNull);
      expect(Validators.email('ambartyagi+guest1@gmail.com'), isNull);
    });
    test('accepts dots and modern TLDs', () {
      expect(Validators.email('ambar.tyagi@gmail.com'), isNull);
      expect(Validators.email('a@b.games'), isNull);
      expect(Validators.email('tester01@gathr.test'), isNull);
    });
    test('still rejects junk', () {
      expect(Validators.email('not-an-email'), isNotNull);
      expect(Validators.email('a@b'), isNotNull);
      expect(Validators.email('a b@c.com'), isNotNull);
      expect(Validators.email(''), isNotNull);
    });
  });
}
