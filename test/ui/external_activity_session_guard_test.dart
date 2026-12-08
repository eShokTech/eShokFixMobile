import 'package:flutter_test/flutter_test.dart';
import 'package:eshokfix_mobile/ui/app.dart';

void main() {
  setUp(() {
    while (ExternalActivitySessionGuard.isActive) {
      ExternalActivitySessionGuard.leave();
    }
  });

  test('keeps the session while a native activity is open and supports nested flows', () {
    expect(ExternalActivitySessionGuard.isActive, isFalse);

    ExternalActivitySessionGuard.enter();
    expect(ExternalActivitySessionGuard.isActive, isTrue);

    ExternalActivitySessionGuard.enter();
    ExternalActivitySessionGuard.leave();
    expect(ExternalActivitySessionGuard.isActive, isTrue);

    ExternalActivitySessionGuard.leave();
    expect(ExternalActivitySessionGuard.isActive, isFalse);

    ExternalActivitySessionGuard.leave();
    expect(ExternalActivitySessionGuard.isActive, isFalse);
  });
}
