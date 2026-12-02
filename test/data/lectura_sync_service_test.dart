import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:eshokfix_mobile/data/auth_service.dart';
import 'package:eshokfix_mobile/data/lectura_sync_client.dart';
import 'package:eshokfix_mobile/data/lectura_sync_service.dart';
import 'package:eshokfix_mobile/data/local_store.dart';
import 'package:eshokfix_mobile/data/multibranch_license_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalStore store;
  late String databasePath;
  late HttpServer server;
  late StreamSubscription<HttpRequest> subscription;
  late List<Map<String, Object?>> pushedOperations;
  late bool returnConflict;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    databasePath = p.join(await getDatabasesPath(), 'eshokfix_mobile_v1.db');
    await deleteDatabase(databasePath);
    store = await LocalStore.open();
    store.setAuthenticatedUser(const AuthUser(
      id: 1,
      username: 'test-admin',
      displayName: 'Administrador de pruebas',
      role: 'ADMIN',
    ));
    pushedOperations = [];
    returnConflict = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      if (request.uri.path.endsWith('/operations')) {
        pushedOperations.add(
          body.map((key, value) => MapEntry(key.toString(), value)),
        );
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'sequence': 1,
          'duplicate': false,
          'conflict': returnConflict,
          'conflict_with_sequence': returnConflict ? 9 : null,
        }));
      } else {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'service': 'lectura-eshok',
          'changes': returnConflict
              ? <Object?>[]
              : [
                  {
                    'sequence': 2,
                    'branch_id': 'branch-remote',
                    'device_id': 'device-remote',
                    'operation_id': '00000000-0000-4000-8000-000000000002',
                    'entity_type': 'crm.client',
                    'entity_id': 'remote-client-uuid',
                    'action': 'upsert',
                    'base_sequence': 0,
                    'payload': {
                      'name': 'Cliente recibido',
                      'phone': '8991234567',
                      'whatsapp': '',
                      'email': '',
                      'address': '',
                      'notes': 'Desde otra sucursal',
                      'created_at': '2026-12-02T12:00:00.000Z',
                      'updated_at': '2026-12-02T12:00:00.000Z',
                    },
                    'conflict': false,
                    'conflict_with_sequence': null,
                    'created_at': '2026-12-02T12:00:00.000Z',
                  },
                ],
          'next_cursor': returnConflict ? 1 : 2,
          'server_cursor': returnConflict ? 1 : 2,
          'has_more': false,
        }));
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await subscription.cancel();
    await server.close(force: true);
    await store.close();
    await deleteDatabase(databasePath);
  });

  MultibranchLicenseState licenseState() => MultibranchLicenseState(
    serverUrl: 'http://127.0.0.1:8787',
    activationToken: 'test-activation-token',
    deviceFingerprint: List.filled(64, 'a').join(),
    publicKeyDerB64: 'test-public-key',
    keyId: 'test-key-id',
    lease: {
      'payload': {
        'organization_id': 'test-organization',
        'expires_at': DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String(),
      },
    },
    checkIntervalDays: 8,
    lastVerifiedAt: DateTime.now().toUtc(),
    signatureValid: true,
  );

  LecturaSyncService service() => LecturaSyncService(
    licenseLoader: () async => licenseState(),
    clientFactory: ({
      required String baseUrl,
      required String activationToken,
      required String installationId,
    }) => LecturaSyncClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      activationToken: activationToken,
      installationId: installationId,
    ),
  );

  test('pushes local clients with stable IDs and applies remote clients', () async {
    await store.saveClient(
      name: 'Cliente local',
      phone: '8990000001',
      notes: 'Creado sin conexión',
    );

    final result = await service().syncNow(store);

    expect(result.pushed, 1);
    expect(result.pulled, 1);
    expect(result.conflicts, 0);
    expect(result.unresolved, 0);
    expect(result.cursor, 2);
    expect(pushedOperations, hasLength(1));
    final operation = pushedOperations.single['operation'] as Map;
    expect(operation['entity_type'], 'crm.client');
    expect(operation['action'], 'upsert');
    expect(operation['base_sequence'], 0);
    expect(operation['operation_id'], isA<String>());
    expect(operation['entity_id'], isA<String>());

    final clients = await store.db.query('clients', orderBy: 'id ASC');
    expect(clients.where((row) => row['name'] == 'Cliente recibido'), hasLength(1));
    expect(clients.where((row) => row['name'] == 'Cliente local'), hasLength(1));

    final outbox = await store.db.query('sync_outbox');
    expect(outbox.single['sync_state'], 'SYNCED');
    final mappings = await store.db.query('lectura_entity_map');
    expect(mappings, hasLength(2));
  });

  test('keeps server conflicts in the inbox instead of overwriting local data', () async {
    returnConflict = true;
    await store.saveClient(name: 'Cliente con conflicto', phone: '8990000002');

    final result = await service().syncNow(store);

    expect(result.conflicts, 1);
    expect(result.unresolved, 1);
    final outbox = await store.db.query('sync_outbox');
    expect(outbox.single['sync_state'], 'CONFLICT');
    final inbox = await store.db.query('lectura_inbox');
    expect(inbox.single['reason'], 'SERVER_CONFLICT');
    expect(inbox.single['conflict'], 1);
  });

  test('does not mix cursors or entity maps between licensed organizations', () async {
    await store.saveClient(name: 'Cliente de empresa A');
    await service().syncNow(store);

    final otherLicense = MultibranchLicenseState(
      serverUrl: 'http://127.0.0.1:8787',
      activationToken: 'another-activation-token',
      deviceFingerprint: List.filled(64, 'b').join(),
      publicKeyDerB64: 'test-public-key',
      keyId: 'test-key-id',
      lease: {
        'payload': {
          'organization_id': 'another-organization',
          'expires_at': DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String(),
        },
      },
      checkIntervalDays: 8,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    final otherService = LecturaSyncService(
      licenseLoader: () async => otherLicense,
      clientFactory: ({
        required String baseUrl,
        required String activationToken,
        required String installationId,
      }) => LecturaSyncClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
        activationToken: activationToken,
        installationId: installationId,
      ),
    );
    await expectLater(
      otherService.syncNow(store),
      throwsA(isA<StateError>()),
    );
  });
}
