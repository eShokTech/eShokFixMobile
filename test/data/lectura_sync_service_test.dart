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
  late bool failPush;
  late Map<String, Object?>? remoteChange;
  late int remoteCursor;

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
    failPush = false;
    remoteChange = null;
    remoteCursor = 2;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      if (request.uri.path.endsWith('/operations')) {
        pushedOperations.add(
          body.map((key, value) => MapEntry(key.toString(), value)),
        );
        request.response.headers.contentType = ContentType.json;
        if (failPush) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
          request.response.write(jsonEncode({
            'detail': {'code': 'TEMPORARY_UNAVAILABLE'},
          }));
          await request.response.close();
          return;
        }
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
              : remoteChange != null
                  ? [remoteChange]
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
          'next_cursor': returnConflict ? 1 : remoteCursor,
          'server_cursor': returnConflict ? 1 : remoteCursor,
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
  Future<LecturaSyncResult> sync(LecturaSyncService target) {
    // Flutter's widget-test binding replaces HttpClient with a 400-only
    // implementation. Override it inside this test zone so the local
    // loopback server exercises the real JSON/HTTP protocol.
    return HttpOverrides.runZoned(
      () => target.syncNow(store),
      createHttpClient: (_) => HttpClient(),
    );
  }

  test('pushes local clients with stable IDs and applies remote clients', () async {
    await store.saveClient(
      name: 'Cliente local',
      phone: '8990000001',
      notes: 'Creado sin conexión',
    );

    final result = await sync(service());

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

    final result = await sync(service());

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
    await sync(service());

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
      sync(otherService),
      throwsA(isA<StateError>()),
    );
  });
  test('pushes inventory snapshots with catalog product identity', () async {
    final itemId = await store.saveInventoryItem(
      name: 'Pantalla de prueba',
      sku: 'SKU-LECTURA-TEST',
      stock: 4,
      minStock: 1,
      cost: 600,
      price: 950,
      location: 'A-01',
    );

    final result = await sync(service());

    expect(result.pushed, 1);
    final operation = pushedOperations.single['operation'] as Map;
    expect(operation['entity_type'], 'catalog.product');
    expect(operation['action'], 'upsert');
    final payload = operation['payload'] as Map;
    expect(payload['sku'], 'SKU-LECTURA-TEST');
    expect(payload['stock'], 4);
    expect(payload['price'], 950);
    final mapping = await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: ['inventory_item', itemId],
    );
    expect(mapping, hasLength(1));
  });

  test('pushes supplier records with independent remote identity', () async {
    final supplierId = await store.saveSupplier(
      name: 'Proveedor de prueba',
      phone: '8991234567',
      taxId: 'TEST010101AA1',
    );

    final result = await sync(service());

    expect(result.pushed, 1);
    final operation = pushedOperations.single['operation'] as Map;
    expect(operation['entity_type'], 'crm.supplier');
    final payload = operation['payload'] as Map;
    expect(payload['name'], 'Proveedor de prueba');
    expect(payload['tax_id'], 'TEST010101AA1');
    final mapping = await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: ['supplier', supplierId],
    );
    expect(mapping, hasLength(1));
  });

  test('preserves a pending local edit when a remote update targets the same row', () async {
    final localId = await store.saveClient(
      name: 'Cliente compartido',
      phone: '8990000010',
    );
    await sync(service());

    final mappings = await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: ['client', localId],
      limit: 1,
    );
    expect(mappings, hasLength(1));
    final remoteId = mappings.single['remote_id'] as String;

    await store.saveClient(
      id: localId,
      name: 'Edición local pendiente',
      phone: '8990000011',
    );
    failPush = true;
    remoteCursor = 3;
    remoteChange = {
      'sequence': 3,
      'branch_id': 'branch-remote',
      'device_id': 'device-remote',
      'operation_id': '00000000-0000-4000-8000-000000000003',
      'entity_type': 'crm.client',
      'entity_id': remoteId,
      'action': 'upsert',
      'base_sequence': 1,
      'payload': {
        'name': 'Edición remota',
        'phone': '8990000012',
        'whatsapp': '',
        'email': '',
        'address': '',
        'notes': 'No debe sobrescribir el cambio local pendiente',
        'created_at': '2026-12-02T12:00:00.000Z',
        'updated_at': '2026-12-02T12:05:00.000Z',
      },
      'conflict': false,
      'conflict_with_sequence': null,
      'created_at': '2026-12-02T12:05:00.000Z',
    };

    final result = await sync(service());

    expect(result.failed, 1);
    expect(result.pulled, 1);
    expect(result.unresolved, 1);
    expect(result.cursor, 3);

    final localRows = await store.db.query(
      'clients',
      where: 'id=?',
      whereArgs: [localId],
    );
    expect(localRows.single['name'], 'Edición local pendiente');
    final inbox = await store.db.query(
      'lectura_inbox',
      where: 'sequence=?',
      whereArgs: [3],
    );
    expect(inbox.single['reason'], 'Bad state: LOCAL_PENDING_CHANGE');
    final outbox = await store.db.query(
      'sync_outbox',
      where: 'entity=? AND entity_id=?',
      whereArgs: ['client', localId],
      orderBy: 'id DESC',
      limit: 1,
    );
    expect(outbox.single['sync_state'], 'LOCAL_ONLY');
  });

  test('does not create a remote tombstone for a record created and deleted offline', () async {
    final clientId = await store.saveClient(
      name: 'Cliente eliminado antes de sincronizar',
      phone: '8990000090',
    );
    await store.deleteClient(clientId);

    final result = await sync(service());

    expect(result.failed, 0);
    expect(pushedOperations, isEmpty);
    final outbox = await store.db.query(
      'sync_outbox',
      where: 'entity=? AND entity_id=?',
      whereArgs: ['client', clientId],
      orderBy: 'id ASC',
    );
    expect(outbox.map((row) => row['sync_state']).toList(), [
      'OBSOLETE',
      'SYNCED',
    ]);
    final mappings = await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: ['client', clientId],
    );
    expect(mappings, isEmpty);
  });

  test('deletes unreferenced remote clients together with orphaned devices', () async {
    final clientId = await store.saveClient(
      name: 'Cliente remoto por eliminar',
      phone: '8990000091',
    );
    await sync(service());

    final mappings = await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: ['client', clientId],
      limit: 1,
    );
    expect(mappings, hasLength(1));
    final remoteId = mappings.single['remote_id'] as String;
    await store.db.insert('devices', {
      'client_id': clientId,
      'brand': 'Samsung',
      'model': 'Galaxy de prueba',
      'color': '',
      'imei': '',
      'serial': '',
      'accessories': '',
      'condition_note': '',
      'notes': '',
      'created_at': DateTime.now().toIso8601String(),
    });

    remoteCursor = 3;
    remoteChange = {
      'sequence': 3,
      'branch_id': 'branch-remote',
      'device_id': 'device-remote',
      'operation_id': '00000000-0000-4000-8000-000000000003',
      'entity_type': 'crm.client',
      'entity_id': remoteId,
      'action': 'delete',
      'base_sequence': 1,
      'payload': null,
      'conflict': false,
      'conflict_with_sequence': null,
      'created_at': '2026-12-02T12:10:00.000Z',
    };

    final result = await sync(service());

    expect(result.failed, 0);
    expect(result.unresolved, 0);
    expect(
      await store.db.query('clients', where: 'id=?', whereArgs: [clientId]),
      isEmpty,
    );
    expect(
      await store.db.query('devices', where: 'client_id=?', whereArgs: [clientId]),
      isEmpty,
    );
    expect(
      await store.db.query(
        'lectura_entity_map',
        where: 'entity=? AND local_id=?',
        whereArgs: ['client', clientId],
      ),
      isEmpty,
    );
  });

}
