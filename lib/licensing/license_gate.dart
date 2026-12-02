import 'dart:async';

import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter/material.dart';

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
  EnterpriseLicenseClient? _client;
  bool _checking = false;
  bool _unlocked = false;
  Widget? _unlockedChild;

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
    _client?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_evaluate());
    }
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

  Future<EnterpriseLicenseClient> _clientForSavedServer() async {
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

      if (local.status == LicenseStatus.unactivated) {
        result = local;
      } else {
        try {
          result = await client.validateOnline();
        } on LicenseClientException catch (error) {
          final transientNetworkFailure =
              const {'NETWORK_UNAVAILABLE', 'NETWORK_TIMEOUT', 'NETWORK_ERROR'}
                  .contains(error.code) ||
              (error.code.startsWith('HTTP_') &&
                  int.tryParse(error.code.substring(5)) != null &&
                  int.parse(error.code.substring(5)) >= 500);
          if (transientNetworkFailure) {
            // Offline grace applies only when the authority cannot be reached.
            result = await client.checkLocal();
          } else {
            // An explicit denial from App Manager is authoritative. Never
            // turn a revocation/seat rejection into offline access.
            result = LicenseCheckResult(
              status: error.code == 'INVALID_ACTIVATION' ||
                      error.code == 'LICENSE_NOT_ACTIVE'
                  ? LicenseStatus.revoked
                  : LicenseStatus.invalid,
              productCode: eShokLicenseProductCode,
              message: error.message,
            );
          }
        } catch (_) {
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
