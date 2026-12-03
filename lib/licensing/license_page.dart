import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../ui/theme.dart';
import 'license_config.dart';
import 'secure_license_store.dart';
import 'app_update_panel.dart';

typedef LicenseClientFactory = EnterpriseLicenseClient Function({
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
  late final TextEditingController _branchNameController;
  late final TextEditingController _invitationCodeController;
  late final TextEditingController _newBranchNameController;
  late final TextEditingController _serverUrlController;
  late final LicenseKeyValueStore _store;

  EnterpriseLicenseClient? _client;
  LicenseCheckResult? _result;
  String? _feedback;
  String? _generatedInvitationCode;
  String? _generatedInvitationExpiry;
  String? _generatedInvitationBranchName;
  String _serverUrl = eShokLicenseServerUrl;
  bool _busy = false;
  bool _showLicenseKey = false;
  bool _createNewBranch = false;

  @override
  void initState() {
    super.initState();
    _licenseKeyController = TextEditingController();
    _branchNameController = TextEditingController(text: 'Sucursal principal');
    _invitationCodeController = TextEditingController();
    _newBranchNameController = TextEditingController(text: 'Sucursal secundaria');
    _serverUrlController = TextEditingController(text: eShokLicenseServerUrl);
    _store = widget.store ?? FlutterSecureLicenseStore();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initialize());
  }

  @override
  void dispose() {
    _client?.close();
    _licenseKeyController.dispose();
    _branchNameController.dispose();
    _invitationCodeController.dispose();
    _newBranchNameController.dispose();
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

  EnterpriseLicenseClient _createClient(String baseUrl) {
    return widget.clientFactory?.call(
          baseUrl: baseUrl,
          store: _store,
        ) ??
        EnterpriseLicenseClient(
          baseUrl: baseUrl,
          trustedPublicKey: eShokLicenseTrustedPublicKey,
          store: _store,
        );
  }

  EnterpriseLicenseClient _clientForCurrentServer() {
    return _client ??= _createClient(_serverUrl);
  }

  Future<void> _run(
    Future<LicenseCheckResult> Function(EnterpriseLicenseClient client) action, {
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
      if (error is LicenseClientException &&
          (error.code == 'LICENSE_NOT_ACTIVE' ||
              error.code == 'INVALID_ACTIVATION')) {
        final denied = await _clientForCurrentServer().checkLocal();
        if (!mounted) return;
        setState(() {
          _result = denied;
          _feedback = _messageForResult(denied);
        });
        widget.onLicenseChanged?.call(denied);
      } else {
        setState(() => _feedback = _messageForError(error));
      }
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
      (client) => client.activatePrimary(
        licenseKey: licenseKey,
        branchName: _branchNameController.text.trim().isEmpty
            ? 'Sucursal principal'
            : _branchNameController.text.trim(),
        deviceLabel: 'eShokFix Mobile',
      ),
      clearKeyOnSuccess: true,
    );
  }

  Future<void> _joinInvitation() {
    final code = _invitationCodeController.text.trim();
    if (code.isEmpty) {
      setState(() => _feedback = 'Introduce el código de invitación de App Manager.');
      return Future<void>.value();
    }
    return _run(
      (client) => client.joinWithInvitation(
        invitationCode: code,
        deviceLabel: 'eShokFix Mobile',
      ),
      clearKeyOnSuccess: false,
    ).then((_) {
      if (_result?.canUse == true) _invitationCodeController.clear();
    });
  }

  Future<void> _createInvitation() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
      _generatedInvitationCode = null;
      _generatedInvitationBranchName = null;
    });
    try {
      final result = await _clientForCurrentServer().createInvitation(
        branchName: _createNewBranch
            ? (_newBranchNameController.text.trim().isEmpty
                ? 'Sucursal secundaria'
                : _newBranchNameController.text.trim())
            : (_result?.branchName ?? 'Sucursal principal'),
        branchId: _createNewBranch ? null : _result?.branchId,
        expiresHours: 24,
      );
      if (!mounted) return;
      setState(() {
        _generatedInvitationCode = result['invitation_code'] as String?;
        _generatedInvitationExpiry = result['expires_at'] as String?;
        _generatedInvitationBranchName = result['branch_name'] as String?;
        _feedback = _generatedInvitationCode == null
            ? 'App Manager no devolvió el código de invitación.'
            : 'Invitación creada. Compártela con el otro móvil antes de que venza.';
      });
    } catch (error) {
      if (mounted) setState(() => _feedback = _messageForError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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

    EnterpriseLicenseClient? probe;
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
          'La clave comercial debe tener el formato ESHK-XXXX-XXXX-XXXX-XXXX.',
        'INVALID_INVITATION' => 'El código de invitación no es válido o ya fue utilizado.',
        'INVITATION_EXPIRED' => 'La invitación venció. Solicita una nueva desde App Manager.',
        'PRIMARY_DEVICE_ALREADY_BOUND' => 'La licencia ya tiene un equipo principal. Usa una invitación para este móvil.',
        'BRANCH_LIMIT_REACHED' => 'La licencia alcanzó su límite de sucursales.',
        'DEVICE_LIMIT_REACHED' => 'La sucursal alcanzó su límite de dispositivos.',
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
                  _infoRow('Empresa', _result!.subject!),
                ],
                if (_result?.branchName != null) ...[
                  const SizedBox(height: 7),
                  _infoRow('Sucursal', _result!.branchName!),
                ],
                if (_result?.deviceLabel != null) ...[
                  const SizedBox(height: 7),
                  _infoRow('Dispositivo', _result!.deviceLabel!),
                ],
                if (_result?.branchRole != null) ...[
                  const SizedBox(height: 7),
                  _infoRow('Tipo de sucursal', _result!.branchRole == 'primary' ? 'Principal' : 'Secundaria'),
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
          if (_result?.canUse == true && _result?.branchRole == 'primary') ...[
            const SizedBox(height: 12),
            _panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Invitar otro equipo o sucursal',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: eShokInk),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'App Manager controla los lugares disponibles. Genera un código de un solo uso para que otro móvil se incorpore a esta empresa.',
                    style: TextStyle(fontSize: 10, height: 1.4, color: Color(0xFF82788E)),
                  ),
                  const SizedBox(height: 10),
                  Material(
                    color: Colors.transparent,
                    child: SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      value: _createNewBranch,
                      onChanged: _busy ? null : (value) => setState(() {
                        _createNewBranch = value;
                        _generatedInvitationCode = null;
                      }),
                      title: const Text('Crear una sucursal nueva', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                      subtitle: Text(
                        _createNewBranch
                            ? 'El móvil invitado abrirá una sucursal secundaria.'
                            : 'El móvil invitado se añadirá a ${_result?.branchName ?? 'esta sucursal'}.',
                        style: const TextStyle(fontSize: 9, color: Color(0xFF82788E)),
                      ),
                    ),
                  ),
                  if (_createNewBranch) TextField(
                    key: const Key('license.new_branch_name'),
                    controller: _newBranchNameController,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Nombre de la nueva sucursal',
                      prefixIcon: Icon(Icons.storefront_outlined),
                    ),
                  ),
                  const SizedBox(height: 9),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _createInvitation,
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: const Text('Generar invitación de 24 horas'),
                    ),
                  ),
                  if (_generatedInvitationCode != null) ...[
                    const Divider(height: 22),
                    Text('Destino: ${_generatedInvitationBranchName ?? _result?.branchName ?? 'Sucursal'}', style: const TextStyle(fontSize: 10, color: Color(0xFF82788E), fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    const Text('Código de un solo uso', style: TextStyle(fontSize: 10, color: Color(0xFF82788E), fontWeight: FontWeight.w700)),
                    const SizedBox(height: 5),
                    SelectableText(
                      _generatedInvitationCode!,
                      style: const TextStyle(fontSize: 17, letterSpacing: 1.1, fontWeight: FontWeight.w900, color: eShokPurple),
                    ),
                    if (_generatedInvitationExpiry != null) ...[
                      const SizedBox(height: 4),
                      Text('Vence: ${_formatDeadline(DateTime.tryParse(_generatedInvitationExpiry!))}', style: const TextStyle(fontSize: 9, color: Color(0xFF82788E))),
                    ],
                    const SizedBox(height: 7),
                    OutlinedButton.icon(
                      onPressed: () => Clipboard.setData(ClipboardData(text: _generatedInvitationCode!)),
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copiar código'),
                    ),
                    const SizedBox(height: 4),
                    Text('El otro móvil debe configurar el mismo gateway HTTPS: $_serverUrl', style: const TextStyle(fontSize: 9, color: Color(0xFF82788E))),
                  ],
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
                    hintText: 'ESHK-XXXX-XXXX-XXXX-XXXX',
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
                const SizedBox(height: 10),
                TextField(
                  key: const Key('license.branch_name'),
                  controller: _branchNameController,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: 'Nombre de la sucursal principal',
                    prefixIcon: Icon(Icons.storefront_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _activate,
                    icon: const Icon(Icons.verified_outlined),
                    label: const Text('Activar equipo principal'),
                  ),
                ),
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 8),
                const Text(
                  'Incorporar este móvil por invitación',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: eShokInk),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Si este teléfono pertenece a otra sucursal o es un equipo adicional, solicita un código de invitación al equipo principal.',
                  style: TextStyle(fontSize: 10, height: 1.4, color: Color(0xFF82788E)),
                ),
                const SizedBox(height: 9),
                TextField(
                  key: const Key('license.invitation_code'),
                  controller: _invitationCodeController,
                  enabled: !_busy,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Código de invitación',
                    hintText: 'INV-XXXXX-XXXXX-XXXXX-XXXXX',
                    prefixIcon: Icon(Icons.group_add_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _joinInvitation,
                    icon: const Icon(Icons.login, size: 17),
                    label: const Text('Unir este móvil a la empresa'),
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
          ...[
            const SizedBox(height: 12),
            _panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Conexión remota con App Manager',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: eShokInk,
                    ),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    'Pega la URL HTTPS que muestra App Manager al iniciar su gateway remoto. Funciona desde otra Wi-Fi o datos móviles. Antes de guardarla, eShokFix verifica la identidad criptográfica del servidor.',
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
                    'El enlace Quick Tunnel es temporal: App Manager debe mantener abierto el gateway y el túnel mientras los móviles se conectan. Para uso permanente se configurará un túnel con dominio estable.',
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
          const SizedBox(height: 12),
          AppUpdatePanel(
            serverUrlLoader: () async =>
                (await _store.read(eShokLicenseServerUrlStorageKey)) ?? _serverUrl,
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
