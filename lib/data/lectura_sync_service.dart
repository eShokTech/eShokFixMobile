import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import 'local_store.dart';
import 'lectura_sync_client.dart';
import 'multibranch_license_service.dart';

typedef LecturaLicenseLoader = Future<MultibranchLicenseState?> Function();
typedef LecturaClientFactory = LecturaSyncClient Function({
  required String baseUrl,
  required String activationToken,
  required String installationId,
});

class LecturaSyncResult {
  const LecturaSyncResult({
    required this.pushed,
    required this.pulled,
    required this.conflicts,
    required this.unresolved,
    required this.unsupportedPending,
    required this.failed,
    required this.cursor,
  });

  final int pushed;
  final int pulled;
  final int conflicts;
  final int unresolved;
  final int unsupportedPending;
  final int failed;
  final int cursor;
}

class LecturaSyncService {
  LecturaSyncService({
    LecturaLicenseLoader? licenseLoader,
    LecturaClientFactory? clientFactory,
  }) : _licenseLoader = licenseLoader ?? MultibranchLicenseService.shared.restore,
       _clientFactory = clientFactory ?? _createClient;

  static final LecturaSyncService shared = LecturaSyncService();

  final LecturaLicenseLoader _licenseLoader;
  final LecturaClientFactory _clientFactory;
  final Random _random = Random.secure();
  bool _running = false;

  static LecturaSyncClient _createClient({
    required String baseUrl,
    required String activationToken,
    required String installationId,
  }) => LecturaSyncClient(
    baseUrl: baseUrl,
    activationToken: activationToken,
    installationId: installationId,
  );

  String _gatewayUrl(String serverUrl) {
    final uri = Uri.parse(serverUrl);
    final host = uri.host.toLowerCase();
    final loopback = host == 'localhost' ||
        (InternetAddress.tryParse(host)?.isLoopback ?? false);
    if (loopback && uri.port == 8787) {
      return uri.replace(port: 8788).toString();
    }
    return uri.toString();
  }

  String _uuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  Future<void> _notifyRevocationIfNeeded(Object error) async {
    final message = error.toString();
    final revoked = error is LecturaSyncException
        ? error.isAuthorizationRevoked
        : message.toUpperCase().contains('REVOK') ||
            message.toUpperCase().contains('CADUC') ||
            message.toUpperCase().contains('EXPIRED');
    if (!revoked) return;
    await MultibranchLicenseService.shared.markCurrentLicenseRevoked(
      reason: message,
    );
  }

  Future<LecturaSyncResult> syncNow(LocalStore store) async {
    if (_running) throw StateError('Lectura ya está sincronizando.');
    _running = true;
    LecturaSyncClient? client;
    var pushed = 0;
    var pulled = 0;
    var conflicts = 0;
    var failed = 0;
    try {
      final license = await _licenseLoader();
      if (license == null || !license.syncAuthorized) {
        throw StateError('La licencia del dispositivo no autoriza la sincronización Lectura.');
      }
      final scope = license.organizationId.isNotEmpty
          ? license.organizationId
          : (license.payload['license_id']?.toString() ?? '');
      if (scope.isEmpty) {
        throw StateError('La autorización no contiene un identificador de empresa para Lectura.');
      }
      await _ensureScope(store.db, scope);
      client = _clientFactory(
        baseUrl: _gatewayUrl(license.serverUrl),
        activationToken: license.activationToken,
        installationId: license.installationId,
      );

      final pending = await store.db.query(
        'sync_outbox',
        where: "sync_state='LOCAL_ONLY'",
        orderBy: 'id ASC',
        limit: 100,
      );

      for (final row in pending) {
        final entity = row['entity']?.toString() ?? '';
        if (!_supported(entity)) continue;
        try {
          final response = await _pushOutboxRow(store.db, client, row);
          if (response == 'sent') {
            pushed++;
          } else if (response == 'conflict') {
            conflicts++;
          }
        } catch (error) {
          failed++;
          await _recordOutboxFailure(store.db, (row['id'] as num).toInt(), error);
          await _notifyRevocationIfNeeded(error);
          if (error is LecturaSyncException && error.isAuthorizationRevoked) {
            rethrow;
          }
          break;
        }
      }

      var cursor = await _readCursor(store.db);
      for (var page = 0; page < 5; page++) {
        try {
          final response = await client.pullChanges(after: cursor, limit: 200);
          final changes = response['changes'];
          if (changes is! List) throw const LecturaSyncException('INVALID_RESPONSE');
          for (final item in changes) {
            if (item is! Map) {
            throw const LecturaSyncException('INVALID_CHANGE');
          }
            final change = item.map((key, value) => MapEntry(key.toString(), value));
            final result = await _applyRemoteChange(store.db, change);
            pulled++;
            if (result == 'conflict') conflicts++;
          }
          final next = (response['next_cursor'] as num?)?.toInt() ?? cursor;
          if (next < cursor) throw const LecturaSyncException('INVALID_CURSOR');
          if (response['has_more'] == true && next == cursor) {
            throw const LecturaSyncException('CURSOR_NOT_ADVANCING');
          }
          cursor = next;
          await _writeCursor(store.db, cursor);
          if (response['has_more'] != true || next == 0) break;
        } catch (error) {
          failed++;
          await _writeSyncError(store.db, error.toString());
          await _notifyRevocationIfNeeded(error);
          if (error is LecturaSyncException && error.isAuthorizationRevoked) {
            rethrow;
          }
          break;
        }
      }

      final counts = await _counts(store.db);
      return LecturaSyncResult(
        pushed: pushed,
        pulled: pulled,
        conflicts: conflicts,
        unresolved: counts['unresolved']!,
        unsupportedPending: counts['unsupported']!,
        failed: failed,
        cursor: cursor,
      );
    } finally {
      try {
        await client?.close();
      } finally {
        _running = false;
      }
    }
  }

  bool _supported(String entity) =>
      entity == 'client' || entity == 'inventory_item' || entity == 'supplier';

  String _entityType(String entity) =>
      entity == 'client'
          ? 'crm.client'
          : entity == 'supplier'
              ? 'crm.supplier'
              : 'catalog.product';

  Future<String> _pushOutboxRow(
    Database db,
    LecturaSyncClient client,
    Map<String, Object?> row,
  ) async {
    final outboxId = (row['id'] as num).toInt();
    final entity = row['entity'].toString();
    final localId = (row['entity_id'] as num?)?.toInt();
    if (localId == null) {
      await db.update('sync_outbox', {'sync_state': 'OBSOLETE'},
          where: 'id=?', whereArgs: [outboxId]);
      return 'skipped';
    }

    final operationName = row['operation']?.toString().toUpperCase() ?? '';
    final action = operationName == 'DELETE' ? 'delete' : 'upsert';
    // Read the live row before allocating a remote identity. A CREATE followed
    // by a local DELETE while offline must not generate a phantom remote record.
    final payload = action == 'delete'
        ? <String, Object?>{}
        : await _snapshot(db, entity, localId);
    if (action == 'upsert' && payload == null) {
      await db.update('sync_outbox', {'sync_state': 'OBSOLETE'},
          where: 'id=?', whereArgs: [outboxId]);
      return 'skipped';
    }

    final mapping = action == 'delete'
        ? await _findMapping(db, entity, localId)
        : await _ensureMapping(db, entity, localId);

    if (action == 'delete' && mapping == null) {
      // This record never reached the server, so there is nothing to delete remotely.
      await db.update('sync_outbox', {'sync_state': 'SYNCED'},
          where: 'id=?', whereArgs: [outboxId]);
      return 'skipped';
    }
    if (mapping == null) {
      await db.update('sync_outbox', {'sync_state': 'OBSOLETE'},
          where: 'id=?', whereArgs: [outboxId]);
      return 'skipped';
    }

    final operationMetadata = await _ensureOutboxMetadata(
      db,
      outboxId,
      (mapping['last_sequence'] as num?)?.toInt() ?? 0,
    );

    final response = await client.pushOperation({
      'operation_id': operationMetadata['operation_id'],
      'entity_type': _entityType(entity),
      'entity_id': mapping['remote_id'],
      'action': action,
      'base_sequence': operationMetadata['base_sequence'],
      'payload': payload ?? <String, Object?>{},
    });
    final sequenceValue = response['sequence'];
    if (sequenceValue is! num || sequenceValue < 1) {
      throw const LecturaSyncException('INVALID_PUSH_RESPONSE');
    }
    final sequence = sequenceValue.toInt();
    if (response['conflict'] == true) {
      await db.transaction((tx) async {
        await tx.update('sync_outbox', {'sync_state': 'CONFLICT'},
            where: 'id=?', whereArgs: [outboxId]);
        await tx.insert('lectura_inbox', {
          'sequence': sequence,
          'entity_type': _entityType(entity),
          'entity_id': mapping['remote_id'],
          'operation_id': operationMetadata['operation_id'],
          'action': action,
          'payload_json': jsonEncode(payload ?? const {}),
          'conflict': 1,
          'reason': 'SERVER_CONFLICT',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
      return 'conflict';
    }

    await db.transaction((tx) async {
      await tx.update(
        'sync_outbox',
        {'sync_state': 'SYNCED'},
        where: 'id=?',
        whereArgs: [outboxId],
      );
      await tx.update(
        'lectura_entity_map',
        {'last_sequence': sequence},
        where: 'entity=? AND local_id=?',
        whereArgs: [entity, localId],
      );
      await tx.update(
        'lectura_outbox_state',
        {'last_error': null},
        where: 'outbox_id=?',
        whereArgs: [outboxId],
      );
    });
    return 'sent';
  }

  Future<Map<String, Object?>?> _findMapping(
    Database db,
    String entity,
    int localId,
  ) async {
    final rows = await db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: [entity, localId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<Map<String, Object?>?> _ensureMapping(
    Database db,
    String entity,
    int localId,
  ) async {
    final rows = await db.query(
      'lectura_entity_map',
      where: 'entity=? AND local_id=?',
      whereArgs: [entity, localId],
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.first;
    final remoteId = _uuidV4();
    await db.insert('lectura_entity_map', {
      'entity': entity,
      'local_id': localId,
      'remote_id': remoteId,
      'last_sequence': 0,
    });
    return {
      'entity': entity,
      'local_id': localId,
      'remote_id': remoteId,
      'last_sequence': 0,
    };
  }

  Future<Map<String, Object?>> _ensureOutboxMetadata(
    Database db,
    int outboxId,
    int baseSequence,
  ) async {
    final rows = await db.query(
      'lectura_outbox_state',
      where: 'outbox_id=?',
      whereArgs: [outboxId],
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.first;
    final metadata = {
      'outbox_id': outboxId,
      'operation_id': _uuidV4(),
      'base_sequence': baseSequence,
      'attempt_count': 0,
      'last_error': null,
    };
    await db.insert('lectura_outbox_state', metadata);
    return metadata;
  }

  Future<Map<String, Object?>?> _snapshot(
    Database db,
    String entity,
    int localId,
  ) async {
    final table = entity == 'client'
        ? 'clients'
        : entity == 'supplier'
            ? 'suppliers'
            : 'inventory_items';
    final rows = await db.query(
      table,
      where: entity == 'supplier' ? 'id=?' : 'id=? AND is_demo=0',
      whereArgs: [localId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final result = Map<String, Object?>.from(rows.first)..remove('id');
    result.remove('is_demo');
    return result;
  }

  Future<void> _recordOutboxFailure(Database db, int outboxId, Object error) async {
    final rows = await db.query(
      'lectura_outbox_state',
      where: 'outbox_id=?',
      whereArgs: [outboxId],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      await db.update(
        'lectura_outbox_state',
        {
          'attempt_count': ((rows.first['attempt_count'] as num?)?.toInt() ?? 0) + 1,
          'last_error': error.toString(),
        },
        where: 'outbox_id=?',
        whereArgs: [outboxId],
      );
    }
  }

  Future<String> _applyRemoteChange(
    Database db,
    Map<String, Object?> change,
  ) async {
    final sequenceValue = change['sequence'];
    if (sequenceValue is! num) {
      throw const LecturaSyncException('INVALID_CHANGE');
    }
    final sequence = sequenceValue.toInt();
    final entityType = change['entity_type']?.toString() ?? '';
    final remoteId = change['entity_id']?.toString() ?? '';
    final operationId = change['operation_id']?.toString() ?? '';
    final action = change['action']?.toString() ?? '';
    final payload = change['payload'];
    final conflict = change['conflict'] == true;
    if (sequence <= 0 || remoteId.isEmpty || operationId.isEmpty) {
      throw const LecturaSyncException('INVALID_CHANGE');
    }
    if (entityType != 'crm.client' &&
        entityType != 'crm.supplier' &&
        entityType != 'catalog.product') {
      await _saveInbox(db, change, 'UNSUPPORTED_ENTITY');
      return 'unresolved';
    }
    if (action != 'upsert' && action != 'delete') {
      await _saveInbox(db, change, 'UNSUPPORTED_ACTION');
      return 'unresolved';
    }
    if ((action == 'upsert' && payload is! Map) ||
        (action == 'delete' && payload != null && payload is! Map)) {
      await _saveInbox(db, change, 'INVALID_PAYLOAD');
      return 'unresolved';
    }
    if (conflict) {
      await _saveInbox(db, change, 'SERVER_CONFLICT');
      return 'conflict';
    }

    try {
      await db.transaction((tx) async {
        final entity = entityType == 'crm.client'
            ? 'client'
            : entityType == 'crm.supplier'
                ? 'supplier'
                : 'inventory_item';
        final maps = await tx.query(
          'lectura_entity_map',
          where: 'entity=? AND remote_id=?',
          whereArgs: [entity, remoteId],
          limit: 1,
        );
        final localId = maps.isEmpty
            ? null
            : (maps.first['local_id'] as num).toInt();

        // Never let a remote snapshot erase a local edit that has not reached
        // the server yet. Keep the operation in the inbox for manual review.
        if (localId != null) {
          final pendingLocalChanges = await tx.query(
            'sync_outbox',
            columns: ['id'],
            where: "entity=? AND entity_id=? AND sync_state IN ('LOCAL_ONLY','CONFLICT')",
            whereArgs: [entity, localId],
            limit: 1,
          );
          if (pendingLocalChanges.isNotEmpty) {
            throw StateError('LOCAL_PENDING_CHANGE');
          }
        }

        if (action == 'delete') {
          if (localId == null) return;
          if (entity == 'client') {
            final references = Sqflite.firstIntValue(await tx.rawQuery(
              'SELECT (SELECT COUNT(*) FROM service_orders WHERE client_id=?) + '
              '(SELECT COUNT(*) FROM sales WHERE client_id=?) AS total',
              [localId, localId],
            )) ?? 0;
            if (references > 0) throw StateError('REMOTE_DELETE_REFERENCED');
            // Devices without orders/sales are safe to remove with their client.
            await tx.delete('devices', where: 'client_id=?', whereArgs: [localId]);
            await tx.delete('clients', where: 'id=?', whereArgs: [localId]);
          } else if (entity == 'supplier') {
            final references = Sqflite.firstIntValue(await tx.rawQuery(
              'SELECT COUNT(*) FROM purchases WHERE supplier_id=?',
              [localId],
            )) ?? 0;
            if (references > 0) throw StateError('REMOTE_DELETE_REFERENCED');
            await tx.delete('suppliers', where: 'id=?', whereArgs: [localId]);
          } else {
            final references = Sqflite.firstIntValue(await tx.rawQuery(
              'SELECT (SELECT COUNT(*) FROM sale_items WHERE item_id=?) + '
              '(SELECT COUNT(*) FROM purchase_items WHERE item_id=?) + '
              '(SELECT COUNT(*) FROM order_parts WHERE item_id=?) AS total',
              [localId, localId, localId],
            )) ?? 0;
            if (references > 0) throw StateError('REMOTE_DELETE_REFERENCED');
            await tx.delete('inventory_movements', where: 'item_id=?', whereArgs: [localId]);
            await tx.delete('inventory_items', where: 'id=?', whereArgs: [localId]);
          }
          await tx.delete(
            'lectura_entity_map',
            where: 'entity=? AND local_id=?',
            whereArgs: [entity, localId],
          );
          return;
        }

        // Upserts were validated as JSON objects above; deletes have
        // already returned from this transaction branch.
        final payloadMap = payload as Map;
        final data = Map<String, Object?>.from(
          payloadMap.map((key, value) => MapEntry(key.toString(), value)),
        );
        if (entity == 'client') {
          final name = data['name']?.toString().trim() ?? '';
          if (name.isEmpty) throw StateError('INVALID_REMOTE_CLIENT');
          final values = <String, Object?>{
            'name': name,
            'phone': data['phone'] ?? '',
            'whatsapp': data['whatsapp'] ?? '',
            'email': data['email'] ?? '',
            'address': data['address'] ?? '',
            'notes': data['notes'] ?? '',
            'updated_at': data['updated_at'] ?? DateTime.now().toIso8601String(),
          };
          if (localId == null) {
            final newId = await tx.insert('clients', {
              ...values,
              'created_at': data['created_at'] ?? values['updated_at'],
              'is_demo': 0,
            });
            await tx.insert('lectura_entity_map', {
              'entity': entity,
              'local_id': newId,
              'remote_id': remoteId,
              'last_sequence': sequence,
            });
          } else {
            await tx.update('clients', values, where: 'id=?', whereArgs: [localId]);
            await tx.update(
              'lectura_entity_map',
              {'last_sequence': sequence},
              where: 'entity=? AND local_id=?',
              whereArgs: [entity, localId],
            );
          }
        } else if (entity == 'supplier') {
          final name = data['name']?.toString().trim() ?? '';
          if (name.isEmpty) throw StateError('INVALID_REMOTE_SUPPLIER');
          final values = <String, Object?>{
            'name': name,
            'phone': data['phone'] ?? '',
            'whatsapp': data['whatsapp'] ?? '',
            'email': data['email'] ?? '',
            'tax_id': data['tax_id'] ?? '',
            'address': data['address'] ?? '',
            'notes': data['notes'] ?? '',
            'updated_at': data['updated_at'] ?? DateTime.now().toIso8601String(),
          };
          if (localId == null) {
            final newId = await tx.insert('suppliers', {
              ...values,
              'created_at': data['created_at'] ?? values['updated_at'],
            });
            await tx.insert('lectura_entity_map', {
              'entity': entity,
              'local_id': newId,
              'remote_id': remoteId,
              'last_sequence': sequence,
            });
          } else {
            await tx.update('suppliers', values, where: 'id=?', whereArgs: [localId]);
            await tx.update(
              'lectura_entity_map',
              {'last_sequence': sequence},
              where: 'entity=? AND local_id=?',
              whereArgs: [entity, localId],
            );
          }
        } else {
          final name = data['name']?.toString().trim() ?? '';
          if (name.isEmpty) throw StateError('INVALID_REMOTE_PRODUCT');
          final sku = data['sku']?.toString();
          if (localId == null && sku != null && sku.isNotEmpty) {
            final duplicate = await tx.query(
              'inventory_items',
              columns: ['id'],
              where: 'sku=?',
              whereArgs: [sku],
              limit: 1,
            );
            if (duplicate.isNotEmpty) throw StateError('LOCAL_SKU_COLLISION');
          }
          final values = <String, Object?>{
            'sku': sku,
            'barcode': data['barcode'] ?? '',
            'name': name,
            'category': data['category'] ?? 'General',
            'stock': (data['stock'] as num?)?.toDouble() ?? 0,
            'min_stock': (data['min_stock'] as num?)?.toDouble() ?? 0,
            'cost': (data['cost'] as num?)?.toDouble() ?? 0,
            'price': (data['price'] as num?)?.toDouble() ?? 0,
            'location': data['location'] ?? '',
            'updated_at': data['updated_at'] ?? DateTime.now().toIso8601String(),
          };
          if (localId == null) {
            final newId = await tx.insert('inventory_items', {
              ...values,
              'is_demo': 0,
            });
            await tx.insert('lectura_entity_map', {
              'entity': entity,
              'local_id': newId,
              'remote_id': remoteId,
              'last_sequence': sequence,
            });
          } else {
            await tx.update('inventory_items', values, where: 'id=?', whereArgs: [localId]);
            await tx.update(
              'lectura_entity_map',
              {'last_sequence': sequence},
              where: 'entity=? AND local_id=?',
              whereArgs: [entity, localId],
            );
          }
        }
      });
      return 'applied';
    } catch (error) {
      await _saveInbox(db, change, error.toString());
      return 'unresolved';
    }
  }

  Future<void> _saveInbox(
    Database db,
    Map<String, Object?> change,
    String reason,
  ) async {
    await db.insert('lectura_inbox', {
      'sequence': (change['sequence'] as num).toInt(),
      'entity_type': change['entity_type']?.toString() ?? 'unknown',
      'entity_id': change['entity_id']?.toString() ?? '',
      'operation_id': change['operation_id']?.toString() ?? '',
      'action': change['action']?.toString() ?? 'upsert',
      'payload_json': jsonEncode(change['payload'] ?? <String, Object?>{}),
      'conflict': change['conflict'] == true ? 1 : 0,
      'reason': reason,
      'created_at': change['created_at']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _ensureScope(Database db, String scope) async {
    final rows = await db.query(
      'lectura_sync_state',
      columns: ['value'],
      where: 'key=?',
      whereArgs: ['organization_scope'],
      limit: 1,
    );
    if (rows.isEmpty) {
      await db.insert('lectura_sync_state', {
        'key': 'organization_scope',
        'value': scope,
      });
      return;
    }
    if (rows.first['value'] != scope) {
      throw StateError(
        'La base local ya está vinculada a otra empresa. No se mezclarán datos entre licencias.',
      );
    }
  }

  Future<int> _readCursor(Database db) async {
    final rows = await db.query(
      'lectura_sync_state',
      columns: ['value'],
      where: 'key=?',
      whereArgs: ['server_cursor'],
      limit: 1,
    );
    return rows.isEmpty ? 0 : int.tryParse(rows.first['value'].toString()) ?? 0;
  }

  Future<void> _writeCursor(Database db, int cursor) async {
    await db.insert(
      'lectura_sync_state',
      {'key': 'server_cursor', 'value': cursor.toString()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _writeSyncError(Database db, String error) async {
    await db.insert(
      'lectura_sync_state',
      {'key': 'last_error', 'value': error},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, int>> _counts(Database db) async {
    final unresolved = Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM lectura_inbox WHERE resolved_at IS NULL',
    )) ?? 0;
    final unsupported = Sqflite.firstIntValue(await db.rawQuery(
      "SELECT COUNT(*) FROM sync_outbox WHERE sync_state='LOCAL_ONLY' "
      "AND entity NOT IN ('client','inventory_item','supplier')",
    )) ?? 0;
    return {'unresolved': unresolved, 'unsupported': unsupported};
  }
}
