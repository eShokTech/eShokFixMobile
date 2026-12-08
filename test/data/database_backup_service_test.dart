import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eshokfix_mobile/data/database_backup_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.eshokfix.mobile/database_backup');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('exports an evidence image through Android document picker', () async {
    MethodCall? capturedCall;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      capturedCall = call;
      return 'content://com.android.providers.downloads.documents/document/1234';
    });

    final result = await DatabaseBackupService().exportEvidence(
      sourcePath: '/data/user/0/com.eshokfix.mobile/files/evidence/order_9.jpg',
      suggestedName: 'eShokFix_Orden_9_order_9.jpg',
      mimeType: 'image/jpeg',
    );

    expect(result, startsWith('content://'));
    expect(capturedCall?.method, 'exportEvidence');
    expect(capturedCall?.arguments, {
      'sourcePath': '/data/user/0/com.eshokfix.mobile/files/evidence/order_9.jpg',
      'fileName': 'eShokFix_Orden_9_order_9.jpg',
      'mimeType': 'image/jpeg',
    });
  });
}
