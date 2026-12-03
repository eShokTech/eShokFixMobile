import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'device_identity.dart';

class MultibranchLicenseException implements Exception {
  const MultibranchLicenseException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() => message;
}

class MultibranchLicenseState {
  const MultibranchLicenseState({
    required this.serverUrl,
    required this.activationToken,
    required this.deviceFingerprint,
    required this.installationId,
    required this.publicKeyDerB64,
    required this.keyId,
    required this.lease,
    required this.checkIntervalDays,
    required this.lastVerifiedAt,
    this.remoteRevoked = false,
    this.signatureValid = false,
  });

  final String serverUrl;
  final String activationToken;
  final String deviceFingerprint;
  final String installationId;
  final String publicKeyDerB64;
  final String keyId;
  final Map<String, dynamic> lease;
  final int checkIntervalDays;
  final DateTime lastVerifiedAt;
  final bool remoteRevoked;
  final bool signatureValid;

  Map<String, dynamic> get payload =>
      Map<String, dynamic>.from(lease['payload'] as Map? ?? const {});
  String get branchId => payload['branch_id']?.toString() ?? '';
  String get branchCode => payload['branch_code']?.toString() ?? '';
  String get branchName => payload['branch_name']?.toString() ?? 'Sucursal';
  String get branchRole => payload['branch_role']?.toString() ?? 'secondary';
  String get deviceId => payload['device_id']?.toString() ?? '';
  String get organizationId =>
      payload['organization_id']?.toString() ??
      payload['license_id']?.toString() ??
      '';
  int get branchLimit => (payload['branch_limit'] as num?)?.toInt() ?? 1;
  int get devicesPerBranch =>
      (payload['devices_per_branch'] as num?)?.toInt() ?? 1;

  DateTime? get expiresAt {
    final value = payload['expires_at']?.toString();
    return value == null ? null : DateTime.tryParse(value)?.toUtc();
  }

  bool get syncAuthorized {
    final expiry = expiresAt;
    return signatureValid &&
        !remoteRevoked &&
        expiry != null &&
        expiry.isAfter(DateTime.now().toUtc());
  }

  Map<String, dynamic> toJson() => {
        'serverUrl': serverUrl,
        'activationToken': activationToken,
        'deviceFingerprint': deviceFingerprint,
        'installationId': installationId,
        'publicKeyDerB64': publicKeyDerB64,
        'keyId': keyId,
        'lease': lease,
        'checkIntervalDays': checkIntervalDays,
        'lastVerifiedAt': lastVerifiedAt.toUtc().toIso8601String(),
        'remoteRevoked': remoteRevoked,
      };
}

class MultibranchLicenseService {
  MultibranchLicenseService._();

  static final MultibranchLicenseService shared =
      MultibranchLicenseService._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _stateKey = 'eshokfix.multibranch.license.v1';
  static const String _installationIdKey =
      'eshokfix.multibranch.installation_id.v1';
  static const String _serverUrlKey = 'eshokfix.multibranch.server_url.v1';
  static const String _customerKeyKey = 'eshokfix.multibranch.customer_license_key.v1';
  static const String _primaryBranchNameKey = 'eshokfix.multibranch.primary_branch_name.v1';
  static const String _deviceLabelKey = 'eshokfix.multibranch.device_label.v1';
  static const String _branchRoleKey = 'eshokfix.multibranch.branch_role.v1';
  static const String appManagerUrl = String.fromEnvironment(
    'ESHOK_APP_MANAGER_URL',
    defaultValue: '',
  );

  final Ed25519 _ed25519 = Ed25519();

  Future<String> savedServerUrl() async {
    final saved = (await _storage.read(key: _serverUrlKey))?.trim();
    if (saved != null && saved.isNotEmpty) return saved;
    return appManagerUrl;
  }

  Future<String> saveServerUrl(String value) async {
    final normalized = _normalizeBaseUrl(value);
    await _storage.write(key: _serverUrlKey, value: normalized);
    return normalized;
  }

  Future<String?> savedCustomerLicenseKey() =>
      _storage.read(key: _customerKeyKey);

  Future<String> _installationId() async {
    final existing = (await _storage.read(key: _installationIdKey))?.trim();
    if (existing != null && _isUuidV4(existing)) return existing;
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final id = '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
    await _storage.write(key: _installationIdKey, value: id);
    return id;
  }

  bool _isUuidV4(String value) => RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}

  String _normalizeBaseUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const MultibranchLicenseException(
        'Escribe una dirección HTTPS válida de eShok App Manager',
      );
    }
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      throw const MultibranchLicenseException(
        'Fuera de la red local eShok App Manager debe usar HTTPS. '
        'No envíes el serial ni credenciales mediante HTTP público.',
      );
    }
    return uri.replace(path: '', query: null, fragment: null).toString();
  }

  bool _isPrivateHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '::1' ||
        normalized == '127.0.0.1' ||
        normalized.endsWith('.local')) {
      return true;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.address.split('.').map(int.parse).toList();
    return octets[0] == 10 ||
        (octets[0] == 192 && octets[1] == 168) ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 169 && octets[1] == 254);
  }

  Future<Map<String, dynamic>> _request(
    String baseUrl,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$baseUrl/api/v1$path');
      final request =
          await client.openUrl(method, uri).timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final raw = await response.transform(utf8.decoder).join();
      Map<String, dynamic> decoded = {};
      if (raw.trim().isNotEmpty) {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) decoded = value;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded['detail'];
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])
                ?.toString()
            : detail?.toString();
        final code = detail is Map ? detail['code']?.toString() : null;
        throw MultibranchLicenseException(
          message ??
              'eShok App Manager respondió HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      return decoded;
    } on MultibranchLicenseException {
      rethrow;
    } on SocketException {
      throw const MultibranchLicenseException(
        'No se pudo conectar a eShok App Manager. Comprueba Internet o la red privada.',
      );
    } on HttpException catch (error) {
      throw MultibranchLicenseException('Error de conexión: ${error.message}');
    } on FormatException {
      throw const MultibranchLicenseException(
        'eShok App Manager devolvió una respuesta inválida.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getPublicKey(String baseUrl) async {
    final document = await _request(baseUrl, 'GET', '/licensing/public-key');
    final encoded = document['public_key']?.toString();
    final id = document['key_id']?.toString();
    if (document['algorithm'] != 'Ed25519' || encoded == null || id == null) {
      throw const MultibranchLicenseException(
        'App Manager no publicó una clave Ed25519 válida.',
      );
    }
    final raw = base64.decode(encoded);
    if (raw.length != 32) {
      throw const MultibranchLicenseException(
        'La clave pública de App Manager no tiene 32 bytes.',
      );
    }
    final calculatedId = sha256.convert(raw).toString().substring(0, 16);
    if (calculatedId != id) {
      throw const MultibranchLicenseException(
        'La huella de la clave de App Manager no coincide.',
      );
    }
    return {'publicKeyDerB64': encoded, 'keyId': id};
  }

  dynamic _sortedJsonValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _sortedJsonValue(value[key]),
      };
    }
    if (value is List) {
      return value.map(_sortedJsonValue).toList();
    }
    return value;
  }

  Future<bool> verifyLease({
    required Map<String, dynamic> lease,
    required String publicKeyDerB64,
    required String keyId,
    required String expectedFingerprint,
    required String expectedInstallationId,
  }) async {
    try {
      if (lease['algorithm'] != 'Ed25519' || lease['key_id'] != keyId) {
        return false;
      }
      final payload = Map<String, dynamic>.from(lease['payload'] as Map);
      if (payload['product'] != 'eshokfix' ||
          payload['device_fingerprint'] != expectedFingerprint ||
          payload['installation_id'] != expectedInstallationId ||
          payload['document_type'] != 'eshok_enterprise_device_lease') {
        return false;
      }
      final expiry = DateTime.tryParse(payload['expires_at']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) return false;

      // App Manager publishes the 32-byte Ed25519 public key in raw Base64,
      // not the DER envelope used by the retired licensing server.
      final rawKey = base64.decode(publicKeyDerB64);
      if (rawKey.length != 32) return false;
      final calculatedId = sha256.convert(rawKey).toString().substring(0, 16);
      if (calculatedId != keyId) return false;

      final signatureText = lease['signature']?.toString();
      if (signatureText == null || signatureText.isEmpty) return false;
      final signatureBytes = base64Url.decode(base64Url.normalize(signatureText));
      final publicKey = SimplePublicKey(rawKey, type: KeyPairType.ed25519);
      final signature = Signature(signatureBytes, publicKey: publicKey);
      final message = utf8.encode(jsonEncode(_sortedJsonValue(payload)));
      return await _ed25519.verify(message, signature: signature);
    } catch (_) {
      return false;
    }
  }

  Future<MultibranchLicenseState?> restore() async {
    final raw = await _storage.read(key: _stateKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final lease = Map<String, dynamic>.from(value['lease'] as Map);
      final publicKeyDerB64 = value['publicKeyDerB64'].toString();
      final keyId = value['keyId'].toString();
      final fingerprint = value['deviceFingerprint'].toString();
      final installationId = (value['installationId'] as String?) ??
          await _installationId();
      final currentIdentity = await AndroidDeviceIdentity.getOrCreate();
      if (fingerprint != currentIdentity.fingerprint) {
        // A lease created before Android Keystore identity cannot be reused as
        // a new device identity. Preserve the key and server URL for recovery.
        await _storage.delete(key: _stateKey);
        return null;
      }
      final signatureValid = await verifyLease(
        lease: lease,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        expectedFingerprint: fingerprint,
        expectedInstallationId: installationId,
      );
      if (!signatureValid) {
        // Do not retain tokens or server addresses issued by the retired
        // licensing service, or any locally stored lease that fails verification.
        await _storage.delete(key: _stateKey);
        // The configured remote App Manager URL is independent from a lease.
        // Preserve it so the user can recover activation or update the app.
        // Keep the installation fingerprint and saved customer key for recovery.
        return null;
      }
      return MultibranchLicenseState(
        serverUrl: value['serverUrl'].toString(),
        activationToken: value['activationToken'].toString(),
        deviceFingerprint: fingerprint,
        installationId: installationId,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        lease: lease,
        checkIntervalDays:
            (value['checkIntervalDays'] as num?)?.toInt() ?? 8,
        lastVerifiedAt: DateTime.tryParse(
              value['lastVerifiedAt']?.toString() ?? '',
            )?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        remoteRevoked: value['remoteRevoked'] == true,
        signatureValid: signatureValid,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MultibranchLicenseState> _saveAndRestore({
    required String serverUrl,
    required String activationToken,
    required String fingerprint,
    required String installationId,
    required Map<String, dynamic> publicKey,
    required Map<String, dynamic> lease,
    required int checkIntervalDays,
  }) async {
    final keyDer = publicKey['publicKeyDerB64'].toString();
    final keyId = publicKey['keyId'].toString();
    final valid = await verifyLease(
      lease: lease,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      expectedFingerprint: fingerprint,
      expectedInstallationId: installationId,
    );
    if (!valid) {
      throw const MultibranchLicenseException(
        'La firma del lease no es válida. No se guardó la activación.',
      );
    }
    final state = MultibranchLicenseState(
      serverUrl: serverUrl,
      activationToken: activationToken,
      deviceFingerprint: fingerprint,
      installationId: installationId,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      lease: lease,
      checkIntervalDays: checkIntervalDays,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    await _storage.write(key: _serverUrlKey, value: serverUrl);
    await _storage.write(key: _stateKey, value: jsonEncode(state.toJson()));
    await _storage.write(key: _branchRoleKey, value: state.branchRole);
    return state;
  }

  Future<MultibranchLicenseState> activatePrimary({
    required String serverUrl,
    required String serialNumber,
    required String deviceLabel,
    required String branchName,
    required String approvalPin,
    bool recoverExisting = false,
  }) async {
    if (recoverExisting) {
      throw const MultibranchLicenseException(
        'El cambio del dispositivo principal requiere autorización administrativa y pago confirmado.',
        code: 'PRIMARY_DEVICE_RELEASE_REQUIRED',
      );
    }
    if (!RegExp(r'^[0-9]{6}

  Future<MultibranchLicenseState> recoverPrimary({String? licenseKey}) async {
    throw const MultibranchLicenseException(
      'No es posible liberar el dispositivo principal desde el teléfono. Solicita la liberación al administrador de App Manager con el pago correspondiente.',
      code: 'PRIMARY_DEVICE_RELEASE_REQUIRED',
    );
  }

  Future<MultibranchLicenseState> requestSecondaryAccess({
    required String serverUrl,
    required String licenseKey,
    required String deviceLabel,
    required String branchName,
    Duration pollInterval = const Duration(seconds: 3),
    Duration requestTimeout = const Duration(minutes: 25),
    void Function(String message)? onProgress,
  }) async {
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final serverKey = await _getPublicKey(baseUrl);
    final installationId = await _installationId();
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final proof = await _deviceProof(baseUrl, installationId, 'access_request');
    final request = await _request(
      baseUrl,
      'POST',
      '/licenses/access-requests',
      body: {
        'product_code': 'eshokfix',
        'license_key': licenseKey.trim().toUpperCase(),
        'installation_id': installationId,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        ...proof,
      },
    );
    final requestId = request['request_id']?.toString();
    final requestSecret = request['request_secret']?.toString();
    if (requestId == null || requestSecret == null || requestSecret.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió los datos de seguimiento de la solicitud.',
        code: 'INVALID_ACCESS_REQUEST_RESPONSE',
      );
    }
    onProgress?.call(
      'Solicitud enviada. El dispositivo principal debe aprobar este teléfono.',
    );
    final deadline = DateTime.now().add(requestTimeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(pollInterval);
      final status = await _request(
        baseUrl,
        'POST',
        '/licenses/access-requests/${Uri.encodeComponent(requestId)}/status',
        body: {'request_secret': requestSecret},
      );
      final currentStatus = status['status']?.toString();
      if (currentStatus == 'pending') {
        onProgress?.call(
          'Esperando aprobación del dispositivo principal…',
        );
        continue;
      }
      if (currentStatus == 'rejected' || currentStatus == 'expired') {
        throw MultibranchLicenseException(
          currentStatus == 'rejected'
              ? 'El administrador rechazó la solicitud de este dispositivo.'
              : 'La solicitud de acceso venció. Vuelve a enviarla.',
          code: currentStatus == 'rejected'
              ? 'ACCESS_REQUEST_REJECTED'
              : 'ACCESS_REQUEST_EXPIRED',
        );
      }
      if (currentStatus != 'approved') {
        throw const MultibranchLicenseException(
          'App Manager devolvió un estado de solicitud desconocido.',
          code: 'INVALID_ACCESS_REQUEST_STATUS',
        );
      }
      final token = status['activation_token']?.toString();
      final leaseValue = status['lease'];
      if (token == null || token.length < 32 || leaseValue is! Map) {
        throw const MultibranchLicenseException(
          'La aprobación no incluyó un lease empresarial válido.',
          code: 'INVALID_ACCESS_APPROVAL',
        );
      }
      onProgress?.call('Acceso aprobado. Verificando firma y guardando el lease…');
      final state = await _saveAndRestore(
        serverUrl: baseUrl,
        activationToken: token,
        fingerprint: identity.fingerprint,
        installationId: installationId,
        publicKey: {
          'publicKeyDerB64': serverKey['publicKeyDerB64'],
          'keyId': serverKey['keyId'],
        },
        lease: Map<String, dynamic>.from(leaseValue),
        checkIntervalDays:
            (status['check_interval_days'] as num?)?.toInt() ?? 8,
      );
      await _storage.write(key: _customerKeyKey, value: licenseKey.trim());
      await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
      await _storage.write(key: _branchRoleKey, value: state.branchRole);
      return state;
    }
    throw const MultibranchLicenseException(
      'La solicitud sigue pendiente. Abre eShokFix más tarde para consultar el acceso.',
      code: 'ACCESS_REQUEST_PENDING',
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    throw const MultibranchLicenseException(
      'Las sucursales ahora solicitan acceso con la misma clave ESHK de la empresa. El dispositivo principal recibe la solicitud y la aprueba desde eShokFix.',
      code: 'ACCESS_REQUEST_APPROVAL_REQUIRED',
    );
  }

  Future<List<Map<String, dynamic>>> pendingAccessRequests() async {
    final state = await restore();
    if (state == null || !state.syncAuthorized || state.branchRole != 'primary') {
      throw const MultibranchLicenseException(
        'Solo el dispositivo principal con una autorización vigente puede revisar solicitudes.',
        code: 'PRIMARY_DEVICE_REQUIRED',
      );
    }
    final response = await _request(
      state.serverUrl,
      'POST',
      '/licenses/access-requests/pending',
      body: {'activation_token': state.activationToken},
    );
    final requests = response['requests'];
    if (requests is! List) {
      throw const MultibranchLicenseException(
        'App Manager devolvió una bandeja de solicitudes inválida.',
      );
    }
    return requests
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  Future<void> approveAccessRequest(
    String requestId,
    String approvalPin, {
    String? targetBranchId,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized || state.branchRole != 'primary') {
      throw const MultibranchLicenseException(
        'Solo el dispositivo principal puede aprobar equipos.',
        code: 'PRIMARY_DEVICE_REQUIRED',
      );
    }
    if (!RegExp(r'^[0-9]{6}

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final proof = await _deviceProof(
        state.serverUrl,
        state.installationId,
        'device_validation',
      );
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.installationId,
          ...proof,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      final serverKey = {
        'publicKeyDerB64': result['public_key'] ?? state.publicKeyDerB64,
        'keyId': result['key_id'] ?? state.keyId,
      };
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        installationId: state.installationId,
        publicKey: serverKey,
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          installationId: state.installationId,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: keep local work available if the gateway is unreachable.
      if (force) rethrow;
      return state;
    }
  }
}
,
        caseSensitive: false,
      ).hasMatch(value);

  Future<Map<String, Object?>> _deviceProof(
    String baseUrl,
    String installationId,
    String purpose,
  ) async {
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final challenge = await _request(
      baseUrl,
      'POST',
      '/device-identity/challenges',
      body: {
        'installation_id': installationId,
        'device_public_key': identity.publicKey,
        'purpose': purpose,
      },
    );
    final document = challenge['signing_document'];
    final challengeId = challenge['challenge_id']?.toString();
    if (document is! Map || challengeId == null || challengeId.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un desafío de identidad válido.',
        code: 'INVALID_DEVICE_CHALLENGE',
      );
    }
    final signingDocument = document.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final signature = await AndroidDeviceIdentity.signDocument(signingDocument);
    return {
      'device_public_key': identity.publicKey,
      'device_challenge_id': challengeId,
      'device_signature': signature,
      'device_metadata': identity.metadata,
    };
  }

  String _normalizeBaseUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const MultibranchLicenseException(
        'Escribe una dirección HTTPS válida de eShok App Manager',
      );
    }
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      throw const MultibranchLicenseException(
        'Fuera de la red local eShok App Manager debe usar HTTPS. '
        'No envíes el serial ni credenciales mediante HTTP público.',
      );
    }
    return uri.replace(path: '', query: null, fragment: null).toString();
  }

  bool _isPrivateHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '::1' ||
        normalized == '127.0.0.1' ||
        normalized.endsWith('.local')) {
      return true;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.address.split('.').map(int.parse).toList();
    return octets[0] == 10 ||
        (octets[0] == 192 && octets[1] == 168) ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 169 && octets[1] == 254);
  }

  Future<Map<String, dynamic>> _request(
    String baseUrl,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$baseUrl/api/v1$path');
      final request =
          await client.openUrl(method, uri).timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final raw = await response.transform(utf8.decoder).join();
      Map<String, dynamic> decoded = {};
      if (raw.trim().isNotEmpty) {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) decoded = value;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded['detail'];
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])
                ?.toString()
            : detail?.toString();
        final code = detail is Map ? detail['code']?.toString() : null;
        throw MultibranchLicenseException(
          message ??
              'eShok App Manager respondió HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      return decoded;
    } on MultibranchLicenseException {
      rethrow;
    } on SocketException {
      throw const MultibranchLicenseException(
        'No se pudo conectar a eShok App Manager. Comprueba Internet o la red privada.',
      );
    } on HttpException catch (error) {
      throw MultibranchLicenseException('Error de conexión: ${error.message}');
    } on FormatException {
      throw const MultibranchLicenseException(
        'eShok App Manager devolvió una respuesta inválida.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getPublicKey(String baseUrl) async {
    final document = await _request(baseUrl, 'GET', '/licensing/public-key');
    final encoded = document['public_key']?.toString();
    final id = document['key_id']?.toString();
    if (document['algorithm'] != 'Ed25519' || encoded == null || id == null) {
      throw const MultibranchLicenseException(
        'App Manager no publicó una clave Ed25519 válida.',
      );
    }
    final raw = base64.decode(encoded);
    if (raw.length != 32) {
      throw const MultibranchLicenseException(
        'La clave pública de App Manager no tiene 32 bytes.',
      );
    }
    final calculatedId = sha256.convert(raw).toString().substring(0, 16);
    if (calculatedId != id) {
      throw const MultibranchLicenseException(
        'La huella de la clave de App Manager no coincide.',
      );
    }
    return {'publicKeyDerB64': encoded, 'keyId': id};
  }

  dynamic _sortedJsonValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _sortedJsonValue(value[key]),
      };
    }
    if (value is List) {
      return value.map(_sortedJsonValue).toList();
    }
    return value;
  }

  Future<bool> verifyLease({
    required Map<String, dynamic> lease,
    required String publicKeyDerB64,
    required String keyId,
    required String expectedFingerprint,
  }) async {
    try {
      if (lease['algorithm'] != 'Ed25519' || lease['key_id'] != keyId) {
        return false;
      }
      final payload = Map<String, dynamic>.from(lease['payload'] as Map);
      if (payload['product'] != 'eshokfix' ||
          payload['device_fingerprint'] != expectedFingerprint ||
          payload['document_type'] != 'eshok_enterprise_device_lease') {
        return false;
      }
      final expiry = DateTime.tryParse(payload['expires_at']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) return false;

      // App Manager publishes the 32-byte Ed25519 public key in raw Base64,
      // not the DER envelope used by the retired licensing server.
      final rawKey = base64.decode(publicKeyDerB64);
      if (rawKey.length != 32) return false;
      final calculatedId = sha256.convert(rawKey).toString().substring(0, 16);
      if (calculatedId != keyId) return false;

      final signatureText = lease['signature']?.toString();
      if (signatureText == null || signatureText.isEmpty) return false;
      final signatureBytes = base64Url.decode(base64Url.normalize(signatureText));
      final publicKey = SimplePublicKey(rawKey, type: KeyPairType.ed25519);
      final signature = Signature(signatureBytes, publicKey: publicKey);
      final message = utf8.encode(jsonEncode(_sortedJsonValue(payload)));
      return await _ed25519.verify(message, signature: signature);
    } catch (_) {
      return false;
    }
  }

  Future<MultibranchLicenseState?> restore() async {
    final raw = await _storage.read(key: _stateKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final lease = Map<String, dynamic>.from(value['lease'] as Map);
      final publicKeyDerB64 = value['publicKeyDerB64'].toString();
      final keyId = value['keyId'].toString();
      final fingerprint = value['deviceFingerprint'].toString();
      final signatureValid = await verifyLease(
        lease: lease,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        expectedFingerprint: fingerprint,
      );
      if (!signatureValid) {
        // Do not retain tokens or server addresses issued by the retired
        // licensing service, or any locally stored lease that fails verification.
        await _storage.delete(key: _stateKey);
        // The configured remote App Manager URL is independent from a lease.
        // Preserve it so the user can recover activation or update the app.
        // Keep the installation fingerprint and saved customer key for recovery.
        return null;
      }
      return MultibranchLicenseState(
        serverUrl: value['serverUrl'].toString(),
        activationToken: value['activationToken'].toString(),
        deviceFingerprint: fingerprint,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        lease: lease,
        checkIntervalDays:
            (value['checkIntervalDays'] as num?)?.toInt() ?? 8,
        lastVerifiedAt: DateTime.tryParse(
              value['lastVerifiedAt']?.toString() ?? '',
            )?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        remoteRevoked: value['remoteRevoked'] == true,
        signatureValid: signatureValid,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MultibranchLicenseState> _saveAndRestore({
    required String serverUrl,
    required String activationToken,
    required String fingerprint,
    required Map<String, dynamic> publicKey,
    required Map<String, dynamic> lease,
    required int checkIntervalDays,
  }) async {
    final keyDer = publicKey['publicKeyDerB64'].toString();
    final keyId = publicKey['keyId'].toString();
    final valid = await verifyLease(
      lease: lease,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      expectedFingerprint: fingerprint,
    );
    if (!valid) {
      throw const MultibranchLicenseException(
        'La firma del lease no es válida. No se guardó la activación.',
      );
    }
    final state = MultibranchLicenseState(
      serverUrl: serverUrl,
      activationToken: activationToken,
      deviceFingerprint: fingerprint,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      lease: lease,
      checkIntervalDays: checkIntervalDays,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    await _storage.write(key: _serverUrlKey, value: serverUrl);
    await _storage.write(key: _stateKey, value: jsonEncode(state.toJson()));
    await _storage.write(key: _branchRoleKey, value: state.branchRole);
    return state;
  }

  Future<MultibranchLicenseState> activatePrimary({
    required String serverUrl,
    required String serialNumber,
    required String deviceLabel,
    required String branchName,
    bool recoverExisting = false,
  }) async {
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': recoverExisting,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
).hasMatch(approvalPin.trim())) {
      throw const MultibranchLicenseException(
        'Configura un PIN de aprobación de seis dígitos.',
        code: 'APPROVAL_PIN_REQUIRED',
      );
    }
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final serverKey = await _getPublicKey(baseUrl);
    final installationId = await _installationId();
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final proof = await _deviceProof(baseUrl, installationId, 'primary_activation');
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': installationId,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': false,
        'approval_pin': approvalPin.trim(),
        ...proof,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final key = {
      'publicKeyDerB64': serverKey['publicKeyDerB64'],
      'keyId': serverKey['keyId'],
    };
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: identity.fingerprint,
      installationId: installationId,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
,
        caseSensitive: false,
      ).hasMatch(value);

  Future<Map<String, Object?>> _deviceProof(
    String baseUrl,
    String installationId,
    String purpose,
  ) async {
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final challenge = await _request(
      baseUrl,
      'POST',
      '/device-identity/challenges',
      body: {
        'installation_id': installationId,
        'device_public_key': identity.publicKey,
        'purpose': purpose,
      },
    );
    final document = challenge['signing_document'];
    final challengeId = challenge['challenge_id']?.toString();
    if (document is! Map || challengeId == null || challengeId.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un desafío de identidad válido.',
        code: 'INVALID_DEVICE_CHALLENGE',
      );
    }
    final signingDocument = document.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final signature = await AndroidDeviceIdentity.signDocument(signingDocument);
    return {
      'device_public_key': identity.publicKey,
      'device_challenge_id': challengeId,
      'device_signature': signature,
      'device_metadata': identity.metadata,
    };
  }

  String _normalizeBaseUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const MultibranchLicenseException(
        'Escribe una dirección HTTPS válida de eShok App Manager',
      );
    }
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      throw const MultibranchLicenseException(
        'Fuera de la red local eShok App Manager debe usar HTTPS. '
        'No envíes el serial ni credenciales mediante HTTP público.',
      );
    }
    return uri.replace(path: '', query: null, fragment: null).toString();
  }

  bool _isPrivateHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '::1' ||
        normalized == '127.0.0.1' ||
        normalized.endsWith('.local')) {
      return true;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.address.split('.').map(int.parse).toList();
    return octets[0] == 10 ||
        (octets[0] == 192 && octets[1] == 168) ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 169 && octets[1] == 254);
  }

  Future<Map<String, dynamic>> _request(
    String baseUrl,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$baseUrl/api/v1$path');
      final request =
          await client.openUrl(method, uri).timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final raw = await response.transform(utf8.decoder).join();
      Map<String, dynamic> decoded = {};
      if (raw.trim().isNotEmpty) {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) decoded = value;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded['detail'];
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])
                ?.toString()
            : detail?.toString();
        final code = detail is Map ? detail['code']?.toString() : null;
        throw MultibranchLicenseException(
          message ??
              'eShok App Manager respondió HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      return decoded;
    } on MultibranchLicenseException {
      rethrow;
    } on SocketException {
      throw const MultibranchLicenseException(
        'No se pudo conectar a eShok App Manager. Comprueba Internet o la red privada.',
      );
    } on HttpException catch (error) {
      throw MultibranchLicenseException('Error de conexión: ${error.message}');
    } on FormatException {
      throw const MultibranchLicenseException(
        'eShok App Manager devolvió una respuesta inválida.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getPublicKey(String baseUrl) async {
    final document = await _request(baseUrl, 'GET', '/licensing/public-key');
    final encoded = document['public_key']?.toString();
    final id = document['key_id']?.toString();
    if (document['algorithm'] != 'Ed25519' || encoded == null || id == null) {
      throw const MultibranchLicenseException(
        'App Manager no publicó una clave Ed25519 válida.',
      );
    }
    final raw = base64.decode(encoded);
    if (raw.length != 32) {
      throw const MultibranchLicenseException(
        'La clave pública de App Manager no tiene 32 bytes.',
      );
    }
    final calculatedId = sha256.convert(raw).toString().substring(0, 16);
    if (calculatedId != id) {
      throw const MultibranchLicenseException(
        'La huella de la clave de App Manager no coincide.',
      );
    }
    return {'publicKeyDerB64': encoded, 'keyId': id};
  }

  dynamic _sortedJsonValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _sortedJsonValue(value[key]),
      };
    }
    if (value is List) {
      return value.map(_sortedJsonValue).toList();
    }
    return value;
  }

  Future<bool> verifyLease({
    required Map<String, dynamic> lease,
    required String publicKeyDerB64,
    required String keyId,
    required String expectedFingerprint,
  }) async {
    try {
      if (lease['algorithm'] != 'Ed25519' || lease['key_id'] != keyId) {
        return false;
      }
      final payload = Map<String, dynamic>.from(lease['payload'] as Map);
      if (payload['product'] != 'eshokfix' ||
          payload['device_fingerprint'] != expectedFingerprint ||
          payload['document_type'] != 'eshok_enterprise_device_lease') {
        return false;
      }
      final expiry = DateTime.tryParse(payload['expires_at']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) return false;

      // App Manager publishes the 32-byte Ed25519 public key in raw Base64,
      // not the DER envelope used by the retired licensing server.
      final rawKey = base64.decode(publicKeyDerB64);
      if (rawKey.length != 32) return false;
      final calculatedId = sha256.convert(rawKey).toString().substring(0, 16);
      if (calculatedId != keyId) return false;

      final signatureText = lease['signature']?.toString();
      if (signatureText == null || signatureText.isEmpty) return false;
      final signatureBytes = base64Url.decode(base64Url.normalize(signatureText));
      final publicKey = SimplePublicKey(rawKey, type: KeyPairType.ed25519);
      final signature = Signature(signatureBytes, publicKey: publicKey);
      final message = utf8.encode(jsonEncode(_sortedJsonValue(payload)));
      return await _ed25519.verify(message, signature: signature);
    } catch (_) {
      return false;
    }
  }

  Future<MultibranchLicenseState?> restore() async {
    final raw = await _storage.read(key: _stateKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final lease = Map<String, dynamic>.from(value['lease'] as Map);
      final publicKeyDerB64 = value['publicKeyDerB64'].toString();
      final keyId = value['keyId'].toString();
      final fingerprint = value['deviceFingerprint'].toString();
      final signatureValid = await verifyLease(
        lease: lease,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        expectedFingerprint: fingerprint,
      );
      if (!signatureValid) {
        // Do not retain tokens or server addresses issued by the retired
        // licensing service, or any locally stored lease that fails verification.
        await _storage.delete(key: _stateKey);
        // The configured remote App Manager URL is independent from a lease.
        // Preserve it so the user can recover activation or update the app.
        // Keep the installation fingerprint and saved customer key for recovery.
        return null;
      }
      return MultibranchLicenseState(
        serverUrl: value['serverUrl'].toString(),
        activationToken: value['activationToken'].toString(),
        deviceFingerprint: fingerprint,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        lease: lease,
        checkIntervalDays:
            (value['checkIntervalDays'] as num?)?.toInt() ?? 8,
        lastVerifiedAt: DateTime.tryParse(
              value['lastVerifiedAt']?.toString() ?? '',
            )?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        remoteRevoked: value['remoteRevoked'] == true,
        signatureValid: signatureValid,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MultibranchLicenseState> _saveAndRestore({
    required String serverUrl,
    required String activationToken,
    required String fingerprint,
    required Map<String, dynamic> publicKey,
    required Map<String, dynamic> lease,
    required int checkIntervalDays,
  }) async {
    final keyDer = publicKey['publicKeyDerB64'].toString();
    final keyId = publicKey['keyId'].toString();
    final valid = await verifyLease(
      lease: lease,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      expectedFingerprint: fingerprint,
    );
    if (!valid) {
      throw const MultibranchLicenseException(
        'La firma del lease no es válida. No se guardó la activación.',
      );
    }
    final state = MultibranchLicenseState(
      serverUrl: serverUrl,
      activationToken: activationToken,
      deviceFingerprint: fingerprint,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      lease: lease,
      checkIntervalDays: checkIntervalDays,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    await _storage.write(key: _serverUrlKey, value: serverUrl);
    await _storage.write(key: _stateKey, value: jsonEncode(state.toJson()));
    await _storage.write(key: _branchRoleKey, value: state.branchRole);
    return state;
  }

  Future<MultibranchLicenseState> activatePrimary({
    required String serverUrl,
    required String serialNumber,
    required String deviceLabel,
    required String branchName,
    bool recoverExisting = false,
  }) async {
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': recoverExisting,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
).hasMatch(approvalPin.trim())) {
      throw const MultibranchLicenseException(
        'El PIN de aprobación debe tener seis dígitos.',
        code: 'INVALID_APPROVAL_PIN',
      );
    }
    await _request(
      state.serverUrl,
      'POST',
      '/licenses/access-requests/${Uri.encodeComponent(requestId)}/approve',
      body: {
        'activation_token': state.activationToken,
        'approval_pin': approvalPin.trim(),
        if (targetBranchId != null) 'target_branch_id': targetBranchId,
      },
    );
  }

  Future<void> rejectAccessRequest(
    String requestId,
    String approvalPin,
  ) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized || state.branchRole != 'primary') {
      throw const MultibranchLicenseException(
        'Solo el dispositivo principal puede rechazar equipos.',
        code: 'PRIMARY_DEVICE_REQUIRED',
      );
    }
    if (!RegExp(r'^[0-9]{6}

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
,
        caseSensitive: false,
      ).hasMatch(value);

  Future<Map<String, Object?>> _deviceProof(
    String baseUrl,
    String installationId,
    String purpose,
  ) async {
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final challenge = await _request(
      baseUrl,
      'POST',
      '/device-identity/challenges',
      body: {
        'installation_id': installationId,
        'device_public_key': identity.publicKey,
        'purpose': purpose,
      },
    );
    final document = challenge['signing_document'];
    final challengeId = challenge['challenge_id']?.toString();
    if (document is! Map || challengeId == null || challengeId.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un desafío de identidad válido.',
        code: 'INVALID_DEVICE_CHALLENGE',
      );
    }
    final signingDocument = document.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final signature = await AndroidDeviceIdentity.signDocument(signingDocument);
    return {
      'device_public_key': identity.publicKey,
      'device_challenge_id': challengeId,
      'device_signature': signature,
      'device_metadata': identity.metadata,
    };
  }

  String _normalizeBaseUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const MultibranchLicenseException(
        'Escribe una dirección HTTPS válida de eShok App Manager',
      );
    }
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      throw const MultibranchLicenseException(
        'Fuera de la red local eShok App Manager debe usar HTTPS. '
        'No envíes el serial ni credenciales mediante HTTP público.',
      );
    }
    return uri.replace(path: '', query: null, fragment: null).toString();
  }

  bool _isPrivateHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '::1' ||
        normalized == '127.0.0.1' ||
        normalized.endsWith('.local')) {
      return true;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.address.split('.').map(int.parse).toList();
    return octets[0] == 10 ||
        (octets[0] == 192 && octets[1] == 168) ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 169 && octets[1] == 254);
  }

  Future<Map<String, dynamic>> _request(
    String baseUrl,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$baseUrl/api/v1$path');
      final request =
          await client.openUrl(method, uri).timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final raw = await response.transform(utf8.decoder).join();
      Map<String, dynamic> decoded = {};
      if (raw.trim().isNotEmpty) {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) decoded = value;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded['detail'];
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])
                ?.toString()
            : detail?.toString();
        final code = detail is Map ? detail['code']?.toString() : null;
        throw MultibranchLicenseException(
          message ??
              'eShok App Manager respondió HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      return decoded;
    } on MultibranchLicenseException {
      rethrow;
    } on SocketException {
      throw const MultibranchLicenseException(
        'No se pudo conectar a eShok App Manager. Comprueba Internet o la red privada.',
      );
    } on HttpException catch (error) {
      throw MultibranchLicenseException('Error de conexión: ${error.message}');
    } on FormatException {
      throw const MultibranchLicenseException(
        'eShok App Manager devolvió una respuesta inválida.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getPublicKey(String baseUrl) async {
    final document = await _request(baseUrl, 'GET', '/licensing/public-key');
    final encoded = document['public_key']?.toString();
    final id = document['key_id']?.toString();
    if (document['algorithm'] != 'Ed25519' || encoded == null || id == null) {
      throw const MultibranchLicenseException(
        'App Manager no publicó una clave Ed25519 válida.',
      );
    }
    final raw = base64.decode(encoded);
    if (raw.length != 32) {
      throw const MultibranchLicenseException(
        'La clave pública de App Manager no tiene 32 bytes.',
      );
    }
    final calculatedId = sha256.convert(raw).toString().substring(0, 16);
    if (calculatedId != id) {
      throw const MultibranchLicenseException(
        'La huella de la clave de App Manager no coincide.',
      );
    }
    return {'publicKeyDerB64': encoded, 'keyId': id};
  }

  dynamic _sortedJsonValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _sortedJsonValue(value[key]),
      };
    }
    if (value is List) {
      return value.map(_sortedJsonValue).toList();
    }
    return value;
  }

  Future<bool> verifyLease({
    required Map<String, dynamic> lease,
    required String publicKeyDerB64,
    required String keyId,
    required String expectedFingerprint,
  }) async {
    try {
      if (lease['algorithm'] != 'Ed25519' || lease['key_id'] != keyId) {
        return false;
      }
      final payload = Map<String, dynamic>.from(lease['payload'] as Map);
      if (payload['product'] != 'eshokfix' ||
          payload['device_fingerprint'] != expectedFingerprint ||
          payload['document_type'] != 'eshok_enterprise_device_lease') {
        return false;
      }
      final expiry = DateTime.tryParse(payload['expires_at']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) return false;

      // App Manager publishes the 32-byte Ed25519 public key in raw Base64,
      // not the DER envelope used by the retired licensing server.
      final rawKey = base64.decode(publicKeyDerB64);
      if (rawKey.length != 32) return false;
      final calculatedId = sha256.convert(rawKey).toString().substring(0, 16);
      if (calculatedId != keyId) return false;

      final signatureText = lease['signature']?.toString();
      if (signatureText == null || signatureText.isEmpty) return false;
      final signatureBytes = base64Url.decode(base64Url.normalize(signatureText));
      final publicKey = SimplePublicKey(rawKey, type: KeyPairType.ed25519);
      final signature = Signature(signatureBytes, publicKey: publicKey);
      final message = utf8.encode(jsonEncode(_sortedJsonValue(payload)));
      return await _ed25519.verify(message, signature: signature);
    } catch (_) {
      return false;
    }
  }

  Future<MultibranchLicenseState?> restore() async {
    final raw = await _storage.read(key: _stateKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final lease = Map<String, dynamic>.from(value['lease'] as Map);
      final publicKeyDerB64 = value['publicKeyDerB64'].toString();
      final keyId = value['keyId'].toString();
      final fingerprint = value['deviceFingerprint'].toString();
      final signatureValid = await verifyLease(
        lease: lease,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        expectedFingerprint: fingerprint,
      );
      if (!signatureValid) {
        // Do not retain tokens or server addresses issued by the retired
        // licensing service, or any locally stored lease that fails verification.
        await _storage.delete(key: _stateKey);
        // The configured remote App Manager URL is independent from a lease.
        // Preserve it so the user can recover activation or update the app.
        // Keep the installation fingerprint and saved customer key for recovery.
        return null;
      }
      return MultibranchLicenseState(
        serverUrl: value['serverUrl'].toString(),
        activationToken: value['activationToken'].toString(),
        deviceFingerprint: fingerprint,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        lease: lease,
        checkIntervalDays:
            (value['checkIntervalDays'] as num?)?.toInt() ?? 8,
        lastVerifiedAt: DateTime.tryParse(
              value['lastVerifiedAt']?.toString() ?? '',
            )?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        remoteRevoked: value['remoteRevoked'] == true,
        signatureValid: signatureValid,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MultibranchLicenseState> _saveAndRestore({
    required String serverUrl,
    required String activationToken,
    required String fingerprint,
    required Map<String, dynamic> publicKey,
    required Map<String, dynamic> lease,
    required int checkIntervalDays,
  }) async {
    final keyDer = publicKey['publicKeyDerB64'].toString();
    final keyId = publicKey['keyId'].toString();
    final valid = await verifyLease(
      lease: lease,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      expectedFingerprint: fingerprint,
    );
    if (!valid) {
      throw const MultibranchLicenseException(
        'La firma del lease no es válida. No se guardó la activación.',
      );
    }
    final state = MultibranchLicenseState(
      serverUrl: serverUrl,
      activationToken: activationToken,
      deviceFingerprint: fingerprint,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      lease: lease,
      checkIntervalDays: checkIntervalDays,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    await _storage.write(key: _serverUrlKey, value: serverUrl);
    await _storage.write(key: _stateKey, value: jsonEncode(state.toJson()));
    await _storage.write(key: _branchRoleKey, value: state.branchRole);
    return state;
  }

  Future<MultibranchLicenseState> activatePrimary({
    required String serverUrl,
    required String serialNumber,
    required String deviceLabel,
    required String branchName,
    bool recoverExisting = false,
  }) async {
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': recoverExisting,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
).hasMatch(approvalPin.trim())) {
      throw const MultibranchLicenseException(
        'Configura un PIN de aprobación de seis dígitos.',
        code: 'APPROVAL_PIN_REQUIRED',
      );
    }
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final serverKey = await _getPublicKey(baseUrl);
    final installationId = await _installationId();
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final proof = await _deviceProof(baseUrl, installationId, 'primary_activation');
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': installationId,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': false,
        'approval_pin': approvalPin.trim(),
        ...proof,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final key = {
      'publicKeyDerB64': serverKey['publicKeyDerB64'],
      'keyId': serverKey['keyId'],
    };
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: identity.fingerprint,
      installationId: installationId,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
,
        caseSensitive: false,
      ).hasMatch(value);

  Future<Map<String, Object?>> _deviceProof(
    String baseUrl,
    String installationId,
    String purpose,
  ) async {
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final challenge = await _request(
      baseUrl,
      'POST',
      '/device-identity/challenges',
      body: {
        'installation_id': installationId,
        'device_public_key': identity.publicKey,
        'purpose': purpose,
      },
    );
    final document = challenge['signing_document'];
    final challengeId = challenge['challenge_id']?.toString();
    if (document is! Map || challengeId == null || challengeId.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un desafío de identidad válido.',
        code: 'INVALID_DEVICE_CHALLENGE',
      );
    }
    final signingDocument = document.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final signature = await AndroidDeviceIdentity.signDocument(signingDocument);
    return {
      'device_public_key': identity.publicKey,
      'device_challenge_id': challengeId,
      'device_signature': signature,
      'device_metadata': identity.metadata,
    };
  }

  String _normalizeBaseUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const MultibranchLicenseException(
        'Escribe una dirección HTTPS válida de eShok App Manager',
      );
    }
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      throw const MultibranchLicenseException(
        'Fuera de la red local eShok App Manager debe usar HTTPS. '
        'No envíes el serial ni credenciales mediante HTTP público.',
      );
    }
    return uri.replace(path: '', query: null, fragment: null).toString();
  }

  bool _isPrivateHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '::1' ||
        normalized == '127.0.0.1' ||
        normalized.endsWith('.local')) {
      return true;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.address.split('.').map(int.parse).toList();
    return octets[0] == 10 ||
        (octets[0] == 192 && octets[1] == 168) ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 169 && octets[1] == 254);
  }

  Future<Map<String, dynamic>> _request(
    String baseUrl,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$baseUrl/api/v1$path');
      final request =
          await client.openUrl(method, uri).timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final raw = await response.transform(utf8.decoder).join();
      Map<String, dynamic> decoded = {};
      if (raw.trim().isNotEmpty) {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) decoded = value;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded['detail'];
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])
                ?.toString()
            : detail?.toString();
        final code = detail is Map ? detail['code']?.toString() : null;
        throw MultibranchLicenseException(
          message ??
              'eShok App Manager respondió HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      return decoded;
    } on MultibranchLicenseException {
      rethrow;
    } on SocketException {
      throw const MultibranchLicenseException(
        'No se pudo conectar a eShok App Manager. Comprueba Internet o la red privada.',
      );
    } on HttpException catch (error) {
      throw MultibranchLicenseException('Error de conexión: ${error.message}');
    } on FormatException {
      throw const MultibranchLicenseException(
        'eShok App Manager devolvió una respuesta inválida.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getPublicKey(String baseUrl) async {
    final document = await _request(baseUrl, 'GET', '/licensing/public-key');
    final encoded = document['public_key']?.toString();
    final id = document['key_id']?.toString();
    if (document['algorithm'] != 'Ed25519' || encoded == null || id == null) {
      throw const MultibranchLicenseException(
        'App Manager no publicó una clave Ed25519 válida.',
      );
    }
    final raw = base64.decode(encoded);
    if (raw.length != 32) {
      throw const MultibranchLicenseException(
        'La clave pública de App Manager no tiene 32 bytes.',
      );
    }
    final calculatedId = sha256.convert(raw).toString().substring(0, 16);
    if (calculatedId != id) {
      throw const MultibranchLicenseException(
        'La huella de la clave de App Manager no coincide.',
      );
    }
    return {'publicKeyDerB64': encoded, 'keyId': id};
  }

  dynamic _sortedJsonValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _sortedJsonValue(value[key]),
      };
    }
    if (value is List) {
      return value.map(_sortedJsonValue).toList();
    }
    return value;
  }

  Future<bool> verifyLease({
    required Map<String, dynamic> lease,
    required String publicKeyDerB64,
    required String keyId,
    required String expectedFingerprint,
  }) async {
    try {
      if (lease['algorithm'] != 'Ed25519' || lease['key_id'] != keyId) {
        return false;
      }
      final payload = Map<String, dynamic>.from(lease['payload'] as Map);
      if (payload['product'] != 'eshokfix' ||
          payload['device_fingerprint'] != expectedFingerprint ||
          payload['document_type'] != 'eshok_enterprise_device_lease') {
        return false;
      }
      final expiry = DateTime.tryParse(payload['expires_at']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) return false;

      // App Manager publishes the 32-byte Ed25519 public key in raw Base64,
      // not the DER envelope used by the retired licensing server.
      final rawKey = base64.decode(publicKeyDerB64);
      if (rawKey.length != 32) return false;
      final calculatedId = sha256.convert(rawKey).toString().substring(0, 16);
      if (calculatedId != keyId) return false;

      final signatureText = lease['signature']?.toString();
      if (signatureText == null || signatureText.isEmpty) return false;
      final signatureBytes = base64Url.decode(base64Url.normalize(signatureText));
      final publicKey = SimplePublicKey(rawKey, type: KeyPairType.ed25519);
      final signature = Signature(signatureBytes, publicKey: publicKey);
      final message = utf8.encode(jsonEncode(_sortedJsonValue(payload)));
      return await _ed25519.verify(message, signature: signature);
    } catch (_) {
      return false;
    }
  }

  Future<MultibranchLicenseState?> restore() async {
    final raw = await _storage.read(key: _stateKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final lease = Map<String, dynamic>.from(value['lease'] as Map);
      final publicKeyDerB64 = value['publicKeyDerB64'].toString();
      final keyId = value['keyId'].toString();
      final fingerprint = value['deviceFingerprint'].toString();
      final signatureValid = await verifyLease(
        lease: lease,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        expectedFingerprint: fingerprint,
      );
      if (!signatureValid) {
        // Do not retain tokens or server addresses issued by the retired
        // licensing service, or any locally stored lease that fails verification.
        await _storage.delete(key: _stateKey);
        // The configured remote App Manager URL is independent from a lease.
        // Preserve it so the user can recover activation or update the app.
        // Keep the installation fingerprint and saved customer key for recovery.
        return null;
      }
      return MultibranchLicenseState(
        serverUrl: value['serverUrl'].toString(),
        activationToken: value['activationToken'].toString(),
        deviceFingerprint: fingerprint,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        lease: lease,
        checkIntervalDays:
            (value['checkIntervalDays'] as num?)?.toInt() ?? 8,
        lastVerifiedAt: DateTime.tryParse(
              value['lastVerifiedAt']?.toString() ?? '',
            )?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        remoteRevoked: value['remoteRevoked'] == true,
        signatureValid: signatureValid,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MultibranchLicenseState> _saveAndRestore({
    required String serverUrl,
    required String activationToken,
    required String fingerprint,
    required Map<String, dynamic> publicKey,
    required Map<String, dynamic> lease,
    required int checkIntervalDays,
  }) async {
    final keyDer = publicKey['publicKeyDerB64'].toString();
    final keyId = publicKey['keyId'].toString();
    final valid = await verifyLease(
      lease: lease,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      expectedFingerprint: fingerprint,
    );
    if (!valid) {
      throw const MultibranchLicenseException(
        'La firma del lease no es válida. No se guardó la activación.',
      );
    }
    final state = MultibranchLicenseState(
      serverUrl: serverUrl,
      activationToken: activationToken,
      deviceFingerprint: fingerprint,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      lease: lease,
      checkIntervalDays: checkIntervalDays,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    await _storage.write(key: _serverUrlKey, value: serverUrl);
    await _storage.write(key: _stateKey, value: jsonEncode(state.toJson()));
    await _storage.write(key: _branchRoleKey, value: state.branchRole);
    return state;
  }

  Future<MultibranchLicenseState> activatePrimary({
    required String serverUrl,
    required String serialNumber,
    required String deviceLabel,
    required String branchName,
    bool recoverExisting = false,
  }) async {
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': recoverExisting,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
).hasMatch(approvalPin.trim())) {
      throw const MultibranchLicenseException(
        'El PIN de aprobación debe tener seis dígitos.',
        code: 'INVALID_APPROVAL_PIN',
      );
    }
    await _request(
      state.serverUrl,
      'POST',
      '/licenses/access-requests/${Uri.encodeComponent(requestId)}/reject',
      body: {
        'activation_token': state.activationToken,
        'approval_pin': approvalPin.trim(),
      },
    );
  }

  Stream<Map<String, dynamic>> watchPrimaryRequests() async* {
    final state = await restore();
    if (state == null || !state.syncAuthorized || state.branchRole != 'primary') {
      throw const MultibranchLicenseException(
        'Solo el dispositivo principal puede recibir solicitudes.',
        code: 'PRIMARY_DEVICE_REQUIRED',
      );
    }
    final base = Uri.parse(state.serverUrl);
    final uri = base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '/api/v1/live/primary',
      query: null,
      fragment: null,
    );
    final socket = await WebSocket.connect(uri.toString());
    try {
      socket.add(jsonEncode({'activation_token': state.activationToken}));
      await for (final message in socket) {
        if (message is! String) continue;
        final decoded = jsonDecode(message);
        if (decoded is Map) {
          yield decoded.map((key, value) => MapEntry(key.toString(), value));
        }
      }
    } finally {
      await socket.close();
    }
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
,
        caseSensitive: false,
      ).hasMatch(value);

  Future<Map<String, Object?>> _deviceProof(
    String baseUrl,
    String installationId,
    String purpose,
  ) async {
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final challenge = await _request(
      baseUrl,
      'POST',
      '/device-identity/challenges',
      body: {
        'installation_id': installationId,
        'device_public_key': identity.publicKey,
        'purpose': purpose,
      },
    );
    final document = challenge['signing_document'];
    final challengeId = challenge['challenge_id']?.toString();
    if (document is! Map || challengeId == null || challengeId.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un desafío de identidad válido.',
        code: 'INVALID_DEVICE_CHALLENGE',
      );
    }
    final signingDocument = document.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final signature = await AndroidDeviceIdentity.signDocument(signingDocument);
    return {
      'device_public_key': identity.publicKey,
      'device_challenge_id': challengeId,
      'device_signature': signature,
      'device_metadata': identity.metadata,
    };
  }

  String _normalizeBaseUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const MultibranchLicenseException(
        'Escribe una dirección HTTPS válida de eShok App Manager',
      );
    }
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      throw const MultibranchLicenseException(
        'Fuera de la red local eShok App Manager debe usar HTTPS. '
        'No envíes el serial ni credenciales mediante HTTP público.',
      );
    }
    return uri.replace(path: '', query: null, fragment: null).toString();
  }

  bool _isPrivateHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '::1' ||
        normalized == '127.0.0.1' ||
        normalized.endsWith('.local')) {
      return true;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.address.split('.').map(int.parse).toList();
    return octets[0] == 10 ||
        (octets[0] == 192 && octets[1] == 168) ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 169 && octets[1] == 254);
  }

  Future<Map<String, dynamic>> _request(
    String baseUrl,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$baseUrl/api/v1$path');
      final request =
          await client.openUrl(method, uri).timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final raw = await response.transform(utf8.decoder).join();
      Map<String, dynamic> decoded = {};
      if (raw.trim().isNotEmpty) {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) decoded = value;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded['detail'];
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])
                ?.toString()
            : detail?.toString();
        final code = detail is Map ? detail['code']?.toString() : null;
        throw MultibranchLicenseException(
          message ??
              'eShok App Manager respondió HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      return decoded;
    } on MultibranchLicenseException {
      rethrow;
    } on SocketException {
      throw const MultibranchLicenseException(
        'No se pudo conectar a eShok App Manager. Comprueba Internet o la red privada.',
      );
    } on HttpException catch (error) {
      throw MultibranchLicenseException('Error de conexión: ${error.message}');
    } on FormatException {
      throw const MultibranchLicenseException(
        'eShok App Manager devolvió una respuesta inválida.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getPublicKey(String baseUrl) async {
    final document = await _request(baseUrl, 'GET', '/licensing/public-key');
    final encoded = document['public_key']?.toString();
    final id = document['key_id']?.toString();
    if (document['algorithm'] != 'Ed25519' || encoded == null || id == null) {
      throw const MultibranchLicenseException(
        'App Manager no publicó una clave Ed25519 válida.',
      );
    }
    final raw = base64.decode(encoded);
    if (raw.length != 32) {
      throw const MultibranchLicenseException(
        'La clave pública de App Manager no tiene 32 bytes.',
      );
    }
    final calculatedId = sha256.convert(raw).toString().substring(0, 16);
    if (calculatedId != id) {
      throw const MultibranchLicenseException(
        'La huella de la clave de App Manager no coincide.',
      );
    }
    return {'publicKeyDerB64': encoded, 'keyId': id};
  }

  dynamic _sortedJsonValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _sortedJsonValue(value[key]),
      };
    }
    if (value is List) {
      return value.map(_sortedJsonValue).toList();
    }
    return value;
  }

  Future<bool> verifyLease({
    required Map<String, dynamic> lease,
    required String publicKeyDerB64,
    required String keyId,
    required String expectedFingerprint,
  }) async {
    try {
      if (lease['algorithm'] != 'Ed25519' || lease['key_id'] != keyId) {
        return false;
      }
      final payload = Map<String, dynamic>.from(lease['payload'] as Map);
      if (payload['product'] != 'eshokfix' ||
          payload['device_fingerprint'] != expectedFingerprint ||
          payload['document_type'] != 'eshok_enterprise_device_lease') {
        return false;
      }
      final expiry = DateTime.tryParse(payload['expires_at']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) return false;

      // App Manager publishes the 32-byte Ed25519 public key in raw Base64,
      // not the DER envelope used by the retired licensing server.
      final rawKey = base64.decode(publicKeyDerB64);
      if (rawKey.length != 32) return false;
      final calculatedId = sha256.convert(rawKey).toString().substring(0, 16);
      if (calculatedId != keyId) return false;

      final signatureText = lease['signature']?.toString();
      if (signatureText == null || signatureText.isEmpty) return false;
      final signatureBytes = base64Url.decode(base64Url.normalize(signatureText));
      final publicKey = SimplePublicKey(rawKey, type: KeyPairType.ed25519);
      final signature = Signature(signatureBytes, publicKey: publicKey);
      final message = utf8.encode(jsonEncode(_sortedJsonValue(payload)));
      return await _ed25519.verify(message, signature: signature);
    } catch (_) {
      return false;
    }
  }

  Future<MultibranchLicenseState?> restore() async {
    final raw = await _storage.read(key: _stateKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final lease = Map<String, dynamic>.from(value['lease'] as Map);
      final publicKeyDerB64 = value['publicKeyDerB64'].toString();
      final keyId = value['keyId'].toString();
      final fingerprint = value['deviceFingerprint'].toString();
      final signatureValid = await verifyLease(
        lease: lease,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        expectedFingerprint: fingerprint,
      );
      if (!signatureValid) {
        // Do not retain tokens or server addresses issued by the retired
        // licensing service, or any locally stored lease that fails verification.
        await _storage.delete(key: _stateKey);
        // The configured remote App Manager URL is independent from a lease.
        // Preserve it so the user can recover activation or update the app.
        // Keep the installation fingerprint and saved customer key for recovery.
        return null;
      }
      return MultibranchLicenseState(
        serverUrl: value['serverUrl'].toString(),
        activationToken: value['activationToken'].toString(),
        deviceFingerprint: fingerprint,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        lease: lease,
        checkIntervalDays:
            (value['checkIntervalDays'] as num?)?.toInt() ?? 8,
        lastVerifiedAt: DateTime.tryParse(
              value['lastVerifiedAt']?.toString() ?? '',
            )?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        remoteRevoked: value['remoteRevoked'] == true,
        signatureValid: signatureValid,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MultibranchLicenseState> _saveAndRestore({
    required String serverUrl,
    required String activationToken,
    required String fingerprint,
    required Map<String, dynamic> publicKey,
    required Map<String, dynamic> lease,
    required int checkIntervalDays,
  }) async {
    final keyDer = publicKey['publicKeyDerB64'].toString();
    final keyId = publicKey['keyId'].toString();
    final valid = await verifyLease(
      lease: lease,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      expectedFingerprint: fingerprint,
    );
    if (!valid) {
      throw const MultibranchLicenseException(
        'La firma del lease no es válida. No se guardó la activación.',
      );
    }
    final state = MultibranchLicenseState(
      serverUrl: serverUrl,
      activationToken: activationToken,
      deviceFingerprint: fingerprint,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      lease: lease,
      checkIntervalDays: checkIntervalDays,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    await _storage.write(key: _serverUrlKey, value: serverUrl);
    await _storage.write(key: _stateKey, value: jsonEncode(state.toJson()));
    await _storage.write(key: _branchRoleKey, value: state.branchRole);
    return state;
  }

  Future<MultibranchLicenseState> activatePrimary({
    required String serverUrl,
    required String serialNumber,
    required String deviceLabel,
    required String branchName,
    bool recoverExisting = false,
  }) async {
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': recoverExisting,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
).hasMatch(approvalPin.trim())) {
      throw const MultibranchLicenseException(
        'Configura un PIN de aprobación de seis dígitos.',
        code: 'APPROVAL_PIN_REQUIRED',
      );
    }
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final serverKey = await _getPublicKey(baseUrl);
    final installationId = await _installationId();
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final proof = await _deviceProof(baseUrl, installationId, 'primary_activation');
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': installationId,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': false,
        'approval_pin': approvalPin.trim(),
        ...proof,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final key = {
      'publicKeyDerB64': serverKey['publicKeyDerB64'],
      'keyId': serverKey['keyId'],
    };
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: identity.fingerprint,
      installationId: installationId,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
,
        caseSensitive: false,
      ).hasMatch(value);

  Future<Map<String, Object?>> _deviceProof(
    String baseUrl,
    String installationId,
    String purpose,
  ) async {
    final identity = await AndroidDeviceIdentity.getOrCreate();
    final challenge = await _request(
      baseUrl,
      'POST',
      '/device-identity/challenges',
      body: {
        'installation_id': installationId,
        'device_public_key': identity.publicKey,
        'purpose': purpose,
      },
    );
    final document = challenge['signing_document'];
    final challengeId = challenge['challenge_id']?.toString();
    if (document is! Map || challengeId == null || challengeId.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un desafío de identidad válido.',
        code: 'INVALID_DEVICE_CHALLENGE',
      );
    }
    final signingDocument = document.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final signature = await AndroidDeviceIdentity.signDocument(signingDocument);
    return {
      'device_public_key': identity.publicKey,
      'device_challenge_id': challengeId,
      'device_signature': signature,
      'device_metadata': identity.metadata,
    };
  }

  String _normalizeBaseUrl(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const MultibranchLicenseException(
        'Escribe una dirección HTTPS válida de eShok App Manager',
      );
    }
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      throw const MultibranchLicenseException(
        'Fuera de la red local eShok App Manager debe usar HTTPS. '
        'No envíes el serial ni credenciales mediante HTTP público.',
      );
    }
    return uri.replace(path: '', query: null, fragment: null).toString();
  }

  bool _isPrivateHost(String host) {
    final normalized = host.toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '::1' ||
        normalized == '127.0.0.1' ||
        normalized.endsWith('.local')) {
      return true;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.address.split('.').map(int.parse).toList();
    return octets[0] == 10 ||
        (octets[0] == 192 && octets[1] == 168) ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 169 && octets[1] == 254);
  }

  Future<Map<String, dynamic>> _request(
    String baseUrl,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$baseUrl/api/v1$path');
      final request =
          await client.openUrl(method, uri).timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final raw = await response.transform(utf8.decoder).join();
      Map<String, dynamic> decoded = {};
      if (raw.trim().isNotEmpty) {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) decoded = value;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded['detail'];
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])
                ?.toString()
            : detail?.toString();
        final code = detail is Map ? detail['code']?.toString() : null;
        throw MultibranchLicenseException(
          message ??
              'eShok App Manager respondió HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      return decoded;
    } on MultibranchLicenseException {
      rethrow;
    } on SocketException {
      throw const MultibranchLicenseException(
        'No se pudo conectar a eShok App Manager. Comprueba Internet o la red privada.',
      );
    } on HttpException catch (error) {
      throw MultibranchLicenseException('Error de conexión: ${error.message}');
    } on FormatException {
      throw const MultibranchLicenseException(
        'eShok App Manager devolvió una respuesta inválida.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getPublicKey(String baseUrl) async {
    final document = await _request(baseUrl, 'GET', '/licensing/public-key');
    final encoded = document['public_key']?.toString();
    final id = document['key_id']?.toString();
    if (document['algorithm'] != 'Ed25519' || encoded == null || id == null) {
      throw const MultibranchLicenseException(
        'App Manager no publicó una clave Ed25519 válida.',
      );
    }
    final raw = base64.decode(encoded);
    if (raw.length != 32) {
      throw const MultibranchLicenseException(
        'La clave pública de App Manager no tiene 32 bytes.',
      );
    }
    final calculatedId = sha256.convert(raw).toString().substring(0, 16);
    if (calculatedId != id) {
      throw const MultibranchLicenseException(
        'La huella de la clave de App Manager no coincide.',
      );
    }
    return {'publicKeyDerB64': encoded, 'keyId': id};
  }

  dynamic _sortedJsonValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: _sortedJsonValue(value[key]),
      };
    }
    if (value is List) {
      return value.map(_sortedJsonValue).toList();
    }
    return value;
  }

  Future<bool> verifyLease({
    required Map<String, dynamic> lease,
    required String publicKeyDerB64,
    required String keyId,
    required String expectedFingerprint,
  }) async {
    try {
      if (lease['algorithm'] != 'Ed25519' || lease['key_id'] != keyId) {
        return false;
      }
      final payload = Map<String, dynamic>.from(lease['payload'] as Map);
      if (payload['product'] != 'eshokfix' ||
          payload['device_fingerprint'] != expectedFingerprint ||
          payload['document_type'] != 'eshok_enterprise_device_lease') {
        return false;
      }
      final expiry = DateTime.tryParse(payload['expires_at']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) return false;

      // App Manager publishes the 32-byte Ed25519 public key in raw Base64,
      // not the DER envelope used by the retired licensing server.
      final rawKey = base64.decode(publicKeyDerB64);
      if (rawKey.length != 32) return false;
      final calculatedId = sha256.convert(rawKey).toString().substring(0, 16);
      if (calculatedId != keyId) return false;

      final signatureText = lease['signature']?.toString();
      if (signatureText == null || signatureText.isEmpty) return false;
      final signatureBytes = base64Url.decode(base64Url.normalize(signatureText));
      final publicKey = SimplePublicKey(rawKey, type: KeyPairType.ed25519);
      final signature = Signature(signatureBytes, publicKey: publicKey);
      final message = utf8.encode(jsonEncode(_sortedJsonValue(payload)));
      return await _ed25519.verify(message, signature: signature);
    } catch (_) {
      return false;
    }
  }

  Future<MultibranchLicenseState?> restore() async {
    final raw = await _storage.read(key: _stateKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final lease = Map<String, dynamic>.from(value['lease'] as Map);
      final publicKeyDerB64 = value['publicKeyDerB64'].toString();
      final keyId = value['keyId'].toString();
      final fingerprint = value['deviceFingerprint'].toString();
      final signatureValid = await verifyLease(
        lease: lease,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        expectedFingerprint: fingerprint,
      );
      if (!signatureValid) {
        // Do not retain tokens or server addresses issued by the retired
        // licensing service, or any locally stored lease that fails verification.
        await _storage.delete(key: _stateKey);
        // The configured remote App Manager URL is independent from a lease.
        // Preserve it so the user can recover activation or update the app.
        // Keep the installation fingerprint and saved customer key for recovery.
        return null;
      }
      return MultibranchLicenseState(
        serverUrl: value['serverUrl'].toString(),
        activationToken: value['activationToken'].toString(),
        deviceFingerprint: fingerprint,
        publicKeyDerB64: publicKeyDerB64,
        keyId: keyId,
        lease: lease,
        checkIntervalDays:
            (value['checkIntervalDays'] as num?)?.toInt() ?? 8,
        lastVerifiedAt: DateTime.tryParse(
              value['lastVerifiedAt']?.toString() ?? '',
            )?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        remoteRevoked: value['remoteRevoked'] == true,
        signatureValid: signatureValid,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MultibranchLicenseState> _saveAndRestore({
    required String serverUrl,
    required String activationToken,
    required String fingerprint,
    required Map<String, dynamic> publicKey,
    required Map<String, dynamic> lease,
    required int checkIntervalDays,
  }) async {
    final keyDer = publicKey['publicKeyDerB64'].toString();
    final keyId = publicKey['keyId'].toString();
    final valid = await verifyLease(
      lease: lease,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      expectedFingerprint: fingerprint,
    );
    if (!valid) {
      throw const MultibranchLicenseException(
        'La firma del lease no es válida. No se guardó la activación.',
      );
    }
    final state = MultibranchLicenseState(
      serverUrl: serverUrl,
      activationToken: activationToken,
      deviceFingerprint: fingerprint,
      publicKeyDerB64: keyDer,
      keyId: keyId,
      lease: lease,
      checkIntervalDays: checkIntervalDays,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );
    await _storage.write(key: _serverUrlKey, value: serverUrl);
    await _storage.write(key: _stateKey, value: jsonEncode(state.toJson()));
    await _storage.write(key: _branchRoleKey, value: state.branchRole);
    return state;
  }

  Future<MultibranchLicenseState> activatePrimary({
    required String serverUrl,
    required String serialNumber,
    required String deviceLabel,
    required String branchName,
    bool recoverExisting = false,
  }) async {
    final baseUrl = _normalizeBaseUrl(serverUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final normalizedSerial = serialNumber.trim().toUpperCase();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/activate-primary',
      body: {
        'product_code': 'eshokfix',
        'license_key': normalizedSerial,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
        'branch_name': branchName.trim(),
        'recover_existing': recoverExisting,
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'El servidor no devolvió un token de activación válido.',
      );
    }
    final state = await _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
    await _storage.write(key: _customerKeyKey, value: normalizedSerial);
    await _storage.write(key: _primaryBranchNameKey, value: branchName.trim());
    await _storage.write(key: _deviceLabelKey, value: deviceLabel.trim());
    return state;
  }

  Future<MultibranchLicenseState> recoverPrimary({
    String? licenseKey,
  }) async {
    final current = await restore();
    final savedRole = current?.branchRole ??
        (await _storage.read(key: _branchRoleKey))?.toLowerCase();
    if (savedRole == 'secondary') {
      throw const MultibranchLicenseException(
        'Este equipo pertenece a una sucursal secundaria. Para recuperar su acceso necesitas una nueva invitación desde el dispositivo principal.',
      );
    }
    final storedKey = await savedCustomerLicenseKey();
    final key = (licenseKey ?? '').trim().isNotEmpty
        ? licenseKey!.trim()
        : (storedKey ?? '').trim();
    if (key.isEmpty) {
      throw const MultibranchLicenseException(
        'Escribe la clave comercial ESHK de esta empresa para recuperar el dispositivo principal.',
      );
    }
    final branchName = current?.branchName ??
        (await _storage.read(key: _primaryBranchNameKey)) ??
        'Sucursal principal';
    final deviceLabel = (await _storage.read(key: _deviceLabelKey)) ??
        current?.payload['device_label']?.toString() ??
        'Dispositivo principal';
    final serverUrl = current?.serverUrl ?? await savedServerUrl();
    return activatePrimary(
      serverUrl: serverUrl,
      serialNumber: key,
      deviceLabel: deviceLabel,
      branchName: branchName,
      recoverExisting: true,
    );
  }

  Future<MultibranchLicenseState> joinBranch({
    required String serverUrl,
    required String invitationCode,
    required String deviceLabel,
  }) async {
    var resolvedUrl = serverUrl;
    var resolvedInvitation = invitationCode.trim();
    const prefix = 'ESHOK-INVITE-1|';
    if (resolvedInvitation.startsWith(prefix)) {
      final parts = resolvedInvitation.split('|');
      if (parts.length != 3 || parts[0] != 'ESHOK-INVITE-1') {
        throw const MultibranchLicenseException(
          'La invitación compartida está incompleta o dañada.',
        );
      }
      resolvedUrl = parts[1];
      resolvedInvitation = parts[2];
    }
    final baseUrl = _normalizeBaseUrl(resolvedUrl);
    final key = await _getPublicKey(baseUrl);
    final fingerprint = await _deviceFingerprint();
    final result = await _request(
      baseUrl,
      'POST',
      '/licenses/join',
      body: {
        'invitation_code': resolvedInvitation,
        'installation_id': fingerprint,
        'device_label': deviceLabel.trim(),
      },
    );
    final lease = Map<String, dynamic>.from(result['lease'] as Map);
    final token = result['activation_token']?.toString();
    if (token == null || token.length < 32) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un token de activación válido.',
      );
    }
    return _saveAndRestore(
      serverUrl: baseUrl,
      activationToken: token,
      fingerprint: fingerprint,
      publicKey: key,
      lease: lease,
      checkIntervalDays:
          (result['check_interval_days'] as num?)?.toInt() ?? 8,
    );
  }

  Future<Map<String, dynamic>> createInvitation({
    required String branchName,
    String? branchId,
    int expiresHours = 24,
  }) async {
    final state = await restore();
    if (state == null || !state.syncAuthorized) {
      throw const MultibranchLicenseException(
        'Necesitas una autorización vigente para crear invitaciones. '
        'Los datos locales siguen disponibles.',
      );
    }
    final invitation = await _request(
      state.serverUrl,
      'POST',
      '/licenses/invitations',
      body: {
        'activation_token': state.activationToken,
        'branch_name': branchName.trim(),
        'expires_hours': expiresHours,
        ...?(branchId == null ? null : {'branch_id': branchId}),
      },
    );
    final code = invitation['invitation_code']?.toString();
    final connectionUrl = (
      invitation['connection_url'] ?? state.serverUrl
    ).toString();
    if (code == null || code.isEmpty) {
      throw const MultibranchLicenseException(
        'App Manager no devolvió un código de invitación.',
      );
    }
    final connectionUri = Uri.tryParse(connectionUrl);
    if (connectionUri != null &&
        connectionUri.hasAuthority &&
        connectionUri.host.isNotEmpty &&
        !_isPrivateHost(connectionUri.host)) {
      invitation['share_payload'] = 'ESHOK-INVITE-1|$connectionUrl|$code';
    } else {
      invitation['share_payload'] = code;
    }
    return invitation;
  }

  Future<MultibranchLicenseState?> refreshIfDue({bool force = false}) async {
    final state = await restore();
    if (state == null) return null;
    final due = DateTime.now().toUtc().difference(state.lastVerifiedAt) >=
        Duration(days: state.checkIntervalDays);
    if (!force && !due) return state;

    try {
      final result = await _request(
        state.serverUrl,
        'POST',
        '/licenses/verify',
        body: {
          'activation_token': state.activationToken,
          'installation_id': state.deviceFingerprint,
        },
      );
      final lease = Map<String, dynamic>.from(result['lease'] as Map);
      return await _saveAndRestore(
        serverUrl: state.serverUrl,
        activationToken: state.activationToken,
        fingerprint: state.deviceFingerprint,
        publicKey: {
          'publicKeyDerB64': state.publicKeyDerB64,
          'keyId': state.keyId,
        },
        lease: lease,
        checkIntervalDays:
            (result['check_interval_days'] as num?)?.toInt() ??
                state.checkIntervalDays,
      );
    } on MultibranchLicenseException catch (error) {
      if (error.statusCode == 403) {
        final revoked = MultibranchLicenseState(
          serverUrl: state.serverUrl,
          activationToken: state.activationToken,
          deviceFingerprint: state.deviceFingerprint,
          publicKeyDerB64: state.publicKeyDerB64,
          keyId: state.keyId,
          lease: state.lease,
          checkIntervalDays: state.checkIntervalDays,
          lastVerifiedAt: state.lastVerifiedAt,
          remoteRevoked: true,
          signatureValid: state.signatureValid,
        );
        await _storage.write(key: _stateKey, value: jsonEncode(revoked.toJson()));
        return revoked;
      }
      if (force) rethrow;
      return state;
    } catch (_) {
      // Offline-first: do not block local workshop operations on network failures.
      if (force) rethrow;
      return state;
    }
  }
}
