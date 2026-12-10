import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:camera/camera.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import '../data/local_store.dart';
import '../data/auth_service.dart';
import '../data/database_backup_service.dart';
import '../data/app_update_service.dart';
import '../data/multibranch_transfer_service.dart';
import '../data/multibranch_license_service.dart';
import '../data/lectura_sync_service.dart';
import '../data/license_key_formatter.dart';
import 'package:flutter/services.dart';
import '../domain/workflow.dart';
import '../domain/financial_rules.dart';
import '../domain/pricing_rules.dart';
import '../domain/pos_checkout_rules.dart';
import '../domain/pos_wholesale_rules.dart';
import 'theme.dart';
import 'brand_logo.dart';
import '../services/app_sound_service.dart';

part 'modules/orders_ui.dart';
part 'modules/clients_inventory_ui.dart';
part 'modules/sales_ui.dart';
part 'modules/finance_ui.dart';
part 'modules/admin_ui.dart';
part 'modules/purchases_ui.dart';
part 'modules/orders_part_ui.dart';
part 'modules/search_notifications_ui.dart';
part 'modules/multibranch_ui.dart';


String _str(Object? v, [String fallback = '']) => v == null ? fallback : '$v';
double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
String _money(Object? v) => NumberFormat.currency(locale: 'es_MX', symbol: r'$').format(_num(v));
String _date(Object? v) {
  if (v == null || '$v'.isEmpty) return 'Sin fecha';
  try { return DateFormat('dd/MM/yyyy · HH:mm').format(DateTime.parse('$v').toLocal()); }
  catch (_) { return '$v'; }
}
String _day(Object? v) {
  if (v == null || '$v'.isEmpty) return 'Sin fecha';
  try { return DateFormat('dd/MM/yyyy').format(DateTime.parse('$v').toLocal()); }
  catch (_) { return '$v'; }
}

Future<Map<String, String>> _ticketBusinessInfo(LocalStore store) async {
  final values = await Future.wait<String>([
    store.setting('shop_name', fallback: 'eShokFix'),
    store.setting('business.phone'),
    store.setting('business.whatsapp'),
    store.setting('business.facebook'),
    store.setting('business.address'),
  ]);
  return {
    'name': values[0].trim().isEmpty ? 'eShokFix' : values[0].trim(),
    'phone': values[1].trim(),
    'whatsapp': values[2].trim(),
    'facebook': values[3].trim(),
    'address': values[4].trim(),
  };
}

List<pw.Widget> _ticketBusinessHeader(Map<String, String> business) => [
  pw.Center(
    child: pw.Text(
      business['name'] ?? 'eShokFix',
      textAlign: pw.TextAlign.center,
      style: const pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold),
    ),
  ),
  if ((business['address'] ?? '').isNotEmpty)
    pw.Center(
      child: pw.Text(
        business['address']!,
        textAlign: pw.TextAlign.center,
        style: const pw.TextStyle(fontSize: 8),
      ),
    ),
  if ((business['phone'] ?? '').isNotEmpty)
    pw.Center(
      child: pw.Text('Tel: ${business['phone']}', style: const pw.TextStyle(fontSize: 8)),
    ),
  if ((business['whatsapp'] ?? '').isNotEmpty)
    pw.Center(
      child: pw.Text('WhatsApp: ${business['whatsapp']}', style: const pw.TextStyle(fontSize: 8)),
    ),
  if ((business['facebook'] ?? '').isNotEmpty)
    pw.Center(
      child: pw.Text('Facebook: ${business['facebook']}', textAlign: pw.TextAlign.center,
        style: const pw.TextStyle(fontSize: 8)),
    ),
];

class EShokFixShell extends StatefulWidget {
  const EShokFixShell({super.key, required this.store, required this.authUser, required this.onLogout});
  final LocalStore store;
  final AuthUser authUser;
  final VoidCallback onLogout;
  @override
  State<EShokFixShell> createState() => _EShokFixShellState();
}

class _EShokFixShellState extends State<EShokFixShell> {
  static const Set<String> _mainViews = {
    'inicio', 'ordenes', 'clientes', 'caja', 'pos', 'mas',
  };

  String _view = 'inicio';
  final List<String> _viewHistory = <String>[];
  final TextEditingController _globalSearchController = TextEditingController();
  String _globalSearchQuery = '';
  late Future<int> _notificationCountFuture;
  Timer? _updateCheckTimer;
  bool _updateCheckInProgress = false;

  @override
  void initState() {
    super.initState();
    _notificationCountFuture = _loadNotificationCount();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkForNewVersionAfterLogin();
    });
    // Check releases while the app remains open on either the primary or a branch.
    _updateCheckTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (mounted) unawaited(_checkForNewVersionAfterLogin());
    });
  }

  Future<void> _checkForNewVersionAfterLogin() async {
    if (_updateCheckInProgress) return;
    _updateCheckInProgress = true;
    try {
      final service = AppUpdateService();
      final installedVersionCode = await service.installedVersionCode();
      final release = await service.latestRelease();
      if (release.versionCode <= installedVersionCode) return;

      const storageKey = 'eshokfix.update.last_notified_version_code';
      const secureStorage = FlutterSecureStorage();
      final notifiedVersion = await secureStorage.read(key: storageKey);
      if (notifiedVersion == release.versionCode.toString()) return;

      // Mark this version before showing the dialog so it is announced once
      // per release, even when the user dismisses the message.
      await secureStorage.write(
        key: storageKey,
        value: release.versionCode.toString(),
      );
      if (!mounted) return;

      final openUpdate = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.system_update_alt, color: eShokPurple, size: 34),
          title: const Text('Nueva actualización disponible'),
          content: Text(
            'eShokFix ${release.version} ya está disponible. '
            'Puedes revisar e instalar la actualización sin borrar los datos locales.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Después'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.download_outlined),
              label: const Text('Ver actualización'),
            ),
          ],
        ),
      );

      if (openUpdate == true && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('Actualizar eShokFix')),
              body: PageFrame(
                child: AppUpdatePage(initialRelease: release),
              ),
            ),
          ),
        );
      }
    } catch (_) {
      // Update checks are best-effort. Offline access and sign-in must not
      // be blocked when GitHub is unavailable.
    } finally {
      _updateCheckInProgress = false;
    }
  }

  Future<int> _loadNotificationCount() async {
    try {
      await widget.store.refreshOperationalNotifications();
      return await widget.store.unreadNotificationCount();
    } catch (_) {
      return 0;
    }
  }

  void _refreshNotificationCount() {
    if (!mounted) return;
    setState(() => _notificationCountFuture = _loadNotificationCount());
  }

  void _onGlobalSearchChanged(String value) {
    if (!_canOpen('busqueda')) {
      _open('busqueda');
      return;
    }
    setState(() {
      _globalSearchQuery = value;
      _view = 'busqueda';
    });
  }

  @override
  void dispose() {
    _updateCheckTimer?.cancel();
    _globalSearchController.dispose();
    super.dispose();
  }
  bool _canOpen(String view) {
    final permission = switch (view) {
      'inicio' => 'dashboard.view',
      'ordenes' || 'nueva_orden' => 'orders.view',
      'clientes' => 'clients.view',
      'inventario' => 'inventory.view',
      'pos' || 'caja' => 'sales.view',
      'cortes' => 'cash.view',
      'compras' => 'purchases.view',
      'garantias' => 'warranties.view',
      'reportes' => 'reports.view',
      'usuarios' => 'users.manage',
      'configuracion' => 'settings.view',
      'whatsapp' || 'licencias' || 'politica' => 'settings.read',
      'multisucursal' => 'settings.manage',
      'busqueda' || 'notificaciones' => 'dashboard.view',
      _ => 'dashboard.view',
    };
    return AuthService.can(widget.authUser.role, permission);
  }

  bool get _canGoBack =>
      _viewHistory.isNotEmpty || !_mainViews.contains(_view);

  void _open(String view) {
    if (!_canOpen(view)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tu rol no tiene permiso para abrir este módulo.')),
      );
      return;
    }
    if (_view == view) return;

    setState(() {
      if (_mainViews.contains(view)) {
        _viewHistory.clear();
      } else {
        _viewHistory.add(_view);
      }
      _view = view;
    });
  }

  void _goBack() {
    if (!_canGoBack || !mounted) return;
    setState(() {
      if (_viewHistory.isNotEmpty) {
        _view = _viewHistory.removeLast();
      } else {
        _view = 'mas';
      }
    });
  }

  int get _selectedNav => switch (_view) {
    'inicio' => 0, 'ordenes' => 1, 'clientes' => 2, 'caja' || 'pos' => 3, _ => 4,
  };


  @override
  Widget build(BuildContext context) {
    Widget page = switch (_view) {
      'inicio' => DashboardPage(store: widget.store, open: _open),
      'ordenes' => OrdersPage(store: widget.store, open: _open),
      'nueva_orden' => NewOrderPage(store: widget.store, onBack: _goBack, onCreated: _goBack),
      'clientes' => ClientsPage(store: widget.store),
      'inventario' => InventoryPage(store: widget.store),
      'pos' || 'caja' => SalesPage(store: widget.store),
      'cortes' => CashPage(store: widget.store),
      'garantias' => WarrantiesPage(store: widget.store),
      'reportes' => ReportsPage(store: widget.store),
      'usuarios' => UsersPage(store: widget.store, currentUser: widget.authUser),
      'configuracion' => SettingsPage(store: widget.store, open: _open),
      'whatsapp' => WhatsAppEventsPage(store: widget.store),
      'licencias' => const LicensePage(),
      'politica' => const CommunicationPolicyPage(),
      'multisucursal' => MultibranchPage(store: widget.store, currentUser: widget.authUser, onLogout: widget.onLogout),
      'compras' => PurchasesPage(store: widget.store),
      'busqueda' => GlobalSearchPage(key: ValueKey(_globalSearchQuery), store: widget.store, open: _open, query: _globalSearchQuery),
      'notificaciones' => NotificationsPage(
        store: widget.store,
        open: _open,
        onChanged: _refreshNotificationCount,
      ),
      _ => MorePage(open: _open, role: widget.authUser.role),
    };
    return PopScope<Object?>(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _goBack();
      },
      child: Scaffold(
      appBar: AppBar(
        leadingWidth: 52,
        leading: _canGoBack
            ? IconButton(
                tooltip: 'Regresar',
                onPressed: _goBack,
                icon: const Icon(Icons.arrow_back),
              )
            : Padding(
                padding: const EdgeInsets.only(left: 8),
                child: PopupMenuButton<String>(
                  tooltip: 'Cuenta de usuario',
                  onSelected: (value) {
                    if (value == 'switch' || value == 'logout') widget.onLogout();
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem<String>(
                      enabled: false,
                      child: Text(widget.authUser.displayName,
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem<String>(
                      value: 'switch',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.switch_account),
                        title: Text('Cambiar de usuario'),
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'logout',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.logout),
                        title: Text('Cerrar sesión'),
                      ),
                    ),
                  ],
                  child: CircleAvatar(
                    radius: 18,
                    backgroundColor: eShokPurpleLight.withValues(alpha: .35),
                    child: const Icon(Icons.person_outline, color: eShokPurple, size: 22),
                  ),
                ),
              ),
        titleSpacing: 6,
        title: _view == 'nueva_orden'
            ? const Text('Recibir equipo', style: TextStyle(fontWeight: FontWeight.w800))
            : SizedBox(
          height: 42,
          child: TextField(
            controller: _globalSearchController,
            textInputAction: TextInputAction.search,
            onTap: () {
              if (_view != 'busqueda') _open('busqueda');
            },
            onChanged: _onGlobalSearchChanged,
            onSubmitted: (_) => _open('busqueda'),
            decoration: InputDecoration(
              hintText: 'Buscar en el taller',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _globalSearchController.text.isEmpty ? null : IconButton(
                tooltip: 'Limpiar búsqueda',
                onPressed: () {
                  _globalSearchController.clear();
                  _onGlobalSearchChanged('');
                },
                icon: const Icon(Icons.close, size: 18),
              ),
              filled: true,
              fillColor: Colors.white,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(15),
                borderSide: const BorderSide(color: eShokBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(15),
                borderSide: const BorderSide(color: eShokBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(15),
                borderSide: const BorderSide(color: eShokPurple, width: 1.5),
              ),
            ),
          ),
        ),
        actions: [
          FutureBuilder<int>(
            future: _notificationCountFuture,
            builder: (context, snapshot) {
              final count = snapshot.data ?? 0;
              return IconButton(
                tooltip: count > 0 ? '$count notificaciones pendientes' : 'Notificaciones',
                onPressed: () => _open('notificaciones'),
                icon: Badge(
                  isLabelVisible: count > 0,
                  label: Text(count > 99 ? '99+' : '$count'),
                  child: const Icon(Icons.notifications_outlined, color: eShokPurple),
                ),
              );
            },
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: page,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedNav,
        onDestinationSelected: (index) => _open(switch (index) {
          0 => 'inicio', 1 => 'ordenes', 2 => 'clientes', 3 => 'caja', _ => 'mas',
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.space_dashboard_outlined), selectedIcon: Icon(Icons.space_dashboard), label: 'Inicio'),
          NavigationDestination(icon: Icon(Icons.assignment_outlined), selectedIcon: Icon(Icons.assignment), label: 'Órdenes'),
          NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'Clientes'),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'Caja'),
          NavigationDestination(icon: Icon(Icons.apps_outlined), selectedIcon: Icon(Icons.apps), label: 'Más'),
        ],
      ),
      ),
    );
  }
}

class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 24)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => SafeArea(child: Padding(padding: padding, child: child));
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: eShokInk)),
      if (subtitle != null) ...[const SizedBox(height: 3), Text(subtitle!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: const Color(0xFF82788E)))],
    ])),
    ?trailing,
  ]);
}

class GlassCard extends StatelessWidget {
  const GlassCard({super.key, required this.child, this.padding = const EdgeInsets.all(15), this.gradient});
  final Widget child;
  final EdgeInsets padding;
  final Gradient? gradient;
  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      gradient: gradient,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: eShokBorder),
      boxShadow: [BoxShadow(color: const Color(0xFF46345F).withValues(alpha: .035), blurRadius: 14, offset: const Offset(0, 5))],
    ),
    child: child,
  );
}

class MetricCard extends StatelessWidget {
  const MetricCard({super.key, required this.title, required this.value, required this.icon, this.tint = eShokPurple, this.caption});
  final String title, value;
  final IconData icon;
  final Color tint;
  final String? caption;
  @override
  Widget build(BuildContext context) => GlassCard(
    padding: const EdgeInsets.all(14),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Container(width: 34, height: 34, decoration: BoxDecoration(color: tint.withValues(alpha: .10), borderRadius: BorderRadius.circular(11)), child: Icon(icon, color: tint, size: 19)), const Spacer(), Icon(Icons.more_horiz, color: Colors.grey.shade400, size: 18)]),
      const SizedBox(height: 10),
      Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: eShokInk)),
      const SizedBox(height: 2),
      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFF766D81), fontWeight: FontWeight.w700)),
      if (caption != null) ...[const SizedBox(height: 5), Text(caption!, style: const TextStyle(fontSize: 9, color: Color(0xFF9A91A4)))],
    ]),
  );
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.store, required this.open});
  final LocalStore store;
  final ValueChanged<String> open;
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}
class _DashboardPageState extends State<DashboardPage> {
  late Future<Map<String, Object?>> _data;
  late Future<List<Map<String, Object?>>> _dailyQuotes;
  Timer? _quoteClock;
  DateTime _quoteClockNow = DateTime.now();
  @override
  void initState() {
    super.initState();
    _refresh();
    _dailyQuotes = _loadDailyQuotes();
    widget.store.dataRevision.addListener(_onStoreDataChanged);
    _quoteClock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final now = DateTime.now();
      if (_quoteDayKey(now) != _quoteDayKey(_quoteClockNow)) {
        setState(() => _quoteClockNow = now);
      } else {
        _quoteClockNow = now;
      }
    });
  }
  String _quoteDayKey(DateTime value) {
    final effective = value.hour < 14 ? value.subtract(const Duration(days: 1)) : value;
    return '${effective.year}-${effective.month}-${effective.day}';
  }
  Future<List<Map<String, Object?>>> _loadDailyQuotes() async {
    try {
      final raw = await rootBundle.loadString('assets/data/daily_quotes.json');
      return (jsonDecode(raw) as List<dynamic>).cast<Map<String, Object?>>();
    } catch (error) { throw StateError('No se pudo cargar el catálogo de frases: $error'); }
  }
  List<Map<String, Object?>> _todayQuotes(List<Map<String, Object?>> catalog) {
    if (catalog.isEmpty) return const [];
    final effective = _quoteClockNow.hour < 14 ? _quoteClockNow.subtract(const Duration(days: 1)) : _quoteClockNow;
    final day = DateTime(effective.year, effective.month, effective.day);
    final dayIndex = day.difference(DateTime(2020, 1, 1)).inDays;
    final selected = ((dayIndex % catalog.length) + catalog.length) % catalog.length;
    return [catalog[selected]];
  }
  void _onStoreDataChanged() { if (mounted) setState(_refresh); }
  void _refresh() => _data = widget.store.dashboard();
  @override
  void dispose() {
    _quoteClock?.cancel();
    widget.store.dataRevision.removeListener(_onStoreDataChanged);
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => PageFrame(child: FutureBuilder<Map<String, Object?>>(
    future: _data,
    builder: (context, snap) {
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final d = snap.data!;
      return RefreshIndicator(onRefresh: () async {
        setState(() { _refresh(); _dailyQuotes = _loadDailyQuotes(); });
      }, child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        FutureBuilder<List<Map<String, Object?>>>(
          future: _dailyQuotes,
          builder: (context, quoteSnap) {
            final quotes = _todayQuotes(quoteSnap.data ?? const []);
            return GlassCard(
              gradient: const LinearGradient(colors: [Color(0xFFF3ECFB), Color(0xFFFFFFFF)], begin: Alignment.topLeft, end: Alignment.bottomRight),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Row(children: [
                  Expanded(child: Text('Tu taller, bajo control', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: eShokInk))),
                  SizedBox(width: 8),
                  SizedBox(width: 106, height: 66, child: BrandLogo(fit: BoxFit.contain)),
                ]),
                const SizedBox(height: 10),
                const SizedBox(height: 12),
                if (quoteSnap.hasError)
                  const Text('No se pudieron cargar las frases. Revisa la instalación de recursos.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF9A3D50)))
                else if (quoteSnap.connectionState == ConnectionState.waiting)
                  const Text('Cargando frase…', style: TextStyle(fontSize: 11, color: Color(0xFF756A85)))
                else if (quotes.isEmpty)
                  const Text('No hay frases disponibles en el catálogo.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF756A85)))
                else ...[
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(width: 3, height: 54, decoration: BoxDecoration(
                      color: eShokPurpleLight, borderRadius: BorderRadius.circular(4))),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('“${_str(quotes.first['text'])}”',
                        style: const TextStyle(fontSize: 14, height: 1.4, color: eShokInk, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 5),
                      Text('${_str(quotes.first['character'])} · ${_str(quotes.first['work'])}',
                        style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
                    ])),
                  ]),
                  const SizedBox(height: 5),
                  Align(alignment: Alignment.centerRight, child: Text('Nueva frase a las 2:00 p. m.',
                    style: TextStyle(fontSize: 9, color: Colors.grey.shade600, fontWeight: FontWeight.w600))),
                ],
                if (_activeDashboardAnnouncement != null) ...[
                  const SizedBox(height: 12),
                  _DashboardAnnouncementCard(announcement: _activeDashboardAnnouncement!),
                ],
              ]),
            );
          },
        ),
        const SizedBox(height: 16),
        const SectionHeading('Resumen operativo', subtitle: 'Indicadores de la base local'),
        const SizedBox(height: 10),
        GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 1.18, children: [
          MetricCard(title: 'Órdenes activas', value: '${d['active']}', icon: Icons.assignment_outlined),
          MetricCard(title: 'Listas para entregar', value: '${d['ready']}', icon: Icons.task_alt, tint: const Color(0xFF279B70)),
          MetricCard(title: 'Clientes registrados', value: '${d['clients']}', icon: Icons.people_outline, tint: const Color(0xFF5288CB)),
          MetricCard(title: 'Stock bajo', value: '${d['low_stock']}', icon: Icons.inventory_2_outlined, tint: const Color(0xFFD58B34)),
        ]),
        const SizedBox(height: 16),
        GlassCard(child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Ingresos registrados hoy', style: TextStyle(fontSize: 11, color: Color(0xFF847A90), fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(_money(d['income_today']), style: const TextStyle(fontSize: 22, color: eShokPurple, fontWeight: FontWeight.w800)),
          ])),
          Container(width: 1, height: 42, color: eShokBorder),
          Expanded(child: Padding(padding: const EdgeInsets.only(left: 15), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Ventas de hoy', style: TextStyle(fontSize: 11, color: Color(0xFF847A90), fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('${d['sales_today']}', style: const TextStyle(fontSize: 22, color: eShokInk, fontWeight: FontWeight.w800)),
          ]))),
        ])),
        const SizedBox(height: 16),
        if (AuthService.can(widget.store.authenticatedUser?.role ?? '', 'reports.view'))
          DashboardReportsCard(store: widget.store, onTap: () => widget.open('reportes')),
        const SizedBox(height: 12),
      ]));
    },
  ));
}

const Map<String, Object?>? _activeDashboardAnnouncement = null;

class _DashboardAnnouncementCard extends StatelessWidget {
  const _DashboardAnnouncementCard({required this.announcement});
  final Map<String, Object?> announcement;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: .8), borderRadius: BorderRadius.circular(14), border: Border.all(color: eShokBorder)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Icon(Icons.campaign_outlined, color: eShokPurple),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_str(announcement['title']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
        const SizedBox(height: 3),
        Text(_str(announcement['message']), style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
      ])),
    ]),
  );
}

class DashboardReportsCard extends StatefulWidget {
  const DashboardReportsCard({super.key, required this.store, required this.onTap});
  final LocalStore store;
  final VoidCallback onTap;
  @override
  State<DashboardReportsCard> createState() => _DashboardReportsCardState();
}
class _DashboardReportsCardState extends State<DashboardReportsCard> {
  late Future<Map<String, double>> _future;
  @override
  void initState() {
    super.initState();
    _future = widget.store.reportTotals();
    widget.store.dataRevision.addListener(_refresh);
  }
  void _refresh() { if (mounted) setState(() => _future = widget.store.reportTotals()); }
  @override
  void dispose() { widget.store.dataRevision.removeListener(_refresh); super.dispose(); }
  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, double>>(
    future: _future,
    builder: (context, snapshot) {
      final values = snapshot.data;
      final orders = values?['orders_total'] ?? 0;
      final sales = values?['sales_total'] ?? 0;
      final maxValue = math.max(orders, sales);
      final orderFraction = maxValue <= 0 ? 0.0 : orders / maxValue;
      final salesFraction = maxValue <= 0 ? 0.0 : sales / maxValue;
      return Material(color: Colors.transparent, child: InkWell(
        onTap: widget.onTap, borderRadius: BorderRadius.circular(18),
        child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Expanded(child: SectionHeading('Reportes del taller', subtitle: 'Vista gráfica de los acumulados')),
            Icon(Icons.arrow_forward_ios, size: 15, color: eShokPurple),
          ]),
          const SizedBox(height: 13),
          if (snapshot.connectionState == ConnectionState.waiting) const LinearProgressIndicator(minHeight: 3)
          else if (snapshot.hasError) const Text('No se pudieron cargar los indicadores.', style: TextStyle(fontSize: 10, color: Color(0xFF81778D)))
          else ...[
            _DashboardReportBar(label: 'Servicios', value: orders, fraction: orderFraction, color: eShokPurple),
            const SizedBox(height: 10),
            _DashboardReportBar(label: 'Ventas POS', value: sales, fraction: salesFraction, color: const Color(0xFF29966F)),
            const SizedBox(height: 10),
            Text('Importes acumulados registrados en este dispositivo', style: TextStyle(fontSize: 9, color: Colors.grey.shade600)),
          ],
        ])),
      ));
    },
  );
}
class _DashboardReportBar extends StatelessWidget {
  const _DashboardReportBar({required this.label, required this.value, required this.fraction, required this.color});
  final String label;
  final double value;
  final double fraction;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [
      Expanded(child: Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF766D81), fontWeight: FontWeight.w700))),
      Text(_money(value), style: const TextStyle(fontSize: 11, color: eShokInk, fontWeight: FontWeight.w800)),
    ]),
    const SizedBox(height: 5),
    ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: fraction, minHeight: 7, backgroundColor: const Color(0xFFF0ECF5), color: color)),
  ]);
}

class OrderListTile extends StatelessWidget {
  const OrderListTile({super.key, required this.order, required this.onTap});
  final Map<String, Object?> order;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final status = _str(order['status']);
    return Padding(padding: const EdgeInsets.only(top: 8), child: Material(
      color: Colors.white, borderRadius: BorderRadius.circular(16),
      child: InkWell(borderRadius: BorderRadius.circular(16), onTap: onTap, child: Container(
        padding: const EdgeInsets.all(13), decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: eShokBorder)),
        child: Row(children: [
          Container(width: 44, height: 44, decoration: BoxDecoration(color: eShokPurpleLight.withValues(alpha: .27), borderRadius: BorderRadius.circular(13)), child: const Icon(Icons.phone_android, color: eShokPurple)),
          const SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_str(order['brand'], 'Equipo')} ${_str(order['model'])}'.trim(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: eShokInk), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3), Text('${_str(order['folio'])}  ·  ${_str(order['client_name'])}', style: const TextStyle(fontSize: 10, color: Color(0xFF8A8095)), maxLines: 1, overflow: TextOverflow.ellipsis),
          ])),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [StatusChip(status: status), const SizedBox(height: 5), Text(_money(order['total']), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800))]),
        ]),
      )),
    ));
  }
}

Color _statusColor(String status) => switch (status) {
  'LISTO' => const Color(0xFF258A62),
  'ENTREGADO' => const Color(0xFF4774B5),
  'CANCELADO' => const Color(0xFFB15B65),
  'ESPERA_AUTORIZACION' || 'ESPERA_REFACCION' => const Color(0xFFC18439),
  'REPARACION' || 'PRUEBAS' => const Color(0xFF7655B3),
  _ => const Color(0xFF64748B),
};

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});
  final String status;
  @override
  Widget build(BuildContext context) {
    final c = _statusColor(status);
    return Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5), decoration: BoxDecoration(color: c.withValues(alpha: .10), borderRadius: BorderRadius.circular(20), border: Border.all(color: c.withValues(alpha: .18))), child: Text(OrderWorkflow.label(status), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: c)));
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, required this.message});
  final String title, message;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 34), child: Column(children: [
    Container(width: 58, height: 58, decoration: BoxDecoration(color: eShokPurpleLight.withValues(alpha: .25), shape: BoxShape.circle), child: const Icon(Icons.inbox_outlined, color: eShokPurple, size: 27)),
    const SizedBox(height: 12), Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: eShokInk)),
    const SizedBox(height: 4), Text(message, style: const TextStyle(fontSize: 11, color: Color(0xFF8A8095)), textAlign: TextAlign.center),
  ]));
}

class MorePage extends StatelessWidget {
  const MorePage({super.key, required this.open, required this.role});
  final ValueChanged<String> open;
  final String role;

  @override
  Widget build(BuildContext context) => PageFrame(child: ListView(children: [
    const SectionHeading('Más módulos', subtitle: 'Herramientas de uso ocasional y administración'),
    const SizedBox(height: 14),
    GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 2,
      childAspectRatio: 1.28,
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      children: [
        if (AuthService.can(role, 'cash.view'))
          _moduleTile(context, 'Cortes de caja', 'Movimientos, efectivo y arqueos', Icons.lock_clock_outlined, 'cortes', open),
        if (AuthService.can(role, 'inventory.view'))
          _moduleTile(context, 'Inventario', 'Productos y existencias', Icons.inventory_2_outlined, 'inventario', open),
        if (AuthService.can(role, 'purchases.view'))
          _moduleTile(context, 'Compras y proveedores', 'Entradas y cuentas por pagar', Icons.local_shipping_outlined, 'compras', open),
        if (AuthService.can(role, 'warranties.view'))
          _moduleTile(context, 'Garantías', 'Vigencia y expedientes', Icons.verified_user_outlined, 'garantias', open),
        if (AuthService.can(role, 'reports.view'))
          _moduleTile(context, 'Reportes', 'Resumen del negocio', Icons.query_stats_outlined, 'reportes', open),
        if (AuthService.can(role, 'settings.read'))
          _moduleTile(context, 'Mi licencia', 'Clave, vigencia y recuperación', Icons.vpn_key_outlined, 'licencias', open),
        if (AuthService.can(role, 'settings.view'))
          _moduleTile(context, 'Configuración', 'Taller, usuarios y sistema', Icons.tune_outlined, 'configuracion', open),
      ],
    ),
    const SizedBox(height: 15),
    GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Estado de esta beta', style: TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 9),
      _statusLine(Icons.check_circle, 'Datos locales SQLite', 'Activo'),
      _statusLine(Icons.check_circle, 'Clientes, órdenes e inventario', 'Operativos'),
      _statusLine(Icons.check_circle, 'POS, caja, garantías y reportes', 'Operación local'),
      _statusLine(Icons.verified_user_outlined, 'Licencias empresariales', 'Administradas por App Manager'),
      _statusLine(Icons.sync_rounded, 'Lectura eShok', 'Clientes, proveedores e inventario'),
      _statusLine(Icons.pending_outlined, 'Órdenes, ventas, compras y caja', 'Adaptadores pendientes'),
      _statusLine(Icons.pending_outlined, 'WhatsApp Cloud API', 'Pendiente de configuración'),
    ])),
  ]));
}
Widget _moduleTile(BuildContext context, String title, String sub, IconData icon, String view, ValueChanged<String> open) => InkWell(
  onTap: () => open(view),
  borderRadius: BorderRadius.circular(18),
  child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Container(width: 40, height: 40, decoration: BoxDecoration(color: eShokPurpleLight.withValues(alpha: .3), borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: eShokPurple)),
    const Spacer(),
    Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
    const SizedBox(height: 3),
    Text(sub, style: const TextStyle(fontSize: 9, color: Color(0xFF8B8296))),
  ])),
);
Widget _statusLine(IconData icon, String title, String state) => Padding(
  padding: const EdgeInsets.only(top: 8),
  child: Row(children: [
    Icon(icon, size: 16, color: icon == Icons.check_circle ? const Color(0xFF29966F) : const Color(0xFFB88945)),
    const SizedBox(width: 8),
    Expanded(child: Text(title, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
    Text(state, style: const TextStyle(fontSize: 9, color: Color(0xFF8B8296))),
  ]),
);




/// Protects the current route while eShokFix awaits an external Android
/// activity started by one of its own workflows (camera, document picker,
/// print sheet or installer). It does not protect ordinary app backgrounding.
class ExternalActivitySessionGuard {
  static const MethodChannel _channel = MethodChannel(
    'com.eshokfix.mobile/session_lifecycle',
  );
  static int _activeOperations = 0;
  static Future<void>? _nativeStart;
  static Future<void> _nativeQueue = Future<void>.value();

  static bool get isActive => _activeOperations > 0;

  static Future<void> _queueNativeState(bool active) {
    final next = _nativeQueue.then((_) async {
      try {
        await _channel.invokeMethod<void>('setExternalActivityActive', {
          'active': active,
        });
      } on MissingPluginException {
        // Unit tests and non-Android embedders have no native lifecycle channel.
      } on PlatformException {
        // The in-memory guard still protects the current Flutter session.
      }
    });
    _nativeQueue = next.catchError((_) {});
    return next;
  }

  static void enter() {
    _activeOperations++;
    if (_activeOperations == 1) {
      _nativeStart = _queueNativeState(true);
    }
  }

  static void leave() {
    if (_activeOperations == 0) return;
    _activeOperations--;
    if (_activeOperations == 0) {
      _nativeStart = null;
      unawaited(_queueNativeState(false));
    }
  }

  static Future<T> run<T>(Future<T> Function() action) async {
    enter();
    try {
      await _nativeStart;
      return await action();
    } finally {
      leave();
    }
  }
}
