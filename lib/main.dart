import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'data/local_store.dart';
import 'data/secure_storage.dart';
import 'data/auth_service.dart';
import 'data/lectura_sync_service.dart';
import 'data/enterprise_identity_service.dart';
import 'data/multibranch_license_service.dart';
import 'ui/app.dart';
import 'services/external_activity_session_guard.dart';
import 'ui/auth_ui.dart';
import 'ui/theme.dart';
import 'ui/license_gate.dart';
import 'ui/brand_logo.dart';

const MethodChannel _sessionLifecycleChannel =
    MethodChannel('com.eshokfix.mobile/session_lifecycle');

final GlobalKey<NavigatorState> _appNavigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const EShokFixMobileApp());
}

class EShokFixMobileApp extends StatelessWidget {
  const EShokFixMobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: eShokThemePreference,
      builder: (context, preference, _) => ValueListenableBuilder<String>(
        valueListenable: eShokColorThemePreference,
        builder: (context, colorTheme, _) => MaterialApp(
          navigatorKey: _appNavigatorKey,
          title: 'eShokFix',
          debugShowCheckedModeBanner: false,
          theme: buildEShokFixTheme(colorTheme: colorTheme),
          darkTheme: buildEShokFixDarkTheme(colorTheme: colorTheme),
          themeMode: switch (preference) {
            'dark' => ThemeMode.dark,
            'system' => ThemeMode.system,
            _ => ThemeMode.light,
          },
          home: const StoreGate(),
        ),
      ),
    );
  }
}

class StoreGate extends StatefulWidget {
  const StoreGate({super.key});

  @override
  State<StoreGate> createState() => _StoreGateState();
}

class _StoreGateState extends State<StoreGate> {
  late final Future<LocalStore> _storeFuture = _openStore();

  Future<LocalStore> _openStore() async {
    final startupStartedAt = DateTime.now();
    // flutter_secure_storage 10.x performs the supported v9 -> v10
    // cipher migration on first access. Keep migrateWithBackup enabled and
    // resetOnError disabled in appSecureStorage; do not run the v11-only
    // checkUpgradeStatus gate before this compatibility migration.
    // Licensed installs must not be populated with the single-device demo shop.
    // The license is restored before opening SQLite, so new branches start clean.
    final license = await MultibranchLicenseService.shared.restore();
    final store = await LocalStore.open(seedDemo: license == null);
    // Theme restoration runs before AuthGate, so it must not use the
    // permission-guarded LocalStore.setting() API. Read this non-sensitive
    // appearance preference directly from SQLite during bootstrap.
    final themeRows = await store.db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['appearance.theme'],
      limit: 1,
    );
    final savedTheme = themeRows.isEmpty
        ? 'light'
        : (themeRows.first['value'] as String? ?? 'light');
    eShokThemePreference.value = const {'light', 'dark', 'system'}.contains(savedTheme)
        ? savedTheme
        : 'light';
    final colorRows = await store.db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['appearance.color_theme'],
      limit: 1,
    );
    final savedColorTheme = colorRows.isEmpty
        ? 'purple'
        : (colorRows.first['value'] as String? ?? 'purple');
    eShokColorThemePreference.value = eShokThemePalettes.containsKey(savedColorTheme)
        ? savedColorTheme
        : 'purple';
    // Keep the launcher-icon transition visible long enough to read as
    // genuine startup work, even on a warm device with a fast local database.
    final elapsed = DateTime.now().difference(startupStartedAt);
    const minimumStartupVisual = Duration(milliseconds: 2800);
    if (elapsed < minimumStartupVisual) {
      await Future<void>.delayed(minimumStartupVisual - elapsed);
    }
    return store;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<LocalStore>(
      future: _storeFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 44, color: Colors.redAccent),
                    const SizedBox(height: 12),
                    const Text('No se pudo abrir la base local de eShokFix.'),
                    const SizedBox(height: 8),
                    Text('${snapshot.error}', textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const CircuitStartupSplash();
        }
        return LicenseGate(
          licensedBuilder: (_) => AuthGate(store: snapshot.data!),
        );
      },
    );
  }
}


class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.store});
  final LocalStore store;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  late AuthService _auth;
  AuthUser? _user;
  bool _loading = true;
  bool _setupRequired = false;
  bool _waitingForPrimaryAdmin = false;
  bool _authReady = false;
  bool _identityRefreshInProgress = false;
  String? _identityMessage;
  Timer? _identitySyncTimer;
  Object? _error;
  bool _isForeground = true;
  Future<void>? _backgroundLogout;
  bool _logoutInProgress = false;
  bool _returningFromExternalActivity = false;
  int _lifecycleEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restore();
  }

  Future<void> _restore() async {
    try {
      final license = await MultibranchLicenseService.shared.restore();
      if (license != null) {
        await widget.store.removeDemoDataForEnterprise();
      }
      final identity = license != null && license.syncAuthorized
          ? EnterpriseIdentityService(db: widget.store.db, license: license)
          : null;
      widget.store.setEnterpriseIdentityService(identity);
      _auth = AuthService(
        widget.store.db,
        enterpriseIdentity: identity,
      );
      _authReady = true;

      // Android marks an actual Activity/task finish separately from pause/stop.
      // System document pickers, print sheets and installers can temporarily
      // pause this Activity without representing an intentional app exit.
      try {
        final explicitlyClosed =
            await _sessionLifecycleChannel.invokeMethod<bool>(
              'consumeExitMarker',
            ) ??
            false;
        if (explicitlyClosed) {
          await _rotateDashboardQuote();
          await _auth.logout();
        }
      } on MissingPluginException {
        // Widget tests or non-Android embedders may not register this channel.
      } on PlatformException {
        // A missing native marker must not block local workshop startup.
      }

      // Restore the locally signed-in user before attempting any remote
      // directory handshake. A missing tunnel must never block local startup.
      final user = await _auth.restoreSession();
      EnterpriseIdentityPreparation? identityState;
      try {
        identityState = await _auth.prepareEnterpriseIdentity();
      } on IOException {
        // Network/TLS failures are offline conditions, not local auth failures.
      } on TimeoutException {
        // Keep the locally restored session and cached enterprise directory.
      }
      final setup = user == null ? await _auth.needsInitialSetup() : false;
      if (mounted) {
        setState(() {
          _user = user;
          widget.store.setAuthenticatedUser(user);
          _setupRequired = setup;
          _waitingForPrimaryAdmin =
              user == null && identityState?.waitingForPrimaryAdmin == true;
          _identityMessage = identityState?.message;
          _loading = false;
        });
      }
      _startIdentitySyncMonitor();
      if (user != null) {
        LecturaSyncService.shared.startLiveSync(widget.store);
        unawaited(_syncLecturaBestEffort());
      }
    } catch (error) {
      if (mounted) setState(() { _error = error; _loading = false; });
    }
  }

  void _startIdentitySyncMonitor() {
    _identitySyncTimer?.cancel();
    _identitySyncTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) {
        if (_isForeground && _authReady) {
          unawaited(_refreshIdentityAndSession());
        }
      },
    );
  }

  Future<void> _refreshIdentityAndSession() async {
    if (!_authReady ||
        !_isForeground ||
        _identityRefreshInProgress ||
        ExternalActivitySessionGuard.isActive ||
        _returningFromExternalActivity) {
      return;
    }
    final lifecycleEpoch = _lifecycleEpoch;
    _identityRefreshInProgress = true;
    try {
      // Local session validity is evaluated independently from remote identity.
      final user = await _auth.restoreSession();
      EnterpriseIdentityPreparation? identityState;
      try {
        identityState = await _auth.prepareEnterpriseIdentity();
      } on IOException {
        // Preserve local access while App Manager/tunnel is unavailable.
      } on TimeoutException {
        // Preserve local access while App Manager/tunnel is unavailable.
      }
      final setup = user == null ? await _auth.needsInitialSetup() : false;
      if (!mounted ||
          lifecycleEpoch != _lifecycleEpoch ||
          ExternalActivitySessionGuard.isActive ||
          _returningFromExternalActivity) {
        return;
      }
      if (_user != null && user == null) {
        await _rotateDashboardQuote();
      }
      widget.store.setAuthenticatedUser(user);
      setState(() {
        _user = user;
        _setupRequired = setup;
        _waitingForPrimaryAdmin =
            user == null && identityState?.waitingForPrimaryAdmin == true;
        _identityMessage = identityState?.message;
      });
      if (user != null) {
        LecturaSyncService.shared.startLiveSync(widget.store);
        unawaited(_syncLecturaBestEffort());
      } else {
        unawaited(LecturaSyncService.shared.stopLiveSync());
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _identityMessage = error.toString());
    } finally {
      _identityRefreshInProgress = false;
    }
  }


  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;

    if (state == AppLifecycleState.paused) {
      // Invalidate any identity refresh that started before this transition;
      // it must not replace the current route after we return from an intent.
      _lifecycleEpoch++;
      // An external activity launched by an eShokFix workflow is a temporary
      // detour. Keep the current authenticated widget tree and route intact.
      unawaited(LecturaSyncService.shared.stopLiveSync());
      if (ExternalActivitySessionGuard.isActive) {
        _returningFromExternalActivity = true;
      } else if (_user != null) {
        // Home, app switching or leaving eShokFix directly ends the session.
        _backgroundLogout = _logout();
      }
      return;
    }

    if (_isForeground && _authReady) {
      // Returning from our own camera/picker/print/export/installer flow must
      // not restore auth over the current navigator and discard its route.
      if (_returningFromExternalActivity) {
        _returningFromExternalActivity = false;
        if (_user != null) {
          LecturaSyncService.shared.startLiveSync(widget.store);
          unawaited(_syncLecturaBestEffort());
        }
        return;
      }

      // Do not race a background logout with session restoration on resume.
      final pendingLogout = _backgroundLogout;
      if (pendingLogout != null) {
        unawaited(pendingLogout.whenComplete(() {
          if (identical(_backgroundLogout, pendingLogout)) {
            _backgroundLogout = null;
          }
        }));
        return;
      }
      unawaited(_refreshIdentityAndSession());
      if (_user != null) {
        LecturaSyncService.shared.startLiveSync(widget.store);
        unawaited(_syncLecturaBestEffort());
      }
    }
  }

  Future<void> _touchSession() async {
    if (_user == null ||
        ExternalActivitySessionGuard.isActive ||
        _returningFromExternalActivity) {
      return;
    }
    if (!widget.store.registerActivity()) {
      await _rotateDashboardQuote();
      await _auth.logout();
      if (mounted) setState(() => _user = null);
      return;
    }
    try {
      await _auth.touchSession();
    } catch (_) {
      if (!mounted) return;
      await _rotateDashboardQuote();
      widget.store.setAuthenticatedUser(null);
      setState(() => _user = null);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _identitySyncTimer?.cancel();
    unawaited(LecturaSyncService.shared.stopLiveSync());
    if (_authReady) unawaited(_auth.close());
    super.dispose();
  }

  void _authenticated(AuthUser user) {
    widget.store.setAuthenticatedUser(user);
    setState(() {
      _user = user;
      _waitingForPrimaryAdmin = false;
      _setupRequired = false;
    });
    LecturaSyncService.shared.startLiveSync(widget.store);
    unawaited(_syncLecturaBestEffort());
  }

  Future<void> _syncLecturaBestEffort() async {
    try {
      await LecturaSyncService.shared.syncNow(widget.store);
    } catch (_) {
      // Local operation remains available while App Manager is offline.
    }
  }

  Future<void> _rotateDashboardQuote() async {
    try {
      const key = 'eshokfix.dashboard.quote.id';
      final storage = appSecureStorage;
      final raw = await rootBundle.loadString('assets/data/daily_quotes.json');
      final catalog = (jsonDecode(raw) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      if (catalog.isEmpty) return;
      final previousId = await storage.read(key: key);
      final alternatives = catalog
          .where((quote) => '${quote['id']}' != previousId)
          .toList();
      final pool = alternatives.isEmpty ? catalog : alternatives;
      final selected = pool[math.Random.secure().nextInt(pool.length)];
      await storage.write(key: key, value: '${selected['id']}');
    } catch (_) {
      // Quote rotation must never block logout or local authentication.
    }
  }

  Future<void> _logout() async {
    if (_logoutInProgress) return;
    _logoutInProgress = true;
    // Remove protected routes immediately, but keep the login form blocked
    // until the old token is revoked. This prevents a fast new login racing
    // with the previous logout and having its fresh token deleted afterward.
    widget.store.setAuthenticatedUser(null);
    if (mounted) {
      setState(() {
        _user = null;
        _loading = true;
      });
    }
    _appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    try {
      await _rotateDashboardQuote();
      try {
        await LecturaSyncService.shared.stopLiveSync();
      } catch (_) {
        // A socket shutdown failure must not prevent local session revocation.
      }
      await _auth.logout();
    } finally {
      _logoutInProgress = false;
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const CircuitStartupSplash();
    }
    if (_error != null) {
      return Scaffold(body: Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text('No se pudo validar la sesión local: $_error', textAlign: TextAlign.center),
      )));
    }
    if (_user != null) {
      return Listener(
        onPointerDown: (_) => _touchSession(),
        child: EShokFixShell(
          store: widget.store,
          authUser: _user!,
          onLogout: _logout,
        ),
      );
    }
    if (_waitingForPrimaryAdmin) {
      return WaitingForPrimaryAdminPage(
        message: _identityMessage,
        onRetry: _refreshIdentityAndSession,
      );
    }
    if (_setupRequired) {
      return InitialAdminPage(auth: _auth, onAuthenticated: _authenticated);
    }
    return LoginPage(auth: _auth, onAuthenticated: _authenticated);
  }
}
