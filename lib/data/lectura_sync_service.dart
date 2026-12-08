import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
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
    this.livePollInterval = const Duration(seconds: 8),
  }) : _licenseLoader = licenseLoader ?? MultibranchLicenseService.shared.restore,
       _clientFactory = clientFactory ?? _createClient;

  static final LecturaSyncService shared = LecturaSyncService();

  final LecturaLicenseLoader _licenseLoader;
  final LecturaClientFactory _clientFactory;
  final Duration livePollInterval;
  final Random _random = Random.secure();
  bool _running = false;
  bool _liveEnabled = false;

  /// Exposes safe, structured diagnostics without activation tokens or secrets.
  Future<Map<String, Object?>> diagnosticReport(LocalStore store) async {
    final license = await _licenseLoader();
    final rows = await store.db.query('lectura_sync_state', columns: ['key', 'value']);
    final state = <String, String>{
      for (final row in rows)
        row['key']?.toString() ?? '': row['value']?.toString() ?? '',
    };
    Object? lastEvent;
    final rawEvent = state['diagnostic_last_event'];
    if (rawEvent != null && rawEvent.isNotEmpty) {
      try { lastEvent = jsonDecode(rawEvent); } catch (_) { lastEvent = rawEvent; }
    }
    final payload = license?.payload ?? <String, dynamic>{};
    return <String, Object?>{
      'diagnostic_version': 1,
      'generated_at': DateTime.now().toUtc().toIso8601String(),
      'app': <String, Object?>{
        'package': 'com.eshokfix.mobile',
        'sync_service': 'LecturaSyncService',
      },
      'authorization': license == null ? null : <String, Object?>{
        'sync_authorized': license.syncAuthorized,
        'signature_valid': license.signatureValid,
        'remote_revoked': license.remoteRevoked,
        'license_expired': license.licenseExpired,
        'organization_id': license.organizationId,
        'license_id': payload['license_id']?.toString(),
        'organization_name': payload['organization_name']?.toString(),
        'branch_id': license.branchId,
        'branch_code': license.branchCode,
        'branch_name': license.branchName,
        'branch_role': license.branchRole,
        'device_id': license.deviceId,
        'device_role': license.deviceRole,
        'installation_id': license.installationId,
        'lease_expires_at': license.expiresAt?.toIso8601String(),
        'license_expires_at': license.licenseExpiresAt?.toIso8601String(),
        'key_id': license.keyId,
      },
      'local_state': <String, Object?>{
        'organization_scope': state['organization_scope'],
        'server_cursor': int.tryParse(state['server_cursor'] ?? '') ?? 0,
        'last_error': state['last_error'],
      },
      'scope_status': <String, Object?>{
        'matches': license != null &&
            state['organization_scope'] == license.organizationId &&
            license.organizationId.isNotEmpty,
        'can_rebind_primary': license != null &&
            license.syncAuthorized &&
            license.isPrimaryDevice &&
            state['organization_scope'] != null &&
            state['organization_scope']!.isNotEmpty &&
            state['organization_scope'] != license.organizationId,
      },
      'last_event': lastEvent,
    };
  }

  /// Safely moves a primary device's existing local workshop data to its
  /// currently authorized organization. Only Lectura metadata is reset; all
  /// operational tables and their records remain untouched.
  Future<Map<String, Object?>> rebindPrimaryOrganizationScope(
    LocalStore store,
  ) async {
    store.requirePermission('settings.manage');
    if (_running) {
      throw StateError('No se puede re-vincular mientras Lectura está sincronizando.');
    }

    final license = await _licenseLoader();
    if (license == null || !license.syncAuthorized) {
      throw StateError('Se necesita una autorización empresarial vigente.');
    }
    if (!license.isPrimaryDevice) {
      throw StateError(
        'Solo el dispositivo principal puede re-vincular la base local. '
        'Las sucursales secundarias deben conservar la identidad aprobada por el principal.',
      );
    }

    final newScope = license.organizationId.trim();
    if (newScope.isEmpty) {
      throw StateError('La autorización no contiene una identidad de empresa válida.');
    }

    final scopeRows = await store.db.query(
      'lectura_sync_state',
      columns: ['value'],
      where: 'key=?',
      whereArgs: ['organization_scope'],
      limit: 1,
    );
    final oldScope = scopeRows.isEmpty
        ? null
        : scopeRows.first['value']?.toString();
    if (oldScope == null || oldScope.isEmpty) {
      throw StateError(
        'La base todavía no tiene una empresa anterior registrada. '
        'Usa Sincronizar ahora para vincularla por primera vez.',
      );
    }
    if (oldScope == newScope) {
      throw StateError('La base local ya está vinculada a la empresa autorizada.');
    }

    final oldCursor = await _readCursor(store.db);
    const supportedEntities = <String>[
      'client',
      'supplier',
      'inventory_item',
      'inventory_movement',
      'service_order',
      'payment',
      'order_part',
      'sale',
      'purchase',
      'cash_movement',
      'cash_cut',
      'evidence',
    ];
    final placeholders = List.filled(supportedEntities.length, '?').join(',');

    await store.db.transaction((tx) async {
      // Discard only the old tenant's delivery queue. Operational tables are
      // untouched and a clean full snapshot is rebuilt from their current rows.
      await tx.delete(
        'sync_outbox',
        where: 'entity IN ($placeholders)',
        whereArgs: supportedEntities,
      );
      await tx.delete('lectura_entity_map');
      await tx.delete('lectura_outbox_state');
      await tx.delete('lectura_inbox');
      await tx.delete('lectura_sync_state');

      await tx.insert('lectura_sync_state', {
        'key': 'organization_scope',
        'value': newScope,
      });
      await tx.insert('lectura_sync_state', {
        'key': 'server_cursor',
        'value': '0',
      });
      await tx.insert('lectura_sync_state', {
        'key': 'diagnostic_last_event',
        'value': jsonEncode({
          'at': DateTime.now().toUtc().toIso8601String(),
          'stage': 'primary_organization_rebind',
          'status': 'ok',
          'details': {
            'previous_organization_scope': oldScope,
            'new_organization_id': newScope,
            'previous_server_cursor': oldCursor,
            'business_data_preserved': true,
            'remote_mappings_reset': true,
            'initial_snapshot_requeued': true,
          },
        }),
      });
    });

    await _queueInitialSnapshot(store.db, license, newScope);
    await _normalizeLegacyOutbox(store.db);
    return diagnosticReport(store);
  }

  Future<void> _recordDiagnostic(
    Database db, {
    required String stage,
    required String status,
    Map<String, Object?> details = const <String, Object?>{},
    Object? error,
    StackTrace? stackTrace,
  }) async {
    final event = <String, Object?>{
      'at': DateTime.now().toUtc().toIso8601String(),
      'stage': stage,
      'status': status,
      'details': details,
      if (error != null) 'error': error.toString(),
      if (error is LecturaSyncException) 'http_status': error.statusCode,
      if (error is LecturaSyncException) 'error_code': error.code,
      if (stackTrace != null)
        'stack': stackTrace.toString().split('\n').take(24).join('\n'),
    };
    await db.insert(
      'lectura_sync_state',
      {'key': 'diagnostic_last_event', 'value': jsonEncode(event)},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
  int _liveGeneration = 0;
  Timer? _livePollTimer;
  LecturaSyncClient? _liveClient;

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

  void startLiveSync(LocalStore store) {
    if (_liveEnabled) return;
    _liveEnabled = true;
    final generation = ++_liveGeneration;

    // WebSocket notifications provide low-latency updates, but they are only
    // hints. Poll the durable outbox/change log as a fallback so a missed
    // notification can never leave a branch stale indefinitely.
    _livePollTimer?.cancel();
    _livePollTimer = Timer.periodic(livePollInterval, (_) {
      if (!_liveEnabled || generation != _liveGeneration) return;
      unawaited(_runScheduledSync(store, generation));
    });
    unawaited(_runLiveSync(store, generation));
  }

  Future<void> _runScheduledSync(LocalStore store, int generation) async {
    if (!_liveEnabled || generation != _liveGeneration || _running) return;
    try {
      final result = await syncNow(store);
      if (result.pulled > 0) store.notifyDataChanged();
    } catch (error) {
      await _notifyRevocationIfNeeded(error);
      // syncNow persists transport/pull errors. Do not interrupt local work.
    }
  }

  Future<void> stopLiveSync() async {
    _liveEnabled = false;
    _liveGeneration++;
    _livePollTimer?.cancel();
    _livePollTimer = null;
    final client = _liveClient;
    _liveClient = null;
    await client?.close();
  }

  Future<void> _runLiveSync(LocalStore store, int generation) async {
    var retrySeconds = 2;
    while (_liveEnabled && generation == _liveGeneration) {
      LecturaSyncClient? listener;
      try {
        final license = await _licenseLoader();
        if (license == null || !license.syncAuthorized) {
          await Future.delayed(Duration(seconds: retrySeconds));
          retrySeconds = (retrySeconds * 2).clamp(2, 30);
          continue;
        }
        final listenerClient = _clientFactory(
          baseUrl: _gatewayUrl(license.serverUrl),
          activationToken: license.activationToken,
          installationId: license.installationId,
        );
        listener = listenerClient;
        _liveClient = listenerClient;
        await for (final message in listenerClient.listen()) {
          if (!_liveEnabled || generation != _liveGeneration) break;
          final type = message['type']?.toString() ?? '';
          if (type == 'error') {
            throw LecturaSyncException(
              message['code']?.toString() ?? 'LIVE_AUTHORIZATION_ERROR',
              statusCode: 403,
            );
          }
          if (type != 'noise') continue;

          // A notification is only a hint. The durable change log remains the
          // source of truth, so reconnects and missed socket messages recover.
          for (var attempt = 0; attempt < 3; attempt++) {
            try {
              await syncNow(store);
              break;
            } on StateError catch (error) {
              if (!error.toString().contains('ya está sincronizando') ||
                  attempt == 2) {
                rethrow;
              }
              await Future.delayed(const Duration(milliseconds: 500));
            }
          }
          store.notifyDataChanged();
        }
        retrySeconds = 2;
      } catch (error) {
        await _notifyRevocationIfNeeded(error);
        retrySeconds = (retrySeconds * 2).clamp(2, 30);
      } finally {
        if (identical(_liveClient, listener)) _liveClient = null;
        await listener?.close();
      }
      if (_liveEnabled && generation == _liveGeneration) {
        await Future.delayed(Duration(seconds: retrySeconds));
      }
    }
  }

  Future<LecturaSyncResult> syncNow(LocalStore store) async {
    if (_running) throw StateError('Lectura ya está sincronizando.');
    _running = true;
    LecturaSyncClient? client;
    var pushed = 0;
    var pulled = 0;
    var conflicts = 0;
    var failed = 0;
    var phase = 'start';
    String? expectedOrganizationId;
    try {
      phase = 'load_authorization';
      final license = await _licenseLoader();
      if (license == null || !license.syncAuthorized) {
        throw StateError('La licencia del dispositivo no autoriza la sincronización Lectura.');
      }
      final scope = license.organizationId.isNotEmpty
          ? license.organizationId
          : (license.payload['license_id']?.toString() ?? '');
      expectedOrganizationId = scope;
      await _recordDiagnostic(
        store.db,
        stage: 'authorization_loaded',
        status: 'ok',
        details: {
          'organization_id': license.organizationId,
          'license_id': license.payload['license_id']?.toString(),
          'branch_id': license.branchId,
          'branch_role': license.branchRole,
          'device_id': license.deviceId,
          'device_role': license.deviceRole,
          'installation_id': license.installationId,
          'sync_authorized': license.syncAuthorized,
          'signature_valid': license.signatureValid,
        },
      );
      if (scope.isEmpty) {
        throw StateError('La autorización no contiene un identificador de empresa para Lectura.');
      }
      phase = 'validate_organization_scope';
      await _ensureScope(store.db, scope);
      await _recordDiagnostic(store.db, stage: phase, status: 'ok', details: {'expected_organization_id': scope});
      phase = 'prepare_initial_snapshot';
      await _queueInitialSnapshot(store.db, license, scope);
      await _queueInitialEvidenceSnapshot(store.db, license, scope);
      await _normalizeLegacyOutbox(store.db);
      phase = 'create_gateway_client';
      client = _clientFactory(
        baseUrl: _gatewayUrl(license.serverUrl),
        activationToken: license.activationToken,
        installationId: license.installationId,
      );

      await _recordDiagnostic(store.db, stage: phase, status: 'ok', details: {'gateway_host': Uri.tryParse(_gatewayUrl(license.serverUrl))?.host});
      phase = 'push_outbox';
      final pending = await store.db.query(
        'sync_outbox',
        where: "sync_state='LOCAL_ONLY'",
        orderBy: 'id ASC',
        limit: 100,
      );

      // Collapse several edits of the same record into its latest full snapshot.
      final latestPending = <String, Map<String, Object?>>{};
      for (final row in pending) {
        final entity = row['entity']?.toString() ?? '';
        final localId = row['entity_id']?.toString() ?? '';
        if (!_supported(entity) || localId.isEmpty) continue;
        final key = '${_canonicalEntity(entity)}:$localId';
        final previous = latestPending[key];
        if (previous != null) {
          await store.db.update(
            'sync_outbox',
            {'sync_state': 'OBSOLETE'},
            where: 'id=?',
            whereArgs: [previous['id']],
          );
        }
        latestPending[key] = row;
      }
      final pendingRows = latestPending.values.toList()
        ..sort((a, b) {
          int priority(Map<String, Object?> row) => switch (_canonicalEntity(row['entity']?.toString() ?? '')) {
            'client' => 0,
            'supplier' => 1,
            'inventory_item' => 2,
            'inventory_movement' => 3,
            'service_order' => 4,
            'sale' => 5,
            'purchase' => 5,
            'cash_movement' => 6,
            'cash_cut' => 7,
            'evidence' => 8,
            _ => 9,
          };
          final byEntity = priority(a).compareTo(priority(b));
          return byEntity != 0
              ? byEntity
              : (a['id'] as num).compareTo(b['id'] as num);
        });

      for (final row in pendingRows) {
        try {
          final response = await _pushOutboxRow(store.db, client, row);
          if (response == 'sent') {
            pushed++;
          } else if (response == 'conflict') {
            conflicts++;
          }
        } catch (error, stackTrace) {
          failed++;
          await _recordDiagnostic(
            store.db,
            stage: 'push_outbox',
            status: 'error',
            error: error,
            stackTrace: stackTrace,
            details: {'outbox_id': row['id'], 'entity': row['entity'], 'entity_id': row['entity_id']},
          );
          await _recordOutboxFailure(store.db, (row['id'] as num).toInt(), error);
          await _notifyRevocationIfNeeded(error);
          if (error is LecturaSyncException && error.isAuthorizationRevoked) {
            rethrow;
          }
          break;
        }
      }

      phase = 'pull_changes';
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
            final result = await _applyRemoteChange(store.db, change, client);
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
        } catch (error, stackTrace) {
          failed++;
          await _recordDiagnostic(
            store.db,
            stage: 'pull_changes',
            status: 'error',
            error: error,
            stackTrace: stackTrace,
            details: {'cursor': cursor, 'page': page},
          );
          await _writeSyncError(store.db, error.toString());
          await _notifyRevocationIfNeeded(error);
          if (error is LecturaSyncException && error.isAuthorizationRevoked) {
            rethrow;
          }
          break;
        }
      }

      if (pulled > 0) store.notifyDataChanged();
      final counts = await _counts(store.db);
      await _recordDiagnostic(
        store.db,
        stage: 'sync_completed',
        status: failed > 0 ? 'partial' : 'ok',
        details: {'pushed': pushed, 'pulled': pulled, 'conflicts': conflicts, 'failed': failed, 'cursor': cursor},
      );
      return LecturaSyncResult(
        pushed: pushed,
        pulled: pulled,
        conflicts: conflicts,
        unresolved: counts['unresolved']!,
        unsupportedPending: counts['unsupported']!,
        failed: failed,
        cursor: cursor,
      );
    } catch (error, stackTrace) {
      try {
        final scopeRows = await store.db.query(
          'lectura_sync_state',
          columns: ['value'],
          where: 'key=?',
          whereArgs: ['organization_scope'],
          limit: 1,
        );
        final localOrganizationScope = scopeRows.isEmpty
            ? null
            : scopeRows.first['value']?.toString();
        await _recordDiagnostic(
          store.db,
          stage: phase,
          status: 'error',
          error: error,
          stackTrace: stackTrace,
          details: {
            'sync_running': _running,
            'expected_organization_id': expectedOrganizationId,
            'local_organization_scope': localOrganizationScope,
            'organization_scope_matches': expectedOrganizationId == null || localOrganizationScope == expectedOrganizationId,
          },
        );
        await _writeSyncError(store.db, error.toString());
      } catch (_) {
        // Diagnostics must never hide the original synchronization failure.
      }
      rethrow;
    } finally {
      try {
        await client?.close();
      } finally {
        _running = false;
      }
    }
  }

  String _canonicalEntity(String entity) => switch (entity) {
    'payment' || 'order_part' => 'service_order',
    _ => entity,
  };

  bool _supported(String entity) => const {
    'client',
    'inventory_item',
    'supplier',
    'service_order',
    'payment',
    'order_part',
    'sale',
    'purchase',
    'cash_movement',
    'cash_cut',
    'inventory_movement',
    'evidence',
  }.contains(entity);

  String _entityType(String entity) => switch (_canonicalEntity(entity)) {
    'client' => 'crm.client',
    'supplier' => 'crm.supplier',
    'service_order' => 'service.order',
    'sale' => 'sales.ticket',
    'purchase' => 'purchases.order',
    'cash_movement' => 'cash.movement',
    'cash_cut' => 'cash.cut',
    'inventory_movement' => 'catalog.stock',
    'evidence' => 'service.evidence',
    _ => 'catalog.product',
  };

  Future<String> _pushOutboxRow(
    Database db,
    LecturaSyncClient client,
    Map<String, Object?> row,
  ) async {
    final outboxId = (row['id'] as num).toInt();
    final entity = row['entity'].toString();
    final syncEntity = _canonicalEntity(entity);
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
    Map<String, Object?>? frozenEvidencePayload;
    if (syncEntity == 'evidence' && action == 'upsert') {
      try {
        final stored = jsonDecode(row['payload']?.toString() ?? '{}');
        if (stored is Map && stored['_lectura_snapshot_version'] == 1) {
          final storedPayload = stored['payload'];
          if (storedPayload is Map) {
            frozenEvidencePayload = Map<String, Object?>.from(
              storedPayload.map((key, value) => MapEntry(key.toString(), value)),
            );
          }
        }
      } on FormatException {
        // A fresh outbox row starts with an empty JSON object.
      }
    }
    Map<String, Object?>? payload = action == 'delete'
        ? <String, Object?>{}
        : frozenEvidencePayload ?? await _snapshot(
            db,
            syncEntity,
            localId,
            includeStock: entity == 'inventory_item' && operationName == 'STOCK_ADJUST',
          );
    if (action == 'upsert' && payload == null) {
      await db.update('sync_outbox', {'sync_state': 'OBSOLETE'},
          where: 'id=?', whereArgs: [outboxId]);
      return 'skipped';
    }

    var mappingEntity = syncEntity;
    var mappingLocalId = localId;
    Map<String, Object?>? mapping;
    if (syncEntity == 'inventory_movement') {
      // All movements for a product share one Lectura entity identity. This
      // makes concurrent branch stock deltas contend on the same base sequence.
      final productLocalId =
          (payload?['item_local_id'] as num?)?.toInt();
      if (productLocalId == null) {
        throw StateError('INVENTORY_MOVEMENT_PRODUCT_ID_MISSING');
      }
      mappingEntity = 'inventory_item';
      mappingLocalId = productLocalId;
      mapping = await _findMapping(db, mappingEntity, mappingLocalId);
      if (mapping == null) {
        throw StateError('INVENTORY_PRODUCT_NOT_YET_PUBLISHED');
      }
    } else {
      mapping = action == 'delete'
          ? await _findMapping(db, syncEntity, localId)
          : await _ensureMapping(db, syncEntity, localId);
    }

    final resolvedMapping = mapping;
    if (action == 'delete' && resolvedMapping == null) {
      await db.update('sync_outbox', {'sync_state': 'SYNCED'},
          where: 'id=?', whereArgs: [outboxId]);
      return 'skipped';
    }
    if (resolvedMapping == null) {
      await db.update('sync_outbox', {'sync_state': 'OBSOLETE'},
          where: 'id=?', whereArgs: [outboxId]);
      return 'skipped';
    }

    final operationMetadata = await _ensureOutboxMetadata(
      db,
      outboxId,
      (resolvedMapping['last_sequence'] as num?)?.toInt() ?? 0,
    );

    if (syncEntity == 'evidence' && action == 'upsert') {
      final evidencePayload = Map<String, Object?>.from(payload ?? const {});
      evidencePayload['attachment_id'] = operationMetadata['operation_id'];
      payload = evidencePayload;
      if (frozenEvidencePayload == null) {
        await db.update(
          'sync_outbox',
          {
            'payload': jsonEncode({
              '_lectura_snapshot_version': 1,
              'payload': evidencePayload,
            }),
          },
          where: 'id=?',
          whereArgs: [outboxId],
        );
      }
      if (evidencePayload['has_file'] == true) {
        final evidenceRows = await db.query(
          'evidences',
          columns: ['file_path'],
          where: 'id=?',
          whereArgs: [localId],
          limit: 1,
        );
        final filePath = evidenceRows.isEmpty
            ? ''
            : evidenceRows.first['file_path']?.toString() ?? '';
        final file = filePath.isEmpty ? null : File(filePath);
        if (file == null || !await file.exists()) {
          throw StateError('EVIDENCE_SOURCE_FILE_MISSING');
        }
        final fileSize = await file.length();
        if (fileSize != evidencePayload['file_size']) {
          throw StateError('EVIDENCE_FILE_CHANGED');
        }
        final digest = await sha256.bind(file.openRead()).first;
        if (digest.toString() != evidencePayload['sha256']) {
          throw StateError('EVIDENCE_FILE_CHANGED');
        }
      }
    }

    final response = await client.pushOperation({
      'operation_id': operationMetadata['operation_id'],
      'entity_type': _entityType(syncEntity),
      'entity_id': resolvedMapping['remote_id'],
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
          'entity_type': _entityType(syncEntity),
          'entity_id': resolvedMapping['remote_id'],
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

    if (syncEntity == 'evidence' && action == 'upsert' && payload?['has_file'] == true) {
      final evidenceRows = await db.query(
        'evidences',
        columns: ['file_path'],
        where: 'id=?',
        whereArgs: [localId],
        limit: 1,
      );
      final filePath = evidenceRows.isEmpty
          ? ''
          : evidenceRows.first['file_path']?.toString() ?? '';
      if (filePath.isEmpty) throw StateError('EVIDENCE_SOURCE_FILE_MISSING');
      await client.uploadAttachment(
        operationId: operationMetadata['operation_id'].toString(),
        file: File(filePath),
        expectedSize: (payload?['file_size'] as num).toInt(),
        mimeType: payload?['mime_type']?.toString() ?? 'application/octet-stream',
      );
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
        whereArgs: [mappingEntity, mappingLocalId],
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
    int localId, {
    bool includeStock = false,
  }) async {
    if (entity == 'sale') return _snapshotSale(db, localId);
    if (entity == 'purchase') return _snapshotPurchase(db, localId);
    if (entity == 'cash_movement') return _snapshotCashMovement(db, localId);
    if (entity == 'cash_cut') return _snapshotCashCut(db, localId);
    if (entity == 'inventory_movement') return _snapshotInventoryMovement(db, localId);
    if (entity == 'evidence') return _snapshotEvidence(db, localId);

    if (entity == 'service_order') {
      final orderRows = await db.query(
        'service_orders',
        where: 'id=? AND is_demo=0',
        whereArgs: [localId],
        limit: 1,
      );
      if (orderRows.isEmpty) return null;
      final order = Map<String, Object?>.from(orderRows.first)..remove('id');
      order.remove('client_id');
      order.remove('device_id');

      final clientRows = await db.query(
        'clients',
        where: 'id=?',
        whereArgs: [orderRows.first['client_id']],
        limit: 1,
      );
      if (clientRows.isEmpty) return null;
      final client = Map<String, Object?>.from(clientRows.first)..remove('id');
      client.remove('is_demo');
      final clientMappings = await db.query(
        'lectura_entity_map',
        columns: ['remote_id'],
        where: 'entity=? AND local_id=?',
        whereArgs: ['client', orderRows.first['client_id']],
        limit: 1,
      );

      Map<String, Object?>? device;
      final deviceId = orderRows.first['device_id'];
      if (deviceId != null) {
        final deviceRows = await db.query(
          'devices',
          where: 'id=?',
          whereArgs: [deviceId],
          limit: 1,
        );
        if (deviceRows.isNotEmpty) {
          device = Map<String, Object?>.from(deviceRows.first)..remove('id');
          device.remove('client_id');
        }
      }

      final events = await db.query(
        'order_events', where: 'order_id=?', whereArgs: [localId],
        orderBy: 'id ASC',
      );
      final payments = await db.query(
        'payments', where: 'order_id=?', whereArgs: [localId],
        orderBy: 'id ASC',
      );
      final refunds = await db.query(
        'order_refunds', where: 'order_id=?', whereArgs: [localId],
        orderBy: 'id ASC',
      );
      final parts = await db.rawQuery('''
        SELECT op.description, op.quantity, op.unit_cost, op.unit_price,
               op.line_total, op.created_at, i.sku, i.name item_name
        FROM order_parts op
        LEFT JOIN inventory_items i ON i.id=op.item_id
        WHERE op.order_id=? ORDER BY op.id ASC
      ''', [localId]);
      final warrantyRows = await db.query(
        'warranties', where: 'order_id=?', whereArgs: [localId], limit: 1,
      );
      final cashRows = await db.query(
        'cash_movements',
        where: 'related_order_id=?',
        whereArgs: [localId],
        orderBy: 'id ASC',
      );
      final evidenceRows = await db.query(
        'evidences',
        where: 'order_id=?',
        whereArgs: [localId],
        orderBy: 'id ASC',
      );

      return {
        ...order,
        'client_remote_id': clientMappings.isEmpty
            ? null
            : clientMappings.first['remote_id'],
        'client': client,
        'device': device,
        'events': events.map((row) {
          final value = Map<String, Object?>.from(row)..remove('id');
          value.remove('order_id');
          return value;
        }).toList(),
        'payments': payments.map((row) {
          final value = Map<String, Object?>.from(row)..remove('id');
          value.remove('order_id');
          return value;
        }).toList(),
        'refunds': refunds.map((row) {
          final value = Map<String, Object?>.from(row)..remove('id');
          value.remove('order_id');
          return value;
        }).toList(),
        'parts': parts,
        'warranty': warrantyRows.isEmpty
            ? null
            : (Map<String, Object?>.from(warrantyRows.first)
              ..remove('id')
              ..remove('order_id')),
        'cash_movements': cashRows.map((row) {
          final value = Map<String, Object?>.from(row)..remove('id');
          value.remove('related_order_id');
          return value;
        }).toList(),
        'evidences': evidenceRows.map((row) {
          final filePath = row['file_path']?.toString() ?? '';
          return <String, Object?>{
            'caption': row['caption'] ?? '',
            'kind': row['kind'] ?? 'photo',
            'created_at': row['created_at'],
            'file_name': filePath.split(RegExp(r'[/\\]')).last,
            'has_file': filePath.isNotEmpty && File(filePath).existsSync(),
          };
        }).toList(),
      };
    }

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
    if (entity == 'inventory_item') {
      final mapping = await _findMapping(db, entity, localId);
      if (mapping != null && !includeStock) result.remove('stock');
    }
    return result;
  }

  Future<String?> _remoteIdFor(
    Database db,
    String entity,
    Object? localId,
  ) async {
    if (localId == null) return null;
    final rows = await db.query(
      'lectura_entity_map',
      columns: ['remote_id'],
      where: 'entity=? AND local_id=?',
      whereArgs: [entity, localId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['remote_id']?.toString();
  }

  Future<Map<String, Object?>?> _snapshotSale(Database db, int saleId) async {
    final rows = await db.query('sales', where: 'id=?', whereArgs: [saleId], limit: 1);
    if (rows.isEmpty) return null;
    final sale = Map<String, Object?>.from(rows.first)..remove('id');
    sale.remove('client_id');
    final clientId = rows.first['client_id'];
    final clients = clientId == null
        ? <Map<String, Object?>>[]
        : await db.query('clients', where: 'id=?', whereArgs: [clientId], limit: 1);
    Map<String, Object?>? client;
    if (clients.isNotEmpty) {
      client = Map<String, Object?>.from(clients.first)..remove('id');
      client.remove('is_demo');
    }
    final itemRows = await db.rawQuery('''
      SELECT si.*, i.sku, i.name item_name
      FROM sale_items si LEFT JOIN inventory_items i ON i.id=si.item_id
      WHERE si.sale_id=? ORDER BY si.id ASC
    ''', [saleId]);
    final itemIndexes = <int, int>{};
    final items = <Map<String, Object?>>[];
    for (var index = 0; index < itemRows.length; index++) {
      final row = Map<String, Object?>.from(itemRows[index]);
      final id = row.remove('id');
      row.remove('sale_id');
      row.remove('item_id');
      if (id is int) itemIndexes[id] = index;
      items.add(row);
    }
    final payments = await db.query('sale_payments', where: 'sale_id=?', whereArgs: [saleId], orderBy: 'id ASC');
    final returnRows = await db.query('sale_returns', where: 'sale_id=?', whereArgs: [saleId], orderBy: 'id ASC');
    final returns = <Map<String, Object?>>[];
    for (final returnRow in returnRows) {
      final returnId = returnRow['id'];
      final value = Map<String, Object?>.from(returnRow)..remove('id');
      value.remove('sale_id');
      final rawItems = await db.query('sale_return_items', where: 'return_id=?', whereArgs: [returnId], orderBy: 'id ASC');
      value['items'] = rawItems.map((item) => <String, Object?>{
        'sale_item_index': itemIndexes[item['sale_item_id']] ?? -1,
        'quantity': item['quantity'],
        'amount': item['amount'],
      }).toList();
      returns.add(value);
    }
    final cash = await db.query('cash_movements', where: 'related_sale_id=?', whereArgs: [saleId], orderBy: 'id ASC');
    return {
      ...sale,
      'client_remote_id': await _remoteIdFor(db, 'client', clientId),
      'client': client,
      'items': items,
      'payments': payments.map((row) {
        final value = Map<String, Object?>.from(row)..remove('id');
        value.remove('sale_id');
        return value;
      }).toList(),
      'returns': returns,
      'cash_movements': cash.map((row) {
        final value = Map<String, Object?>.from(row)..remove('id');
        value.remove('related_sale_id');
        return value;
      }).toList(),
    };
  }

  Future<Map<String, Object?>?> _snapshotPurchase(Database db, int purchaseId) async {
    final rows = await db.query('purchases', where: 'id=?', whereArgs: [purchaseId], limit: 1);
    if (rows.isEmpty) return null;
    final purchase = Map<String, Object?>.from(rows.first)..remove('id');
    purchase.remove('supplier_id');
    final supplierId = rows.first['supplier_id'];
    final suppliers = await db.query('suppliers', where: 'id=?', whereArgs: [supplierId], limit: 1);
    final supplier = suppliers.isEmpty ? null : (Map<String, Object?>.from(suppliers.first)..remove('id'));
    final itemRows = await db.rawQuery('''
      SELECT pi.*, i.sku, i.name item_name
      FROM purchase_items pi LEFT JOIN inventory_items i ON i.id=pi.item_id
      WHERE pi.purchase_id=? ORDER BY pi.id ASC
    ''', [purchaseId]);
    final itemIndexes = <int, int>{};
    final items = <Map<String, Object?>>[];
    for (var index = 0; index < itemRows.length; index++) {
      final row = Map<String, Object?>.from(itemRows[index]);
      final id = row.remove('id');
      row.remove('purchase_id');
      row.remove('item_id');
      if (id is int) itemIndexes[id] = index;
      items.add(row);
    }
    final payments = await db.query('purchase_payments', where: 'purchase_id=?', whereArgs: [purchaseId], orderBy: 'id ASC');
    final returnRows = await db.query('purchase_returns', where: 'purchase_id=?', whereArgs: [purchaseId], orderBy: 'id ASC');
    final returns = <Map<String, Object?>>[];
    for (final returnRow in returnRows) {
      final returnId = returnRow['id'];
      final value = Map<String, Object?>.from(returnRow)..remove('id');
      value.remove('purchase_id');
      final rawItems = await db.query('purchase_return_items', where: 'return_id=?', whereArgs: [returnId], orderBy: 'id ASC');
      value['items'] = rawItems.map((item) => <String, Object?>{
        'purchase_item_index': itemIndexes[item['purchase_item_id']] ?? -1,
        'sku': item['item_id'] == null ? null : null,
        'quantity': item['quantity'],
        'unit_cost': item['unit_cost'],
        'line_total': item['line_total'],
      }).toList();
      returns.add(value);
    }
    final cash = await db.query(
      'cash_movements',
      where: 'concept LIKE ?',
      whereArgs: ['%${rows.first['folio']}%'],
      orderBy: 'id ASC',
    );
    return {
      ...purchase,
      'supplier_remote_id': await _remoteIdFor(db, 'supplier', supplierId),
      'supplier': supplier,
      'items': items,
      'payments': payments.map((row) {
        final value = Map<String, Object?>.from(row)..remove('id');
        value.remove('purchase_id');
        return value;
      }).toList(),
      'returns': returns,
      'cash_movements': cash.map((row) {
        final value = Map<String, Object?>.from(row)..remove('id');
        value.remove('related_order_id');
        value.remove('related_sale_id');
        return value;
      }).toList(),
    };
  }

  Future<Map<String, Object?>?> _snapshotCashMovement(Database db, int movementId) async {
    final rows = await db.query('cash_movements', where: 'id=?', whereArgs: [movementId], limit: 1);
    if (rows.isEmpty) return null;
    final value = Map<String, Object?>.from(rows.first)..remove('id');
    final orderId = value.remove('related_order_id');
    final saleId = value.remove('related_sale_id');
    value['order_remote_id'] = await _remoteIdFor(db, 'service_order', orderId);
    value['sale_remote_id'] = await _remoteIdFor(db, 'sale', saleId);
    return value;
  }

  Future<Map<String, Object?>?> _snapshotCashCut(Database db, int cashCutId) async {
    final rows = await db.query('cash_cuts', where: 'id=?', whereArgs: [cashCutId], limit: 1);
    if (rows.isEmpty) return null;
    return Map<String, Object?>.from(rows.first)..remove('id');
  }

  Future<Map<String, Object?>?> _snapshotInventoryMovement(Database db, int movementId) async {
    final rows = await db.rawQuery('''
      SELECT m.*, i.sku, i.name item_name
      FROM inventory_movements m JOIN inventory_items i ON i.id=m.item_id
      WHERE m.id=? LIMIT 1
    ''', [movementId]);
    if (rows.isEmpty) return null;
    final movement = rows.first;
    final productLocalId = (movement['item_id'] as num).toInt();
    final productMapping = await _findMapping(db, 'inventory_item', productLocalId);
    if (productMapping == null) {
      throw StateError('INVENTORY_PRODUCT_NOT_YET_PUBLISHED');
    }
    final value = Map<String, Object?>.from(movement)..remove('id');
    value.remove('item_id');
    value.remove('related_order_id');
    value['item_local_id'] = productLocalId;
    value['product_remote_id'] = productMapping['remote_id'];
    return value;
  }

  Future<Map<String, Object?>?> _snapshotEvidence(Database db, int evidenceId) async {
    final rows = await db.query(
      'evidences',
      where: 'id=?',
      whereArgs: [evidenceId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final filePath = row['file_path']?.toString() ?? '';
    final file = filePath.isEmpty ? null : File(filePath);
    final hasFile = file != null && await file.exists();
    final payload = <String, Object?>{
      'order_remote_id': await _remoteIdFor(db, 'service_order', row['order_id']),
      'caption': row['caption'] ?? '',
      'kind': row['kind'] ?? 'photo',
      'created_at': row['created_at'],
      'file_name': file == null ? '' : p.basename(filePath),
      'has_file': hasFile,
    };
    if (!hasFile || file == null) return payload;

    final size = await file.length();
    if (size < 1 || size > 20 * 1024 * 1024) {
      throw StateError('EVIDENCE_FILE_SIZE_OUT_OF_RANGE');
    }
    final extension = p.extension(filePath).toLowerCase();
    final mimeType = switch (extension) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.pdf' => 'application/pdf',
      _ => 'application/octet-stream',
    };
    final digest = await sha256.bind(file.openRead()).first;
    return {
      ...payload,
      'mime_type': mimeType,
      'file_size': size,
      'sha256': digest.toString(),
    };
  }

  Future<void> _normalizeLegacyOutbox(Database db) async {
    final legacyRows = await db.query(
      'sync_outbox',
      where: "sync_state='LOCAL_ONLY' AND entity IN ('sale_return','purchase_return','evidence')",
      orderBy: 'id ASC',
      limit: 500,
    );
    if (legacyRows.isEmpty) return;

    await db.transaction((tx) async {
      for (final row in legacyRows) {
        final payloadRaw = row['payload']?.toString() ?? '{}';
        Map<String, Object?> payload;
        try {
          final decoded = jsonDecode(payloadRaw);
          payload = decoded is Map
              ? Map<String, Object?>.from(
                  decoded.map((key, value) => MapEntry(key.toString(), value)),
                )
              : <String, Object?>{};
        } on FormatException {
          payload = <String, Object?>{};
        }

        final legacyEntity = row['entity']?.toString() ?? '';
        final parentEntity = switch (legacyEntity) {
          'sale_return' => 'sale',
          'purchase_return' => 'purchase',
          'evidence' => 'service_order',
          _ => '',
        };
        final parentIdValue = switch (legacyEntity) {
          'sale_return' => payload['sale_id'],
          'purchase_return' => payload['purchase_id'],
          'evidence' => payload['order_id'],
          _ => null,
        };
        final parentId = parentIdValue is num
            ? parentIdValue.toInt()
            : int.tryParse(parentIdValue?.toString() ?? '');
        if (parentEntity.isNotEmpty && parentId != null && parentId > 0) {
          final pendingParent = await tx.query(
            'sync_outbox',
            columns: ['id'],
            where: "entity=? AND entity_id=? AND sync_state='LOCAL_ONLY'",
            whereArgs: [parentEntity, parentId],
            limit: 1,
          );
          if (pendingParent.isEmpty) {
            await tx.insert('sync_outbox', {
              'entity': parentEntity,
              'entity_id': parentId,
              'operation': 'UPDATE',
              'payload': '{}',
              'created_at': row['created_at'] ??
                  DateTime.now().toUtc().toIso8601String(),
              'sync_state': 'LOCAL_ONLY',
            });
          }
        }
        await tx.update(
          'sync_outbox',
          {'sync_state': 'OBSOLETE'},
          where: 'id=?',
          whereArgs: [row['id']],
        );
      }
    });
  }

  Future<void> _queueInitialSnapshot(
    Database db,
    MultibranchLicenseState license,
    String scope,
  ) async {
    if (!license.isPrimaryDevice) return;

    const markerKey = 'initial_snapshot_v2';
    final marker = await db.query(
      'lectura_sync_state',
      columns: ['value'],
      where: 'key=?',
      whereArgs: [markerKey],
      limit: 1,
    );
    if (marker.isNotEmpty && marker.first['value'] == scope) return;

    await db.transaction((tx) async {
      Future<void> enqueue(
        String entity,
        String table,
        String where,
        List<Object?> args, {
        bool refreshMapped = false,
      }) async {
        final rows = await tx.query(table, columns: ['id'], where: where, whereArgs: args);
        for (final row in rows) {
          final id = (row['id'] as num).toInt();
          final mapped = await tx.query(
            'lectura_entity_map',
            columns: ['local_id'],
            where: 'entity=? AND local_id=?',
            whereArgs: [entity, id],
            limit: 1,
          );
          if (mapped.isNotEmpty && !refreshMapped) continue;
          final pending = await tx.query(
            'sync_outbox',
            columns: ['id'],
            where: "entity=? AND entity_id=? AND sync_state IN ('LOCAL_ONLY','CONFLICT')",
            whereArgs: [entity, id],
            limit: 1,
          );
          if (pending.isNotEmpty) continue;
          await tx.insert('sync_outbox', {
            'entity': entity,
            'entity_id': id,
            'operation': mapped.isNotEmpty ? 'UPDATE' : 'CREATE',
            'payload': '{}',
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'sync_state': 'LOCAL_ONLY',
          });
        }
      }

      // Dependencies are inserted first so service orders can reference clients.
      await enqueue('client', 'clients', 'COALESCE(is_demo,0)=0', []);
      await enqueue('supplier', 'suppliers', '1=1', []);
      // Catalog snapshots carry the current stock balance. Historical
      // inventory movements are not replayed on tenant rebind because they are
      // deltas and would be applied twice; only new movements are sent later.
      await enqueue('inventory_item', 'inventory_items', 'COALESCE(is_demo,0)=0', []);
      await enqueue(
        'service_order',
        'service_orders',
        'COALESCE(is_demo,0)=0',
        [],
        refreshMapped: true,
      );
      await enqueue('evidence', 'evidences', '1=1', []);
      await enqueue('sale', 'sales', '1=1', []);
      await enqueue('purchase', 'purchases', '1=1', []);
      await enqueue('cash_cut', 'cash_cuts', '1=1', []);
      await enqueue(
        'cash_movement',
        'cash_movements',
        "related_order_id IS NULL AND related_sale_id IS NULL "
            "AND concept NOT LIKE 'Pago de compra %' "
            "AND concept NOT LIKE 'Abono a compra %' "
            "AND concept NOT LIKE 'Reembolso de proveedor %'",
        [],
      );
      // Legacy return rows are now represented by the complete parent sale /
      // purchase snapshot. Retire their old unsupported child outbox entries.
      await tx.update(
        'sync_outbox',
        {'sync_state': 'OBSOLETE'},
        where: "entity IN ('sale_return','purchase_return') AND sync_state='LOCAL_ONLY'",
      );
      await tx.insert(
        'lectura_sync_state',
        {'key': markerKey, 'value': scope},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }
  Future<void> _queueInitialEvidenceSnapshot(
    Database db,
    MultibranchLicenseState license,
    String scope,
  ) async {
    if (!license.isPrimaryDevice) return;
    const markerKey = 'initial_evidence_snapshot_v1';
    final marker = await db.query(
      'lectura_sync_state',
      columns: ['value'],
      where: 'key=?',
      whereArgs: [markerKey],
      limit: 1,
    );
    if (marker.isNotEmpty && marker.first['value'] == scope) return;

    await db.transaction((tx) async {
      final rows = await tx.query('evidences', columns: ['id'], orderBy: 'id ASC');
      for (final row in rows) {
        final id = (row['id'] as num).toInt();
        final mapped = await tx.query(
          'lectura_entity_map',
          columns: ['local_id'],
          where: 'entity=? AND local_id=?',
          whereArgs: ['evidence', id],
          limit: 1,
        );
        final pending = await tx.query(
          'sync_outbox',
          columns: ['id'],
          where: "entity='evidence' AND entity_id=? AND sync_state IN ('LOCAL_ONLY','CONFLICT')",
          whereArgs: [id],
          limit: 1,
        );
        if (mapped.isNotEmpty || pending.isNotEmpty) continue;
        await tx.insert('sync_outbox', {
          'entity': 'evidence',
          'entity_id': id,
          'operation': 'CREATE',
          'payload': '{}',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'sync_state': 'LOCAL_ONLY',
        });
      }
      await tx.insert(
        'lectura_sync_state',
        {'key': markerKey, 'value': scope},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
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
    LecturaSyncClient client,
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
    if (entityType == 'service.order') {
      return _applyRemoteOrderChange(db, change);
    }
    if (const {
      'sales.ticket',
      'purchases.order',
      'inventory.movement',
      'catalog.stock',
      'cash.movement',
      'cash.cut',
      'service.evidence',
    }.contains(entityType)) {
      return _applyRemoteAggregateChange(db, change, client);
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
            final matches = await tx.query(
              'clients',
              columns: ['id'],
              where: "name=? AND COALESCE(phone,'')=?",
              whereArgs: [name, data['phone']?.toString() ?? ''],
              limit: 1,
            );
            final matchedId = matches.isEmpty
                ? null
                : (matches.first['id'] as num).toInt();
            if (matchedId != null) {
              final pendingLocal = await tx.query(
                'sync_outbox',
                columns: ['id'],
                where: "entity='client' AND entity_id=? AND sync_state IN ('LOCAL_ONLY','CONFLICT')",
                whereArgs: [matchedId],
                limit: 1,
              );
              if (pendingLocal.isNotEmpty) {
                throw StateError('LOCAL_PENDING_CHANGE');
              }
              await tx.update('clients', values,
                  where: 'id=?', whereArgs: [matchedId]);
              await tx.insert('lectura_entity_map', {
                'entity': entity,
                'local_id': matchedId,
                'remote_id': remoteId,
                'last_sequence': sequence,
              });
            } else {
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
            }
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
          var productLocalId = localId;
          if (productLocalId == null && sku != null && sku.isNotEmpty) {
            final duplicate = await tx.query(
              'inventory_items',
              columns: ['id'],
              where: 'sku=?',
              whereArgs: [sku],
              limit: 1,
            );
            if (duplicate.isNotEmpty) {
              productLocalId = (duplicate.first['id'] as num).toInt();
              final pendingLocal = await tx.query(
                'sync_outbox',
                columns: ['id'],
                where: "entity='inventory_item' AND entity_id=? AND sync_state IN ('LOCAL_ONLY','CONFLICT')",
                whereArgs: [productLocalId],
                limit: 1,
              );
              if (pendingLocal.isNotEmpty) {
                throw StateError('LOCAL_PENDING_CHANGE');
              }
            }
          }
          final values = <String, Object?>{
            'sku': sku,
            'barcode': data['barcode'] ?? '',
            'name': name,
            'category': data['category'] ?? 'General',
            if (data.containsKey('stock'))
              'stock': (data['stock'] as num?)?.toDouble() ?? 0,
            'min_stock': (data['min_stock'] as num?)?.toDouble() ?? 0,
            'cost': (data['cost'] as num?)?.toDouble() ?? 0,
            'price': (data['price'] as num?)?.toDouble() ?? 0,
            'location': data['location'] ?? '',
            'updated_at': data['updated_at'] ?? DateTime.now().toIso8601String(),
          };
          if (productLocalId == null) {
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
            await tx.update('inventory_items', values,
                where: 'id=?', whereArgs: [productLocalId]);
            await tx.insert('lectura_entity_map', {
              'entity': entity,
              'local_id': productLocalId,
              'remote_id': remoteId,
              'last_sequence': sequence,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
      });
      return 'applied';
    } catch (error) {
      await _saveInbox(db, change, error.toString());
      return 'unresolved';
    }
  }

  Future<String> _applyRemoteOrderChange(
    Database db,
    Map<String, Object?> change,
  ) async {
    final sequenceValue = change['sequence'];
    final remoteId = change['entity_id']?.toString() ?? '';
    final operationId = change['operation_id']?.toString() ?? '';
    final action = change['action']?.toString() ?? '';
    final payload = change['payload'];
    if (sequenceValue is! num || sequenceValue <= 0 ||
        remoteId.isEmpty || operationId.isEmpty ||
        (action != 'upsert' && action != 'delete') ||
        (action == 'upsert' && payload is! Map)) {
      throw const LecturaSyncException('INVALID_SERVICE_ORDER_CHANGE');
    }
    final sequence = sequenceValue.toInt();
    final mapped = await db.query(
      'lectura_entity_map',
      where: 'entity=? AND remote_id=?',
      whereArgs: ['service_order', remoteId],
      limit: 1,
    );
    final localOrderId = mapped.isEmpty
        ? null
        : (mapped.first['local_id'] as num).toInt();

    if (change['conflict'] == true) {
      await _saveInbox(db, change, 'SERVER_CONFLICT');
      return 'conflict';
    }
    if (localOrderId != null) {
      final pending = await db.query(
        'sync_outbox',
        columns: ['id'],
        where: "entity IN ('service_order','payment','order_part') AND entity_id=? AND sync_state IN ('LOCAL_ONLY','CONFLICT')",
        whereArgs: [localOrderId],
        limit: 1,
      );
      if (pending.isNotEmpty) {
        await _saveInbox(db, change, 'LOCAL_PENDING_CHANGE');
        return 'unresolved';
      }
    }

    try {
      if (action == 'delete') {
        if (localOrderId != null) {
          await db.transaction((tx) async {
            await tx.delete('order_refunds', where: 'order_id=?', whereArgs: [localOrderId]);
            await tx.delete('warranties', where: 'order_id=?', whereArgs: [localOrderId]);
            await tx.delete('whatsapp_events', where: 'order_id=?', whereArgs: [localOrderId]);
            await tx.delete('payments', where: 'order_id=?', whereArgs: [localOrderId]);
            await tx.delete('cash_movements', where: 'related_order_id=?', whereArgs: [localOrderId]);
            await tx.delete('order_events', where: 'order_id=?', whereArgs: [localOrderId]);
            await tx.delete('evidences', where: 'order_id=?', whereArgs: [localOrderId]);
            await tx.delete('service_orders', where: 'id=?', whereArgs: [localOrderId]);
            await tx.delete('lectura_entity_map',
              where: 'entity=? AND local_id=?',
              whereArgs: ['service_order', localOrderId]);
          });
        }
        return 'applied';
      }

      final data = Map<String, Object?>.from(
        (payload as Map).map((key, value) => MapEntry(key.toString(), value)),
      );
      final clientDataRaw = data['client'];
      if (clientDataRaw is! Map) throw StateError('REMOTE_ORDER_WITHOUT_CLIENT');
      final clientData = Map<String, Object?>.from(
        clientDataRaw.map((key, value) => MapEntry(key.toString(), value)),
      );
      final clientName = clientData['name']?.toString().trim() ?? '';
      if (clientName.isEmpty) throw StateError('INVALID_REMOTE_ORDER_CLIENT');

      await db.transaction((tx) async {
        final clientRemoteId = data['client_remote_id']?.toString() ?? '';
        int? clientId;
        if (clientRemoteId.isNotEmpty) {
          final clientMap = await tx.query(
            'lectura_entity_map',
            columns: ['local_id'],
            where: 'entity=? AND remote_id=?',
            whereArgs: ['client', clientRemoteId],
            limit: 1,
          );
          if (clientMap.isNotEmpty) {
            clientId = (clientMap.first['local_id'] as num).toInt();
          }
        }
        if (clientId == null) {
          final name = clientData['name']?.toString() ?? '';
          final phone = clientData['phone']?.toString() ?? '';
          final candidates = await tx.query(
            'clients',
            columns: ['id'],
            where: "name=? AND COALESCE(phone,'')=?",
            whereArgs: [name, phone],
            limit: 1,
          );
          if (candidates.isNotEmpty) clientId = (candidates.first['id'] as num).toInt();
        }
        final clientValues = <String, Object?>{
          'name': clientData['name'],
          'phone': clientData['phone'] ?? '',
          'whatsapp': clientData['whatsapp'] ?? '',
          'email': clientData['email'] ?? '',
          'address': clientData['address'] ?? '',
          'notes': clientData['notes'] ?? '',
          'updated_at': clientData['updated_at'] ??
              DateTime.now().toUtc().toIso8601String(),
        };
        if (clientId == null) {
          clientId = await tx.insert('clients', {
            ...clientValues,
            'created_at': clientData['created_at'] ?? clientValues['updated_at'],
            'is_demo': 0,
          });
        } else if (clientRemoteId.isEmpty) {
          // Without a client mapping the order snapshot is the only known
          // source for this record. Once mapped, crm.client owns later edits.
          await tx.update('clients', clientValues,
              where: 'id=?', whereArgs: [clientId]);
        }
        if (clientRemoteId.isNotEmpty) {
          await tx.insert('lectura_entity_map', {
            'entity': 'client',
            'local_id': clientId,
            'remote_id': clientRemoteId,
            'last_sequence': sequence,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }

        final deviceDataRaw = data['device'];
        final deviceData = deviceDataRaw is Map
            ? Map<String, Object?>.from(
                deviceDataRaw.map((key, value) => MapEntry(key.toString(), value)),
              )
            : <String, Object?>{};
        int? deviceId;
        if (localOrderId != null) {
          final oldOrder = await tx.query(
            'service_orders',
            columns: ['device_id'],
            where: 'id=?',
            whereArgs: [localOrderId],
            limit: 1,
          );
          if (oldOrder.isNotEmpty && oldOrder.first['device_id'] != null) {
            deviceId = (oldOrder.first['device_id'] as num).toInt();
          }
        }
        if (deviceData.isNotEmpty) {
          final deviceValues = <String, Object?>{
            'client_id': clientId,
            'brand': deviceData['brand'] ?? '',
            'model': deviceData['model'] ?? '',
            'color': deviceData['color'] ?? '',
            'imei': deviceData['imei'] ?? '',
            'serial': deviceData['serial'] ?? '',
            'accessories': deviceData['accessories'] ?? '',
            'condition_note': deviceData['condition_note'] ?? '',
            'notes': deviceData['notes'] ?? '',
          };
          if (deviceId == null) {
            deviceId = await tx.insert('devices', {
              ...deviceValues,
              'created_at': deviceData['created_at'] ??
                  DateTime.now().toUtc().toIso8601String(),
            });
          } else {
            await tx.update('devices', deviceValues,
                where: 'id=?', whereArgs: [deviceId]);
          }
        }

        final rawFolio = data['folio']?.toString().trim() ?? '';
        if (rawFolio.isEmpty) throw StateError('INVALID_REMOTE_ORDER_FOLIO');
        var localFolio = rawFolio;
        final folioRows = await tx.query(
          'service_orders',
          columns: ['id'],
          where: 'folio=?',
          whereArgs: [localFolio],
          limit: 1,
        );
        if (localOrderId == null && folioRows.isNotEmpty) {
          localFolio = '$rawFolio-${remoteId.substring(0, remoteId.length < 6 ? remoteId.length : 6)}';
        }
        final orderValues = <String, Object?>{
          'folio': localFolio,
          'client_id': clientId,
          'device_id': deviceId,
          'status': data['status'] ?? 'RECIBIDO',
          'failure_description': data['failure_description'] ?? '',
          'diagnosis': data['diagnosis'] ?? '',
          'technician': data['technician'] ?? '',
          'received_at': data['received_at'] ??
              DateTime.now().toUtc().toIso8601String(),
          'estimated_delivery_at': data['estimated_delivery_at'],
          'delivered_at': data['delivered_at'],
          'labor': (data['labor'] as num?)?.toDouble() ?? 0,
          'parts_total': (data['parts_total'] as num?)?.toDouble() ?? 0,
          'discount': (data['discount'] as num?)?.toDouble() ?? 0,
          'total': (data['total'] as num?)?.toDouble() ?? 0,
          'paid': (data['paid'] as num?)?.toDouble() ?? 0,
          'deposit': (data['deposit'] as num?)?.toDouble() ?? 0,
          'refunded_total': (data['refunded_total'] as num?)?.toDouble() ?? 0,
          'warranty_days': (data['warranty_days'] as num?)?.toInt() ?? 30,
          'notes': data['notes'] ?? '',
          'authorization_status': data['authorization_status'] ?? 'PENDING',
          'authorized_at': data['authorized_at'],
          'authorized_by': data['authorized_by'] ?? '',
          'authorization_method': data['authorization_method'] ?? '',
          'authorization_note': data['authorization_note'] ?? '',
          'is_demo': 0,
        };
        int orderId;
        if (localOrderId == null) {
          orderId = await tx.insert('service_orders', orderValues);
          await tx.insert('lectura_entity_map', {
            'entity': 'service_order',
            'local_id': orderId,
            'remote_id': remoteId,
            'last_sequence': sequence,
          });
        } else {
          orderId = localOrderId;
          await tx.update('service_orders', orderValues,
              where: 'id=?', whereArgs: [orderId]);
          await tx.update(
            'lectura_entity_map',
            {'last_sequence': sequence},
            where: 'entity=? AND local_id=?',
            whereArgs: ['service_order', orderId],
          );
        }

        await tx.delete('payments', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('order_refunds', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('order_events', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('order_parts', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('warranties', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('cash_movements', where: 'related_order_id=?', whereArgs: [orderId]);
        final rawEvents = data['events'];
        if (rawEvents is List) {
          for (final raw in rawEvents) {
            if (raw is! Map) continue;
            final event = Map<String, Object?>.from(
              raw.map((key, value) => MapEntry(key.toString(), value)),
            );
            await tx.insert('order_events', {
              ...event,
              'order_id': orderId,
              'actor': event['actor'] ?? 'Sucursal',
            });
          }
        }
        final hasExplicitCashMovements = data['cash_movements'] is List;
        final rawPayments = data['payments'];
        if (rawPayments is List) {
          for (final raw in rawPayments) {
            if (raw is! Map) continue;
            final payment = Map<String, Object?>.from(
              raw.map((key, value) => MapEntry(key.toString(), value)),
            );
            await tx.insert('payments', {
              ...payment,
              'order_id': orderId,
            });
            if (!hasExplicitCashMovements) {
              await tx.insert('cash_movements', {
                'movement_type': 'IN',
                'amount': (payment['amount'] as num?)?.toDouble() ?? 0,
                'concept': 'Pago de reparación $localFolio',
                'reference': payment['reference'] ?? payment['method'] ?? '',
                'payment_method': payment['method'] ?? 'EFECTIVO',
                'related_order_id': orderId,
                'created_at': payment['created_at'] ??
                    DateTime.now().toUtc().toIso8601String(),
              });
            }
          }
        }
        final rawRefunds = data['refunds'];
        if (rawRefunds is List) {
          for (final raw in rawRefunds) {
            if (raw is! Map) continue;
            final refund = Map<String, Object?>.from(
              raw.map((key, value) => MapEntry(key.toString(), value)),
            );
            await tx.insert('order_refunds', {
              ...refund,
              'order_id': orderId,
            });
            if (!hasExplicitCashMovements) {
              await tx.insert('cash_movements', {
                'movement_type': 'OUT',
                'amount': (refund['amount'] as num?)?.toDouble() ?? 0,
                'concept': 'Reembolso de orden $localFolio',
                'reference': refund['method'] ?? '',
                'payment_method': refund['method'] ?? 'EFECTIVO',
                'related_order_id': orderId,
                'created_at': refund['created_at'] ??
                    DateTime.now().toUtc().toIso8601String(),
              });
            }
          }
        }
        if (data['cash_movements'] is List) {
          for (final raw in data['cash_movements'] as List) {
            if (raw is! Map) continue;
            final movement = Map<String, Object?>.from(
              raw.map((key, value) => MapEntry(key.toString(), value)),
            );
            await tx.insert('cash_movements', {
              ...movement,
              'related_order_id': orderId,
              'related_sale_id': null,
            });
          }
        }
        final rawParts = data['parts'];
        if (rawParts is List) {
          for (final raw in rawParts) {
            if (raw is! Map) continue;
            final part = Map<String, Object?>.from(
              raw.map((key, value) => MapEntry(key.toString(), value)),
            );
            final sku = part['sku']?.toString() ?? '';
            final itemName = part['item_name']?.toString() ??
                part['description']?.toString() ?? '';
            final inventory = sku.isNotEmpty
                ? await tx.query('inventory_items', where: 'sku=?',
                    whereArgs: [sku], limit: 1)
                : await tx.query('inventory_items', where: 'name=?',
                    whereArgs: [itemName], limit: 1);
            if (inventory.isEmpty) {
              throw StateError('ORDER_PART_INVENTORY_ITEM_MISSING');
            }
            await tx.insert('order_parts', {
              'order_id': orderId,
              'item_id': inventory.first['id'],
              'description': part['description'] ?? itemName,
              'quantity': part['quantity'] ?? 0,
              'unit_cost': part['unit_cost'] ?? 0,
              'unit_price': part['unit_price'] ?? 0,
              'line_total': part['line_total'] ?? 0,
              'created_at': part['created_at'] ??
                  DateTime.now().toUtc().toIso8601String(),
            });
          }
        }
        final warrantyRaw = data['warranty'];
        if (warrantyRaw is Map) {
          final warranty = Map<String, Object?>.from(
            warrantyRaw.map((key, value) => MapEntry(key.toString(), value)),
          );
          await tx.insert('warranties', {
            ...warranty,
            'order_id': orderId,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        final rawEvidence = data['evidences'];
        if (rawEvidence is List) {
          for (final raw in rawEvidence) {
            if (raw is! Map) continue;
            final evidence = Map<String, Object?>.from(
              raw.map((key, value) => MapEntry(key.toString(), value)),
            );
            final caption = evidence['caption']?.toString() ?? '';
            final createdAt = evidence['created_at']?.toString() ??
                DateTime.now().toUtc().toIso8601String();
            final existingEvidence = await tx.query(
              'evidences',
              columns: ['id'],
              where: 'order_id=? AND caption=? AND created_at=?',
              whereArgs: [orderId, caption, createdAt],
              limit: 1,
            );
            if (existingEvidence.isNotEmpty) continue;
            final fileName = evidence['file_name']?.toString() ?? '';
            await tx.insert('evidences', {
              'order_id': orderId,
              'file_path': '',
              'caption': fileName.isEmpty
                  ? caption
                  : '$caption · Archivo pendiente de transferir: $fileName',
              'kind': evidence['kind'] ?? 'photo',
              'created_at': createdAt,
            });
          }
        }
      });
      return 'applied';
    } catch (error) {
      await _saveInbox(db, change, error.toString());
      return 'unresolved';
    }
  }

  Future<String> _applyRemoteAggregateChange(
    Database db,
    Map<String, Object?> change,
    LecturaSyncClient client,
  ) async {
    final sequenceValue = change['sequence'];
    final entityType = change['entity_type']?.toString() ?? '';
    final remoteId = change['entity_id']?.toString() ?? '';
    final action = change['action']?.toString() ?? '';
    final payload = change['payload'];
    final sequence = sequenceValue is num ? sequenceValue.toInt() : 0;
    final entity = switch (entityType) {
      'sales.ticket' => 'sale',
      'purchases.order' => 'purchase',
      'inventory.movement' || 'catalog.stock' => 'inventory_movement',
      'cash.movement' => 'cash_movement',
      'cash.cut' => 'cash_cut',
      'service.evidence' => 'evidence',
      _ => '',
    };
    if (sequence <= 0 || remoteId.isEmpty || entity.isEmpty ||
        action != 'upsert' || payload is! Map) {
      await _saveInbox(db, change, 'INVALID_AGGREGATE_CHANGE');
      return 'unresolved';
    }
    if (change['conflict'] == true) {
      await _saveInbox(db, change, 'SERVER_CONFLICT');
      return 'conflict';
    }

    final mappingEntity = entity == 'inventory_movement'
        ? 'inventory_item'
        : entity;
    final mappings = await db.query(
      'lectura_entity_map',
      columns: ['local_id'],
      where: 'entity=? AND remote_id=?',
      whereArgs: [mappingEntity, remoteId],
      limit: 1,
    );
    final localId = mappings.isEmpty
        ? null
        : (mappings.first['local_id'] as num).toInt();

    if (entity == 'inventory_movement') {
      final applied = await db.query(
        'lectura_inbox',
        columns: ['sequence'],
        where: "operation_id=? AND reason='APPLIED' AND resolved_at IS NOT NULL",
        whereArgs: [change['operation_id']],
        limit: 1,
      );
      if (applied.isNotEmpty) return 'applied';
      if (localId != null) {
        final pending = await db.query(
          'sync_outbox',
          columns: ['payload'],
          where: "entity='inventory_movement' AND sync_state IN ('LOCAL_ONLY','CONFLICT')",
        );
        for (final row in pending) {
          try {
            final raw = jsonDecode(row['payload']?.toString() ?? '{}');
            if (raw is Map && (raw['item_id'] as num?)?.toInt() == localId) {
              await _saveInbox(db, change, 'LOCAL_PENDING_CHANGE');
              return 'unresolved';
            }
          } on FormatException {
            continue;
          }
        }
      }
    } else if (localId != null) {
      final pending = await db.query(
        'sync_outbox',
        columns: ['id'],
        where: "entity=? AND entity_id=? AND sync_state IN ('LOCAL_ONLY','CONFLICT')",
        whereArgs: [entity, localId],
        limit: 1,
      );
      if (pending.isNotEmpty) {
        await _saveInbox(db, change, 'LOCAL_PENDING_CHANGE');
        return 'unresolved';
      }
      if (const {'cash_movement', 'cash_cut'}.contains(entity)) {
        await db.update(
          'lectura_entity_map',
          {'last_sequence': sequence},
          where: 'entity=? AND local_id=?',
          whereArgs: [entity, localId],
        );
        return 'applied';
      }
    }

    final data = Map<String, Object?>.from(
      payload.map((key, value) => MapEntry(key.toString(), value)),
    );
    try {
      switch (entity) {
        case 'inventory_movement':
          await db.transaction((tx) async {
            final sku = data['sku']?.toString().trim() ?? '';
            final name = data['item_name']?.toString().trim() ?? '';
            final items = localId != null
                ? await tx.query('inventory_items', where: 'id=?', whereArgs: [localId], limit: 1)
                : (sku.isNotEmpty
                    ? await tx.query('inventory_items', where: 'sku=?', whereArgs: [sku], limit: 1)
                    : await tx.query('inventory_items', where: 'name=?', whereArgs: [name], limit: 1));
            if (items.isEmpty) throw StateError('INVENTORY_MOVEMENT_PRODUCT_MISSING');
            final itemId = (items.first['id'] as num).toInt();
            final type = data['movement_type']?.toString().toUpperCase() ?? '';
            final quantity = (data['quantity'] as num?)?.toDouble() ?? 0;
            if (!quantity.isFinite || quantity <= 0 || !{'IN', 'OUT'}.contains(type)) {
              throw StateError('INVALID_INVENTORY_MOVEMENT');
            }
            final current = (items.first['stock'] as num).toDouble();
            final next = current + (type == 'IN' ? quantity : -quantity);
            if (next < -0.000001) throw StateError('INSUFFICIENT_SHARED_STOCK');
            final createdAt = data['created_at'] ?? DateTime.now().toUtc().toIso8601String();
            await tx.insert('inventory_movements', {
              'item_id': itemId,
              'movement_type': type,
              'quantity': quantity,
              'reason': data['reason'] ?? 'Movimiento sincronizado',
              'created_at': createdAt,
            });
            await tx.update(
              'inventory_items',
              {'stock': next < 0 ? 0 : next, 'updated_at': createdAt},
              where: 'id=?',
              whereArgs: [itemId],
            );
            await tx.update(
              'lectura_entity_map',
              {'last_sequence': sequence},
              where: 'entity=? AND local_id=?',
              whereArgs: ['inventory_item', itemId],
            );
            await tx.insert('lectura_inbox', {
              'sequence': sequence,
              'entity_type': entityType,
              'entity_id': remoteId,
              'operation_id': change['operation_id']?.toString() ?? '',
              'action': action,
              'payload_json': jsonEncode(data),
              'conflict': 0,
              'reason': 'APPLIED',
              'created_at': change['created_at']?.toString() ?? createdAt,
              'resolved_at': DateTime.now().toUtc().toIso8601String(),
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          });
          break;

        case 'cash_movement':
          await db.transaction((tx) async {
            final orderRemoteId = data['order_remote_id']?.toString() ?? '';
            final saleRemoteId = data['sale_remote_id']?.toString() ?? '';
            int? orderId;
            int? saleId;
            if (orderRemoteId.isNotEmpty) {
              final maps = await tx.query('lectura_entity_map',
                  columns: ['local_id'],
                  where: 'entity=? AND remote_id=?',
                  whereArgs: ['service_order', orderRemoteId], limit: 1);
              if (maps.isNotEmpty) orderId = (maps.first['local_id'] as num).toInt();
            }
            if (saleRemoteId.isNotEmpty) {
              final maps = await tx.query('lectura_entity_map',
                  columns: ['local_id'],
                  where: 'entity=? AND remote_id=?',
                  whereArgs: ['sale', saleRemoteId], limit: 1);
              if (maps.isNotEmpty) saleId = (maps.first['local_id'] as num).toInt();
            }
            final id = await tx.insert('cash_movements', {
              'movement_type': data['movement_type'] ?? 'IN',
              'amount': (data['amount'] as num?)?.toDouble() ?? 0,
              'concept': data['concept'] ?? '',
              'reference': data['reference'] ?? '',
              'payment_method': data['payment_method'] ?? 'EFECTIVO',
              'created_at': data['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
              'related_order_id': orderId,
              'related_sale_id': saleId,
            });
            await tx.insert('lectura_entity_map', {
              'entity': entity,
              'local_id': id,
              'remote_id': remoteId,
              'last_sequence': sequence,
            });
          });
          break;

        case 'cash_cut':
          await db.transaction((tx) async {
            final id = await tx.insert('cash_cuts', {
              'opened_at': data['opened_at'] ?? data['closed_at'] ?? DateTime.now().toUtc().toIso8601String(),
              'closed_at': data['closed_at'] ?? DateTime.now().toUtc().toIso8601String(),
              'expected': (data['expected'] as num?)?.toDouble() ?? 0,
              'counted': (data['counted'] as num?)?.toDouble() ?? 0,
              'difference': (data['difference'] as num?)?.toDouble() ?? 0,
              'notes': data['notes'] ?? '',
            });
            await tx.insert('lectura_entity_map', {
              'entity': entity,
              'local_id': id,
              'remote_id': remoteId,
              'last_sequence': sequence,
            });
          });
          break;

        case 'service.evidence':
          final operationId = change['operation_id']?.toString() ?? '';
          if (!RegExp(r'^[0-9a-fA-F-]{36}
        case 'sale':
          await _applyRemoteSale(db, change, data, remoteId, sequence, localId);
          break;

        case 'purchase':
          await _applyRemotePurchase(db, change, data, remoteId, sequence, localId);
          break;
      }
      return 'applied';
    } catch (error) {
      await _saveInbox(db, change, error.toString());
      return 'unresolved';
    }
  }

  Future<int?> _resolveRemoteClient(
    DatabaseExecutor tx,
    Map<String, Object?>? client,
    String remoteId,
    int sequence,
  ) async {
    if (remoteId.isNotEmpty) {
      final maps = await tx.query('lectura_entity_map',
        columns: ['local_id'],
        where: 'entity=? AND remote_id=?',
        whereArgs: ['client', remoteId],
        limit: 1);
      if (maps.isNotEmpty) return (maps.first['local_id'] as num).toInt();
    }
    if (client == null) return null;
    final name = client['name']?.toString().trim() ?? '';
    if (name.isEmpty) throw StateError('INVALID_AGGREGATE_CLIENT');
    final phone = client['phone']?.toString() ?? '';
    final matches = await tx.query('clients',
      columns: ['id'],
      where: "name=? AND COALESCE(phone,'')=?",
      whereArgs: [name, phone],
      limit: 1);
    int id;
    if (matches.isNotEmpty) {
      id = (matches.first['id'] as num).toInt();
    } else {
      id = await tx.insert('clients', {
        'name': name,
        'phone': phone,
        'whatsapp': client['whatsapp'] ?? '',
        'email': client['email'] ?? '',
        'address': client['address'] ?? '',
        'notes': client['notes'] ?? '',
        'created_at': client['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'updated_at': client['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'is_demo': 0,
      });
    }
    if (remoteId.isNotEmpty) {
      await tx.insert('lectura_entity_map', {
        'entity': 'client',
        'local_id': id,
        'remote_id': remoteId,
        'last_sequence': sequence,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    return id;
  }

  Future<int> _resolveRemoteInventoryItem(
    DatabaseExecutor tx,
    String sku,
    String name,
    int sequence,
  ) async {
    final rows = sku.isNotEmpty
        ? await tx.query('inventory_items', where: 'sku=?', whereArgs: [sku], limit: 1)
        : await tx.query('inventory_items', where: 'name=?', whereArgs: [name], limit: 1);
    if (rows.isEmpty) throw StateError('AGGREGATE_INVENTORY_ITEM_MISSING: $sku $name');
    return (rows.first['id'] as num).toInt();
  }

  Future<void> _applyRemoteSale(
    Database db,
    Map<String, Object?> change,
    Map<String, Object?> data,
    String remoteId,
    int sequence,
    int? mappedLocalId,
  ) async {
    await db.transaction((tx) async {
      final client = data['client'] is Map
          ? Map<String, Object?>.from((data['client'] as Map).map((k,v)=>MapEntry(k.toString(),v)))
          : null;
      final clientId = await _resolveRemoteClient(
        tx, client, data['client_remote_id']?.toString() ?? '', sequence,
      );
      final rawItems = data['items'];
      if (rawItems is! List) throw StateError('SALE_ITEMS_MISSING');
      final preparedItems = <Map<String, Object?>>[];
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final item = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
        final sku = item['sku']?.toString() ?? '';
        final itemName = item['item_name']?.toString() ?? item['description']?.toString() ?? '';
        final itemId = sku.isEmpty && itemName.isEmpty
            ? null
            : await _resolveRemoteInventoryItem(tx, sku, itemName, sequence);
        preparedItems.add({...item, 'item_id': itemId});
      }
      final rawFolio = data['folio']?.toString().trim() ?? '';
      if (rawFolio.isEmpty) throw StateError('SALE_FOLIO_MISSING');
      var folio = rawFolio;
      final collision = await tx.query('sales',
        columns: ['id'],
        where: 'folio=?',
        whereArgs: [folio],
        limit: 1);
      if (mappedLocalId == null && collision.isNotEmpty) {
        folio = '$rawFolio-${remoteId.substring(0, remoteId.length < 6 ? remoteId.length : 6)}';
      }
      final values = <String, Object?>{
        'folio': folio,
        'client_id': clientId,
        'subtotal': (data['subtotal'] as num?)?.toDouble() ?? 0,
        'discount': (data['discount'] as num?)?.toDouble() ?? 0,
        'total': (data['total'] as num?)?.toDouble() ?? 0,
        'payment_method': data['payment_method'] ?? data['method'] ?? 'EFECTIVO',
        'amount_paid': (data['amount_paid'] as num?)?.toDouble() ?? (data['total'] as num?)?.toDouble() ?? 0,
        'status': data['status'] ?? 'COMPLETED',
        'refunded_total': (data['refunded_total'] as num?)?.toDouble() ?? 0,
        'notes': data['notes'] ?? '',
        'created_at': data['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
      };
      int saleId;
      if (mappedLocalId == null) {
        saleId = await tx.insert('sales', values);
        await tx.insert('lectura_entity_map', {
          'entity': 'sale', 'local_id': saleId, 'remote_id': remoteId, 'last_sequence': sequence,
        });
      } else {
        saleId = mappedLocalId;
        await tx.update('sales', values, where: 'id=?', whereArgs: [saleId]);
        await tx.update('lectura_entity_map', {'last_sequence': sequence},
          where: 'entity=? AND local_id=?', whereArgs: ['sale', saleId]);
      }
      await tx.delete('sale_returns', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('sale_payments', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('sale_items', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('cash_movements', where: 'related_sale_id=?', whereArgs: [saleId]);
      final localSaleItemIds = <int>[];
      for (final item in preparedItems) {
        final id = await tx.insert('sale_items', {
          'sale_id': saleId,
          'item_id': item['item_id'],
          'description': item['description'] ?? item['item_name'] ?? '',
          'quantity': item['quantity'] ?? 0,
          'unit_price': item['unit_price'] ?? 0,
          'line_total': item['line_total'] ?? 0,
          'returned_quantity': item['returned_quantity'] ?? 0,
        });
        localSaleItemIds.add(id);
      }
      final rawPayments = data['payments'];
      if (rawPayments is List) {
        for (final raw in rawPayments) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('sale_payments', {'sale_id': saleId, ...value});
        }
      }
      final rawReturns = data['returns'];
      if (rawReturns is List) {
        for (final raw in rawReturns) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final rawReturnItems = value.remove('items');
          final returnId = await tx.insert('sale_returns', {'sale_id': saleId, ...value});
          if (rawReturnItems is List) {
            for (final rawItem in rawReturnItems) {
              if (rawItem is! Map) continue;
              final returnItem = Map<String, Object?>.from(rawItem.map((k,v)=>MapEntry(k.toString(),v)));
              final index = (returnItem['sale_item_index'] as num?)?.toInt() ?? -1;
              if (index < 0 || index >= localSaleItemIds.length) continue;
              await tx.insert('sale_return_items', {
                'return_id': returnId,
                'sale_item_id': localSaleItemIds[index],
                'quantity': returnItem['quantity'] ?? 0,
                'amount': returnItem['amount'] ?? 0,
              });
            }
          }
        }
      }
      final rawCash = data['cash_movements'];
      if (rawCash is List) {
        for (final raw in rawCash) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('cash_movements', {
            ...value,
            'related_sale_id': saleId,
            'related_order_id': null,
          });
        }
      }
    });
  }

  Future<void> _applyRemotePurchase(
    Database db,
    Map<String, Object?> change,
    Map<String, Object?> data,
    String remoteId,
    int sequence,
    int? mappedLocalId,
  ) async {
    await db.transaction((tx) async {
      final supplierRaw = data['supplier'];
      int supplierId;
      final supplierRemoteId = data['supplier_remote_id']?.toString() ?? '';
      if (supplierRemoteId.isNotEmpty) {
        final maps = await tx.query('lectura_entity_map', columns: ['local_id'],
          where: 'entity=? AND remote_id=?',
          whereArgs: ['supplier', supplierRemoteId], limit: 1);
        if (maps.isNotEmpty) {
          supplierId = (maps.first['local_id'] as num).toInt();
        } else if (supplierRaw is Map) {
          final supplier = Map<String, Object?>.from(supplierRaw.map((k,v)=>MapEntry(k.toString(),v)));
          supplierId = await tx.insert('suppliers', {
            'name': supplier['name'] ?? '',
            'phone': supplier['phone'] ?? '',
            'whatsapp': supplier['whatsapp'] ?? '',
            'email': supplier['email'] ?? '',
            'tax_id': supplier['tax_id'] ?? '',
            'address': supplier['address'] ?? '',
            'notes': supplier['notes'] ?? '',
            'created_at': supplier['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
            'updated_at': supplier['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          });
          await tx.insert('lectura_entity_map', {
            'entity': 'supplier', 'local_id': supplierId,
            'remote_id': supplierRemoteId, 'last_sequence': sequence,
          });
        } else {
          throw StateError('PURCHASE_SUPPLIER_MISSING');
        }
      } else if (supplierRaw is Map) {
        final supplier = Map<String, Object?>.from(supplierRaw.map((k,v)=>MapEntry(k.toString(),v)));
        final matches = await tx.query('suppliers', columns: ['id'],
          where: 'name=? AND COALESCE(phone,\'\')=?',
          whereArgs: [supplier['name'] ?? '', supplier['phone'] ?? ''], limit: 1);
        if (matches.isNotEmpty) {
          supplierId = (matches.first['id'] as num).toInt();
        } else {
          supplierId = await tx.insert('suppliers', {
            'name': supplier['name'] ?? '',
            'phone': supplier['phone'] ?? '',
            'whatsapp': supplier['whatsapp'] ?? '',
            'email': supplier['email'] ?? '',
            'tax_id': supplier['tax_id'] ?? '',
            'address': supplier['address'] ?? '',
            'notes': supplier['notes'] ?? '',
            'created_at': supplier['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
            'updated_at': supplier['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          });
        }
      } else {
        throw StateError('PURCHASE_SUPPLIER_MISSING');
      }
      final rawItems = data['items'];
      if (rawItems is! List) throw StateError('PURCHASE_ITEMS_MISSING');
      final preparedItems = <Map<String, Object?>>[];
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final item = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
        final sku = item['sku']?.toString() ?? '';
        final itemName = item['item_name']?.toString() ?? item['description']?.toString() ?? '';
        final itemId = await _resolveRemoteInventoryItem(tx, sku, itemName, sequence);
        preparedItems.add({...item, 'item_id': itemId});
      }
      final rawFolio = data['folio']?.toString().trim() ?? '';
      if (rawFolio.isEmpty) throw StateError('PURCHASE_FOLIO_MISSING');
      var folio = rawFolio;
      final collision = await tx.query('purchases', columns: ['id'],
        where: 'folio=?', whereArgs: [folio], limit: 1);
      if (mappedLocalId == null && collision.isNotEmpty) {
        folio = '$rawFolio-${remoteId.substring(0, remoteId.length < 6 ? remoteId.length : 6)}';
      }
      final values = <String, Object?>{
        'folio': folio,
        'supplier_id': supplierId,
        'subtotal': (data['subtotal'] as num?)?.toDouble() ?? 0,
        'discount': (data['discount'] as num?)?.toDouble() ?? 0,
        'total': (data['total'] as num?)?.toDouble() ?? 0,
        'paid': (data['paid'] as num?)?.toDouble() ?? 0,
        'payment_status': data['payment_status'] ?? 'PENDIENTE',
        'status': data['status'] ?? 'ORDERED',
        'payment_method': data['payment_method'] ?? 'EFECTIVO',
        'notes': data['notes'] ?? '',
        'received_at': data['received_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'created_at': data['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
      };
      int purchaseId;
      if (mappedLocalId == null) {
        purchaseId = await tx.insert('purchases', values);
        await tx.insert('lectura_entity_map', {
          'entity': 'purchase', 'local_id': purchaseId, 'remote_id': remoteId, 'last_sequence': sequence,
        });
      } else {
        purchaseId = mappedLocalId;
        await tx.update('purchases', values, where: 'id=?', whereArgs: [purchaseId]);
        await tx.update('lectura_entity_map', {'last_sequence': sequence},
          where: 'entity=? AND local_id=?', whereArgs: ['purchase', purchaseId]);
      }
      await tx.delete('purchase_returns', where: 'purchase_id=?', whereArgs: [purchaseId]);
      await tx.delete('purchase_payments', where: 'purchase_id=?', whereArgs: [purchaseId]);
      await tx.delete('purchase_items', where: 'purchase_id=?', whereArgs: [purchaseId]);
      final localPurchaseItemIds = <int>[];
      for (final item in preparedItems) {
        final id = await tx.insert('purchase_items', {
          'purchase_id': purchaseId,
          'item_id': item['item_id'],
          'description': item['description'] ?? item['item_name'] ?? '',
          'quantity': item['quantity'] ?? 0,
          'received_quantity': item['received_quantity'] ?? item['quantity'] ?? 0,
          'unit_cost': item['unit_cost'] ?? 0,
          'line_total': item['line_total'] ?? 0,
          'returned_quantity': item['returned_quantity'] ?? 0,
        });
        localPurchaseItemIds.add(id);
      }
      final rawPayments = data['payments'];
      if (rawPayments is List) {
        for (final raw in rawPayments) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('purchase_payments', {'purchase_id': purchaseId, ...value});
        }
      }
      final rawReturns = data['returns'];
      if (rawReturns is List) {
        for (final raw in rawReturns) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final rawReturnItems = value.remove('items');
          final returnId = await tx.insert('purchase_returns', {'purchase_id': purchaseId, ...value});
          if (rawReturnItems is List) {
            for (final rawItem in rawReturnItems) {
              if (rawItem is! Map) continue;
              final returnItem = Map<String, Object?>.from(rawItem.map((k,v)=>MapEntry(k.toString(),v)));
              final index = (returnItem['purchase_item_index'] as num?)?.toInt() ?? -1;
              if (index < 0 || index >= localPurchaseItemIds.length) continue;
              await tx.insert('purchase_return_items', {
                'return_id': returnId,
                'purchase_item_id': localPurchaseItemIds[index],
                'item_id': preparedItems[index]['item_id'],
                'quantity': returnItem['quantity'] ?? 0,
                'unit_cost': returnItem['unit_cost'] ?? 0,
                'line_total': returnItem['line_total'] ?? 0,
              });
            }
          }
        }
      }
      final rawCash = data['cash_movements'];
      if (rawCash is List) {
        for (final raw in rawCash) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final duplicate = await tx.query(
            'cash_movements',
            columns: ['id'],
            where: 'movement_type=? AND amount=? AND concept=? AND created_at=?',
            whereArgs: [
              value['movement_type'], value['amount'], value['concept'], value['created_at'],
            ],
            limit: 1,
          );
          if (duplicate.isEmpty) await tx.insert('cash_movements', value);
        }
      }
    });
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
      final localScope = rows.first['value']?.toString() ?? '';
      await _recordDiagnostic(
        db,
        stage: 'validate_organization_scope',
        status: 'error',
        details: {
          'local_organization_scope': localScope,
          'license_organization_id': scope,
          'matches': false,
        },
        error: StateError('ORGANIZATION_SCOPE_MISMATCH'),
      );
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
      "AND entity NOT IN ('client','inventory_item','supplier','service_order','payment','order_part',"
      "'sale','purchase','cash_movement','cash_cut','inventory_movement','evidence')",
    )) ?? 0;
    return {'unresolved': unresolved, 'unsupported': unsupported};
  }
}
).hasMatch(operationId)) {
            throw StateError('INVALID_EVIDENCE_OPERATION_ID');
          }
          final orderRemoteId = data['order_remote_id']?.toString() ?? '';
          if (orderRemoteId.isEmpty) throw StateError('EVIDENCE_ORDER_NOT_FOUND');
          final orderMaps = await db.query(
            'lectura_entity_map',
            columns: ['local_id'],
            where: 'entity=? AND remote_id=?',
            whereArgs: ['service_order', orderRemoteId],
            limit: 1,
          );
          if (orderMaps.isEmpty) throw StateError('EVIDENCE_ORDER_NOT_FOUND');
          final orderId = (orderMaps.first['local_id'] as num).toInt();
          final caption = data['caption']?.toString() ?? '';
          final kind = data['kind']?.toString() ?? 'photo';
          final createdAt = data['created_at']?.toString() ??
              DateTime.now().toUtc().toIso8601String();
          var filePath = '';
          if (data['has_file'] == true) {
            if (data['attachment_id']?.toString() != operationId) {
              throw StateError('EVIDENCE_ATTACHMENT_ID_MISMATCH');
            }
            final sizeValue = data['file_size'];
            final expectedSize = sizeValue is num ? sizeValue.toInt() : 0;
            final expectedSha = data['sha256']?.toString() ?? '';
            if (expectedSize < 1 ||
                expectedSize > 20 * 1024 * 1024 ||
                !RegExp(r'^[a-f0-9]{64}
        case 'sale':
          await _applyRemoteSale(db, change, data, remoteId, sequence, localId);
          break;

        case 'purchase':
          await _applyRemotePurchase(db, change, data, remoteId, sequence, localId);
          break;
      }
      return 'applied';
    } catch (error) {
      await _saveInbox(db, change, error.toString());
      return 'unresolved';
    }
  }

  Future<int?> _resolveRemoteClient(
    DatabaseExecutor tx,
    Map<String, Object?>? client,
    String remoteId,
    int sequence,
  ) async {
    if (remoteId.isNotEmpty) {
      final maps = await tx.query('lectura_entity_map',
        columns: ['local_id'],
        where: 'entity=? AND remote_id=?',
        whereArgs: ['client', remoteId],
        limit: 1);
      if (maps.isNotEmpty) return (maps.first['local_id'] as num).toInt();
    }
    if (client == null) return null;
    final name = client['name']?.toString().trim() ?? '';
    if (name.isEmpty) throw StateError('INVALID_AGGREGATE_CLIENT');
    final phone = client['phone']?.toString() ?? '';
    final matches = await tx.query('clients',
      columns: ['id'],
      where: "name=? AND COALESCE(phone,'')=?",
      whereArgs: [name, phone],
      limit: 1);
    int id;
    if (matches.isNotEmpty) {
      id = (matches.first['id'] as num).toInt();
    } else {
      id = await tx.insert('clients', {
        'name': name,
        'phone': phone,
        'whatsapp': client['whatsapp'] ?? '',
        'email': client['email'] ?? '',
        'address': client['address'] ?? '',
        'notes': client['notes'] ?? '',
        'created_at': client['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'updated_at': client['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'is_demo': 0,
      });
    }
    if (remoteId.isNotEmpty) {
      await tx.insert('lectura_entity_map', {
        'entity': 'client',
        'local_id': id,
        'remote_id': remoteId,
        'last_sequence': sequence,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    return id;
  }

  Future<int> _resolveRemoteInventoryItem(
    DatabaseExecutor tx,
    String sku,
    String name,
    int sequence,
  ) async {
    final rows = sku.isNotEmpty
        ? await tx.query('inventory_items', where: 'sku=?', whereArgs: [sku], limit: 1)
        : await tx.query('inventory_items', where: 'name=?', whereArgs: [name], limit: 1);
    if (rows.isEmpty) throw StateError('AGGREGATE_INVENTORY_ITEM_MISSING: $sku $name');
    return (rows.first['id'] as num).toInt();
  }

  Future<void> _applyRemoteSale(
    Database db,
    Map<String, Object?> change,
    Map<String, Object?> data,
    String remoteId,
    int sequence,
    int? mappedLocalId,
  ) async {
    await db.transaction((tx) async {
      final client = data['client'] is Map
          ? Map<String, Object?>.from((data['client'] as Map).map((k,v)=>MapEntry(k.toString(),v)))
          : null;
      final clientId = await _resolveRemoteClient(
        tx, client, data['client_remote_id']?.toString() ?? '', sequence,
      );
      final rawItems = data['items'];
      if (rawItems is! List) throw StateError('SALE_ITEMS_MISSING');
      final preparedItems = <Map<String, Object?>>[];
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final item = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
        final sku = item['sku']?.toString() ?? '';
        final itemName = item['item_name']?.toString() ?? item['description']?.toString() ?? '';
        final itemId = sku.isEmpty && itemName.isEmpty
            ? null
            : await _resolveRemoteInventoryItem(tx, sku, itemName, sequence);
        preparedItems.add({...item, 'item_id': itemId});
      }
      final rawFolio = data['folio']?.toString().trim() ?? '';
      if (rawFolio.isEmpty) throw StateError('SALE_FOLIO_MISSING');
      var folio = rawFolio;
      final collision = await tx.query('sales',
        columns: ['id'],
        where: 'folio=?',
        whereArgs: [folio],
        limit: 1);
      if (mappedLocalId == null && collision.isNotEmpty) {
        folio = '$rawFolio-${remoteId.substring(0, remoteId.length < 6 ? remoteId.length : 6)}';
      }
      final values = <String, Object?>{
        'folio': folio,
        'client_id': clientId,
        'subtotal': (data['subtotal'] as num?)?.toDouble() ?? 0,
        'discount': (data['discount'] as num?)?.toDouble() ?? 0,
        'total': (data['total'] as num?)?.toDouble() ?? 0,
        'payment_method': data['payment_method'] ?? data['method'] ?? 'EFECTIVO',
        'amount_paid': (data['amount_paid'] as num?)?.toDouble() ?? (data['total'] as num?)?.toDouble() ?? 0,
        'status': data['status'] ?? 'COMPLETED',
        'refunded_total': (data['refunded_total'] as num?)?.toDouble() ?? 0,
        'notes': data['notes'] ?? '',
        'created_at': data['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
      };
      int saleId;
      if (mappedLocalId == null) {
        saleId = await tx.insert('sales', values);
        await tx.insert('lectura_entity_map', {
          'entity': 'sale', 'local_id': saleId, 'remote_id': remoteId, 'last_sequence': sequence,
        });
      } else {
        saleId = mappedLocalId;
        await tx.update('sales', values, where: 'id=?', whereArgs: [saleId]);
        await tx.update('lectura_entity_map', {'last_sequence': sequence},
          where: 'entity=? AND local_id=?', whereArgs: ['sale', saleId]);
      }
      await tx.delete('sale_returns', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('sale_payments', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('sale_items', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('cash_movements', where: 'related_sale_id=?', whereArgs: [saleId]);
      final localSaleItemIds = <int>[];
      for (final item in preparedItems) {
        final id = await tx.insert('sale_items', {
          'sale_id': saleId,
          'item_id': item['item_id'],
          'description': item['description'] ?? item['item_name'] ?? '',
          'quantity': item['quantity'] ?? 0,
          'unit_price': item['unit_price'] ?? 0,
          'line_total': item['line_total'] ?? 0,
          'returned_quantity': item['returned_quantity'] ?? 0,
        });
        localSaleItemIds.add(id);
      }
      final rawPayments = data['payments'];
      if (rawPayments is List) {
        for (final raw in rawPayments) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('sale_payments', {'sale_id': saleId, ...value});
        }
      }
      final rawReturns = data['returns'];
      if (rawReturns is List) {
        for (final raw in rawReturns) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final rawReturnItems = value.remove('items');
          final returnId = await tx.insert('sale_returns', {'sale_id': saleId, ...value});
          if (rawReturnItems is List) {
            for (final rawItem in rawReturnItems) {
              if (rawItem is! Map) continue;
              final returnItem = Map<String, Object?>.from(rawItem.map((k,v)=>MapEntry(k.toString(),v)));
              final index = (returnItem['sale_item_index'] as num?)?.toInt() ?? -1;
              if (index < 0 || index >= localSaleItemIds.length) continue;
              await tx.insert('sale_return_items', {
                'return_id': returnId,
                'sale_item_id': localSaleItemIds[index],
                'quantity': returnItem['quantity'] ?? 0,
                'amount': returnItem['amount'] ?? 0,
              });
            }
          }
        }
      }
      final rawCash = data['cash_movements'];
      if (rawCash is List) {
        for (final raw in rawCash) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('cash_movements', {
            ...value,
            'related_sale_id': saleId,
            'related_order_id': null,
          });
        }
      }
    });
  }

  Future<void> _applyRemotePurchase(
    Database db,
    Map<String, Object?> change,
    Map<String, Object?> data,
    String remoteId,
    int sequence,
    int? mappedLocalId,
  ) async {
    await db.transaction((tx) async {
      final supplierRaw = data['supplier'];
      int supplierId;
      final supplierRemoteId = data['supplier_remote_id']?.toString() ?? '';
      if (supplierRemoteId.isNotEmpty) {
        final maps = await tx.query('lectura_entity_map', columns: ['local_id'],
          where: 'entity=? AND remote_id=?',
          whereArgs: ['supplier', supplierRemoteId], limit: 1);
        if (maps.isNotEmpty) {
          supplierId = (maps.first['local_id'] as num).toInt();
        } else if (supplierRaw is Map) {
          final supplier = Map<String, Object?>.from(supplierRaw.map((k,v)=>MapEntry(k.toString(),v)));
          supplierId = await tx.insert('suppliers', {
            'name': supplier['name'] ?? '',
            'phone': supplier['phone'] ?? '',
            'whatsapp': supplier['whatsapp'] ?? '',
            'email': supplier['email'] ?? '',
            'tax_id': supplier['tax_id'] ?? '',
            'address': supplier['address'] ?? '',
            'notes': supplier['notes'] ?? '',
            'created_at': supplier['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
            'updated_at': supplier['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          });
          await tx.insert('lectura_entity_map', {
            'entity': 'supplier', 'local_id': supplierId,
            'remote_id': supplierRemoteId, 'last_sequence': sequence,
          });
        } else {
          throw StateError('PURCHASE_SUPPLIER_MISSING');
        }
      } else if (supplierRaw is Map) {
        final supplier = Map<String, Object?>.from(supplierRaw.map((k,v)=>MapEntry(k.toString(),v)));
        final matches = await tx.query('suppliers', columns: ['id'],
          where: 'name=? AND COALESCE(phone,\'\')=?',
          whereArgs: [supplier['name'] ?? '', supplier['phone'] ?? ''], limit: 1);
        if (matches.isNotEmpty) {
          supplierId = (matches.first['id'] as num).toInt();
        } else {
          supplierId = await tx.insert('suppliers', {
            'name': supplier['name'] ?? '',
            'phone': supplier['phone'] ?? '',
            'whatsapp': supplier['whatsapp'] ?? '',
            'email': supplier['email'] ?? '',
            'tax_id': supplier['tax_id'] ?? '',
            'address': supplier['address'] ?? '',
            'notes': supplier['notes'] ?? '',
            'created_at': supplier['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
            'updated_at': supplier['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          });
        }
      } else {
        throw StateError('PURCHASE_SUPPLIER_MISSING');
      }
      final rawItems = data['items'];
      if (rawItems is! List) throw StateError('PURCHASE_ITEMS_MISSING');
      final preparedItems = <Map<String, Object?>>[];
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final item = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
        final sku = item['sku']?.toString() ?? '';
        final itemName = item['item_name']?.toString() ?? item['description']?.toString() ?? '';
        final itemId = await _resolveRemoteInventoryItem(tx, sku, itemName, sequence);
        preparedItems.add({...item, 'item_id': itemId});
      }
      final rawFolio = data['folio']?.toString().trim() ?? '';
      if (rawFolio.isEmpty) throw StateError('PURCHASE_FOLIO_MISSING');
      var folio = rawFolio;
      final collision = await tx.query('purchases', columns: ['id'],
        where: 'folio=?', whereArgs: [folio], limit: 1);
      if (mappedLocalId == null && collision.isNotEmpty) {
        folio = '$rawFolio-${remoteId.substring(0, remoteId.length < 6 ? remoteId.length : 6)}';
      }
      final values = <String, Object?>{
        'folio': folio,
        'supplier_id': supplierId,
        'subtotal': (data['subtotal'] as num?)?.toDouble() ?? 0,
        'discount': (data['discount'] as num?)?.toDouble() ?? 0,
        'total': (data['total'] as num?)?.toDouble() ?? 0,
        'paid': (data['paid'] as num?)?.toDouble() ?? 0,
        'payment_status': data['payment_status'] ?? 'PENDIENTE',
        'status': data['status'] ?? 'ORDERED',
        'payment_method': data['payment_method'] ?? 'EFECTIVO',
        'notes': data['notes'] ?? '',
        'received_at': data['received_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'created_at': data['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
      };
      int purchaseId;
      if (mappedLocalId == null) {
        purchaseId = await tx.insert('purchases', values);
        await tx.insert('lectura_entity_map', {
          'entity': 'purchase', 'local_id': purchaseId, 'remote_id': remoteId, 'last_sequence': sequence,
        });
      } else {
        purchaseId = mappedLocalId;
        await tx.update('purchases', values, where: 'id=?', whereArgs: [purchaseId]);
        await tx.update('lectura_entity_map', {'last_sequence': sequence},
          where: 'entity=? AND local_id=?', whereArgs: ['purchase', purchaseId]);
      }
      await tx.delete('purchase_returns', where: 'purchase_id=?', whereArgs: [purchaseId]);
      await tx.delete('purchase_payments', where: 'purchase_id=?', whereArgs: [purchaseId]);
      await tx.delete('purchase_items', where: 'purchase_id=?', whereArgs: [purchaseId]);
      final localPurchaseItemIds = <int>[];
      for (final item in preparedItems) {
        final id = await tx.insert('purchase_items', {
          'purchase_id': purchaseId,
          'item_id': item['item_id'],
          'description': item['description'] ?? item['item_name'] ?? '',
          'quantity': item['quantity'] ?? 0,
          'received_quantity': item['received_quantity'] ?? item['quantity'] ?? 0,
          'unit_cost': item['unit_cost'] ?? 0,
          'line_total': item['line_total'] ?? 0,
          'returned_quantity': item['returned_quantity'] ?? 0,
        });
        localPurchaseItemIds.add(id);
      }
      final rawPayments = data['payments'];
      if (rawPayments is List) {
        for (final raw in rawPayments) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('purchase_payments', {'purchase_id': purchaseId, ...value});
        }
      }
      final rawReturns = data['returns'];
      if (rawReturns is List) {
        for (final raw in rawReturns) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final rawReturnItems = value.remove('items');
          final returnId = await tx.insert('purchase_returns', {'purchase_id': purchaseId, ...value});
          if (rawReturnItems is List) {
            for (final rawItem in rawReturnItems) {
              if (rawItem is! Map) continue;
              final returnItem = Map<String, Object?>.from(rawItem.map((k,v)=>MapEntry(k.toString(),v)));
              final index = (returnItem['purchase_item_index'] as num?)?.toInt() ?? -1;
              if (index < 0 || index >= localPurchaseItemIds.length) continue;
              await tx.insert('purchase_return_items', {
                'return_id': returnId,
                'purchase_item_id': localPurchaseItemIds[index],
                'item_id': preparedItems[index]['item_id'],
                'quantity': returnItem['quantity'] ?? 0,
                'unit_cost': returnItem['unit_cost'] ?? 0,
                'line_total': returnItem['line_total'] ?? 0,
              });
            }
          }
        }
      }
      final rawCash = data['cash_movements'];
      if (rawCash is List) {
        for (final raw in rawCash) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final duplicate = await tx.query(
            'cash_movements',
            columns: ['id'],
            where: 'movement_type=? AND amount=? AND concept=? AND created_at=?',
            whereArgs: [
              value['movement_type'], value['amount'], value['concept'], value['created_at'],
            ],
            limit: 1,
          );
          if (duplicate.isEmpty) await tx.insert('cash_movements', value);
        }
      }
    });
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
      final localScope = rows.first['value']?.toString() ?? '';
      await _recordDiagnostic(
        db,
        stage: 'validate_organization_scope',
        status: 'error',
        details: {
          'local_organization_scope': localScope,
          'license_organization_id': scope,
          'matches': false,
        },
        error: StateError('ORGANIZATION_SCOPE_MISMATCH'),
      );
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
      "AND entity NOT IN ('client','inventory_item','supplier','service_order','payment','order_part',"
      "'sale','purchase','cash_movement','cash_cut','inventory_movement','evidence')",
    )) ?? 0;
    return {'unresolved': unresolved, 'unsupported': unsupported};
  }
}
).hasMatch(expectedSha)) {
              throw StateError('INVALID_EVIDENCE_ATTACHMENT_METADATA');
            }
            final bytes = await client.downloadAttachment(
              operationId: operationId,
              expectedSize: expectedSize,
              expectedSha256: expectedSha,
            );
            final actualSha = sha256.convert(bytes).toString();
            if (actualSha != expectedSha) {
              throw StateError('EVIDENCE_ATTACHMENT_HASH_MISMATCH');
            }

            final mimeType = data['mime_type']?.toString() ?? '';
            final extension = switch (mimeType) {
              'image/jpeg' => '.jpg',
              'image/png' => '.png',
              'image/webp' => '.webp',
              'application/pdf' => '.pdf',
              _ => '.bin',
            };
            final documents = await getApplicationDocumentsDirectory();
            final evidenceDirectory = Directory(p.join(documents.path, 'evidence'));
            await evidenceDirectory.create(recursive: true);
            final target = File(p.join(evidenceDirectory.path, 'lectura_$operationId$extension'));
            final temporary = File('${target.path}.download');
            await temporary.writeAsBytes(bytes, flush: true);
            if (await target.exists()) {
              final existingDigest = sha256.convert(await target.readAsBytes()).toString();
              if (existingDigest == expectedSha) {
                await temporary.delete();
              } else {
                await target.delete();
                await temporary.rename(target.path);
              }
            } else {
              await temporary.rename(target.path);
            }
            filePath = target.path;
          }

          await db.transaction((tx) async {
            final remoteEvidenceMaps = await tx.query(
              'lectura_entity_map',
              columns: ['local_id'],
              where: 'entity=? AND remote_id=?',
              whereArgs: ['evidence', remoteId],
              limit: 1,
            );
            int? evidenceId = remoteEvidenceMaps.isEmpty
                ? null
                : (remoteEvidenceMaps.first['local_id'] as num).toInt();

            if (evidenceId == null) {
              final placeholders = await tx.query(
                'evidences',
                columns: ['id'],
                where: 'order_id=? AND created_at=? AND (caption=? OR caption LIKE ?)',
                whereArgs: [
                  orderId,
                  createdAt,
                  caption,
                  '$caption · Archivo pendiente de transferir:%',
                ],
                orderBy: 'id ASC',
                limit: 1,
              );
              if (placeholders.isNotEmpty) {
                evidenceId = (placeholders.first['id'] as num).toInt();
              }
            }

            final values = <String, Object?>{
              'order_id': orderId,
              'file_path': filePath,
              'caption': caption,
              'kind': kind,
              'created_at': createdAt,
            };
            if (evidenceId == null) {
              evidenceId = await tx.insert('evidences', values);
            } else {
              await tx.update(
                'evidences',
                values,
                where: 'id=?',
                whereArgs: [evidenceId],
              );
            }
            await tx.insert(
              'lectura_entity_map',
              {
                'entity': 'evidence',
                'local_id': evidenceId,
                'remote_id': remoteId,
                'last_sequence': sequence,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            await tx.insert(
              'lectura_inbox',
              {
                'sequence': sequence,
                'entity_type': entityType,
                'entity_id': remoteId,
                'operation_id': operationId,
                'action': action,
                'payload_json': jsonEncode(data),
                'conflict': 0,
                'reason': 'APPLIED',
                'created_at': change['created_at']?.toString() ?? createdAt,
                'resolved_at': DateTime.now().toUtc().toIso8601String(),
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          });
          break;

        case 'sale':
          await _applyRemoteSale(db, change, data, remoteId, sequence, localId);
          break;

        case 'purchase':
          await _applyRemotePurchase(db, change, data, remoteId, sequence, localId);
          break;
      }
      return 'applied';
    } catch (error) {
      await _saveInbox(db, change, error.toString());
      return 'unresolved';
    }
  }

  Future<int?> _resolveRemoteClient(
    DatabaseExecutor tx,
    Map<String, Object?>? client,
    String remoteId,
    int sequence,
  ) async {
    if (remoteId.isNotEmpty) {
      final maps = await tx.query('lectura_entity_map',
        columns: ['local_id'],
        where: 'entity=? AND remote_id=?',
        whereArgs: ['client', remoteId],
        limit: 1);
      if (maps.isNotEmpty) return (maps.first['local_id'] as num).toInt();
    }
    if (client == null) return null;
    final name = client['name']?.toString().trim() ?? '';
    if (name.isEmpty) throw StateError('INVALID_AGGREGATE_CLIENT');
    final phone = client['phone']?.toString() ?? '';
    final matches = await tx.query('clients',
      columns: ['id'],
      where: "name=? AND COALESCE(phone,'')=?",
      whereArgs: [name, phone],
      limit: 1);
    int id;
    if (matches.isNotEmpty) {
      id = (matches.first['id'] as num).toInt();
    } else {
      id = await tx.insert('clients', {
        'name': name,
        'phone': phone,
        'whatsapp': client['whatsapp'] ?? '',
        'email': client['email'] ?? '',
        'address': client['address'] ?? '',
        'notes': client['notes'] ?? '',
        'created_at': client['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'updated_at': client['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'is_demo': 0,
      });
    }
    if (remoteId.isNotEmpty) {
      await tx.insert('lectura_entity_map', {
        'entity': 'client',
        'local_id': id,
        'remote_id': remoteId,
        'last_sequence': sequence,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    return id;
  }

  Future<int> _resolveRemoteInventoryItem(
    DatabaseExecutor tx,
    String sku,
    String name,
    int sequence,
  ) async {
    final rows = sku.isNotEmpty
        ? await tx.query('inventory_items', where: 'sku=?', whereArgs: [sku], limit: 1)
        : await tx.query('inventory_items', where: 'name=?', whereArgs: [name], limit: 1);
    if (rows.isEmpty) throw StateError('AGGREGATE_INVENTORY_ITEM_MISSING: $sku $name');
    return (rows.first['id'] as num).toInt();
  }

  Future<void> _applyRemoteSale(
    Database db,
    Map<String, Object?> change,
    Map<String, Object?> data,
    String remoteId,
    int sequence,
    int? mappedLocalId,
  ) async {
    await db.transaction((tx) async {
      final client = data['client'] is Map
          ? Map<String, Object?>.from((data['client'] as Map).map((k,v)=>MapEntry(k.toString(),v)))
          : null;
      final clientId = await _resolveRemoteClient(
        tx, client, data['client_remote_id']?.toString() ?? '', sequence,
      );
      final rawItems = data['items'];
      if (rawItems is! List) throw StateError('SALE_ITEMS_MISSING');
      final preparedItems = <Map<String, Object?>>[];
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final item = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
        final sku = item['sku']?.toString() ?? '';
        final itemName = item['item_name']?.toString() ?? item['description']?.toString() ?? '';
        final itemId = sku.isEmpty && itemName.isEmpty
            ? null
            : await _resolveRemoteInventoryItem(tx, sku, itemName, sequence);
        preparedItems.add({...item, 'item_id': itemId});
      }
      final rawFolio = data['folio']?.toString().trim() ?? '';
      if (rawFolio.isEmpty) throw StateError('SALE_FOLIO_MISSING');
      var folio = rawFolio;
      final collision = await tx.query('sales',
        columns: ['id'],
        where: 'folio=?',
        whereArgs: [folio],
        limit: 1);
      if (mappedLocalId == null && collision.isNotEmpty) {
        folio = '$rawFolio-${remoteId.substring(0, remoteId.length < 6 ? remoteId.length : 6)}';
      }
      final values = <String, Object?>{
        'folio': folio,
        'client_id': clientId,
        'subtotal': (data['subtotal'] as num?)?.toDouble() ?? 0,
        'discount': (data['discount'] as num?)?.toDouble() ?? 0,
        'total': (data['total'] as num?)?.toDouble() ?? 0,
        'payment_method': data['payment_method'] ?? data['method'] ?? 'EFECTIVO',
        'amount_paid': (data['amount_paid'] as num?)?.toDouble() ?? (data['total'] as num?)?.toDouble() ?? 0,
        'status': data['status'] ?? 'COMPLETED',
        'refunded_total': (data['refunded_total'] as num?)?.toDouble() ?? 0,
        'notes': data['notes'] ?? '',
        'created_at': data['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
      };
      int saleId;
      if (mappedLocalId == null) {
        saleId = await tx.insert('sales', values);
        await tx.insert('lectura_entity_map', {
          'entity': 'sale', 'local_id': saleId, 'remote_id': remoteId, 'last_sequence': sequence,
        });
      } else {
        saleId = mappedLocalId;
        await tx.update('sales', values, where: 'id=?', whereArgs: [saleId]);
        await tx.update('lectura_entity_map', {'last_sequence': sequence},
          where: 'entity=? AND local_id=?', whereArgs: ['sale', saleId]);
      }
      await tx.delete('sale_returns', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('sale_payments', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('sale_items', where: 'sale_id=?', whereArgs: [saleId]);
      await tx.delete('cash_movements', where: 'related_sale_id=?', whereArgs: [saleId]);
      final localSaleItemIds = <int>[];
      for (final item in preparedItems) {
        final id = await tx.insert('sale_items', {
          'sale_id': saleId,
          'item_id': item['item_id'],
          'description': item['description'] ?? item['item_name'] ?? '',
          'quantity': item['quantity'] ?? 0,
          'unit_price': item['unit_price'] ?? 0,
          'line_total': item['line_total'] ?? 0,
          'returned_quantity': item['returned_quantity'] ?? 0,
        });
        localSaleItemIds.add(id);
      }
      final rawPayments = data['payments'];
      if (rawPayments is List) {
        for (final raw in rawPayments) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('sale_payments', {'sale_id': saleId, ...value});
        }
      }
      final rawReturns = data['returns'];
      if (rawReturns is List) {
        for (final raw in rawReturns) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final rawReturnItems = value.remove('items');
          final returnId = await tx.insert('sale_returns', {'sale_id': saleId, ...value});
          if (rawReturnItems is List) {
            for (final rawItem in rawReturnItems) {
              if (rawItem is! Map) continue;
              final returnItem = Map<String, Object?>.from(rawItem.map((k,v)=>MapEntry(k.toString(),v)));
              final index = (returnItem['sale_item_index'] as num?)?.toInt() ?? -1;
              if (index < 0 || index >= localSaleItemIds.length) continue;
              await tx.insert('sale_return_items', {
                'return_id': returnId,
                'sale_item_id': localSaleItemIds[index],
                'quantity': returnItem['quantity'] ?? 0,
                'amount': returnItem['amount'] ?? 0,
              });
            }
          }
        }
      }
      final rawCash = data['cash_movements'];
      if (rawCash is List) {
        for (final raw in rawCash) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('cash_movements', {
            ...value,
            'related_sale_id': saleId,
            'related_order_id': null,
          });
        }
      }
    });
  }

  Future<void> _applyRemotePurchase(
    Database db,
    Map<String, Object?> change,
    Map<String, Object?> data,
    String remoteId,
    int sequence,
    int? mappedLocalId,
  ) async {
    await db.transaction((tx) async {
      final supplierRaw = data['supplier'];
      int supplierId;
      final supplierRemoteId = data['supplier_remote_id']?.toString() ?? '';
      if (supplierRemoteId.isNotEmpty) {
        final maps = await tx.query('lectura_entity_map', columns: ['local_id'],
          where: 'entity=? AND remote_id=?',
          whereArgs: ['supplier', supplierRemoteId], limit: 1);
        if (maps.isNotEmpty) {
          supplierId = (maps.first['local_id'] as num).toInt();
        } else if (supplierRaw is Map) {
          final supplier = Map<String, Object?>.from(supplierRaw.map((k,v)=>MapEntry(k.toString(),v)));
          supplierId = await tx.insert('suppliers', {
            'name': supplier['name'] ?? '',
            'phone': supplier['phone'] ?? '',
            'whatsapp': supplier['whatsapp'] ?? '',
            'email': supplier['email'] ?? '',
            'tax_id': supplier['tax_id'] ?? '',
            'address': supplier['address'] ?? '',
            'notes': supplier['notes'] ?? '',
            'created_at': supplier['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
            'updated_at': supplier['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          });
          await tx.insert('lectura_entity_map', {
            'entity': 'supplier', 'local_id': supplierId,
            'remote_id': supplierRemoteId, 'last_sequence': sequence,
          });
        } else {
          throw StateError('PURCHASE_SUPPLIER_MISSING');
        }
      } else if (supplierRaw is Map) {
        final supplier = Map<String, Object?>.from(supplierRaw.map((k,v)=>MapEntry(k.toString(),v)));
        final matches = await tx.query('suppliers', columns: ['id'],
          where: 'name=? AND COALESCE(phone,\'\')=?',
          whereArgs: [supplier['name'] ?? '', supplier['phone'] ?? ''], limit: 1);
        if (matches.isNotEmpty) {
          supplierId = (matches.first['id'] as num).toInt();
        } else {
          supplierId = await tx.insert('suppliers', {
            'name': supplier['name'] ?? '',
            'phone': supplier['phone'] ?? '',
            'whatsapp': supplier['whatsapp'] ?? '',
            'email': supplier['email'] ?? '',
            'tax_id': supplier['tax_id'] ?? '',
            'address': supplier['address'] ?? '',
            'notes': supplier['notes'] ?? '',
            'created_at': supplier['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
            'updated_at': supplier['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          });
        }
      } else {
        throw StateError('PURCHASE_SUPPLIER_MISSING');
      }
      final rawItems = data['items'];
      if (rawItems is! List) throw StateError('PURCHASE_ITEMS_MISSING');
      final preparedItems = <Map<String, Object?>>[];
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final item = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
        final sku = item['sku']?.toString() ?? '';
        final itemName = item['item_name']?.toString() ?? item['description']?.toString() ?? '';
        final itemId = await _resolveRemoteInventoryItem(tx, sku, itemName, sequence);
        preparedItems.add({...item, 'item_id': itemId});
      }
      final rawFolio = data['folio']?.toString().trim() ?? '';
      if (rawFolio.isEmpty) throw StateError('PURCHASE_FOLIO_MISSING');
      var folio = rawFolio;
      final collision = await tx.query('purchases', columns: ['id'],
        where: 'folio=?', whereArgs: [folio], limit: 1);
      if (mappedLocalId == null && collision.isNotEmpty) {
        folio = '$rawFolio-${remoteId.substring(0, remoteId.length < 6 ? remoteId.length : 6)}';
      }
      final values = <String, Object?>{
        'folio': folio,
        'supplier_id': supplierId,
        'subtotal': (data['subtotal'] as num?)?.toDouble() ?? 0,
        'discount': (data['discount'] as num?)?.toDouble() ?? 0,
        'total': (data['total'] as num?)?.toDouble() ?? 0,
        'paid': (data['paid'] as num?)?.toDouble() ?? 0,
        'payment_status': data['payment_status'] ?? 'PENDIENTE',
        'status': data['status'] ?? 'ORDERED',
        'payment_method': data['payment_method'] ?? 'EFECTIVO',
        'notes': data['notes'] ?? '',
        'received_at': data['received_at'] ?? DateTime.now().toUtc().toIso8601String(),
        'created_at': data['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
      };
      int purchaseId;
      if (mappedLocalId == null) {
        purchaseId = await tx.insert('purchases', values);
        await tx.insert('lectura_entity_map', {
          'entity': 'purchase', 'local_id': purchaseId, 'remote_id': remoteId, 'last_sequence': sequence,
        });
      } else {
        purchaseId = mappedLocalId;
        await tx.update('purchases', values, where: 'id=?', whereArgs: [purchaseId]);
        await tx.update('lectura_entity_map', {'last_sequence': sequence},
          where: 'entity=? AND local_id=?', whereArgs: ['purchase', purchaseId]);
      }
      await tx.delete('purchase_returns', where: 'purchase_id=?', whereArgs: [purchaseId]);
      await tx.delete('purchase_payments', where: 'purchase_id=?', whereArgs: [purchaseId]);
      await tx.delete('purchase_items', where: 'purchase_id=?', whereArgs: [purchaseId]);
      final localPurchaseItemIds = <int>[];
      for (final item in preparedItems) {
        final id = await tx.insert('purchase_items', {
          'purchase_id': purchaseId,
          'item_id': item['item_id'],
          'description': item['description'] ?? item['item_name'] ?? '',
          'quantity': item['quantity'] ?? 0,
          'received_quantity': item['received_quantity'] ?? item['quantity'] ?? 0,
          'unit_cost': item['unit_cost'] ?? 0,
          'line_total': item['line_total'] ?? 0,
          'returned_quantity': item['returned_quantity'] ?? 0,
        });
        localPurchaseItemIds.add(id);
      }
      final rawPayments = data['payments'];
      if (rawPayments is List) {
        for (final raw in rawPayments) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          await tx.insert('purchase_payments', {'purchase_id': purchaseId, ...value});
        }
      }
      final rawReturns = data['returns'];
      if (rawReturns is List) {
        for (final raw in rawReturns) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final rawReturnItems = value.remove('items');
          final returnId = await tx.insert('purchase_returns', {'purchase_id': purchaseId, ...value});
          if (rawReturnItems is List) {
            for (final rawItem in rawReturnItems) {
              if (rawItem is! Map) continue;
              final returnItem = Map<String, Object?>.from(rawItem.map((k,v)=>MapEntry(k.toString(),v)));
              final index = (returnItem['purchase_item_index'] as num?)?.toInt() ?? -1;
              if (index < 0 || index >= localPurchaseItemIds.length) continue;
              await tx.insert('purchase_return_items', {
                'return_id': returnId,
                'purchase_item_id': localPurchaseItemIds[index],
                'item_id': preparedItems[index]['item_id'],
                'quantity': returnItem['quantity'] ?? 0,
                'unit_cost': returnItem['unit_cost'] ?? 0,
                'line_total': returnItem['line_total'] ?? 0,
              });
            }
          }
        }
      }
      final rawCash = data['cash_movements'];
      if (rawCash is List) {
        for (final raw in rawCash) {
          if (raw is! Map) continue;
          final value = Map<String, Object?>.from(raw.map((k,v)=>MapEntry(k.toString(),v)));
          final duplicate = await tx.query(
            'cash_movements',
            columns: ['id'],
            where: 'movement_type=? AND amount=? AND concept=? AND created_at=?',
            whereArgs: [
              value['movement_type'], value['amount'], value['concept'], value['created_at'],
            ],
            limit: 1,
          );
          if (duplicate.isEmpty) await tx.insert('cash_movements', value);
        }
      }
    });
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
      final localScope = rows.first['value']?.toString() ?? '';
      await _recordDiagnostic(
        db,
        stage: 'validate_organization_scope',
        status: 'error',
        details: {
          'local_organization_scope': localScope,
          'license_organization_id': scope,
          'matches': false,
        },
        error: StateError('ORGANIZATION_SCOPE_MISMATCH'),
      );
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
      "AND entity NOT IN ('client','inventory_item','supplier','service_order','payment','order_part',"
      "'sale','purchase','cash_movement','cash_cut','inventory_movement','evidence')",
    )) ?? 0;
    return {'unresolved': unresolved, 'unsupported': unsupported};
  }
}
