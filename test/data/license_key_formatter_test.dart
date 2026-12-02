import 'package:flutter_test/flutter_test.dart';
import 'package:eshokfix_mobile/data/license_key_formatter.dart';

void main() {
  group('EshkLicenseKeyInputFormatter', () {
    const rawKey = 'SD8B-DMGH-EMHS-274C';
    const canonicalKey = 'ESHK-SD8B-DMGH-EMHS-274C';

    test('adds ESHK prefix and separators to pasted legacy key', () {
      expect(EshkLicenseKeyInputFormatter.format(rawKey), canonicalKey);
      expect(EshkLicenseKeyInputFormatter.isComplete(canonicalKey), isTrue);
    });

    test('recognizes an already prefixed pasted key', () {
      expect(EshkLicenseKeyInputFormatter.format(canonicalKey), canonicalKey);
    });

    test('normalizes lower-case compact keys', () {
      expect(
        EshkLicenseKeyInputFormatter.format('sd8bdmghemhs274c'),
        canonicalKey,
      );
    });

    test('keeps the prefix while the user is typing', () {
      expect(EshkLicenseKeyInputFormatter.format('ESHK-AB'), 'ESHK-AB');
      expect(EshkLicenseKeyInputFormatter.isComplete('ESHK-AB'), isFalse);
    });

    test('trims extra pasted characters to the fixed key length', () {
      expect(
        EshkLicenseKeyInputFormatter.format('$rawKey EXTRA'),
        canonicalKey,
      );
    });
  });
}


    test('validates complete canonical key and rejects partial keys', () {
      expect(
        EshkLicenseKeyInputFormatter.isComplete('ESHK-SD8B-DMGH-EMHS-274C'),
        isTrue,
      );
      expect(
        EshkLicenseKeyInputFormatter.isComplete('ESHK-SD8B-DMGH'),
        isFalse,
      );
    });
