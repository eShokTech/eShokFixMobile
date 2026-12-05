import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/app_update_service.dart';
import '../data/device_identity.dart';
import '../data/license_key_formatter.dart';
import '../data/multibranch_license_service.dart';
import 'brand_logo.dart';
import 'theme.dart';

class LicenseGate extends StatefulWidget {
  const LicenseGate({
    super.key,
    required this.licensedBuilder,
  });

  final WidgetBuilder licensedBuilder;

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate>
    with WidgetsBindingObserver {
  final _serialController = TextEditingController(text: 'ESHK-')
    ..selection = const TextSelection.collapsed(offset: 5);
  final _branchController = TextEditingController(text: 'Sucursal principal');
  final _deviceController = TextEditingController(text: 'Dispositivo principal');
  final _approvalPinController = TextEditingController();
  final _serverController = TextEditingController();
  final AppUpdateService _updateService = AppUpdateService();
  AppUpdateRelease? _updateRelease;
  String _updateStatus =
      'Consulta directamente las publicaciones de GitHub. No depende de App Manager.';
  bool _updateBusy = false;

  bool _ready = false;
  bool _busy = false;
  bool _joining = false;
  String? _error;
  String _progressMessage = 'Validando licencia y firma digital…';
  MultibranchLicenseState? _license;
  DeviceIdentitySnapshot? _deviceIdentity;
  String? _licenseStatusMessage;
  StreamSubscription<Map<String, dynamic>>? _primaryRequestSubscription;
  StreamSubscription<MultibranchLicenseState>? _revocationSubscription;
  Timer? _primaryRequestRetryTimer;
  Timer? _licenseValidationTimer;
  bool _licenseCheckInProgress = false;
  bool _isForeground = true;
  final Set<String> _notifiedRequestIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _revocationSubscription =
        MultibranchLicenseService.revocationEvents.listen((state) {
      if (mounted) unawaited(_terminateLocalLicense(state));
    });
    _initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
    if (_isForeground && _license != null) {
      // Revalidate immediately when connectivity/tunnel may have returned.
      unawaited(_validateRemoteAuthorization());
    }
  }

  Future<void> _initialize() async {
    try {
      final service = MultibranchLicenseService.shared;
      final current = await service.restore();
      final savedKey = await service.savedCustomerLicenseKey();
      final serverUrl = await service.savedServerUrl();
      final licenseTerminated = current != null &&
          (current.remoteRevoked || current.licenseExpired);
      final activeLicense = current != null &&
          current.signatureValid &&
          !current.remoteRevoked &&
          !current.licenseExpired;
      final deviceIdentity = activeLicense
          ? null
          : await service.currentDeviceIdentity();

      if (serverUrl.trim().isNotEmpty) _serverController.text = serverUrl;
      if (licenseTerminated) {
        await service.clearSavedCustomerLicenseKey();
        _licenseStatusMessage = _terminationMessage(current);
      } else if (!activeLicense &&
          savedKey != null &&
          savedKey.trim().isNotEmpty) {
        final formatted = EshkLicenseKeyInputFormatter.format(savedKey);
        _serialController.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      }

      if (!mounted) return;
      setState(() {
        _license = activeLicense ? current : null;
        _deviceIdentity = deviceIdentity;
        _ready = true;
      });
      if (activeLicense) {
        _startLicenseValidationMonitor();
        // Do not wait for the server to open the local app. If App Manager is
        // unreachable, retain the last signed authorization and retry later.
        unawaited(_validateRemoteAuthorization());
        if (current.branchRole == 'primary') _startPrimaryRequestWatcher();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _ready = true;
        });
      }
    }
  }

  String _terminationMessage(MultibranchLicenseState? state) {
    if (state?.licenseExpired == true) {
      return 'Tu licencia empresarial ha caducado. Para continuar usando '
          'eShokFix, solicita o ingresa una nueva licencia emitida desde '
          'eShok App Manager y vinculada a este teléfono.';
    }
    return 'App Manager revocó la autorización de este dispositivo. El acceso '
        'al taller se ha detenido. Para continuar, ingresa una nueva licencia '
        'emitida desde eShok App Manager y vinculada a este teléfono.';
  }

  void _startLicenseValidationMonitor() {
    _licenseValidationTimer?.cancel();
    _licenseValidationTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) {
        if (_isForeground && _license != null) {
          unawaited(_validateRemoteAuthorization());
        }
      },
    );
  }

  Future<void> _validateRemoteAuthorization() async {
    final cached = _license;
    if (!mounted ||
        !_isForeground ||
        cached == null ||
        _licenseCheckInProgress) {
      return;
    }
    _licenseCheckInProgress = true;
    try {
      if (cached.licenseExpired) {
        await _terminateLocalLicense(cached);
        return;
      }
      final state = await MultibranchLicenseService.shared
          .refreshIfDue(force: true);
      if (!mounted) return;
      if (state == null) {
        await _terminateLocalLicense(cached);
        return;
      }
      if (state.remoteRevoked || state.licenseExpired) {
        await _terminateLocalLicense(state);
        return;
      }
      if (!state.signatureValid) {
        await _terminateLocalLicense(state);
        return;
      }
      setState(() => _license = state);
    } on MultibranchLicenseException catch (error) {
      if (error.code == 'INVALID_LEASE_SIGNATURE') {
        final cached = _license;
        if (cached != null) await _terminateLocalLicense(cached);
      }
      // Transport failures are not revocations. Keep local work available and
      // retry when the tunnel returns.
    } catch (_) {
      // A missing Internet connection or an unavailable tunnel is not a
      // revocation. Keep local work available and retry on the next interval
      // or as soon as Android reports the app resumed.
    } finally {
      _licenseCheckInProgress = false;
    }
  }

  Future<void> _terminateLocalLicense(
    MultibranchLicenseState state,
  ) async {
    if (!mounted || (_license == null && _licenseStatusMessage != null)) {
      return;
    }
    final service = MultibranchLicenseService.shared;
    _licenseValidationTimer?.cancel();
    _primaryRequestRetryTimer?.cancel();
    final requestSubscription = _primaryRequestSubscription;
    _primaryRequestSubscription = null;
    _serialController.value = const TextEditingValue(
      text: 'ESHK-',
      selection: TextSelection.collapsed(offset: 5),
    );
    _approvalPinController.clear();

    // Lock the app immediately. Secure-storage cleanup and Keystore reads
    // must never delay the transition back to the activation screen.
    setState(() {
      _license = null;
      _deviceIdentity = null;
      _licenseStatusMessage = _terminationMessage(state);
      _joining = false;
      _error = null;
    });

    unawaited(requestSubscription?.cancel());
    await service.clearSavedCustomerLicenseKey();
    try {
      final identity = await service.currentDeviceIdentity();
      if (mounted) setState(() => _deviceIdentity = identity);
    } catch (_) {
      // Activation can retry reading the Keystore identity when submitted.
    }
  }

  Future<void> _copyDeviceCode() async {
    final identity = _deviceIdentity;
    if (identity == null) return;
    final code = MultibranchLicenseService.deviceCodeForFingerprint(
      identity.fingerprint,
    );
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('ID del equipo copiado.')),
    );
  }

  Future<void> _activatePrimary() async {
    if (_busy) return;
    final serialNumber = EshkLicenseKeyInputFormatter.format(_serialController.text);
    if (!EshkLicenseKeyInputFormatter.isComplete(serialNumber)) {
      setState(() {
        _error = 'Completa los 16 caracteres de la clave ESHK para continuar.';
      });
      return;
    }
    if (!RegExp(r'^[0-9]{6}$').hasMatch(_approvalPinController.text.trim())) {
      setState(() => _error = 'Configura un PIN de aprobación de seis dígitos.');
      return;
    }
    _serialController.value = TextEditingValue(
      text: serialNumber,
      selection: TextSelection.collapsed(offset: serialNumber.length),
    );
    setState(() {
      _busy = true;
      _error = null;
      _progressMessage = 'Vinculando identidad segura y activando el dispositivo principal…';
    });
    try {
      final licensing = MultibranchLicenseService.shared;
      final serverUrl = await licensing.saveServerUrl(_serverController.text);
      final state = await licensing.activatePrimary(
        serverUrl: serverUrl,
        serialNumber: serialNumber,
        deviceLabel: _deviceController.text,
        branchName: _branchController.text,
        approvalPin: _approvalPinController.text,
      );
      if (!mounted) return;
      setState(() {
        _license = state;
        _deviceIdentity = null;
        _licenseStatusMessage = null;
      });
      _startLicenseValidationMonitor();
      if (state.branchRole == 'primary') _startPrimaryRequestWatcher();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinBranch() async {
    if (_busy) return;
    final serialNumber = EshkLicenseKeyInputFormatter.format(_serialController.text);
    if (!EshkLicenseKeyInputFormatter.isComplete(serialNumber)) {
      setState(() => _error = 'Completa la clave ESHK de la empresa para solicitar acceso.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _progressMessage = 'Enviando solicitud de acceso…';
    });
    try {
      final licensing = MultibranchLicenseService.shared;
      final typedUrl = _serverController.text.trim();
      final serverUrl = typedUrl.isEmpty
          ? await licensing.savedServerUrl()
          : await licensing.saveServerUrl(typedUrl);
      final state = await licensing.requestSecondaryAccess(
        serverUrl: serverUrl,
        licenseKey: serialNumber,
        deviceLabel: _deviceController.text,
        branchName: _branchController.text,
        onProgress: (message) {
          if (mounted) setState(() => _progressMessage = message);
        },
      );
      if (!mounted) return;
      setState(() {
        _license = state;
        _deviceIdentity = null;
        _licenseStatusMessage = null;
      });
      _startLicenseValidationMonitor();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }


  void _startPrimaryRequestWatcher() {
    if (!mounted || _license?.branchRole != 'primary') return;
    _primaryRequestRetryTimer?.cancel();
    _primaryRequestSubscription?.cancel();
    _primaryRequestSubscription =
        MultibranchLicenseService.shared.watchPrimaryRequests().listen(
      _handlePrimaryRequestEvent,
      onError: (_) => _schedulePrimaryRequestRetry(),
      onDone: _schedulePrimaryRequestRetry,
    );
  }

  void _schedulePrimaryRequestRetry() {
    if (!mounted || _license?.branchRole != 'primary') return;
    _primaryRequestRetryTimer?.cancel();
    _primaryRequestRetryTimer = Timer(
      const Duration(seconds: 15),
      _startPrimaryRequestWatcher,
    );
  }

  void _handlePrimaryRequestEvent(Map<String, dynamic> event) {
    final rawRequests = event['requests'];
    if (rawRequests is! List) return;
    final fresh = <Map<String, dynamic>>[];
    for (final raw in rawRequests.whereType<Map>()) {
      final request = Map<String, dynamic>.from(raw);
      final requestId = request['request_id']?.toString() ??
          request['id']?.toString() ??
          '';
      if (requestId.isEmpty || !_notifiedRequestIds.add(requestId)) continue;
      fresh.add(request);
    }
    if (fresh.isNotEmpty) unawaited(_reviewPrimaryRequests(fresh));
  }

  Future<void> _reviewPrimaryRequests(
    List<Map<String, dynamic>> requests,
  ) async {
    for (final request in requests) {
      if (!mounted) return;
      final requestId = request['request_id']?.toString() ??
          request['id']?.toString() ??
          '';
      if (requestId.isEmpty) continue;
      await _reviewPrimaryRequest(requestId, request);
    }
  }

  Future<void> _reviewPrimaryRequest(
    String requestId,
    Map<String, dynamic> request,
  ) async {
    if (!mounted) return;
    final pinController = TextEditingController();
    final metadata = request['device_metadata'] is Map
        ? Map<String, dynamic>.from(request['device_metadata'] as Map)
        : <String, dynamic>{};
    final deviceName = request['device_label']?.toString() ?? 'Nuevo dispositivo';
    final branchName = request['branch_name']?.toString() ?? 'Sucursal propuesta';
    final model = [
      metadata['manufacturer']?.toString(),
      metadata['model']?.toString(),
    ].where((value) => value != null && value.isNotEmpty).join(' ');
    final fingerprint = request['device_fingerprint']?.toString() ?? '';
    try {
      final approve = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Solicitud de nuevo dispositivo'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(deviceName, style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(branchName, style: const TextStyle(fontSize: 12)),
                if (model.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(model, style: const TextStyle(fontSize: 11)),
                ],
                if (fingerprint.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    'Huella: ${fingerprint.substring(0, fingerprint.length > 20 ? 20 : fingerprint.length)}…',
                    style: const TextStyle(fontSize: 10),
                  ),
                ],
                const SizedBox(height: 14),
                TextField(
                  controller: pinController,
                  autofocus: true,
                  obscureText: true,
                  maxLength: 6,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'PIN de administrador',
                    hintText: 'Seis dígitos',
                  ),
                ),
                const Text(
                  'Aprueba solo dispositivos que reconozcas. Esta decisión quedará registrada en App Manager.',
                  style: TextStyle(fontSize: 10, color: Color(0xFF82788E)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Rechazar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Aprobar dispositivo'),
            ),
          ],
        ),
      );
      if (approve == null || !mounted) return;
      if (!RegExp(r'^[0-9]{6}$').hasMatch(pinController.text.trim())) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('El PIN debe contener seis dígitos.')),
        );
        _notifiedRequestIds.remove(requestId);
        return;
      }
      final licensing = MultibranchLicenseService.shared;
      if (approve) {
        await licensing.approveAccessRequest(requestId, pinController.text.trim());
      } else {
        await licensing.rejectAccessRequest(requestId, pinController.text.trim());
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(approve
              ? 'Dispositivo autorizado correctamente.'
              : 'Solicitud de dispositivo rechazada.'),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo procesar la solicitud: $error')),
        );
      }
      _notifiedRequestIds.remove(requestId);
    } finally {
      pinController.dispose();
    }
  }

  Future<void> _saveConnection() async {
    try {
      final saved = await MultibranchLicenseService.shared
          .saveServerUrl(_serverController.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Conexión de App Manager guardada: $saved')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo guardar la conexión: $error')),
        );
      }
    }
  }

  Future<void> _checkForUpdate() async {
    if (_updateBusy) return;
    setState(() {
      _updateBusy = true;
      _updateRelease = null;
      _updateStatus = 'Consultando las publicaciones de GitHub…';
    });
    try {
      final release = await _updateService.latestRelease();
      final installedVersion = await _updateService.installedVersionCode();
      if (!mounted) return;
      setState(() {
        _updateRelease = release.versionCode > installedVersion ? release : null;
        _updateStatus = release.versionCode > installedVersion
            ? 'Nueva versión ${release.version} disponible.'
            : 'eShokFix ya está actualizado (${release.version}).';
      });
    } catch (error) {
      if (mounted) {
        setState(() => _updateStatus =
            'No se pudo buscar la actualización: $error');
      }
    } finally {
      if (mounted) setState(() => _updateBusy = false);
    }
  }

  Future<void> _installUpdate() async {
    final release = _updateRelease;
    if (release == null || _updateBusy) return;
    setState(() {
      _updateBusy = true;
      _updateStatus = 'Descargando ${release.version} desde GitHub…';
    });
    try {
      final apk = await _updateService.download(release);
      if (!mounted) return;
      final allowed = await _updateService.canInstallPackages();
      if (!allowed) {
        await _updateService.requestInstallPermission();
        if (!mounted) return;
        setState(() {
          _updateStatus =
              'Autoriza a eShokFix en “Instalar apps desconocidas” y vuelve a tocar Instalar actualización.';
        });
        return;
      }
      setState(() => _updateStatus =
          'Descarga completa. Abriendo el instalador de Android…');
      await _updateService.install(apk);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _updateStatus =
            'Android no pudo iniciar la instalación: ${error.message ?? error.code}');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _updateStatus =
            'No se pudo preparar la actualización: $error');
      }
    } finally {
      if (mounted) setState(() => _updateBusy = false);
    }
  }

  Widget _updateCard() {
    final release = _updateRelease;
    final available = release != null;
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: eShokBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.system_update_alt, color: eShokPurple, size: 22),
                SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Actualizar eShokFix',
                    style: TextStyle(
                      color: eShokInk,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            const Text(
              'La actualización se consulta directamente en GitHub y no requiere activar la licencia ni conectar App Manager.',
              style: TextStyle(
                fontSize: 11,
                height: 1.4,
                color: Color(0xFF82788E),
              ),
            ),
            const SizedBox(height: 10),
            Text(_updateStatus, style: const TextStyle(fontSize: 11, height: 1.4)),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _updateBusy
                  ? null
                  : available
                      ? _installUpdate
                      : _checkForUpdate,
              icon: _updateBusy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(available ? Icons.download : Icons.refresh),
              label: Text(
                _updateBusy
                    ? 'Procesando…'
                    : available
                        ? 'Descargar e instalar ${release.version}'
                        : 'Buscar actualización',
              ),
            ),
            if (available) ...[
              const SizedBox(height: 7),
              OutlinedButton.icon(
                onPressed: _updateBusy ? null : _checkForUpdate,
                icon: const Icon(Icons.refresh),
                label: const Text('Buscar de nuevo'),
              ),
            ],
            const SizedBox(height: 6),
            const Text(
              'Android solicitará confirmar la instalación. Los datos locales se conservan al actualizar con el mismo paquete y certificado.',
              style: TextStyle(
                fontSize: 10,
                color: Color(0xFF82788E),
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revocationSubscription?.cancel();
    _licenseValidationTimer?.cancel();
    _primaryRequestRetryTimer?.cancel();
    _primaryRequestSubscription?.cancel();
    _serialController.dispose();
    _branchController.dispose();
    _deviceController.dispose();
    _approvalPinController.dispose();
    _serverController.dispose();
    super.dispose();
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool obscure = false,
    int maxLines = 1,
    TextInputType? keyboardType,
    String? hint,
    String? helperText,
    List<TextInputFormatter>? inputFormatters,
    TextCapitalization textCapitalization = TextCapitalization.none,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      inputFormatters: inputFormatters,
      textCapitalization: textCapitalization,
      minLines: maxLines == 1 ? 1 : 2,
      maxLines: maxLines,
      keyboardType: keyboardType,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helperText,
        alignLabelWithHint: maxLines > 1,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)),
      ),
    );
  }

  Widget _deviceIdentityCard() {
    final identity = _deviceIdentity;
    if (identity == null) {
      return Card(
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: eShokBorder),
        ),
        child: const Padding(
          padding: EdgeInsets.all(13),
          child: Text(
            'Preparando la identidad segura del dispositivo…',
            style: TextStyle(fontSize: 12, color: Color(0xFF82788E)),
          ),
        ),
      );
    }

    final deviceCode = MultibranchLicenseService.deviceCodeForFingerprint(
      identity.fingerprint,
    );
    final metadata = identity.metadata;
    final model = [
      metadata['manufacturer']?.toString(),
      metadata['model']?.toString(),
    ].where((value) => value != null && value.trim().isNotEmpty).join(' · ');

    return Card(
      elevation: 0,
      color: const Color(0xFFF4EFFB),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: eShokBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.fingerprint_rounded, color: eShokPurple),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Identidad de este dispositivo',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: eShokInk,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'ID LISTO',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: eShokPurple,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            const Text(
              'ID del equipo',
              style: TextStyle(fontSize: 10, color: Color(0xFF82788E)),
            ),
            SelectableText(
              deviceCode,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.1,
                color: eShokInk,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              [
                if (model.isNotEmpty) model,
                if ((metadata['os_version']?.toString() ?? '').isNotEmpty)
                  'Android ${metadata['os_version']}',
              ].join(' · '),
              style: const TextStyle(fontSize: 10, color: Color(0xFF82788E)),
            ),
            Text(
              'Huella: ${identity.fingerprint.substring(0, 20)}…',
              style: const TextStyle(fontSize: 10, color: Color(0xFF82788E)),
            ),
            const SizedBox(height: 8),
            const Text(
              'Este ID se genera automáticamente y permanece vinculado a la '
              'identidad segura de este teléfono. Compártelo con nosotros para '
              'emitir una licencia para este mismo equipo. No necesitas registrar '
              'el dispositivo previamente.',
              style: TextStyle(fontSize: 10, height: 1.35, color: eShokInk),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: _copyDeviceCode,
                icon: const Icon(Icons.copy_rounded, size: 17),
                label: const Text('Copiar ID'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _activationForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(
          'Conexión del gateway App Manager',
          _serverController,
          hint: 'https://tu-pc.tailnet.ts.net o http://192.168.1.20:8788',
          keyboardType: TextInputType.url,
          helperText: 'Usa la URL HTTPS estable del gateway remoto o la IP de tu PC en el puerto 8788 dentro de tu red local.',
        ),
        const SizedBox(height: 7),
        OutlinedButton.icon(
          onPressed: _busy || _updateBusy ? null : _saveConnection,
          icon: const Icon(Icons.cloud_done_outlined),
          label: const Text('Guardar conexión de App Manager'),
        ),
        const SizedBox(height: 12),
        _deviceIdentityCard(),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment<bool>(
              value: false,
              label: Text('Dispositivo 1'),
              icon: Icon(Icons.home_work_outlined),
            ),
            ButtonSegment<bool>(
              value: true,
              label: Text('Sucursal secundaria'),
              icon: Icon(Icons.store_outlined),
            ),
          ],
          selected: {_joining},
          onSelectionChanged: _busy
              ? null
              : (selection) {
                  setState(() {
                    _joining = selection.first;
                    _branchController.text = _joining
                        ? 'Sucursal secundaria'
                        : 'Sucursal principal';
                    _error = null;
                  });
                },
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF4EFFB),
            borderRadius: BorderRadius.circular(13),
          ),
          child: const Row(
            children: [
              Icon(Icons.verified_user_outlined, color: eShokPurple, size: 20),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Administrado por eShok App Manager. Conexión remota HTTPS; el teléfono no necesita USB ni ADB.',
                  style: TextStyle(fontSize: 11, height: 1.4, color: eShokInk),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _field(
          'Nombre de este dispositivo',
          _deviceController,
          hint: 'Ej. Computech principal',
        ),
        const SizedBox(height: 12),
        _field(
          'Clave de licencia empresarial',
          _serialController,
          hint: 'ESHK-XXXX-XXXX-XXXX-XXXX',
          helperText: 'La misma clave ESHK se utiliza para vincular el principal y solicitar un equipo secundario.',
          inputFormatters: const [EshkLicenseKeyInputFormatter()],
          textCapitalization: TextCapitalization.characters,
        ),
        const SizedBox(height: 12),
        _field(
          'Nombre de la sucursal',
          _branchController,
          hint: _joining ? 'Ej. Sucursal centro' : 'Sucursal principal',
        ),
        if (!_joining) ...[
          const SizedBox(height: 12),
          _field(
            'PIN para aprobar nuevos dispositivos',
            _approvalPinController,
            hint: 'Seis dígitos',
            obscure: true,
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 5),
          const Text(
            'Guarda este PIN. El dispositivo principal lo necesitará para autorizar otros teléfonos.',
            style: TextStyle(fontSize: 10, color: Color(0xFF82788E), height: 1.35),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : (_joining ? _joinBranch : _activatePrimary),
          icon: Icon(_joining ? Icons.pending_actions_outlined : Icons.verified_user_outlined),
          label: Text(_joining ? 'Solicitar acceso a la empresa' : 'Activar dispositivo principal'),
        ),
        if (_busy) ...[
          const SizedBox(height: 14),
          const LinearProgressIndicator(),
          const SizedBox(height: 6),
          Text(
            _progressMessage,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Color(0xFF82788E)),
          ),
        ],
      ],
    );
  }

  Widget _licenseStatusCard() {
    final message = _licenseStatusMessage;
    if (message == null) return const SizedBox.shrink();
    final expired = message.startsWith('Tu licencia empresarial ha caducado');
    return Card(
      elevation: 0,
      color: const Color(0xFFFFF1F1),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE8B9BE)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              expired ? Icons.event_busy_rounded : Icons.gpp_bad_rounded,
              color: const Color(0xFFB34B58),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    expired ? 'LICENCIA CADUCADA' : 'LICENCIA REVOCADA',
                    style: const TextStyle(
                      color: Color(0xFF963E49),
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    message,
                    style: const TextStyle(
                      color: Color(0xFF963E49),
                      fontSize: 11,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 7),
                  const Text(
                    'Introduce una nueva clave empresarial para volver a activar este equipo.',
                    style: TextStyle(
                      color: Color(0xFF963E49),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content() {
    if (_license != null &&
        !_license!.remoteRevoked &&
        !_license!.licenseExpired) {
      return widget.licensedBuilder(context);
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF7F5FA),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
              shrinkWrap: true,
              children: [
                const Center(child: SizedBox(height: 72, child: BrandLogo())),
                const SizedBox(height: 18),
                const Text(
                  'Activación empresarial',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w900,
                    color: eShokInk,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Una licencia para la empresa y sus sucursales. '
                  'Activa aquí el dispositivo principal o solicita acceso como sucursal secundaria.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: Color(0xFF82788E),
                  ),
                ),
                const SizedBox(height: 22),
                _licenseStatusCard(),
                if (_licenseStatusMessage != null)
                  const SizedBox(height: 10),
                Card(
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: eShokBorder),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(17),
                    child: _activationForm(),
                  ),
                ),
                const SizedBox(height: 12),
                _updateCard(),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    elevation: 0,
                    color: const Color(0xFFFFF1F1),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.error_outline, color: Color(0xFFB34B58)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                color: Color(0xFF963E49),
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'La licencia se valida en línea al activarse y queda vinculada a la identidad segura de este teléfono. '
                  'eShokFix conserva los datos locales si no hay Internet; la renovación y Lectura usan el gateway seguro de App Manager.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFF968DA0),
                    fontSize: 10,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return _content();
  }
}
