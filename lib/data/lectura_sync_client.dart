import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

bool _isRevocationSignalText(String value) {
  final normalized = value.toUpperCase();
  return normalized.contains('REVOK') ||
      normalized.contains('REVOC') ||
      normalized.contains('CADUC') ||
      normalized.contains('EXPIRED') ||
      normalized.contains('DEVICE_DISABLED') ||
      normalized.contains('BRANCH_DISABLED') ||
      normalized.contains('LICENSE_DISABLED') ||
      normalized.contains('DEVICE_NOT_AUTHORIZED') ||
      normalized.contains('AUTHORIZATION_TERMINATED');
}

/// Transport client for App Manager's Lectura eShok synchronization gateway.
///
/// WebSocket notifications are only hints. Durable operations are recovered
/// through [pullChanges] using the persisted server cursor.
class LecturaSyncClient {
  LecturaSyncClient({
    required String baseUrl,
    required this.activationToken,
    required this.installationId,
    this._timeout = const Duration(seconds: 12),
    HttpClient? httpClient,
  }) : _baseUri = _validateBaseUrl(baseUrl),
       _httpClient = httpClient ?? HttpClient() {
    if (activationToken.trim().isEmpty || installationId.trim().isEmpty) {
      throw ArgumentError('Lectura eShok requires an active device token.');
    }
  }

  final Uri _baseUri;
  final Duration _timeout;
  final HttpClient _httpClient;
  final String activationToken;
  final String installationId;
  WebSocket? _socket;
  bool _closed = false;

  static Uri _validateBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('The Lectura server address is invalid.');
    }
    final host = uri.host.toLowerCase();
    final address = InternetAddress.tryParse(host);
    final loopback = host == 'localhost' || (address?.isLoopback ?? false);
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && loopback)) {
      throw ArgumentError('Remote Lectura servers must use HTTPS.');
    }
    return uri.replace(path: '', query: null, fragment: null);
  }

  Uri _route(String path) => _baseUri.resolve(path);

  Future<Map<String, Object?>> pushOperation(
    Map<String, Object?> operation,
  ) => _post('/api/v1/lectura/operations', {
    'activation_token': activationToken,
    'installation_id': installationId,
    'operation': operation,
  });

  Future<void> uploadAttachment({
    required String operationId,
    required File file,
    required int expectedSize,
    required String mimeType,
  }) async {
    if (_closed) throw StateError('LecturaSyncClient is closed.');
    if (expectedSize < 1 || expectedSize > 20 * 1024 * 1024) {
      throw const LecturaSyncException('ATTACHMENT_SIZE_INVALID');
    }
    final actualSize = await file.length();
    if (actualSize != expectedSize) {
      throw const LecturaSyncException('ATTACHMENT_FILE_CHANGED');
    }

    try {
      final request = await _httpClient
          .putUrl(_route('/api/v1/lectura/attachments/${Uri.encodeComponent(operationId)}'))
          .timeout(_timeout);
      request.followRedirects = false;
      request.contentLength = expectedSize;
      request.headers.contentType = ContentType.parse(mimeType);
      request.headers.set('x-activation-token', activationToken);
      request.headers.set('x-installation-id', installationId);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      await request.addStream(file.openRead()).timeout(
        const Duration(minutes: 2),
      );
      final response = await request.close().timeout(_timeout);
      final body = await utf8.decoder.bind(response).join().timeout(_timeout);
      if (body.length > 64 * 1024) {
        throw const LecturaSyncException('ATTACHMENT_RESPONSE_TOO_LARGE');
      }
      final decoded = body.trim().isEmpty ? <String, Object?>{} : jsonDecode(body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded is Map ? decoded['detail'] : decoded;
        final detailMap = detail is Map ? detail : decoded;
        final code = detailMap is Map
            ? (detailMap['code'] ?? (decoded is Map ? decoded['code'] : null))
                ?.toString()
            : null;
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])?.toString()
            : detail?.toString();
        throw LecturaSyncException(
          code ?? message ?? 'ATTACHMENT_UPLOAD_HTTP_${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      if (response.isRedirect || decoded is! Map || decoded['stored'] != true) {
        throw const LecturaSyncException('INVALID_ATTACHMENT_UPLOAD_RESPONSE');
      }
    } on LecturaSyncException {
      rethrow;
    } on TimeoutException {
      throw const LecturaSyncException('ATTACHMENT_UPLOAD_TIMEOUT');
    } on SocketException {
      throw const LecturaSyncException('ATTACHMENT_UPLOAD_NETWORK_UNAVAILABLE');
    } on HttpException {
      throw const LecturaSyncException('ATTACHMENT_UPLOAD_NETWORK_ERROR');
    } on FormatException {
      throw const LecturaSyncException('INVALID_ATTACHMENT_UPLOAD_RESPONSE');
    }
  }

  Future<Uint8List> downloadAttachment({
    required String operationId,
    required int expectedSize,
    required String expectedSha256,
  }) async {
    if (_closed) throw StateError('LecturaSyncClient is closed.');
    if (expectedSize < 1 || expectedSize > 20 * 1024 * 1024) {
      throw const LecturaSyncException('ATTACHMENT_SIZE_INVALID');
    }
    try {
      final request = await _httpClient
          .getUrl(_route('/api/v1/lectura/attachments/${Uri.encodeComponent(operationId)}'))
          .timeout(_timeout);
      request.followRedirects = false;
      request.headers.set('x-activation-token', activationToken);
      request.headers.set('x-installation-id', installationId);
      request.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
      final response = await request.close().timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final body = await utf8.decoder.bind(response).join().timeout(_timeout);
        final decoded = body.trim().isEmpty ? <String, Object?>{} : jsonDecode(body);
        final detail = decoded is Map ? decoded['detail'] : decoded;
        final detailMap = detail is Map ? detail : decoded;
        final code = detailMap is Map
            ? (detailMap['code'] ?? (decoded is Map ? decoded['code'] : null))
                ?.toString()
            : null;
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])?.toString()
            : detail?.toString();
        throw LecturaSyncException(
          code ?? message ?? 'ATTACHMENT_DOWNLOAD_HTTP_${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      if (response.isRedirect) {
        throw const LecturaSyncException('INVALID_ATTACHMENT_RESPONSE');
      }
      final reportedHash = response.headers.value('x-content-sha256');
      final reportedSize = int.tryParse(
        response.headers.value('x-file-size') ?? '',
      );
      if (reportedHash != expectedSha256 || reportedSize != expectedSize) {
        throw const LecturaSyncException('ATTACHMENT_METADATA_MISMATCH');
      }
      final bytes = await response.fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (builder, chunk) {
          if (builder.length + chunk.length > 20 * 1024 * 1024) {
            throw const LecturaSyncException('ATTACHMENT_RESPONSE_TOO_LARGE');
          }
          builder.add(chunk);
          return builder;
        },
      ).timeout(const Duration(minutes: 2));
      final result = bytes.takeBytes();
      if (result.length != expectedSize) {
        throw const LecturaSyncException('ATTACHMENT_SIZE_MISMATCH');
      }
      if (sha256.convert(result).toString() != expectedSha256) {
        throw const LecturaSyncException('ATTACHMENT_HASH_MISMATCH');
      }
      return result;
    } on LecturaSyncException {
      rethrow;
    } on TimeoutException {
      throw const LecturaSyncException('ATTACHMENT_DOWNLOAD_TIMEOUT');
    } on SocketException {
      throw const LecturaSyncException('ATTACHMENT_DOWNLOAD_NETWORK_UNAVAILABLE');
    } on HttpException {
      throw const LecturaSyncException('ATTACHMENT_DOWNLOAD_NETWORK_ERROR');
    } on FormatException {
      throw const LecturaSyncException('INVALID_ATTACHMENT_RESPONSE');
    }
  }

  /// Returns the server's durable cursor and this device's acknowledged cursor.
  Future<Map<String, Object?>> status() => _post('/api/v1/lectura/status', {
    'activation_token': activationToken,
    'installation_id': installationId,
  });

  Future<Map<String, Object?>> pullChanges({
    int after = 0,
    int limit = 200,
  }) {
    if (after < 0 || limit < 1 || limit > 500) {
      throw ArgumentError('The Lectura cursor or page size is invalid.');
    }
    return _post('/api/v1/lectura/changes', {
      'activation_token': activationToken,
      'installation_id': installationId,
      'after': after,
      'limit': limit,
    });
  }

  Future<Map<String, Object?>> _post(
    String path,
    Map<String, Object?> payload,
  ) async {
    if (_closed) throw StateError('LecturaSyncClient is closed.');
    try {
      final request = await _httpClient.postUrl(_route(path)).timeout(_timeout);
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.write(jsonEncode(payload));
      final response = await request.close().timeout(_timeout);
      final body = await utf8.decoder.bind(response).join().timeout(_timeout);
      if (body.length > 1024 * 1024) {
        throw const LecturaSyncException('RESPONSE_TOO_LARGE');
      }
      final decoded = body.trim().isEmpty ? <String, Object?>{} : jsonDecode(body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = decoded is Map ? decoded['detail'] : decoded;
        final detailMap = detail is Map ? detail : decoded;
        final code = detailMap is Map
            ? (detailMap['code'] ?? (decoded is Map ? decoded['code'] : null))
                ?.toString()
            : null;
        final message = detail is Map
            ? (detail['message'] ?? detail['detail'] ?? detail['code'])?.toString()
            : detail?.toString();
        throw LecturaSyncException(
          code ?? message ?? 'HTTP_${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      if (response.isRedirect || decoded is! Map) {
        throw const LecturaSyncException('INVALID_RESPONSE');
      }
      final responseMap = decoded.map(
        (key, value) => MapEntry(key.toString(), value),
      );
      final responseCode = responseMap['code']?.toString();
      final responseStatus = responseMap['status']?.toString();
      final responseMessage = responseMap['message']?.toString() ??
          responseMap['detail']?.toString();
      if (responseMap['revoked'] == true ||
          responseMap['device_revoked'] == true ||
          responseMap['license_revoked'] == true ||
          _isRevocationSignalText(
            '${responseCode ?? ''} ${responseStatus ?? ''} ${responseMessage ?? ''}',
          )) {
        throw LecturaSyncException(
          responseCode ?? responseStatus ?? responseMessage ?? 'DEVICE_REVOKED',
          statusCode: 403,
        );
      }
      return responseMap;
    } on LecturaSyncException {
      rethrow;
    } on TimeoutException {
      throw const LecturaSyncException('NETWORK_TIMEOUT');
    } on SocketException {
      throw const LecturaSyncException('NETWORK_UNAVAILABLE');
    } on HttpException {
      throw const LecturaSyncException('NETWORK_ERROR');
    } on FormatException {
      throw const LecturaSyncException('INVALID_RESPONSE');
    }
  }

  /// Opens a foreground listener. A noise message only triggers a durable pull.
  Stream<Map<String, Object?>> listen() async* {
    if (_closed) throw StateError('LecturaSyncClient is closed.');
    final scheme = _baseUri.scheme == 'https' ? 'wss' : 'ws';
    final uri = _baseUri.replace(
      scheme: scheme,
      path: '/api/v1/lectura/listen',
      query: null,
      fragment: null,
    );
    final socket = await WebSocket.connect(uri.toString()).timeout(_timeout);
    _socket = socket;
    final heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
      if (socket.readyState == WebSocket.open) socket.add('ping');
    });
    socket.add(jsonEncode({
      'activation_token': activationToken,
      'installation_id': installationId,
    }));
    try {
      await for (final message in socket) {
        if (message is! String || message == 'pong' || message == 'ping') continue;
        final decoded = jsonDecode(message);
        if (decoded is Map) {
          yield decoded.map((key, value) => MapEntry(key.toString(), value));
        }
      }
    } on FormatException {
      throw const LecturaSyncException('INVALID_SOCKET_MESSAGE');
    } on WebSocketException {
      throw const LecturaSyncException('NETWORK_ERROR');
    } finally {
      heartbeat.cancel();
      if (identical(_socket, socket)) _socket = null;
    }
  }

  Future<void> close() async {
    _closed = true;
    await _socket?.close();
    _socket = null;
    _httpClient.close(force: true);
  }
}

class LecturaSyncException implements Exception {
  const LecturaSyncException(this.code, {this.statusCode});
  final String code;
  final int? statusCode;

  bool get isAuthorizationRevoked =>
      statusCode == 401 ||
      statusCode == 403 ||
      _isRevocationSignalText(code);

  @override
  String toString() => 'LecturaSyncException($code)';
}
