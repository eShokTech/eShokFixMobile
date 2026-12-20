import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import '../data/secure_storage.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:camera/camera.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import '../domain/inventory_import_engine.dart';
import '../data/local_store.dart';
import '../data/auth_service.dart';
import '../data/database_backup_service.dart';
import '../data/app_update_service.dart';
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
import '../services/external_activity_session_guard.dart';

part 'modules/orders_ui.dart';
part 'modules/clients_inventory_ui.dart';
part 'modules/inventory_import_ui.dart';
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
    store.setting('shop_name', fallback: ''),
    store.setting('business.phone'),
    store.setting('business.whatsapp'),
    store.setting('business.facebook'),
    store.setting('business.address'),
  ]);
  return {
    'name': values[0].trim(),
    'phone': values[1].trim(),
    'whatsapp': values[2].trim(),
    'facebook': values[3].trim(),
    'address': values[4].trim(),
  };
}

class PrinterBridgeClient {
  PrinterBridgeClient({required this.baseUrl, required this.token});
  final String baseUrl;
  final String token;

  Uri _uri(String path) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final uri = Uri.parse(base + path);
    if (!const {'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) {
      throw ArgumentError('La dirección del puente de impresión no es válida.');
    }
    return uri;
  }

  Future<Map<String, Object?>> _request(String method, String path, [Object? body]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.openUrl(method, _uri(path)).timeout(const Duration(seconds: 10));
      request.headers.set('X-eShok-Token', token);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(const Duration(seconds: 20));
      final raw = await utf8.decodeStream(response).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Puente de impresión HTTP ${response.statusCode}: $raw');
      }
      if (raw.trim().isEmpty) return <String, Object?>{};
      return Map<String, Object?>.from(jsonDecode(raw) as Map);
    } finally {
      client.close(force: true);
    }
  }

  Future<List<String>> printers() async {
    final result = await _request('GET', '/api/v1/printers');
    final rows = result['printers'] as List? ?? const [];
    return rows.whereType<Map>().map((row) => _str(row['name']))
        .where((name) => name.isNotEmpty).toList();
  }

  Future<Map<String, String>> assignments() async {
    final result = await _request('GET', '/api/v1/assignments');
    final raw = result['assignments'];
    if (raw is! Map) return <String, String>{};
    return raw.map((key, value) => MapEntry('$key', _str(value)));
  }

  Future<void> saveAssignments(Map<String, String> assignments) async {
    await _request('PUT', '/api/v1/assignments', {'assignments': assignments});
  }

  Future<void> printPdf(String destination, Uint8List pdfBytes, {String? jobName}) async {
    PdfRaster? firstPage;
    await for (final page in Printing.raster(pdfBytes, pages: const [0], dpi: 180)) {
      firstPage = page;
      break;
    }
    if (firstPage == null) throw StateError('No se pudo convertir el ticket en imagen.');
    final png = await firstPage.toPng();
    await _request('POST', '/api/v1/print', {
      'destination': destination,
      'contentType': 'image/png',
      'dataBase64': base64Encode(png),
      'jobName': jobName ?? 'eShokFix-$destination',
      'copies': 1,
      'landscape': firstPage.width > firstPage.height,
    });
  }
}

Future<void> _printForDestination(
  LocalStore store, {
  required String destination,
  required Future<Uint8List> Function(PdfPageFormat) onLayout,
  String? name,
}) async {
  final bridgeUrl = await store.setting('print.bridge_url');
  final bridgeToken = await appSecureStorage.read(key: 'eshokfix.printer_bridge.token') ?? '';
  if (bridgeUrl.trim().isNotEmpty && bridgeToken.trim().isNotEmpty) {
    final pdfBytes = await onLayout(PdfPageFormat.a4);
    final bridgeDestination = switch (destination) {
      'label' => 'labels',
      'ticket' => 'pos',
      _ => destination,
    };
    await PrinterBridgeClient(baseUrl: bridgeUrl, token: bridgeToken)
        .printPdf(bridgeDestination, pdfBytes, jobName: name);
    return;
  }
  final legacyTicketUrl = await store.setting('print.ticket_printer_url');
  final configuredUrl = await store.setting('print.${destination}_printer_url');
  final printerUrl = configuredUrl.isNotEmpty
      ? configuredUrl
      : (destination == 'service' || destination == 'pos' ? legacyTicketUrl : '');
  if (printerUrl.isNotEmpty) {
    final printers = await Printing.listPrinters();
    Printer? assigned;
    for (final printer in printers) {
      if (printer.url == printerUrl) {
        assigned = printer;
        break;
      }
    }
    if (assigned != null) {
      await Printing.directPrintPdf(
        printer: assigned,
        onLayout: onLayout,
        name: name ?? 'eShokFix-ticket.pdf',
      );
      return;
    }
  }
  await Printing.layoutPdf(onLayout: onLayout, name: name ?? 'eShokFix-ticket.pdf');
}

List<pw.Widget> _ticketBusinessHeader(Map<String, String> business) => [
  if ((business['name'] ?? '').isNotEmpty)
    pw.Center(
      child: pw.Text(
        business['name']!,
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
      final secureStorage = appSecureStorage;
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
      'inicio' || 'cotizacion' => 'dashboard.view',
      'ordenes' || 'nueva_orden' => 'orders.view',
      'clientes' => 'clients.view',
      'inventario' || 'checador_precios' => 'inventory.view',
      'pos' || 'caja' => 'sales.view',
      'cortes' => 'cash.view',
      'proveedores' => 'purchases.view',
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
      'cotizacion' => CotizacionPage(store: widget.store),
      'ordenes' => OrdersPage(store: widget.store, open: _open),
      'nueva_orden' => NewOrderPage(store: widget.store, onBack: _goBack, onCreated: _goBack),
      'clientes' => ClientsPage(store: widget.store),
      'inventario' => InventoryPage(store: widget.store),
      'checador_precios' => PriceCheckerPage(store: widget.store),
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
      'proveedores' => SuppliersPage(store: widget.store),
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
  @override
  void initState() {
    super.initState();
    _refresh();
    _dailyQuotes = _loadDailyQuotes();
    widget.store.dataRevision.addListener(_onStoreDataChanged);
  }
  Future<List<Map<String, Object?>>> _loadDailyQuotes() async {
    try {
      final raw = await rootBundle.loadString('assets/data/daily_quotes.json');
      final catalog = (jsonDecode(raw) as List<dynamic>)
          .cast<Map<String, Object?>>();
      if (catalog.isEmpty) return const [];
      final storage = appSecureStorage;
      final selectedId = await storage.read(
        key: 'eshokfix.dashboard.quote.id',
      );
      final selected = catalog.where(
        (quote) => '${quote['id']}' == selectedId,
      ).toList();
      return [selected.isEmpty ? catalog.first : selected.first];
    } catch (error) { throw StateError('No se pudo cargar el catálogo de frases: $error'); }
  }
  void _onStoreDataChanged() { if (mounted) setState(_refresh); }
  void _refresh() => _data = widget.store.dashboard();
  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreDataChanged);
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => PageFrame(child: FutureBuilder<Map<String, Object?>>(
    future: _data,
    builder: (context, snap) {
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      return RefreshIndicator(onRefresh: () async {
        setState(() { _refresh(); _dailyQuotes = _loadDailyQuotes(); });
      }, child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        FutureBuilder<List<Map<String, Object?>>>(
          future: _dailyQuotes,
          builder: (context, quoteSnap) {
            final quotes = quoteSnap.data ?? const [];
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
        const SectionHeading(
          'Accesos especiales',
          subtitle: 'Herramientas rápidas para atender a tus clientes',
        ),
        const SizedBox(height: 10),
        _SpecialShortcutCard(
          title: 'Cotización',
          description: 'Prepara un precio y compártelo antes de perder al cliente.',
          icon: Icons.request_quote_outlined,
          onTap: () => widget.open('cotizacion'),
        ),
        if (AuthService.can(widget.store.authenticatedUser?.role ?? '', 'inventory.view')) ...[
          const SizedBox(height: 9),
          _SpecialShortcutCard(
            title: 'Checador de precios',
            description: 'Escanea un artículo y consulta su precio sin entrar a Caja.',
            icon: Icons.price_check_outlined,
            onTap: () => widget.open('checador_precios'),
          ),
        ],
        const SizedBox(height: 16),
        if (AuthService.can(widget.store.authenticatedUser?.role ?? '', 'reports.view'))
          DashboardReportsCard(store: widget.store, onTap: () => widget.open('reportes')),
        const SizedBox(height: 12),
      ]));
    },
  ));
}


class _SpecialShortcutCard extends StatelessWidget {
  const _SpecialShortcutCard({
    required this.title,
    required this.description,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String description;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: .94, end: 1),
    duration: const Duration(milliseconds: 420),
    curve: Curves.easeOutBack,
    builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF6C4AB6), Color(0xFF9273D0)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: eShokPurple.withValues(alpha: .18),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .18),
                borderRadius: BorderRadius.circular(17),
              ),
              child: Icon(icon, color: Colors.white, size: 30),
            ),
            const SizedBox(width: 14),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                )),
                const SizedBox(height: 4),
                Text(description, style: TextStyle(
                  color: Colors.white.withValues(alpha: .88),
                  fontSize: 11,
                  height: 1.35,
                )),
              ],
            )),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 25),
          ]),
        ),
      ),
    ),
  );
}

pw.Widget _quotePdfInfoCard(String label, String value) => pw.Container(
  padding: const pw.EdgeInsets.symmetric(vertical: 13, horizontal: 8),
  decoration: pw.BoxDecoration(
    color: PdfColor.fromHex('#F7F3FC'),
    border: pw.Border.all(color: PdfColor.fromHex('#E5DCF2')),
    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
  ),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: [
      pw.Text(label, textAlign: pw.TextAlign.center,
        style: pw.TextStyle(color: PdfColor.fromHex('#766A86'), fontSize: 8, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 6),
      pw.Text(value, textAlign: pw.TextAlign.center,
        style: pw.TextStyle(color: PdfColor.fromHex('#282234'), fontSize: 11, fontWeight: pw.FontWeight.bold)),
    ],
  ),
);

pw.Widget _quotePdfDetail(String label, String value) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.center,
  children: [
    pw.Text(label, textAlign: pw.TextAlign.center,
      style: pw.TextStyle(color: PdfColor.fromHex('#766A86'), fontSize: 8, fontWeight: pw.FontWeight.bold, letterSpacing: 1)),
    pw.SizedBox(height: 5),
    pw.Text(value, textAlign: pw.TextAlign.center,
      style: pw.TextStyle(color: PdfColor.fromHex('#282234'), fontSize: 12, fontWeight: pw.FontWeight.bold)),
  ],
);

class CotizacionPage extends StatefulWidget {
  const CotizacionPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<CotizacionPage> createState() => _CotizacionPageState();
}

class _CotizacionPageState extends State<CotizacionPage> {
  final _formKey = GlobalKey<FormState>();
  final _model = TextEditingController();
  final _service = TextEditingController();
  final _part = TextEditingController();
  final _total = TextEditingController();
  final _whatsapp = TextEditingController();
  DateTime _validUntil = DateTime.now().add(const Duration(days: 7));
  bool _working = false;
  late Future<List<Map<String, Object?>>> _quotationHistoryFuture;

  @override
  void initState() {
    super.initState();
    _quotationHistoryFuture = _loadQuotationHistory();
  }

  @override
  void dispose() {
    _model.dispose();
    _service.dispose();
    _part.dispose();
    _total.dispose();
    _whatsapp.dispose();
    super.dispose();
  }

  String get _formattedValidity => DateFormat('dd/MM/yyyy').format(_validUntil);


  Future<void> _chooseValidity() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final selected = await showDatePicker(
      context: context,
      initialDate: _validUntil.isBefore(today) ? today : _validUntil,
      firstDate: today,
      lastDate: DateTime(now.year + 5),
      helpText: '¿Hasta qué fecha respetamos el precio?',
      cancelText: 'Cancelar',
      confirmText: 'Aceptar',
    );
    if (selected != null && mounted) setState(() => _validUntil = selected);
  }

  bool _validateQuote({bool requireWhatsApp = false}) {
    if (!_formKey.currentState!.validate()) return false;
    if (requireWhatsApp && _whatsapp.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escribe el WhatsApp del cliente para enviar la cotización.')),
      );
      return false;
    }
    return true;
  }

  Future<void> _printQuote() async {
    if (_working || !_validateQuote()) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _working = true);
    try {
      final business = await _ticketBusinessInfo(widget.store);
      final document = pw.Document();
      final amount = double.tryParse(_total.text.trim()) ?? 0;
      document.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(38),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(vertical: 22, horizontal: 18),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#6C4AB6'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(16)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    business['name'] ?? 'Nombre del taller',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 20,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 8),
                  ..._ticketBusinessHeader(business).skip(1),
                  pw.SizedBox(height: 14),
                  pw.Text(
                    'COTIZACIÓN',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 23,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 1.5,
                    ),
                  ),
                  pw.Text(
                    'PROPUESTA DE SERVICIO TÉCNICO',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(color: PdfColors.white, fontSize: 8),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 18),
            pw.Row(
              children: [
                pw.Expanded(child: _quotePdfInfoCard('EMISIÓN', DateFormat('dd/MM/yyyy').format(DateTime.now()))),
                pw.SizedBox(width: 12),
                pw.Expanded(child: _quotePdfInfoCard('VÁLIDA HASTA', _formattedValidity)),
              ],
            ),
            pw.SizedBox(height: 20),
            pw.Text(
              'DETALLES DEL SERVICIO',
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                color: PdfColor.fromHex('#6C4AB6'),
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(vertical: 18, horizontal: 16),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F7F3FC'),
                border: pw.Border.all(color: PdfColor.fromHex('#E5DCF2')),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(14)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    _model.text.trim(),
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(height: 16),
                  _quotePdfDetail('SERVICIO', _service.text.trim()),
                  pw.SizedBox(height: 12),
                  pw.Container(width: 110, height: 1, color: PdfColor.fromHex('#DED4EC')),
                  pw.SizedBox(height: 12),
                  _quotePdfDetail('PIEZA', _part.text.trim().isEmpty ? 'No especificada' : _part.text.trim()),
                ],
              ),
            ),
            pw.SizedBox(height: 18),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(vertical: 20, horizontal: 16),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F0EAF9'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(14)),
                border: pw.Border.all(color: PdfColor.fromHex('#D8C9ED')),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    'INVERSIÓN TOTAL',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#6C4AB6'),
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 1,
                    ),
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    '${_money(amount)} MXN',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#6C4AB6'),
                      fontSize: 27,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    'Mano de obra incluida',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(color: PdfColor.fromHex('#766A86'), fontSize: 9),
                  ),
                ],
              ),
            ),
            pw.Spacer(),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(vertical: 14, horizontal: 12),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#FBF9FD'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(12)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    'PRECIO RESPETADO HASTA EL $_formattedValidity',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#6C4AB6'),
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 8),
                  pw.Text(
                    '¡Gracias por tu preferencia!',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
                  ),
                ],
              ),
            ),
          ],
        ),
      ));
      await ExternalActivitySessionGuard.run(
        () => _printForDestination(widget.store, destination: 'ticket', onLayout: (_) async => document.save()),
      );
    } catch (error) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('No se pudo preparar la impresión: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  static const _quotationHistoryKey = 'quotation_history_v1';

  Future<List<Map<String, Object?>>> _loadQuotationHistory() async {
    final rows = await widget.store.db.query(
      'settings', columns: ['value'],
      where: 'key=?', whereArgs: [_quotationHistoryKey], limit: 1,
    );
    if (rows.isEmpty) return [];
    try {
      final decoded = jsonDecode(rows.first['value'] as String) as List<dynamic>;
      return decoded.whereType<Map>().map((row) =>
        Map<String, Object?>.from(row)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, Object?>> _saveQuotation() async {
    final history = await _loadQuotationHistory();
    final now = DateTime.now();
    final folio = 'COT-${DateFormat('yyyyMMdd').format(now)}-${now.microsecondsSinceEpoch.toString().substring(10)}';
    final amount = double.parse(_total.text.trim());
    final quote = <String, Object?>{
      'folio': folio,
      'created_at': now.toIso8601String(),
      'valid_until': _validUntil.toIso8601String(),
      'model': _model.text.trim(),
      'service': _service.text.trim(),
      'part': _part.text.trim().isEmpty ? 'No especificada' : _part.text.trim(),
      'amount': amount,
      'whatsapp': _whatsapp.text.trim(),
      'status': 'GUARDADA',
    };
    history.insert(0, quote);
    if (history.length > 500) history.removeRange(500, history.length);
    await widget.store.db.execute(
      'INSERT OR REPLACE INTO settings(key, value) VALUES(?, ?)',
      [_quotationHistoryKey, jsonEncode(history)],
    );
    if (mounted) setState(() => _quotationHistoryFuture = _loadQuotationHistory());
    return quote;
  }

  pw.Document _buildQuotationImageDocument(
    Map<String, Object?> quote,
    Map<String, String> business,
  ) {
    final document = pw.Document();
    final purple = PdfColor.fromHex('#6C4AB6');
    final pale = PdfColor.fromHex('#F3EFF9');
    document.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Container(
        width: double.infinity,
        height: double.infinity,
        color: PdfColors.white,
        padding: const pw.EdgeInsets.all(34),
        child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(vertical: 24, horizontal: 18),
            decoration: pw.BoxDecoration(
              color: purple,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(16)),
            ),
            child: pw.Column(children: [
              pw.Text(business['name'] ?? 'Nombre del taller',
                textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(color: PdfColors.white, fontSize: 21, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 8),
              ..._ticketBusinessHeader(business).skip(1),
              pw.SizedBox(height: 14),
              pw.Text('COTIZACIÓN', textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(color: PdfColors.white, fontSize: 24, fontWeight: pw.FontWeight.bold)),
              pw.Text('FOLIO ${quote['folio']}', textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(color: PdfColors.white, fontSize: 9)),
            ]),
          ),
          pw.SizedBox(height: 22),
          pw.Row(children: [
            pw.Expanded(child: _quotePdfInfoCard('EMISIÓN', _day(quote['created_at']))),
            pw.SizedBox(width: 12),
            pw.Expanded(child: _quotePdfInfoCard('VÁLIDA HASTA', _day(quote['valid_until']))),
          ]),
          pw.SizedBox(height: 22),
          pw.Text('DETALLES DEL SERVICIO', textAlign: pw.TextAlign.center,
            style: pw.TextStyle(color: purple, fontSize: 12, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 12),
          pw.Container(width: double.infinity, padding: const pw.EdgeInsets.all(20),
            decoration: pw.BoxDecoration(color: pale, borderRadius: const pw.BorderRadius.all(pw.Radius.circular(14))),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
              pw.Text('${quote['model']}', textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 16),
              _quotePdfDetail('SERVICIO', '${quote['service']}'),
              pw.SizedBox(height: 12),
              pw.Container(width: 110, height: 1, color: PdfColor.fromHex('#DED4EC')),
              pw.SizedBox(height: 12),
              _quotePdfDetail('PIEZA', '${quote['part']}'),
            ]),
          ),
          pw.SizedBox(height: 20),
          pw.Container(width: double.infinity, padding: const pw.EdgeInsets.all(20),
            decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F0EAF9'),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(14))),
            child: pw.Column(children: [
              pw.Text('INVERSIÓN TOTAL', style: pw.TextStyle(color: purple, fontSize: 11, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 7),
              pw.Text('${_money(quote['amount'])} MXN', style: pw.TextStyle(color: purple, fontSize: 28, fontWeight: pw.FontWeight.bold)),
              pw.Text('Mano de obra incluida', style: pw.TextStyle(color: PdfColor.fromHex('#766A86'), fontSize: 9)),
            ]),
          ),
          pw.Spacer(),
          pw.Text('PRECIO RESPETADO HASTA EL ${_day(quote['valid_until'])}',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(color: purple, fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 10),
          pw.Text('¡Gracias por tu preferencia!', style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
        ],
        ),
      ),
    ));
    return document;
  }

  Future<void> _openSavedQuotation(Map<String, Object?> quote) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Cotización ${quote['folio']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 5),
          Text('${quote['model']} · ${_money(quote['amount'])}',
            style: const TextStyle(color: Color(0xFF81778D), fontSize: 12)),
          const SizedBox(height: 14),
          ListTile(leading: const Icon(Icons.visibility_outlined), title: const Text('Ver cotización'),
            onTap: () => Navigator.pop(context, 'view')),
          ListTile(leading: const Icon(Icons.print_outlined), title: const Text('Reimprimir'),
            onTap: () => Navigator.pop(context, 'print')),
          ListTile(leading: const Icon(Icons.chat_outlined), title: const Text('Reenviar imagen por WhatsApp'),
            onTap: () => Navigator.pop(context, 'share')),
        ]),
      )),
    );
    if (!mounted || action == null) return;
    if (action == 'view') {
      await _showSavedQuotationPreview(quote);
    } else if (action == 'print') {
      await _chooseSavedPrintFormat(quote);
    } else if (action == 'share') {
      await _resendSavedQuotation(quote);
    }
  }

  Future<void> _showSavedQuotationPreview(Map<String, Object?> quote) async {
    final business = await _ticketBusinessInfo(widget.store);
    final bytes = await _buildQuotationImageDocument(quote, business).save();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.all(14), child: Text('Cotización ${quote['folio']}',
            style: const TextStyle(fontWeight: FontWeight.w800))),
          Flexible(child: PdfPreview(
            build: (_) async => bytes,
            canChangeOrientation: false,
            canChangePageFormat: false,
            allowPrinting: false,
            allowSharing: false,
            pdfFileName: '${quote['folio']}.pdf',
          )),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar')),
        ]),
      ),
    );
  }

  Future<void> _chooseSavedPrintFormat(Map<String, Object?> quote) async {
    final format = await showModalBottomSheet<double>(
      context: context,
      builder: (context) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.all(16), child: Text('Reimprimir cotización',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        ListTile(title: const Text('Ticket térmico 58 mm'), onTap: () => Navigator.pop(context, 58)),
        ListTile(title: const Text('Ticket térmico 80 mm'), onTap: () => Navigator.pop(context, 80)),
        ListTile(title: const Text('Hoja A4'), onTap: () => Navigator.pop(context, 0)),
      ])),
    );
    if (!mounted || format == null) return;
    if (format == 0) {
      await _printSavedQuotationA4(quote);
    } else {
      await _printSavedQuotationThermal(quote, format);
    }
  }

  Future<void> _printSavedQuotationA4(Map<String, Object?> quote) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final business = await _ticketBusinessInfo(widget.store);
      final bytes = await _buildQuotationImageDocument(quote, business).save();
      await ExternalActivitySessionGuard.run(
        () => _printForDestination(widget.store, destination: 'ticket', onLayout: (_) async => bytes),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo reimprimir: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _printSavedQuotationThermal(
    Map<String, Object?> quote, double widthMm,
  ) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final business = await _ticketBusinessInfo(widget.store);
      final doc = pw.Document();
      final width = widthMm * PdfPageFormat.mm;
      final purple = PdfColor.fromHex('#6C4AB6');
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(width, 240 * PdfPageFormat.mm,
          marginAll: 5 * PdfPageFormat.mm),
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          pw.Text(business['name'] ?? 'Taller', textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: widthMm == 58 ? 12 : 15, fontWeight: pw.FontWeight.bold)),
          if ((business['address'] ?? '').isNotEmpty)
            pw.Text(business['address']!, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7)),
          if ((business['phone'] ?? '').isNotEmpty)
            pw.Text('Tel: ${business['phone']}', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 5),
          pw.Text('COTIZACIÓN', style: pw.TextStyle(color: purple, fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.Text('Folio: ${quote['folio']}', style: const pw.TextStyle(fontSize: 7)),
          pw.Divider(),
          pw.Text('EMISIÓN', style: const pw.TextStyle(fontSize: 7)),
          pw.Text(_day(quote['created_at']), style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 4),
          pw.Text('VÁLIDA HASTA', style: const pw.TextStyle(fontSize: 7)),
          pw.Text(_day(quote['valid_until']), style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(),
          pw.Text(quote['model'].toString(), textAlign: pw.TextAlign.center,
            style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 5),
          pw.Text('SERVICIO', style: pw.TextStyle(color: purple, fontSize: 7, fontWeight: pw.FontWeight.bold)),
          pw.Text(quote['service'].toString(), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 4),
          pw.Text('PIEZA', style: pw.TextStyle(color: purple, fontSize: 7, fontWeight: pw.FontWeight.bold)),
          pw.Text(quote['part'].toString(), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(),
          pw.Text('TOTAL', style: pw.TextStyle(color: purple, fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.Text(_money(quote['amount']), style: pw.TextStyle(color: purple,
            fontSize: widthMm == 58 ? 17 : 20, fontWeight: pw.FontWeight.bold)),
          pw.Text('Mano de obra incluida', style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 12),
          pw.Text('¡Gracias por tu preferencia!', textAlign: pw.TextAlign.center,
            style: const pw.TextStyle(fontSize: 8)),
        ]),
      ));
      await ExternalActivitySessionGuard.run(
        () => Printing.layoutPdf(onLayout: (_) async => doc.save()),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo reimprimir: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _resendSavedQuotation(Map<String, Object?> quote) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await _shareQuotationImage(quote);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo reenviar la cotización: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _shareQuotationImage(Map<String, Object?> quote) async {
    final business = await _ticketBusinessInfo(widget.store);
    final bytes = await _buildQuotationImageDocument(quote, business).save();
    final raster = await Printing.raster(bytes, pages: const [0], dpi: 180).first;
    final png = await raster.toPng();
    final directory = await getTemporaryDirectory();
    final imageFile = File(p.join(directory.path, '${quote['folio']}.png'));
    await imageFile.writeAsBytes(png, flush: true);
    await ExternalActivitySessionGuard.launchAndWaitForResume(() async {
      final opened = await const MethodChannel('com.eshokfix.mobile/share')
          .invokeMethod<bool>('shareQuotationImage', {
        'path': imageFile.path,
        'text': 'Cotización ${quote['folio']} · ${business['name'] ?? 'Taller'}',
        'recipient': quote['whatsapp']?.toString() ?? '',
      });
      return opened == true;
    });
  }

  Future<void> _sendWhatsApp() async {
    if (_working || !_validateQuote(requireWhatsApp: true)) return;
    final digits = _whatsapp.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length != 10 && !(digits.length == 12 && digits.startsWith('52'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escribe un número mexicano válido de 10 dígitos.')),
      );
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _working = true);
    try {
      final quote = await _saveQuotation();
      await _shareQuotationImage(quote);
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Cotización ${quote['folio']} guardada. Elige WhatsApp para compartir la imagen.')),
        );
      }
    } catch (error) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('La cotización quedó guardada, pero no se pudo compartir la imagen: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _printThermalQuote(double widthMm) async {
    if (_working || !_validateQuote()) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _working = true);
    try {
      final quote = await _saveQuotation();
      final business = await _ticketBusinessInfo(widget.store);
      final doc = pw.Document();
      final width = widthMm * PdfPageFormat.mm;
      final purple = PdfColor.fromHex('#6C4AB6');
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(width, 240 * PdfPageFormat.mm, marginAll: 5 * PdfPageFormat.mm),
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          pw.Text(business['name'] ?? 'Taller', textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: widthMm == 58 ? 12 : 15, fontWeight: pw.FontWeight.bold)),
          if ((business['address'] ?? '').isNotEmpty) pw.Text(business['address']!, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7)),
          if ((business['phone'] ?? '').isNotEmpty) pw.Text('Tel: ${business['phone']}', style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 5),
          pw.Text('COTIZACIÓN', style: pw.TextStyle(color: purple, fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.Text('Folio: ${quote['folio']}', style: const pw.TextStyle(fontSize: 7)),
          pw.Divider(),
          pw.Text('EMISIÓN', style: const pw.TextStyle(fontSize: 7)),
          pw.Text(_day(quote['created_at']), style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 4),
          pw.Text('VÁLIDA HASTA', style: const pw.TextStyle(fontSize: 7)),
          pw.Text(_day(quote['valid_until']), style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(),
          pw.Text(quote['model'].toString(), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 5),
          pw.Text('SERVICIO', style: pw.TextStyle(color: purple, fontSize: 7, fontWeight: pw.FontWeight.bold)),
          pw.Text('${quote['service']}', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 4),
          pw.Text('PIEZA', style: pw.TextStyle(color: purple, fontSize: 7, fontWeight: pw.FontWeight.bold)),
          pw.Text('${quote['part']}', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(),
          pw.Text('TOTAL', style: pw.TextStyle(color: purple, fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.Text(_money(quote['amount']), style: pw.TextStyle(color: purple, fontSize: widthMm == 58 ? 17 : 20, fontWeight: pw.FontWeight.bold)),
          pw.Text('Mano de obra incluida', style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 12),
          pw.Text('¡Gracias por tu preferencia!', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8)),
        ]),
      ));
      await ExternalActivitySessionGuard.run(
        () => Printing.layoutPdf(onLayout: (_) async => doc.save()),
      );
    } catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text('No se pudo imprimir la cotización: $error')));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _choosePrintFormat() async {
    final format = await showModalBottomSheet<double>(
      context: context,
      builder: (context) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Formato de impresión', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 12),
          ListTile(leading: const Icon(Icons.receipt_long_outlined), title: const Text('Ticket térmico 58 mm'), onTap: () => Navigator.pop(context, 58)),
          ListTile(leading: const Icon(Icons.receipt_long), title: const Text('Ticket térmico 80 mm'), onTap: () => Navigator.pop(context, 80)),
          ListTile(leading: const Icon(Icons.description_outlined), title: const Text('Hoja A4'), onTap: () => Navigator.pop(context, 0)),
        ]),
      )),
    );
    if (!mounted || format == null) return;
    if (format == 0) {
      await _printQuote();
    } else {
      await _printThermalQuote(format);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
    int maxLines = 1,
  }) => TextFormField(
    controller: controller,
    keyboardType: keyboardType,
    maxLines: maxLines,
    textCapitalization: TextCapitalization.sentences,
    decoration: InputDecoration(labelText: label, hintText: hint),
    validator: validator,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: eShokCanvas,
    appBar: AppBar(title: const Text('Nueva cotización')),
    body: SafeArea(child: Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          const SectionHeading(
            'Datos del equipo',
            subtitle: 'Prepara un precio claro para tu cliente',
          ),
          const SizedBox(height: 12),
          _field(
            _model,
            'Modelo de teléfono',
            hint: 'Ej. Samsung Galaxy A54',
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Indica el modelo del teléfono.'
                : null,
          ),
          const SizedBox(height: 12),
          _field(
            _service,
            'Servicio',
            hint: 'Ej. Cambio de pantalla',
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Describe el servicio.'
                : null,
          ),
          const SizedBox(height: 12),
          _field(_part, 'Pieza', hint: 'Ej. Pantalla OLED / No especificada'),
          const SizedBox(height: 12),
          _field(
            _total,
            'Costo total (incluye mano de obra)',
            hint: '0.00',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (value) {
              final amount = double.tryParse((value ?? '').trim());
              if (amount == null || amount <= 0) return 'Ingresa un costo total válido.';
              return null;
            },
          ),
          const SizedBox(height: 18),
          const SectionHeading('Vigencia de la cotización'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _chooseValidity,
            icon: const Icon(Icons.calendar_month_outlined),
            label: Text('Válida hasta: $_formattedValidity'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
              alignment: Alignment.centerLeft,
            ),
          ),
          const SizedBox(height: 18),
          const SectionHeading(
            'Contacto del cliente',
            subtitle: 'Número de contacto para compartir la imagen de la cotización.',
          ),
          const SizedBox(height: 8),
          _field(
            _whatsapp,
            'WhatsApp del cliente',
            hint: '10 dígitos',
            keyboardType: TextInputType.phone,
          ),
          const SizedBox(height: 20),
          if (_working) const LinearProgressIndicator(),
          Row(children: [
            Expanded(child: OutlinedButton.icon(
              onPressed: _working ? null : _choosePrintFormat,
              icon: const Icon(Icons.print_outlined),
              label: const Text('Imprimir'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            )),
            const SizedBox(width: 10),
            Expanded(child: FilledButton.icon(
              onPressed: _working ? null : _sendWhatsApp,
              icon: const Icon(Icons.chat_outlined),
              label: const Text('Guardar y enviar'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            )),
          ]),
          const SizedBox(height: 10),
          const SizedBox(height: 24),
          const SectionHeading('Cotizaciones guardadas', subtitle: 'Historial de cotizaciones de este dispositivo'),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, Object?>>>(
            future: _quotationHistoryFuture,
            builder: (context, snapshot) {
              final rows = snapshot.data ?? const <Map<String, Object?>>[];
              if (rows.isEmpty) {
                return const Text('Todavía no hay cotizaciones guardadas.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: Color(0xFF81778D)));
              }
              return Column(children: rows.take(20).map((quote) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GlassCard(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _working ? null : () => _openSavedQuotation(quote),
                    child: Row(children: [
                    const Icon(Icons.receipt_long_outlined, color: eShokPurple),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${quote['folio']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11)),
                      Text('${quote['model']} · ${_day(quote['created_at'])}',
                        style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
                    ])),
                    Text(_money(quote['amount']), style: const TextStyle(fontWeight: FontWeight.w800, color: eShokPurple)),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right, color: Color(0xFF81778D)),
                  ]),
                  ),
                ),
              )).toList());
            },
          ),
          const SizedBox(height: 14),
          const Text(
            'El importe mostrado es el precio final para el cliente e incluye la mano de obra.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, color: Color(0xFF81778D)),
          ),
        ],
      ),
    )),
  );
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
          _moduleTile(context, 'Proveedores', 'Directorio y datos de contacto', Icons.local_shipping_outlined, 'proveedores', open),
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
      _statusLine(Icons.check_circle, 'Órdenes, ventas y caja', 'Operación local'),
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
), '');
    final uri = Uri.parse('$base$path');
    if (!const {'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) {
      throw ArgumentError('La dirección del puente de impresión no es válida.');
    }
    return uri;
  }

  Future<Map<String, Object?>> _request(String method, String path, [Object? body]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.openUrl(method, _uri(path)).timeout(const Duration(seconds: 10));
      request.headers.set('X-eShok-Token', token);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(const Duration(seconds: 20));
      final raw = await utf8.decodeStream(response).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Puente de impresión HTTP ${response.statusCode}: $raw');
      }
      if (raw.trim().isEmpty) return <String, Object?>{};
      return Map<String, Object?>.from(jsonDecode(raw) as Map);
    } finally {
      client.close(force: true);
    }
  }

  Future<List<String>> printers() async {
    final result = await _request('GET', '/api/v1/printers');
    final rows = (result['printers'] as List? ?? const []);
    return rows.whereType<Map>().map((row) => _str(row['name']))
        .where((name) => name.isNotEmpty).toList();
  }

  Future<Map<String, String>> assignments() async {
    final result = await _request('GET', '/api/v1/assignments');
    final raw = result['assignments'];
    if (raw is! Map) return <String, String>{};
    return raw.map((key, value) => MapEntry('$key', _str(value)));
  }

  Future<void> saveAssignments(Map<String, String> assignments) async {
    await _request('PUT', '/api/v1/assignments', {'assignments': assignments});
  }

  Future<void> printPdf(String destination, Uint8List pdfBytes, {String? jobName}) async {
    PdfRaster? firstPage;
    await for (final page in Printing.raster(pdfBytes, pages: const [0], dpi: 180)) {
      firstPage = page;
      break;
    }
    if (firstPage == null) throw StateError('No se pudo convertir el ticket en imagen.');
    final png = await firstPage.toPng();
    await _request('POST', '/api/v1/print', {
      'destination': destination,
      'contentType': 'image/png',
      'dataBase64': base64Encode(png),
      'jobName': jobName ?? 'eShokFix-$destination',
      'copies': 1,
    });
  }
}

Future<void> _printForDestination(
  LocalStore store, {
  required String destination,
  required Future<Uint8List> Function(PdfPageFormat) onLayout,
  String? name,
}) async {
  final legacyTicketUrl = await store.setting('print.ticket_printer_url');
  final configuredUrl = await store.setting('print.${destination}_printer_url');
  final printerUrl = configuredUrl.isNotEmpty
      ? configuredUrl
      : (destination == 'service' || destination == 'pos' ? legacyTicketUrl : '');
  if (printerUrl.isNotEmpty) {
    final printers = await Printing.listPrinters();
    Printer? assigned;
    for (final printer in printers) {
      if (printer.url == printerUrl) {
        assigned = printer;
        break;
      }
    }
    if (assigned != null) {
      await Printing.directPrintPdf(
        printer: assigned,
        onLayout: onLayout,
        name: name ?? 'eShokFix-ticket.pdf',
      );
      return;
    }
  }
  // Keep printing available if the assigned printer is offline or unavailable.
  await Printing.layoutPdf(onLayout: onLayout, name: name ?? 'eShokFix-ticket.pdf');
}

List<pw.Widget> _ticketBusinessHeader(Map<String, String> business) => [
  if ((business['name'] ?? '').isNotEmpty)
    pw.Center(
      child: pw.Text(
        business['name']!,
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
      final secureStorage = appSecureStorage;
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
      'inicio' || 'cotizacion' => 'dashboard.view',
      'ordenes' || 'nueva_orden' => 'orders.view',
      'clientes' => 'clients.view',
      'inventario' || 'checador_precios' => 'inventory.view',
      'pos' || 'caja' => 'sales.view',
      'cortes' => 'cash.view',
      'proveedores' => 'purchases.view',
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
      'cotizacion' => CotizacionPage(store: widget.store),
      'ordenes' => OrdersPage(store: widget.store, open: _open),
      'nueva_orden' => NewOrderPage(store: widget.store, onBack: _goBack, onCreated: _goBack),
      'clientes' => ClientsPage(store: widget.store),
      'inventario' => InventoryPage(store: widget.store),
      'checador_precios' => PriceCheckerPage(store: widget.store),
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
      'proveedores' => SuppliersPage(store: widget.store),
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
  @override
  void initState() {
    super.initState();
    _refresh();
    _dailyQuotes = _loadDailyQuotes();
    widget.store.dataRevision.addListener(_onStoreDataChanged);
  }
  Future<List<Map<String, Object?>>> _loadDailyQuotes() async {
    try {
      final raw = await rootBundle.loadString('assets/data/daily_quotes.json');
      final catalog = (jsonDecode(raw) as List<dynamic>)
          .cast<Map<String, Object?>>();
      if (catalog.isEmpty) return const [];
      final storage = appSecureStorage;
      final selectedId = await storage.read(
        key: 'eshokfix.dashboard.quote.id',
      );
      final selected = catalog.where(
        (quote) => '${quote['id']}' == selectedId,
      ).toList();
      return [selected.isEmpty ? catalog.first : selected.first];
    } catch (error) { throw StateError('No se pudo cargar el catálogo de frases: $error'); }
  }
  void _onStoreDataChanged() { if (mounted) setState(_refresh); }
  void _refresh() => _data = widget.store.dashboard();
  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreDataChanged);
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => PageFrame(child: FutureBuilder<Map<String, Object?>>(
    future: _data,
    builder: (context, snap) {
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      return RefreshIndicator(onRefresh: () async {
        setState(() { _refresh(); _dailyQuotes = _loadDailyQuotes(); });
      }, child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        FutureBuilder<List<Map<String, Object?>>>(
          future: _dailyQuotes,
          builder: (context, quoteSnap) {
            final quotes = quoteSnap.data ?? const [];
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
        const SectionHeading(
          'Accesos especiales',
          subtitle: 'Herramientas rápidas para atender a tus clientes',
        ),
        const SizedBox(height: 10),
        _SpecialShortcutCard(
          title: 'Cotización',
          description: 'Prepara un precio y compártelo antes de perder al cliente.',
          icon: Icons.request_quote_outlined,
          onTap: () => widget.open('cotizacion'),
        ),
        if (AuthService.can(widget.store.authenticatedUser?.role ?? '', 'inventory.view')) ...[
          const SizedBox(height: 9),
          _SpecialShortcutCard(
            title: 'Checador de precios',
            description: 'Escanea un artículo y consulta su precio sin entrar a Caja.',
            icon: Icons.price_check_outlined,
            onTap: () => widget.open('checador_precios'),
          ),
        ],
        const SizedBox(height: 16),
        if (AuthService.can(widget.store.authenticatedUser?.role ?? '', 'reports.view'))
          DashboardReportsCard(store: widget.store, onTap: () => widget.open('reportes')),
        const SizedBox(height: 12),
      ]));
    },
  ));
}


class _SpecialShortcutCard extends StatelessWidget {
  const _SpecialShortcutCard({
    required this.title,
    required this.description,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String description;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: .94, end: 1),
    duration: const Duration(milliseconds: 420),
    curve: Curves.easeOutBack,
    builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF6C4AB6), Color(0xFF9273D0)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: eShokPurple.withValues(alpha: .18),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .18),
                borderRadius: BorderRadius.circular(17),
              ),
              child: Icon(icon, color: Colors.white, size: 30),
            ),
            const SizedBox(width: 14),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                )),
                const SizedBox(height: 4),
                Text(description, style: TextStyle(
                  color: Colors.white.withValues(alpha: .88),
                  fontSize: 11,
                  height: 1.35,
                )),
              ],
            )),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 25),
          ]),
        ),
      ),
    ),
  );
}

pw.Widget _quotePdfInfoCard(String label, String value) => pw.Container(
  padding: const pw.EdgeInsets.symmetric(vertical: 13, horizontal: 8),
  decoration: pw.BoxDecoration(
    color: PdfColor.fromHex('#F7F3FC'),
    border: pw.Border.all(color: PdfColor.fromHex('#E5DCF2')),
    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
  ),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: [
      pw.Text(label, textAlign: pw.TextAlign.center,
        style: pw.TextStyle(color: PdfColor.fromHex('#766A86'), fontSize: 8, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 6),
      pw.Text(value, textAlign: pw.TextAlign.center,
        style: pw.TextStyle(color: PdfColor.fromHex('#282234'), fontSize: 11, fontWeight: pw.FontWeight.bold)),
    ],
  ),
);

pw.Widget _quotePdfDetail(String label, String value) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.center,
  children: [
    pw.Text(label, textAlign: pw.TextAlign.center,
      style: pw.TextStyle(color: PdfColor.fromHex('#766A86'), fontSize: 8, fontWeight: pw.FontWeight.bold, letterSpacing: 1)),
    pw.SizedBox(height: 5),
    pw.Text(value, textAlign: pw.TextAlign.center,
      style: pw.TextStyle(color: PdfColor.fromHex('#282234'), fontSize: 12, fontWeight: pw.FontWeight.bold)),
  ],
);

class CotizacionPage extends StatefulWidget {
  const CotizacionPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<CotizacionPage> createState() => _CotizacionPageState();
}

class _CotizacionPageState extends State<CotizacionPage> {
  final _formKey = GlobalKey<FormState>();
  final _model = TextEditingController();
  final _service = TextEditingController();
  final _part = TextEditingController();
  final _total = TextEditingController();
  final _whatsapp = TextEditingController();
  DateTime _validUntil = DateTime.now().add(const Duration(days: 7));
  bool _working = false;
  late Future<List<Map<String, Object?>>> _quotationHistoryFuture;

  @override
  void initState() {
    super.initState();
    _quotationHistoryFuture = _loadQuotationHistory();
  }

  @override
  void dispose() {
    _model.dispose();
    _service.dispose();
    _part.dispose();
    _total.dispose();
    _whatsapp.dispose();
    super.dispose();
  }

  String get _formattedValidity => DateFormat('dd/MM/yyyy').format(_validUntil);


  Future<void> _chooseValidity() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final selected = await showDatePicker(
      context: context,
      initialDate: _validUntil.isBefore(today) ? today : _validUntil,
      firstDate: today,
      lastDate: DateTime(now.year + 5),
      helpText: '¿Hasta qué fecha respetamos el precio?',
      cancelText: 'Cancelar',
      confirmText: 'Aceptar',
    );
    if (selected != null && mounted) setState(() => _validUntil = selected);
  }

  bool _validateQuote({bool requireWhatsApp = false}) {
    if (!_formKey.currentState!.validate()) return false;
    if (requireWhatsApp && _whatsapp.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escribe el WhatsApp del cliente para enviar la cotización.')),
      );
      return false;
    }
    return true;
  }

  Future<void> _printQuote() async {
    if (_working || !_validateQuote()) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _working = true);
    try {
      final business = await _ticketBusinessInfo(widget.store);
      final document = pw.Document();
      final amount = double.tryParse(_total.text.trim()) ?? 0;
      document.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(38),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(vertical: 22, horizontal: 18),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#6C4AB6'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(16)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    business['name'] ?? 'Nombre del taller',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 20,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 8),
                  ..._ticketBusinessHeader(business).skip(1),
                  pw.SizedBox(height: 14),
                  pw.Text(
                    'COTIZACIÓN',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 23,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 1.5,
                    ),
                  ),
                  pw.Text(
                    'PROPUESTA DE SERVICIO TÉCNICO',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(color: PdfColors.white, fontSize: 8),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 18),
            pw.Row(
              children: [
                pw.Expanded(child: _quotePdfInfoCard('EMISIÓN', DateFormat('dd/MM/yyyy').format(DateTime.now()))),
                pw.SizedBox(width: 12),
                pw.Expanded(child: _quotePdfInfoCard('VÁLIDA HASTA', _formattedValidity)),
              ],
            ),
            pw.SizedBox(height: 20),
            pw.Text(
              'DETALLES DEL SERVICIO',
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                color: PdfColor.fromHex('#6C4AB6'),
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(vertical: 18, horizontal: 16),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F7F3FC'),
                border: pw.Border.all(color: PdfColor.fromHex('#E5DCF2')),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(14)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    _model.text.trim(),
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(height: 16),
                  _quotePdfDetail('SERVICIO', _service.text.trim()),
                  pw.SizedBox(height: 12),
                  pw.Container(width: 110, height: 1, color: PdfColor.fromHex('#DED4EC')),
                  pw.SizedBox(height: 12),
                  _quotePdfDetail('PIEZA', _part.text.trim().isEmpty ? 'No especificada' : _part.text.trim()),
                ],
              ),
            ),
            pw.SizedBox(height: 18),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(vertical: 20, horizontal: 16),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F0EAF9'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(14)),
                border: pw.Border.all(color: PdfColor.fromHex('#D8C9ED')),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    'INVERSIÓN TOTAL',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#6C4AB6'),
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 1,
                    ),
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    '${_money(amount)} MXN',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#6C4AB6'),
                      fontSize: 27,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    'Mano de obra incluida',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(color: PdfColor.fromHex('#766A86'), fontSize: 9),
                  ),
                ],
              ),
            ),
            pw.Spacer(),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(vertical: 14, horizontal: 12),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#FBF9FD'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(12)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    'PRECIO RESPETADO HASTA EL $_formattedValidity',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      color: PdfColor.fromHex('#6C4AB6'),
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 8),
                  pw.Text(
                    '¡Gracias por tu preferencia!',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
                  ),
                ],
              ),
            ),
          ],
        ),
      ));
      await ExternalActivitySessionGuard.run(
        () => _printForDestination(widget.store, destination: 'ticket', onLayout: (_) async => document.save()),
      );
    } catch (error) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('No se pudo preparar la impresión: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  static const _quotationHistoryKey = 'quotation_history_v1';

  Future<List<Map<String, Object?>>> _loadQuotationHistory() async {
    final rows = await widget.store.db.query(
      'settings', columns: ['value'],
      where: 'key=?', whereArgs: [_quotationHistoryKey], limit: 1,
    );
    if (rows.isEmpty) return [];
    try {
      final decoded = jsonDecode(rows.first['value'] as String) as List<dynamic>;
      return decoded.whereType<Map>().map((row) =>
        Map<String, Object?>.from(row)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, Object?>> _saveQuotation() async {
    final history = await _loadQuotationHistory();
    final now = DateTime.now();
    final folio = 'COT-${DateFormat('yyyyMMdd').format(now)}-${now.microsecondsSinceEpoch.toString().substring(10)}';
    final amount = double.parse(_total.text.trim());
    final quote = <String, Object?>{
      'folio': folio,
      'created_at': now.toIso8601String(),
      'valid_until': _validUntil.toIso8601String(),
      'model': _model.text.trim(),
      'service': _service.text.trim(),
      'part': _part.text.trim().isEmpty ? 'No especificada' : _part.text.trim(),
      'amount': amount,
      'whatsapp': _whatsapp.text.trim(),
      'status': 'GUARDADA',
    };
    history.insert(0, quote);
    if (history.length > 500) history.removeRange(500, history.length);
    await widget.store.db.execute(
      'INSERT OR REPLACE INTO settings(key, value) VALUES(?, ?)',
      [_quotationHistoryKey, jsonEncode(history)],
    );
    if (mounted) setState(() => _quotationHistoryFuture = _loadQuotationHistory());
    return quote;
  }

  pw.Document _buildQuotationImageDocument(
    Map<String, Object?> quote,
    Map<String, String> business,
  ) {
    final document = pw.Document();
    final purple = PdfColor.fromHex('#6C4AB6');
    final pale = PdfColor.fromHex('#F3EFF9');
    document.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Container(
        width: double.infinity,
        height: double.infinity,
        color: PdfColors.white,
        padding: const pw.EdgeInsets.all(34),
        child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(vertical: 24, horizontal: 18),
            decoration: pw.BoxDecoration(
              color: purple,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(16)),
            ),
            child: pw.Column(children: [
              pw.Text(business['name'] ?? 'Nombre del taller',
                textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(color: PdfColors.white, fontSize: 21, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 8),
              ..._ticketBusinessHeader(business).skip(1),
              pw.SizedBox(height: 14),
              pw.Text('COTIZACIÓN', textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(color: PdfColors.white, fontSize: 24, fontWeight: pw.FontWeight.bold)),
              pw.Text('FOLIO ${quote['folio']}', textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(color: PdfColors.white, fontSize: 9)),
            ]),
          ),
          pw.SizedBox(height: 22),
          pw.Row(children: [
            pw.Expanded(child: _quotePdfInfoCard('EMISIÓN', _day(quote['created_at']))),
            pw.SizedBox(width: 12),
            pw.Expanded(child: _quotePdfInfoCard('VÁLIDA HASTA', _day(quote['valid_until']))),
          ]),
          pw.SizedBox(height: 22),
          pw.Text('DETALLES DEL SERVICIO', textAlign: pw.TextAlign.center,
            style: pw.TextStyle(color: purple, fontSize: 12, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 12),
          pw.Container(width: double.infinity, padding: const pw.EdgeInsets.all(20),
            decoration: pw.BoxDecoration(color: pale, borderRadius: const pw.BorderRadius.all(pw.Radius.circular(14))),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
              pw.Text('${quote['model']}', textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 16),
              _quotePdfDetail('SERVICIO', '${quote['service']}'),
              pw.SizedBox(height: 12),
              pw.Container(width: 110, height: 1, color: PdfColor.fromHex('#DED4EC')),
              pw.SizedBox(height: 12),
              _quotePdfDetail('PIEZA', '${quote['part']}'),
            ]),
          ),
          pw.SizedBox(height: 20),
          pw.Container(width: double.infinity, padding: const pw.EdgeInsets.all(20),
            decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F0EAF9'),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(14))),
            child: pw.Column(children: [
              pw.Text('INVERSIÓN TOTAL', style: pw.TextStyle(color: purple, fontSize: 11, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 7),
              pw.Text('${_money(quote['amount'])} MXN', style: pw.TextStyle(color: purple, fontSize: 28, fontWeight: pw.FontWeight.bold)),
              pw.Text('Mano de obra incluida', style: pw.TextStyle(color: PdfColor.fromHex('#766A86'), fontSize: 9)),
            ]),
          ),
          pw.Spacer(),
          pw.Text('PRECIO RESPETADO HASTA EL ${_day(quote['valid_until'])}',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(color: purple, fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 10),
          pw.Text('¡Gracias por tu preferencia!', style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
        ],
        ),
      ),
    ));
    return document;
  }

  Future<void> _openSavedQuotation(Map<String, Object?> quote) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Cotización ${quote['folio']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 5),
          Text('${quote['model']} · ${_money(quote['amount'])}',
            style: const TextStyle(color: Color(0xFF81778D), fontSize: 12)),
          const SizedBox(height: 14),
          ListTile(leading: const Icon(Icons.visibility_outlined), title: const Text('Ver cotización'),
            onTap: () => Navigator.pop(context, 'view')),
          ListTile(leading: const Icon(Icons.print_outlined), title: const Text('Reimprimir'),
            onTap: () => Navigator.pop(context, 'print')),
          ListTile(leading: const Icon(Icons.chat_outlined), title: const Text('Reenviar imagen por WhatsApp'),
            onTap: () => Navigator.pop(context, 'share')),
        ]),
      )),
    );
    if (!mounted || action == null) return;
    if (action == 'view') {
      await _showSavedQuotationPreview(quote);
    } else if (action == 'print') {
      await _chooseSavedPrintFormat(quote);
    } else if (action == 'share') {
      await _resendSavedQuotation(quote);
    }
  }

  Future<void> _showSavedQuotationPreview(Map<String, Object?> quote) async {
    final business = await _ticketBusinessInfo(widget.store);
    final bytes = await _buildQuotationImageDocument(quote, business).save();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.all(14), child: Text('Cotización ${quote['folio']}',
            style: const TextStyle(fontWeight: FontWeight.w800))),
          Flexible(child: PdfPreview(
            build: (_) async => bytes,
            canChangeOrientation: false,
            canChangePageFormat: false,
            allowPrinting: false,
            allowSharing: false,
            pdfFileName: '${quote['folio']}.pdf',
          )),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar')),
        ]),
      ),
    );
  }

  Future<void> _chooseSavedPrintFormat(Map<String, Object?> quote) async {
    final format = await showModalBottomSheet<double>(
      context: context,
      builder: (context) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.all(16), child: Text('Reimprimir cotización',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        ListTile(title: const Text('Ticket térmico 58 mm'), onTap: () => Navigator.pop(context, 58)),
        ListTile(title: const Text('Ticket térmico 80 mm'), onTap: () => Navigator.pop(context, 80)),
        ListTile(title: const Text('Hoja A4'), onTap: () => Navigator.pop(context, 0)),
      ])),
    );
    if (!mounted || format == null) return;
    if (format == 0) {
      await _printSavedQuotationA4(quote);
    } else {
      await _printSavedQuotationThermal(quote, format);
    }
  }

  Future<void> _printSavedQuotationA4(Map<String, Object?> quote) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final business = await _ticketBusinessInfo(widget.store);
      final bytes = await _buildQuotationImageDocument(quote, business).save();
      await ExternalActivitySessionGuard.run(
        () => _printForDestination(widget.store, destination: 'ticket', onLayout: (_) async => bytes),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo reimprimir: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _printSavedQuotationThermal(
    Map<String, Object?> quote, double widthMm,
  ) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final business = await _ticketBusinessInfo(widget.store);
      final doc = pw.Document();
      final width = widthMm * PdfPageFormat.mm;
      final purple = PdfColor.fromHex('#6C4AB6');
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(width, 240 * PdfPageFormat.mm,
          marginAll: 5 * PdfPageFormat.mm),
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          pw.Text(business['name'] ?? 'Taller', textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: widthMm == 58 ? 12 : 15, fontWeight: pw.FontWeight.bold)),
          if ((business['address'] ?? '').isNotEmpty)
            pw.Text(business['address']!, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7)),
          if ((business['phone'] ?? '').isNotEmpty)
            pw.Text('Tel: ${business['phone']}', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 5),
          pw.Text('COTIZACIÓN', style: pw.TextStyle(color: purple, fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.Text('Folio: ${quote['folio']}', style: const pw.TextStyle(fontSize: 7)),
          pw.Divider(),
          pw.Text('EMISIÓN', style: const pw.TextStyle(fontSize: 7)),
          pw.Text(_day(quote['created_at']), style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 4),
          pw.Text('VÁLIDA HASTA', style: const pw.TextStyle(fontSize: 7)),
          pw.Text(_day(quote['valid_until']), style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(),
          pw.Text(quote['model'].toString(), textAlign: pw.TextAlign.center,
            style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 5),
          pw.Text('SERVICIO', style: pw.TextStyle(color: purple, fontSize: 7, fontWeight: pw.FontWeight.bold)),
          pw.Text(quote['service'].toString(), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 4),
          pw.Text('PIEZA', style: pw.TextStyle(color: purple, fontSize: 7, fontWeight: pw.FontWeight.bold)),
          pw.Text(quote['part'].toString(), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(),
          pw.Text('TOTAL', style: pw.TextStyle(color: purple, fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.Text(_money(quote['amount']), style: pw.TextStyle(color: purple,
            fontSize: widthMm == 58 ? 17 : 20, fontWeight: pw.FontWeight.bold)),
          pw.Text('Mano de obra incluida', style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 12),
          pw.Text('¡Gracias por tu preferencia!', textAlign: pw.TextAlign.center,
            style: const pw.TextStyle(fontSize: 8)),
        ]),
      ));
      await ExternalActivitySessionGuard.run(
        () => Printing.layoutPdf(onLayout: (_) async => doc.save()),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo reimprimir: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _resendSavedQuotation(Map<String, Object?> quote) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await _shareQuotationImage(quote);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo reenviar la cotización: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _shareQuotationImage(Map<String, Object?> quote) async {
    final business = await _ticketBusinessInfo(widget.store);
    final bytes = await _buildQuotationImageDocument(quote, business).save();
    final raster = await Printing.raster(bytes, pages: const [0], dpi: 180).first;
    final png = await raster.toPng();
    final directory = await getTemporaryDirectory();
    final imageFile = File(p.join(directory.path, '${quote['folio']}.png'));
    await imageFile.writeAsBytes(png, flush: true);
    await ExternalActivitySessionGuard.launchAndWaitForResume(() async {
      final opened = await const MethodChannel('com.eshokfix.mobile/share')
          .invokeMethod<bool>('shareQuotationImage', {
        'path': imageFile.path,
        'text': 'Cotización ${quote['folio']} · ${business['name'] ?? 'Taller'}',
        'recipient': quote['whatsapp']?.toString() ?? '',
      });
      return opened == true;
    });
  }

  Future<void> _sendWhatsApp() async {
    if (_working || !_validateQuote(requireWhatsApp: true)) return;
    final digits = _whatsapp.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length != 10 && !(digits.length == 12 && digits.startsWith('52'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escribe un número mexicano válido de 10 dígitos.')),
      );
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _working = true);
    try {
      final quote = await _saveQuotation();
      await _shareQuotationImage(quote);
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Cotización ${quote['folio']} guardada. Elige WhatsApp para compartir la imagen.')),
        );
      }
    } catch (error) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('La cotización quedó guardada, pero no se pudo compartir la imagen: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _printThermalQuote(double widthMm) async {
    if (_working || !_validateQuote()) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _working = true);
    try {
      final quote = await _saveQuotation();
      final business = await _ticketBusinessInfo(widget.store);
      final doc = pw.Document();
      final width = widthMm * PdfPageFormat.mm;
      final purple = PdfColor.fromHex('#6C4AB6');
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(width, 240 * PdfPageFormat.mm, marginAll: 5 * PdfPageFormat.mm),
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          pw.Text(business['name'] ?? 'Taller', textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: widthMm == 58 ? 12 : 15, fontWeight: pw.FontWeight.bold)),
          if ((business['address'] ?? '').isNotEmpty) pw.Text(business['address']!, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7)),
          if ((business['phone'] ?? '').isNotEmpty) pw.Text('Tel: ${business['phone']}', style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 5),
          pw.Text('COTIZACIÓN', style: pw.TextStyle(color: purple, fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.Text('Folio: ${quote['folio']}', style: const pw.TextStyle(fontSize: 7)),
          pw.Divider(),
          pw.Text('EMISIÓN', style: const pw.TextStyle(fontSize: 7)),
          pw.Text(_day(quote['created_at']), style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 4),
          pw.Text('VÁLIDA HASTA', style: const pw.TextStyle(fontSize: 7)),
          pw.Text(_day(quote['valid_until']), style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(),
          pw.Text(quote['model'].toString(), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 5),
          pw.Text('SERVICIO', style: pw.TextStyle(color: purple, fontSize: 7, fontWeight: pw.FontWeight.bold)),
          pw.Text('${quote['service']}', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 4),
          pw.Text('PIEZA', style: pw.TextStyle(color: purple, fontSize: 7, fontWeight: pw.FontWeight.bold)),
          pw.Text('${quote['part']}', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
          pw.Divider(),
          pw.Text('TOTAL', style: pw.TextStyle(color: purple, fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.Text(_money(quote['amount']), style: pw.TextStyle(color: purple, fontSize: widthMm == 58 ? 17 : 20, fontWeight: pw.FontWeight.bold)),
          pw.Text('Mano de obra incluida', style: const pw.TextStyle(fontSize: 7)),
          pw.SizedBox(height: 12),
          pw.Text('¡Gracias por tu preferencia!', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8)),
        ]),
      ));
      await ExternalActivitySessionGuard.run(
        () => Printing.layoutPdf(onLayout: (_) async => doc.save()),
      );
    } catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text('No se pudo imprimir la cotización: $error')));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _choosePrintFormat() async {
    final format = await showModalBottomSheet<double>(
      context: context,
      builder: (context) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Formato de impresión', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 12),
          ListTile(leading: const Icon(Icons.receipt_long_outlined), title: const Text('Ticket térmico 58 mm'), onTap: () => Navigator.pop(context, 58)),
          ListTile(leading: const Icon(Icons.receipt_long), title: const Text('Ticket térmico 80 mm'), onTap: () => Navigator.pop(context, 80)),
          ListTile(leading: const Icon(Icons.description_outlined), title: const Text('Hoja A4'), onTap: () => Navigator.pop(context, 0)),
        ]),
      )),
    );
    if (!mounted || format == null) return;
    if (format == 0) {
      await _printQuote();
    } else {
      await _printThermalQuote(format);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
    int maxLines = 1,
  }) => TextFormField(
    controller: controller,
    keyboardType: keyboardType,
    maxLines: maxLines,
    textCapitalization: TextCapitalization.sentences,
    decoration: InputDecoration(labelText: label, hintText: hint),
    validator: validator,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: eShokCanvas,
    appBar: AppBar(title: const Text('Nueva cotización')),
    body: SafeArea(child: Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          const SectionHeading(
            'Datos del equipo',
            subtitle: 'Prepara un precio claro para tu cliente',
          ),
          const SizedBox(height: 12),
          _field(
            _model,
            'Modelo de teléfono',
            hint: 'Ej. Samsung Galaxy A54',
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Indica el modelo del teléfono.'
                : null,
          ),
          const SizedBox(height: 12),
          _field(
            _service,
            'Servicio',
            hint: 'Ej. Cambio de pantalla',
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Describe el servicio.'
                : null,
          ),
          const SizedBox(height: 12),
          _field(_part, 'Pieza', hint: 'Ej. Pantalla OLED / No especificada'),
          const SizedBox(height: 12),
          _field(
            _total,
            'Costo total (incluye mano de obra)',
            hint: '0.00',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (value) {
              final amount = double.tryParse((value ?? '').trim());
              if (amount == null || amount <= 0) return 'Ingresa un costo total válido.';
              return null;
            },
          ),
          const SizedBox(height: 18),
          const SectionHeading('Vigencia de la cotización'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _chooseValidity,
            icon: const Icon(Icons.calendar_month_outlined),
            label: Text('Válida hasta: $_formattedValidity'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
              alignment: Alignment.centerLeft,
            ),
          ),
          const SizedBox(height: 18),
          const SectionHeading(
            'Contacto del cliente',
            subtitle: 'Número de contacto para compartir la imagen de la cotización.',
          ),
          const SizedBox(height: 8),
          _field(
            _whatsapp,
            'WhatsApp del cliente',
            hint: '10 dígitos',
            keyboardType: TextInputType.phone,
          ),
          const SizedBox(height: 20),
          if (_working) const LinearProgressIndicator(),
          Row(children: [
            Expanded(child: OutlinedButton.icon(
              onPressed: _working ? null : _choosePrintFormat,
              icon: const Icon(Icons.print_outlined),
              label: const Text('Imprimir'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            )),
            const SizedBox(width: 10),
            Expanded(child: FilledButton.icon(
              onPressed: _working ? null : _sendWhatsApp,
              icon: const Icon(Icons.chat_outlined),
              label: const Text('Guardar y enviar'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            )),
          ]),
          const SizedBox(height: 10),
          const SizedBox(height: 24),
          const SectionHeading('Cotizaciones guardadas', subtitle: 'Historial de cotizaciones de este dispositivo'),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, Object?>>>(
            future: _quotationHistoryFuture,
            builder: (context, snapshot) {
              final rows = snapshot.data ?? const <Map<String, Object?>>[];
              if (rows.isEmpty) {
                return const Text('Todavía no hay cotizaciones guardadas.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: Color(0xFF81778D)));
              }
              return Column(children: rows.take(20).map((quote) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GlassCard(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _working ? null : () => _openSavedQuotation(quote),
                    child: Row(children: [
                    const Icon(Icons.receipt_long_outlined, color: eShokPurple),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${quote['folio']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11)),
                      Text('${quote['model']} · ${_day(quote['created_at'])}',
                        style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
                    ])),
                    Text(_money(quote['amount']), style: const TextStyle(fontWeight: FontWeight.w800, color: eShokPurple)),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right, color: Color(0xFF81778D)),
                  ]),
                  ),
                ),
              )).toList());
            },
          ),
          const SizedBox(height: 14),
          const Text(
            'El importe mostrado es el precio final para el cliente e incluye la mano de obra.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, color: Color(0xFF81778D)),
          ),
        ],
      ),
    )),
  );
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
          _moduleTile(context, 'Proveedores', 'Directorio y datos de contacto', Icons.local_shipping_outlined, 'proveedores', open),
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
      _statusLine(Icons.check_circle, 'Órdenes, ventas y caja', 'Operación local'),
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
