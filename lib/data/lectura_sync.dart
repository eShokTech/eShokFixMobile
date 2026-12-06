import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter/widgets.dart';

import 'local_store.dart';

const _licenseStateKey = 'eshok.license.state.v1';
const _installationIdKey = 'eshok.license.installation_id.v1';
const _serverUrlKey = 'eshok.license.server_url.v1';

class LecturaSyncSnapshot {
  const LecturaSyncSnapshot({
    this.syncing = false,
    this.connected = false,
    this.pendingOperations = 0,
    this.serverPendingChanges = 0,
    this.conflicts = 0,
    this.sent = 0,
    this.received = 0,
    this.message = 'Lectura todavía no está configurada.',
    this.lastSyncAt,
  });

  final bool syncing;
  final bool connected;
  final int pendingOperations;
  final int serverPendingChanges;
  final int conflicts;
  final int sent;
  final int received;
  final String message;
  final DateTime? lastSyncAt;

  String get label {
    if (syncing) return 'Sincronizando';
    if (connected) return pendingOperations > 0 ? 'Conectado · pendiente' : 'Conectado';
    return message;
  }
}

class _LecturaCredentials {
  const _LecturaCredentials({
    required this.baseUrl,
    required this.activationToken,
    required this.installationId,
  });

  final String baseUrl;
  final String activationToken;
  final String installationId;
}

/// Offline-first Lectura transport. The local SQLite transaction is the source
/// of truth for pending writes and the pull cursor is committed atomically with
/// the changes applied to the local tables.
class LecturaSyncService with WidgetsBindingObserver {
  LecturaSyncService({
    required this.store,
    required this.credentialsStore,
    HttpClient? httpClient,
    this.pollInterval = const Duration(seconds: 15),
  }) : _http = httpClient ?? HttpClient() {
    _http.connectionTimeout = const Duration(seconds: 12);
  }

  final LocalStore store;
  final LicenseKeyValueStore credentialsStore;
  final HttpClient _http;
  final Duration pollInterval;
  final ValueNotifier<LecturaSyncSnapshot> state =
      ValueNotifier(const LecturaSyncSnapshot());

  Timer? _timer;
  WebSocket? _socket;
  bool _connectingSocket = false;
  bool _started = false;
  bool _running = false;
  bool _disposed = false;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(syncNow());
    _timer = Timer.periodic(pollInterval, (_) => unawaited(syncNow()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(syncNow());
    }
  }

  Future<void> syncNow() async {
    if (_disposed || _running) return;
    _running = true;
    final previous = state.value;
    state.value = LecturaSyncSnapshot(
      syncing: true,
      connected: previous.connected,
      pendingOperations: await store.lecturaPendingCount(),
      conflicts: await store.lecturaConflictCount(),
      message: 'Conectando con App Manager…',
      lastSyncAt: previous.lastSyncAt,
    );

    var sent = 0;
    var received = 0;
    try {
      await store.ensureLegacyClientsQueued();
      final credentials = await _loadCredentials();
      if (credentials == null) {
        state.value = LecturaSyncSnapshot(
          pendingOperations: await store.lecturaPendingCount(),
          conflicts: await store.lecturaConflictCount(),
          message: 'Activa la licencia empresarial y configura la URL HTTPS de App Manager.',
          lastSyncAt: previous.lastSyncAt,
        );
        return;
      }

      final pending = await store.pendingLecturaOperations(limit: 100);
      for (final row in pending) {
        final payloadValue = jsonDecode(row['payload_json'] as String);
        if (payloadValue is! Map) {
          throw const FormatException('La cola local contiene una operación sin payload válido.');
        }
        final operation = <String, Object?>{
          'operation_id': row['operation_id'],
          'entity_type': row['entity_type'],
          'entity_id': row['entity_id'],
          'action': row['action'],
          'payload': Map<String, Object?>.from(payloadValue),
          'base_sequence': (row['base_sequence'] as num).toInt(),
        };
        try {
          final result = await _postJson(
            credentials,
            '/api/v1/lectura/operations',
            {'operation': operation},
          );
          final sequence = _intValue(result['sequence']);
          if (sequence == null || sequence < 1) {
            throw const FormatException('App Manager no devolvió una secuencia válida.');
          }
          await store.markLecturaOperationSent(
            (row['id'] as num).toInt(),
            sequence,
            conflict: result['conflict'] == true,
            conflictWithSequence: _intValue(result['conflict_with_sequence']),
          );
          sent++;
        } catch (error) {
          await store.markLecturaOperationFailed((row['id'] as num).toInt(), '$error');
          rethrow;
        }
      }

      var cursor = await store.lecturaCursor();
      var hasMore = true;
      var pages = 0;
      while (hasMore && pages < 20) {
        final result = await _postJson(
          credentials,
          '/api/v1/lectura/changes',
          {'after': cursor, 'limit': 200},
        );
        final rawChanges = result['changes'];
        if (rawChanges is! List) {
          throw const FormatException('App Manager devolvió una lista de cambios inválida.');
        }
        final changes = rawChanges
            .whereType<Map>()
            .map((change) => Map<String, Object?>.from(change))
            .toList(growable: false);
        final nextCursor = _intValue(result['next_cursor']);
        if (nextCursor == null || nextCursor < cursor) {
          throw const FormatException('El cursor remoto no es válido o retrocedió.');
        }
        await store.applyLecturaBatch(changes, nextCursor);
        cursor = nextCursor;
        received += changes.length;
        hasMore = result['has_more'] == true;
        pages++;
        if (hasMore && nextCursor == 0) {
          throw const FormatException('El servidor indicó más páginas sin avanzar el cursor.');
        }
      }

      final status = await _postJson(
        credentials,
        '/api/v1/lectura/status',
        const {},
      );
      if (status['authorized'] != true) {
        throw const HttpException('El servidor no confirmó la autorización de Lectura.');
      }
      unawaited(_ensureListener(credentials));
      state.value = LecturaSyncSnapshot(
        connected: true,
        pendingOperations: await store.lecturaPendingCount(),
        serverPendingChanges: _intValue(status['pending_changes']) ?? 0,
        conflicts: await store.lecturaConflictCount(),
        sent: sent,
        received: received,
        message: 'Lectura conectada con App Manager.',
        lastSyncAt: DateTime.now(),
      );
    } catch (error) {
      state.value = LecturaSyncSnapshot(
        connected: false,
        pendingOperations: await store.lecturaPendingCount(),
        conflicts: await store.lecturaConflictCount(),
        sent: sent,
        received: received,
        message: _friendlyError(error),
        lastSyncAt: previous.lastSyncAt,
      );
    } finally {
      _running = false;
    }
  }

  Future<void> _ensureListener(_LecturaCredentials credentials) async {
    if (_disposed || _socket != null || _connectingSocket) return;
    _connectingSocket = true;
    WebSocket? candidate;
    try {
      final base = Uri.parse(credentials.baseUrl);
      final socketUri = base.replace(
        scheme: base.scheme == 'https' ? 'wss' : 'ws',
        path: '/api/v1/lectura/listen',
        query: null,
        fragment: null,
      );
      candidate = await WebSocket.connect(
        socketUri.toString(),
      ).timeout(const Duration(seconds: 15));
      if (_disposed) {
        await candidate.close();
        return;
      }
      final socket = candidate;
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 20);
      socket.add(jsonEncode({
        'activation_token': credentials.activationToken,
        'installation_id': credentials.installationId,
      }));
      socket.listen(
        (frame) {
          if (frame is! String || _disposed) return;
          try {
            final message = jsonDecode(frame);
            if (message is Map && message['type'] == 'noise') {
              unawaited(syncNow());
            }
          } on FormatException {
            // Ignore malformed advisory frames; durable HTTP pull is authoritative.
          }
        },
        onError: (Object error) {
          if (identical(_socket, socket)) _socket = null;
          unawaited(socket.close());
        },
        onDone: () {
          if (identical(_socket, socket)) _socket = null;
        },
        cancelOnError: true,
      );
    } catch (_) {
      if (candidate != null) {
        try {
          await candidate.close();
        } catch (_) {
          // The next scheduled sync will establish a fresh listener.
        }
      }
      _socket = null;
    } finally {
      _connectingSocket = false;
    }
  }

  Future<_LecturaCredentials?> _loadCredentials() async {
    final rawState = await credentialsStore.read(_licenseStateKey);
    final installationId = await credentialsStore.read(_installationIdKey);
    if (rawState == null || installationId == null || installationId.isEmpty) {
      return null;
    }
    final decoded = jsonDecode(rawState);
    if (decoded is! Map) return null;
    final activationToken = decoded['activation_token'];
    if (activationToken is! String || activationToken.length < 20) {
      return null;
    }

    final savedUrl = await credentialsStore.read(_serverUrlKey);
    if (savedUrl == null || savedUrl.trim().isEmpty) return null;
    final uri = Uri.tryParse(savedUrl.trim());
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty || uri.path.isNotEmpty && uri.path != '/') {
      throw const FormatException('La URL guardada de App Manager no es válida.');
    }
    if (uri.scheme != 'https') {
      final host = uri.host.toLowerCase();
      final local = host == 'localhost' || host == '127.0.0.1' || host == '::1';
      if (uri.scheme != 'http' || !local) {
        throw const FormatException('Lectura requiere HTTPS para conexiones remotas.');
      }
    }
    final baseUrl = uri.replace(path: '', query: null, fragment: null).toString().replaceFirst(RegExp(r'/$'), '');
    return _LecturaCredentials(
      baseUrl: baseUrl,
      activationToken: activationToken,
      installationId: installationId,
    );
  }

  Future<Map<String, Object?>> _postJson(
    _LecturaCredentials credentials,
    String path,
    Map<String, Object?> body,
  ) async {
    final request = await _http
        .postUrl(Uri.parse('${credentials.baseUrl}$path'))
        .timeout(const Duration(seconds: 20));
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.add(utf8.encode(jsonEncode({
      'activation_token': credentials.activationToken,
      'installation_id': credentials.installationId,
      ...body,
    })));
    final response = await request.close().timeout(const Duration(seconds: 20));
    final responseText = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 20));
    Object? decoded;
    if (responseText.isNotEmpty) {
      try {
        decoded = jsonDecode(responseText);
      } on FormatException {
        throw const FormatException('App Manager devolvió una respuesta que no es JSON.');
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'App Manager respondió HTTP ${response.statusCode}.';
      if (decoded is Map) {
        final detail = decoded['detail'];
        if (detail is Map && detail['message'] is String) {
          message = detail['message'] as String;
        } else if (detail is String) {
          message = detail;
        }
      }
      throw HttpException(message, uri: Uri.parse('${credentials.baseUrl}$path'));
    }
    if (decoded is! Map) {
      throw const FormatException('App Manager devolvió una respuesta vacía o inválida.');
    }
    return Map<String, Object?>.from(decoded);
  }

  int? _intValue(Object? value) => value is int ? value : value is num ? value.toInt() : null;

  String _friendlyError(Object error) {
    final text = '$error';
    if (text.contains('401') || text.toLowerCase().contains('autoriz')) {
      return 'App Manager rechazó el dispositivo. Revisa su activación empresarial.';
    }
    if (text.contains('SocketException') || text.contains('Connection refused')) {
      return 'Sin conexión con App Manager. Los cambios permanecen guardados en el teléfono.';
    }
    return 'Lectura no pudo sincronizar: $text';
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(socket.close());
    _http.close(force: true);
    state.dispose();
  }
}
