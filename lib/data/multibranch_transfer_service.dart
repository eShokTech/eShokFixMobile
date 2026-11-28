import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'local_store.dart';

class ReceivedBranchSnapshot {
  const ReceivedBranchSnapshot({required this.directory, required this.databasePath, required this.evidenceCount, required this.fileCount, required this.totalBytes});
  final Directory directory;
  final String databasePath;
  final int evidenceCount;
  final int fileCount;
  final int totalBytes;
}

class _TransferFile {
  const _TransferFile(this.path, this.size, this.hash);
  final String path;
  final int size;
  final String hash;
  Map<String, Object> toJson() => {'path': path, 'size': size, 'sha256': hash};
}

class MultibranchTransferService {
  MultibranchTransferService({void Function(String message, double progress)? onProgress})
      : _progressListener = onProgress;

  MultibranchTransferService._();

  static final MultibranchTransferService shared = MultibranchTransferService._();
  static const MethodChannel _keepAliveChannel =
      MethodChannel('com.eshokfix.mobile/multibranch_keep_alive');
  static const int databaseVersion = 13;
  static const int maxBytes = 512 * 1024 * 1024;
  static const int maxFiles = 5000;
  static const int chunkSize = 16 * 1024;
  static const _configuration = <String, dynamic>{
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
    'iceCandidatePoolSize': 10,
  };

  void Function(String message, double progress)? _progressListener;
  final Random _random = Random.secure();
  RTCPeerConnection? _peer;
  RTCDataChannel? _channel;
  String? _nonce;
  Directory? _receivedDirectory;
  IOSink? _sink;
  String? _activePath;
  int _activeBytes = 0;
  int _expectedBytes = 0;
  int _receivedBytes = 0;
  final Map<String, _TransferFile> _manifest = {};
  final Set<String> _received = {};
  Future<void> _incomingQueue = Future<void>.value();
  Completer<ReceivedBranchSnapshot>? _receivedCompleter;
  Completer<void>? _ackCompleter;
  double _progress = 0;
  String? _role;
  String? _offerCode;
  String? _answerCode;
  String _offerDraft = '';
  String _answerDraft = '';
  String _statusMessage = 'Listo para conectar.';
  String? _sessionError;
  bool _sessionActive = false;
  bool _wasInterrupted = false;
  bool _snapshotVerified = false;
  bool _sessionRestored = false;
  Timer? _disconnectTimer;
  bool _closingPeer = false;
  Future<void> _persistQueue = Future<void>.value();

  String? get offerCode => _offerCode;
  String? get answerCode => _answerCode;
  String get offerDraft => _offerDraft;
  String get answerDraft => _answerDraft;
  String get statusMessage => _statusMessage;
  String? get sessionError => _sessionError;
  double get progress => _progress;
  bool get sessionActive => _sessionActive;
  bool get keepAliveRequired => _sessionActive || _snapshotVerified;
  bool get wasInterrupted => _wasInterrupted;
  bool get hasIncomingSession => _role == 'receiver' && _receivedCompleter != null;
  ReceivedBranchSnapshot? get receivedSnapshot => _completedSnapshot;
  ReceivedBranchSnapshot? _completedSnapshot;

  void setProgressListener(void Function(String message, double progress)? listener) {
    _progressListener = listener;
    if (listener != null) listener(_statusMessage, _progress);
  }

  void saveOfferDraft(String value) {
    _offerDraft = value;
    _schedulePersist();
  }

  void saveAnswerDraft(String value) {
    _answerDraft = value;
    _schedulePersist();
  }

  Future<File> _sessionStateFile() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory(p.join(support.path, 'multibranch'));
    await directory.create(recursive: true);
    return File(p.join(directory.path, 'session.json'));
  }

  void _schedulePersist() {
    final payload = jsonEncode({
      'version': 1,
      'role': _role,
      'offerCode': _offerCode,
      'answerCode': _answerCode,
      'offerDraft': _offerDraft,
      'answerDraft': _answerDraft,
      'status': _statusMessage,
      'progress': _progress,
      'error': _sessionError,
      'active': _sessionActive,
      'wasInterrupted': _wasInterrupted,
      'snapshotVerified': _snapshotVerified,
      'snapshotPath': _receivedDirectory?.path,
      'evidenceCount': _completedSnapshot?.evidenceCount ?? 0,
      'fileCount': _completedSnapshot?.fileCount ?? 0,
      'totalBytes': _completedSnapshot?.totalBytes ?? 0,
    });
    _persistQueue = _persistQueue.then((_) async {
      final file = await _sessionStateFile();
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(payload, flush: true);
      if (await file.exists()) await file.delete();
      await temporary.rename(file.path);
    }).catchError((Object _) {});
  }

  Future<void> restoreSession() async {
    if (_sessionRestored) return;
    _sessionRestored = true;
    final file = await _sessionStateFile();
    if (!await file.exists()) return;
    try {
      final payload = jsonDecode(await file.readAsString());
      if (payload is! Map<String, dynamic> || payload['version'] != 1) return;
      _role = payload['role'] as String?;
      _offerCode = payload['offerCode'] as String?;
      _answerCode = payload['answerCode'] as String?;
      _offerDraft = payload['offerDraft'] as String? ?? '';
      _answerDraft = payload['answerDraft'] as String? ?? '';
      _statusMessage = payload['status'] as String? ?? _statusMessage;
      _progress = (payload['progress'] as num?)?.toDouble() ?? 0;
      _sessionError = payload['error'] as String?;
      _sessionActive = payload['active'] == true;
      _wasInterrupted = payload['wasInterrupted'] == true;
      _snapshotVerified = payload['snapshotVerified'] == true;

      final snapshotPath = payload['snapshotPath'] as String?;
      if (_snapshotVerified && snapshotPath != null) {
        final directory = Directory(snapshotPath);
        final database = File(p.join(snapshotPath, 'database.db'));
        if (await directory.exists() && await database.exists()) {
          _receivedDirectory = directory;
          _completedSnapshot = ReceivedBranchSnapshot(
            directory: directory,
            databasePath: database.path,
            evidenceCount: (payload['evidenceCount'] as num?)?.toInt() ?? 0,
            fileCount: (payload['fileCount'] as num?)?.toInt() ?? 1,
            totalBytes: (payload['totalBytes'] as num?)?.toInt() ?? await database.length(),
          );
          _receivedCompleter = Completer<ReceivedBranchSnapshot>()
            ..complete(_completedSnapshot!);
          _sessionActive = false;
          return;
        }
      }

      // A saved SDP code is not enough to resurrect a destroyed native
      // RTCPeerConnection. Only mark it interrupted when the process really
      // restarted and the in-memory peer is gone.
      if (_sessionActive && _peer == null) {
        _sessionActive = false;
        _wasInterrupted = true;
        _sessionError = 'Android cerró el proceso de eShokFix. La conexión P2P anterior ya no existe; no se perdió por cambiar a WhatsApp. Puedes volver a aceptar la invitación guardada si el principal sigue activo, o generar una nueva desde el principal.';
        _statusMessage = 'La sesión anterior fue interrumpida por el sistema.';
        if (_role == 'receiver') {
          _answerCode = null;
        } else if (_role == 'sender') {
          _offerCode = null;
          _answerDraft = '';
        }
        final partialPath = snapshotPath;
        if (partialPath != null) {
          final partial = Directory(partialPath);
          if (await partial.exists()) {
            try { await partial.delete(recursive: true); } catch (_) {}
          }
        }
        _schedulePersist();
        await _stopKeepAlive();
      }
    } catch (_) {
      _sessionError = 'No se pudo recuperar el estado guardado de la interconexión.';
      _statusMessage = 'No se pudo recuperar la sesión.';
    }
  }

  Future<void> _startKeepAlive() async {
    if (!Platform.isAndroid) return;
    await _keepAliveChannel.invokeMethod<bool>('start');
  }

  Future<void> _stopKeepAlive() async {
    if (!Platform.isAndroid) return;
    try {
      await _keepAliveChannel.invokeMethod<bool>('stop');
    } catch (_) {}
  }

  void _markFailed(String reason) {
    if (!_sessionActive || _closingPeer) return;
    _sessionActive = false;
    _wasInterrupted = false;
    _sessionError = reason;
    _statusMessage = 'Interconexión fallida: $reason';
    if (_role == 'receiver') _answerCode = null;
    final sink = _sink;
    _sink = null;
    _activePath = null;
    if (sink != null) unawaited(sink.close().catchError((Object _) {}));
    final incoming = _receivedDirectory;
    if (incoming != null && !_snapshotVerified) {
      _receivedDirectory = null;
      unawaited(incoming.delete(recursive: true).catchError((Object _) => incoming));
    }
    final done = _receivedCompleter;
    if (done != null && !done.isCompleted) {
      done.completeError(StateError(reason));
    }
    final ack = _ackCompleter;
    if (ack != null && !ack.isCompleted) ack.complete();
    _disconnectTimer?.cancel();
    _schedulePersist();
    unawaited(_stopKeepAlive());
  }

  void _watchPeer(RTCPeerConnection peer) {
    peer.onConnectionState = (state) {
      if (_closingPeer || !_sessionActive) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _disconnectTimer?.cancel();
        _report('Conexión directa establecida. La sesión está protegida.', _progress);
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        _report('La red se interrumpió temporalmente. Esperando recuperación…', _progress);
        _disconnectTimer?.cancel();
        _disconnectTimer = Timer(const Duration(seconds: 45), () {
          if (peer.connectionState == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
            _markFailed('La conexión de red no se recuperó después de 45 segundos.');
          }
        });
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _markFailed('WebRTC informó un fallo de conexión. Revisa Internet y las restricciones NAT/CGNAT.');
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _markFailed('El canal directo fue cerrado por el otro teléfono.');
      }
    };
  }

  void _report(String message, [double? progress]) {
    if (progress != null) _progress = progress.clamp(0, 1).toDouble();
    final changed = message != _statusMessage;
    _statusMessage = message;
    _progressListener?.call(message, _progress);
    if (changed) _schedulePersist();
  }

  String _makeNonce() => base64UrlEncode(List<int>.generate(24, (_) => _random.nextInt(256))).replaceAll('=', '');
  String _encode(Map<String, Object?> value) => base64UrlEncode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

  Map<String, dynamic> _decode(String code, String expectedType) {
    if (code.trim().isEmpty || code.length > 24000) throw const FormatException('El código está vacío o es demasiado largo.');
    try {
      final value = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(code.trim()))));
      if (value is! Map<String, dynamic> || value['app'] != 'eshokfix-multibranch' ||
          value['version'] != 1 || value['type'] != expectedType ||
          value['nonce'] is! String || value['sdp'] is! String ||
          value['expiresAt'] is! int ||
          (value['expiresAt'] as int) <= DateTime.now().millisecondsSinceEpoch) {
        throw const FormatException('Código vencido o incompatible.');
      }
      return value;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('No se pudo interpretar el código.');
    }
  }

  Future<void> _waitForIce(RTCPeerConnection peer) async {
    if (peer.iceGatheringState == RTCIceGatheringState.RTCIceGatheringStateComplete) return;
    final done = Completer<void>();
    peer.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete && !done.isCompleted) done.complete();
    };
    if (peer.iceGatheringState == RTCIceGatheringState.RTCIceGatheringStateComplete && !done.isCompleted) done.complete();
    await done.future.timeout(const Duration(seconds: 50),
      onTimeout: () => throw TimeoutException('No se completó la búsqueda de rutas. Revisa Internet en ambos teléfonos.'));
  }

  Future<void> _waitForChannel(RTCDataChannel channel) async {
    if (channel.state == RTCDataChannelState.RTCDataChannelOpen) return;
    final done = Completer<void>();
    channel.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen && !done.isCompleted) {
        done.complete();
      } else if (state == RTCDataChannelState.RTCDataChannelClosed && !done.isCompleted) {
        done.completeError(StateError('El canal P2P se cerró.'));
      }
    };
    if (channel.state == RTCDataChannelState.RTCDataChannelOpen && !done.isCompleted) done.complete();
    await done.future.timeout(const Duration(minutes: 5),
      onTimeout: () => throw TimeoutException('No se pudo abrir el canal directo después de cinco minutos. Puede ser una restricción NAT/CGNAT.'));
  }

  Future<String> createOffer() async {
    try {
  
      await disposeConnection();
      await _startKeepAlive();
      _sessionRestored = true;
      _role = 'sender';
      _sessionActive = true;
      _wasInterrupted = false;
      _sessionError = null;
      _offerDraft = '';
      _answerDraft = '';
      _nonce = _makeNonce();
      _report('Preparando conexión directa…', 0);
      final peer = await createPeerConnection(_configuration);
      _peer = peer;
      _watchPeer(peer);
      final channel = await peer.createDataChannel('eshokfix-multibranch-v1', RTCDataChannelInit());
      _channel = channel;
      _attachSender(channel);
      final offer = await peer.createOffer();
      await peer.setLocalDescription(offer);
      _report('Buscando rutas P2P…', 0.05);
      await _waitForIce(peer);
      final local = await peer.getLocalDescription();
      if (local?.sdp == null || local!.sdp!.isEmpty) throw StateError('No se pudo generar la oferta.');
      final code = _encode({
        'app': 'eshokfix-multibranch', 'version': 1, 'type': 'offer',
        'nonce': _nonce!,
        'expiresAt': DateTime.now().add(const Duration(hours: 24)).millisecondsSinceEpoch,
        'sdp': local.sdp,
      });
      _offerCode = code;
      _answerCode = null;
      _report('Invitación lista. Puedes cambiar a WhatsApp o bloquear la pantalla; la sesión seguirá activa.', 0.1);
      _schedulePersist();
      await _persistQueue;
      return code;
    } catch (error) {
      _markFailed(error.toString());
      rethrow;
    }
  }
  Future<String> acceptOffer(String offerCode) async {
    try {
  
      await disposeConnection();
      final offer = _decode(offerCode, 'offer');
      await _startKeepAlive();
      _sessionRestored = true;
      _role = 'receiver';
      _sessionActive = true;
      _wasInterrupted = false;
      _sessionError = null;
      _offerDraft = offerCode;
      _answerDraft = '';
      _offerCode = null;
      _nonce = offer['nonce'] as String;
      _receivedCompleter = Completer<ReceivedBranchSnapshot>();
      unawaited(_receivedCompleter!.future.then<void>((_) {}, onError: (Object _, StackTrace stackTrace) {}));
      final peer = await createPeerConnection(_configuration);
      _peer = peer;
      _watchPeer(peer);
      peer.onDataChannel = (channel) {
        _channel = channel;
        _attachReceiver(channel);
      };
      await peer.setRemoteDescription(RTCSessionDescription(offer['sdp'] as String, 'offer'));
      final answer = await peer.createAnswer();
      await peer.setLocalDescription(answer);
      _report('Preparando respuesta…', 0.05);
      await _waitForIce(peer);
      final local = await peer.getLocalDescription();
      if (local?.sdp == null || local!.sdp!.isEmpty) throw StateError('No se pudo generar la respuesta.');
      final code = _encode({
        'app': 'eshokfix-multibranch', 'version': 1, 'type': 'answer',
        'nonce': _nonce!,
        'expiresAt': DateTime.now().add(const Duration(hours: 24)).millisecondsSinceEpoch,
        'sdp': local.sdp,
      });
      _answerCode = code;
      _report('Respuesta lista. Puedes cambiar a WhatsApp; la recepción seguirá esperando.', 0.1);
      _schedulePersist();
      await _persistQueue;
      return code;
    } catch (error) {
      _markFailed(error.toString());
      rethrow;
    }
  }
  Future<ReceivedBranchSnapshot> waitForIncomingTransfer() {
    final done = _receivedCompleter;
    if (done == null) throw StateError('Primero acepta el código del teléfono principal.');
    return done.future;
  }

  void _attachSender(RTCDataChannel channel) {
    _ackCompleter = Completer<void>();
    channel.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelClosed && _sessionActive) {
        _markFailed('El canal P2P se cerró antes de confirmar la copia.');
      }
    };
    channel.onMessage = (message) {
      if (message.isBinary) return;
      try {
        final value = jsonDecode(message.text);
        if (value is Map && value['type'] == 'verified' && !(_ackCompleter?.isCompleted ?? true)) {
          _ackCompleter!.complete();
        } else if (value is Map && value['type'] == 'error' && !(_ackCompleter?.isCompleted ?? true)) {
          final reason = value['message']?.toString() ?? 'El receptor rechazó la copia.';
          _markFailed(reason);
        }
      } catch (_) {
        // A valid acknowledgement is required before reporting success.
      }
    };
  }

  void _attachReceiver(RTCDataChannel channel) {
    _incomingQueue = Future<void>.value();
    channel.onMessage = (message) {
      _incomingQueue = _incomingQueue.then((_) => _consume(message)).catchError((Object error) {
        final done = _receivedCompleter;
        if (done != null && !done.isCompleted) done.completeError(error);
        _report('Error de recepción: $error');
        _markFailed(error.toString());
        _sendControl({'type': 'error', 'message': error.toString()});
      });
    };
    channel.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        _report('Canal directo conectado. Esperando datos…', 0.12);
      } else if (state == RTCDataChannelState.RTCDataChannelClosed && _sessionActive) {
        _markFailed('El canal P2P se cerró antes de completar la transferencia.');
      }
    };
  }

  Future<void> _sendControl(Map<String, Object?> value) async {
    final channel = _channel;
    if (channel != null && channel.state == RTCDataChannelState.RTCDataChannelOpen) {
      await channel.send(RTCDataChannelMessage(jsonEncode(value)));
    }
  }

  Future<void> _consume(RTCDataChannelMessage message) async {
    if (message.isBinary) {
      final sink = _sink;
      final activePath = _activePath;
      final expected = activePath == null ? null : _manifest[activePath];
      if (sink == null || expected == null) throw StateError('Llegaron datos sin archivo activo.');
      _activeBytes += message.binary.length;
      _receivedBytes += message.binary.length;
      if (_activeBytes > expected.size) throw StateError('El archivo excede el tamaño anunciado.');
      sink.add(message.binary);
      _report('Recibiendo archivo ${_received.length + 1}/${_manifest.length}…',
          0.15 + 0.8 * (_receivedBytes / _expectedBytes));
      return;
    }
    final payload = jsonDecode(message.text);
    if (payload is! Map<String, dynamic>) throw const FormatException('Mensaje inválido.');
    switch (payload['type']) {
      case 'manifest':
        await _begin(payload);
        return;
      case 'file_start':
        await _startFile(payload);
        return;
      case 'file_end':
        await _finishFile(payload);
        return;
      case 'transfer_done':
        await _finishTransfer();
        return;
      default:
        throw const FormatException('Tipo de mensaje desconocido.');
    }
  }

  Future<void> _begin(Map<String, dynamic> payload) async {
    if (_receivedDirectory != null) throw StateError('Ya existe una transferencia.');
    if (payload['protocol'] != 1 || payload['files'] is! List) throw const FormatException('Protocolo de transferencia incompatible.');
    final files = (payload['files'] as List).map((item) {
      if (item is! Map<String, dynamic>) throw const FormatException('Archivo no válido.');
      final path = item['path'];
      final size = item['size'];
      final hash = item['sha256'];
      if (path is! String || size is! num || hash is! String || size < 0 ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
          (path != 'database.db' && !RegExp(r'^evidence/[1-9][0-9]*\.bin$').hasMatch(path))) {
        throw const FormatException('El manifiesto contiene datos no válidos.');
      }
      return _TransferFile(path, size.toInt(), hash);
    }).toList();
    if (files.isEmpty || files.length > maxFiles || files.where((file) => file.path == 'database.db').length != 1) {
      throw const FormatException('La copia no contiene una base válida.');
    }
    _expectedBytes = files.fold<int>(0, (sum, file) => sum + file.size);
    if (_expectedBytes <= 0 || _expectedBytes > maxBytes) throw const FormatException('La copia supera el límite de 512 MB.');
    _manifest
      ..clear()
      ..addEntries(files.map((file) => MapEntry(file.path, file)));
    if (_manifest.length != files.length) throw const FormatException('Hay archivos duplicados.');
    _received.clear();
    _receivedBytes = 0;
    final support = await getApplicationSupportDirectory();
    final incomingRoot = Directory(p.join(support.path, 'multibranch', 'incoming-$_nonce'));
    if (await incomingRoot.exists()) await incomingRoot.delete(recursive: true);
    await incomingRoot.create(recursive: true);
    _receivedDirectory = incomingRoot;
    for (final file in files) {
      await Directory(p.dirname(_pathFor(file.path))).create(recursive: true);
    }
    _report('Recibiendo información del taller…', 0.15);
  }

  String _pathFor(String relative) {
    final root = _receivedDirectory;
    if (root == null) throw StateError('La recepción no se ha iniciado.');
    if (relative == 'database.db') return p.join(root.path, relative);
    final match = RegExp(r'^evidence/([1-9][0-9]*)\.bin$').firstMatch(relative);
    if (match == null) throw const FormatException('Ruta no permitida.');
    return p.join(root.path, 'evidence', '${match.group(1)}.bin');
  }

  Future<void> _startFile(Map<String, dynamic> payload) async {
    final path = payload['path'];
    if (_sink != null || path is! String || !_manifest.containsKey(path) || _received.contains(path)) {
      throw const FormatException('Archivo no esperado o duplicado.');
    }
    final file = File(_pathFor(path));
    await file.parent.create(recursive: true);
    _sink = file.openWrite(mode: FileMode.write);
    _activePath = path;
    _activeBytes = 0;
  }

  Future<void> _finishFile(Map<String, dynamic> payload) async {
    final path = _activePath;
    final sink = _sink;
    if (path == null || sink == null || payload['path'] != path) throw StateError('El cierre no coincide con el archivo activo.');
    await sink.flush();
    await sink.close();
    _sink = null;
    _activePath = null;
    final expected = _manifest[path]!;
    final file = File(_pathFor(path));
    final size = await file.length();
    final digest = await sha256.bind(file.openRead()).first;
    if (size != expected.size || digest.toString() != expected.hash) throw StateError('Falló la integridad de $path.');
    _received.add(path);
    _report('Archivo verificado ${_received.length}/${_manifest.length}', 0.15 + 0.8 * (_receivedBytes / _expectedBytes));
  }

  Future<void> _finishTransfer() async {
    if (_sink != null || _received.length != _manifest.length) throw StateError('La copia llegó incompleta.');
    final root = _receivedDirectory;
    if (root == null) throw StateError('No existe copia recibida.');
    final database = await openDatabase(p.join(root.path, 'database.db'), readOnly: true, singleInstance: false);
    try {
      final integrity = await database.rawQuery('PRAGMA quick_check');
      if (integrity.isEmpty || integrity.first.values.first.toString().toLowerCase() != 'ok') throw StateError('La base recibida no pasó la verificación SQLite.');
      final versions = await database.rawQuery('PRAGMA user_version');
      if ((versions.first.values.first as num).toInt() != databaseVersion) throw StateError('La versión de la base no es compatible con esta app.');
      final names = await database.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name IN ('clients','service_orders','inventory_items','sales','settings','evidences')");
      if (names.length != 6) throw StateError('Faltan tablas principales en la copia.');
      final clients = Sqflite.firstIntValue(await database.rawQuery('SELECT COUNT(*) FROM clients')) ?? 0;
      final orders = Sqflite.firstIntValue(await database.rawQuery('SELECT COUNT(*) FROM service_orders')) ?? 0;
      final evidenceCount = _received.where((item) => item.startsWith('evidence/')).length;
      await _sendControl({'type': 'verified', 'clients': clients, 'orders': orders, 'evidenceFiles': evidenceCount});
      final done = _receivedCompleter;
      if (done != null && !done.isCompleted) {
        done.complete(ReceivedBranchSnapshot(
          directory: root,
          databasePath: p.join(root.path, 'database.db'),
          evidenceCount: evidenceCount,
          fileCount: _received.length,
          totalBytes: _receivedBytes,
        ));
      }
      _completedSnapshot = ReceivedBranchSnapshot(
        directory: root,
        databasePath: p.join(root.path, 'database.db'),
        evidenceCount: evidenceCount,
        fileCount: _received.length,
        totalBytes: _receivedBytes,
      );
      _snapshotVerified = true;
      _sessionActive = false;
      _report('Copia completa y verificada. Puedes salir de la app; la copia está guardada hasta que la importes.', 1);
      _schedulePersist();
      await _persistQueue;
      unawaited(_stopKeepAlive());
    } finally {
      await database.close();
    }
  }

  Future<Directory> _makeSnapshot(LocalStore store) async {
    _report('Preparando copia segura de la base local…', 0.12);
    await store.db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final root = await getDatabasesPath();
    final source = File(p.join(root, 'eshokfix_mobile_v1.db'));
    if (!await source.exists()) throw StateError('No se encontró la base local.');
    final snapshot = await (await getTemporaryDirectory()).createTemp('eshokfix-multibranch-source-');
    final target = File(p.join(snapshot.path, 'database.db'));
    await source.copy(target.path);
    final database = await openDatabase(target.path, singleInstance: false);
    try {
      await database.delete('auth_sessions');
      await database.update('users', {'failed_attempts': 0, 'locked_until': null});
      final evidenceRows = await store.db.query('evidences', columns: ['id', 'file_path']);
      await database.update('evidences', {'file_path': ''});
      var copied = 0;
      for (final row in evidenceRows) {
        final id = (row['id'] as num).toInt();
        final path = row['file_path']?.toString() ?? '';
        if (path.isEmpty) continue;
        final file = File(path);
        if (!await file.exists()) continue;
        final copy = File(p.join(snapshot.path, 'evidence', '$id.bin'));
        await copy.parent.create(recursive: true);
        await file.copy(copy.path);
        copied++;
      }
      _report('Incluyendo $copied evidencia(s)…', 0.2);
    } finally {
      await database.close();
    }
    return snapshot;
  }

  Future<List<_TransferFile>> _files(Directory snapshot) async {
    final files = <File>[File(p.join(snapshot.path, 'database.db'))];
    final evidence = Directory(p.join(snapshot.path, 'evidence'));
    if (await evidence.exists()) files.addAll(evidence.listSync().whereType<File>());
    final result = <_TransferFile>[];
    for (final file in files) {
      final relative = p.relative(file.path, from: snapshot.path).replaceAll('\\', '/');
      if (relative != 'database.db' && !RegExp(r'^evidence/[1-9][0-9]*\.bin$').hasMatch(relative)) continue;
      result.add(_TransferFile(relative, await file.length(), (await sha256.bind(file.openRead()).first).toString()));
    }
    return result;
  }

  Future<void> _sendText(Map<String, Object?> value) async {
    final channel = _channel;
    if (channel == null) throw StateError('Canal P2P no disponible.');
    await channel.send(RTCDataChannelMessage(jsonEncode(value)));
  }

  Future<void> _waitBuffer() async {
    final channel = _channel;
    if (channel == null) throw StateError('Canal P2P no disponible.');
    final end = DateTime.now().add(const Duration(seconds: 45));
    while (await channel.getBufferedAmount() > 512 * 1024) {
      if (DateTime.now().isAfter(end)) throw TimeoutException('El envío está detenido por la red.');
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  Future<void> sendSnapshot(String answerCode, LocalStore store) async {
    final answer = _decode(answerCode, 'answer');
    if (_nonce == null || answer['nonce'] != _nonce) throw const FormatException('La respuesta no pertenece a esta conexión.');
    final peer = _peer;
    final channel = _channel;
    if (peer == null || channel == null) throw StateError('Primero genera el código de conexión.');
    Directory? snapshot;
    try {
      await peer.setRemoteDescription(RTCSessionDescription(answer['sdp'] as String, 'answer'));
      _report('Conectando los teléfonos…', 0.12);
      await _waitForChannel(channel);
      snapshot = await _makeSnapshot(store);
      final files = await _files(snapshot);
      final total = files.fold<int>(0, (sum, file) => sum + file.size);
      if (total > maxBytes || files.length > maxFiles) throw StateError('La copia excede el límite de 512 MB o 5,000 archivos.');
      await _sendText({'type': 'manifest', 'protocol': 1, 'files': files.map((file) => file.toJson()).toList()});
      for (var index = 0; index < files.length; index++) {
        final transferFile = files[index];
        final file = File(p.join(snapshot.path, transferFile.path));
        await _sendText({'type': 'file_start', 'path': transferFile.path});
        final handle = await file.open();
        var sent = 0;
        try {
          while (true) {
            final chunk = await handle.read(chunkSize);
            if (chunk.isEmpty) break;
            await _waitBuffer();
            await channel.send(RTCDataChannelMessage.fromBinary(chunk));
            sent += chunk.length;
            _report('Enviando archivo ${index + 1}/${files.length}…', 0.2 + 0.75 * (sent / total));
          }
        } finally {
          await handle.close();
        }
        if (sent != transferFile.size) throw StateError('El archivo cambió durante el envío.');
        await _sendText({'type': 'file_end', 'path': transferFile.path});
      }
      _report('Esperando verificación del segundo teléfono…', 0.97);
      await _sendText({'type': 'transfer_done'});
      final ack = _ackCompleter;
      if (ack == null) throw StateError('No se preparó la confirmación.');
      await ack.future;
      if (_sessionError != null) throw StateError(_sessionError!);
      _sessionActive = false;
      _sessionError = null;
      _offerCode = null;
      _answerDraft = '';
      _report('El otro teléfono verificó la copia. Transferencia terminada.', 1);
      _schedulePersist();
      await _persistQueue;
      await _stopKeepAlive();
    } catch (error) {
      _markFailed(error.toString());
      rethrow;
    } finally {
      if (snapshot != null) {
        try { await snapshot.delete(recursive: true); } catch (_) {}
      }
    }
  }

  Future<void> importReceivedSnapshot(LocalStore store) async {
    final snapshot = _receivedDirectory;
    if (snapshot == null || _receivedCompleter?.isCompleted != true) throw StateError('Todavía no hay una copia completa para importar.');
    store.requirePermission('settings.manage');
    final documents = await getApplicationDocumentsDirectory();
    final target = Directory(p.join(documents.path, 'evidence'));
    final staged = Directory(p.join(documents.path, 'evidence.multibranch-new'));
    final rollback = Directory(p.join(documents.path, 'evidence.multibranch-old'));
    if (await staged.exists()) await staged.delete(recursive: true);
    if (await rollback.exists()) await rollback.delete(recursive: true);
    await staged.create(recursive: true);
    final evidence = Directory(p.join(snapshot.path, 'evidence'));
    if (await evidence.exists()) {
      await for (final entity in evidence.list()) {
        if (entity is! File) continue;
        final match = RegExp(r'^([1-9][0-9]*)\.bin$').firstMatch(p.basename(entity.path));
        if (match == null) continue;
        final id = int.parse(match.group(1)!);
        await entity.copy(p.join(staged.path, 'evidence_$id.jpg'));
      }
    }
    var movedOld = false;
    try {
      final snapshotDb = await openDatabase(p.join(snapshot.path, 'database.db'), singleInstance: false);
      try {
        await snapshotDb.update('evidences', {'file_path': ''});
        await for (final entity in staged.list()) {
          if (entity is! File) continue;
          final match = RegExp(r'^evidence_([1-9][0-9]*)\.jpg$').firstMatch(p.basename(entity.path));
          if (match == null) continue;
          final id = int.parse(match.group(1)!);
          await snapshotDb.update('evidences', {'file_path': p.join(target.path, p.basename(entity.path))}, where: 'id=?', whereArgs: [id]);
        }
      } finally {
        await snapshotDb.close();
      }
      if (await target.exists()) {
        await target.rename(rollback.path);
        movedOld = true;
      }
      await staged.rename(target.path);
      await store.importMultibranchDatabase(p.join(snapshot.path, 'database.db'));
      if (await rollback.exists()) await rollback.delete(recursive: true);
      _report('Datos importados correctamente.', 1);
    } catch (_) {
      if (await target.exists()) await target.delete(recursive: true);
      if (movedOld && await rollback.exists()) await rollback.rename(target.path);
      rethrow;
    } finally {
      if (await staged.exists()) await staged.delete(recursive: true);
    }
  }

  Future<void> disposeConnection() async {
    _closingPeer = true;
    _disconnectTimer?.cancel();
    final sink = _sink;
    _sink = null;
    if (sink != null) {
      try { await sink.close(); } catch (_) {}
    }
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      try { await channel.close(); } catch (_) {}
    }
    final peer = _peer;
    _peer = null;
    if (peer != null) {
      try {
        await peer.close();
        await peer.dispose();
      } catch (_) {}
    }
    final received = _receivedDirectory;
    _receivedDirectory = null;
    if (received != null) {
      try {
        await received.delete(recursive: true);
      } catch (_) {}
    }
    _manifest.clear();
    _received.clear();
    _receivedCompleter = null;
    _ackCompleter = null;
    _completedSnapshot = null;
    _expectedBytes = 0;
    _receivedBytes = 0;
    _role = null;
    _nonce = null;
    _offerCode = null;
    _answerCode = null;
    _offerDraft = '';
    _answerDraft = '';
    _sessionActive = false;
    _wasInterrupted = false;
    _snapshotVerified = false;
    _sessionError = null;
    _statusMessage = 'Listo para conectar.';
    _progress = 0;
    _closingPeer = false;
    _sessionRestored = true;
    await _stopKeepAlive();
    await _persistQueue;
    try {
      final file = await _sessionStateFile();
      if (await file.exists()) await file.delete();
    } catch (_) {}
    _progressListener?.call(_statusMessage, _progress);
  }

  Future<void> dispose() async => disposeConnection();
}
