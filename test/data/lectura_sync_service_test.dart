import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:eshokfix_mobile/data/auth_service.dart';
import 'package:eshokfix_mobile/data/lectura_sync_client.dart';
import 'package:eshokfix_mobile/data/lectura_sync_service.dart';
import 'package:eshokfix_mobile/data/local_store.dart';
import 'package:eshokfix_mobile/data/multibranch_license_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late LocalStore store;
  late String databasePath;
  const databaseName = 'eshokfix_mobile_lectura_sync_test.db';
  late HttpServer server;
  late StreamSubscription<HttpRequest> subscription;
  late List<Map<String, Object?>> pushedOperations;
  late bool returnConflict;
  late bool failPush;
  late Map<String, Object?>? remoteChange;
  late List<Map<String, Object?>>? remoteChanges;
  late int remoteCursor;
  late Map<String, List<int>> uploadedAttachments;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    databasePath = p.join(await getDatabasesPath(), databaseName);
    await deleteDatabase(databasePath);
    store = await LocalStore.open(databaseName: databaseName);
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
    remoteChanges = null;
    remoteCursor = 2;
    uploadedAttachments = {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    subscription = server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((_) {}, onDone: () {});
        return;
      }
      if (request.uri.path.startsWith('/api/v1/lectura/attachments/')) {
        final operationId = request.uri.path.split('/').last;
        if (request.method == 'PUT') {
          final bytes = await request.fold<List<int>>(
            <int>[],
            (previous, chunk) => previous..addAll(chunk),
          );
          uploadedAttachments[operationId] = bytes;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'stored': true, 'duplicate': false}));
        } else if (request.method == 'GET') {
          final bytes = uploadedAttachments[operationId];
          if (bytes == null) {
            request.response.statusCode = HttpStatus.notFound;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({
              'detail': {'code': 'ATTACHMENT_NOT_READY'},
            }));
          } else {
            request.response.headers
              ..set('x-content-sha256', sha256.convert(bytes).toString())
              ..set('x-file-size', bytes.length.toString());
            request.response.headers.contentType = ContentType.binary;
            request.response.add(bytes);
          }
        } else {
          request.response.statusCode = HttpStatus.methodNotAllowed;
        }
        await request.response.close();
        return;
      }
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
              : remoteChanges ??
                  (remoteChange != null
                      ? [remoteChange!]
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
                    ]),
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
    installationId: '00000000-0000-4000-8000-000000000001',
    publicKeyDerB64: 'test-public-key',
    keyId: 'test-key-id',
    lease: {
      'payload': {
        'organization_id': 'test-organization',
        'device_role': 'primary',
        'expires_at': DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String(),
      },
    },
    checkIntervalDays: 8,
    lastVerifiedAt: DateTime.now().toUtc(),
    signatureValid: true,
  );

  LecturaSyncService service({
    Duration livePollInterval = const Duration(seconds: 8),
    Duration reconciliationInterval = const Duration(minutes: 1),
  }) => LecturaSyncService(
    licenseLoader: () async => licenseState(),
    livePollInterval: livePollInterval,
    reconciliationInterval: reconciliationInterval,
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

  test('pushes a newly queued local change immediately without waiting for fallback polling', () async {
    final liveService = service(
      livePollInterval: const Duration(minutes: 1),
      reconciliationInterval: const Duration(minutes: 2),
    );

    liveService.startLiveSync(store);
    await store.saveClient(
      name: 'Cliente creado después del inicio',
      phone: '8995550199',
    );

    // Event-driven sync is asynchronous and debounced. Wait for the durable
    // server receipt and local acknowledgement with a bounded timeout,
    // while keeping a finite timeout so a real regression still fails.
    var clientOperations = <Map>[];
    var syncedClients = <Map<String, Object?>>[];
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    try {
      while (DateTime.now().isBefore(deadline)) {
        clientOperations = pushedOperations
            .map((row) => row['operation'] as Map)
            .where((operation) => operation['entity_type'] == 'crm.client')
            .toList();
        syncedClients = await store.db.query(
          'sync_outbox',
          where: "entity='client' AND sync_state='SYNCED'",
        );
        if (clientOperations.isNotEmpty && syncedClients.isNotEmpty) break;
        await Future.delayed(const Duration(milliseconds: 25));
      }
    } finally {
      await liveService.stopLiveSync();
    }

    expect(clientOperations, isNotEmpty);
    expect(syncedClients, isNotEmpty);
  });

  test('periodic server-status reconciliation pulls changes missed by live notifications', () async {
    final liveService = service(
      livePollInterval: const Duration(minutes: 1),
      reconciliationInterval: const Duration(milliseconds: 25),
    );

    liveService.startLiveSync(store);
    var remoteClients = <Map<String, Object?>>[];
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    try {
      while (DateTime.now().isBefore(deadline)) {
        remoteClients = await store.db.query(
          'clients',
          where: 'phone=?',
          whereArgs: ['8991234567'],
        );
        if (remoteClients.isNotEmpty) break;
        await Future.delayed(const Duration(milliseconds: 25));
      }
    } finally {
      await liveService.stopLiveSync();
    }

    expect(remoteClients, hasLength(1));
    expect(remoteClients.single['name'], 'Cliente recibido');
  });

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

  test('primary organization rebind preserves workshop records and rebuilds Lectura metadata', () async {
    final clientId = await store.saveClient(
      name: 'Cliente conservado después de re-vincular',
      phone: '8995550101',
    );
    final outboxRows = await store.db.query(
      'sync_outbox',
      where: "entity='client' AND entity_id=?",
      whereArgs: [clientId],
    );
    final outboxId = (outboxRows.single['id'] as num).toInt();
    await store.db.update(
      'sync_outbox',
      {'sync_state': 'SYNCED'},
      where: 'id=?',
      whereArgs: [outboxId],
    );
    await store.db.insert('lectura_sync_state', {
      'key': 'organization_scope',
      'value': 'old-test-organization',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await store.db.insert('lectura_sync_state', {
      'key': 'server_cursor',
      'value': '19',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await store.db.insert('lectura_sync_state', {
      'key': 'initial_snapshot_v2',
      'value': 'old-test-organization',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await store.db.insert('lectura_entity_map', {
      'entity': 'client',
      'local_id': clientId,
      'remote_id': 'old-tenant-client-id',
      'last_sequence': 19,
    });
    await store.db.insert('lectura_outbox_state', {
      'outbox_id': outboxId,
      'operation_id': '00000000-0000-4000-8000-000000000019',
      'base_sequence': 19,
      'attempt_count': 1,
      'last_error': 'old tenant',
    });
    await store.db.insert('lectura_inbox', {
      'sequence': 19,
      'entity_type': 'crm.client',
      'entity_id': 'old-tenant-client-id',
      'operation_id': '00000000-0000-4000-8000-000000000019',
      'action': 'upsert',
      'payload_json': '{}',
      'conflict': 1,
      'reason': 'OLD_TENANT',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });

    final migrationReport =
        await service().rebindPrimaryOrganizationScope(store);

    expect(
      (migrationReport['local_state'] as Map)['organization_scope'],
      'test-organization',
    );
    expect((migrationReport['local_state'] as Map)['server_cursor'], 0);
    expect((migrationReport['scope_status'] as Map)['matches'], isTrue);
    expect(
      (migrationReport['last_event'] as Map)['stage'],
      'primary_organization_rebind',
    );

    final preservedClient = await store.db.query(
      'clients',
      where: 'id=?',
      whereArgs: [clientId],
    );
    expect(preservedClient.single['name'], 'Cliente conservado después de re-vincular');

    expect(await store.db.query('lectura_entity_map'), isEmpty);
    expect(await store.db.query('lectura_outbox_state'), isEmpty);
    expect(await store.db.query('lectura_inbox'), isEmpty);
    final oldOutbox = await store.db.query(
      'sync_outbox',
      where: 'id=?',
      whereArgs: [outboxId],
    );
    expect(oldOutbox, isEmpty);
    final rebuiltOutbox = await store.db.query(
      'sync_outbox',
      where: "entity='client' AND entity_id=?",
      whereArgs: [clientId],
    );
    expect(rebuiltOutbox, hasLength(1));
    expect(rebuiltOutbox.single['sync_state'], 'LOCAL_ONLY');
    final snapshot = await store.db.query(
      'lectura_sync_state',
      where: 'key=?',
      whereArgs: ['initial_snapshot_v2'],
    );
    expect(snapshot.single['value'], 'test-organization');
  });

  test('secondary device cannot rebind an organization scope', () async {
    await store.saveClient(name: 'Dato secundario', phone: '8995550102');
    await store.db.insert('lectura_sync_state', {
      'key': 'organization_scope',
      'value': 'old-secondary-organization',
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    final secondaryLicense = MultibranchLicenseState(
      serverUrl: 'http://127.0.0.1:8787',
      activationToken: 'secondary-activation-token',
      deviceFingerprint: List.filled(64, 'b').join(),
      installationId: '00000000-0000-4000-8000-000000000002',
      publicKeyDerB64: 'test-public-key',
      keyId: 'test-key-id',
      lease: {
        'payload': {
          'organization_id': 'test-organization',
          'device_role': 'member',
          'expires_at': DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String(),
        },
      },
      checkIntervalDays: 8,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    final secondaryService = LecturaSyncService(
      licenseLoader: () async => secondaryLicense,
    );

    await expectLater(
      secondaryService.rebindPrimaryOrganizationScope(store),
      throwsA(isA<StateError>()),
    );
    final scope = await store.db.query(
      'lectura_sync_state',
      columns: ['value'],
      where: 'key=?',
      whereArgs: ['organization_scope'],
    );
    expect(scope.single['value'], 'old-secondary-organization');
    expect(
      (await store.db.query(
        'clients',
        where: "name='Dato secundario'",
      )),
      hasLength(1),
    );
  });

  test('does not mix cursors or entity maps between licensed organizations', () async {
    await store.saveClient(name: 'Cliente de empresa A');
    await service().syncNow(store);

    final otherLicense = MultibranchLicenseState(
      serverUrl: 'http://127.0.0.1:8787',
      activationToken: 'another-activation-token',
      deviceFingerprint: List.filled(64, 'b').join(),
      installationId: '00000000-0000-4000-8000-000000000002',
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

    final result = await service().syncNow(store);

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

    final result = await service().syncNow(store);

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

  test('queues legacy primary clients into the first enterprise snapshot', () async {
    await store.removeDemoDataForEnterprise();
    final clientId = await store.saveClient(
      name: 'Cliente histórico',
      phone: '8991112233',
    );
    // Simulate a record created before Lectura outbox events were introduced.
    await store.db.delete(
      'sync_outbox',
      where: 'entity=? AND entity_id=?',
      whereArgs: ['client', clientId],
    );

    final result = await service().syncNow(store);

    expect(result.pushed, 1);
    final operation = pushedOperations.single['operation'] as Map;
    expect(operation['entity_type'], 'crm.client');
    expect((operation['payload'] as Map)['name'], 'Cliente histórico');
    final mapping = await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: ['client', clientId],
    );
    expect(mapping, hasLength(1));
  });

  test('publishes complete service order snapshots with client and device details', () async {
    await store.removeDemoDataForEnterprise();
    final clientId = await store.saveClient(
      name: 'Cliente de orden',
      phone: '8992223344',
    );
    final orderId = await store.createOrder(
      clientId: clientId,
      brand: 'Samsung',
      model: 'Galaxy A26 5G',
      failure: 'No carga',
      condition: 'Pantalla sin daños',
      accessories: 'Equipo solamente',
      technician: 'Técnico principal',
      labor: 350,
      deposit: 100,
    );

    final result = await service().syncNow(store);

    expect(result.pushed, 2);
    final serviceOperations = pushedOperations
        .map((row) => row['operation'] as Map)
        .where((operation) => operation['entity_type'] == 'service.order')
        .toList();
    expect(serviceOperations, hasLength(1));
    final payload = serviceOperations.single['payload'] as Map;
    expect(payload['status'], 'DIAGNOSTICO');
    expect(payload['workflow_status'], 'DIAGNOSTICO');
    expect(payload['client_remote_id'], isA<String>());
    expect((payload['client'] as Map)['name'], 'Cliente de orden');
    expect((payload['device'] as Map)['brand'], 'Samsung');
    expect((payload['device'] as Map)['model'], 'Galaxy A26 5G');
    expect(payload['events'], isA<List>());
    expect(payload['payments'], isA<List>());
    expect((payload['payments'] as List), hasLength(1));
    final mapping = await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: ['service_order', orderId],
    );
    expect(mapping, hasLength(1));
  });

  test('applies remote service orders with device, events and payments', () async {
    await store.removeDemoDataForEnterprise();
    remoteChange = {
      'sequence': 2,
      'branch_id': 'branch-primary',
      'device_id': 'device-primary',
      'operation_id': '00000000-0000-4000-8000-000000000099',
      'entity_type': 'service.order',
      'entity_id': 'remote-order-uuid',
      'action': 'upsert',
      'base_sequence': 0,
      'payload': {
        'folio': 'EF-2612-0099',
        'status': 'DIAGNOSTICO',
        'failure_description': 'No carga',
        'diagnosis': 'Centro de carga',
        'technician': 'Técnico principal',
        'received_at': '2026-12-05T12:00:00.000Z',
        'estimated_delivery_at': null,
        'delivered_at': null,
        'labor': 350,
        'parts_total': 0,
        'discount': 0,
        'total': 350,
        'paid': 100,
        'deposit': 100,
        'refunded_total': 0,
        'warranty_days': 30,
        'notes': '',
        'authorization_status': 'APPROVED',
        'authorized_at': '2026-12-05T12:05:00.000Z',
        'authorized_by': 'Titular',
        'authorization_method': 'WHATSAPP',
        'authorization_note': '',
        'client_remote_id': 'remote-client-order-uuid',
        'client': {
          'name': 'Cliente desde principal',
          'phone': '8993334455',
          'whatsapp': '',
          'email': '',
          'address': '',
          'notes': '',
          'created_at': '2026-12-05T11:55:00.000Z',
          'updated_at': '2026-12-05T11:55:00.000Z',
        },
        'device': {
          'brand': 'Motorola',
          'model': 'Edge 50',
          'color': 'Azul',
          'imei': '123456789012345',
          'serial': 'SERIAL-001',
          'accessories': 'Caja',
          'condition_note': 'Pantalla intacta',
          'notes': '',
          'created_at': '2026-12-05T12:00:00.000Z',
        },
        'events': [
          {
            'from_status': 'RECIBIDO',
            'to_status': 'DIAGNOSTICO',
            'description': 'Diagnóstico iniciado',
            'created_at': '2026-12-05T12:05:00.000Z',
            'actor': 'Técnico',
          },
        ],
        'payments': [
          {
            'amount': 100,
            'method': 'EFECTIVO',
            'reference': '',
            'notes': 'Anticipo',
            'created_at': '2026-12-05T12:01:00.000Z',
          },
        ],
        'refunds': [],
        'parts': [],
        'warranty': null,
      },
      'conflict': false,
      'conflict_with_sequence': null,
      'created_at': '2026-12-05T12:05:00.000Z',
    };

    final result = await service().syncNow(store);

    expect(result.pulled, 1);
    expect(result.unresolved, 0);
    final orders = await store.orders();
    final order = orders.singleWhere((row) => row['folio'] == 'EF-2612-0099');
    expect(order['status'], 'DIAGNOSTICO');
    expect(order['client_name'], 'Cliente desde principal');
    expect(order['brand'], 'Motorola');
    expect(order['model'], 'Edge 50');
    final clientId = order['client_id'] as int;
    final orderId = order['id'] as int;
    expect(await store.clientDevices(clientId), hasLength(1));
    expect(await store.orderEvents(orderId), hasLength(1));
    expect(await store.orderPayments(orderId), hasLength(1));
  });

  test('preserves a pending local edit when a remote update targets the same row', () async {
    final localId = await store.saveClient(
      name: 'Cliente compartido',
      phone: '8990000010',
    );
    await service().syncNow(store);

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

    final result = await service().syncNow(store);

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

    final result = await service().syncNow(store);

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
    await service().syncNow(store);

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

    final result = await service().syncNow(store);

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


  test('publishes a sale and its stock movement as separate idempotent operations', () async {
    final itemId = await store.saveInventoryItem(
      name: 'Pantalla compartida',
      sku: 'SKU-SHARED-SALE',
      stock: 5,
      cost: 40,
      price: 100,
    );
    await store.createSaleCart(
      items: [
        {
          'item_id': itemId,
          'description': 'Pantalla compartida',
          'quantity': 2.0,
          'unit_price': 100.0,
        },
      ],
      paymentMethod: 'EFECTIVO',
    );

    final result = await service().syncNow(store);

    expect(result.failed, 0);
    expect(result.unresolved, 0);
    final operations = pushedOperations
        .map((row) => row['operation'] as Map)
        .toList();
    expect(
      operations.map((operation) => operation['entity_type']),
      containsAll(['catalog.product', 'catalog.stock', 'sales.ticket']),
    );
    final movement = operations.singleWhere(
      (operation) => operation['entity_type'] == 'catalog.stock',
    );
    expect((movement['payload'] as Map)['movement_type'], 'OUT');
    expect((movement['payload'] as Map)['quantity'], 2.0);
    final sale = operations.singleWhere(
      (operation) => operation['entity_type'] == 'sales.ticket',
    );
    expect((sale['payload'] as Map)['items'], hasLength(1));
    expect((sale['payload'] as Map)['payments'], hasLength(1));
  });

  test('applies remote inventory movements as stock deltas exactly once', () async {
    final itemId = await store.saveInventoryItem(
      name: 'Batería compartida',
      sku: 'SKU-REMOTE-MOVEMENT',
      stock: 5,
      cost: 50,
      price: 120,
    );
    await store.db.insert('lectura_entity_map', {
      'entity': 'inventory_item',
      'local_id': itemId,
      'remote_id': 'remote-product-for-movement',
      'last_sequence': 1,
    });
    remoteCursor = 2;
    remoteChange = {
      'sequence': 2,
      'branch_id': 'branch-remote',
      'device_id': 'device-remote',
      'operation_id': '00000000-0000-4000-8000-000000000211',
      'entity_type': 'catalog.stock',
      'entity_id': 'remote-product-for-movement',
      'action': 'upsert',
      'base_sequence': 1,
      'payload': {
        'sku': 'SKU-REMOTE-MOVEMENT',
        'item_name': 'Batería compartida',
        'movement_type': 'OUT',
        'quantity': 2.0,
        'reason': 'Venta en sucursal 2',
        'created_at': '2026-12-05T15:00:00.000Z',
      },
      'conflict': false,
      'conflict_with_sequence': null,
      'created_at': '2026-12-05T15:00:00.000Z',
    };

    final result = await service().syncNow(store);

    expect(result.failed, 0);
    expect(result.unresolved, 0);
    expect((await store.db.query(
      'inventory_items',
      columns: ['stock'],
      where: 'id=?',
      whereArgs: [itemId],
    )).single['stock'], 3.0);
    expect(await store.db.query(
      'inventory_movements',
      where: 'reason=?',
      whereArgs: ['Venta en sucursal 2'],
    ), hasLength(1));
    expect(await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND remote_id=?',
      whereArgs: ['inventory_item', 'remote-product-for-movement'],
    ), hasLength(1));
  });

  test('receives a remote sale with optional customer and linked payments', () async {
    await store.saveInventoryItem(
      name: 'Cargador USB-C',
      sku: 'SKU-REMOTE-SALE',
      stock: 8,
      cost: 40,
      price: 150,
    );
    remoteCursor = 2;
    remoteChange = {
      'sequence': 2,
      'branch_id': 'branch-remote',
      'device_id': 'device-remote',
      'operation_id': '00000000-0000-4000-8000-000000000212',
      'entity_type': 'sales.ticket',
      'entity_id': 'remote-sale-001',
      'action': 'upsert',
      'base_sequence': 1,
      'payload': {
        'folio': 'PV-REMOTE-001',
        'client_remote_id': null,
        'client': null,
        'subtotal': 300.0,
        'discount': 0.0,
        'total': 300.0,
        'payment_method': 'EFECTIVO',
        'amount_paid': 300.0,
        'status': 'COMPLETED',
        'refunded_total': 0.0,
        'notes': 'Venta realizada en sucursal 2',
        'created_at': '2026-12-05T15:10:00.000Z',
        'items': [
          {
            'sku': 'SKU-REMOTE-SALE',
            'item_name': 'Cargador USB-C',
            'description': 'Cargador USB-C',
            'quantity': 2.0,
            'unit_price': 150.0,
            'line_total': 300.0,
            'returned_quantity': 0.0,
          },
        ],
        'payments': [
          {
            'method': 'EFECTIVO',
            'amount': 300.0,
            'reference': '',
            'created_at': '2026-12-05T15:10:00.000Z',
          },
        ],
        'returns': [],
        'cash_movements': [],
      },
      'conflict': false,
      'conflict_with_sequence': null,
      'created_at': '2026-12-05T15:10:00.000Z',
    };

    final result = await service().syncNow(store);

    expect(result.failed, 0);
    expect(result.unresolved, 0);
    final sale = (await store.db.query(
      'sales',
      where: 'folio=?',
      whereArgs: ['PV-REMOTE-001'],
    )).single;
    final saleId = sale['id'] as int;
    expect(sale['total'], 300.0);
    expect(await store.db.query(
      'sale_items',
      where: 'sale_id=?',
      whereArgs: [saleId],
    ), hasLength(1));
    expect(await store.db.query(
      'sale_payments',
      where: 'sale_id=?',
      whereArgs: [saleId],
    ), hasLength(1));
    expect(await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND remote_id=?',
      whereArgs: ['sale', 'remote-sale-001'],
    ), hasLength(1));
  });

  test('receives remote purchases with supplier, lines and payment history', () async {
    await store.saveInventoryItem(
      name: 'Centro de carga',
      sku: 'SKU-REMOTE-PURCHASE',
      stock: 4,
      cost: 35,
      price: 90,
    );
    remoteCursor = 2;
    remoteChange = {
      'sequence': 2,
      'branch_id': 'branch-remote',
      'device_id': 'device-remote',
      'operation_id': '00000000-0000-4000-8000-000000000213',
      'entity_type': 'purchases.order',
      'entity_id': 'remote-purchase-001',
      'action': 'upsert',
      'base_sequence': 1,
      'payload': {
        'folio': 'CP-REMOTE-001',
        'supplier_remote_id': '',
        'supplier': {
          'name': 'Proveedor remoto',
          'phone': '8995556677',
          'whatsapp': '',
          'email': '',
          'tax_id': 'TEST010101AA1',
          'address': '',
          'notes': '',
          'created_at': '2026-12-05T14:00:00.000Z',
          'updated_at': '2026-12-05T14:00:00.000Z',
        },
        'subtotal': 70.0,
        'discount': 0.0,
        'total': 70.0,
        'paid': 35.0,
        'payment_status': 'PARCIAL',
        'status': 'RECEIVED',
        'payment_method': 'EFECTIVO',
        'notes': 'Compra remota',
        'received_at': '2026-12-05T14:05:00.000Z',
        'created_at': '2026-12-05T14:00:00.000Z',
        'items': [
          {
            'sku': 'SKU-REMOTE-PURCHASE',
            'item_name': 'Centro de carga',
            'description': 'Centro de carga',
            'quantity': 2.0,
            'received_quantity': 2.0,
            'unit_cost': 35.0,
            'line_total': 70.0,
            'returned_quantity': 0.0,
          },
        ],
        'payments': [
          {
            'method': 'EFECTIVO',
            'amount': 35.0,
            'reference': '',
            'created_at': '2026-12-05T14:05:00.000Z',
          },
        ],
        'returns': [],
        'cash_movements': [],
      },
      'conflict': false,
      'conflict_with_sequence': null,
      'created_at': '2026-12-05T14:05:00.000Z',
    };

    final result = await service().syncNow(store);

    expect(result.failed, 0);
    expect(result.unresolved, 0);
    final purchase = (await store.db.query(
      'purchases',
      where: 'folio=?',
      whereArgs: ['CP-REMOTE-001'],
    )).single;
    expect(purchase['total'], 70.0);
    final purchaseId = purchase['id'] as int;
    expect(await store.db.query(
      'purchase_items',
      where: 'purchase_id=?',
      whereArgs: [purchaseId],
    ), hasLength(1));
    expect(await store.db.query(
      'purchase_payments',
      where: 'purchase_id=?',
      whereArgs: [purchaseId],
    ), hasLength(1));
    expect(await store.db.query(
      'suppliers',
      where: 'name=?',
      whereArgs: ['Proveedor remoto'],
    ), hasLength(1));
    expect(await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND remote_id=?',
      whereArgs: ['purchase', 'remote-purchase-001'],
    ), hasLength(1));
  });


  test('publishes a purchase with remote supplier and item identities', () async {
    final supplierId = await store.saveSupplier(
      name: 'Proveedor local',
      phone: '8991110099',
    );
    final itemId = await store.saveInventoryItem(
      name: 'Conector de carga',
      sku: 'SKU-PURCHASE-OUT',
      stock: 1,
      cost: 20,
      price: 80,
    );
    await store.createPurchase(
      supplierId: supplierId,
      items: [
        {
          'item_id': itemId,
          'quantity': 3.0,
          'unit_cost': 20.0,
        },
      ],
      receiveImmediately: false,
    );

    final result = await service().syncNow(store);

    expect(result.failed, 0);
    expect(result.unresolved, 0);
    final operations = pushedOperations
        .map((row) => row['operation'] as Map)
        .toList();
    final purchaseOperation = operations.singleWhere(
      (operation) => operation['entity_type'] == 'purchases.order',
    );
    final payload = purchaseOperation['payload'] as Map;
    expect(payload['supplier_remote_id'], isA<String>());
    expect(payload['supplier_id'], isNull);
    expect(payload['items'], hasLength(1));
    expect((payload['items'] as List).single['sku'], 'SKU-PURCHASE-OUT');
  });


  test('uploads evidence binaries and reuses the same operation on retry', () async {
    await store.removeDemoDataForEnterprise();
    final clientId = await store.saveClient(
      name: 'Cliente con evidencia',
      phone: '8997776600',
    );
    final orderId = await store.createOrder(
      clientId: clientId,
      brand: 'Samsung',
      model: 'Galaxy A26 5G',
      failure: 'Pantalla dañada',
      condition: 'Equipo completo',
      accessories: 'Equipo solamente',
      technician: 'Técnico principal',
    );
    final file = File(p.join(
      Directory.systemTemp.path,
      'lectura-evidence-${DateTime.now().microsecondsSinceEpoch}.jpg',
    ));
    final fileBytes = <int>[0xFF, 0xD8, 0xFF, 0xD9, 0x45, 0x53, 0x48, 0x4F, 0x4B];
    await file.writeAsBytes(fileBytes, flush: true);
    try {
      await store.addEvidence(orderId, file.path, 'Estado al recibir');
      final result = await service().syncNow(store);
      expect(result.failed, 0);
      final operations = pushedOperations
          .map((row) => row['operation'] as Map)
          .where((operation) => operation['entity_type'] == 'service.evidence')
          .toList();
      expect(operations, hasLength(1));
      final operation = operations.single;
      final payload = operation['payload'] as Map;
      final operationId = operation['operation_id'] as String;
      expect(payload['attachment_id'], operationId);
      expect(payload['has_file'], isTrue);
      expect(payload['file_size'], fileBytes.length);
      expect(payload['mime_type'], 'image/jpeg');
      expect(payload['sha256'], sha256.convert(fileBytes).toString());
      expect(uploadedAttachments[operationId], fileBytes);
      final outbox = await store.db.query(
        'sync_outbox',
        where: 'entity=? AND entity_id=?',
        whereArgs: ['evidence', (await store.orderEvidence(orderId)).single['id']],
      );
      expect(outbox, hasLength(1));
      expect(outbox.single['sync_state'], 'SYNCED');
    } finally {
      if (await file.exists()) await file.delete();
    }
  });

  test('recovers evidence when its event arrives before its order snapshot', () async {
    await store.removeDemoDataForEnterprise();
    const orderRemoteId = 'remote-order-photo-before-order';
    const operationId = '00000000-0000-4000-8000-000000000302';
    const evidenceRemoteId = 'remote-evidence-before-order';
    const fileName = 'order_2_1796696229614483.jpg';
    const caption = 'sin pantalla';
    const fileBytes = <int>[
      0xFF, 0xD8, 0xFF, 0xD9, 0x45, 0x53, 0x48, 0x4F, 0x4B,
    ];
    final digest = sha256.convert(fileBytes).toString();
    uploadedAttachments[operationId] = fileBytes;
    remoteCursor = 3;
    remoteChanges = [
      {
        'sequence': 2,
        'branch_id': 'branch-primary',
        'device_id': 'device-primary',
        'operation_id': operationId,
        'entity_type': 'service.evidence',
        'entity_id': evidenceRemoteId,
        'action': 'upsert',
        'base_sequence': 1,
        'payload': {
          'attachment_id': operationId,
          'order_remote_id': orderRemoteId,
          'caption': caption,
          'kind': 'photo',
          'created_at': '2026-12-07T20:17:00.000Z',
          'file_name': fileName,
          'mime_type': 'image/jpeg',
          'file_size': fileBytes.length,
          'sha256': digest,
          'has_file': true,
        },
        'conflict': false,
        'conflict_with_sequence': null,
        'created_at': '2026-12-07T20:17:00.000Z',
      },
      {
        'sequence': 3,
        'branch_id': 'branch-primary',
        'device_id': 'device-primary',
        'operation_id': '00000000-0000-4000-8000-000000000303',
        'entity_type': 'service.order',
        'entity_id': orderRemoteId,
        'action': 'upsert',
        'base_sequence': 1,
        'payload': {
          'folio': 'OT-PHOTO-BEFORE-ORDER',
          'client_remote_id': '',
          'client': {
            'name': 'Cliente con evidencia pendiente',
            'phone': '8997776622',
            'whatsapp': '',
            'email': '',
            'address': '',
            'notes': '',
            'created_at': '2026-12-07T20:00:00.000Z',
            'updated_at': '2026-12-07T20:00:00.000Z',
          },
          'device': {
            'brand': 'Samsung',
            'model': 'Galaxy de prueba',
            'color': '',
            'imei': '',
            'serial': '',
            'accessories': '',
            'condition_note': '',
            'notes': '',
            'created_at': '2026-12-07T20:00:00.000Z',
          },
          'status': 'RECIBIDO',
          'failure_description': 'Sin pantalla',
          'diagnosis': '',
          'technician': 'Técnico principal',
          'received_at': '2026-12-07T20:00:00.000Z',
          'labor': 0,
          'parts_total': 0,
          'discount': 0,
          'total': 0,
          'paid': 0,
          'deposit': 0,
          'refunded_total': 0,
          'warranty_days': 30,
          'notes': '',
          'authorization_status': 'PENDING',
          'evidences': [
            {
              'caption': caption,
              'kind': 'photo',
              // Deliberately differs from the dedicated evidence event. The
              // filename fallback must still pair the provisional row.
              'created_at': '2026-12-07T20:16:59.000Z',
              'file_name': fileName,
              'has_file': true,
            },
          ],
          'events': [],
          'payments': [],
          'refunds': [],
          'parts': [],
          'cash_movements': [],
          'warranty': null,
        },
        'conflict': false,
        'conflict_with_sequence': null,
        'created_at': '2026-12-07T20:00:00.000Z',
      },
    ];

    final result = await service().syncNow(store);

    expect(result.failed, 0);
    expect(result.pulled, 2);
    final orders = await store.db.query(
      'service_orders',
      where: 'folio=?',
      whereArgs: ['OT-PHOTO-BEFORE-ORDER'],
    );
    expect(orders, hasLength(1));
    final evidence = await store.orderEvidence((orders.single['id'] as num).toInt());
    expect(evidence, hasLength(1));
    expect(evidence.single['caption'], caption);
    final filePath = evidence.single['file_path']?.toString() ?? '';
    expect(filePath, isNotEmpty);
    final localFile = File(filePath);
    expect(await localFile.exists(), isTrue);
    expect(await localFile.readAsBytes(), fileBytes);
    final pending = await store.db.query(
      'lectura_inbox',
      where: "entity_type=? AND reason=? AND resolved_at IS NULL",
      whereArgs: ['service.evidence', 'ATTACHMENT_TRANSFER_FAILED'],
    );
    expect(pending, isEmpty);
  });

  test('downloads remote evidence into the order and does not duplicate it', () async {
    await store.removeDemoDataForEnterprise();
    final clientId = await store.saveClient(
      name: 'Cliente receptor',
      phone: '8997776611',
    );
    final orderId = await store.createOrder(
      clientId: clientId,
      brand: 'Motorola',
      model: 'Moto G',
      failure: 'No enciende',
      condition: 'Con marcas de uso',
      accessories: 'Equipo solamente',
      technician: 'Técnico de sucursal',
    );
    await store.db.insert('lectura_entity_map', {
      'entity': 'service_order',
      'local_id': orderId,
      'remote_id': 'remote-order-for-evidence',
      'last_sequence': 1,
    });
    const operationId = '00000000-0000-4000-8000-000000000301';
    const remoteEvidenceId = 'remote-evidence-001';
    final fileBytes = <int>[0xFF, 0xD8, 0xFF, 0xD9, 0x52, 0x45, 0x43, 0x49, 0x42, 0x4F];
    final digest = sha256.convert(fileBytes).toString();
    uploadedAttachments[operationId] = fileBytes;
    remoteChange = {
      'sequence': 2,
      'branch_id': 'branch-primary',
      'device_id': 'device-primary',
      'operation_id': operationId,
      'entity_type': 'service.evidence',
      'entity_id': remoteEvidenceId,
      'action': 'upsert',
      'base_sequence': 1,
      'payload': {
        'attachment_id': operationId,
        'order_remote_id': 'remote-order-for-evidence',
        'caption': 'Fotografía de recepción',
        'kind': 'photo',
        'created_at': '2026-12-07T18:00:00.000Z',
        'file_name': 'recepcion.jpg',
        'mime_type': 'image/jpeg',
        'file_size': fileBytes.length,
        'sha256': digest,
        'has_file': true,
      },
      'conflict': false,
      'conflict_with_sequence': null,
      'created_at': '2026-12-07T18:00:00.000Z',
    };
    final first = await service().syncNow(store);
    expect(first.failed, 0);
    expect(first.unresolved, 0);
    expect(first.pulled, 1);
    var evidenceRows = await store.orderEvidence(orderId);
    expect(evidenceRows, hasLength(1));
    final localPath = evidenceRows.single['file_path']?.toString() ?? '';
    expect(localPath, isNotEmpty);
    final localFile = File(localPath);
    expect(await localFile.exists(), isTrue);
    expect(await localFile.readAsBytes(), fileBytes);
    expect(await store.db.query(
      'lectura_entity_map',
      where: 'entity=? AND remote_id=?',
      whereArgs: ['evidence', remoteEvidenceId],
    ), hasLength(1));

    final repeated = await service().syncNow(store);
    expect(repeated.failed, 0);
    evidenceRows = await store.orderEvidence(orderId);
    expect(evidenceRows, hasLength(1));
    expect(await File(evidenceRows.single['file_path'] as String).readAsBytes(), fileBytes);
    if (await localFile.exists()) await localFile.delete();
  });
}
