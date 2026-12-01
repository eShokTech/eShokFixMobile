import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../ui/theme.dart';
import 'license_config.dart';
import 'secure_license_store.dart';

typedef LicenseClientFactory = LicenseClient Function({
  required String baseUrl,
  required LicenseKeyValueStore store,
});

class EShokLicensePage extends StatefulWidget {
  const EShokLicensePage({
    super.key,
    this.store,
    this.clientFactory,
  });

  /// Injection points keep the screen testable without platform storage or
  /// network access. Production uses Android Keystore through the plugin.
  final LicenseKeyValueStore? store;
  final LicenseClientFactory? clientFactory;

  @override
  State<EShokLicensePage> createState() => _LicensePageState();
}

class _LicensePageState extends State<EShokLicensePage> {
  late final TextEditingController _serverController;
  late final TextEditingController _licenseIdController;
  late final TextEditingController _activationCodeController;
  late final LicenseKeyValueStore _store;

  LicenseClient? _client;
  String? _clientBaseUrl;
  LicenseCheckResult? _result;
  String? _feedback;
  bool _busy = false;
  bool _showActivationCode = false;

  @override
  void initState() {
    super.initState();
    _serverController = TextEditingController(
      text: eShokLicenseServerUrl,
    );
    _licenseIdController = TextEditingController();
    _activationCodeController = TextEditingController();
    _store = widget.store ?? FlutterSecureLicenseStore();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkLocal(silent: true);
    });
  }

  @override
  void dispose() {
    _client?.close();
    _serverController.dispose();
    _licenseIdController.dispose();
    _activationCodeController.dispose();
    super.dispose();
  }

  LicenseClient _clientForCurrentServer() {
    final baseUrl = _serverController.text.trim();
    if (baseUrl.isEmpty) {
      throw const LicenseClientException(
        'SERVER_URL_REQUIRED',
        'Escribe la dirección del servidor de licencias.',
      );
    }

    if (_client != null && _clientBaseUrl == baseUrl) {
      return _client!;
    }

    _client?.close();
    _client = widget.clientFactory?.call(
          baseUrl: baseUrl,
          store: _store,
        ) ??
        LicenseClient(
          baseUrl: baseUrl,
          productCode: eShokLicenseProductCode,
          trustedPublicKey: eShokLicenseTrustedPublicKey,
          store: _store,
          requiredPermissions: const {'use'},
        );
    _clientBaseUrl = baseUrl;
    return _client!;
  }

  Future<void> _run(
    Future<LicenseCheckResult> Function(LicenseClient client) action, {
    bool clearActivationCodeOnSuccess = false,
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
        if (result.licenseId != null) {
          _licenseIdController.text = result.licenseId!;
        }
        _feedback = _messageForResult(result);
        if (clearActivationCodeOnSuccess && result.canUse) {
          _activationCodeController.clear();
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _feedback = _messageForError(error);
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _activate() async {
    final licenseId = _licenseIdController.text.trim();
    final activationCode = _activationCodeController.text.trim();
    if (licenseId.isEmpty || activationCode.isEmpty) {
      setState(() {
        _feedback = 'Escribe el ID de licencia y el código de activación.';
      });
      return;
    }

    await _run(
      (client) => client.activate(
        licenseId: licenseId,
        activationCode: activationCode,
        deviceLabel: 'eShokFix Mobile',
      ),
      clearActivationCodeOnSuccess: true,
    );
  }

  Future<void> _validateOnline() {
    return _run((client) => client.validateOnline());
  }

  Future<void> _checkOffline() {
    return _run((client) => client.checkLocal());
  }

  Future<void> _checkLocal({bool silent = false}) {
    return _run(
      (client) => client.checkLocal(),
      silent: silent,
    );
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
          'No se pudo conectar con App Manager. Comprueba el servicio y la conexión.',
        'NETWORK_TIMEOUT' =>
          'App Manager tardó demasiado en responder. Inténtalo nuevamente.',
        'UNTRUSTED_SIGNING_KEY' =>
          'La clave de firma del servidor no coincide con la clave fijada en esta app.',
        'INVALID_ACTIVATION_CODE' => 'El código de activación no es válido.',
        'INVALID_ACTIVATION_INPUT' =>
          'Revisa el ID de licencia y el código de activación.',
        'LICENSE_NOT_FOUND' => 'No se encontró la licencia indicada.',
        'NOT_ACTIVATED' => 'Este dispositivo todavía no tiene una licencia activada.',
        'CLOCK_SKEW' => 'La fecha y hora del dispositivo no coinciden con el servidor.',
        _ => error.message,
      };
    }
    if (error is ArgumentError) {
      return error.message?.toString() ?? 'La configuración del servidor no es válida.';
    }
    return 'No se pudo completar la operación. Revisa la configuración e inténtalo de nuevo.';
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
      LicenseStatus.revoked || LicenseStatus.expired || LicenseStatus.invalid =>
        const Color(0xFFB44750),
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
                if (_result?.licenseId != null) ...[
                  const SizedBox(height: 7),
                  _infoRow('ID de licencia', _result!.licenseId!),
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
                  'Pega el ID y el código que te entregó el administrador. '
                  'El código solo se utiliza para activar y no se guarda.',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    color: Color(0xFF82788E),
                  ),
                ),
                const SizedBox(height: 13),
                TextField(
                  key: const Key('license.server_url'),
                  controller: _serverController,
                  enabled: !_busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Servidor de licencias',
                    prefixIcon: Icon(Icons.dns_outlined),
                    hintText: 'http://127.0.0.1:8787',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('license.license_id'),
                  controller: _licenseIdController,
                  enabled: !_busy,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'ID de licencia',
                    prefixIcon: Icon(Icons.confirmation_number_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('license.activation_code'),
                  controller: _activationCodeController,
                  enabled: !_busy,
                  obscureText: !_showActivationCode,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Código de activación',
                    prefixIcon: const Icon(Icons.key_outlined),
                    suffixIcon: IconButton(
                      tooltip: _showActivationCode
                          ? 'Ocultar código'
                          : 'Mostrar código',
                      onPressed: () {
                        setState(() {
                          _showActivationCode = !_showActivationCode;
                        });
                      },
                      icon: Icon(
                        _showActivationCode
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
                const SizedBox(height: 8),
                const Text(
                  'La app verifica las firmas Ed25519 con esta clave incluida '
                  'en la compilación. No confía en una clave descargada del servidor. '
                  'HTTP solo se permite en localhost; cualquier servidor remoto '
                  'debe usar HTTPS.',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.45,
                    color: Color(0xFF82788E),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _checkLocal(),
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
