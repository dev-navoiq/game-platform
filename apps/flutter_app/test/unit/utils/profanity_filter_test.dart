import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/core/utils/profanity_filter.dart';

void main() {
  group('ProfanityFilter.mask (#271)', () {
    test('masks a listed English word, preserving length', () {
      expect(ProfanityFilter.mask('you are a bitch mate'),
          'you are a ***** mate');
    });

    test('is case-insensitive', () {
      expect(ProfanityFilter.mask('FUCK this'), '**** this');
    });

    test('masks romanized Hindi', () {
      expect(ProfanityFilter.mask('abe chutiya khelo'), 'abe ******* khelo');
    });

    test('masks devanagari Hindi', () {
      expect(ProfanityFilter.mask('तू चूतिया है'), 'तू ****** है');
    });

    test('does not touch clean text', () {
      const clean = 'nice bid! hearts are trump';
      expect(ProfanityFilter.mask(clean), clean);
    });

    test('no Scunthorpe false positives inside words', () {
      // "class", "assistant", "Scunthorpe" contain substrings of listed
      // words but must pass through untouched (word-boundary match).
      const text = 'the class assistant from Scunthorpe';
      expect(ProfanityFilter.mask(text), text);
    });

    test('masks multiple occurrences', () {
      expect(ProfanityFilter.mask('shit shit'), '**** ****');
    });
  });
}
