import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'canonical_json.dart';
import 'models.dart';
import 'transport.dart';

/// Client for the eShok App Manager enterprise licensing protocol.
///
/// eShokFix uses one company license with branch/device seats. It must not use
/// the generic per-installation activation and validation endpoints.
class EnterpriseLicenseClient {
  EnterpriseLicenseClient({
    required String baseUrl,
    required String trustedPublicKey,
    required this.store,
    LicenseTransport? transport,
  }) : _transport = transport ?? IoLicenseTransport(baseUrl),
       _ownsTransport = transport == null {
    try {
      _trustedPublicKey = base64.decode(trustedPublicKey);
    } on FormatException {
      throw ArgumentError('La clave pública Ed25519 no es Base64 válido.');
    }
    if (_trustedPublicKey.length != 32) {
      throw ArgumentError('La clave pública Ed25519 debe tener 32 bytes.');
    }
  }

  static const String _stateKey = 'eshok.enterprise_license.state.v1';
  static const String _installationIdKey =
      'eshok.license.installation_id.v1';

  final LicenseKeyValueStore store;
  final LicenseTransport _transport;
  final bool _ownsTransport;
  late final List<int> _trustedPublicKey;

  Future<String> getOrCreateInstallationId() async {
    final existing = await store.read(_installationIdKey);
    if (existing != null && _isUuidV4(existing)) return existing;
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final id = '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
    await store.write(_installationIdKey, id);
    return id;
  }

  /// Proves that the configured HTTPS endpoint owns the pinned signing key.
  Future<void> verifyServer() async {
    final nonceBytes = List<int>.generate(
      32,
      (_) => Random.secure().nextInt(256),
    );
    final nonce = base64Url.encode(nonceBytes).replaceAll('=', '');
    final response = await _post(
      '/api/v1/licensing/challenge',
      {'nonce': nonce},
    );
    final challenge = _asMap(response['challenge']);
    final signature = _asString(response['signature']);
    final publicKey = _asString(response['public_key']);
    if (challenge == null || signature == null || publicKey == null) {
      throw const LicenseClientException(
        'INVALID_SERVER_CHALLENGE',
        'App Manager no devolvió una prueba de identidad completa.',
      );
    }
    final returnedKey = _decodeBase64(publicKey, 'INVALID_SERVER_KEY');
    if (!_sameBytes(returnedKey, _trustedPublicKey)) {
      throw const LicenseClientException(
        'UNTRUSTED_SERVER',
        'El servidor no posee la clave oficial de firma de eShok.',
      );
    }
    final keyId = await _keyId();
    if (challenge['schema_version'] != 1 ||
        challenge['document_type'] != 'license_server_challenge' ||
        challenge['nonce'] != nonce ||
        challenge['key_id'] != keyId ||
        !await _verifySignature(challenge, signature)) {
      throw const LicenseClientException(
        'INVALID_SERVER_SIGNATURE',
        'App Manager no pudo demostrar su identidad criptográfica.',
      );
    }
  }

  Future<LicenseCheckResult> activatePrimary({
    required String licenseKey,
    String branchName = 'Sucursal principal',
    String deviceLabel = 'eShokFix Mobile',
    bool recoverExisting = false,
  }) async {
    final normalizedKey = licenseKey.trim().toUpperCase();
    final compact = normalizedKey.replaceAll(RegExp(r'[-\s]'), '');
    if (!RegExp(r'^ESHK[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{16}$')
        .hasMatch(compact)) {
      throw const LicenseClientException(
        'INVALID_LICENSE_KEY',
        'La clave debe tener el formato ESHK-XXXX-XXXX-XXXX-XXXX.',
      );
    }
    final installationId = await getOrCreateInstallationId();
    final response = await _post(
      '/api/v1/licenses/activate-primary',
      {
        'product_code': 'eshokfix',
        'license_key': normalizedKey,
        'installation_id': installationId,
        'device_label': _limit(deviceLabel, 120),
        'branch_name': _limit(branchName, 120),
        'recover_existing': recoverExisting,
      },
    );
    return _acceptActivation(response, installationId);
  }

  Future<LicenseCheckResult> joinWithInvitation({
    required String invitationCode,
    String deviceLabel = 'eShokFix Mobile',
  }) async {
    final normalizedCode = invitationCode.trim().toUpperCase();
    final compact = normalizedCode.replaceAll(RegExp(r'[-\s]'), '');
    if (!RegExp(r'^INV[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{20}$')
        .hasMatch(compact)) {
      throw const LicenseClientException(
        'INVALID_INVITATION',
        'El código de invitación no tiene el formato esperado.',
      );
    }
    final installationId = await getOrCreateInstallationId();
    final response = await _post(
      '/api/v1/licenses/join',
      {
        'invitation_code': normalizedCode,
        'installation_id': installationId,
        'device_label': _limit(deviceLabel, 120),
      },
    );
    return _acceptActivation(response, installationId);
  }

  Future<Map<String, Object?>> createInvitation({
    required String branchName,
    int expiresHours = 24,
    String? branchId,
  }) async {
    final state = await _readState();
    final token = _asString(state?['activation_token']);
    if (token == null) {
      throw const LicenseClientException(
        'NOT_ACTIVATED',
        'Activa primero el dispositivo principal para crear invitaciones.',
      );
    }
    if (expiresHours < 1 || expiresHours > 72) {
      throw const LicenseClientException(
        'INVALID_INVITATION_EXPIRY',
        'La invitación debe vencer entre 1 y 72 horas.',
      );
    }
    return _post('/api/v1/licenses/invitations', {
      'activation_token': token,
      'branch_name': _limit(branchName, 120),
      'expires_hours': expiresHours,
      ...?branchId == null ? null : {'branch_id': branchId},
    });
  }

  /// Renews the signed enterprise lease with App Manager.
  Future<LicenseCheckResult> validateOnline() async {
    final state = await _readState();
    if (state == null) {
      throw const LicenseClientException(
        'NOT_ACTIVATED',
        'Este dispositivo todavía no está incorporado a una licencia empresarial.',
      );
    }
    final installationId = await getOrCreateInstallationId();
    if (state['installation_id'] != installationId) {
      throw const LicenseClientException(
        'INSTALLATION_MISMATCH',
        'La autorización pertenece a otra instalación.',
      );
    }
    final token = _asString(state['activation_token']);
    if (token == null) {
      throw const LicenseClientException(
        'INVALID_LOCAL_STATE',
        'La autorización local está incompleta.',
      );
    }
    try {
      final response = await _post('/api/v1/licenses/verify', {
        'activation_token': token,
        'installation_id': installationId,
      });
      return await _acceptLease(response, installationId, token);
    } on LicenseClientException catch (error) {
      final transient = const {
            'NETWORK_UNAVAILABLE',
            'NETWORK_TIMEOUT',
            'NETWORK_ERROR',
          }.contains(error.code) ||
          (error.code.startsWith('HTTP_') &&
              int.tryParse(error.code.substring(5)) != null &&
              int.parse(error.code.substring(5)) >= 500);
      if (!transient) {
        state['server_status'] =
            error.code == 'INVALID_ACTIVATION' ||
                    error.code == 'LICENSE_NOT_ACTIVE'
                ? 'revoked'
                : 'invalid';
        state['last_server_check_utc'] = DateTime.now().toUtc().toIso8601String();
        await store.write(_stateKey, jsonEncode(state));
      }
      rethrow;
    }
  }

  /// Verifies the cached Ed25519 lease without network access.
  Future<LicenseCheckResult> checkLocal() async {
    final state = await _readState();
    if (state == null) {
      return const LicenseCheckResult(
        status: LicenseStatus.unactivated,
        productCode: 'eshokfix',
        message: 'Este dispositivo todavía no está activado.',
      );
    }
    try {
      final serverStatus = state['server_status'];
      if (serverStatus == 'revoked') {
        return const LicenseCheckResult(
          status: LicenseStatus.revoked,
          productCode: 'eshokfix',
          message: 'App Manager rechazó esta autorización. Contacta al administrador.',
        );
      }
      if (serverStatus == 'invalid') {
        return _invalid('App Manager rechazó esta autorización. Vuelve a validar en línea.');
      }
      final installationId = await getOrCreateInstallationId();
      if (state['installation_id'] != installationId) {
        return _invalid('La autorización pertenece a otra instalación.');
      }
      final lease = _asMap(state['lease']);
      if (lease == null || !await _verifyLease(lease, installationId)) {
        return _invalid('El lease empresarial local no es válido.');
      }
      final now = DateTime.now().toUtc();
      final lastSeenRaw = _asString(state['last_seen_utc']) ??
          _asString(state['last_server_check_utc']);
      final lastSeen = DateTime.tryParse(lastSeenRaw ?? '')?.toUtc();
      if (lastSeen == null) {
        return _invalid('No se pudo comprobar el reloj de esta instalación.');
      }
      if (now.isBefore(lastSeen.subtract(const Duration(minutes: 5)))) {
        return const LicenseCheckResult(
          status: LicenseStatus.clockRollback,
          productCode: 'eshokfix',
          message: 'La fecha del dispositivo retrocedió. Corrige la fecha y hora.',
        );
      }
      if (now.isAfter(lastSeen)) {
        state['last_seen_utc'] = now.toIso8601String();
        await store.write(_stateKey, jsonEncode(state));
      }
      final payload = _asMap(lease['payload'])!;
      final expiry = DateTime.parse(payload['expires_at'] as String).toUtc();
      if (!now.isBefore(expiry)) {
        return LicenseCheckResult(
          status: LicenseStatus.offlineExpired,
          licenseId: _asString(payload['license_id']),
          productCode: 'eshokfix',
          subject: _asString(payload['organization_name']),
          branchName: _asString(payload['branch_name']),
          branchId: _asString(payload['branch_id']),
          branchCode: _asString(payload['branch_code']),
          branchRole: _asString(payload['branch_role']),
          deviceLabel: _asString(payload['device_label']),
          offlineValidUntil: expiry,
          message: 'El lease venció. Conéctate a App Manager para renovarlo.',
        );
      }
      return _resultFromLease(lease);
    } on Object {
      return _invalid('No se pudo comprobar la autorización empresarial local.');
    }
  }

  Future<void> clearActivation() => store.delete(_stateKey);

  void close() {
    if (_ownsTransport && _transport is IoLicenseTransport) {
      _transport.close();
    }
  }

  Future<LicenseCheckResult> _acceptActivation(
    Map<String, Object?> response,
    String installationId,
  ) async {
    final token = _asString(response['activation_token']);
    if (token == null || token.length < 32 || token.length > 256) {
      throw const LicenseClientException(
        'INVALID_ACTIVATION_RESPONSE',
        'App Manager devolvió una activación incompleta.',
      );
    }
    return _acceptLease(response, installationId, token);
  }

  Future<LicenseCheckResult> _acceptLease(
    Map<String, Object?> response,
    String installationId,
    String token,
  ) async {
    final lease = _asMap(response['lease']);
    if (lease == null || !await _verifyLease(lease, installationId)) {
      throw const LicenseClientException(
        'INVALID_ENTERPRISE_LEASE',
        'La autorización firmada de App Manager no es válida.',
      );
    }
    final payload = _asMap(lease['payload'])!;
    final now = DateTime.now().toUtc();
    final issuedAt = DateTime.tryParse(_asString(payload['issued_at']) ?? '');
    final expiresAt = DateTime.tryParse(_asString(payload['expires_at']) ?? '');
    if (issuedAt == null ||
        expiresAt == null ||
        issuedAt.isAfter(now.add(const Duration(minutes: 5))) ||
        !expiresAt.isAfter(now)) {
      throw const LicenseClientException(
        'INVALID_ENTERPRISE_LEASE_DATES',
        'El lease de App Manager tiene fechas inválidas o vencidas.',
      );
    }
    final state = <String, Object?>{
      'schema_version': 1,
      'installation_id': installationId,
      'activation_token': token,
      'lease': lease,
      'last_server_check_utc': now.toIso8601String(),
      'last_seen_utc': now.toIso8601String(),
      'server_status': 'active',
    };
    await store.write(_stateKey, jsonEncode(state));
    return _resultFromLease(lease);
  }

  Future<bool> _verifyLease(
    Map<String, Object?> lease,
    String installationId,
  ) async {
    final payload = _asMap(lease['payload']);
    final signature = _asString(lease['signature']);
    final algorithm = _asString(lease['algorithm']);
    final keyId = _asString(lease['key_id']);
    if (payload == null ||
        signature == null ||
        algorithm != 'Ed25519' ||
        keyId != await _keyId() ||
        payload['schema_version'] != 1 ||
        payload['document_type'] != 'eshok_enterprise_device_lease' ||
        payload['product'] != 'eshokfix' ||
        payload['installation_id'] != installationId ||
        payload['device_fingerprint'] != installationId ||
        _asString(payload['license_id']) == null ||
        _asString(payload['branch_id']) == null ||
        _asString(payload['device_id']) == null) {
      return false;
    }
    return _verifySignature(payload, signature, urlSafe: true);
  }

  Future<bool> _verifySignature(
    Map<String, Object?> document,
    String encodedSignature, {
    bool urlSafe = false,
  }) async {
    try {
      final normalized = urlSafe
          ? encodedSignature.replaceAll('-', '+').replaceAll('_', '/')
          : encodedSignature;
      final signatureBytes = base64.decode(
        normalized + List.filled((4 - normalized.length % 4) % 4, '=').join(),
      );
      if (signatureBytes.length != 64) return false;
      final key = SimplePublicKey(_trustedPublicKey, type: KeyPairType.ed25519);
      return await Ed25519().verify(
        utf8.encode(canonicalLicenseJson(document)),
        signature: Signature(signatureBytes, publicKey: key),
      );
    } on Object {
      return false;
    }
  }

  LicenseCheckResult _resultFromLease(Map<String, Object?> lease) {
    final payload = _asMap(lease['payload'])!;
    return LicenseCheckResult(
      status: LicenseStatus.active,
      licenseId: _asString(payload['license_id']),
      productCode: 'eshokfix',
      subject: _asString(payload['organization_name']),
      branchName: _asString(payload['branch_name']),
      branchId: _asString(payload['branch_id']),
      branchCode: _asString(payload['branch_code']),
      branchRole: _asString(payload['branch_role']),
      deviceLabel: _asString(payload['device_label']),
      offlineValidUntil: DateTime.parse(payload['expires_at'] as String).toUtc(),
      message: 'Licencia empresarial verificada por App Manager.',
    );
  }

  LicenseCheckResult _invalid(String message) => LicenseCheckResult(
        status: LicenseStatus.invalid,
        productCode: 'eshokfix',
        message: message,
      );

  Future<Map<String, Object?>?> _readState() async {
    final raw = await store.read(_stateKey);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(raw);
    return _asMap(decoded);
  }

  Future<Map<String, Object?>> _post(
    String path,
    Map<String, Object?> payload,
  ) async {
    final response = await _transport.post(path, payload);
    return response;
  }

  Future<String> _keyId() async {
    final digest = await Sha256().hash(_trustedPublicKey);
    return digest.bytes
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static List<int> _decodeBase64(String value, String code) {
    try {
      return base64.decode(value);
    } on FormatException {
      throw LicenseClientException(code, 'La respuesta del servidor no es válida.');
    }
  }

  static String _limit(String value, int length) {
    final trimmed = value.trim();
    return trimmed.length > length ? trimmed.substring(0, length) : trimmed;
  }

  static bool _isUuidV4(String value) => RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        caseSensitive: false,
      ).hasMatch(value);

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }

  static Map<String, Object?>? _asMap(Object? value) {
    if (value is! Map) return null;
    final result = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) return null;
      result[entry.key as String] = entry.value;
    }
    return result;
  }

  static String? _asString(Object? value) =>
      value is String && value.isNotEmpty ? value : null;
}
