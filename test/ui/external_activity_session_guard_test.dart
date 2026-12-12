import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:eshokfix_mobile/services/external_activity_session_guard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  test('run keeps the guard active until the external workflow returns', () async {
    final started = Completer<void>();
    final finish = Completer<void>();

    final operation = ExternalActivitySessionGuard.run(() async {
      started.complete();
      await finish.future;
    });

    await started.future;
    expect(ExternalActivitySessionGuard.isActive, isTrue);

    finish.complete();
    await operation;
    expect(ExternalActivitySessionGuard.isActive, isFalse);
  });
}
