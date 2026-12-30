part of '../app.dart';

class UsersPage extends StatefulWidget {
  const UsersPage({super.key, required this.store, required this.currentUser});
  final LocalStore store;
  final AuthUser currentUser;
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  late final AuthService _auth = AuthService(
    widget.store.db,
    enterpriseIdentity: widget.store.enterpriseIdentity,
  );
  late Future<List<Map<String, Object?>>> _future =
      _canManageUsers ? _auth.users() : Future.value(const <Map<String, Object?>>[]);
  bool _techniciansEnabled = false;
  List<String> _technicians = <String>[];

  @override
  void initState() {
    super.initState();
    _loadTechnicianSettings();
  }

  Future<void> _loadTechnicianSettings() async {
    final license = await MultibranchLicenseService.shared.restore();
    final enabled = license?.syncAuthorized == true &&
        license!.devicesPerBranch > 1 &&
        license.branchLimit <= 1 &&
        license.payload['technicians_enabled'] != false;
    final raw = await widget.store.setting('workshop.technicians', fallback: '[]');
    List<String> names = <String>[];
    try {
      names = (jsonDecode(raw) as List).whereType<String>().toList();
    } catch (_) {}
    if (mounted) setState(() { _techniciansEnabled = enabled; _technicians = names; });
  }

  Future<void> _manageTechnicians() async {
    final controller = TextEditingController();
    final draftTechnicians = List<String>.from(_technicians);
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Técnicos del taller'),
        content: SizedBox(width: double.maxFinite, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: controller, textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: 'Nombre del técnico',
                suffixIcon: IconButton(icon: const Icon(Icons.add), onPressed: () {
                  final value = controller.text.trim();
                  if (value.isNotEmpty && !draftTechnicians.contains(value)) {
                    setDialog(() => draftTechnicians.add(value));
                    controller.clear();
                  }
                })),
              onSubmitted: (value) {
                final name = value.trim();
                if (name.isNotEmpty && !draftTechnicians.contains(name)) {
                  setDialog(() => draftTechnicians.add(name));
                  controller.clear();
                }
              },
            ),
            const SizedBox(height: 8),
            Flexible(child: ListView(shrinkWrap: true, children: draftTechnicians.map((name) => ListTile(
              dense: true, title: Text(name),
              trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setDialog(() => draftTechnicians.remove(name))),
            )).toList())),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, List<String>.from(draftTechnicians)), child: const Text('Guardar')),
        ],
      )),
    );
    controller.dispose();
    if (result == null) return;
    await widget.store.saveSetting('workshop.technicians', jsonEncode(result));
    if (mounted) setState(() => _technicians = result);
  }

  void _refresh() => setState(() => _future = _auth.users());

  bool get _canManageUsers => _auth.canManageEnterpriseUsers;

  Future<void> _create() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => UserDialog(auth: _auth)),
    );
    if (saved == true && mounted) _refresh();
  }

  Future<void> _changeUser(Map<String, Object?> user, {String? role, bool? active, Set<String>? permissions}) async {
    try {
      await _auth.updateUser(
        id: user['id'] as int,
        displayName: user['display_name'] as String,
        role: role ?? user['role'] as String,
        active: active ?? _num(user['active']) == 1,
        permissions: permissions,
      );
      _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error')),
      );
      }
    }
  }

  Future<void> _editPermissions(Map<String, Object?> user) async {
    if (_num(user['protected_admin']) == 1) return;
    final raw = user['permissions_json'] as String? ?? '[]';
    Set<String> selected = <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) selected = decoded.whereType<String>().toSet();
    } catch (_) {}
    if (selected.isEmpty && user['role'] == 'CAJA') {
      selected = AuthService.rolePermissions['CAJA']!.toSet();
    }
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setModal) => AlertDialog(
        title: Text('Permisos de @${user['username']}'),
        content: SizedBox(
          width: double.maxFinite,
          height: 420,
          child: ListView(children: AuthService.availablePermissions.map((permission) =>
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(_permissionLabel(permission), style: const TextStyle(fontSize: 11)),
              value: selected.contains(permission),
              onChanged: (value) => setModal(() {
                if (value == true) { selected.add(permission); }
                else { selected.remove(permission); }
              }),
            ),
          ).toList()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, selected), child: const Text('Guardar permisos')),
        ],
      )),
    );
    if (result == null) return;
    await _changeUser(user, permissions: result);
  }

  Future<void> _deleteUser(Map<String, Object?> user) async {
    final protectedAdmin = _num(user['protected_admin']) == 1;
    if (protectedAdmin || user['id'] == widget.currentUser.id) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar usuario'),
        content: Text(
          '¿Eliminar la cuenta @${user['username']}? Esta acción no se puede deshacer. Sus sesiones también se cerrarán.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar usuario'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _auth.deleteUser(user['id'] as int);
      if (mounted) {
        _refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Usuario eliminado correctamente.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo eliminar el usuario: $error')),
        );
      }
    }
  }

  Future<void> _resetPassword(Map<String, Object?> user) async {
    final controller = TextEditingController();
    final confirm = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Restablecer contraseña de @${user['username']}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: controller, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], obscureText: true, decoration: const InputDecoration(labelText: 'Nuevo PIN de 6 dígitos')),
          const SizedBox(height: 10),
          TextField(controller: confirm, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], obscureText: true, decoration: const InputDecoration(labelText: 'Confirmar PIN')),
          const SizedBox(height: 8),
          const Text('El PIN debe tener exactamente 6 números.', style: TextStyle(fontSize: 10)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restablecer')),
        ],
      ),
    );
    if (accepted == true) {
      try {
        if (controller.text != confirm.text) throw ArgumentError('Las contraseñas no coinciden.');
        await _auth.resetPassword(user['id'] as int, controller.text);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Contraseña restablecida. Las sesiones anteriores fueron cerradas.')),
        );
        }
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
    controller.dispose();
    confirm.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_canManageUsers) {
      return const PageFrame(child: Center(child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.admin_panel_settings_outlined, color: eShokPurple, size: 42),
          SizedBox(height: 12),
          Text('Usuarios de la empresa', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          SizedBox(height: 8),
          Text('Las cuentas, PIN y permisos se administran desde el teléfono principal. Esta sucursal utiliza el mismo directorio compartido.', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: Color(0xFF81778D), height: 1.45)),
        ]),
      )));
    }
    return PageFrame(child: Column(children: [
    SectionHeading(
      'Usuarios y permisos',
      subtitle: 'Usuarios compartidos por toda la empresa',
      trailing: _canManageUsers
          ? Wrap(spacing: 6, children: [
              if (_techniciansEnabled)
                OutlinedButton.icon(onPressed: _manageTechnicians, icon: const Icon(Icons.engineering_outlined, size: 16), label: const Text('Técnicos')),
              FilledButton.tonalIcon(onPressed: _create, icon: const Icon(Icons.person_add_alt, size: 17), label: const Text('Nuevo')),
            ])
          : const Text('Administración en el teléfono principal', style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
    ),
    const SizedBox(height: 12),
    Expanded(child: FutureBuilder<List<Map<String, Object?>>>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return Center(child: Text('No se pudieron cargar los usuarios: ${snap.error}'));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        return ListView(children: snap.data!.map((user) {
          final isCurrentUser = user['id'] == widget.currentUser.id;
          return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: GlassCard(child: Column(children: [
            Row(children: [
              const Icon(Icons.account_circle_outlined, color: eShokPurple, size: 28),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_str(user['display_name']), style: const TextStyle(fontWeight: FontWeight.w800)),
                Text('@${_str(user['username'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ])),
              Switch(value: _num(user['active']) == 1, onChanged: (isCurrentUser || _num(user['protected_admin']) == 1) ? null : (value) => _changeUser(user, active: value)),
            ]),
            Row(children: [
              const Text('Rol', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
              const SizedBox(width: 10),
              Expanded(child: DropdownButton<String>(
                isExpanded: true,
                value: _str(user['role']),
                items: (user['role'] == 'ADMIN' ? const [DropdownMenuItem(value: 'ADMIN', child: Text('ADMINISTRADOR'))] : const [DropdownMenuItem(value: 'PERSONALIZADO', child: Text('Personalizado')), DropdownMenuItem(value: 'CAJA', child: Text('CAJA'))]),
                onChanged: (isCurrentUser || _num(user['protected_admin']) == 1) ? null : (role) { if (role != null) _changeUser(user, role: role); },
              )),
              if (_num(user['protected_admin']) != 1)
                IconButton(tooltip: 'Configurar permisos', onPressed: () => _editPermissions(user), icon: const Icon(Icons.tune, color: eShokPurple)),
              IconButton(tooltip: 'Restablecer contraseña', onPressed: isCurrentUser ? null : () => _resetPassword(user), icon: const Icon(Icons.password_outlined, color: eShokPurple)),
              if (_num(user['protected_admin']) != 1 && !isCurrentUser)
                IconButton(
                  tooltip: 'Eliminar usuario',
                  onPressed: () => _deleteUser(user),
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFB65E69)),
                ),
            ]),
            Align(alignment: Alignment.centerLeft, child: Text(
              user['last_login_at'] == null ? 'Sin inicio de sesión registrado' : 'Último acceso: ${_date(user['last_login_at'])}',
              style: const TextStyle(fontSize: 9, color: Color(0xFF968DA0)),
            )),
          ])),
        );
        }).toList());
      },
    )),
  ]));
  }
}

const Map<String, String> _permissionLabels = {"dashboard.view":"Ver inicio","clients.view":"Ver clientes","clients.manage":"Registrar y editar clientes","clients.delete":"Eliminar clientes","orders.view":"Ver órdenes","orders.manage":"Registrar y editar órdenes","orders.authorize":"Autorizar trabajos adicionales","orders.cancel":"Cancelar órdenes","orders.pay":"Registrar anticipos y cobros","orders.payments.view":"Consultar pagos","inventory.view":"Ver inventario","inventory.manage":"Administrar inventario","inventory.cost.view":"Ver costos de inventario","sales.view":"Ver ventas","sales.manage":"Registrar y administrar ventas","cash.view":"Consultar caja","cash.manage":"Administrar caja y movimientos","purchases.view":"Ver proveedores y compras","purchases.manage":"Administrar proveedores y compras","warranties.view":"Consultar garantías","reports.view":"Ver reportes generales","reports.overview.view":"Reporte: resumen general","reports.orders.view":"Reporte: órdenes y servicios","reports.sales.view":"Reporte: ventas","reports.finance.view":"Reporte: finanzas y caja","reports.inventory.view":"Reporte: inventario","reports.customers.view":"Reporte: clientes y garantías","reports.export":"Exportar reportes","settings.read":"Consultar configuración","settings.view":"Ver configuración","settings.manage":"Modificar configuración","users.manage":"Administrar usuarios y permisos"};
String _permissionLabel(String key) => _permissionLabels[key] ?? key;
String _permissionGroup(String key) {
  if (key.startsWith('dashboard.')) return 'Inicio';
  if (key.startsWith('clients.')) return 'Clientes';
  if (key.startsWith('orders.')) return 'Órdenes y servicios';
  if (key.startsWith('inventory.')) return 'Inventario';
  if (key.startsWith('sales.')) return 'Ventas';
  if (key.startsWith('cash.')) return 'Caja y finanzas';
  if (key.startsWith('purchases.')) return 'Proveedores y compras';
  if (key.startsWith('warranties.')) return 'Garantías';
  if (key.startsWith('reports.')) return 'Reportes';
  if (key.startsWith('settings.')) return 'Configuración';
  if (key.startsWith('users.')) return 'Usuarios';
  return 'Otros';
}

class UserDialog extends StatefulWidget {
  const UserDialog({super.key, required this.auth});
  final AuthService auth;
  @override
  State<UserDialog> createState() => _UserDialogState();
}

class _UserDialogState extends State<UserDialog> {
  static const _permissionGroups = <String>['Inicio','Clientes','Órdenes y servicios','Inventario','Ventas','Caja y finanzas','Proveedores y compras','Garantías','Reportes','Configuración','Usuarios'];
  final username = TextEditingController();
  final name = TextEditingController();
  final password = TextEditingController();
  String role = 'PERSONALIZADO';
  final Set<String> permissions = <String>{'dashboard.view', 'orders.view', 'clients.view'};
  bool busy = false;

  @override
  void dispose() {
    username.dispose();
    name.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      await widget.auth.createUser(
        username: username.text,
        displayName: name.text,
        role: role,
        password: password.text,
        permissions: role == 'PERSONALIZADO' ? permissions : null,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Nuevo usuario'),
      leading: IconButton(onPressed: busy ? null : () => Navigator.pop(context, false), icon: const Icon(Icons.arrow_back)),
    ),
    body: SafeArea(child: Column(children: [
      Expanded(child: Form(child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Datos de acceso', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 12),
            _field(username, 'Usuario', required: true),
            const SizedBox(height: 10),
            _field(name, 'Nombre visible', required: true),
            const SizedBox(height: 10),
            TextField(controller: password, keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              obscureText: true, decoration: const InputDecoration(labelText: 'PIN inicial de 6 dígitos')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: role,
              decoration: const InputDecoration(labelText: 'Rol'),
              items: const [
                DropdownMenuItem(value: 'PERSONALIZADO', child: Text('Personalizado')),
                DropdownMenuItem(value: 'CAJA', child: Text('CAJA')),
              ],
              onChanged: (v) => setState(() => role = v ?? role),
            ),
            const SizedBox(height: 8),
            const Text('El PIN debe tener exactamente 6 números.', style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
          ])),
          if (role == 'PERSONALIZADO') ...[
            const SizedBox(height: 12),
            GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Permisos iniciales', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 5),
              const Text('Selecciona únicamente las funciones que podrá utilizar esta cuenta.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
              ..._permissionGroups.map((group) {
                final items = AuthService.availablePermissions.where((permission) => _permissionGroup(permission) == group).toList();
                if (items.isEmpty) return const SizedBox.shrink();
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const SizedBox(height: 9),
                  Text(group, style: const TextStyle(fontWeight: FontWeight.w800, color: eShokPurple)),
                  ...items.map((permission) => CheckboxListTile(
                    dense: true, contentPadding: EdgeInsets.zero,
                    title: Text(_permissionLabel(permission), style: const TextStyle(fontSize: 12)),
                    value: permissions.contains(permission),
                    onChanged: (checked) => setState(() {
                      if (checked == true) { permissions.add(permission); }
                      else { permissions.remove(permission); }
                    }),
                  )),
                ]);
              }),
            ])),
          ],
        ],
      ))),
      Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), child: Row(children: [
        Expanded(child: OutlinedButton(onPressed: busy ? null : () => Navigator.pop(context, false), child: const Text('Cancelar'))),
        const SizedBox(width: 10),
        Expanded(flex: 2, child: FilledButton(onPressed: busy ? null : _save,
          child: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('Guardar usuario'))),
      ])),
    ])),
  );
}

class AppUpdatePage extends StatefulWidget {
  const AppUpdatePage({super.key, this.initialRelease});
  final AppUpdateRelease? initialRelease;

  @override
  State<AppUpdatePage> createState() => _AppUpdatePageState();
}

class _AppUpdatePageState extends State<AppUpdatePage> {
  final AppUpdateService _service = AppUpdateService();
  AppUpdateRelease? _release;
  String _status = '';
  String _phase = '';
  bool _busy = false;
  bool _showProgress = false;
  double _downloadProgress = 0;
  int _receivedBytes = 0;
  int _totalBytes = 0;

  int get _percent => (_downloadProgress * 100).round();

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  @override
  void initState() {
    super.initState();
    _release = widget.initialRelease;
    if (_release != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_install());
      });
    }
  }

  Future<void> _check() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _showProgress = true;
      _phase = 'Buscando actualización…';
      _status = 'Consultando la última versión publicada en GitHub.';
    });
    try {
      final release = await _service.latestRelease();
      final installedVersionCode = await _service.installedVersionCode();
      if (!mounted) return;
      final updateAvailable = release != null &&
          release.versionCode > installedVersionCode;
      setState(() {
        _release = updateAvailable ? release : null;
        _showProgress = false;
        _phase = '';
        _status = release == null
            ? 'No hay una versión asignada a este dispositivo.'
            : updateAvailable
                ? 'Versión ${release.version} disponible.'
                : 'Ya tienes la versión más reciente.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _showProgress = false;
        _phase = '';
        _status = 'No se pudo buscar la actualización: $error';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    final release = _release;
    if (release == null || _busy) return;
    setState(() {
      _busy = true;
      _showProgress = true;
      _downloadProgress = 0;
      _receivedBytes = 0;
      _totalBytes = release.assetSize;
      _phase = 'Descargando paquete de actualización';
      _status = 'Conectando con el servidor oficial. No cierres eShokFix.';
    });
    try {
      final apk = await _service.download(
        release,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
            _downloadProgress = total > 0
                ? (received / total).clamp(0.0, 1.0).toDouble()
                : 0.0;
            _phase = 'Descargando paquete de actualización';
            _status = 'Descargando eShokFix…';
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloadProgress = 1;
        _receivedBytes = _totalBytes;
        _phase = 'Descarga verificada · 100%';
        _status = 'APK descargado y verificado. Preparando instalador de Android…';
      });
      final allowed = await _service.canInstallPackages();
      if (!allowed) {
        setState(() {
          _phase = 'Permiso de instalación requerido';
          _status = 'Permite instalar apps de eShokFix y vuelve a tocar Instalar.';
        });
        await ExternalActivitySessionGuard.run(
          () => _service.requestInstallPermission(),
        );
        return;
      }
      setState(() {
        _phase = 'Abriendo instalador de Android';
        _status = 'Descarga completa. Sigue las indicaciones del instalador para actualizar eShokFix.';
      });
      await ExternalActivitySessionGuard.run(() => _service.install(apk));
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = 'No se pudo iniciar la instalación';
        _status = 'Error: ${error.message ?? error.code}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = 'La actualización no pudo completarse';
        _status = 'No se pudo preparar la actualización: $error';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 28),
        Center(
          child: Container(
            width: 112,
            height: 112,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFF0E9FC), Color(0xFFE3D7F7)],
              ),
              borderRadius: BorderRadius.circular(32),
              boxShadow: [
                BoxShadow(
                  color: eShokPurple.withValues(alpha: .13),
                  blurRadius: 26,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: const Icon(Icons.system_update_rounded, color: eShokPurple, size: 58),
          ),
        ),
        const SizedBox(height: 30),
        if (_status.isNotEmpty)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: Text(
              _status,
              key: ValueKey(_status),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Color(0xFF716780), height: 1.4),
            ),
          ),
        if (_showProgress) ...[
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(_phase, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface))),
                    if (_phase.startsWith('Descargando') || _phase.startsWith('Descarga'))
                      Text('$_percent%', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: eShokPurple)),
                    if (_phase == 'Buscando actualización…')
                      const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: eShokPurple)),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: LinearProgressIndicator(
                    minHeight: 9,
                    value: _phase == 'Buscando actualización…' ? null : _downloadProgress,
                    backgroundColor: const Color(0xFFE5DDEC),
                    color: eShokPurple,
                  ),
                ),
                if (_totalBytes > 0) ...[
                  const SizedBox(height: 7),
                  Text('${_formatBytes(_receivedBytes)} de ${_formatBytes(_totalBytes)}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 10, color: Color(0xFF81778D), fontWeight: FontWeight.w700)),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _check,
                icon: _busy && _release == null
                    ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh_rounded),
                label: const Text('Buscar'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: eShokPurple,
                  side: const BorderSide(color: Color(0xFFCBB9E8)),
                  minimumSize: const Size.fromHeight(54),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _release == null || _busy ? null : _install,
                icon: _busy
                    ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.download_rounded),
                label: const Text('Instalar'),
                style: FilledButton.styleFrom(
                  backgroundColor: eShokPurple,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFFE3DFE9),
                  disabledForegroundColor: const Color(0xFF9991A4),
                  minimumSize: const Size.fromHeight(54),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
class SettingsPage extends StatefulWidget { const SettingsPage({super.key, required this.store, required this.open, required this.onReplayTutorial}); final LocalStore store; final ValueChanged<String> open; final VoidCallback onReplayTutorial; @override State<SettingsPage> createState() => _SettingsPageState(); }
class _SettingsPageState extends State<SettingsPage> {
  final shop = TextEditingController();
  final businessPhone = TextEditingController();
  final businessWhatsapp = TextEditingController();
  final businessFacebook = TextEditingController();
  final businessAddress = TextEditingController();
  final usdExchangeRate = TextEditingController();
  bool loaded = false;
  bool acceptUsdCash = false;
  bool chargeUnrepairableDiagnostic = false;
  final unrepairableDiagnosticPrice = TextEditingController(text: '0');
  late Future<Map<String, int>> _demoCounts;

  @override
  void initState() {
    super.initState();
    _demoCounts = widget.store.demoDataCounts();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!loaded) _load();
  }

  Future<void> _load() async {
    shop.text = await widget.store.setting('shop_name', fallback: '');
    businessPhone.text = await widget.store.setting('business.phone');
    businessWhatsapp.text = await widget.store.setting('business.whatsapp');
    businessFacebook.text = await widget.store.setting('business.facebook');
    businessAddress.text = await widget.store.setting('business.address');
    usdExchangeRate.text = await widget.store.setting('pos.usd_exchange_rate', fallback: '');
    acceptUsdCash = await widget.store.setting('pos.accept_usd_cash', fallback: '0') == '1';
    chargeUnrepairableDiagnostic = await widget.store.setting('orders.unrepairable_diagnostic_charge_enabled', fallback: '0') == '1';
    unrepairableDiagnosticPrice.text = await widget.store.setting('orders.unrepairable_diagnostic_charge', fallback: '0');
    if (mounted) setState(() => loaded = true);
  }

  Future<void> _createBackup() async {
    try {
      final uri = await ExternalActivitySessionGuard.run(
        () => widget.store.exportBackup(),
      );
      if (uri == null) return;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copia de seguridad guardada en la ubicación elegida.')),
      );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo crear la copia: $error')),
      );
      }
    }
  }

  Future<void> _restoreBackup() async {
    final path = await ExternalActivitySessionGuard.run(
      () => DatabaseBackupService().pickDatabaseBackup(),
    );
    if (path == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restaurar copia de seguridad'),
        content: const Text(
          'La base de datos actual será reemplazada por la copia seleccionada. '
          'Crea una copia de la base actual antes de continuar. La aplicación se cerrará al terminar.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reemplazar datos'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.store.restoreBackup(path);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Copia restaurada. Abre de nuevo eShokFix para cargar los datos.')),
        );
      }
      await SystemNavigator.pop();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo restaurar la copia: $error')),
      );
      }
    }
  }

  Future<void> _removeDemoData() async {
    final counts = await widget.store.demoDataCounts();
    if (!mounted) return;
    final total = counts.values.fold<int>(0, (sum, value) => sum + value);
    if (total == 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No quedan registros de demostración por retirar.')),
      );
      }
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Retirar datos de demostración'),
        content: Text(
          'Se retirarán ${counts['clients']} clientes, ${counts['orders']} órdenes y ${counts['items']} artículos marcados como demo. Los registros reales vinculados se conservarán. Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Retirar datos demo'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await widget.store.removeDemoData();
      if (!mounted) return;
      setState(() => _demoCounts = widget.store.demoDataCounts());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Datos de demostración retirados. Tus registros reales se conservaron.')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudieron retirar los datos demo: $e')),
      );
      }
    }
  }

  @override
  void dispose() {
    shop.dispose();
    businessPhone.dispose();
    businessWhatsapp.dispose();
    businessFacebook.dispose();
    businessAddress.dispose();
    usdExchangeRate.dispose();
    unrepairableDiagnosticPrice.dispose();
    super.dispose();
  }

  void _openSection(String title, Widget child) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _SettingsDetailPage(title: title, child: child),
      ),
    );
  }

  Widget _shopSettings() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SectionHeading(
        'Identidad del negocio',
        subtitle: 'Estos datos aparecerán en los tickets de reparación y de venta.',
      ),
      const SizedBox(height: 12),
      TextField(
        controller: shop,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(
          labelText: 'Nombre de la empresa o negocio',
          prefixIcon: Icon(Icons.storefront_outlined),
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: businessPhone,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(
          labelText: 'Número telefónico',
          prefixIcon: Icon(Icons.phone_outlined),
          hintText: 'Ej. 899 123 4567',
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: businessWhatsapp,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(
          labelText: 'Número de WhatsApp',
          prefixIcon: Icon(Icons.chat_outlined),
          hintText: 'Puede ser distinto al teléfono',
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: businessFacebook,
        keyboardType: TextInputType.url,
        decoration: const InputDecoration(
          labelText: 'Página de Facebook (opcional)',
          prefixIcon: Icon(Icons.public_outlined),
          hintText: 'facebook.com/tu.negocio',
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: businessAddress,
        minLines: 2,
        maxLines: 3,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Dirección del negocio',
          prefixIcon: Icon(Icons.location_on_outlined),
          alignLabelWithHint: true,
          hintText: 'Calle, número, colonia, ciudad y código postal',
        ),
      ),
      const SizedBox(height: 14),
      FilledButton.icon(
        onPressed: loaded ? () async {
          final name = shop.text.trim();
          if (name.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('El nombre del negocio es obligatorio.'),
            ));
            return;
          }

          final messenger = ScaffoldMessenger.of(context);
          await widget.store.saveSettings({
            'shop_name': name,
            'business.phone': businessPhone.text.trim(),
            'business.whatsapp': businessWhatsapp.text.trim(),
            'business.facebook': businessFacebook.text.trim(),
            'business.address': businessAddress.text.trim(),
          });

          if (!mounted) return;
          messenger.showSnackBar(const SnackBar(
            content: Text('Datos del negocio guardados correctamente.'),
          ));
        } : null,
        icon: const Icon(Icons.save_outlined),
        label: const Text('Guardar datos del negocio'),
      ),
    ],
  );

  Widget _currencySettings() => StatefulBuilder(
    builder: (context, setCurrencyState) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Aceptar dólares en caja', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
          subtitle: const Text('Muestra la opción Dólares USD al cobrar en efectivo.',
            style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
          value: acceptUsdCash,
          onChanged: (value) => setCurrencyState(() => acceptUsdCash = value),
        ),
        if (acceptUsdCash) ...[
          const SizedBox(height: 10),
          TextField(
            controller: usdExchangeRate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Tipo de cambio (MXN por USD)',
              prefixText: r'$ ',
              helperText: 'Ejemplo: 18.50 significa que 1 dólar equivale a 18.50 pesos.',
            ),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: loaded ? () async {
            final text = usdExchangeRate.text.trim().replaceAll(',', '.');
            final rate = text.isEmpty ? null : double.tryParse(text);
            if (acceptUsdCash && (rate == null || !rate.isFinite || rate <= 0)) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Ingresa un tipo de cambio válido mayor que cero.'),
              ));
              return;
            }
            final messenger = ScaffoldMessenger.of(context);
            await widget.store.saveSetting('pos.accept_usd_cash', acceptUsdCash ? '1' : '0');
            await widget.store.saveSetting('pos.usd_exchange_rate', rate?.toStringAsFixed(4) ?? '');
            if (!mounted) return;
            messenger.showSnackBar(const SnackBar(
              content: Text('Moneda y tipo de cambio guardados.'),
            ));
          } : null,
          icon: const Icon(Icons.save_outlined),
          label: const Text('Guardar configuración de moneda'),
        ),
      ],
    ),
  );


  Widget _unrepairableDiagnosticSettings() => StatefulBuilder(
    builder: (context, setDiagnosticState) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading('Diagnóstico no reparable', subtitle: 'Define si se cobra la revisión cuando el equipo no tiene reparación viable.'),
        const SizedBox(height: 10),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: chargeUnrepairableDiagnostic,
          title: const Text('Cobrar diagnóstico', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
          subtitle: const Text('Si se desactiva, el equipo se entrega sin generar ningún cobro.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
          onChanged: (value) => setDiagnosticState(() => chargeUnrepairableDiagnostic = value),
        ),
        if (chargeUnrepairableDiagnostic) ...[
          const SizedBox(height: 8),
          TextField(
            controller: unrepairableDiagnosticPrice,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Precio del diagnóstico', prefixText: r'$ ', helperText: 'Importe libre en pesos mexicanos.'),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () async {
            final price = double.tryParse(unrepairableDiagnosticPrice.text.trim().replaceAll(',', '.'));
            if (chargeUnrepairableDiagnostic && (price == null || !price.isFinite || price < 0)) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ingresa un precio válido, igual o mayor a cero.')));
              return;
            }
            await widget.store.saveSettings({
              'orders.unrepairable_diagnostic_charge_enabled': chargeUnrepairableDiagnostic ? '1' : '0',
              'orders.unrepairable_diagnostic_charge': (price ?? 0).toStringAsFixed(2),
            });
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Configuración de diagnóstico guardada.')));
          },
          icon: const Icon(Icons.save_outlined),
          label: const Text('Guardar configuración'),
        ),
      ],
    ),
  );

  Widget _themeSettings() => ValueListenableBuilder<String>(
    valueListenable: eShokThemePreference,
    builder: (context, selectedMode, _) => ValueListenableBuilder<String>(
      valueListenable: eShokColorThemePreference,
      builder: (context, selectedColor, _) {
        final dark = selectedMode == 'dark';
        final palette = eShokThemePalettes[selectedColor] ?? eShokThemePalettes['purple']!;
        final scheme = Theme.of(context).colorScheme;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeading(
              'Apariencia de eShokFix',
              subtitle: 'Elige una identidad de color o utiliza el tema oscuro independiente.',
            ),
            const SizedBox(height: 14),
            Material(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () async {
                  eShokThemePreference.value = 'dark';
                  await widget.store.saveSetting('appearance.theme', 'dark');
                },
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: dark ? scheme.primary : scheme.outlineVariant,
                      width: dark ? 2 : 1,
                    ),
                  ),
                  child: Row(children: [
                    Container(
                      width: 52, height: 52,
                      decoration: BoxDecoration(
                        color: const Color(0xFF211E29),
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(color: const Color(0xFF45404F)),
                      ),
                      child: const Icon(Icons.dark_mode_rounded, color: Color(0xFFCBB9E8), size: 27),
                    ),
                    const SizedBox(width: 13),
                    const Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Tema oscuro', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                        SizedBox(height: 3),
                        Text('Una apariencia propia, con superficies profundas y acento violeta.',
                          style: TextStyle(fontSize: 11, height: 1.35)),
                      ],
                    )),
                    if (dark) Icon(Icons.check_circle, color: scheme.primary),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(children: [
              const Expanded(child: Text('TEMAS DE COLOR',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: .9))),
              Text('Solo modo claro', style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
            ]),
            const SizedBox(height: 9),
            IgnorePointer(
              ignoring: dark,
              child: Opacity(
                opacity: dark ? .48 : 1,
                child: Wrap(
                  spacing: 9,
                  runSpacing: 9,
                  children: eShokThemePalettes.entries.map((entry) {
                    final item = entry.value;
                    final selected = !dark && selectedColor == entry.key;
                    return SizedBox(
                      width: 142,
                      child: Material(
                        color: scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(15),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(15),
                          onTap: () async {
                            eShokColorThemePreference.value = entry.key;
                            if (eShokThemePreference.value == 'dark') {
                              eShokThemePreference.value = 'light';
                              await widget.store.saveSetting('appearance.theme', 'light');
                            }
                            await widget.store.saveSetting('appearance.color_theme', entry.key);
                          },
                          child: Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(15),
                              border: Border.all(
                                color: selected ? item.primary : scheme.outlineVariant,
                                width: selected ? 2 : 1,
                              ),
                            ),
                            child: Row(children: [
                              Container(
                                width: 27, height: 27,
                                decoration: BoxDecoration(
                                  color: item.primary,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: item.light, width: 4),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(item.name,
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                                  color: scheme.onSurface))),
                              if (selected) Icon(Icons.check_circle, color: item.primary, size: 17),
                            ]),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Material(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Icon(dark ? Icons.nightlight_round : Icons.palette_outlined,
                    color: dark ? const Color(0xFFCBB9E8) : palette.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(dark ? 'Tema oscuro activo' : '${palette.name} activo',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                    Text(dark ? 'Los colores claros quedan guardados para cuando regreses al modo claro.'
                      : 'Puedes cambiar de identidad sin alterar el modo oscuro.',
                      style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
                  ])),
                ]),
              ),
            ),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: OutlinedButton.icon(
                onPressed: selectedMode == 'light' ? null : () async {
                  eShokThemePreference.value = 'light';
                  await widget.store.saveSetting('appearance.theme', 'light');
                },
                icon: const Icon(Icons.light_mode_outlined),
                label: const Text('Tema claro'),
              )),
              const SizedBox(width: 9),
              Expanded(child: OutlinedButton.icon(
                onPressed: selectedMode == 'system' ? null : () async {
                  eShokThemePreference.value = 'system';
                  await widget.store.saveSetting('appearance.theme', 'system');
                },
                icon: const Icon(Icons.brightness_auto_outlined),
                label: const Text('Sistema'),
              )),
            ]),
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) => PageFrame(child: ListView(children: [
    const SectionHeading('Configuración', subtitle: 'Identidad y reglas generales'),
    const SizedBox(height: 13),
    _settingsRow(context, Icons.system_update_alt, 'Actualizar aplicación', 'Buscar e instalar versiones nuevas', () {
      _openSection('Actualizar eShokFix', const AppUpdatePage());
    }),
    _settingsRow(context, Icons.palette_outlined, 'Temas', 'Modo claro, oscuro y apariencia del sistema', () {
      _openSection('Temas', _themeSettings());
    }),
    _settingsRow(context, Icons.school_outlined, 'Tutorial de inicio', 'Activar, desactivar o repetir el recorrido guiado', () {
      _openSection('Tutorial de inicio', TutorialSettingsSection(store: widget.store, onReplay: widget.onReplayTutorial));
    }),
    _settingsRow(context, Icons.storefront_outlined, 'Datos del taller', 'Nombre, teléfonos, Facebook y dirección', () {
      _openSection('Datos del taller', _shopSettings());
    }),
    _settingsRow(context, Icons.medical_services_outlined, 'Diagnóstico no reparable', 'Configurar si se cobra y cuánto cuesta el diagnóstico', () {
      _openSection('Diagnóstico no reparable', _unrepairableDiagnosticSettings());
    }),
    _settingsRow(context, Icons.handyman_outlined, 'Servicios', 'Catálogo y reglas de cobro por servicio', () {
      _openSection('Servicios', ServiceCatalogSettings(store: widget.store));
    }),
    _settingsRow(context, Icons.verified_user_outlined, 'Garantías', 'Crear tipos, cobertura, vigencia y procedimiento de garantía', () {
      _openSection('Garantías', WarrantySettingsSection(store: widget.store));
    }),
    _settingsRow(context, Icons.currency_exchange, 'Moneda y tipo de cambio', 'Aceptar USD y configurar equivalencia', () {
      _openSection('Moneda y tipo de cambio', _currencySettings());
    }),
    _settingsRow(context, Icons.sell_outlined, 'Precios de mayoreo', 'Descuentos por unidad y porcentaje', () {
      _openSection('Precios de mayoreo', WholesaleDiscountSettingsSection(store: widget.store));
    }),
    _settingsRow(context, Icons.backup_outlined, 'Base de datos y respaldos', 'Crear o restaurar una copia SQLite', () {
      _openSection('Base de datos y respaldos', Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Exporta una copia SQLite a Archivos o restaura una copia previa. Se recomienda respaldar antes de actualizar o limpiar datos.',
          style: TextStyle(fontSize: 11, color: Color(0xFF7E7489), height: 1.4)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(onPressed: _createBackup, icon: const Icon(Icons.backup_outlined), label: const Text('Crear respaldo')),
          OutlinedButton.icon(onPressed: _restoreBackup, icon: const Icon(Icons.settings_backup_restore), label: const Text('Restaurar')),
        ]),
      ]));
    }),
    _settingsRow(context, Icons.cleaning_services_outlined, 'Datos de demostración', 'Consultar y retirar registros ficticios', () {
      _openSection('Datos de demostración', Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Retira los registros ficticios antes de empezar a operar con clientes reales.',
          style: TextStyle(fontSize: 11, color: Color(0xFF7E7489), height: 1.4)),
        const SizedBox(height: 10),
        FutureBuilder<Map<String, int>>(future: _demoCounts, builder: (context, snap) {
          if (snap.hasError) return Text('No se pudieron consultar los datos: ${snap.error}');
          if (!snap.hasData) return const LinearProgressIndicator();
          final data = snap.data!;
          return Text('Clientes: ${data['clients']}  ·  Órdenes: ${data['orders']}  ·  Artículos: ${data['items']}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800));
        }),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: _removeDemoData,
          icon: const Icon(Icons.cleaning_services_outlined), label: const Text('Retirar datos de demostración')),
      ]));
    }),
    _settingsRow(context, Icons.people_outline, 'Usuarios y roles', 'Catálogo local de perfiles', () => widget.open('usuarios')),
    _settingsRow(context, Icons.print_outlined, 'Impresoras y tickets', 'Configurar impresora, papel térmico y diseño de comprobantes', () {
      _openSection('Impresoras y tickets', PrinterTicketSettingsPage(store: widget.store));
    }),
    _settingsRow(context, Icons.chat_outlined, 'Conectividad de WhatsApp', 'Activar o desactivar el envío de tickets de servicio', () {
      _openSection('Conectividad de WhatsApp', WhatsAppTicketConnectivitySettings(store: widget.store));
    }),
    _settingsRow(context, Icons.notifications_active_outlined, 'Eventos de WhatsApp', 'Solo recepción, listo y entrega', () => widget.open('whatsapp')),
    _settingsRow(context, Icons.vpn_key_outlined, 'Mi licencia', 'Clave, vigencia, dispositivo y recuperación', () => widget.open('licencias')),
    _settingsRow(context, Icons.policy_outlined, 'Política de comunicación', 'Reglas de mensajes automáticos', () => widget.open('politica')),
    _settingsRow(context, Icons.hub_outlined, 'Interconexión multisucursal', 'Conectar otro teléfono y transferir una copia del taller', () => widget.open('multisucursal')),
  ]));

}


class TutorialSettingsSection extends StatefulWidget {
  const TutorialSettingsSection({super.key, required this.store, required this.onReplay});
  final LocalStore store;
  final VoidCallback onReplay;
  @override
  State<TutorialSettingsSection> createState() => _TutorialSettingsSectionState();
}

class _TutorialSettingsSectionState extends State<TutorialSettingsSection> {
  bool _enabled = true;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final value = await widget.store.setting('tutorial.enabled', fallback: '1');
    if (mounted) setState(() { _enabled = value == '1'; _loaded = true; });
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => _enabled = value);
    await widget.store.saveSetting('tutorial.enabled', value ? '1' : '0');
    if (value) await widget.store.saveSetting('tutorial.completed', '0');
  }

  Future<void> _replay() async {
    await widget.store.saveSetting('tutorial.completed', '0');
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onReplay();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        value: _enabled,
        onChanged: _loaded ? _setEnabled : null,
        title: const Text('Mostrar tutorial al iniciar por primera vez', style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: const Text('Puedes desactivarlo cuando quieras. Si lo vuelves a activar y aún no se ha completado, aparecerá al entrar.', style: TextStyle(fontSize: 11)),
      ),
      const SizedBox(height: 12),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: _loaded ? _replay : null,
          icon: const Icon(Icons.replay_rounded),
          label: const Text('Repetir tutorial ahora'),
        ),
      ),
    ],
  );
}

class PrinterTicketSettingsPage extends StatefulWidget {
  const PrinterTicketSettingsPage({super.key, required this.store});
  final LocalStore store;
  @override
  State<PrinterTicketSettingsPage> createState() => _PrinterTicketSettingsPageState();
}

class _PrinterTicketSettingsPageState extends State<PrinterTicketSettingsPage> {
  String paper = '80';
  String alignment = 'center';
  bool showLogo = true;
  bool showBusinessPhone = true;
  bool showAddress = true;
  bool showClient = true;
  bool showDevice = true;
  bool showService = true;
  bool showAmounts = true;
  bool showPayments = true;
  bool showWarranty = true;
  bool showQr = true;
  bool showFooter = true;
  bool compact = false;
  bool loaded = false;
  bool busy = false;
  bool printerScanBusy = false;
  bool bridgeBusy = false;
  final Map<String, String> _printRoutes = {'pos':'system','service':'system','labels':'system','quote':'system','documents':'system'};
  final Map<String, TextEditingController> _tcpHosts = {
    'pos': TextEditingController(), 'service': TextEditingController(), 'labels': TextEditingController(), 'quote': TextEditingController(), 'documents': TextEditingController(),
  };
  final Map<String, TextEditingController> _tcpPorts = {
    'pos': TextEditingController(text: '9100'), 'service': TextEditingController(text: '9100'), 'labels': TextEditingController(text: '9100'), 'quote': TextEditingController(text: '9100'), 'documents': TextEditingController(text: '9100'),
  };
  final Map<String, String> _bluetoothMacs = {'pos':'','service':'','labels':'','quote':'','documents':''};
  final Map<String, String> _bluetoothNames = {'pos':'','service':'','labels':'','quote':'','documents':''};
  final Map<String, String> _directWidths = {'pos':'80','service':'80','labels':'58','quote':'80','documents':'80'};
  final Map<String, String> _bridgeWidths = {'pos':'80','service':'80','labels':'58','quote':'a4','documents':'a4'};
  List<String> bridgePrinters = <String>[];
  Map<String, String> bridgeAssignments = <String, String>{'pos': '', 'service': '', 'labels': '', 'quote': '', 'documents': ''};
  String activePanel = 'printers';
  String activeConnectionPanel = 'bluetooth';
  String selectedDestination = 'pos';
  static const List<String> _printDestinations = ['pos','service','labels','quote','documents'];
  String activeTicket = 'service';
  String serviceFormat = 'thermal';
  String posPrinterUrl = '';
  String posPrinterName = '';
  String servicePrinterUrl = '';
  String servicePrinterName = '';
  List<Printer> availablePrinters = <Printer>[];
  String ticketPrinterUrl = '';
  String ticketPrinterName = '';
  String labelPrinterUrl = '';
  String labelPrinterName = '';
  String labelPaper = '40x30';
  String labelDensity = 'medium';
  bool labelShowClient = true;
  bool labelShowService = true;
  String previewWarrantyName = 'Garantía del local';
  int previewWarrantyDays = 0;
  String previewWarrantyCoverage = '';
  String previewWarrantyClaim = '';
  String previewWarrantyResolution = '';
  String previewWarrantyConditions = '';
  final footer = TextEditingController(text: 'Gracias por tu preferencia');
  final businessName = TextEditingController();
  final businessAddress = TextEditingController();
  final businessPhone = TextEditingController();
  final ticketHeading = TextEditingController(text: 'COMPROBANTE DE SERVICIO');
  final posHeading = TextEditingController(text: 'Ticket de venta');
  final bridgeUrl = TextEditingController();
  final bridgeToken = TextEditingController();
  final bridgeAdminToken = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    footer.dispose();
    businessName.dispose();
    businessAddress.dispose();
    businessPhone.dispose();
    ticketHeading.dispose();
    posHeading.dispose();
    bridgeUrl.dispose();
    bridgeToken.dispose();
    bridgeAdminToken.dispose();
    for (final controller in _tcpHosts.values) { controller.dispose(); }
    for (final controller in _tcpPorts.values) { controller.dispose(); }
    super.dispose();
  }

  Future<void> _load() async {
    final warrantyRaw = await widget.store.setting('warranty.types', fallback: '[]');
    final values = await Future.wait<String>([
      widget.store.setting('shop_name', fallback: ''),
      widget.store.setting('business.address'),
      widget.store.setting('business.phone'),
      widget.store.setting('print.ticket_heading', fallback: 'COMPROBANTE DE SERVICIO'),
      widget.store.setting('print.paper_width', fallback: '80'),
      widget.store.setting('print.alignment', fallback: 'center'),
      widget.store.setting('print.show_logo', fallback: '1'),
      widget.store.setting('print.show_phone', fallback: '1'),
      widget.store.setting('print.show_address', fallback: '1'),
      widget.store.setting('print.show_client', fallback: '1'),
      widget.store.setting('print.show_device', fallback: '1'),
      widget.store.setting('print.show_service', fallback: '1'),
      widget.store.setting('print.show_amounts', fallback: '1'),
      widget.store.setting('print.show_payments', fallback: '1'),
      widget.store.setting('print.show_warranty', fallback: '1'),
      widget.store.setting('print.show_qr', fallback: '1'),
      widget.store.setting('print.show_footer', fallback: '1'),
      widget.store.setting('print.compact', fallback: '0'),
      widget.store.setting('print.footer', fallback: 'Gracias por tu preferencia'),
      widget.store.setting('print.ticket_printer_url'),
      widget.store.setting('print.ticket_printer_name'),
      widget.store.setting('print.label_printer_url'),
      widget.store.setting('print.label_printer_name'),
      widget.store.setting('print.label_paper', fallback: '40x30'),
      widget.store.setting('print.label_density', fallback: 'medium'),
      widget.store.setting('print.label_show_client', fallback: '1'),
      widget.store.setting('print.label_show_service', fallback: '1'),
      widget.store.setting('print.pos_heading', fallback: 'Ticket de venta'),
      widget.store.setting('print.pos_printer_url'),
      widget.store.setting('print.pos_printer_name'),
      widget.store.setting('print.service_printer_url'),
      widget.store.setting('print.service_printer_name'),
      widget.store.setting('print.service_format', fallback: 'thermal'),
      widget.store.setting('print.bridge_url'),
    ]);
    final savedBridgeToken = await appSecureStorage.read(key: 'eshokfix.printer_bridge.token') ?? '';
    final routeValues = await Future.wait<String>([
      for (final key in _printDestinations) widget.store.setting('print.route.$key', fallback: 'system'),
      for (final key in _printDestinations) widget.store.setting('print.tcp.$key.host'),
      for (final key in _printDestinations) widget.store.setting('print.tcp.$key.port', fallback: '9100'),
      for (final key in _printDestinations) widget.store.setting('print.bluetooth.$key.mac'),
      for (final key in _printDestinations) widget.store.setting('print.bluetooth.$key.name'),
      for (final key in _printDestinations) widget.store.setting('print.bluetooth.$key.width', fallback: key == 'labels' ? '58' : '80'),
      for (final key in _printDestinations) widget.store.setting('print.tcp.$key.width', fallback: key == 'labels' ? '58' : '80'),
      for (final key in _printDestinations) widget.store.setting('print.bridge.$key.width', fallback: key == 'quote' || key == 'documents' ? 'a4' : key == 'labels' ? '58' : '80'),
    ]);
    Map<String, Object?>? activeWarranty;
    try {
      final decoded = jsonDecode(warrantyRaw);
      if (decoded is List) {
        final types = decoded.whereType<Map>().map((e) => Map<String, Object?>.from(e)).toList();
        activeWarranty = types.cast<Map<String, Object?>?>().firstWhere(
          (type) => type != null && (type['active'] == true || type['is_default'] == true),
          orElse: () => types.isNotEmpty ? types.first : null,
        );
      }
    } catch (_) {}
    final savedBridgeAdminToken = await appSecureStorage.read(key: 'eshokfix.printer_bridge.admin_token') ?? '';
    if (!mounted) return;
    setState(() {
      if (activeWarranty != null) {
        previewWarrantyName = _str(activeWarranty['name'], 'Garantía del local');
        previewWarrantyDays = _num(activeWarranty['days']).round();
        previewWarrantyCoverage = _str(activeWarranty['coverage']);
        previewWarrantyClaim = _str(activeWarranty['claim_process']);
        previewWarrantyResolution = _str(activeWarranty['resolution']);
        previewWarrantyConditions = _str(activeWarranty['conditions']);
      }
      businessName.text = values[0];
      businessAddress.text = values[1];
      businessPhone.text = values[2];
      ticketHeading.text = values[3];
      paper = values[4] == '58' ? '58' : '80';
      alignment = values[5] == 'left' ? 'left' : 'center';
      showLogo = values[6] == '1';
      showBusinessPhone = values[7] == '1';
      showAddress = values[8] == '1';
      showClient = values[9] == '1';
      showDevice = values[10] == '1';
      showService = values[11] == '1';
      showAmounts = values[12] == '1';
      showPayments = values[13] == '1';
      showWarranty = values[14] == '1';
      showQr = values[15] == '1';
      showFooter = values[16] == '1';
      compact = values[17] == '1';
      footer.text = values[18];
      ticketPrinterUrl = values[19];
      ticketPrinterName = values[20];
      labelPrinterUrl = values[21];
      labelPrinterName = values[22];
      labelPaper = const ['40x30', '50x30', '50x label'].contains(values[23]) ? values[23] : '40x30';
      labelDensity = const ['low', 'medium', 'high'].contains(values[24]) ? values[24] : 'medium';
      labelShowClient = values[25] == '1';
      labelShowService = values[26] == '1';
      posHeading.text = values[27];
      posPrinterUrl = values[28];
      posPrinterName = values[29];
      servicePrinterUrl = values[30];
      servicePrinterName = values[31];
      serviceFormat = values[32] == 'half_letter_landscape' ? 'half_letter_landscape' : 'thermal';
      bridgeUrl.text = values[33];
      bridgeToken.text = savedBridgeToken;
      bridgeAdminToken.text = savedBridgeAdminToken;
      for (var i = 0; i < _printDestinations.length; i++) {
        final key = _printDestinations[i];
        _printRoutes[key] = routeValues[i];
        _tcpHosts[key]!.text = routeValues[5+i];
        _tcpPorts[key]!.text = routeValues[10+i];
        _bluetoothMacs[key] = routeValues[15+i];
        _bluetoothNames[key] = routeValues[20+i];
        _directWidths[key] = routeValues[25+i];
        if (routeValues.length > 30+i) _directWidths[key] = routeValues[30+i];
        if (routeValues.length > 35+i) _bridgeWidths[key] = routeValues[35+i];
      }
      loaded = true;
    });
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    await widget.store.saveSettings({
      'shop_name': businessName.text.trim(),
      'business.address': businessAddress.text.trim(),
      'business.phone': businessPhone.text.trim(),
      'print.ticket_heading': ticketHeading.text.trim(),
      'print.pos_heading': posHeading.text.trim(),
      'print.pos_printer_url': posPrinterUrl,
      'print.pos_printer_name': posPrinterName,
      'print.service_printer_url': servicePrinterUrl,
      'print.service_printer_name': servicePrinterName,
      'print.service_format': serviceFormat,
      'print.bridge_url': bridgeUrl.text.trim(),
      for (final key in _printDestinations) 'print.route.$key': _printRoutes[key] ?? 'system',
      for (final key in _printDestinations) 'print.tcp.$key.host': _tcpHosts[key]!.text.trim(),
      for (final key in _printDestinations) 'print.tcp.$key.port': _tcpPorts[key]!.text.trim(),
      for (final key in _printDestinations) 'print.tcp.$key.width': _directWidths[key] ?? '80',
      for (final key in _printDestinations) 'print.bridge.$key.width': _bridgeWidths[key] ?? '80',
      for (final key in _printDestinations) 'print.bluetooth.$key.mac': _bluetoothMacs[key] ?? '',
      for (final key in _printDestinations) 'print.bluetooth.$key.name': _bluetoothNames[key] ?? '',
      for (final key in _printDestinations) 'print.bluetooth.$key.width': _directWidths[key] ?? '80',
      'print.paper_width': paper,
      'print.alignment': alignment,
      'print.show_logo': showLogo ? '1' : '0',
      'print.show_phone': showBusinessPhone ? '1' : '0',
      'print.show_address': showAddress ? '1' : '0',
      'print.show_client': showClient ? '1' : '0',
      'print.show_device': showDevice ? '1' : '0',
      'print.show_service': showService ? '1' : '0',
      'print.show_amounts': showAmounts ? '1' : '0',
      'print.show_payments': showPayments ? '1' : '0',
      'print.show_warranty': showWarranty ? '1' : '0',
      'print.show_qr': showQr ? '1' : '0',
      'print.show_footer': showFooter ? '1' : '0',
      'print.compact': compact ? '1' : '0',
      'print.footer': footer.text.trim(),
      'print.ticket_printer_url': ticketPrinterUrl,
      'print.ticket_printer_name': ticketPrinterName,
      'print.label_printer_url': labelPrinterUrl,
      'print.label_printer_name': labelPrinterName,
      'print.label_paper': labelPaper,
      'print.label_density': labelDensity,
      'print.label_show_client': labelShowClient ? '1' : '0',
      'print.label_show_service': labelShowService ? '1' : '0',
    });
    await appSecureStorage.write(key: 'eshokfix.printer_bridge.token', value: bridgeToken.text.trim());
    await appSecureStorage.write(key: 'eshokfix.printer_bridge.admin_token', value: bridgeAdminToken.text.trim());
    if (!mounted) return;
    messenger.showSnackBar(const SnackBar(content: Text('Configuración de impresión guardada.')));
  }

  Future<void> _connectPrinterBridge() async {
    final url = bridgeUrl.text.trim();
    final token = bridgeToken.text.trim();
    if (url.isEmpty || token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Captura la dirección y el token del puente de impresión.')),
      );
      return;
    }
    setState(() => bridgeBusy = true);
    try {
      final bridge = PrinterBridgeClient(baseUrl: url, token: token, adminToken: bridgeAdminToken.text.trim());
      final results = await Future.wait<Object>([bridge.printers(), bridge.assignments()]);
      await widget.store.saveSettings({'print.bridge_url': url});
      await appSecureStorage.write(key: 'eshokfix.printer_bridge.token', value: token);
      if (!mounted) return;
      setState(() {
        bridgePrinters = results[0] as List<String>;
        bridgeAssignments = <String, String>{'pos':'','service':'','labels':'','quote':'','documents':'', ...Map<String, String>.from(results[1] as Map<String, String>)};
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Puente conectado. ${bridgePrinters.length} impresoras encontradas en la PC.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo conectar con la PC: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => bridgeBusy = false);
    }
  }

  Future<void> _saveBridgeAssignments() async {
    if (bridgePrinters.isEmpty) return;
    setState(() => bridgeBusy = true);
    try {
      await PrinterBridgeClient(baseUrl: bridgeUrl.text.trim(), token: bridgeToken.text.trim(),
        adminToken: bridgeAdminToken.text.trim()).saveAssignments(bridgeAssignments);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Asignaciones guardadas en la PC.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudieron guardar las asignaciones: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => bridgeBusy = false);
    }
  }

  Widget _bridgePrinterField(String key, String title, String helper) {
    final current = bridgeAssignments[key] ?? '';
    final selected = current.isNotEmpty && bridgePrinters.contains(current) ? current : '';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: DropdownButtonFormField<String>(
        initialValue: selected,
        isExpanded: true,
        decoration: InputDecoration(labelText: title, helperText: helper),
        items: [
          const DropdownMenuItem<String>(value: '', child: Text('Sin asignar')),
          ...bridgePrinters.map((name) => DropdownMenuItem<String>(value: name, child: Text(name, overflow: TextOverflow.ellipsis))),
        ],
        onChanged: bridgeBusy ? null : (value) => setState(() => bridgeAssignments[key] = value ?? ''),
      ),
    );
  }

  Future<void> _testLabelPrint() async {
    setState(() => busy = true);
    try {
      final width = labelPaper == '50x30' ? 50.0 : 40.0;
      final fontScale = labelDensity == 'high' ? 1.12 : labelDensity == 'low' ? .88 : 1.0;
      final doc = pw.Document();
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(width * PdfPageFormat.mm, 30 * PdfPageFormat.mm,
          marginAll: 1.5 * PdfPageFormat.mm),
        build: (_) => pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Expanded(child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                pw.Text('EF-0000-0001', style: pw.TextStyle(fontSize: 8 * fontScale, fontWeight: pw.FontWeight.bold)),
                if (labelShowClient) pw.Text('Juan Pérez', maxLines: 1,
                  style: pw.TextStyle(fontSize: 6.5 * fontScale)),
                if (labelShowService) pw.Text('Cambio de pantalla', maxLines: 1,
                  style: pw.TextStyle(fontSize: 6.5 * fontScale)),
              ],
            )),
            pw.BarcodeWidget(barcode: pw.Barcode.qrCode(),
              data: 'ESHOKFIX:ORDER:TEST', width: 17, height: 17),
          ],
        ),
      ));
      await ExternalActivitySessionGuard.run(() => _printForDestination(
        widget.store, destination: 'label',
        onLayout: (_) async => doc.save(),
        name: 'eShokFix-etiqueta-prueba.pdf',
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo imprimir la etiqueta: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _testPrint() async {
    setState(() => busy = true);
    try {
      final business = await _ticketBusinessInfo(widget.store);
      final width = paper == '58' ? 58.0 : 80.0;
      final isPos = activeTicket == 'pos';
      final isHalfLetter = activeTicket == 'half_letter' || serviceFormat == 'half_letter_landscape';
      final doc = pw.Document();
      doc.addPage(pw.Page(
        pageFormat: isHalfLetter
          ? const PdfPageFormat(215.9 * PdfPageFormat.mm, 139.7 * PdfPageFormat.mm)
          : PdfPageFormat((isPos ? 80.0 : width) * PdfPageFormat.mm, 180 * PdfPageFormat.mm,
          marginAll: compact ? 2 * PdfPageFormat.mm : 4 * PdfPageFormat.mm),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            if (showLogo && (business['name'] ?? '').isNotEmpty) pw.Center(child: pw.Text(business['name']!,
              textAlign: pw.TextAlign.center,
              style: const pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold))),
            if (showAddress && (business['address'] ?? '').isNotEmpty)
              pw.Center(child: pw.Text(business['address']!, textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(fontSize: 8))),
            if (showBusinessPhone && (business['phone'] ?? '').isNotEmpty)
              pw.Center(child: pw.Text('Tel: ${business['phone']}', style: const pw.TextStyle(fontSize: 8))),
            pw.Divider(),
            pw.Center(child: pw.Text((isPos ? posHeading.text : ticketHeading.text).trim().isEmpty ? 'PRUEBA DE IMPRESIÓN' : (isPos ? posHeading.text : ticketHeading.text).trim(), style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold))),
            pw.SizedBox(height: 8),
            pw.Text('Folio: EF-0000-0001'),
            if (showClient) pw.Text('Cliente: Cliente de prueba'),
            if (showDevice) pw.Text('Equipo: Samsung Galaxy'),
            if (showService) pw.Text('Servicio: Diagnóstico'),
            if (showAmounts) pw.Text(r'Total: $ 500.00'),
            if (showPayments) pw.Text(r'Anticipo: $ 200.00    Saldo: $ 300.00'),
            if (showWarranty) pw.Text('Garantía: según servicio'),
            if (showQr) pw.Center(child: pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(), data: 'ESHOKFIX:ORDER:TEST',
              width: 52, height: 52)),
            if (showFooter && footer.text.trim().isNotEmpty) pw.Center(child: pw.Text(footer.text.trim(),
              textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8))),
          ],
        ),
      ));
      await ExternalActivitySessionGuard.run(() => _printForDestination(
        widget.store, destination: isPos ? 'pos' : 'service',
        onLayout: (_) async => doc.save(),
        name: isPos ? 'prueba-ticket-pos.pdf' : isHalfLetter ? 'prueba-orden-media-carta.pdf' : 'prueba-orden-ticket.pdf',
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo abrir la impresión: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _option(String title, String subtitle, bool value, ValueChanged<bool> onChanged) =>
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      value: value, onChanged: loaded ? onChanged : null,
    );

  Widget _sectionTitle(String title, String _) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      const SizedBox(height: 3),
      const SizedBox.shrink(),
    ]),
  );

  Widget _businessFields() => Column(children: [
    TextField(controller: businessName, textCapitalization: TextCapitalization.words,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Nombre comercial', hintText: 'Nombre de tu negocio')),
    const SizedBox(height: 8),
    TextField(controller: businessAddress, maxLines: 2, onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Dirección (opcional)')),
    const SizedBox(height: 8),
    TextField(controller: businessPhone, keyboardType: TextInputType.phone,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Teléfono (opcional)')),
  ]);

  Widget _ticketPreview() {
    final isPos = activeTicket == 'pos';
    final isHalfLetter = activeTicket == 'half_letter';
    final title = isPos ? posHeading.text.trim() : ticketHeading.text.trim();
    final width = isHalfLetter ? 590.0 : (paper == '58' ? 174.0 : 240.0);
    return Center(child: Container(
      width: width,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, border: Border.all(color: eShokBorder),
        boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 10, offset: Offset(0, 3))]),
      child: DefaultTextStyle(
        style: const TextStyle(color: Color(0xFF282431), fontSize: 10, height: 1.3),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (businessName.text.trim().isNotEmpty)
            Text(businessName.text.trim(), textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
          if (businessAddress.text.trim().isNotEmpty)
            Text(businessAddress.text.trim(), textAlign: TextAlign.center),
          if (businessPhone.text.trim().isNotEmpty)
            Text('Tel. ${businessPhone.text.trim()}', textAlign: TextAlign.center),
          const Divider(color: Color(0xFFBDB8C5)),
          Text(title.isEmpty ? (isPos ? 'TICKET DE VENTA' : 'COMPROBANTE DE SERVICIO') : title,
            textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 5),
          if (isPos) ...[
            const Text('Folio: V-000001'),
            const Text('Fecha: 18/12/2026'),
            const Text('Cliente: Cliente de mostrador'),
            const Divider(color: Color(0xFFBDB8C5)),
            const Text(r'1 × Cable USB-C                 $120.00'),
            const Text(r'2 × Cargador                  $300.00'),
            const Divider(color: Color(0xFFBDB8C5)),
            const Text(r'Subtotal:                         $420.00'),
            const Text(r'Descuento:                         $0.00'),
            const Text(r'TOTAL:                            $420.00',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
            const Text('Pago: Efectivo'),
          ] else ...[
            const Text('Folio: EF-0000-0001', style: TextStyle(fontWeight: FontWeight.w800)),
            const Text('Cliente: Juan Pérez'),
            const Text('Equipo: Samsung Galaxy'),
            const Text('Servicio: Cambio de pantalla'),
            const Divider(color: Color(0xFFBDB8C5)),
            const Text(r'TOTAL: $1,200.00',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
            const Text(r'ANTICIPO RECIBIDO: $400.00',
              style: TextStyle(fontWeight: FontWeight.w800)),
            if (showWarranty) ...[
              const Divider(color: Color(0xFFBDB8C5)),
              Text('GARANTÍA APLICADA: $previewWarrantyName · $previewWarrantyDays días',
                style: const TextStyle(fontWeight: FontWeight.w900)),
              if (previewWarrantyCoverage.isNotEmpty) ...[
                const Text('QUÉ CUBRE', style: TextStyle(fontWeight: FontWeight.w800)),
                Text(previewWarrantyCoverage),
              ],
              if (previewWarrantyClaim.isNotEmpty) ...[
                const Text('CÓMO HACERLA VÁLIDA', style: TextStyle(fontWeight: FontWeight.w800)),
                Text(previewWarrantyClaim),
              ],
              if (previewWarrantyResolution.isNotEmpty) ...[
                const Text('SOLUCIÓN APLICABLE', style: TextStyle(fontWeight: FontWeight.w800)),
                Text(previewWarrantyResolution),
              ],
              if (previewWarrantyConditions.isNotEmpty) ...[
                const Text('CONDICIONES Y EXCLUSIONES', style: TextStyle(fontWeight: FontWeight.w800)),
                Text(previewWarrantyConditions),
              ],
            ],
            if (showQr) const Padding(padding: EdgeInsets.all(5),
              child: Icon(Icons.qr_code_2, size: 42, color: Colors.black)),
          ],
          if (showFooter && footer.text.trim().isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(footer.text.trim(), textAlign: TextAlign.center)),
        ]),
      ),
    ));
  }

  Future<void> _openPrinterBridgeDownload() async {
    try {
      final data = await rootBundle.load('assets/bridge/eShokFix-printer-bridge-win-x64.zip');
      final directory = await getTemporaryDirectory();
      final file = File(p.join(directory.path, 'eShokFix-Printer-Bridge-Windows.zip'));
      await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
      await SharePlus.instance.share(ShareParams(
        title: 'eShokFix Printer Bridge para Windows',
        text: 'Instalador de Printer Bridge. Extrae el ZIP y ejecuta install.ps1 como administrador.',
        files: [XFile(file.path, mimeType: 'application/zip')],
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo preparar el instalador integrado: $error')),
        );
      }
    }
  }

  Future<void> _discoverBluetoothPrinters() async {
    setState(() => printerScanBusy = true);
    try {
      final devices = await DirectPrinterService.pairedBluetoothPrinters();
      if (!mounted) return;
      if (devices.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No hay impresoras emparejadas. Vincula primero la impresora desde Ajustes de Bluetooth.'),
        ));
        return;
      }
      final chosen = await showModalBottomSheet<BluetoothInfo>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Dispositivos Bluetooth emparejados')),
            ...devices.map((device) => ListTile(
              leading: const Icon(Icons.bluetooth, color: eShokPurple),
              title: Text(device.name.isEmpty ? 'Impresora Bluetooth' : device.name),
              subtitle: Text(device.macAdress),
              onTap: () => Navigator.pop(ctx, device),
            )),
          ],
        )),
      );
      if (chosen == null || !mounted) return;
      setState(() {
        _bluetoothMacs[selectedDestination] = chosen.macAdress;
        _bluetoothNames[selectedDestination] = chosen.name;
        _printRoutes[selectedDestination] = 'bluetooth';
      });
      await _save();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$error')),
        );
      }
    } finally {
      if (mounted) setState(() => printerScanBusy = false);
    }
  }

  Widget _destinationPicker() => DropdownButtonFormField<String>(
    initialValue: selectedDestination,
    decoration: const InputDecoration(labelText: 'Asignar para'),
    items: const [
      DropdownMenuItem(value: 'pos', child: Text('Ticket de venta POS')),
      DropdownMenuItem(value: 'service', child: Text('Orden de servicio')),
      DropdownMenuItem(value: 'labels', child: Text('Etiqueta de equipo')),
      DropdownMenuItem(value: 'quote', child: Text('Cotización')),
      DropdownMenuItem(value: 'documents', child: Text('Documentos')),
    ],
    onChanged: (value) => setState(() => selectedDestination = value ?? 'pos'),
  );

  Widget _connectionTabs() => SegmentedButton<String>(
    showSelectedIcon: false,
    selected: {activeConnectionPanel},
    segments: const [
      ButtonSegment(value: 'bluetooth', icon: Icon(Icons.bluetooth), label: Text('Bluetooth')),
      ButtonSegment(value: 'bridge', icon: Icon(Icons.desktop_windows_outlined), label: Text('Bridge')),
      ButtonSegment(value: 'network', icon: Icon(Icons.wifi), label: Text('Wi-Fi / TCP')),
    ],
    onSelectionChanged: (value) => setState(() => activeConnectionPanel = value.first),
  );

  Widget _bluetoothPanel() => GlassCard(child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Impresoras Bluetooth', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      _destinationPicker(),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.bluetooth_connected, color: eShokPurple, size: 24),
          const SizedBox(width: 10),
          Expanded(child: Text(
            (_bluetoothNames[selectedDestination] ?? '').isEmpty
              ? 'Sin impresora asignada'
              : '${_bluetoothNames[selectedDestination]}  ·  ${_bluetoothMacs[selectedDestination]}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          )),
        ]),
      ),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: _directWidths[selectedDestination],
        decoration: const InputDecoration(labelText: 'Papel térmico'),
        items: const [
          DropdownMenuItem(value: '58', child: Text('58 mm')),
          DropdownMenuItem(value: '80', child: Text('80 mm')),
        ],
        onChanged: (value) => setState(() => _directWidths[selectedDestination] = value ?? '80'),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: printerScanBusy ? null : _discoverBluetoothPrinters,
        icon: printerScanBusy
          ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.search),
        label: const Text('Buscar dispositivos emparejados'),
      ),
      TextButton.icon(
        onPressed: () async {
          setState(() { _bluetoothMacs[selectedDestination] = ''; _bluetoothNames[selectedDestination] = ''; if (_printRoutes[selectedDestination] == 'bluetooth') _printRoutes[selectedDestination] = 'system'; });
          await _save();
        },
        icon: const Icon(Icons.link_off),
        label: const Text('Quitar asignación'),
      ),
    ],
  ));

  Widget _bridgePanel() => GlassCard(child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Printer Bridge para Windows', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      FilledButton.icon(
        onPressed: _openPrinterBridgeDownload,
        icon: const Icon(Icons.download_rounded),
        label: const Text('Descargar instalador integrado'),
      ),
      const SizedBox(height: 12),
      TextField(controller: bridgeUrl, keyboardType: TextInputType.url,
        decoration: const InputDecoration(labelText: 'Dirección del Bridge', hintText: 'http://192.168.1.20:8790')),
      const SizedBox(height: 8),
      TextField(controller: bridgeToken, obscureText: true,
        decoration: const InputDecoration(labelText: 'Token de acceso')),
      const SizedBox(height: 8),
      TextField(controller: bridgeAdminToken, obscureText: true,
        decoration: const InputDecoration(labelText: 'Clave de administrador')),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: FilledButton.icon(
          onPressed: bridgeBusy ? null : _connectPrinterBridge,
          icon: bridgeBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.link),
          label: const Text('Conectar'),
        )),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton.icon(
          onPressed: bridgeBusy ? null : _saveBridgeAssignments,
          icon: const Icon(Icons.save_outlined),
          label: const Text('Guardar Bridge'),
        )),
      ]),
      if (bridgePrinters.isNotEmpty) ...[
        const SizedBox(height: 12),
        _destinationPicker(),
        DropdownButtonFormField<String>(
          initialValue: _bridgeWidths[selectedDestination],
          decoration: const InputDecoration(labelText: 'Formato de impresión'),
          items: const [
            DropdownMenuItem(value: '58', child: Text('Térmica 58 mm')),
            DropdownMenuItem(value: '80', child: Text('Térmica 80 mm')),
            DropdownMenuItem(value: 'a4', child: Text('A4 / documento grande')),
          ],
          onChanged: (value) => setState(() => _bridgeWidths[selectedDestination] = value ?? '80'),
        ),
        _bridgePrinterField(selectedDestination,
          selectedDestination == 'pos' ? 'Impresora POS' :
          selectedDestination == 'service' ? 'Impresora de órdenes' :
          selectedDestination == 'labels' ? 'Impresora de etiquetas' :
          selectedDestination == 'quote' ? 'Impresora de cotizaciones' : 'Impresora de documentos',
          ''),
        FilledButton.icon(
          onPressed: () async {
            setState(() => _printRoutes[selectedDestination] = 'bridge');
            await _save();
            await _saveBridgeAssignments();
          },
          icon: const Icon(Icons.check_circle_outline),
          label: const Text('Asignar Bridge a este destino'),
        ),
      ],
    ],
  ));

  Widget _networkPanel() => GlassCard(child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Impresoras Wi-Fi / Ethernet', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      _destinationPicker(),
      TextField(controller: _tcpHosts[selectedDestination],
        keyboardType: TextInputType.url,
        decoration: const InputDecoration(labelText: 'IP o nombre de host', hintText: '192.168.1.100')),
      const SizedBox(height: 8),
      TextField(controller: _tcpPorts[selectedDestination],
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Puerto TCP', hintText: '9100')),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: _directWidths[selectedDestination],
        decoration: const InputDecoration(labelText: 'Papel térmico ESC/POS'),
        items: const [
          DropdownMenuItem(value: '58', child: Text('58 mm')),
          DropdownMenuItem(value: '80', child: Text('80 mm')),
        ],
        onChanged: (value) => setState(() => _directWidths[selectedDestination] = value ?? '80'),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: () async {
          final host = _tcpHosts[selectedDestination]!.text.trim();
          final port = int.tryParse(_tcpPorts[selectedDestination]!.text.trim());
          if (host.isEmpty || port == null || port < 1 || port > 65535) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Captura una IP y un puerto TCP válido.')));
            return;
          }
          setState(() => _printRoutes[selectedDestination] = 'tcp');
          await _save();
        },
        icon: const Icon(Icons.save_outlined),
        label: const Text('Guardar impresora de red'),
      ),
      TextButton.icon(
        onPressed: () async {
          setState(() { _tcpHosts[selectedDestination]!.clear(); _printRoutes[selectedDestination] = 'system'; });
          await _save();
        },
        icon: const Icon(Icons.link_off),
        label: const Text('Quitar asignación'),
      ),
    ],
  ));

  Widget _printersPanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _connectionTabs(),
      const SizedBox(height: 10),
      if (activeConnectionPanel == 'bluetooth') _bluetoothPanel(),
      if (activeConnectionPanel == 'bridge') _bridgePanel(),
      if (activeConnectionPanel == 'network') _networkPanel(),
      const SizedBox(height: 10),
      GlassCard(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Métodos asignados', style: TextStyle(fontWeight: FontWeight.w900)),
          for (final key in _printDestinations)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(key == 'pos' ? 'Ticket POS' : key == 'service' ? 'Orden' : key == 'labels' ? 'Etiqueta' : key == 'quote' ? 'Cotización' : 'Documentos')),
                Text(switch (_printRoutes[key]) {
                  'bridge' => 'Bridge',
                  'bluetooth' => 'Bluetooth',
                  'tcp' => 'Wi-Fi / TCP',
                  _ => 'Android',
                }, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: eShokPurple)),
              ]),
            ),
        ],
      )),
    ],
  );

  Widget _ticketsPanel() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle('Formato que vas a editar', ''),
      SegmentedButton<String>(
        selected: {activeTicket},
        segments: const [
          ButtonSegment(value: 'pos', label: Text('Venta POS')),
          ButtonSegment(value: 'service', label: Text('Orden ticket')),
          ButtonSegment(value: 'half_letter', label: Text('Media carta')),
        ],
        onSelectionChanged: loaded ? (v) => setState(() {
          activeTicket = v.first;
          if (v.first == 'half_letter') serviceFormat = 'half_letter_landscape';
          if (v.first == 'service') serviceFormat = 'thermal';
        }) : null,
      ),
      const SizedBox(height: 14),
      if (activeTicket != 'pos')
        SegmentedButton<String>(
          selected: {serviceFormat},
          segments: const [
            ButtonSegment(value: 'thermal', label: Text('Ticket térmico')),
            ButtonSegment(value: 'half_letter_landscape', label: Text('Media carta horizontal')),
          ],
          onSelectionChanged: loaded ? (v) => setState(() {
            serviceFormat = v.first;
            activeTicket = v.first == 'thermal' ? 'service' : 'half_letter';
          }) : null,
        ),
      const SizedBox(height: 12),
      _sectionTitle('Datos del negocio', ''),
      _businessFields(),
      const SizedBox(height: 12),
      TextField(
        controller: activeTicket == 'pos' ? posHeading : ticketHeading,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: activeTicket == 'pos'
          ? 'Título del ticket de venta' : 'Título de la orden de servicio'),
      ),
      const SizedBox(height: 8),
      TextField(controller: footer, onChanged: (_) => setState(() {}),
        maxLength: 90, decoration: const InputDecoration(labelText: 'Mensaje al pie')),
      if (activeTicket != 'pos') ...[
        const Divider(height: 20),
        _option('Incluir código QR', 'Permite localizar el expediente.', showQr,
          (v) => setState(() => showQr = v)),
      ],
      const Divider(height: 22),
      const Text('Vista previa en vivo',
        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
      const SizedBox(height: 10),
      FittedBox(fit: BoxFit.scaleDown, child: _ticketPreview()),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: OutlinedButton.icon(
          onPressed: !loaded || busy ? null : _testPrint,
          icon: const Icon(Icons.print_outlined), label: const Text('Probar impresión'))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(
          onPressed: loaded ? _save : null,
          icon: const Icon(Icons.save_outlined), label: const Text('Guardar diseño'))),
      ]),
    ])),
  ]);

  Widget _labelsPanel() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle('Etiquetas de identificación', ''),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: '40x30', label: Text('40 × 30 mm')),
          ButtonSegment(value: '50x30', label: Text('50 × 30 mm')),
        ],
        selected: {labelPaper},
        onSelectionChanged: loaded ? (v) => setState(() => labelPaper = v.first) : null,
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: labelDensity,
        decoration: const InputDecoration(labelText: 'Densidad de texto'),
        items: const [
          DropdownMenuItem(value: 'low', child: Text('Pequeña')),
          DropdownMenuItem(value: 'medium', child: Text('Normal')),
          DropdownMenuItem(value: 'high', child: Text('Grande')),
        ],
        onChanged: loaded ? (v) => setState(() => labelDensity = v ?? 'medium') : null,
      ),
      _option('Nombre del cliente', '', labelShowClient,
        (v) => setState(() => labelShowClient = v)),
      _option('Servicio', '', labelShowService,
        (v) => setState(() => labelShowService = v)),
      const SizedBox(height: 10),
      Center(child: Container(
        width: labelPaper == '50x30' ? 190 : 152, height: 96,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Colors.white, border: Border.all(color: eShokBorder)),
        child: Row(children: [
          Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('EF-0000-0001', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 10)),
              if (labelShowClient) const Text('Juan Pérez', style: TextStyle(fontSize: 8)),
              const Text('Samsung Galaxy', style: TextStyle(fontSize: 8)),
              if (labelShowService) const Text('Cambio de pantalla', style: TextStyle(fontSize: 8)),
            ])),
          const Icon(Icons.qr_code_2, size: 42),
        ]),
      )),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: OutlinedButton.icon(
          onPressed: !loaded || busy ? null : _testLabelPrint,
          icon: const Icon(Icons.print_outlined), label: const Text('Probar etiqueta'))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(
          onPressed: loaded ? _save : null,
          icon: const Icon(Icons.save_outlined), label: const Text('Guardar'))),
      ]),
    ])),
  ]);

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeading('Impresoras y tickets'),
      const SizedBox(height: 12),
      SegmentedButton<String>(
        selected: {activePanel},
        segments: const [
          ButtonSegment(value: 'printers', icon: Icon(Icons.print_outlined), label: Text('Impresoras')),
          ButtonSegment(value: 'tickets', icon: Icon(Icons.receipt_long_outlined), label: Text('Tickets')),
          ButtonSegment(value: 'labels', icon: Icon(Icons.qr_code_2), label: Text('Etiquetas')),
        ],
        onSelectionChanged: loaded ? (v) => setState(() => activePanel = v.first) : null,
      ),
      const SizedBox(height: 12),
      if (activePanel == 'printers') _printersPanel(),
      if (activePanel == 'tickets') _ticketsPanel(),
      if (activePanel == 'labels') _labelsPanel(),
    ]);
  }
}


class WarrantySettingsSection extends StatefulWidget {
  const WarrantySettingsSection({super.key, required this.store});
  final LocalStore store;
  @override
  State<WarrantySettingsSection> createState() => _WarrantySettingsSectionState();
}

class _WarrantySettingsSectionState extends State<WarrantySettingsSection> {
  static const String _defaultWarrantyName = 'Garantía Estándar';
  static const int _defaultWarrantyDays = 30;
  static const String _defaultWarrantyCoverage = 'Piezas defectuosas de fabrica.';
  static const String _defaultWarrantyClaim = 'Debe traer el ticket de su servicio/compra para poder hacer válida su garantía dentro de los días que está, este disponible para utilizarse';
  static const String _defaultWarrantyResolution = 'Está garantía aplica en el cambio de la pieza defectuosa.';
  static const String _defaultWarrantyConditions = '''No cubre desperfectos ocasionados por el cliente post reparación. Tampoco daños por humedad, sumergimiento indebido, caídas, rayones o marcas en la pieza, intervención de otros técnicos/talleres en el equipo. La garantía es exclusiva de la pieza y el trabajo que se realizaron, no incluye desperfectos que el equipo presentará antes de la reparación o durante la misma siendo notificado el dueño o solicitante de la reparación. La garantía en equipos con humedad o sumergimiento previo es efecto y causa de posibles desperfectos en el equipo en el futuro cercano o lejano, el cliente acepta de antemano y con conocimiento del mismo, los riesgos de las reparaciones en los equipos que presenten humedad o sumergimiento previo a la reparación.

Aclaraciones complementarias:

- La garantía únicamente podrá hacerse válida cuando la falla reportada corresponda directamente con un defecto de fabricación de la pieza instalada o con el trabajo realizado por el taller, según corresponda.

- Cualquier daño ocasionado por manipulación, intervención o reparación realizada por terceros quedará fuera de cobertura cuando dicha intervención haya afectado la pieza o el trabajo originalmente garantizado.

- La garantía no cubre daños físicos, eléctricos o funcionales ocasionados por factores externos posteriores a la reparación, ni fallas independientes de la pieza o servicio garantizado.

- El taller podrá realizar una revisión técnica del equipo para determinar si la falla presentada corresponde a una situación cubierta por esta garantía. La aplicación de la garantía estará sujeta al resultado de dicha revisión.

- Cuando proceda la garantía, el taller realizará el cambio de la pieza defectuosa conforme a las condiciones aquí establecidas, sin que ello implique la cobertura de daños adicionales ajenos a la reparación original.

- La garantía comienza a contar a partir de la fecha de liquidación y entrega del servicio, y su vigencia corresponde al plazo indicado en el ticket.

- Las condiciones y exclusiones aquí descritas no eliminan los derechos que correspondan al consumidor conforme a la legislación aplicable.''';
  List<Map<String, Object?>> _types = [];
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() { super.initState(); _load(); }

  Map<String, Object?> _defaultWarrantyType() => <String, Object?>{
    'id': 'wty_standard_default',
    'name': _defaultWarrantyName,
    'days': _defaultWarrantyDays,
    'coverage': _defaultWarrantyCoverage,
    'claim_process': _defaultWarrantyClaim,
    'resolution': _defaultWarrantyResolution,
    'conditions': _defaultWarrantyConditions,
  };

  Future<void> _load() async {
    try {
      final raw = await widget.store.setting('warranty.types', fallback: '[]');
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _types = decoded.whereType<Map>()
            .map((item) => Map<String, Object?>.from(item)).toList();
      }
      // Seed the editable workshop standard only when no warranty types exist.
      // Existing catalog entries and already-issued warranty snapshots are untouched.
      if (_types.isEmpty) {
        _types = [_defaultWarrantyType()];
        await widget.store.saveSetting('warranty.types', jsonEncode(_types));
      }
    } catch (_) { _types = []; }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _edit([Map<String, Object?>? current]) async {
    final nameValue = _str(current?['name']);
    final daysValue = int.tryParse('${current?['days'] ?? ''}') ?? _defaultWarrantyDays;
    final coverageValue = _str(current?['coverage']);
    final claimValue = _str(current?['claim_process']);
    final resolutionValue = _str(current?['resolution']);
    final conditionsValue = _str(current?['conditions']);
    final name = TextEditingController(text: nameValue.isEmpty ? _defaultWarrantyName : nameValue);
    final days = TextEditingController(text: daysValue.toString());
    final coverage = TextEditingController(text: coverageValue.isEmpty ? _defaultWarrantyCoverage : coverageValue);
    final claim = TextEditingController(text: claimValue.isEmpty ? _defaultWarrantyClaim : claimValue);
    final resolution = TextEditingController(text: resolutionValue.isEmpty ? _defaultWarrantyResolution : resolutionValue);
    final conditions = TextEditingController(text: conditionsValue.isEmpty ? _defaultWarrantyConditions : conditionsValue);
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(current == null ? 'Crear tipo de garantía' : 'Editar tipo de garantía'),
        content: SizedBox(width: 520, child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nombre del tipo de garantía', hintText: 'Ej. Garantía estándar')),
            const SizedBox(height: 10),
            TextField(controller: days, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Vigencia (días)', hintText: 'Ej. 30')),
            const SizedBox(height: 10),
            TextField(controller: coverage, minLines: 2, maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: '¿Qué cubre esta garantía?', hintText: 'Piezas, mano de obra, fallas cubiertas, etc.')),
            const SizedBox(height: 10),
            TextField(controller: claim, minLines: 2, maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: '¿Cómo hacer válida la garantía?', hintText: 'Requisitos, revisión, presentación del ticket y pasos para solicitarla.')),
            const SizedBox(height: 10),
            TextField(controller: resolution, minLines: 2, maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Solución que aplica', hintText: 'Ej. Reparación, cambio, reposición o descuento definido por el taller.')),
            const SizedBox(height: 10),
            TextField(controller: conditions, minLines: 2, maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Condiciones y exclusiones', hintText: 'Daños no cubiertos, restricciones y obligaciones del cliente.')),
          ]),
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              final duration = int.tryParse(days.text.trim());
              if (name.text.trim().isEmpty || duration == null || duration < 1 || duration > 3650 ||
                  coverage.text.trim().isEmpty || claim.text.trim().isEmpty || resolution.text.trim().isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Completa nombre, días, cobertura, procedimiento y solución aplicable.'),
                ));
                return;
              }
              Navigator.pop(ctx, <String, Object?>{
                'id': _str(current?['id'], 'wty_${DateTime.now().microsecondsSinceEpoch}'),
                'name': name.text.trim(), 'days': duration,
                'coverage': coverage.text.trim(), 'claim_process': claim.text.trim(),
                'resolution': resolution.text.trim(), 'conditions': conditions.text.trim(),
              });
            },
            child: const Text('Guardar tipo'),
          ),
        ],
      ),
    );
    name.dispose(); days.dispose(); coverage.dispose(); claim.dispose(); resolution.dispose(); conditions.dispose();
    if (result == null || !mounted) return;
    setState(() {
      final index = _types.indexWhere((type) => type['id'] == current?['id']);
      if (index >= 0) { _types[index] = result; } else { _types.add(result); }
    });
    await _persist();
  }

  Future<void> _remove(Map<String, Object?> type) async {
    final raw = await widget.store.setting('orders.services', fallback: '[]');
    try {
      final services = (jsonDecode(raw) as List)
          .whereType<Map>().map((item) => Map<String, Object?>.from(item));
      if (services.any((service) => _str(service['warranty_type_id']) == _str(type['id']))) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Este tipo está asignado a uno o más servicios. Cámbialo en Servicios antes de eliminarlo.'),
          ));
        }
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar tipo de garantía'),
        content: Text('Se eliminará "${_str(type['name'])}" del catálogo. Los expedientes que ya lo tienen registrado conservarán su copia.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Conservar')),
          FilledButton.tonal(onPressed: () => Navigator.pop(ctx, true), child: const Text('Eliminar tipo')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _types.removeWhere((item) => item['id'] == type['id']));
    await _persist();
  }

  Future<void> _persist() async {
    setState(() => _saving = true);
    try {
      await widget.store.saveSetting('warranty.types', jsonEncode(_types));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Catálogo de garantías guardado.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo guardar el catálogo: $error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const SectionHeading('Tipos de garantía', subtitle: 'Define las reglas y la duración base. El contador de días restantes aparece cuando una garantía ya fue activada en una orden o en el Centro de garantías.'),
    const SizedBox(height: 10),
    if (_loading)
      const Center(child: CircularProgressIndicator())
    else if (_types.isEmpty)
      const GlassCard(child: Text('Todavía no hay tipos de garantía. Crea el primero para poder asignarlo desde Servicios.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))))
    else
      ..._types.map((type) => Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.verified_user_outlined, color: eShokPurple),
            const SizedBox(width: 8),
            Expanded(child: Text(_str(type['name']), style: const TextStyle(fontWeight: FontWeight.w900))),
            Text('Vigencia: ${_num(type['days']).round()} días', style: const TextStyle(color: eShokPurple, fontWeight: FontWeight.w900)),
          ]),
          const SizedBox(height: 7),
          Text('Cubre: ${_str(type['coverage'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 4),
          Text('Para hacerla válida: ${_str(type['claim_process'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 4),
          Text('Solución: ${_str(type['resolution'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          if (_str(type['conditions']).isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('Condiciones: ${_str(type['conditions'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
          const SizedBox(height: 6),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton.icon(onPressed: _saving ? null : () => _edit(type), icon: const Icon(Icons.edit_outlined, size: 16), label: const Text('Editar')),
            TextButton.icon(onPressed: _saving ? null : () => _remove(type), icon: const Icon(Icons.delete_outline, size: 16), label: const Text('Eliminar')),
          ]),
        ])),
      )),
    const SizedBox(height: 8),
    FilledButton.icon(onPressed: _loading || _saving ? null : () => _edit(), icon: const Icon(Icons.add), label: const Text('Crear tipo de garantía')),
  ]);
}


class WholesaleDiscountSettingsSection extends StatefulWidget {
  const WholesaleDiscountSettingsSection({super.key, required this.store});

  final LocalStore store;

  @override
  State<WholesaleDiscountSettingsSection> createState() =>
      _WholesaleDiscountSettingsSectionState();
}

class _WholesaleDiscountSettingsSectionState
    extends State<WholesaleDiscountSettingsSection> {
  List<Map<String, Object?>> _rules = [];
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await widget.store.setting('pos.wholesale_rules', fallback: '[]');
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _rules = decoded
            .whereType<Map>()
            .map((entry) => Map<String, Object?>.from(entry))
            .toList();
      }
    } catch (_) {
      _rules = [];
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _persist() async {
    setState(() => _saving = true);
    try {
      await widget.store.saveSetting('pos.wholesale_rules', jsonEncode(_rules));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Precios de mayoreo guardados.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudieron guardar los precios de mayoreo: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addRule() async {
    final name = TextEditingController();
    final amount = TextEditingController();
    String type = 'fixed';
    final result = await showDialog<Map<String, Object?>?>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Nuevo precio de mayoreo'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Nombre del descuento'),
              ),
              const SizedBox(height: 9),
              DropdownButtonFormField<String>(
                initialValue: type,
                isExpanded: true,
                menuMaxHeight: 220,
                decoration: const InputDecoration(labelText: 'Tipo de descuento'),
                items: const [
                  DropdownMenuItem(
                    value: 'fixed',
                    child: Text('Fijo · Restar pesos por unidad', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 'percentage',
                    child: Text('Porcentaje del precio', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ],
                onChanged: (value) => setDialogState(() => type = value ?? 'fixed'),
              ),
              const SizedBox(height: 9),
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: type == 'fixed' ? 'Importe a restar por unidad' : 'Porcentaje a descontar',
                  prefixText: type == 'fixed' ? r'$ ' : null,
                  suffixText: type == 'percentage' ? '%' : null,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                type == 'fixed'
                    ? 'Ejemplo: \$20 resta veinte pesos al precio de cada unidad.'
                    : 'Ejemplo: 15% resta el quince por ciento del precio unitario.',
                style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, {
                'name': name.text.trim(),
                'type': type,
                'value': double.tryParse(amount.text.trim().replaceAll(',', '.')),
              }),
              child: const Text('Agregar'),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted) {
      final value = result['value'];
      final kind = _str(result['type']);
      if (_str(result['name']).isEmpty ||
          value is! double || !value.isFinite || value <= 0 ||
          (kind == 'percentage' && value > 100)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Revisa el nombre y el importe. El porcentaje debe estar entre 0 y 100.')),
        );
      } else {
        setState(() {
          _rules.add({
            'id': DateTime.now().microsecondsSinceEpoch.toString(),
            'name': result['name'],
            'type': kind,
            'value': value,
          });
        });
        await _persist();
      }
    }
    name.dispose();
    amount.dispose();
  }

  Future<void> _removeRule(String id) async {
    setState(() => _rules.removeWhere((rule) => _str(rule['id']) == id));
    await _persist();
  }

  @override
  Widget build(BuildContext context) => GlassCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Precios de mayoreo', style: TextStyle(fontWeight: FontWeight.w800)),
                  SizedBox(height: 4),
                  Text(
                    'Crea descuentos fijos por unidad o porcentajes para usarlos desde el POS.',
                    style: TextStyle(fontSize: 10, color: Color(0xFF81778D), height: 1.35),
                  ),
                ],
              ),
            ),
            Icon(Icons.sell_outlined, color: eShokPurple),
          ],
        ),
        const SizedBox(height: 8),
        if (_loading)
          const LinearProgressIndicator()
        else if (_rules.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Todavía no hay descuentos configurados.',
              style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
          )
        else
          ..._rules.map((rule) {
            final fixed = _str(rule['type']) == 'fixed';
            final value = _num(rule['value']);
            return ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.local_offer_outlined, color: eShokPurple),
              title: Text(_str(rule['name']),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              subtitle: Text(
                fixed ? 'Restar ${_money(value)} por unidad' : 'Restar ${value.toStringAsFixed(2)}%',
                style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              trailing: IconButton(
                tooltip: 'Eliminar descuento',
                onPressed: _saving ? null : () => _removeRule(_str(rule['id'])),
                icon: const Icon(Icons.delete_outline, color: Color(0xFFB65E69)),
              ),
            );
          }),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: _loading || _saving ? null : _addRule,
          icon: _saving
              ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.add),
          label: const Text('Nuevo precio de mayoreo'),
        ),
      ],
    ),
  );
}

class _SettingsDetailPage extends StatelessWidget {
  const _SettingsDetailPage({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: PageFrame(
      child: ListView(
        children: [
          GlassCard(child: child),
        ],
      ),
    ),
  );
}

Widget _settingsRow(
  BuildContext context,
  IconData icon,
  String title,
  String detail,
  VoidCallback onTap,
) => Padding(
  padding: const EdgeInsets.only(top: 8),
  child: GlassCard(
    child: InkWell(
      onTap: onTap,
      child: Row(children: [
        Icon(icon, color: eShokPurple),
        const SizedBox(width: 11),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            Text(detail, style: const TextStyle(fontSize: 9, color: Color(0xFF8B8296))),
          ],
        )),
        const Icon(Icons.chevron_right, color: Color(0xFF9C91A8)),
      ]),
    ),
  ),
);


class WhatsAppTicketConnectivitySettings extends StatefulWidget {
  const WhatsAppTicketConnectivitySettings({super.key, required this.store});
  final LocalStore store;
  @override
  State<WhatsAppTicketConnectivitySettings> createState() => _WhatsAppTicketConnectivitySettingsState();
}
class _WhatsAppTicketConnectivitySettingsState extends State<WhatsAppTicketConnectivitySettings> {
  bool _enabled = false;
  bool _loading = true;
  Future<void> _load() async {
    final value = await widget.store.setting('whatsapp.order_ticket_enabled', fallback: '0');
    if (mounted) setState(() { _enabled = value == '1'; _loading = false; });
  }
  @override void initState() { super.initState(); _load(); }
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const SectionHeading('Ticket de servicio por WhatsApp', subtitle: 'Esta opción es independiente de los avisos de recepción y listo.'),
    const SizedBox(height: 10),
    GlassCard(child: SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: _enabled,
      onChanged: _loading ? null : (value) async {
        setState(() => _enabled = value);
        await widget.store.saveSetting('whatsapp.order_ticket_enabled', value ? '1' : '0');
      },
      title: const Text('Permitir compartir ticket por WhatsApp', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
      subtitle: const Text('Al liquidar un servicio aparecerá la opción para compartir el ticket como imagen. El taller elige si la usa.', style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
    )),
    const SizedBox(height: 8),
    const Text('Se abrirá el menú de compartir del teléfono. Selecciona WhatsApp y el chat del cliente. No se enviarán mensajes automáticamente.', style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
  ]);
}

class WhatsAppEventsPage extends StatefulWidget { const WhatsAppEventsPage({super.key, required this.store}); final LocalStore store; @override State<WhatsAppEventsPage> createState() => _WhatsAppEventsPageState(); }
class _WhatsAppEventsPageState extends State<WhatsAppEventsPage> { late Future<List<Map<String, Object?>>> _future; @override void initState() { super.initState(); _future = widget.store.whatsappEvents(); } @override Widget build(BuildContext context) => PageFrame(child: Column(children: [const SectionHeading('Eventos de WhatsApp', subtitle: 'Registro local de los tres avisos autorizados'), const SizedBox(height: 10), const GlassCard(child: Text('Estos registros todavía no envían mensajes. La integración con WhatsApp Business Platform requiere configurar un número, credenciales, consentimiento y plantillas; la conversación normal del técnico permanece fuera de eShokFix.', style: TextStyle(fontSize: 10, color: Color(0xFF7D7389), height: 1.4))), const SizedBox(height: 10), Expanded(child: FutureBuilder<List<Map<String, Object?>>>(future: _future, builder: (context, snap) { if (!snap.hasData) return const Center(child: CircularProgressIndicator()); final rows = snap.data!; if (rows.isEmpty) return const EmptyState(title: 'Sin eventos', message: 'Al recibir, marcar listo o entregar un expediente aparecerán aquí.'); return ListView.builder(itemCount: rows.length, itemBuilder: (_, i) { final e = rows[i]; return Padding(padding: const EdgeInsets.only(top: 8), child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Row(children: [const Icon(Icons.chat_bubble_outline, color: eShokPurple), const SizedBox(width: 8), Expanded(child: Text(_str(e['event_type']), style: const TextStyle(fontWeight: FontWeight.w800))), const Text('PENDIENTE', style: TextStyle(fontSize: 8, color: Color(0xFFB47A2C), fontWeight: FontWeight.w900))]), const SizedBox(height: 5), Text('${_str(e['folio'])} · ${_str(e['client_name'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)), const SizedBox(height: 7), Text(_str(e['message']), style: const TextStyle(fontSize: 11))]))); }); }))])); }

class LicensePage extends StatefulWidget {
  const LicensePage({super.key});

  @override
  State<LicensePage> createState() => _LicensePageState();
}

class _LicensePageState extends State<LicensePage> with SingleTickerProviderStateMixin {
  final MultibranchLicenseService _service = MultibranchLicenseService.shared;
  late final AnimationController _fireflies;
  final TextEditingController _keyController = TextEditingController();
  final TextEditingController _gatewayUrlController = TextEditingController();
  MultibranchLicenseState? _license;
  bool _loading = true;
  bool _busy = false;
  bool _showKey = false;
  String? _savedKey;
  String? _message;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fireflies = AnimationController(vsync: this, duration: const Duration(seconds: 5))..repeat();
    _load();
  }

  @override
  void dispose() {
    _fireflies.dispose();
    _gatewayUrlController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final values = await Future.wait<Object?>([
        _service.restore(),
        _service.savedCustomerLicenseKey(),
      ]);
      final license = values[0] as MultibranchLicenseState?;
      final savedKey = values[1] as String?;
      if (!mounted) return;
      setState(() {
        _license = license;
        _savedKey = savedKey;
        _gatewayUrlController.text = license?.serverUrl ?? '';
        if (_keyController.text.isEmpty && savedKey != null) {
          _keyController.text = EshkLicenseKeyInputFormatter.format(savedKey);
        }
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _saveGatewayUrl() async {
    if (_busy || _license == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = 'Comprobando que la nueva URL pertenezca al mismo App Manager…';
    });
    try {
      final updated = await _service.updateActiveServerUrl(
        _gatewayUrlController.text,
      );
      if (!mounted) return;
      setState(() {
        _license = updated;
        _gatewayUrlController.text = updated.serverUrl;
        _message = 'Conexión HTTPS verificada y guardada: ${updated.serverUrl}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _message = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = 'Consultando App Manager y renovando la autorización…';
    });
    try {
      final refreshed = await _service.refreshIfDue(force: true);
      final saved = await _service.savedCustomerLicenseKey();
      if (!mounted) return;
      setState(() {
        _license = refreshed;
        _savedKey = saved;
        _message = refreshed == null
            ? 'No hay una autorización local que renovar.'
            : refreshed.remoteRevoked
                ? 'App Manager informó que este dispositivo fue revocado.'
                : 'Licencia consultada correctamente. La firma local fue verificada.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _message = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recover() async {
    if (_busy) return;
    final current = _license;
    final savedKey = (_savedKey ?? '').trim();
    final enteredKey = _keyController.text.trim();
    final key = enteredKey.isNotEmpty ? enteredKey : savedKey;
    if (key.isEmpty) {
      setState(() => _error = 'Ingresa la clave comercial ESHK para recuperar esta licencia.');
      return;
    }
    if (current?.branchRole == 'secondary') {
      setState(() => _error =
          'Esta es una sucursal secundaria. Solicita una invitación nueva desde el dispositivo principal.');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Recuperar licencia en este dispositivo'),
        content: const Text(
          'App Manager volverá a autorizar este cupo principal usando la clave de la empresa. '
          'Si el identificador local cambió, el único dispositivo principal registrado será sustituido y su autorización anterior dejará de funcionar. '
          'No se agregará una plaza extra.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Recuperar licencia'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
      _message = 'Recuperando el cupo principal en App Manager…';
    });
    try {
      final recovered = await _service.recoverPrimary(licenseKey: key);
      final saved = await _service.savedCustomerLicenseKey();
      if (!mounted) return;
      setState(() {
        _license = recovered;
        _savedKey = saved;
        _keyController.text = saved == null
            ? EshkLicenseKeyInputFormatter.format(key)
            : EshkLicenseKeyInputFormatter.format(saved);
        _message = 'Licencia recuperada. Se conservó el mismo cupo principal.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _message = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyKey() async {
    final raw = (_savedKey ?? '').trim();
    if (raw.isEmpty) return;
    final formatted = EshkLicenseKeyInputFormatter.format(raw);
    await Clipboard.setData(ClipboardData(text: formatted));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Clave de licencia copiada.')),
    );
  }

  String _maskedKey(String key) {
    final formatted = EshkLicenseKeyInputFormatter.format(key);
    final groups = formatted.split('-');
    if (groups.length != 5) return 'Clave guardada';
    return '${groups[0]}-••••-••••-••••-${groups.last}';
  }

  String _capitalizeLicenseDevice(String value) {
    final clean = value.trim();
    if (clean.isEmpty) return 'Dispositivo';
    return clean[0].toUpperCase() + clean.substring(1);
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: 132,
        child: Text(label, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ),
      Expanded(child: Text(value, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface))),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final license = _license;
    final payload = license?.payload ?? const <String, dynamic>{};
    final key = (_savedKey ?? '').trim();
    final valid = license?.syncAuthorized ?? false;
    final status = license == null
        ? 'Sin autorización local'
        : license.remoteRevoked
            ? 'Dispositivo revocado'
            : valid
                ? 'Activa y verificada'
                : 'Autorización vencida o pendiente de renovar';
    final statusColor = license?.remoteRevoked == true
        ? const Color(0xFFB65E69)
        : valid
            ? const Color(0xFF29966F)
            : const Color(0xFFB88945);
    final licenseExpiry = payload['license_expires_at']?.toString();
    final expiryDate = licenseExpiry == null || licenseExpiry.isEmpty
        ? null : DateTime.tryParse(licenseExpiry)?.toLocal();
    final expiry = expiryDate == null ? 'Permanente' : _date(licenseExpiry);
    final remainingDays = expiryDate == null ? null :
        math.max(0, (expiryDate.difference(DateTime.now()).inSeconds / Duration.secondsPerDay).ceil());
    final role = license?.branchRole == 'primary' ? 'Principal' : 'Secundaria';
    final startRaw = payload['license_not_before']?.toString() ??
        payload['issued_at']?.toString();
    final startDate = startRaw == null ? null : DateTime.tryParse(startRaw)?.toUtc();
    final durationDays = startDate != null && expiryDate != null
        ? DateTime.parse(licenseExpiry!).toUtc().difference(startDate).inDays
        : null;
    final profileName = (payload['license_profile_name'] ?? '').toString().toLowerCase();
    final term = [
      payload['license_type'], payload['plan'], payload['term'],
      payload['duration'], payload['term_months'], payload['duration_months'],
      profileName,
    ].whereType<Object>().join(' ').toLowerCase();
    final tier = expiryDate == null || term.contains('permanent') ||
        term.contains('lifetime') || term.contains('vitalicia') ? 'permanent' :
        (durationDays != null && durationDays >= 300 && durationDays <= 430) ||
        term.contains('12') || term.contains('year') || term.contains('anual') ||
        term.contains('año') ? 'year' :
        (durationDays != null && durationDays >= 140 && durationDays <= 230) ||
        term.contains('6') || term.contains('semester') || term.contains('semestr') ? 'six' :
        (durationDays != null && durationDays >= 65 && durationDays <= 125) ||
        term.contains('3') || term.contains('quarter') || term.contains('trimestr') ? 'three' : 'short';
    final colors = switch (tier) {
      'three' => (const Color(0xFF7650B7), const Color(0xFFE8DDFB), const Color(0xFFC7A8FF)),
      'six' => (const Color(0xFF78869A), const Color(0xFFE9EDF3), const Color(0xFFD5DFEC)),
      'year' => (const Color(0xFFB77B16), const Color(0xFFF7E8B9), const Color(0xFFFFD86B)),
      'permanent' => (const Color(0xFF65A9D4), const Color(0xFFE6F6FF), const Color(0xFFB9F0FF)),
      _ => (const Color(0xFF8B68C1), const Color(0xFFF0E9FA), const Color(0xFFD6BFFF)),
    };

    return PageFrame(
      child: ListView(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  colors.$2.withValues(alpha: tier == 'year' ? .22 : .19),
                  Colors.white.withValues(alpha: .84),
                  colors.$2.withValues(alpha: tier == 'permanent' ? .16 : .10),
                ],
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: colors.$1.withValues(alpha: tier == 'year' ? .62 : .48),
                width: 1.25,
              ),
              boxShadow: [
                BoxShadow(color: colors.$1.withValues(alpha: .10), blurRadius: 24, spreadRadius: 0),
                BoxShadow(color: Colors.white.withValues(alpha: .68), blurRadius: 7, spreadRadius: -3),
                if (tier == 'year' || tier == 'permanent')
                  BoxShadow(color: colors.$3.withValues(alpha: .16), blurRadius: 16, spreadRadius: -5),
              ],
            ),
            child: Stack(children: [
              Positioned.fill(child: IgnorePointer(child: AnimatedBuilder(
                animation: _fireflies,
                builder: (context, _) => CustomPaint(
                  painter: _LicenseFirefliesPainter(_fireflies.value, colors.$1, colors.$3),
                ),
              ))),
              Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  AnimatedBuilder(
                    animation: _fireflies,
                    builder: (context, _) {
                      final pulse = .5 + .5 * math.sin(_fireflies.value * math.pi * 2);
                      return Icon(
                        Icons.verified_user_outlined,
                        color: Color.lerp(const Color(0xFFB77B16), Colors.white, .12 + pulse * .48),
                        size: 27,
                        shadows: [
                          Shadow(
                            color: const Color(0xFFFFD86B).withValues(alpha: .18 + pulse * .42),
                            blurRadius: 5 + pulse * 8,
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Text('Estado de la autorización', style: TextStyle(fontWeight: FontWeight.w900)),
                  ),
                  AnimatedBuilder(
                    animation: _fireflies,
                    builder: (context, _) {
                      final pulse = .5 + .5 * math.sin(_fireflies.value * math.pi * 2);
                      final active = valid && license?.remoteRevoked != true;
                      final gold = const Color(0xFFB77B16);
                      final glow = const Color(0xFFFFD86B);
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          gradient: active
                              ? LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color.lerp(const Color(0xFFFFF8E8), Colors.white, .25 + pulse * .55)!,
                                    Color.lerp(const Color(0xFFFFE7A8), Colors.white, .18 + pulse * .42)!,
                                  ],
                                )
                              : null,
                          color: active ? null : statusColor.withValues(alpha: .11),
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: active
                                ? Color.lerp(gold, Colors.white, .18 + pulse * .78)!
                                : statusColor.withValues(alpha: .22),
                            width: 1.1,
                          ),
                          boxShadow: active
                              ? [
                                  BoxShadow(
                                    color: glow.withValues(alpha: .10 + pulse * .30),
                                    blurRadius: 6 + pulse * 10,
                                    spreadRadius: pulse * .8,
                                  ),
                                ]
                              : const [],
                        ),
                        child: Text(
                          status,
                          style: TextStyle(
                            color: active
                                ? const Color(0xFF80550F)
                                : statusColor,
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      );
                    },
                  ),
                ]),
                const SizedBox(height: 13),
                Center(child: Text(
                  (payload['organization_name'] ?? 'Empresa eShokFix').toString().toUpperCase(),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: .5, color: Theme.of(context).colorScheme.onSurface),
                )),
                const SizedBox(height: 4),
                Center(child: Text(
                  role == 'Principal' ? 'Sucursal principal' : 'Sucursal secundaria',
                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                )),
                const SizedBox(height: 13),
                if (license != null) ...[
                  _detail('Sucursal', '${license.branchName} (${license.branchCode})'),
                  _detail('Tipo de dispositivo', role),
                  _detail('Dispositivo', _capitalizeLicenseDevice(payload['device_label']?.toString() ?? 'Dispositivo')),
                  _detail('Límite de sucursales', '${license.branchLimit}'),
                  _detail('Equipos por sucursal', '${license.devicesPerBranch}'),
                  _detail('Vigencia comercial', expiry),
                  if (remainingDays != null) _detail('Días restantes', remainingDays.toString()),
                ] else ...[
                  const Text(
                    'Aún no se encontró una autorización empresarial guardada en este dispositivo.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF81778D), height: 1.4),
                  ),
                ],
              ],
              ),
            ]),
          ),
          if (license != null) ...[
            const SizedBox(height: 10),
            GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Conexión de App Manager',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _gatewayUrlController,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'URL HTTPS del gateway',
                      hintText: 'https://tu-equipo.tailnet.ts.net',
                      helperText: 'Pega la nueva URL del gateway. eShokFix verificará que publique la misma clave de App Manager antes de guardar el cambio, sin reactivar ni modificar tu licencia.',
                      prefixIcon: Icon(Icons.link_outlined),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _saveGatewayUrl,
                      icon: _busy
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.link_rounded),
                      label: const Text('Probar y guardar conexión'),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (key.isNotEmpty)
            GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Clave comercial', style: TextStyle(fontWeight: FontWeight.w900)),
                  const SizedBox(height: 7),
                  Row(children: [
                    Expanded(
                      child: SelectableText(
                        _showKey ? EshkLicenseKeyInputFormatter.format(key) : _maskedKey(key),
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: .3),
                      ),
                    ),
                    IconButton(
                      tooltip: _showKey ? 'Ocultar clave' : 'Mostrar clave',
                      onPressed: () => setState(() => _showKey = !_showKey),
                      icon: Icon(_showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    ),
                    IconButton(
                      tooltip: 'Copiar clave',
                      onPressed: _copyKey,
                      icon: const Icon(Icons.copy_outlined),
                    ),
                  ]),
                  const Text(
                    'Se muestra siempre en formato ESHK-XXXX-XXXX-XXXX-XXXX. También se aceptan claves antiguas sin el prefijo.',
                    style: TextStyle(fontSize: 10, color: Color(0xFF81778D), height: 1.35),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Recuperación y mantenimiento', style: TextStyle(fontWeight: FontWeight.w900)),
                const SizedBox(height: 5),
                const Text(
                  'Permite recuperar la autorización principal si se pierde el almacenamiento seguro del dispositivo. Si el cupo debe liberarse o cambiar de teléfono, App Manager requiere autorización administrativa.',
                  style: TextStyle(fontSize: 10, color: Color(0xFF81778D), height: 1.4),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _keyController,
                  textCapitalization: TextCapitalization.characters,
                  autocorrect: false,
                  enableSuggestions: false,
                  inputFormatters: const [EshkLicenseKeyInputFormatter()],
                  decoration: const InputDecoration(
                    labelText: 'Clave comercial ESHK',
                    hintText: 'ESHK-XXXX-XXXX-XXXX-XXXX',
                    helperText: 'Pega una clave nueva o antigua; el formato se corrige automáticamente.',
                    prefixIcon: Icon(Icons.key_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _recover,
                      icon: _busy
                          ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.settings_backup_restore),
                      label: const Text('Recuperar en este dispositivo'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy || license == null ? null : _refresh,
                      icon: _busy
                          ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.sync),
                      label: const Text('Comprobar licencia'),
                    ),
                  ],
                ),
                if (license?.branchRole == 'secondary') ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Este dispositivo es una sucursal secundaria. Si se pierde su autorización local, el dispositivo principal debe emitir una nueva invitación de sucursal.',
                    style: TextStyle(fontSize: 10, color: Color(0xFF81778D), height: 1.4),
                  ),
                ],
              ],
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 9),
            Text(_message!, style: const TextStyle(fontSize: 11, color: Color(0xFF29966F))),
          ],
          if (_error != null) ...[
            const SizedBox(height: 9),
            Text(_error!, style: const TextStyle(fontSize: 11, color: Color(0xFFB65E69))),
          ],
        ],
      ),
    );
  }
}


class _LicenseFirefliesPainter extends CustomPainter {
  const _LicenseFirefliesPainter(this.progress, this.color, this.highlight);
  final double progress;
  final Color color;
  final Color highlight;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    for (var i = 0; i < 22; i++) {
      final phase = (progress + i * .173) % 1.0;
      final wave = .5 + .5 * math.sin(phase * math.pi * 2);
      final x = size.width * (((i * 41 + 13) % 97) / 97);
      final y = size.height * (((i * 59 + 5) % 89) / 89);
      final center = Offset(x, y);
      final radius = .9 + wave * 1.25;
      canvas.drawCircle(center, radius * 4.2,
        Paint()..color = color.withValues(alpha: .035 + wave * .07)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
      canvas.drawCircle(center, radius * 1.7,
        Paint()..color = highlight.withValues(alpha: .12 + wave * .32)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5));
      canvas.drawCircle(center, .55 + wave * .65,
        Paint()..color = Colors.white.withValues(alpha: .35 + wave * .55));
    }
  }
  @override
  bool shouldRepaint(covariant _LicenseFirefliesPainter old) =>
      old.progress != progress || old.color != color || old.highlight != highlight;
}

class CommunicationPolicyPage extends StatelessWidget {
  const CommunicationPolicyPage({super.key});

  @override
  Widget build(BuildContext context) => PageFrame(
    child: ListView(
      children: const [
        SectionHeading(
          'Política de comunicación',
          subtitle: 'Reglas de los mensajes y avisos relacionados con los expedientes.',
        ),
        SizedBox(height: 12),
        GlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Eventos autorizados',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.move_to_inbox_outlined, color: eShokPurple),
                title: Text('Recepción del equipo'),
                subtitle: Text('Aviso cuando se registra una nueva orden.'),
              ),
              Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.task_alt, color: eShokPurple),
                title: Text('Equipo listo para recoger'),
                subtitle: Text('Aviso cuando el expediente cambia a listo para entrega.'),
              ),
              Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.verified_outlined, color: eShokPurple),
                title: Text('Comprobante y garantía'),
                subtitle: Text('Se genera al registrar la entrega del equipo.'),
              ),
            ],
          ),
        ),
        SizedBox(height: 12),
        GlassCard(
          child: Text(
            'Los estados internos no disparan mensajes. Estos eventos se registran localmente y todavía no envían mensajes de WhatsApp.',
            style: TextStyle(fontSize: 11, color: Color(0xFF7E7489), height: 1.45),
          ),
        ),
      ],
    ),
  );
}


class ServiceCatalogSettings extends StatefulWidget {
  const ServiceCatalogSettings({super.key, required this.store});
  final LocalStore store;
  @override
  State<ServiceCatalogSettings> createState() => _ServiceCatalogSettingsState();
}

class _ServiceCatalogSettingsState extends State<ServiceCatalogSettings> {
  final List<Map<String, Object?>> _services = [];
  List<Map<String, Object?>> _warrantyTypes = [];
  bool _loading = true, _saving = false;

  static const _defaults = <Map<String, Object?>>[
    {'name':'Diagnóstico','charge':'NONE','initial':'DIAGNOSTICO','fixed':0.0,'warranty_type_id':''},
    {'name':'Cambio de pantalla','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
    {'name':'Cambio de batería','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
    {'name':'Centro de carga','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
    {'name':'Liberación / IMEI','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
    {'name':'Mantenimiento','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
    {'name':'Otro servicio','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
  ];

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final values = await Future.wait([
      widget.store.setting('orders.services', fallback: ''),
      widget.store.setting('warranty.types', fallback: '[]'),
    ]);
    try {
      if (values[0].isNotEmpty) {
        _services.addAll((jsonDecode(values[0]) as List)
            .map((entry) => Map<String, Object?>.from(entry as Map)));
      }
    } catch (_) {}
    try {
      _warrantyTypes = (jsonDecode(values[1]) as List)
          .map((entry) => Map<String, Object?>.from(entry as Map)).toList();
    } catch (_) {}
    if (_services.isEmpty) _services.addAll(_defaults.map((item) => Map<String, Object?>.from(item)));
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _edit([Map<String, Object?>? item]) async {
    final name = TextEditingController(text: _str(item?['name']));
    final fixed = TextEditingController(text: _num(item?['fixed']).toStringAsFixed(2));
    String mode = _str(item?['charge'], 'DEPOSIT') == 'FIXED' ? 'FIXED' : 'DEPOSIT';
    String warrantyTypeId = _str(item?['warranty_type_id']);
    if (!_warrantyTypes.any((type) => _str(type['id']) == warrantyTypeId)) warrantyTypeId = '';
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: Text(item == null ? 'Agregar servicio' : 'Editar servicio'),
        content: SizedBox(width: 480, child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Nombre del servicio')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: mode,
              decoration: const InputDecoration(labelText: 'Total de reparación'),
              items: const [
                DropdownMenuItem(value: 'DEPOSIT', child: Text('Capturar total y anticipo')),
                DropdownMenuItem(value: 'FIXED', child: Text('Sugerir tarifa fija')),
              ],
              onChanged: (value) => setDialog(() => mode = value ?? mode),
            ),
            if (mode == 'FIXED') ...[
              const SizedBox(height: 10),
              TextField(controller: fixed, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Importe fijo', prefixText: r'$ ')),
            ],
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: warrantyTypeId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Tipo de garantía'),
              items: [
                const DropdownMenuItem(value: '', child: Text('Sin garantía')),
                ..._warrantyTypes.map((type) => DropdownMenuItem(
                  value: _str(type['id']),
                  child: Text('${_str(type['name'])} · ${_num(type['days']).round()} días', overflow: TextOverflow.ellipsis),
                )),
              ],
              onChanged: (value) => setDialog(() => warrantyTypeId = value ?? ''),
            ),
            const SizedBox(height: 8),
            const Text('Diagnóstico no requiere anticipo. En reparación siempre se captura Total y Anticipo; una tarifa fija solo propone el Total y puede ajustarse.', style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
          ])),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, {
              'name': name.text.trim(),
              'charge': mode,
              'initial': name.text.trim().toLowerCase() == 'diagnóstico' ? 'DIAGNOSTICO' : 'REGISTRADO',
              'fixed': double.tryParse(fixed.text.replaceAll(',', '.')) ?? 0,
              'warranty_type_id': name.text.trim().toLowerCase() == 'diagnóstico' ? '' : warrantyTypeId,
            }),
            child: const Text('Guardar'),
          ),
        ],
      )),
    );
    name.dispose(); fixed.dispose();
    if (result == null || result['name'] == '' || !mounted) return;
    if (_str(result['name']).toLowerCase() == 'diagnóstico') {
      result['charge'] = 'NONE';
      result['initial'] = 'DIAGNOSTICO';
      result['fixed'] = 0.0;
      result['warranty_type_id'] = '';
    }
    setState(() {
      final index = _services.indexWhere((service) => service['name'] == item?['name']);
      if (index >= 0) { _services[index] = result; } else { _services.add(result); }
    });
  }

  Future<void> _remove(Map<String, Object?> item) async {
    if (item['name'] == 'Diagnóstico') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar servicio'),
        content: Text('¿Eliminar "${_str(item['name'])}" del catálogo? Los expedientes existentes no cambiarán.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton.tonal(onPressed: () => Navigator.pop(ctx, true), child: const Text('Eliminar')),
        ],
      ),
    );
    if (confirmed == true) setState(() => _services.remove(item));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.store.saveSetting('orders.services', jsonEncode(_services));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Catálogo de servicios guardado.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo guardar: $error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Define los servicios disponibles al registrar una orden, su regla de cobro y el tipo de garantía que aplicará.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
    const SizedBox(height: 10),
    if (_loading)
      const Center(child: CircularProgressIndicator())
    else
      ..._services.map((service) {
        final matches = _warrantyTypes.where((type) => _str(type['id']) == _str(service['warranty_type_id']));
        final warranty = matches.isEmpty ? null : matches.first;
        final warrantyLabel = warranty == null ? 'Sin garantía' : '${_str(warranty['name'])} · ${_num(warranty['days']).round()} días';
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: GlassCard(child: Row(children: [
            const Icon(Icons.handyman_outlined, color: eShokPurple),
            const SizedBox(width: 9),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_str(service['name']), style: const TextStyle(fontWeight: FontWeight.w800)),
              Text('${service['charge'] == 'NONE' ? 'Diagnóstico · sin anticipo' : service['charge'] == 'FIXED' ? 'Total sugerido · ${_money(_num(service['fixed']))}' : 'Total y anticipo al recibir'} · $warrantyLabel', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ])),
            IconButton(onPressed: _saving ? null : () => _edit(service), icon: const Icon(Icons.edit_outlined)),
            IconButton(onPressed: _saving ? null : () => _remove(service), icon: const Icon(Icons.delete_outline)),
          ])),
        );
      }),
    Wrap(spacing: 8, children: [
      FilledButton.icon(onPressed: _loading || _saving ? null : () => _edit(), icon: const Icon(Icons.add), label: const Text('Agregar servicio')),
      FilledButton.tonalIcon(onPressed: _loading || _saving ? null : _save, icon: const Icon(Icons.save_outlined), label: const Text('Guardar catálogo')),
    ]),
  ]);
}

