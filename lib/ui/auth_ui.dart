import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../data/secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import '../data/auth_service.dart';
import '../services/external_activity_session_guard.dart';
import 'theme.dart';
import 'brand_logo.dart';
import 'shared_select_field.dart';

const String _appVersion = String.fromEnvironment(
  'ESHOKFIX_VERSION',
  defaultValue: '0.0.1.0046',
);

class InitialAdminPage extends StatefulWidget {
  const InitialAdminPage({super.key, required this.auth, required this.onAuthenticated});
  final AuthService auth;
  final ValueChanged<AuthUser> onAuthenticated;

  @override
  State<InitialAdminPage> createState() => _InitialAdminPageState();
}

class _InitialAdminPageState extends State<InitialAdminPage> {
  final _username = TextEditingController(text: 'admin');
  final _name = TextEditingController(text: 'Administrador');
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  String? _error;
  @override
  void dispose() {
    _username.dispose();
    _name.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _setup() async {
    if (_password.text != _confirm.text) {
      setState(() => _error = 'Las contraseñas no coinciden.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await widget.auth.createInitialAdmin(
        username: _username.text,
        displayName: _name.text,
        password: _password.text,
      );
      final user = await widget.auth.login(_username.text, _password.text);
      if (user == null) throw StateError('No se pudo iniciar la sesión inicial.');
      if (mounted) widget.onAuthenticated(user);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Object error) => error.toString().replaceFirst('Bad state: ', '').replaceFirst('Invalid argument(s): ', '');

  @override
  Widget build(BuildContext context) => _AuthScaffold(
    title: 'Configura tu taller',
    subtitle: 'Crea la cuenta administradora. Este paso solo aparece una vez en este dispositivo.',
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Nombre del administrador', prefixIcon: Icon(Icons.person_outline))),
      const SizedBox(height: 12),
      TextField(controller: _username, autocorrect: false, decoration: const InputDecoration(labelText: 'Usuario', prefixIcon: Icon(Icons.alternate_email))),
      const SizedBox(height: 12),
      TextField(controller: _password, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], obscureText: !_showPassword, decoration: InputDecoration(labelText: 'PIN de 6 dígitos', prefixIcon: const Icon(Icons.lock_outline), suffixIcon: IconButton(onPressed: () => setState(() => _showPassword = !_showPassword), icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility)))),
      const SizedBox(height: 12),
      TextField(controller: _confirm, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], obscureText: true, decoration: const InputDecoration(labelText: 'Confirmar PIN', prefixIcon: Icon(Icons.lock_reset_outlined))),
      const SizedBox(height: 8),
      const Text('El PIN debe tener exactamente 6 números.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
      if (_error != null) ...[const SizedBox(height: 12), _ErrorText(_error!)],
      const SizedBox(height: 20),
      FilledButton(onPressed: _busy ? null : _setup, child: _busy ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Crear administrador y entrar')),
    ]),
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.auth, required this.onAuthenticated});
  final AuthService auth;
  final ValueChanged<AuthUser> onAuthenticated;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _password = TextEditingController();
  late Future<List<Map<String, Object?>>> _loginOptionsFuture;
  Timer? _loginOptionsTimer;
  String? _selectedUsername;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;
  final _biometric = LocalAuthentication();
  final _secure = appSecureStorage;
  bool _biometricAvailable = false;
  String? _biometricUsername;
  bool _selectedIsPrimaryAdmin = false;

  @override
  void initState() {
    super.initState();
    _loginOptionsFuture = widget.auth.refreshEnterpriseDirectory().then((_) => widget.auth.loginOptions());
    _loginOptionsTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() => _loginOptionsFuture = widget.auth.loginOptions());
    });
    _checkBiometric();
  }

  Future<void> _checkBiometric() async {
    try {
      final supported = await _biometric.isDeviceSupported();
      final enrolled = await _biometric.getAvailableBiometrics();
      final savedUser = await _secure.read(key: 'eshokfix.biometric.username');
      if (mounted) {
        setState(() {
          _biometricAvailable = supported && enrolled.isNotEmpty;
          _biometricUsername = savedUser;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _biometricAvailable = false;
          _biometricUsername = null;
        });
      }
    }
  }

  @override
  void dispose() {
    _loginOptionsTimer?.cancel();
    _password.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final username = _selectedUsername;
    if (username == null || username.isEmpty) {
      setState(() => _error = 'Selecciona un usuario para continuar.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final user = await widget.auth.login(username, _password.text);
      if (user == null) throw StateError('Usuario o contraseña incorrectos.');
      final loginOptions = await _loginOptionsFuture;
      final selectedAccount = loginOptions.firstWhere(
        (account) => account['username'] == username,
        orElse: () => <String, Object?>{},
      );
      final isPrimaryAdmin = (selectedAccount['is_primary_admin'] as num?)?.toInt() == 1 &&
          widget.auth.canManageEnterpriseUsers;
      if (isPrimaryAdmin) {
        await _secure.write(key: 'eshokfix.biometric.username', value: username);
        await _secure.write(key: 'eshokfix.biometric.pin', value: _password.text);
        if (mounted) {
          setState(() {
            _biometricUsername = username;
          });
        }
      }
      // Logging in as a secondary user must not erase the primary
      // administrator's biometric enrollment and protected PIN.

      if (mounted) widget.onAuthenticated(user);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loginWithBiometrics() async {
    final selectedUsername = _selectedUsername;
    if (!widget.auth.canManageEnterpriseUsers ||
        selectedUsername == null || selectedUsername != _biometricUsername) {
      setState(() => _error = 'Selecciona la cuenta administradora para usar la biometría.');
      return;
    }

    final loginOptions = await _loginOptionsFuture;
    final selectedAccount = loginOptions.firstWhere(
      (account) => account['username'] == selectedUsername,
      orElse: () => <String, Object?>{},
    );
    if ((selectedAccount['is_primary_admin'] as num?)?.toInt() != 1) {
      setState(() => _error = 'El acceso con biometría está reservado para el administrador principal.');
      return;
    }

    setState(() { _busy = true; _error = null; });
    try {
      await ExternalActivitySessionGuard.run(() async {
        final authenticated = await _biometric.authenticate(
          localizedReason: 'Confirma tu identidad para iniciar sesión en eShokFix',
          biometricOnly: true,
          // Preserve the current behavior: Android may briefly background
          // the activity while the system biometric prompt is active.
          persistAcrossBackgrounding: true,
        );
        if (!authenticated) {
          if (mounted) {
            setState(() => _error = 'La verificación biométrica se interrumpió o fue cancelada. Intenta nuevamente o utiliza tu PIN.');
          }
          return;
        }

        final username = await _secure.read(key: 'eshokfix.biometric.username');
        final pin = await _secure.read(key: 'eshokfix.biometric.pin');
        if (username == null || pin == null || username != selectedUsername) {
          throw StateError('La vinculación biométrica no está completa. Inicia sesión con tu PIN para reactivarla.');
        }
        final user = await widget.auth.login(username, pin);
        if (user == null) throw StateError('No se pudo validar la cuenta guardada.');
        if (mounted) widget.onAuthenticated(user);
      });
    } on LocalAuthException catch (error) {
      if (mounted) {
        setState(() => _error = 'No se pudo completar la autenticación biométrica (${error.code.name}). Intenta nuevamente o utiliza tu PIN.');
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _AuthScaffold(
    title: 'Bienvenido a eShokFix',
    subtitle: 'Inicia sesión para acceder a la operación del taller.',
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FutureBuilder<List<Map<String, Object?>>>(
        future: _loginOptionsFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Text(
              'No se pudieron cargar los usuarios: ${snapshot.error}',
              style: const TextStyle(color: Color(0xFFAA3944), fontSize: 12),
            );
          }
          if (!snapshot.hasData) {
            return const LinearProgressIndicator();
          }
          final users = snapshot.data!;
          if (users.isEmpty) {
            return const Text(
              'No hay usuarios activos con PIN configurado.',
              style: TextStyle(color: Color(0xFF81778D), fontSize: 12),
            );
          }
          final selected = users.any((user) => user['username'] == _selectedUsername)
              ? _selectedUsername
              : users.first['username'] as String;
          final selectedAccount = users.firstWhere(
            (account) => account['username'] == selected,
            orElse: () => <String, Object?>{},
          );
          final selectedIsPrimaryAdmin =
              (selectedAccount['is_primary_admin'] as num?)?.toInt() == 1;
          if (_selectedUsername != selected ||
              _selectedIsPrimaryAdmin != selectedIsPrimaryAdmin) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                setState(() {
                  _selectedUsername = selected;
                  _selectedIsPrimaryAdmin = selectedIsPrimaryAdmin;
                });
              }
            });
          }
          return AnimatedSelectField<String>(
            value: selected,
            label: 'Seleccionar usuario',
            options: users.map((user) {
              final username = user['username'] as String;
              final displayName = user['display_name'] as String;
              final role = (user['role'] as String).toUpperCase();
              return AnimatedSelectOption(username, '$displayName · $role');
            }).toList(),
            enabled: !_busy,
            onChanged: (value) => setState(() {
              _selectedUsername = value;
              _selectedIsPrimaryAdmin = users.any((account) =>
                  account['username'] == value &&
                  (account['is_primary_admin'] as num?)?.toInt() == 1);
              _error = null;
            }),
          );
        },
      ),
      const SizedBox(height: 12),
      TextField(controller: _password, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], obscureText: !_showPassword, onSubmitted: (_) => _login(), decoration: InputDecoration(labelText: 'PIN de 6 dígitos', prefixIcon: const Icon(Icons.lock_outline), suffixIcon: IconButton(onPressed: () => setState(() => _showPassword = !_showPassword), icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility)))),
      if (_error != null) ...[const SizedBox(height: 12), _ErrorText(_error!)],
      const SizedBox(height: 20),
      FilledButton(onPressed: _busy || _selectedUsername == null ? null : _login, child: _busy ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Iniciar sesión')),
      if (_biometricAvailable &&
          widget.auth.canManageEnterpriseUsers &&
          _selectedIsPrimaryAdmin) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _busy ? null : _loginWithBiometrics,
          icon: const Icon(Icons.verified_user_outlined),
          label: Text(_biometricUsername == _selectedUsername
              ? 'Iniciar con biometría'
              : 'Vincular biometría del administrador'),
        ),
      ],
      if (_biometricAvailable &&
          widget.auth.canManageEnterpriseUsers &&
          _selectedIsPrimaryAdmin &&
          _biometricUsername != _selectedUsername) ...[
        const SizedBox(height: 8),
        const Text('Solo el administrador principal puede vincular y usar la biometría. Las demás cuentas entran con su PIN.', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
      ],
    ]),
  );
}

class _AuthScaffold extends StatefulWidget {
  const _AuthScaffold({required this.title, required this.subtitle, required this.child});
  final String title;
  final String subtitle;
  final Widget child;

  @override
  State<_AuthScaffold> createState() => _AuthScaffoldState();
}

class _AuthScaffoldState extends State<_AuthScaffold>
    with SingleTickerProviderStateMixin {
  final GlobalKey _chipKey = GlobalKey();
  final GlobalKey _canvasKey = GlobalKey();
  late final AnimationController _circuitController;

  @override
  void initState() {
    super.initState();
    _circuitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3800),
    )..repeat();
  }

  @override
  void dispose() {
    _circuitController.dispose();
    super.dispose();
  }

  Rect? _chipRect() {
    final renderObject = _chipKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    final canvasObject = _canvasKey.currentContext?.findRenderObject();
    if (canvasObject is! RenderBox || !canvasObject.hasSize) return null;
    final topLeft = canvasObject.globalToLocal(renderObject.localToGlobal(Offset.zero));
    return topLeft & renderObject.size;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        key: _canvasKey,
        children: [
          AnimatedBuilder(
            animation: _circuitController,
            builder: (context, _) => CustomPaint(
              painter: _LoginCircuitPainter(
                progress: _circuitController.value,
                chipRect: _chipRect(),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(width: 320, height: 184, child: BrandLogo(fit: BoxFit.contain)),
                    const SizedBox(height: 22),
                    Text(widget.title, textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface)),
                    const SizedBox(height: 8),
                    Text(widget.subtitle, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.45)),
                    const SizedBox(height: 26),
                    Container(
                      key: _chipKey,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                        boxShadow: [BoxShadow(color: Theme.of(context).colorScheme.primary.withValues(alpha: .10), blurRadius: 24, offset: const Offset(0, 8))],
                      ),
                      child: widget.child,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'eShokFix v$_appVersion',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _LoginCircuitPainter extends CustomPainter {
  const _LoginCircuitPainter({required this.progress, required this.chipRect});

  final double progress;
  final Rect? chipRect;

  static const Color _trace = Color(0x1D6C4AB6);
  static const Color _glow = Color(0xFF9B79F2);

  @override
  void paint(Canvas canvas, Size size) {
    final chip = chipRect;
    if (chip == null || size.isEmpty) return;

    final insetChip = chip.inflate(5);
    final targets = <Offset>[
      Offset(insetChip.left + insetChip.width * .22, insetChip.top),
      Offset(insetChip.center.dx, insetChip.top),
      Offset(insetChip.right - insetChip.width * .22, insetChip.top),
      Offset(insetChip.right, insetChip.top + insetChip.height * .28),
      Offset(insetChip.right, insetChip.bottom - insetChip.height * .28),
      Offset(insetChip.left + insetChip.width * .22, insetChip.bottom),
      Offset(insetChip.center.dx, insetChip.bottom),
      Offset(insetChip.left, insetChip.top + insetChip.height * .5),
    ];
    final starts = <Offset>[
      Offset(size.width * .08, 0),
      Offset(size.width * .50, 0),
      Offset(size.width * .92, 0),
      Offset(size.width, size.height * .30),
      Offset(size.width, size.height * .76),
      Offset(size.width * .18, size.height),
      Offset(size.width * .76, size.height),
      Offset(0, size.height * .56),
    ];

    final basePaint = Paint()
      ..color = _trace
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final pulsePaint = Paint()
      ..color = _glow
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5);

    for (var i = 0; i < starts.length; i++) {
      final path = _route(starts[i], targets[i], i, size);
      canvas.drawPath(path, basePaint);
      final metric = path.computeMetrics().first;
      final distance = metric.length * progress.clamp(0.0, 1.0);
      if (distance > 0) {
        final pulse = Path()..addPath(metric.extractPath((distance - 34).clamp(0.0, distance), distance), Offset.zero);
        canvas.drawPath(pulse, pulsePaint);
        final point = metric.getTangentForOffset(distance)?.position;
        if (point != null) {
          canvas.drawCircle(point, 2.4, Paint()..color = _glow.withValues(alpha: .75));
        }
      }
    }

    final glowStrength = ((progress - .72) / .28).clamp(0.0, 1.0);
    if (glowStrength > 0) {
      final border = RRect.fromRectAndRadius(chip.inflate(3), const Radius.circular(25));
      canvas.drawRRect(
        border,
        Paint()
          ..color = _glow.withValues(alpha: .22 * glowStrength)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
      );
      canvas.drawRRect(
        border,
        Paint()
          ..color = _glow.withValues(alpha: .72 * glowStrength)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  Path _route(Offset start, Offset end, int index, Size size) {
    final path = Path()..moveTo(start.dx, start.dy);
    final horizontalFirst = index.isEven;
    if (horizontalFirst) {
      final bendX = start.dx + (end.dx - start.dx) * .52;
      path.lineTo(bendX, start.dy);
      path.lineTo(bendX, end.dy);
    } else {
      final bendY = start.dy + (end.dy - start.dy) * .48;
      path.lineTo(start.dx, bendY);
      path.lineTo(end.dx, bendY);
    }
    path.lineTo(end.dx, end.dy);
    return path;
  }

  @override
  bool shouldRepaint(covariant _LoginCircuitPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.chipRect != chipRect;
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(11),
    decoration: BoxDecoration(color: const Color(0xFFFFEEEE), borderRadius: BorderRadius.circular(10)),
    child: Text(message, style: const TextStyle(color: Color(0xFFAA3944), fontSize: 12)),
  );
}


class WaitingForPrimaryAdminPage extends StatefulWidget {
  const WaitingForPrimaryAdminPage({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String? message;
  final Future<void> Function() onRetry;

  @override
  State<WaitingForPrimaryAdminPage> createState() =>
      _WaitingForPrimaryAdminPageState();
}

class _WaitingForPrimaryAdminPageState
    extends State<WaitingForPrimaryAdminPage> {
  bool _busy = false;

  Future<void> _retry() async {
    setState(() => _busy = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _AuthScaffold(
        title: 'Sucursal autorizada',
        subtitle:
            'Este dispositivo utilizará los usuarios de la empresa. No necesitas crear otra cuenta administradora.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.sync_rounded, size: 42, color: eShokPurple),
            const SizedBox(height: 12),
            const Text(
              'Esperando la configuración del teléfono principal',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            const SizedBox(height: 8),
            Text(
              widget.message ??
                  'Cuando el administrador principal cree la cuenta de la empresa, aparecerá aquí automáticamente.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11,
                color: Color(0xFF81778D),
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _busy ? null : _retry,
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Volver a intentar'),
            ),
          ],
        ),
      );
}
