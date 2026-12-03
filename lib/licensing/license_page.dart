import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../ui/theme.dart';
import 'device_identity.dart';
import 'license_config.dart';
import 'secure_license_store.dart';

typedef LicenseClientFactory = LicenseClient Function({
  required String baseUrl,
  required LicenseKeyValueStore store,
});

const String eShokLicenseServerUrlStorageKey = 'eshok.license.server_url.v1';

class EShokLicensePage extends StatefulWidget {
  const EShokLicensePage({
    super.key,
    this.store,
    this.clientFactory,
    this.onLicenseChanged,
  });

  final LicenseKeyValueStore? store;
  final LicenseClientFactory? clientFactory;
  final ValueChanged<LicenseCheckResult>? onLicenseChanged;

  @override
  State<EShokLicensePage> createState() => _LicensePageState();
}

class _LicensePageState extends State<EShokLicensePage> {
  late final TextEditingController _licenseKeyController;
  late final TextEditingController _serverUrlController;
  late final LicenseKeyValueStore _store;

  LicenseClient? _client;
  LicenseCheckResult? _result;
  String? _feedback;
  String _serverUrl = eShokLicenseServerUrl;
  bool _busy = false;
  bool _showLicenseKey = false;

  @override
  void initState() {
    super.initState();
    _licenseKeyController = TextEditingController();
    _serverUrlController = TextEditingController(text: eShokLicenseServerUrl);
    _store = widget.store ?? FlutterSecureLicenseStore();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initialize());
  }

  @override
  void dispose() {
    _client?.close();
    _licenseKeyController.dispose();
    _serverUrlController.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    final savedUrl = await _store.read(eShokLicenseServerUrlStorageKey);
    if (!mounted) return;
    if (savedUrl != null && savedUrl.trim().isNotEmpty) {
      _serverUrl = savedUrl.trim();
      _serverUrlController.text = _serverUrl;
    }
    await _run((client) => client.checkLocal(), silent: true);
  }

  LicenseClient _createClient(String baseUrl) {
    return widget.clientFactory?.call(
          baseUrl: baseUrl,
          store: _store,
        ) ??
        LicenseClient(
          baseUrl: baseUrl,
          productCode: eShokLicenseProductCode,
          trustedPublicKey: eShokLicenseTrustedPublicKey,
          store: _store,
          requiredPermissions: const {'use'},
          deviceIdentityProvider: _deviceIdentity,
          deviceDocumentSigner: AndroidDeviceIdentity.signDocument,
        );
  }

  Future<Map<String, Object?>> _deviceIdentity() async {
    final identity = await AndroidDeviceIdentity.getOrCreate();
    return {
      'device_public_key': identity.publicKey,
      'device_fingerprint': identity.fingerprint,
      'metadata': identity.metadata,
    };
  }

  Future<String?> _requestApprovalPin({required bool firstSetup}) async {
    final controller = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(firstSetup
            ? 'Configura el PIN del dispositivo principal'
            : 'Autorización del dispositivo principal'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(firstSetup
                ? 'Este PIN será necesario para aprobar nuevos equipos. Usa seis dígitos.'
                : 'Introduce el PIN de seis dígitos para continuar.'),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'PIN de aprobación',
                hintText: '6 dígitos',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (RegExp(r'^[0-9]{6}
  Future<void> _run(
    Future<LicenseCheckResult> Function(LicenseClient client) action, {
    bool clearKeyOnSuccess = false,
    bool silent = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      if (!silent) _feedback = null;
    });

    try {
      final result = await action(_clientForCurrentServer());
      if (!mounted) return;
      setState(() {
        _result = result;
        _feedback = _messageForResult(result);
        if (clearKeyOnSuccess && result.canUse) {
          _licenseKeyController.clear();
        }
      });
      widget.onLicenseChanged?.call(result);
    } catch (error) {
      if (!mounted) return;
      setState(() => _feedback = _messageForError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _activate() async {
    final licenseKey = _licenseKeyController.text.trim();
    if (licenseKey.isEmpty) {
      setState(() => _feedback = 'Introduce tu clave de licencia.');
      return;
    }

    await _run(
      (client) async {
        try {
          return await client.activateEnterpriseWithLicenseKey(
            licenseKey: licenseKey,
            deviceLabel: 'eShokFix Mobile',
            onProgress: (message) {
              if (mounted) setState(() => _feedback = message);
            },
          );
        } on LicenseClientException catch (error) {
          if (error.code != 'APPROVAL_PIN_REQUIRED') rethrow;
          final pin = await _requestApprovalPin(firstSetup: true);
          if (pin == null) rethrow;
          return client.activateEnterpriseWithLicenseKey(
            licenseKey: licenseKey,
            deviceLabel: 'eShokFix Mobile',
            approvalPin: pin,
            onProgress: (message) {
              if (mounted) setState(() => _feedback = message);
            },
          );
        }
      },
      clearKeyOnSuccess: true,
    );
  }

  Future<void> _validateOnline() {
    return _run((client) => client.validateOnline());
  }

  Future<void> _checkOffline() {
    return _run((client) => client.checkLocal());
  }

  String _normalizeServerUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError(
        'Escribe una URL completa del servidor, sin rutas ni parámetros.',
      );
    }

    final host = uri.host.toLowerCase();
    final isLocal = host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1';
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && isLocal)) {
      throw ArgumentError(
        'Las redes remotas requieren HTTPS. HTTP solo se permite en localhost/USB.',
      );
    }

    final normalized = uri.replace(path: '', query: null, fragment: null).toString();
    return normalized.endsWith('/')
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
  }

  Future<void> _verifyAndSaveServer() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });

    LicenseClient? probe;
    try {
      final candidate = _normalizeServerUrl(_serverUrlController.text);
      probe = _createClient(candidate);
      await probe.verifyServer();

      await _store.write(eShokLicenseServerUrlStorageKey, candidate);
      _client?.close();
      _client = probe;
      probe = null;
      _serverUrl = candidate;
      _serverUrlController.text = candidate;

      if (mounted) {
        setState(() {
          _result = null;
          _feedback =
              'Servidor verificado con la clave Ed25519 oficial y guardado de forma segura.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _feedback = _messageForError(error));
    } finally {
      probe?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  String _messageForResult(LicenseCheckResult result) {
    return switch (result.status) {
      LicenseStatus.active =>
        'La licencia y sus firmas fueron verificadas correctamente.',
      LicenseStatus.unactivated =>
        'Este dispositivo todavía no tiene una licencia activada.',
      LicenseStatus.pending =>
        'La licencia aún no entra en su periodo de vigencia.',
      LicenseStatus.expired => 'La licencia venció.',
      LicenseStatus.revoked => 'El servidor informó que la licencia fue revocada.',
      LicenseStatus.suspended => 'La licencia está suspendida.',
      LicenseStatus.offlineExpired =>
        'Terminó el periodo de gracia sin conexión. Valida en línea.',
      LicenseStatus.clockRollback =>
        'La fecha del dispositivo retrocedió. Corrige la fecha y hora.',
      LicenseStatus.invalid =>
        'La licencia local no es válida o sus datos fueron alterados.',
    };
  }

  String _messageForError(Object error) {
    if (error is LicenseClientException) {
      return switch (error.code) {
        'NETWORK_UNAVAILABLE' =>
          'No se pudo conectar con el servidor. Comprueba la red o usa la validación offline.',
        'NETWORK_TIMEOUT' =>
          'El servidor tardó demasiado en responder. Inténtalo nuevamente.',
        'UNTRUSTED_SIGNING_KEY' || 'UNTRUSTED_SERVER' =>
          'Este servidor no posee la clave de firma oficial de eShok.',
        'SERVER_CHALLENGE_MISMATCH' =>
          'La respuesta del servidor no coincide con el desafío de seguridad.',
        'INVALID_SERVER_SIGNATURE' =>
          'El servidor no pudo demostrar su identidad con la firma oficial.',
        'INVALID_LICENSE_KEY' =>
          'La clave no es válida para eShokFix o ya fue sustituida.',
        'INVALID_ACTIVATION_INPUT' =>
          'La clave debe tener 16 caracteres en formato XXXX-XXXX-XXXX-XXXX.',
        'ACTIVATION_LIMIT_REACHED' =>
          'La licencia alcanzó el máximo de dispositivos autorizados.',
        'LICENSE_NOT_FOUND' => 'No se encontró la licencia indicada.',
        'NOT_ACTIVATED' =>
          'Este dispositivo todavía no tiene una licencia activada.',
        'CLOCK_SKEW' =>
          'La fecha y hora del dispositivo no coinciden con el servidor.',
        _ => error.message,
      };
    }
    if (error is ArgumentError) {
      return error.message?.toString() ??
          'La configuración del servidor no es válida.';
    }
    return 'No se pudo completar la operación. Revisa la conexión e inténtalo de nuevo.';
  }

  String _statusLabel(LicenseStatus? status) {
    return switch (status) {
      LicenseStatus.active => 'ACTIVA',
      LicenseStatus.unactivated => 'SIN ACTIVAR',
      LicenseStatus.pending => 'PENDIENTE',
      LicenseStatus.expired => 'VENCIDA',
      LicenseStatus.revoked => 'REVOCADA',
      LicenseStatus.suspended => 'SUSPENDIDA',
      LicenseStatus.offlineExpired => 'GRACIA VENCIDA',
      LicenseStatus.clockRollback => 'REVISAR RELOJ',
      LicenseStatus.invalid => 'NO VÁLIDA',
      null => 'CONSULTANDO',
    };
  }

  Color _statusColor(LicenseStatus? status) {
    return switch (status) {
      LicenseStatus.active => const Color(0xFF23845F),
      LicenseStatus.revoked ||
      LicenseStatus.expired ||
      LicenseStatus.invalid => const Color(0xFFB44750),
      LicenseStatus.suspended ||
      LicenseStatus.offlineExpired ||
      LicenseStatus.clockRollback => const Color(0xFFC18439),
      _ => eShokPurple,
    };
  }

  String _formatDeadline(DateTime? value) {
    if (value == null) return 'No disponible';
    return DateFormat('dd/MM/yyyy HH:mm').format(value.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final status = _result?.status;
    final statusColor = _statusColor(status);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 26),
        children: [
          Text(
            'Licenciamiento',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: eShokInk,
                  fontWeight: FontWeight.w900,
                ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Activa y verifica la licencia de este dispositivo.',
            style: TextStyle(fontSize: 11, color: Color(0xFF82788E)),
          ),
          const SizedBox(height: 14),
          _panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        status == LicenseStatus.active
                            ? Icons.verified_user_outlined
                            : Icons.vpn_key_outlined,
                        color: statusColor,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Estado de la licencia',
                            style: TextStyle(
                              fontSize: 10,
                              color: Color(0xFF82788E),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _statusLabel(status),
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: statusColor,
                              letterSpacing: .6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_busy)
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                if (_result?.subject != null) ...[
                  const Divider(height: 22),
                  _infoRow('Titular', _result!.subject!),
                ],
                if (_result?.offlineValidUntil != null) ...[
                  const SizedBox(height: 7),
                  _infoRow(
                    'Válida sin conexión hasta',
                    _formatDeadline(_result!.offlineValidUntil),
                  ),
                ],
                if (_feedback != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _feedback!,
                    style: const TextStyle(
                      fontSize: 11,
                      height: 1.35,
                      color: Color(0xFF6F657B),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          _panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Activar este dispositivo',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: eShokInk,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Introduce la clave comercial que te entregó el administrador. '
                  'La clave se utiliza una vez para activar y nunca se guarda en el teléfono.',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    color: Color(0xFF82788E),
                  ),
                ),
                const SizedBox(height: 13),
                TextField(
                  key: const Key('license.license_key'),
                  controller: _licenseKeyController,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  obscureText: !_showLicenseKey,
                  decoration: InputDecoration(
                    labelText: 'Clave de licencia',
                    hintText: 'XXXX-XXXX-XXXX-XXXX',
                    prefixIcon: const Icon(Icons.key_outlined),
                    suffixIcon: IconButton(
                      tooltip: _showLicenseKey
                          ? 'Ocultar clave'
                          : 'Mostrar clave',
                      onPressed: () {
                        setState(() => _showLicenseKey = !_showLicenseKey);
                      },
                      icon: Icon(
                        _showLicenseKey
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _activate,
                    icon: const Icon(Icons.verified_outlined),
                    label: const Text('Activar licencia'),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _validateOnline,
                        icon: const Icon(Icons.cloud_sync_outlined, size: 17),
                        label: const Text('Validar online'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _checkOffline,
                        icon: const Icon(Icons.offline_bolt_outlined, size: 17),
                        label: const Text('Comprobar offline'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (kDebugMode) ...[
            const SizedBox(height: 12),
            _panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Conexión de pruebas',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: eShokInk,
                    ),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'Para probar otra Wi-Fi o datos móviles, pega aquí la URL HTTPS temporal del gateway de licencias. Antes de guardarla, la app verificará que el servidor posee la clave Ed25519 oficial.',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.4,
                      color: Color(0xFF82788E),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('license.server_url'),
                    controller: _serverUrlController,
                    enabled: !_busy,
                    autocorrect: false,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'URL HTTPS del gateway',
                      hintText: 'https://xxxx.trycloudflare.com',
                      prefixIcon: Icon(Icons.language),
                    ),
                  ),
                  const SizedBox(height: 9),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _verifyAndSaveServer,
                      icon: const Icon(Icons.verified_user_outlined, size: 17),
                      label: const Text('Verificar y guardar servidor'),
                    ),
                  ),
                  const Text(
                    'Solo aparece en compilaciones debug. El enlace Quick Tunnel es temporal y solo para pruebas.',
                    style: TextStyle(fontSize: 9, color: Color(0xFF9B91A5)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          _panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Confianza y conexión',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: eShokInk,
                  ),
                ),
                const SizedBox(height: 8),
                _infoRow('Producto', eShokLicenseProductCode),
                const SizedBox(height: 6),
                _infoRow('Clave de firma fijada', eShokLicenseSigningKeyId),
                const SizedBox(height: 6),
                _infoRow('Servidor activo', _serverUrl),
                const SizedBox(height: 8),
                const Text(
                  'La identidad del servidor se comprueba con un desafío firmado Ed25519. '
                  'La conexión remota exige HTTPS y la clave pública oficial permanece fijada en la app.',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.45,
                    color: Color(0xFF82788E),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _run((client) => client.checkLocal()),
                  icon: const Icon(Icons.refresh, size: 17),
                  label: const Text('Actualizar estado local'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: eShokBorder),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF46345F).withValues(alpha: .035),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 145,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              color: Color(0xFF82788E),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: const TextStyle(
              fontSize: 10,
              color: eShokInk,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}
).hasMatch(value)) {
                Navigator.of(dialogContext).pop(value);
              }
            },
            child: Text(firstSetup ? 'Guardar PIN' : 'Continuar'),
          ),
        ],
      ),
    );
    controller.dispose();
    return pin;
  }

  LicenseClient _clientForCurrentServer() {
    return _client ??= _createClient(_serverUrl);
  }

  Future<void> _run(
    Future<LicenseCheckResult> Function(LicenseClient client) action, {
    bool clearKeyOnSuccess = false,
    bool silent = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      if (!silent) _feedback = null;
    });

    try {
      final result = await action(_clientForCurrentServer());
      if (!mounted) return;
      setState(() {
        _result = result;
        _feedback = _messageForResult(result);
        if (clearKeyOnSuccess && result.canUse) {
          _licenseKeyController.clear();
        }
      });
      widget.onLicenseChanged?.call(result);
    } catch (error) {
      if (!mounted) return;
      setState(() => _feedback = _messageForError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _activate() async {
    final licenseKey = _licenseKeyController.text.trim();
    if (licenseKey.isEmpty) {
      setState(() => _feedback = 'Introduce tu clave de licencia.');
      return;
    }

    await _run(
      (client) => client.activateWithLicenseKey(
        licenseKey: licenseKey,
        deviceLabel: 'eShokFix Mobile',
      ),
      clearKeyOnSuccess: true,
    );
  }

  Future<void> _validateOnline() {
    return _run((client) => client.validateOnline());
  }

  Future<void> _checkOffline() {
    return _run((client) => client.checkLocal());
  }

  String _normalizeServerUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError(
        'Escribe una URL completa del servidor, sin rutas ni parámetros.',
      );
    }

    final host = uri.host.toLowerCase();
    final isLocal = host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1';
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && isLocal)) {
      throw ArgumentError(
        'Las redes remotas requieren HTTPS. HTTP solo se permite en localhost/USB.',
      );
    }

    final normalized = uri.replace(path: '', query: null, fragment: null).toString();
    return normalized.endsWith('/')
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
  }

  Future<void> _verifyAndSaveServer() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });

    LicenseClient? probe;
    try {
      final candidate = _normalizeServerUrl(_serverUrlController.text);
      probe = _createClient(candidate);
      await probe.verifyServer();

      await _store.write(eShokLicenseServerUrlStorageKey, candidate);
      _client?.close();
      _client = probe;
      probe = null;
      _serverUrl = candidate;
      _serverUrlController.text = candidate;

      if (mounted) {
        setState(() {
          _result = null;
          _feedback =
              'Servidor verificado con la clave Ed25519 oficial y guardado de forma segura.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _feedback = _messageForError(error));
    } finally {
      probe?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  String _messageForResult(LicenseCheckResult result) {
    return switch (result.status) {
      LicenseStatus.active =>
        'La licencia y sus firmas fueron verificadas correctamente.',
      LicenseStatus.unactivated =>
        'Este dispositivo todavía no tiene una licencia activada.',
      LicenseStatus.pending =>
        'La licencia aún no entra en su periodo de vigencia.',
      LicenseStatus.expired => 'La licencia venció.',
      LicenseStatus.revoked => 'El servidor informó que la licencia fue revocada.',
      LicenseStatus.suspended => 'La licencia está suspendida.',
      LicenseStatus.offlineExpired =>
        'Terminó el periodo de gracia sin conexión. Valida en línea.',
      LicenseStatus.clockRollback =>
        'La fecha del dispositivo retrocedió. Corrige la fecha y hora.',
      LicenseStatus.invalid =>
        'La licencia local no es válida o sus datos fueron alterados.',
    };
  }

  String _messageForError(Object error) {
    if (error is LicenseClientException) {
      return switch (error.code) {
        'NETWORK_UNAVAILABLE' =>
          'No se pudo conectar con el servidor. Comprueba la red o usa la validación offline.',
        'NETWORK_TIMEOUT' =>
          'El servidor tardó demasiado en responder. Inténtalo nuevamente.',
        'UNTRUSTED_SIGNING_KEY' || 'UNTRUSTED_SERVER' =>
          'Este servidor no posee la clave de firma oficial de eShok.',
        'SERVER_CHALLENGE_MISMATCH' =>
          'La respuesta del servidor no coincide con el desafío de seguridad.',
        'INVALID_SERVER_SIGNATURE' =>
          'El servidor no pudo demostrar su identidad con la firma oficial.',
        'INVALID_LICENSE_KEY' =>
          'La clave no es válida para eShokFix o ya fue sustituida.',
        'INVALID_ACTIVATION_INPUT' =>
          'La clave debe tener 16 caracteres en formato XXXX-XXXX-XXXX-XXXX.',
        'ACTIVATION_LIMIT_REACHED' =>
          'La licencia alcanzó el máximo de dispositivos autorizados.',
        'LICENSE_NOT_FOUND' => 'No se encontró la licencia indicada.',
        'NOT_ACTIVATED' =>
          'Este dispositivo todavía no tiene una licencia activada.',
        'CLOCK_SKEW' =>
          'La fecha y hora del dispositivo no coinciden con el servidor.',
        _ => error.message,
      };
    }
    if (error is ArgumentError) {
      return error.message?.toString() ??
          'La configuración del servidor no es válida.';
    }
    return 'No se pudo completar la operación. Revisa la conexión e inténtalo de nuevo.';
  }

  String _statusLabel(LicenseStatus? status) {
    return switch (status) {
      LicenseStatus.active => 'ACTIVA',
      LicenseStatus.unactivated => 'SIN ACTIVAR',
      LicenseStatus.pending => 'PENDIENTE',
      LicenseStatus.expired => 'VENCIDA',
      LicenseStatus.revoked => 'REVOCADA',
      LicenseStatus.suspended => 'SUSPENDIDA',
      LicenseStatus.offlineExpired => 'GRACIA VENCIDA',
      LicenseStatus.clockRollback => 'REVISAR RELOJ',
      LicenseStatus.invalid => 'NO VÁLIDA',
      null => 'CONSULTANDO',
    };
  }

  Color _statusColor(LicenseStatus? status) {
    return switch (status) {
      LicenseStatus.active => const Color(0xFF23845F),
      LicenseStatus.revoked ||
      LicenseStatus.expired ||
      LicenseStatus.invalid => const Color(0xFFB44750),
      LicenseStatus.suspended ||
      LicenseStatus.offlineExpired ||
      LicenseStatus.clockRollback => const Color(0xFFC18439),
      _ => eShokPurple,
    };
  }

  String _formatDeadline(DateTime? value) {
    if (value == null) return 'No disponible';
    return DateFormat('dd/MM/yyyy HH:mm').format(value.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final status = _result?.status;
    final statusColor = _statusColor(status);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 26),
        children: [
          Text(
            'Licenciamiento',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: eShokInk,
                  fontWeight: FontWeight.w900,
                ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Activa y verifica la licencia de este dispositivo.',
            style: TextStyle(fontSize: 11, color: Color(0xFF82788E)),
          ),
          const SizedBox(height: 14),
          _panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        status == LicenseStatus.active
                            ? Icons.verified_user_outlined
                            : Icons.vpn_key_outlined,
                        color: statusColor,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Estado de la licencia',
                            style: TextStyle(
                              fontSize: 10,
                              color: Color(0xFF82788E),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _statusLabel(status),
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: statusColor,
                              letterSpacing: .6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_busy)
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                if (_result?.subject != null) ...[
                  const Divider(height: 22),
                  _infoRow('Titular', _result!.subject!),
                ],
                if (_result?.offlineValidUntil != null) ...[
                  const SizedBox(height: 7),
                  _infoRow(
                    'Válida sin conexión hasta',
                    _formatDeadline(_result!.offlineValidUntil),
                  ),
                ],
                if (_feedback != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _feedback!,
                    style: const TextStyle(
                      fontSize: 11,
                      height: 1.35,
                      color: Color(0xFF6F657B),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          _panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Activar este dispositivo',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: eShokInk,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Introduce la clave comercial que te entregó el administrador. '
                  'La clave se utiliza una vez para activar y nunca se guarda en el teléfono.',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    color: Color(0xFF82788E),
                  ),
                ),
                const SizedBox(height: 13),
                TextField(
                  key: const Key('license.license_key'),
                  controller: _licenseKeyController,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  obscureText: !_showLicenseKey,
                  decoration: InputDecoration(
                    labelText: 'Clave de licencia',
                    hintText: 'XXXX-XXXX-XXXX-XXXX',
                    prefixIcon: const Icon(Icons.key_outlined),
                    suffixIcon: IconButton(
                      tooltip: _showLicenseKey
                          ? 'Ocultar clave'
                          : 'Mostrar clave',
                      onPressed: () {
                        setState(() => _showLicenseKey = !_showLicenseKey);
                      },
                      icon: Icon(
                        _showLicenseKey
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _activate,
                    icon: const Icon(Icons.verified_outlined),
                    label: const Text('Activar licencia'),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _validateOnline,
                        icon: const Icon(Icons.cloud_sync_outlined, size: 17),
                        label: const Text('Validar online'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _checkOffline,
                        icon: const Icon(Icons.offline_bolt_outlined, size: 17),
                        label: const Text('Comprobar offline'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (kDebugMode) ...[
            const SizedBox(height: 12),
            _panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Conexión de pruebas',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: eShokInk,
                    ),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'Para probar otra Wi-Fi o datos móviles, pega aquí la URL HTTPS temporal del gateway de licencias. Antes de guardarla, la app verificará que el servidor posee la clave Ed25519 oficial.',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.4,
                      color: Color(0xFF82788E),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('license.server_url'),
                    controller: _serverUrlController,
                    enabled: !_busy,
                    autocorrect: false,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'URL HTTPS del gateway',
                      hintText: 'https://xxxx.trycloudflare.com',
                      prefixIcon: Icon(Icons.language),
                    ),
                  ),
                  const SizedBox(height: 9),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _verifyAndSaveServer,
                      icon: const Icon(Icons.verified_user_outlined, size: 17),
                      label: const Text('Verificar y guardar servidor'),
                    ),
                  ),
                  const Text(
                    'Solo aparece en compilaciones debug. El enlace Quick Tunnel es temporal y solo para pruebas.',
                    style: TextStyle(fontSize: 9, color: Color(0xFF9B91A5)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          _panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Confianza y conexión',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: eShokInk,
                  ),
                ),
                const SizedBox(height: 8),
                _infoRow('Producto', eShokLicenseProductCode),
                const SizedBox(height: 6),
                _infoRow('Clave de firma fijada', eShokLicenseSigningKeyId),
                const SizedBox(height: 6),
                _infoRow('Servidor activo', _serverUrl),
                const SizedBox(height: 8),
                const Text(
                  'La identidad del servidor se comprueba con un desafío firmado Ed25519. '
                  'La conexión remota exige HTTPS y la clave pública oficial permanece fijada en la app.',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.45,
                    color: Color(0xFF82788E),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _run((client) => client.checkLocal()),
                  icon: const Icon(Icons.refresh, size: 17),
                  label: const Text('Actualizar estado local'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: eShokBorder),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF46345F).withValues(alpha: .035),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 145,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              color: Color(0xFF82788E),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: const TextStyle(
              fontSize: 10,
              color: eShokInk,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}
