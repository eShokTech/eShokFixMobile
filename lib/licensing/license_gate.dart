import 'dart:async';

import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter/material.dart';

import 'device_identity.dart';
import 'license_config.dart';
import 'license_page.dart';
import 'secure_license_store.dart';

/// Blocks the workshop UI until this installation has a valid signed license.
///
/// At launch and whenever the app returns to the foreground, the gate attempts
/// online validation. When the network is unavailable, only a locally verified
/// authorization within its signed offline grace period can unlock the app.
class LicenseGate extends StatefulWidget {
  const LicenseGate({
    super.key,
    required this.builder,
    this.store,
    this.clientFactory,
  });

  final Widget Function(ValueChanged<LicenseCheckResult> onLicenseChanged)
      builder;
  final LicenseKeyValueStore? store;
  final LicenseClientFactory? clientFactory;

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate>
    with WidgetsBindingObserver {
  late final LicenseKeyValueStore _store;
  LicenseClient? _client;
  bool _checking = false;
  bool _unlocked = false;
  bool _approvalDialogVisible = false;
  Widget? _unlockedChild;
  StreamSubscription<List<Map<String, Object?>>>? _primaryRequestsSubscription;
  final Set<String> _handledAccessRequestIds = <String>{};

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? FlutterSecureLicenseStore();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_evaluate());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _primaryRequestsSubscription?.cancel();
    _client?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_evaluate());
    }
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

  void _syncPrimaryRequestWatcher(LicenseClient client, LicenseCheckResult result) {
    if (result.enterpriseRole != 'primary') {
      _primaryRequestsSubscription?.cancel();
      _primaryRequestsSubscription = null;
      _handledAccessRequestIds.clear();
      return;
    }
    if (_primaryRequestsSubscription != null) return;
    _primaryRequestsSubscription = client.watchPrimaryAccessRequests().listen(
      (requests) => unawaited(_reviewPrimaryRequests(client, requests)),
      onError: (Object error, StackTrace stack) {
        _primaryRequestsSubscription = null;
      },
      onDone: () {
        _primaryRequestsSubscription = null;
      },
      cancelOnError: true,
    );
  }

  Future<void> _reviewPrimaryRequests(
    LicenseClient client,
    List<Map<String, Object?>> requests,
  ) async {
    if (!mounted || _approvalDialogVisible) return;
    for (final request in requests) {
      final requestId = request['id'];
      if (requestId is! String || requestId.isEmpty ||
          _handledAccessRequestIds.contains(requestId)) {
        continue;
      }
      _approvalDialogVisible = true;
      try {
        final decision = await _showAccessRequestDialog(request);
        if (decision == null) continue;
        if (decision['decision'] == 'approve') {
          await client.approveEnterpriseAccessRequest(requestId, decision['pin']!);
        } else if (decision['decision'] == 'reject') {
          await client.rejectEnterpriseAccessRequest(requestId, decision['pin']!);
        } else {
          continue;
        }
        _handledAccessRequestIds.add(requestId);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('No se pudo procesar la solicitud: $error')),
          );
        }
      } finally {
        _approvalDialogVisible = false;
      }
      if (!mounted) return;
    }
  }

  Future<Map<String, String>?> _showAccessRequestDialog(
    Map<String, Object?> request,
  ) async {
    final pinController = TextEditingController();
    final metadata = request['device_metadata'] is Map
        ? Map<String, Object?>.from(request['device_metadata'] as Map)
        : <String, Object?>{};
    final label = request['device_label']?.toString() ?? 'Dispositivo';
    final branch = request['branch_name']?.toString() ?? 'Sucursal secundaria';
    final model = [
      metadata['manufacturer'], metadata['model'], metadata['os_version'],
    ].where((value) => value != null && value.toString().isNotEmpty).join(' · ');
    final fingerprint = request['device_fingerprint']?.toString() ?? '';
    final decision = await showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Solicitud para usar tu licencia'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 5),
              Text(branch),
              if (model.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(model),
              ],
              if (fingerprint.isNotEmpty) ...[
                const SizedBox(height: 5),
                SelectableText(
                  'Huella: ${fingerprint.substring(0, fingerprint.length > 20 ? 20 : fingerprint.length)}',
                  style: const TextStyle(fontSize: 11),
                ),
              ],
              const SizedBox(height: 14),
              const Text('Introduce el PIN del dispositivo principal para aprobar o rechazar este equipo.'),
              const SizedBox(height: 8),
              TextField(
                controller: pinController,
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
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Ahora no'),
          ),
          TextButton(
            onPressed: () {
              final pin = pinController.text.trim();
              if (RegExp(r'^[0-9]{6}    final savedUrl = await _store.read(eShokLicenseServerUrlStorageKey);
    final baseUrl = savedUrl == null || savedUrl.trim().isEmpty
        ? eShokLicenseServerUrl
        : savedUrl.trim();

    if (_client != null && _currentServerUrl == baseUrl) return _client!;
    _client?.close();
    _currentServerUrl = baseUrl;
    _client = _createClient(baseUrl);
    return _client!;
  }

  String? _currentServerUrl;

  Future<void> _evaluate() async {
    if (!mounted || _checking) return;
    setState(() => _checking = true);

    LicenseCheckResult result;
    try {
      final client = await _clientForSavedServer();
      final local = await client.checkLocal();

      if (!local.canUse) {
        result = local;
      } else {
        try {
          result = await client.validateOnline();
        } catch (_) {
          // Network loss is not treated as revocation. The SDK verifies the
          // stored document and signed offline receipt, including its deadline.
          result = await client.checkLocal();
        }
      }
    } catch (error) {
      result = LicenseCheckResult(
        status: LicenseStatus.invalid,
        productCode: eShokLicenseProductCode,
        message: error.toString(),
      );
    }

    if (!mounted) return;
    _syncPrimaryRequestWatcher(_client!, result);
    setState(() {
      _unlocked = result.canUse;
      _checking = false;
    });
  }

  void _onLicenseChanged(LicenseCheckResult result) {
    if (!mounted) return;
    if (_client != null) _syncPrimaryRequestWatcher(_client!, result);
    setState(() {
      _unlocked = result.canUse;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('Comprobando licencia de eShokFix...'),
            ],
          ),
        ),
      );
    }

    if (_unlocked) {
      return _unlockedChild ??= widget.builder(_onLicenseChanged);
    }

    return Scaffold(
      body: EShokLicensePage(
        store: _store,
        clientFactory: widget.clientFactory,
        onLicenseChanged: _onLicenseChanged,
      ),
    );
  }
}
).hasMatch(pin)) {
                Navigator.of(dialogContext).pop({'decision': 'reject', 'pin': pin});
              }
            },
            child: const Text('Rechazar'),
          ),
          FilledButton(
            onPressed: () {
              final pin = pinController.text.trim();
              if (RegExp(r'^[0-9]{6}    final savedUrl = await _store.read(eShokLicenseServerUrlStorageKey);
    final baseUrl = savedUrl == null || savedUrl.trim().isEmpty
        ? eShokLicenseServerUrl
        : savedUrl.trim();

    if (_client != null && _currentServerUrl == baseUrl) return _client!;
    _client?.close();
    _currentServerUrl = baseUrl;
    _client = _createClient(baseUrl);
    return _client!;
  }

  String? _currentServerUrl;

  Future<void> _evaluate() async {
    if (!mounted || _checking) return;
    setState(() => _checking = true);

    LicenseCheckResult result;
    try {
      final client = await _clientForSavedServer();
      final local = await client.checkLocal();

      if (!local.canUse) {
        result = local;
      } else {
        try {
          result = await client.validateOnline();
        } catch (_) {
          // Network loss is not treated as revocation. The SDK verifies the
          // stored document and signed offline receipt, including its deadline.
          result = await client.checkLocal();
        }
      }
    } catch (error) {
      result = LicenseCheckResult(
        status: LicenseStatus.invalid,
        productCode: eShokLicenseProductCode,
        message: error.toString(),
      );
    }

    if (!mounted) return;
    setState(() {
      _unlocked = result.canUse;
      _checking = false;
    });
  }

  void _onLicenseChanged(LicenseCheckResult result) {
    if (!mounted) return;
    setState(() {
      _unlocked = result.canUse;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('Comprobando licencia de eShokFix...'),
            ],
          ),
        ),
      );
    }

    if (_unlocked) {
      return _unlockedChild ??= widget.builder(_onLicenseChanged);
    }

    return Scaffold(
      body: EShokLicensePage(
        store: _store,
        clientFactory: widget.clientFactory,
        onLicenseChanged: _onLicenseChanged,
      ),
    );
  }
}
).hasMatch(pin)) {
                Navigator.of(dialogContext).pop({'decision': 'approve', 'pin': pin});
              }
            },
            child: const Text('Aprobar equipo'),
          ),
        ],
      ),
    );
    pinController.dispose();
    return decision;
  }

  Future<LicenseClient> _clientForSavedServer() async {
    final savedUrl = await _store.read(eShokLicenseServerUrlStorageKey);
    final baseUrl = savedUrl == null || savedUrl.trim().isEmpty
        ? eShokLicenseServerUrl
        : savedUrl.trim();

    if (_client != null && _currentServerUrl == baseUrl) return _client!;
    _client?.close();
    _currentServerUrl = baseUrl;
    _client = _createClient(baseUrl);
    return _client!;
  }

  String? _currentServerUrl;

  Future<void> _evaluate() async {
    if (!mounted || _checking) return;
    setState(() => _checking = true);

    LicenseCheckResult result;
    try {
      final client = await _clientForSavedServer();
      final local = await client.checkLocal();

      if (!local.canUse) {
        result = local;
      } else {
        try {
          result = await client.validateOnline();
        } catch (_) {
          // Network loss is not treated as revocation. The SDK verifies the
          // stored document and signed offline receipt, including its deadline.
          result = await client.checkLocal();
        }
      }
    } catch (error) {
      result = LicenseCheckResult(
        status: LicenseStatus.invalid,
        productCode: eShokLicenseProductCode,
        message: error.toString(),
      );
    }

    if (!mounted) return;
    setState(() {
      _unlocked = result.canUse;
      _checking = false;
    });
  }

  void _onLicenseChanged(LicenseCheckResult result) {
    if (!mounted) return;
    setState(() {
      _unlocked = result.canUse;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('Comprobando licencia de eShokFix...'),
            ],
          ),
        ),
      );
    }

    if (_unlocked) {
      return _unlockedChild ??= widget.builder(_onLicenseChanged);
    }

    return Scaffold(
      body: EShokLicensePage(
        store: _store,
        clientFactory: widget.clientFactory,
        onLicenseChanged: _onLicenseChanged,
      ),
    );
  }
}
