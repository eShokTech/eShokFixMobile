import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';

import 'enterprise_identity_service.dart';
import 'secure_storage.dart';

class AuthUser {
  const AuthUser({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    this.permissions = const <String>{},
  });

  final int id;
  final String username;
  final String displayName;
  final String role;
  final Set<String> permissions;

  factory AuthUser.fromRow(Map<String, Object?> row) {
    final raw = row['permissions_json'] as String? ?? '';
    Set<String> permissions = <String>{};
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) permissions = decoded.whereType<String>().toSet();
      } catch (_) {}
    }
    if (raw.isEmpty) {
      permissions = rolePermissionsForLegacy((row['role'] as String).toUpperCase());
    }
    return AuthUser(
      id: row['id'] as int,
      username: row['username'] as String,
      displayName: row['display_name'] as String,
      role: (row['role'] as String).toUpperCase(),
      permissions: permissions,
    );
  }

  static Set<String> rolePermissionsForLegacy(String role) =>
      AuthService.rolePermissions[role] ??
      AuthService.legacyRolePermissions[role] ??
      <String>{};
}

class AuthService {
  AuthService(
    this.db, {
    FlutterSecureStorage? secureStorage,
    this.enterpriseIdentity,
  }) : _secureStorage = secureStorage ?? appSecureStorage;

  final Database db;
  final FlutterSecureStorage _secureStorage;
  final EnterpriseIdentityService? enterpriseIdentity;

  bool get canManageEnterpriseUsers =>
      enterpriseIdentity?.isPrimaryDevice ?? true;

  Future<EnterpriseIdentityPreparation?> prepareEnterpriseIdentity() =>
      enterpriseIdentity?.synchronize() ?? Future.value(null);

  Future<void> refreshEnterpriseDirectory() async {
    await enterpriseIdentity?.synchronize();
  }

  Future<void> close() async {
    await enterpriseIdentity?.close();
  }

  static const sessionKey = 'eshokfix.auth.session';
  static const passwordIterations = 120000;
  static const sessionLifetime = Duration(hours: 12);
  static const idleLifetime = Duration(minutes: 30);
  static const maxFailedAttempts = 5;
  static const lockDuration = Duration(minutes: 15);

  static const rolePermissions = <String, Set<String>>{
    'ADMIN': {'*'},
    'CAJA': {
      'dashboard.view', 'clients.view', 'settings.read', 'orders.view',
      'orders.pay', 'orders.payments.view', 'inventory.view', 'sales.view',
      'sales.manage', 'cash.view', 'cash.manage', 'warranties.view',
      'reports.view', 'reports.overview.view', 'reports.sales.view',
      'reports.finance.view',
    },
  };

  static const legacyRolePermissions = <String, Set<String>>{
    'ENCARGADO': {
      'dashboard.view', 'clients.view', 'clients.manage', 'clients.delete',
      'orders.cancel', 'orders.view', 'orders.manage', 'orders.authorize',
      'orders.pay', 'orders.payments.view', 'inventory.view', 'inventory.manage',
      'inventory.cost.view', 'sales.view', 'sales.manage', 'cash.view',
      'cash.manage', 'purchases.view', 'purchases.manage', 'warranties.view',
      'reports.view', 'settings.read', 'settings.view', 'settings.manage',
      'users.manage',
    },
    'TECNICO': {
      'dashboard.view', 'clients.view', 'clients.manage', 'settings.read',
      'orders.view', 'orders.manage', 'orders.authorize', 'orders.payments.view',
      'inventory.view', 'warranties.view',
    },
  };

  static bool can(String role, String permission) {
    final permissions = rolePermissions[role.toUpperCase()] ??
        legacyRolePermissions[role.toUpperCase()];
    return permissions?.contains('*') == true ||
        permissions?.contains(permission) == true;
  }

  static const availablePermissions = <String>[
    'dashboard.view', 'clients.view', 'clients.manage', 'clients.delete',
    'orders.view', 'orders.manage', 'orders.authorize', 'orders.cancel',
    'orders.pay', 'orders.payments.view', 'inventory.view', 'inventory.manage',
    'inventory.cost.view', 'sales.view', 'sales.manage', 'cash.view',
    'cash.manage', 'purchases.view', 'purchases.manage', 'warranties.view',
    'reports.view', 'reports.overview.view', 'reports.orders.view',
    'reports.sales.view', 'reports.finance.view', 'reports.inventory.view',
    'reports.customers.view', 'reports.export', 'settings.read',
    'settings.view', 'settings.manage', 'users.manage',
  ];

  Future<bool> needsInitialSetup() async {
    final rows = await db.rawQuery(
      "SELECT COUNT(*) total FROM users WHERE COALESCE(password_hash,'') != ''",
    );
    return ((rows.first['total'] as num).toInt()) == 0;
  }

  Future<void> createInitialAdmin({
    required String username,
    required String displayName,
    required String password,
  }) async {
    _validateCredentials(username, displayName, password);
    if (enterpriseIdentity != null && !enterpriseIdentity!.isPrimaryDevice) {
      throw StateError('Una sucursal secundaria no puede crear un administrador. Espera a que el teléfono principal configure el taller.');
    }

    final salt = _randomBytes(16);
    final hash = _derive(password, salt);
    final remoteUserId = await enterpriseIdentity?.bootstrapInitialAdmin(
      username: username.trim(),
      displayName: displayName.trim(),
      pinSalt: base64Encode(salt),
      pinHash: base64Encode(hash),
    );

    await db.transaction((tx) async {
      final rows = await tx.rawQuery(
        "SELECT COUNT(*) total FROM users WHERE COALESCE(password_hash,'') != ''",
      );
      if ((rows.first['total'] as num).toInt() != 0) {
        throw StateError('La configuración inicial ya fue completada.');
      }
      final existing = await tx.query(
        'users',
        where: 'username=? COLLATE NOCASE',
        whereArgs: [username.trim()],
        limit: 1,
      );
      final values = <String, Object?>{
        'username': username.trim(),
        'display_name': displayName.trim(),
        'role': 'ADMIN',
        'active': 1,
        'password_salt': base64Encode(salt),
        'password_hash': base64Encode(hash),
        'enterprise_user_id': remoteUserId,
        'failed_attempts': 0,
        'locked_until': null,
        'last_login_at': null,
      };
      if (existing.isEmpty) {
        values['created_at'] = DateTime.now().toIso8601String();
        await tx.insert('users', values);
      } else {
        await tx.update(
          'users',
          values,
          where: 'id=?',
          whereArgs: [existing.first['id']],
        );
      }
    });
  }

  Future<bool> verifyAdministratorPin(String pin) async {
    _validatePassword(pin);
    final admins = await db.query(
      'users',
      where: "UPPER(role)='ADMIN' AND active=1 AND COALESCE(password_hash,'') != ''",
      orderBy: 'id ASC',
    );
    if (admins.isEmpty) {
      throw StateError('No hay una cuenta administradora activa con PIN configurado.');
    }
    final now = DateTime.now();
    for (final admin in admins) {
      final lockedUntil = admin['locked_until'] as String?;
      if (lockedUntil != null &&
          DateTime.tryParse(lockedUntil)?.isAfter(now) == true) {
        continue;
      }
      final saltText = admin['password_salt'] as String? ?? '';
      final hashText = admin['password_hash'] as String? ?? '';
      if (saltText.isEmpty || hashText.isEmpty) continue;
      final expected = base64Decode(hashText);
      final actual = _derive(pin, base64Decode(saltText));
      if (_constantTimeEquals(expected, actual)) {
        await db.update('users', {
          'failed_attempts': 0,
          'locked_until': null,
        }, where: 'id=?', whereArgs: [admin['id']]);
        return true;
      }
    }

    final admin = admins.first;
    final attempts = ((admin['failed_attempts'] as num?)?.toInt() ?? 0) + 1;
    final locked = attempts >= maxFailedAttempts
        ? now.add(lockDuration).toIso8601String()
        : null;
    await db.update('users', {
      'failed_attempts': attempts >= maxFailedAttempts ? 0 : attempts,
      'locked_until': locked,
    }, where: 'id=?', whereArgs: [admin['id']]);
    throw StateError(locked == null
        ? 'PIN de administrador incorrecto.'
        : 'Demasiados intentos. El PIN administrador quedó bloqueado durante 15 minutos.');
  }

  Future<AuthUser?> login(String username, String password) async {
    await enterpriseIdentity?.synchronize();
    final rows = await db.query('users',
        where: 'username=? COLLATE NOCASE', whereArgs: [username.trim()], limit: 1);
    if (rows.isEmpty) {
      _derive(password, _randomBytes(16));
      return null;
    }
    final row = rows.first;
    if ((row['active'] as num?)?.toInt() != 1) {
      throw StateError('Esta cuenta está desactivada. Contacta al administrador.');
    }
    final lockedUntil = row['locked_until'] as String?;
    if (lockedUntil != null &&
        DateTime.tryParse(lockedUntil)?.isAfter(DateTime.now()) == true) {
      throw StateError('Cuenta bloqueada temporalmente. Intenta más tarde.');
    }
    final saltText = row['password_salt'] as String? ?? '';
    final hashText = row['password_hash'] as String? ?? '';
    if (saltText.isEmpty || hashText.isEmpty) {
      throw StateError('Esta cuenta aún no tiene contraseña. Solicita al administrador que la configure.');
    }
    final expected = base64Decode(hashText);
    final actual = _derive(password, base64Decode(saltText));
    if (!_constantTimeEquals(expected, actual)) {
      final attempts = ((row['failed_attempts'] as num?)?.toInt() ?? 0) + 1;
      final locked = attempts >= maxFailedAttempts
          ? DateTime.now().add(lockDuration).toIso8601String()
          : null;
      await db.update('users', {
        'failed_attempts': attempts >= maxFailedAttempts ? 0 : attempts,
        'locked_until': locked,
      }, where: 'id=?', whereArgs: [row['id']]);
      throw StateError(locked == null
          ? 'Usuario o contraseña incorrectos.'
          : 'Demasiados intentos. La cuenta se bloqueó durante 15 minutos.');
    }

    final now = DateTime.now();
    final token = _randomToken();
    await db.transaction((tx) async {
      await tx.update('auth_sessions', {
        'revoked_at': now.toIso8601String(),
      }, where: 'user_id=? AND revoked_at IS NULL', whereArgs: [row['id']]);
      await tx.update('users', {
        'failed_attempts': 0,
        'locked_until': null,
        'last_login_at': now.toIso8601String(),
      }, where: 'id=?', whereArgs: [row['id']]);
      await tx.insert('auth_sessions', {
        'user_id': row['id'],
        'token_hash': sha256.convert(utf8.encode(token)).toString(),
        'created_at': now.toIso8601String(),
        'last_seen_at': now.toIso8601String(),
        'expires_at': now.add(sessionLifetime).toIso8601String(),
        'revoked_at': null,
      });
    });
    await _secureStorage.write(key: sessionKey, value: token);
    return AuthUser.fromRow(row);
  }

  Future<AuthUser?> restoreSession() async {
    final token = await _secureStorage.read(key: sessionKey);
    if (token == null || token.isEmpty) return null;
    final digest = sha256.convert(utf8.encode(token)).toString();
    final rows = await db.rawQuery('''
      SELECT u.* , s.id session_id, s.last_seen_at, s.expires_at
      FROM auth_sessions s JOIN users u ON u.id=s.user_id
      WHERE s.token_hash=? AND s.revoked_at IS NULL LIMIT 1
    ''', [digest]);
    if (rows.isEmpty) {
      await _secureStorage.delete(key: sessionKey);
      return null;
    }
    final row = rows.first;
    final now = DateTime.now();
    final lastSeen = DateTime.tryParse(row['last_seen_at'] as String? ?? '');
    final expires = DateTime.tryParse(row['expires_at'] as String? ?? '');
    final active = (row['active'] as num?)?.toInt() == 1;
    if (!active || expires == null || !expires.isAfter(now) ||
        lastSeen == null || now.difference(lastSeen) > idleLifetime) {
      await db.update('auth_sessions',
          {'revoked_at': now.toIso8601String()},
          where: 'id=?', whereArgs: [row['session_id']]);
      await _secureStorage.delete(key: sessionKey);
      return null;
    }
    // Restoring a persisted session is not user activity. Do not advance
    // last_seen_at here: only explicit interaction through touchSession()
    // may extend the 30-minute idle window.
    return AuthUser.fromRow(row);
  }

  Future<void> touchSession() async {
    final token = await _secureStorage.read(key: sessionKey);
    if (token == null || token.isEmpty) {
      throw StateError('La sesión ya no está disponible.');
    }
    final digest = sha256.convert(utf8.encode(token)).toString();
    final rows = await db.rawQuery('''
      SELECT u.active, s.id session_id, s.expires_at, s.last_seen_at
      FROM auth_sessions s JOIN users u ON u.id=s.user_id
      WHERE s.token_hash=? AND s.revoked_at IS NULL LIMIT 1
    ''', [digest]);
    if (rows.isEmpty) {
      await _secureStorage.delete(key: sessionKey);
      throw StateError('La sesión ya no es válida.');
    }
    final row = rows.first;
    final now = DateTime.now();
    final expiry = DateTime.tryParse(row['expires_at'] as String? ?? '');
    final lastSeen = DateTime.tryParse(row['last_seen_at'] as String? ?? '');
    if ((row['active'] as num?)?.toInt() != 1 ||
        expiry == null || !expiry.isAfter(now) ||
        lastSeen == null || now.difference(lastSeen) > idleLifetime) {
      await db.update('auth_sessions',
          {'revoked_at': now.toIso8601String()},
          where: 'id=?', whereArgs: [row['session_id']]);
      await _secureStorage.delete(key: sessionKey);
      throw StateError('La sesión expiró por tiempo o inactividad.');
    }
    await db.update('auth_sessions',
        {'last_seen_at': now.toIso8601String()},
        where: 'id=?', whereArgs: [row['session_id']]);
  }

  /// Refreshes the activity timestamp during an explicitly active
  /// multisucursal transfer, while still enforcing account status and the
  /// absolute 12-hour session lifetime.
  Future<void> logout() async {
    final token = await _secureStorage.read(key: sessionKey);
    if (token != null && token.isNotEmpty) {
      final digest = sha256.convert(utf8.encode(token)).toString();
      await db.update('auth_sessions',
          {'revoked_at': DateTime.now().toIso8601String()},
          where: 'token_hash=? AND revoked_at IS NULL', whereArgs: [digest]);
    }
    await _secureStorage.delete(key: sessionKey);
  }

  Future<List<Map<String, Object?>>> loginOptions() async {
    return db.rawQuery("""
      SELECT users.username, users.display_name, users.role,
        CASE WHEN users.id = (
          SELECT id FROM users WHERE UPPER(role)='ADMIN' ORDER BY id ASC LIMIT 1
        ) THEN 1 ELSE 0 END AS is_primary_admin
      FROM users
      WHERE users.active=1 AND COALESCE(users.password_hash,'') != ''
      ORDER BY users.display_name COLLATE NOCASE
    """);
  }

  Future<List<Map<String, Object?>>> users() async {
    await _requirePermission('users.manage');
    return db.rawQuery("""
      SELECT users.*,
        CASE WHEN users.id = (
          SELECT id FROM users WHERE UPPER(role)='ADMIN' ORDER BY id ASC LIMIT 1
        ) THEN 1 ELSE 0 END AS protected_admin
      FROM users
      WHERE COALESCE(users.enterprise_deleted, 0) = 0
      ORDER BY display_name COLLATE NOCASE
    """);
  }

  Future<void> createUser({
    required String username,
    required String displayName,
    required String role,
    required String password,
    Set<String>? permissions,
  }) async {
    await _requirePermission('users.manage');
    _validateCredentials(username, displayName, password);
    final normalizedRole = role.toUpperCase();
    if (!{'CAJA', 'PERSONALIZADO'}.contains(normalizedRole)) {
      throw ArgumentError('Selecciona CAJA o un perfil personalizado.');
    }
    final normalizedPermissions = normalizedRole == 'CAJA'
        ? rolePermissions['CAJA']!
        : (permissions ?? <String>{});
    if (normalizedPermissions.any((p) => !availablePermissions.contains(p))) {
      throw ArgumentError('El perfil contiene permisos no reconocidos.');
    }

    final salt = _randomBytes(16);
    final hash = _derive(password, salt);
    final remoteUser = await enterpriseIdentity?.createUser(
      username: username.trim(),
      displayName: displayName.trim(),
      role: normalizedRole,
      pinSalt: base64Encode(salt),
      pinHash: base64Encode(hash),
    );
    await db.insert('users', {
      'username': username.trim(),
      'display_name': displayName.trim(),
      'role': normalizedRole,
      'permissions_json': jsonEncode(normalizedPermissions.toList()..sort()),
      'active': 1,
      'password_salt': base64Encode(salt),
      'password_hash': base64Encode(hash),
      'enterprise_user_id': remoteUser?['user_id']?.toString(),
      'failed_attempts': 0,
      'locked_until': null,
      'last_login_at': null,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<void> updateUser({
    required int id,
    required String displayName,
    required String role,
    required bool active,
    Set<String>? permissions,
  }) async {
    await _requirePermission('users.manage');
    if (displayName.trim().isEmpty) throw ArgumentError('El nombre es obligatorio.');
    final normalizedRole = role.toUpperCase();
    if (!{'ADMIN', 'CAJA', 'PERSONALIZADO'}.contains(normalizedRole)) {
      throw ArgumentError('Rol no válido. Usa Administrador, CAJA o Personalizado.');
    }
    final rows = await db.query(
      'users',
      where: 'id=?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Usuario no encontrado.');
    final current = rows.first;
    final currentRole = current['role']?.toString().toUpperCase() ?? '';
    if (currentRole == 'ADMIN' && (!active || normalizedRole != 'ADMIN')) {
      throw StateError('La cuenta administradora principal está protegida.');
    }
    if (currentRole != 'ADMIN' && normalizedRole == 'ADMIN') {
      throw StateError('No se pueden crear administradores adicionales.');
    }

    Set<String> persistedPermissions = <String>{};
    if (permissions == null) {
      try {
        final decoded = jsonDecode(current['permissions_json'] as String? ?? '[]');
        if (decoded is List) persistedPermissions = decoded.whereType<String>().toSet();
      } catch (_) {}
    }
    final normalizedPermissions = normalizedRole == 'ADMIN'
        ? <String>{'*'}
        : normalizedRole == 'CAJA' && permissions == null && currentRole != 'CAJA'
            ? rolePermissions['CAJA']!
            : (permissions ?? persistedPermissions);
    if (normalizedRole != 'ADMIN' && normalizedPermissions.any((p) => !availablePermissions.contains(p))) {
      throw ArgumentError('El perfil contiene permisos no reconocidos.');
    }
    await enterpriseIdentity?.updateUser(
      remoteUserId: current['enterprise_user_id']?.toString() ?? '',
      displayName: displayName,
      role: normalizedRole,
      active: active,
    );
    await db.update('users', {
      'display_name': displayName.trim(),
      'role': normalizedRole,
      'permissions_json': jsonEncode(normalizedPermissions.toList()..sort()),
      'active': active ? 1 : 0,
    }, where: 'id=?', whereArgs: [id]);
    if (!active || currentRole != normalizedRole || permissions != null) {
      await db.update(
        'auth_sessions',
        {'revoked_at': DateTime.now().toIso8601String()},
        where: 'user_id=? AND revoked_at IS NULL',
        whereArgs: [id],
      );
    }
  }

  Future<void> deleteUser(int userId) async {
    await _requirePermission('users.manage');
    final token = await _secureStorage.read(key: sessionKey);
    if (token == null || token.isEmpty) {
      throw StateError('Inicia sesión para administrar usuarios.');
    }
    final digest = sha256.convert(utf8.encode(token)).toString();
    final sessionRows = await db.query(
      'auth_sessions',
      columns: ['user_id'],
      where: 'token_hash=? AND revoked_at IS NULL',
      whereArgs: [digest],
      limit: 1,
    );
    if (sessionRows.isEmpty) throw StateError('La sesión ya no es válida.');
    final currentUserId = sessionRows.first['user_id'] as int;
    if (userId == currentUserId) {
      throw StateError('No puedes eliminar la cuenta con la que tienes iniciada sesión.');
    }
    final targets = await db.query(
      'users',
      where: 'id=?',
      whereArgs: [userId],
      limit: 1,
    );
    if (targets.isEmpty) throw StateError('Usuario no encontrado.');
    final target = targets.first;
    if ((target['role'] as String).toUpperCase() == 'ADMIN') {
      throw StateError('La cuenta administradora principal está protegida y no se puede eliminar.');
    }

    await enterpriseIdentity?.deleteUser(
      remoteUserId: target['enterprise_user_id']?.toString() ?? '',
    );
    await db.transaction((tx) async {
      await tx.update(
        'inventory_price_history',
        {'changed_by': null},
        where: 'changed_by=?',
        whereArgs: [userId],
      );
      await tx.delete('auth_sessions', where: 'user_id=?', whereArgs: [userId]);
      final deleted = await tx.delete('users', where: 'id=?', whereArgs: [userId]);
      if (deleted != 1) throw StateError('No se pudo eliminar el usuario.');
    });
  }

  Future<void> resetPassword(int userId, String newPassword) async {
    await _requirePermission('users.manage');
    _validatePassword(newPassword);
    final rows = await db.query('users', where: 'id=?', whereArgs: [userId], limit: 1);
    if (rows.isEmpty) throw StateError('Usuario no encontrado.');
    final user = rows.first;
    final salt = _randomBytes(16);
    final hash = _derive(newPassword, salt);

    await enterpriseIdentity?.updateUser(
      remoteUserId: user['enterprise_user_id']?.toString() ?? '',
      displayName: user['display_name']?.toString() ?? '',
      role: user['role']?.toString() ?? 'TECNICO',
      active: (user['active'] as num?)?.toInt() == 1,
      pinSalt: base64Encode(salt),
      pinHash: base64Encode(hash),
    );
    await db.update('users', {
      'password_salt': base64Encode(salt),
      'password_hash': base64Encode(hash),
      'failed_attempts': 0,
      'locked_until': null,
    }, where: 'id=?', whereArgs: [userId]);
    await db.update(
      'auth_sessions',
      {'revoked_at': DateTime.now().toIso8601String()},
      where: 'user_id=? AND revoked_at IS NULL',
      whereArgs: [userId],
    );
  }

  bool _canUser(Map<String, Object?> user, String permission) {
    final role = (user['role'] as String? ?? '').toUpperCase();
    if (role == 'ADMIN') return true;
    final raw = user['permissions_json'] as String? ?? '';
    // An explicit permission set is authoritative, including an empty set.
    // Legacy role defaults apply only to rows that predate permissions_json.
    if (raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded.whereType<String>().contains(permission);
        }
      } catch (_) {
        // Corrupt explicit permissions must fail closed, never grant role defaults.
      }
      return false;
    }
    return can(role, permission);
  }

  Future<void> _requirePermission(String permission) async {
    if (permission == 'users.manage' &&
        enterpriseIdentity != null &&
        !enterpriseIdentity!.isPrimaryDevice) {
      throw StateError('Los usuarios de la empresa solo se administran desde el teléfono principal.');
    }
    final token = await _secureStorage.read(key: sessionKey);
    if (token == null || token.isEmpty) {
      throw StateError('Inicia sesión para administrar usuarios.');
    }
    final digest = sha256.convert(utf8.encode(token)).toString();
    final rows = await db.rawQuery('''
      SELECT u.role, u.permissions_json, u.active, s.expires_at, s.last_seen_at
      FROM auth_sessions s JOIN users u ON u.id=s.user_id
      WHERE s.token_hash=? AND s.revoked_at IS NULL LIMIT 1
    ''', [digest]);
    if (rows.isEmpty) throw StateError('La sesión ya no es válida.');
    final row = rows.first;
    final now = DateTime.now();
    final expiry = DateTime.tryParse(row['expires_at'] as String? ?? '');
    final lastSeen = DateTime.tryParse(row['last_seen_at'] as String? ?? '');
    if ((row['active'] as num?)?.toInt() != 1 ||
        expiry == null || !expiry.isAfter(now) ||
        lastSeen == null || now.difference(lastSeen) > idleLifetime ||
        !_canUser(row, permission)) {
      throw StateError('No tienes permiso para realizar esta operación o tu sesión expiró.');
    }
    await db.update('auth_sessions', {'last_seen_at': now.toIso8601String()},
        where: 'token_hash=? AND revoked_at IS NULL', whereArgs: [digest]);
  }

  void _validateCredentials(String username, String displayName, String password) {
    final normalizedUsername = username.trim();
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{2,39}$').hasMatch(normalizedUsername)) {
      throw ArgumentError(
        'El usuario debe tener entre 3 y 40 caracteres y usar letras, números, punto, guion o guion bajo.',
      );
    }
    if (displayName.trim().isEmpty) {
      throw ArgumentError('El nombre es obligatorio.');
    }
    _validatePassword(password);
  }

  void _validatePassword(String password) {
    if (password.length != 6 ||
        password.codeUnits.any((digit) => digit < 48 || digit > 57)) {
      throw ArgumentError('El PIN debe contener exactamente 6 dígitos numéricos.');
    }
  }

  Uint8List _derive(String password, List<int> salt) {
    final key = utf8.encode(password);
    final block = Uint8List(salt.length + 4)..setRange(0, salt.length, salt);
    block[block.length - 1] = 1;
    final hmac = Hmac(sha256, key);
    var u = hmac.convert(block).bytes;
    final output = Uint8List.fromList(u);
    for (var i = 1; i < passwordIterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < output.length; j++) {
        output[j] ^= u[j];
      }
    }
    return output;
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }

  String _randomToken() => base64UrlEncode(_randomBytes(32));
}
