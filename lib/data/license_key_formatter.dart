import 'package:flutter/services.dart';

/// Keeps customer license keys in the canonical ESHK-XXXX-XXXX-XXXX-XXXX
/// format while accepting pasted keys with or without the ESHK prefix.
class EshkLicenseKeyInputFormatter extends TextInputFormatter {
  const EshkLicenseKeyInputFormatter();

  static const String _alphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

  static final RegExp _completePattern = RegExp(
    '^ESHK-[$_alphabet]{4}-[$_alphabet]{4}-[$_alphabet]{4}-[$_alphabet]{4}\$',
  );

  static String format(String input) {
    final trimmed = input.trim().toUpperCase();
    final compact = trimmed.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final hasPrefix = trimmed.startsWith('ESHK-') ||
        (compact.startsWith('ESHK') && compact.length > 16);
    var payload = hasPrefix ? compact.substring(4) : compact;
    // A TextField initialized with "ESHK-" may prepend its fixed prefix
    // when a customer pastes a complete key that already contains "ESHK-".
    // Remove that duplicated prefix instead of treating it as key data.
    if (hasPrefix && payload.startsWith('ESHK')) {
      payload = payload.substring(4);
    }
    final limited = payload.length > 16 ? payload.substring(0, 16) : payload;
    if (limited.isEmpty) return 'ESHK-';

    final groups = <String>[];
    for (var index = 0; index < limited.length; index += 4) {
      final end = (index + 4 < limited.length) ? index + 4 : limited.length;
      groups.add(limited.substring(index, end));
    }
    return 'ESHK-${groups.join('-')}';
  }

  static bool isComplete(String value) => _completePattern.hasMatch(value);

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final formatted = format(newValue.text);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
      composing: TextRange.empty,
    );
  }
}
