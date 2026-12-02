import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Transport client for App Manager's Lectura eShok synchronization gateway.
///
/// The WebSocket is only a low-bandwidth change notification channel. Durable
/// operations are always recovered through [pullChanges] using a server cursor.
class LecturaSyncClient {
  LecturaSyncClient({
    required String baseUrl,
    required this.activationToken,
    required this.installationId,
    Duration timeout = const Duration(seconds: 12),
    HttpClient? httpClient,
  }) : _baseUri = _validateBaseUrl(baseUrl),
       _timeout = timeout,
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
        final detail = decoded is Map ? decoded['detail'] : null;
        final code = detail is Map ? detail['code'] : null;
        throw LecturaSyncException(
          code is String ? code : 'HTTP_${response.statusCode}',
        );
      }
      if (response.isRedirect || decoded is! Map) {
        throw const LecturaSyncException('INVALID_RESPONSE');
      }
      return decoded.map((key, value) => MapEntry(key.toString(), value));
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

  /// Opens a foreground listener. Each `noise` message is only a hint to pull
  /// the durable operation log; it is not itself a data update.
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
    socket.add(jsonEncode({
      'activation_token': activationToken,
      'installation_id': installationId,
    }));
    try {
      await for (final message in socket) {
        if (message is! String) continue;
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
  const LecturaSyncException(this.code);
  final String code;

  @override
  String toString() => 'LecturaSyncException($code)';
}
