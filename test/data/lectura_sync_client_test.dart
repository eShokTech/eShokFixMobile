import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:eshokfix_mobile/data/lectura_sync_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late StreamSubscription<HttpRequest> subscription;
  late List<Map<String, Object?>> received;
  int responseStatus = HttpStatus.ok;
  Object? responseOverride;

  setUp(() async {
    received = [];
    responseStatus = HttpStatus.ok;
    responseOverride = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    subscription = server.listen((request) async {
      if (request.uri.path == '/api/v1/lectura/listen' &&
          WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        final credentials = jsonDecode(await socket.first as String) as Map;
        received.add(
          credentials.map((key, value) => MapEntry(key.toString(), value)),
        );
        socket.add(jsonEncode({'type': 'ready', 'service': 'lectura-eshok'}));
        socket.add(jsonEncode({'type': 'noise', 'sequence': 12}));
        await socket.close();
        return;
      }
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      received.add(body.map((key, value) => MapEntry(key.toString(), value)));
      request.response.headers.contentType = ContentType.json;
      if (responseOverride != null) {
        request.response.statusCode = responseStatus;
        request.response.write(jsonEncode(responseOverride));
        await request.response.close();
        return;
      }
      if (request.uri.path.endsWith('/operations')) {
        request.response.write(jsonEncode({'sequence': 12, 'duplicate': false}));
      } else {
        request.response.write(jsonEncode({
          'service': 'lectura-eshok',
          'changes': [
            {'sequence': 12, 'entity_type': 'catalog.product', 'entity_id': 'SKU-1'}
          ],
          'next_cursor': 12,
          'server_cursor': 12,
          'has_more': false,
        }));
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await subscription.cancel();
    await server.close(force: true);
  });

  test('pushes operations and pulls durable changes with device credentials', () async {
    final client = LecturaSyncClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      activationToken: 'device-token',
      installationId: 'installation-1',
    );
    final pushed = await client.pushOperation({
      'operation_id': '00000000-0000-4000-8000-000000000001',
      'entity_type': 'catalog.product',
      'entity_id': 'SKU-1',
      'action': 'upsert',
      'base_sequence': 0,
      'payload': {'name': 'Pantalla'},
    });
    expect(pushed['sequence'], 12);

    final pulled = await client.pullChanges(after: 4);
    expect(pulled['next_cursor'], 12);
    expect((pulled['changes'] as List).single['entity_id'], 'SKU-1');
    expect(received.first['activation_token'], 'device-token');
    expect(received.last['after'], 4);
    await client.close();
  });

  test('recognizes device revocation delivered as a message-only error', () async {
    responseStatus = HttpStatus.conflict;
    responseOverride = {
      'detail': 'APP MANAGER INFORMO QUE ESTE DISPOSITIVO FUE REVOCADO',
    };
    final client = LecturaSyncClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      activationToken: 'device-token',
      installationId: 'installation-1',
    );

    await expectLater(
      client.pullChanges(),
      throwsA(
        isA<LecturaSyncException>().having(
          (error) => error.isAuthorizationRevoked,
          'isAuthorizationRevoked',
          isTrue,
        ),
      ),
    );
    await client.close();
  });

  test('recognizes structured DEVICE_REVOKED and successful revocation payloads', () async {
    responseStatus = HttpStatus.conflict;
    responseOverride = {
      'detail': {'code': 'DEVICE_REVOKED'},
    };
    final client = LecturaSyncClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      activationToken: 'device-token',
      installationId: 'installation-1',
    );
    await expectLater(
      client.pullChanges(),
      throwsA(
        isA<LecturaSyncException>().having(
          (error) => error.isAuthorizationRevoked,
          'isAuthorizationRevoked',
          isTrue,
        ),
      ),
    );
    await client.close();

    responseStatus = HttpStatus.ok;
    responseOverride = {'device_revoked': true, 'status': 'revoked'};
    final secondClient = LecturaSyncClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      activationToken: 'device-token',
      installationId: 'installation-1',
    );
    await expectLater(
      secondClient.pullChanges(),
      throwsA(
        isA<LecturaSyncException>().having(
          (error) => error.isAuthorizationRevoked,
          'isAuthorizationRevoked',
          isTrue,
        ),
      ),
    );
    await secondClient.close();
  });

  test('does not mistake temporary network errors for revocation', () async {
    responseStatus = HttpStatus.serviceUnavailable;
    responseOverride = {
      'detail': {'code': 'TEMPORARY_UNAVAILABLE'},
    };
    final client = LecturaSyncClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      activationToken: 'device-token',
      installationId: 'installation-1',
    );
    await expectLater(
      client.pullChanges(),
      throwsA(
        isA<LecturaSyncException>().having(
          (error) => error.isAuthorizationRevoked,
          'isAuthorizationRevoked',
          isFalse,
        ),
      ),
    );
    await client.close();
  });

  test('listens for server noise without treating it as the data itself', () async {
    final client = LecturaSyncClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      activationToken: 'device-token',
      installationId: 'installation-1',
    );
    final messages = await client.listen().toList();
    expect(messages.map((message) => message['type']).toList(), ['ready', 'noise']);
    expect(messages.last['sequence'], 12);
    expect(received.single['installation_id'], 'installation-1');
    await client.close();
  });

  test('rejects a non-HTTPS remote endpoint', () {
    expect(
      () => LecturaSyncClient(
        baseUrl: 'http://example.com',
        activationToken: 'token',
        installationId: 'installation-1',
      ),
      throwsArgumentError,
    );
  });

  test('rejects HTTP user info and path-bearing server URLs', () {
    expect(
      () => LecturaSyncClient(
        baseUrl: 'http://user:password@127.0.0.1:8788',
        activationToken: 'token',
        installationId: 'installation-1',
      ),
      throwsArgumentError,
    );
    expect(
      () => LecturaSyncClient(
        baseUrl: 'http://127.0.0.1:8788/prefix',
        activationToken: 'token',
        installationId: 'installation-1',
      ),
      throwsArgumentError,
    );
  });
}
