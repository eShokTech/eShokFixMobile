// ignore_for_file: prefer_interpolation_to_compose_strings, use_null_aware_elements

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'multibranch_license_service.dart';

class EnterpriseIdentityException implements Exception {
  const EnterpriseIdentityException(this.message, {this.code, this.statusCode});
  final String message;
  final String? code;
  final int? statusCode;
  @override
  String toString() => message;
}

class EnterpriseIdentityPreparation {
  const EnterpriseIdentityPreparation({
    required this.isPrimaryDevice,
    required this.directoryReady,
    required this.waitingForPrimaryAdmin,
    required this.online,
    required this.serverRevision,
    this.message,
  });
  final bool isPrimaryDevice;
  final bool directoryReady;
  final bool waitingForPrimaryAdmin;
  final bool online;
  final int serverRevision;
  final String? message;
}

/// The company directory is owned by App Manager. Only the signed primary
/// device can mutate users; licensed members can download and authenticate.
class EnterpriseIdentityService {
  EnterpriseIdentityService({
    required this.db,
    required this.license,
    HttpClient? httpClient,
    this.timeout = const Duration(seconds: 12),
  }) : _httpClient = httpClient ?? HttpClient();

  final Database db;
  final MultibranchLicenseState license;
  final HttpClient _httpClient;
  final Duration timeout;
  bool _closed = false;
  bool _synchronizing = false;

  bool get isPrimaryDevice =>
      license.payload['device_role']?.toString().toLowerCase() == 'primary';

  String get _revisionKey => 'enterprise.identity.revision.' + license.organizationId;

  Uri get _baseUri {
    final parsed = Uri.tryParse(license.serverUrl.trim());
    if (parsed == null ||
        !parsed.hasAuthority ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty ||
        parsed.hasQuery ||
        parsed.hasFragment ||
        (parsed.path.isNotEmpty && parsed.path != '/')) {
      throw const EnterpriseIdentityException(
        'La dirección de App Manager guardada no es válida.',
        code: 'INVALID_GATEWAY_URL',
      );
    }
    final host = parsed.host.toLowerCase();
    final loopback = host == 'localhost' ||
        (InternetAddress.tryParse(host)?.isLoopback ?? false);
    if (parsed.scheme != 'https' &&
        !(parsed.scheme == 'http' && loopback)) {
      throw const EnterpriseIdentityException(
        'La conexión remota de App Manager debe utilizar HTTPS.',
        code: 'INSECURE_GATEWAY_URL',
      );
    }
    if (loopback && parsed.port == 8787) {
      return parsed.replace(port: 8788, path: '', query: null, fragment: null);
    }
    return parsed.replace(path: '', query: null, fragment: null);
  }

  Uri _route(String path) => _baseUri.resolve(path);

  Future<Map<String, Object?>> _post(
    String path,
    Map<String, Object?> payload,
  ) => _request('POST', path, payload);

  Future<Map<String, Object?>> _put(
    String path,
    Map<String, Object?> payload,
  ) => _request('PUT', path, payload);

  Future<Map<String, Object?>> _delete(
    String path,
    Map<String, Object?> payload,
  ) => _request('DELETE', path, payload);

  Future<Map<String, Object?>> _request(
    String method,
    String path,
    Map<String, Object?> payload,
  ) async {
    if (_closed) throw StateError('La conexión de identidad ya está cerrada.');
    final request = await _httpClient.openUrl(method, _route(path)).timeout(timeout);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.write(jsonEncode({
      ...payload,
      'activation_token': license.activationToken,
      'installation_id': license.installationId,
    }));

    final response = await request.close().timeout(timeout);
    final body = await utf8.decoder.bind(response).join().timeout(timeout);
    if (body.length > 1024 * 1024) {
      throw const EnterpriseIdentityException(
        'La respuesta del directorio de usuarios es demasiado grande.',
        code: 'RESPONSE_TOO_LARGE',
      );
    }

    Object? decoded;
    try {
      decoded = body.trim().isEmpty ? <String, Object?>{} : jsonDecode(body);
    } on FormatException {
      throw const EnterpriseIdentityException(
        'App Manager devolvió una respuesta que no se pudo leer.',
        code: 'INVALID_RESPONSE',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = decoded is Map ? decoded['detail'] : decoded;
      final detailMap = detail is Map ? detail : null;
      final code = detailMap?['code']?.toString();
      final message = detailMap?['message']?.toString() ??
          (detail is String ? detail : null) ??
          'App Manager respondió HTTP ' + response.statusCode.toString() + '.';
      throw EnterpriseIdentityException(
        message,
        code: code,
        statusCode: response.statusCode,
      );
    }
    if (response.isRedirect || decoded is! Map) {
      throw const EnterpriseIdentityException(
        'App Manager devolvió una respuesta inesperada.',
        code: 'INVALID_RESPONSE',
      );
    }
    return decoded.map((key, value) => MapEntry(key.toString(), value));
  }

  Future<int> _storedRevision() async {
    final rows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key=?',
      whereArgs: [_revisionKey],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    return int.tryParse(rows.first['value']?.toString() ?? '') ?? 0;
  }

  Future<void> _saveRevision(int revision) async {
    await db.insert(
      'settings',
      {'key': _revisionKey, 'value': revision.toString()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, Object?>> _pullUsers() =>
      _post('/api/v1/identity/users/pull', {'since_revision': 0});

  Future<EnterpriseIdentityPreparation> synchronize() async {
    if (_synchronizing) {
      final revision = await _storedRevision();
      final count = await _activeLocalUserCount();
      return EnterpriseIdentityPreparation(
        isPrimaryDevice: isPrimaryDevice,
        directoryReady: count > 0,
        waitingForPrimaryAdmin: !isPrimaryDevice && count == 0,
        online: false,
        serverRevision: revision,
        message: 'La sincronización del directorio ya está en curso.',
      );
    }

    _synchronizing = true;
    final cachedRevision = await _storedRevision();
    try {
      final initial = await _pullUsers();
      var users = _readUsers(initial);
      var revision = _readRevision(initial);

      if (isPrimaryDevice && users.isEmpty && revision == 0) {
        await _bootstrapLegacyPrimaryUsers();
        final refreshed = await _pullUsers();
        users = _readUsers(refreshed);
        revision = _readRevision(refreshed);
      } else if (isPrimaryDevice && users.isNotEmpty) {
        final added = await _publishLegacyEmployeesMissingFromDirectory(users);
        if (added) {
          final refreshed = await _pullUsers();
          users = _readUsers(refreshed);
          revision = _readRevision(refreshed);
        }
      }

      await _applyDirectory(users);
      await _saveRevision(revision);
      final activeCount = await _activeLocalUserCount();
      return EnterpriseIdentityPreparation(
        isPrimaryDevice: isPrimaryDevice,
        directoryReady: activeCount > 0,
        waitingForPrimaryAdmin: !isPrimaryDevice && activeCount == 0,
        online: true,
        serverRevision: revision,
        message: !isPrimaryDevice && activeCount == 0
            ? 'El administrador principal todavía no ha configurado los usuarios de la empresa.'
            : null,
      );
    } on EnterpriseIdentityException catch (error) {
      if (_isLicenseTermination(error)) {
        await MultibranchLicenseService.shared.markCurrentLicenseRevoked(
          reason: error.message,
        );
        rethrow;
      }
      return _offlinePreparation(
        cachedRevision: cachedRevision,
        message: error.message,
      );
    } on HandshakeException catch (error) {
      // TLS handshake failures (for example, a stopped tunnel or an expired
      // temporary certificate) are transport outages, never license revocation.
      // Keep the locally cached enterprise directory and allow local login.
      return _offlinePreparation(
        cachedRevision: cachedRevision,
        message: 'No se pudo establecer HTTPS con App Manager: ' + error.message,
      );
    } on SocketException catch (error) {
      return _offlinePreparation(
        cachedRevision: cachedRevision,
        message: 'No hay conexión con App Manager: ' + error.message,
      );
    } on TimeoutException {
      return _offlinePreparation(
        cachedRevision: cachedRevision,
        message: 'App Manager no respondió. Se conservará el último directorio sincronizado.',
      );
    } on HttpException catch (error) {
      return _offlinePreparation(
        cachedRevision: cachedRevision,
        message: 'No se pudo conectar con App Manager: ' + error.message,
      );
    } finally {
      _synchronizing = false;
    }
  }

  bool _isLicenseTermination(EnterpriseIdentityException error) {
    final value = ((error.code ?? '') + ' ' + error.message).toUpperCase();
    return value.contains('LICENSE_NOT_ACTIVE') ||
        value.contains('LICENSE_REVOKED') ||
        value.contains('LICENSE_EXPIRED') ||
        value.contains('DEVICE_DISABLED') ||
        value.contains('BRANCH_DISABLED') ||
        value.contains('INVALID_ACTIVATION') ||
        value.contains('AUTHORIZATION_TERMINATED');
  }

  Future<EnterpriseIdentityPreparation> _offlinePreparation({
    required int cachedRevision,
    required String message,
  }) async {
    if (!isPrimaryDevice && cachedRevision == 0) {
      await _disableUnlinkedLocalUsers();
    }
    final activeCount = await _activeLocalUserCount();
    final cachedDirectoryAvailable = cachedRevision > 0 && activeCount > 0;
    final primaryLocalFallback = isPrimaryDevice && activeCount > 0;
    final ready = cachedDirectoryAvailable || primaryLocalFallback;
    return EnterpriseIdentityPreparation(
      isPrimaryDevice: isPrimaryDevice,
      directoryReady: ready,
      waitingForPrimaryAdmin: !isPrimaryDevice && !ready,
      online: false,
      serverRevision: cachedRevision,
      message: ready
          ? 'App Manager no está disponible. Se utilizará el último directorio guardado.'
          : message,
    );
  }

  List<Map<String, Object?>> _readUsers(Map<String, Object?> response) {
    final raw = response['users'];
    if (raw == null) return const [];
    if (raw is! List) {
      throw const EnterpriseIdentityException(
        'App Manager devolvió una lista de usuarios inválida.',
        code: 'INVALID_USER_DIRECTORY',
      );
    }
    return raw.whereType<Map>().map((item) {
      return item.map((key, value) => MapEntry(key.toString(), value));
    }).toList();
  }

  int _readRevision(Map<String, Object?> response) {
    final value = response['server_revision'];
    if (value is! num || value < 0) {
      throw const EnterpriseIdentityException(
        'App Manager no devolvió la revisión del directorio.',
        code: 'INVALID_USER_REVISION',
      );
    }
    return value.toInt();
  }

  Future<List<Map<String, Object?>>> _localUsers() => db.query(
        'users',
        where: "active=1 AND COALESCE(password_hash,'') != ''",
        orderBy: 'id ASC',
      );

  Future<int> _activeLocalUserCount() async {
    final rows = await db.rawQuery(
      "SELECT COUNT(*) total FROM users WHERE active=1 AND COALESCE(password_hash,'') != ''",
    );
    return (rows.first['total'] as num).toInt();
  }

  Future<void> _bootstrapLegacyPrimaryUsers() async {
    final localUsers = await _localUsers();
    if (localUsers.isEmpty) return;
    final admins = localUsers.where(
      (row) => (row['role']?.toString().toUpperCase() ?? '') == 'ADMIN',
    ).toList();
    if (admins.length != 1) {
      throw const EnterpriseIdentityException(
        'Este teléfono tiene más de una cuenta ADMIN. Conserva una sola cuenta administradora principal antes de sincronizar las sucursales.',
        code: 'MULTIPLE_LOCAL_ADMINS',
      );
    }

    final admin = admins.single;
    final bootstrap = await _post('/api/v1/identity/users/bootstrap', {
      'username': admin['username']?.toString() ?? '',
      'display_name': admin['display_name']?.toString() ?? '',
      'pin_salt': admin['password_salt']?.toString() ?? '',
      'pin_hash': admin['password_hash']?.toString() ?? '',
    });
    final remoteAdmin = bootstrap['user'];
    if (remoteAdmin is! Map || remoteAdmin['user_id'] == null) {
      throw const EnterpriseIdentityException(
        'App Manager no confirmó el administrador principal.',
        code: 'INVALID_BOOTSTRAP_RESPONSE',
      );
    }
    await db.update(
      'users',
      {'enterprise_user_id': remoteAdmin['user_id'].toString()},
      where: 'id=?',
      whereArgs: [admin['id']],
    );

    for (final user in localUsers) {
      if (user['id'] == admin['id']) continue;
      final role = user['role']?.toString().toUpperCase() ?? '';
      if (role == 'ADMIN') {
        throw const EnterpriseIdentityException(
          'Hay más de una cuenta administradora local. La empresa solo admite un ADMIN.',
          code: 'MULTIPLE_LOCAL_ADMINS',
        );
      }
      final created = await _createRemoteUserFromLocal(user);
      await db.update(
        'users',
        {'enterprise_user_id': created['user_id']?.toString()},
        where: 'id=?',
        whereArgs: [user['id']],
      );
    }
  }

  Future<bool> _publishLegacyEmployeesMissingFromDirectory(
    List<Map<String, Object?>> remoteUsers,
  ) async {
    final remoteNames = remoteUsers
        .map((user) => user['username']?.toString().toLowerCase())
        .whereType<String>()
        .toSet();
    final localUsers = await _localUsers();
    var changed = false;
    for (final user in localUsers) {
      final username = user['username']?.toString() ?? '';
      if (remoteNames.contains(username.toLowerCase())) continue;
      if ((user['role']?.toString().toUpperCase() ?? '') == 'ADMIN') continue;
      final created = await _createRemoteUserFromLocal(user);
      await db.update(
        'users',
        {'enterprise_user_id': created['user_id']?.toString()},
        where: 'id=?',
        whereArgs: [user['id']],
      );
      changed = true;
    }
    return changed;
  }

  Future<Map<String, Object?>> _createRemoteUserFromLocal(
    Map<String, Object?> user,
  ) async {
    final username = user['username']?.toString() ?? '';
    final role = user['role']?.toString().toUpperCase() ?? '';
    if (!const {'ENCARGADO', 'TECNICO', 'CAJA'}.contains(role)) {
      throw EnterpriseIdentityException(
        'El usuario @' + username + ' tiene un rol no compatible con el directorio central.',
        code: 'UNSUPPORTED_LOCAL_ROLE',
      );
    }
    return _post('/api/v1/identity/users', {
      'username': username,
      'display_name': user['display_name']?.toString() ?? '',
      'role': role,
      'pin_salt': user['password_salt']?.toString() ?? '',
      'pin_hash': user['password_hash']?.toString() ?? '',
    });
  }

  Future<void> _applyDirectory(List<Map<String, Object?>> remoteUsers) async {
    final remoteIds = <String>{};
    final remoteNames = <String>{};
    await db.transaction((tx) async {
      for (final remote in remoteUsers) {
        final remoteId = remote['user_id']?.toString();
        final username = remote['username']?.toString().trim() ?? '';
        final displayName = remote['display_name']?.toString().trim() ?? '';
        final role = remote['role']?.toString().toUpperCase() ?? '';
        if (remoteId == null ||
            remoteId.isEmpty ||
            username.isEmpty ||
            displayName.isEmpty ||
            !const {'ADMIN', 'ENCARGADO', 'TECNICO', 'CAJA'}.contains(role)) {
          throw const EnterpriseIdentityException(
            'App Manager devolvió un usuario incompleto o con rol inválido.',
            code: 'INVALID_USER_RECORD',
          );
        }
        remoteIds.add(remoteId);
        remoteNames.add(username.toLowerCase());
        final deleted = remote['deleted_at'] != null;
        final active = remote['active'] == true && !deleted;
        final salt = active ? remote['pin_salt']?.toString() ?? '' : '';
        final hash = active ? remote['pin_hash']?.toString() ?? '' : '';
        if (active && (salt.isEmpty || hash.isEmpty)) {
          throw const EnterpriseIdentityException(
            'Un usuario activo llegó sin credenciales derivadas. No se modificó el directorio local.',
            code: 'MISSING_USER_CREDENTIALS',
          );
        }

        final byRemoteId = await tx.query(
          'users',
          where: 'enterprise_user_id=?',
          whereArgs: [remoteId],
          limit: 1,
        );
        final match = byRemoteId.isNotEmpty
            ? byRemoteId
            : await tx.query(
                'users',
                where: 'username=? COLLATE NOCASE',
                whereArgs: [username],
                limit: 1,
              );
        final now = DateTime.now().toIso8601String();
        final values = <String, Object?>{
          'enterprise_user_id': remoteId,
          'enterprise_deleted': deleted ? 1 : 0,
          'username': username,
          'display_name': displayName,
          'role': role,
          'active': active ? 1 : 0,
          'password_salt': salt,
          'password_hash': hash,
          'failed_attempts': 0,
          'locked_until': null,
          'last_login_at': remote['last_login_at']?.toString(),
        };

        if (match.isEmpty && deleted) continue;
        if (match.isEmpty) {
          values['created_at'] = remote['created_at']?.toString() ?? now;
          await tx.insert('users', values);
        } else {
          final local = match.first;
          final credentialsChanged =
              (local['password_salt']?.toString() ?? '') != salt ||
              (local['password_hash']?.toString() ?? '') != hash ||
              (local['role']?.toString().toUpperCase() ?? '') != role;
          await tx.update('users', values, where: 'id=?', whereArgs: [local['id']]);
          if (!active || credentialsChanged) {
            await tx.update(
              'auth_sessions',
              {'revoked_at': now},
              where: 'user_id=? AND revoked_at IS NULL',
              whereArgs: [local['id']],
            );
          }
        }
      }

      final localRows = await tx.query('users');
      for (final local in localRows) {
        final localId = local['enterprise_user_id']?.toString() ?? '';
        final localName = local['username']?.toString().toLowerCase() ?? '';
        if (remoteIds.contains(localId) || remoteNames.contains(localName)) continue;
        await tx.update(
          'users',
          {
            'active': 0,
            'password_salt': '',
            'password_hash': '',
            'failed_attempts': 0,
            'locked_until': null,
          },
          where: 'id=?',
          whereArgs: [local['id']],
        );
        await tx.update(
          'auth_sessions',
          {'revoked_at': DateTime.now().toIso8601String()},
          where: 'user_id=? AND revoked_at IS NULL',
          whereArgs: [local['id']],
        );
      }
    });
  }

  Future<void> _disableUnlinkedLocalUsers() async {
    await db.transaction((tx) async {
      final rows = await tx.query(
        'users',
        where: "COALESCE(enterprise_user_id,'') = ''",
      );
      for (final row in rows) {
        await tx.update(
          'users',
          {
            'active': 0,
            'password_salt': '',
            'password_hash': '',
            'failed_attempts': 0,
            'locked_until': null,
          },
          where: 'id=?',
          whereArgs: [row['id']],
        );
        await tx.update(
          'auth_sessions',
          {'revoked_at': DateTime.now().toIso8601String()},
          where: 'user_id=? AND revoked_at IS NULL',
          whereArgs: [row['id']],
        );
      }
    });
  }

  Future<String?> bootstrapInitialAdmin({
    required String username,
    required String displayName,
    required String pinSalt,
    required String pinHash,
  }) async {
    _requirePrimary();
    Map<String, Object?> response;
    try {
      response = await _post('/api/v1/identity/users/bootstrap', {
        'username': username.trim(),
        'display_name': displayName.trim(),
        'pin_salt': pinSalt,
        'pin_hash': pinHash,
      });
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    } on HttpException {
      return null;
    } on EnterpriseIdentityException catch (error) {
      if ((error.statusCode ?? 0) >= 500) return null;
      rethrow;
    }
    final user = response['user'];
    if (user is! Map || user['user_id'] == null) {
      throw const EnterpriseIdentityException(
        'App Manager no confirmó el administrador principal.',
        code: 'INVALID_BOOTSTRAP_RESPONSE',
      );
    }
    final revision = response['server_revision'];
    if (revision is num) {
      await _saveRevision(revision.toInt());
    } else {
      // The server's idempotent bootstrap response may omit the revision.
      // Re-read the full directory to obtain the canonical revision.
      final directory = await _pullUsers();
      await _saveRevision(_readRevision(directory));
    }
    return user['user_id'].toString();
  }

  Future<Map<String, Object?>> createUser({
    required String username,
    required String displayName,
    required String role,
    required String pinSalt,
    required String pinHash,
  }) async {
    _requirePrimary();
    final response = await _post('/api/v1/identity/users', {
      'username': username.trim(),
      'display_name': displayName.trim(),
      'role': role.toUpperCase(),
      'pin_salt': pinSalt,
      'pin_hash': pinHash,
    });
    await _saveRevision(_readRevision(response));
    final user = response['user'];
    if (user is! Map) {
      throw const EnterpriseIdentityException(
        'App Manager no confirmó la creación del usuario.',
        code: 'INVALID_CREATE_RESPONSE',
      );
    }
    return user.map((key, value) => MapEntry(key.toString(), value));
  }

  Future<void> updateUser({
    required String remoteUserId,
    required String displayName,
    required String role,
    required bool active,
    String? pinSalt,
    String? pinHash,
  }) async {
    _requirePrimary();
    if (remoteUserId.isEmpty) {
      throw const EnterpriseIdentityException(
        'El usuario todavía no está vinculado al directorio central. Sincroniza e inténtalo de nuevo.',
        code: 'USER_NOT_LINKED',
      );
    }
    final response = await _put('/api/v1/identity/users/' + remoteUserId, {
      'display_name': displayName.trim(),
      'role': role.toUpperCase(),
      'active': active,
      if (pinSalt != null) 'pin_salt': pinSalt,
      if (pinHash != null) 'pin_hash': pinHash,
    });
    await _saveRevision(_readRevision(response));
  }

  Future<void> deleteUser({required String remoteUserId}) async {
    _requirePrimary();
    if (remoteUserId.isEmpty) {
      throw const EnterpriseIdentityException(
        'El usuario todavía no está vinculado al directorio central. Sincroniza e inténtalo de nuevo.',
        code: 'USER_NOT_LINKED',
      );
    }
    final response = await _delete('/api/v1/identity/users/' + remoteUserId, const {});
    await _saveRevision(_readRevision(response));
  }

  void _requirePrimary() {
    if (!isPrimaryDevice) {
      throw const EnterpriseIdentityException(
        'Los usuarios de la empresa solo se administran desde el teléfono principal.',
        code: 'PRIMARY_DEVICE_REQUIRED',
        statusCode: 403,
      );
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _httpClient.close(force: true);
  }
}
