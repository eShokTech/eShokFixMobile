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
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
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
import '../domain/pos_checkout_rules.dart';
import '../domain/pos_wholesale_rules.dart';
import 'theme.dart';
import 'brand_logo.dart';
import 'shared_select_field.dart';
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

class LicensePage extends StatefulWidget {
  const LicensePage({super.key});
  @override
  State<LicensePage> createState() => _LicensePageState();
}

class _LicensePageState extends State<LicensePage> with SingleTickerProviderStateMixin {
  final _server = TextEditingController();
  final _key = TextEditingController();
  late final AnimationController _lights;
  MultibranchLicenseState? _license;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lights = AnimationController(vsync: this, duration: const Duration(seconds: 5))..repeat();
    _load();
  }

  @override
  void dispose() {
    _lights.dispose();
    _server.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final service = MultibranchLicenseService.shared;
      final license = await service.restore();
      final server = await service.savedServerUrl();
      final key = await service.savedCustomerLicenseKey();
      if (!mounted) return;
      setState(() {
        _license = license;
        _server.text = server;
        _key.text = key ?? '';
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() { _error = error.toString(); _loading = false; });
    }
  }

  String _tier(MultibranchLicenseState license) {
    final p = license.payload;
    final term = [p['license_type'], p['plan'], p['term'], p['duration'], p['term_months']]
        .whereType<Object>().join(' ').toLowerCase();
    if (term.contains('permanent') || term.contains('lifetime') ||
        term.contains('vitalicia') || license.licenseExpiresAt == null) return 'permanent';
    if (term.contains('12') || term.contains('year') || term.contains('anual') || term.contains('año')) return 'year';
    if (term.contains('6') || term.contains('semester') || term.contains('semestr')) return 'six';
    if (term.contains('3') || term.contains('quarter') || term.contains('trimestr')) return 'three';
    return 'short';
  }

  Future<void> _saveConnection() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final state = await MultibranchLicenseService.shared.updateActiveServerUrl(_server.text.trim());
      if (mounted) setState(() => _license = state);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recover() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final state = await MultibranchLicenseService.shared.recoverPrimary(licenseKey: _key.text.trim());
      if (mounted) setState(() => _license = state);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final license = _license;
    if (license == null) return PageFrame(child: EmptyState(
      title: 'Sin licencia activa',
      message: _error ?? 'Este dispositivo no tiene una autorización empresarial activa.',
    ));

    final tier = _tier(license);
    final colors = switch (tier) {
      'three' => (const Color(0xFF8055C8), const Color(0xFFE8DDFB)),
      'six' => (const Color(0xFF7E899B), const Color(0xFFE5E9F0)),
      'year' => (const Color(0xFFB8872D), const Color(0xFFF8EBCB)),
      'permanent' => (const Color(0xFF8AB9D5), const Color(0xFFE7F3FA)),
      _ => (const Color(0xFF8B68C1), const Color(0xFFF0E9FA)),
    };
    final payload = license.payload;
    final company = (payload['organization_name'] ?? payload['company_name'] ??
        payload['business_name'] ?? license.branchName).toString().toUpperCase();
    final expiry = license.licenseExpiresAt?.toLocal();
    final days = expiry == null ? null :
        math.max(0, (expiry.difference(DateTime.now()).inSeconds / Duration.secondsPerDay).ceil());
    final valid = license.signatureValid && !license.remoteRevoked && !license.licenseExpired;
    final deviceRaw = (payload['device_label'] ?? payload['device_name'] ?? 'Equipo Android').toString().trim();
    final device = deviceRaw.isEmpty ? 'Equipo Android' :
        deviceRaw[0].toUpperCase() + deviceRaw.substring(1);

    return PageFrame(child: ListView(
      padding: const EdgeInsets.only(bottom: 22),
      children: [
        AnimatedBuilder(
          animation: _lights,
          builder: (context, _) => Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: colors.$2.withValues(alpha: .40),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: colors.$1.withValues(alpha: .70), width: 1.5),
              boxShadow: [BoxShadow(color: colors.$1.withValues(alpha: .20), blurRadius: 22)],
            ),
            child: Stack(children: [
              Positioned.fill(child: CustomPaint(painter: _LicenseLightsPainter(_lights.value, colors.$1))),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.verified_user_outlined, color: eShokPurple),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('Estado de la autorización', style: TextStyle(fontWeight: FontWeight.w900))),
                  Text(valid ? 'Activa y verificada' : 'Revisar autorización',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
                      color: valid ? const Color(0xFF258B68) : const Color(0xFFAE4B55))),
                ]),
                const SizedBox(height: 20),
                Center(child: Text(company, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: .5))),
                const SizedBox(height: 4),
                Center(child: Text(license.branchRole == 'primary' ? 'Sucursal principal' : 'Sucursal secundaria',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF71677D)))),
                const Divider(height: 26),
                _info('Sucursal', license.branchName + ' (' + license.branchCode + ')'),
                _info('Tipo de dispositivo', license.deviceRole == 'primary' ? 'Principal' : 'Secundario'),
                _info('Dispositivo', device),
                _info('Límite de sucursales', license.branchLimit.toString()),
                _info('Equipos por sucursal', license.devicesPerBranch.toString()),
                const SizedBox(height: 8),
                const Text('Vigencia comercial', style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(child: Text(expiry == null ? 'Permanente' : DateFormat('dd/MM/yyyy · HH:mm').format(expiry),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12))),
                  if (days != null) Text(days.toString() + ' días restantes',
                    style: TextStyle(color: colors.$1, fontWeight: FontWeight.w900, fontSize: 11)),
                ]),
              ]),
            ]),
          ),
        ),
        const SizedBox(height: 14),
        GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Conexión con App Manager', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          TextField(controller: _server, keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'URL HTTPS del gateway')),
          Align(alignment: Alignment.centerRight, child: OutlinedButton.icon(
            onPressed: _busy ? null : _saveConnection,
            icon: const Icon(Icons.link), label: const Text('Probar y guardar conexión'),
          )),
        ])),
        const SizedBox(height: 14),
        GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Recuperación y mantenimiento', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          const Text('Permite solicitar la recuperación de la autorización principal si se perdió el almacenamiento seguro del dispositivo. Si el cupo principal debe liberarse, App Manager requiere autorización administrativa.',
            style: TextStyle(fontSize: 10, color: Color(0xFF81778D), height: 1.4)),
          const SizedBox(height: 10),
          TextField(controller: _key, obscureText: true,
            decoration: const InputDecoration(labelText: 'Clave comercial ESHK')),
          FilledButton.icon(onPressed: _busy ? null : _recover,
            icon: const Icon(Icons.restore), label: const Text('Solicitar recuperación')),
        ])),
        if (_error != null) Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(_error!, style: const TextStyle(color: Color(0xFFB34F58), fontSize: 11)),
        ),
      ],
    ));
  }

  Widget _info(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(flex: 5, child: Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF81778D)))),
      Expanded(flex: 6, child: Text(value, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
    ]),
  );
}

class _LicenseLightsPainter extends CustomPainter {
  const _LicenseLightsPainter(this.progress, this.color);
  final double progress;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    for (var i = 0; i < 20; i++) {
      final phase = (progress + i * .137) % 1.0;
      final wave = .5 + .5 * math.sin(phase * math.pi * 2);
      final x = size.width * (((i * 37) % 97) / 97);
      final y = size.height * (((i * 53) % 89) / 89);
      canvas.drawCircle(Offset(x, y), 1.2 + wave * 1.4,
        Paint()..color = color.withValues(alpha: .18 + wave * .62)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    }
  }
  @override
  bool shouldRepaint(covariant _LicenseLightsPainter old) =>
      old.progress != progress || old.color != color;
}

final Map<String, GlobalKey> _interfaceTourKeys = <String, GlobalKey>{};
GlobalKey _interfaceTourKey(String name) => _interfaceTourKeys.putIfAbsent(name, () => GlobalKey(debugLabel: 'tutorial_$name'));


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

class OnboardingTutorialPage extends StatefulWidget {
  const OnboardingTutorialPage({super.key, required this.onFinished});
  final Future<void> Function() onFinished;

  @override
  State<OnboardingTutorialPage> createState() => _OnboardingTutorialPageState();
}

class _OnboardingTutorialPageState extends State<OnboardingTutorialPage> {
  final PageController _controller = PageController();
  int _index = 0;
  bool _closing = false;

  static const _steps = <({IconData icon, String title, String description})>[
    (icon: Icons.waving_hand_rounded, title: 'Bienvenido a eShokFix', description: 'Tu centro de operaciones para administrar el taller, atender clientes y dar seguimiento a cada servicio. Este recorrido te mostrará dónde está cada herramienta.'),
    (icon: Icons.dashboard_rounded, title: 'Inicio', description: 'Consulta el resumen del taller, indicadores y accesos rápidos. Es el punto de partida para revisar cómo marcha la operación.'),
    (icon: Icons.assignment_rounded, title: 'Órdenes de servicio', description: 'Registra equipos, documenta fallas, realiza diagnósticos y avanza cada orden por sus estados hasta la entrega.'),
    (icon: Icons.people_alt_rounded, title: 'Clientes', description: 'Conserva los datos de tus clientes y consulta su historial para dar continuidad a sus servicios.'),
    (icon: Icons.point_of_sale_rounded, title: 'Caja y ventas', description: 'Registra ventas, agrega productos, aplica precios de mayoreo y consulta los movimientos de caja según los permisos de tu usuario.'),
    (icon: Icons.inventory_2_rounded, title: 'Inventario', description: 'Administra piezas y productos disponibles. Los artículos pueden venderse desde caja o utilizarse como refacciones en los servicios.'),
    (icon: Icons.tune_rounded, title: 'Configura tu taller', description: 'Personaliza los datos del negocio, temas, servicios, garantías, impresoras, usuarios y demás reglas desde Configuración.'),
  ];

  Future<void> _finish() async {
    if (_closing) return;
    setState(() => _closing = true);
    await widget.onFinished();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final last = _index == _steps.length - 1;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tutorial de inicio'),
        centerTitle: true,
        automaticallyImplyLeading: false,
        actions: [TextButton(onPressed: _closing ? null : _finish, child: const Text('Omitir'))],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
          child: Column(children: [
            Row(children: List.generate(_steps.length, (i) => Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                height: 4,
                margin: EdgeInsets.only(right: i == _steps.length - 1 ? 0 : 5),
                decoration: BoxDecoration(
                  color: i <= _index ? scheme.primary : scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ))),
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerRight, child: Text('${_index + 1} de ${_steps.length}', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w700))),
            Expanded(
              child: PageView.builder(
                controller: _controller,
                itemCount: _steps.length,
                onPageChanged: (value) => setState(() => _index = value),
                itemBuilder: (context, index) {
                  final item = _steps[index];
                  return Center(child: SingleChildScrollView(child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 112, height: 112,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(34),
                        ),
                        child: Icon(item.icon, size: 54, color: scheme.primary),
                      ),
                      const SizedBox(height: 30),
                      Text(item.title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 14),
                      Text(item.description, textAlign: TextAlign.center, style: TextStyle(fontSize: 15, height: 1.55, color: scheme.onSurfaceVariant)),
                    ],
                  )));
                },
              ),
            ),
            Row(children: [
              Expanded(child: OutlinedButton(
                onPressed: _index == 0 || _closing ? null : () => _controller.previousPage(duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic),
                child: const Text('Anterior'),
              )),
              const SizedBox(width: 10),
              Expanded(child: FilledButton(
                onPressed: _closing ? null : last ? _finish : () => _controller.nextPage(duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic),
                child: Text(last ? 'Comenzar a usar eShokFix' : 'Siguiente'),
              )),
            ]),
          ]),
        ),
      ),
    );
  }
}

class EShokFixShell extends StatefulWidget {
  const EShokFixShell({super.key, required this.store, required this.authUser, required this.onLogout});
  final LocalStore store;
  final AuthUser authUser;
  final VoidCallback onLogout;
  @override
  State<EShokFixShell> createState() => _EShokFixShellState();
}

class _EShokFixShellState extends State<EShokFixShell> with SingleTickerProviderStateMixin {
  static const Set<String> _mainViews = {
    'inicio', 'ordenes', 'clientes', 'caja', 'pos', 'mas',
  };

  String _view = 'inicio';
  final List<String> _viewHistory = <String>[];
  final TextEditingController _globalSearchController = TextEditingController();
  String _globalSearchQuery = '';
  late Future<int> _notificationCountFuture;
  final Set<int> _knownNotificationIds = <int>{};
  Map<String, Object?>? _activeNotification;
  Timer? _notificationPollTimer;
  Timer? _notificationDismissTimer;
  late final AnimationController _notificationPulseController;
  Timer? _updateCheckTimer;
  bool _updateCheckInProgress = false;
  int? _dismissedUpdateVersionCode;
  final int _launchQuoteSeed = math.Random().nextInt(1 << 31);
  bool _interfaceTourActive = false;
  int _interfaceTourIndex = 0;
  Rect? _interfaceTourRect;
  static const _interfaceTourSteps = <({String view, String target, String title, String description})>[
    (view: 'inicio', target: 'home_admin', title: 'Administrar usuarios', description: 'Abre este icono para cambiar de usuario o cerrar la sesión del taller.'),
    (view: 'inicio', target: 'home_search', title: 'Búsqueda del taller', description: 'Encuentra clientes, equipos y órdenes desde un solo lugar.'),
    (view: 'inicio', target: 'home_notifications', title: 'Notificaciones', description: 'Consulta avisos y actividades pendientes del taller.'),
    (view: 'inicio', target: 'home_shortcuts', title: 'Accesos rápidos', description: 'Abre cotizaciones, consulta precios, registra equipos o inicia una venta.'),
    (view: 'ordenes', target: 'orders_search', title: 'Buscar órdenes', description: 'Localiza una orden por folio, cliente, teléfono o modelo.'),
    (view: 'ordenes', target: 'orders_new', title: 'Registrar una orden', description: 'Usa Nueva para recibir un equipo y crear su expediente de servicio.'),
    (view: 'ordenes', target: 'orders_filters', title: 'Filtrar por estado', description: 'Muestra únicamente las órdenes que estén en el estado seleccionado.'),
    (view: 'ordenes', target: 'orders_list', title: 'Órdenes registradas', description: 'Toca una tarjeta para consultar el expediente y continuar el servicio.'),
    (view: 'ordenes', target: 'orders_qr', title: 'Lector QR', description: 'Escanea la etiqueta de una orden para abrirla rápidamente.'),
    (view: 'clientes', target: 'clients_search', title: 'Buscar clientes', description: 'Encuentra personas por nombre o número telefónico.'),
    (view: 'clientes', target: 'clients_new', title: 'Registrar un cliente', description: 'Usa Nuevo para guardar sus datos y relacionar sus equipos.'),
    (view: 'clientes', target: 'clients_list', title: 'Directorio de clientes', description: 'Abre una ficha para consultar sus equipos y órdenes relacionadas.'),
    (view: 'caja', target: 'sales_new', title: 'Nueva venta', description: 'Busca o escanea productos, agrégalos y continúa al cobro.'),
    (view: 'caja', target: 'sales_history', title: 'Historial de ventas', description: 'Consulta los tickets y abre una operación para ver sus detalles.'),
    (view: 'mas', target: 'more_modules', title: 'Más módulos', description: 'Accede a inventario, cortes, proveedores, garantías, reportes, licencia y configuración.'),
  ];

  @override
  void initState() {
    super.initState();
    _notificationPulseController = AnimationController(vsync: this, duration: const Duration(milliseconds: 850))..repeat(reverse: true);
    _notificationCountFuture = _loadNotificationCount();
    _notificationPollTimer = Timer.periodic(const Duration(seconds: 12), (_) => unawaited(_pollOperationalNotifications()));
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _maybeShowStartupTutorial();
      if (mounted && !_interfaceTourActive) await _checkForNewVersionAfterLogin();
    });
    // Check releases while the app remains open on either the primary or a branch.
    _updateCheckTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (mounted) unawaited(_checkForNewVersionAfterLogin());
    });
  }

  Future<void> _maybeShowStartupTutorial() async {
    try {
      final enabled = await widget.store.setting('tutorial.enabled', fallback: '1');
      final completed = await widget.store.setting('tutorial.completed', fallback: '0');
      if (enabled != '1' || completed == '1' || !mounted) return;
      _startInterfaceTour();
    } catch (_) {}
  }

  void _startInterfaceTour() {
    if (!mounted) return;
    setState(() { _interfaceTourActive = true; _interfaceTourIndex = 0; });
    _showInterfaceTourTarget();
  }

  void _showInterfaceTourTarget() {
    final step = _interfaceTourSteps[_interfaceTourIndex];
    if (_view != step.view) setState(() => _view = step.view);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_interfaceTourActive) return;
      final targetContext = _interfaceTourKey(step.target).currentContext;
      final render = targetContext?.findRenderObject();
      if (render is RenderBox && render.hasSize) {
        final origin = render.localToGlobal(Offset.zero);
        setState(() => _interfaceTourRect = origin & render.size);
      } else {
        setState(() => _interfaceTourRect = null);
      }
    });
  }

  void _nextInterfaceTourStep() {
    if (_interfaceTourIndex >= _interfaceTourSteps.length - 1) { _finishInterfaceTour(); return; }
    setState(() { _interfaceTourIndex++; _interfaceTourRect = null; });
    _showInterfaceTourTarget();
  }

  void _previousInterfaceTourStep() {
    if (_interfaceTourIndex == 0) return;
    setState(() { _interfaceTourIndex--; _interfaceTourRect = null; });
    _showInterfaceTourTarget();
  }

  Future<void> _finishInterfaceTour() async {
    await widget.store.saveSetting('tutorial.completed', '1');
    if (!mounted) return;
    setState(() { _interfaceTourActive = false; _interfaceTourRect = null; });
  }

  Future<void> _confirmCloseInterfaceTour() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Estás seguro?'),
        content: const Text('El tutorial puede volver a habilitarse desde Configuración. ¿Quieres salir del tutorial?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('No, continuar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Sí, salir')),
        ],
      ),
    );
    if (leave == true) await _finishInterfaceTour();
  }

  Future<void> _checkForNewVersionAfterLogin() async {
    if (_updateCheckInProgress || _interfaceTourActive) return;
    _updateCheckInProgress = true;
    try {
      final service = AppUpdateService();
      final installedVersionCode = await service.installedVersionCode();
      final release = await service.latestRelease();
      if (release == null || release.versionCode <= installedVersionCode) return;
      // A dismissal suppresses repeated prompts during this app session only.
      // The next launch can offer the same update again.
      if (_dismissedUpdateVersionCode == release.versionCode) return;

      const storageKey = 'eshokfix.update.last_notified_version_code';
      final secureStorage = appSecureStorage;
      final notifiedVersion = await secureStorage.read(key: storageKey);
      if (notifiedVersion == release.versionCode.toString()) return;
      if (!mounted) return;

      final openUpdate = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 26, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 66,
                  height: 66,
                  decoration: BoxDecoration(
                    color: eShokPurpleLight.withValues(alpha: .34),
                    borderRadius: BorderRadius.circular(21),
                  ),
                  child: const Icon(Icons.system_update_rounded, color: eShokPurple, size: 35),
                ),
                const SizedBox(height: 18),
                Text(
                  'Hay una actualización nueva',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          foregroundColor: eShokPurple,
                          side: const BorderSide(color: Color(0xFFCBB9E8)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                        ),
                        child: const Text('Después'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: eShokPurple,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('Instalar'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );

      if (openUpdate == true && mounted) {
        await secureStorage.write(
          key: storageKey,
          value: release.versionCode.toString(),
        );
        if (!mounted) return;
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
      } else {
        _dismissedUpdateVersionCode = release.versionCode;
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
      final rows = await widget.store.notifications(unreadOnly: true);
      _knownNotificationIds.addAll(rows.map((row) => row['id']).whereType<int>());
      return rows.length;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _pollOperationalNotifications() async {
    if (!mounted || _interfaceTourActive) return;
    try {
      await widget.store.refreshOperationalNotifications();
      final rows = await widget.store.notifications(unreadOnly: true);
      final fresh = rows.where((row) {
        final id = row['id'];
        return id is int && !_knownNotificationIds.contains(id);
      }).toList(growable: false);
      _knownNotificationIds.addAll(rows.map((row) => row['id']).whereType<int>());
      if (fresh.isNotEmpty) _showOperationalNotification(fresh.first);
      if (mounted) setState(() => _notificationCountFuture = Future.value(rows.length));
    } catch (_) {
      // Notification polling is best-effort and never blocks workshop work.
    }
  }

  void _showOperationalNotification(Map<String, Object?> notification) {
    if (!mounted) return;
    _notificationDismissTimer?.cancel();
    setState(() => _activeNotification = notification);
    unawaited(AppSoundService.play(AppSound.notification));
    _notificationDismissTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _activeNotification = null);
    });
  }

  void _openNotificationCenter() {
    _notificationDismissTimer?.cancel();
    if (_activeNotification != null) setState(() => _activeNotification = null);
    _open('notificaciones');
  }

  void _refreshNotificationCount() {
    if (!mounted) return;
    setState(() => _notificationCountFuture = _loadNotificationCount());
    unawaited(_pollOperationalNotifications());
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
    _notificationPollTimer?.cancel();
    _notificationDismissTimer?.cancel();
    _notificationPulseController.dispose();
    _globalSearchController.dispose();
    super.dispose();
  }
  bool _canOpen(String view) {
    final permission = switch (view) {
      'inicio' || 'cotizacion' => 'dashboard.view',
      'ordenes' || 'nueva_orden' => 'orders.view',
      'clientes' => 'clients.view',
      'inventario' || 'checador_precios' => 'inventory.view',
      'pos' || 'caja' || 'nueva_venta' => 'sales.view',
      'cortes' => 'cash.view',
      'proveedores' => 'purchases.view',
      'garantias' => 'warranties.view',
      'reportes' => 'reports.view',
      'anuncios' => 'settings.manage',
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
      'inicio' => DashboardPage(store: widget.store, open: _open, launchQuoteSeed: _launchQuoteSeed),
      'cotizacion' => CotizacionPage(store: widget.store),
      'ordenes' => OrdersPage(store: widget.store, open: _open),
      'nueva_orden' => NewOrderPage(store: widget.store, onBack: _goBack, onCreated: _goBack),
      'clientes' => ClientsPage(store: widget.store),
      'inventario' => InventoryPage(store: widget.store),
      'checador_precios' => PriceCheckerPage(store: widget.store),
      'pos' || 'caja' => SalesPage(store: widget.store),
      'nueva_venta' => SaleCartPage(store: widget.store),
      'cortes' => CashPage(store: widget.store),
      'garantias' => WarrantiesPage(store: widget.store),
      'reportes' => ReportsPage(store: widget.store),
      'anuncios' => DashboardAdsAdminPage(store: widget.store),
      'usuarios' => UsersPage(store: widget.store, currentUser: widget.authUser),
      'configuracion' => SettingsPage(store: widget.store, open: _open, onReplayTutorial: _startInterfaceTour),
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
      canPop: !_canGoBack && !_interfaceTourActive,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) { if (_interfaceTourActive) { _confirmCloseInterfaceTour(); } else { _goBack(); } }
      },
      child: Stack(children: [
        Scaffold(
      appBar: AppBar(
        centerTitle: true,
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
                  key: _interfaceTourKey('home_admin'),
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
                    backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: .20),
                    child: Icon(Icons.person_outline, color: Theme.of(context).colorScheme.primary, size: 22),
                  ),
                ),
              ),
        titleSpacing: 6,
        title: _view == 'inicio'
            ? SizedBox(
          height: 42,
          child: TextField(
            key: _interfaceTourKey('home_search'),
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
              fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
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
        )
            : Text(
                switch (_view) {
                  'nueva_orden' => 'Recibir equipo',
                  'cotizacion' => 'Nueva cotización',
                  'licencias' => 'Mi licencia',
                  'ordenes' => 'Órdenes',
                  'clientes' => 'Clientes',
                  'caja' || 'pos' => 'Punto de venta',
                  'mas' => 'Más módulos',
                  'busqueda' => 'Búsqueda',
                  'notificaciones' => 'Notificaciones',
                  'garantias' => 'Centro de garantías',
                  _ => 'eShokFix',
                },
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
        actions: [
          FutureBuilder<int>(
            future: _notificationCountFuture,
            builder: (context, snapshot) {
              final count = snapshot.data ?? 0;
              return IconButton(
                key: _interfaceTourKey('home_notifications'),
                tooltip: count > 0 ? '$count notificaciones sin leer' : 'Notificaciones',
                onPressed: _openNotificationCenter,
                icon: AnimatedBuilder(
                  animation: _notificationPulseController,
                  builder: (context, child) => Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(Icons.notifications_outlined, color: Theme.of(context).colorScheme.secondary),
                      if (count > 0)
                        Positioned(
                          right: -9,
                          top: -8,
                          child: Transform.scale(
                            scale: 0.94 + (_notificationPulseController.value * 0.10),
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 19, minHeight: 19),
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: Color.lerp(const Color(0xFFD92345), const Color(0xFFFF526B), _notificationPulseController.value),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: Theme.of(context).colorScheme.surface, width: 1.6),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                count > 99 ? '99+' : '$count',
                                style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w900, height: 1),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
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
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'P. Venta'),
          NavigationDestination(icon: Icon(Icons.apps_outlined), selectedIcon: Icon(Icons.apps), label: 'Más'),
        ],
      ),
        ),
        if (_activeNotification != null)
          Positioned(
            top: MediaQuery.of(context).padding.top + kToolbarHeight + 8,
            left: 12,
            right: 12,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: math.min(340, MediaQuery.of(context).size.width - 24)),
                child: _OperationalNotificationToast(
                  notification: _activeNotification!,
                  onTap: _openNotificationCenter,
                  onDismiss: () { _notificationDismissTimer?.cancel(); setState(() => _activeNotification = null); },
                ),
              ),
            ),
          ),
        if (_interfaceTourActive)
          Positioned.fill(child: _InterfaceTourOverlay(
            rect: _interfaceTourRect,
            step: _interfaceTourSteps[_interfaceTourIndex],
            index: _interfaceTourIndex,
            total: _interfaceTourSteps.length,
            onPrevious: _previousInterfaceTourStep,
            onNext: _nextInterfaceTourStep,
            onClose: _confirmCloseInterfaceTour,
          )),
      ]),
    );
  }
}


class _OperationalNotificationToast extends StatefulWidget {
  const _OperationalNotificationToast({
    required this.notification,
    required this.onTap,
    required this.onDismiss,
  });
  final Map<String, Object?> notification;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  State<_OperationalNotificationToast> createState() => _OperationalNotificationToastState();
}

class _OperationalNotificationToastState extends State<_OperationalNotificationToast> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final severity = _str(widget.notification['severity'], 'INFO');
    final color = switch (severity) {
      'CRITICAL' => const Color(0xFFC62845),
      'WARNING' => const Color(0xFFB87927),
      _ => Theme.of(context).colorScheme.primary,
    };
    final title = _str(widget.notification['title'], 'Aviso del taller');
    final message = _str(widget.notification['message']);
    return AnimatedSlide(
      offset: _visible ? Offset.zero : const Offset(1.15, 0),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: AnimatedOpacity(
        opacity: _visible ? 1 : 0,
        duration: const Duration(milliseconds: 260),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(20),
            child: Container(
              width: math.min(MediaQuery.of(context).size.width - 24, 340),
              padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: color.withValues(alpha: .22)),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: .13), blurRadius: 24, offset: const Offset(0, 9)),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 39,
                    height: 39,
                    decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(13)),
                    child: Icon(Icons.notifications_active_rounded, color: color, size: 21),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                        if (message.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(message, maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10, height: 1.25, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                    padding: EdgeInsets.zero,
                    onPressed: widget.onDismiss,
                    icon: Icon(Icons.close_rounded, size: 17, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InterfaceTourOverlay extends StatelessWidget {
  const _InterfaceTourOverlay({required this.rect, required this.step, required this.index, required this.total, required this.onPrevious, required this.onNext, required this.onClose});
  final Rect? rect;
  final ({String view, String target, String title, String description}) step;
  final int index, total;
  final VoidCallback onPrevious, onNext, onClose;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final cardAtTop = rect != null && rect!.center.dy > constraints.maxHeight * .58;
    return Stack(children: [
      Positioned.fill(child: CustomPaint(painter: _SpotlightPainter(rect?.inflate(8)))),
      Positioned(top: MediaQuery.of(context).padding.top + (index == 0 ? 68 : 5), right: 10, child: Material(
        color: Theme.of(context).colorScheme.surface, shape: const CircleBorder(), elevation: 5,
        child: IconButton(tooltip: 'Cerrar tutorial', onPressed: onClose, icon: const Icon(Icons.close_rounded)),
      )),
      Positioned(
        left: 16, right: 16,
        top: cardAtTop ? MediaQuery.of(context).padding.top + 58 : null,
        bottom: cardAtTop ? null : MediaQuery.of(context).padding.bottom + 16,
        child: Material(
          color: Theme.of(context).colorScheme.surface, elevation: 16, borderRadius: BorderRadius.circular(22),
          child: Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 14), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('PASO ${index + 1} DE $total', style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1)),
            const SizedBox(height: 6),
            Text(step.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 5),
            Text(step.description, style: TextStyle(fontSize: 13, height: 1.35, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: index == 0 ? null : onPrevious, child: const Text('Atrás'))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton(onPressed: onNext, child: Text(index == total - 1 ? 'Finalizar' : 'Siguiente'))),
            ]),
          ])),
        ),
      ),
    ]);
  });
}

class _SpotlightPainter extends CustomPainter {
  const _SpotlightPainter(this.rect);
  final Rect? rect;
  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.saveLayer(bounds, Paint());
    canvas.drawRect(bounds, Paint()..color = Colors.black.withValues(alpha: .68));
    if (rect != null) {
      final l = rect!.left.clamp(8.0, size.width - 8);
      final t = rect!.top.clamp(8.0, size.height - 8);
      final r = rect!.right.clamp(8.0, size.width - 8);
      final b = rect!.bottom.clamp(8.0, size.height - 8);
      final hole = RRect.fromRectAndRadius(Rect.fromLTRB(l, t, r, b), const Radius.circular(17));
      canvas.drawRRect(hole, Paint()..blendMode = BlendMode.clear);
      canvas.drawRRect(hole, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 2);
    }
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant _SpotlightPainter oldDelegate) => oldDelegate.rect != rect;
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
      Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
      if (subtitle != null) ...[const SizedBox(height: 3), Text(subtitle!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))],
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
      color: Theme.of(context).colorScheme.surface,
      gradient: gradient,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Theme.of(context).dividerColor),
      boxShadow: [BoxShadow(color: Theme.of(context).colorScheme.shadow.withValues(alpha: .08), blurRadius: 14, offset: const Offset(0, 5))],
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
      Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
      const SizedBox(height: 2),
      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
      if (caption != null) ...[const SizedBox(height: 5), Text(caption!, style: TextStyle(fontSize: 9, color: Theme.of(context).colorScheme.onSurfaceVariant))],
    ]),
  );
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.store, required this.open, required this.launchQuoteSeed});
  final LocalStore store;
  final ValueChanged<String> open;
  final int launchQuoteSeed;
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
      // A new seed is created once per app session. Returning to Inicio
      // keeps the same quote; a fresh app launch selects another one.
      final selectedIndex = widget.launchQuoteSeed % catalog.length;
      return [catalog[selectedIndex]];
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
  Widget build(BuildContext context) => PageFrame(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), child: FutureBuilder<Map<String, Object?>>(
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
              gradient: LinearGradient(colors: [Theme.of(context).colorScheme.surfaceContainerHighest, Theme.of(context).cardColor], begin: Alignment.topLeft, end: Alignment.bottomRight),
              child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
                const SizedBox(width: 210, height: 120, child: BrandLogo(fit: BoxFit.contain)),
                const SizedBox(height: 3),
                Text('Tu taller, bajo control', textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
                const SizedBox(height: 9),
                if (quoteSnap.hasError)
                  const Text('No se pudieron cargar las frases. Revisa la instalación de recursos.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF9A3D50)))
                else if (quoteSnap.connectionState == ConnectionState.waiting)
                  const Text('Cargando frase…', style: TextStyle(fontSize: 11, color: Color(0xFF756A85)))
                else if (quotes.isEmpty)
                  const Text('No hay frases disponibles en el catálogo.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF756A85)))
                else ...[
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('“${_str(quotes.first['text'])}”', textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, height: 1.35, color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text('${_str(quotes.first['character'])} · ${_str(quotes.first['work'])}',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 9, color: Theme.of(context).colorScheme.onSurfaceVariant)),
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
        GridView.count(
          key: _interfaceTourKey('home_shortcuts'),
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.38,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            _SpecialShortcutCard(
              title: 'Cotización',
              description: 'Prepara y comparte precios.',
              icon: Icons.request_quote_outlined,
              onTap: () => widget.open('cotizacion'),
            ),
            if (AuthService.can(widget.store.authenticatedUser?.role ?? '', 'inventory.view'))
              _SpecialShortcutCard(
                title: 'Checador',
                description: 'Consulta precios con el escáner.',
                icon: Icons.price_check_outlined,
                onTap: () => widget.open('checador_precios'),
              )
            else
              const SizedBox.shrink(),
            if (AuthService.can(widget.store.authenticatedUser?.role ?? '', 'orders.view'))
              _SpecialShortcutCard(
                title: 'Orden nueva',
                description: 'Registra un equipo.',
                icon: Icons.add_circle_outline,
                onTap: () => widget.open('nueva_orden'),
              )
            else
              const SizedBox.shrink(),
            if (AuthService.can(widget.store.authenticatedUser?.role ?? '', 'sales.view'))
              _SpecialShortcutCard(
                title: 'Punto de Venta',
                description: 'Abre caja y registra ventas.',
                icon: Icons.point_of_sale_outlined,
                onTap: () => widget.open('nueva_venta'),
              )
            else
              const SizedBox.shrink(),
          ],
        ),
        const SizedBox(height: 14),
        _DashboardPromotionSection(store: widget.store),
        const SizedBox(height: 12),
      ]));
    },
  ));
}


class _DashboardPromotionSection extends StatefulWidget {
  const _DashboardPromotionSection({required this.store});
  final LocalStore store;
  @override State<_DashboardPromotionSection> createState() => _DashboardPromotionSectionState();
}
class _DashboardPromotionSectionState extends State<_DashboardPromotionSection> {
  late Future<List<Map<String, Object?>>> _adsFuture;
  @override void initState() { super.initState(); _load(); }
  void _load() => _adsFuture = _readAds();
  Future<List<Map<String, Object?>>> _readAds() async {
    try {
      final raw = await widget.store.setting('dashboard.ads', fallback: '[]');
      final now = DateTime.now();
      return (jsonDecode(raw) as List).map((e) => Map<String, Object?>.from(e as Map)).where((ad) {
        if (ad['active'] != true) return false;
        final start = DateTime.tryParse(_str(ad['startDate']));
        final end = DateTime.tryParse(_str(ad['endDate']));
        return (start == null || !now.isBefore(start)) && (end == null || !now.isAfter(end.add(const Duration(days: 1))));
      }).toList();
    } catch (_) { return []; }
  }
  @override Widget build(BuildContext context) => FutureBuilder<List<Map<String, Object?>>>(future: _adsFuture, builder: (context, snap) {
    final ads = snap.data ?? const <Map<String, Object?>>[];
    if (snap.connectionState == ConnectionState.waiting) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Icon(Icons.campaign_outlined, color: Theme.of(context).colorScheme.primary, size: 19), const SizedBox(width: 7), const Text('Novedades y promociones', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900))]),
      const SizedBox(height: 9),
      if (ads.isEmpty)
        _DashboardSponsorPlaceholder()
      else
        ...ads.map((ad) => Padding(
          padding: const EdgeInsets.only(bottom: 9),
          child: _DashboardAdCard(ad: ad),
        )),
    ]);
  });
}
class _DashboardAdCard extends StatelessWidget {
  const _DashboardAdCard({required this.ad});
  final Map<String, Object?> ad;
  @override Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sponsored = _str(ad['kind']) == 'SPONSOR';
    final imageUrl = _str(ad['imageUrl']).trim();
    final target = _str(ad['targetUrl']).trim();
    final uri = Uri.tryParse(target);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: uri != null && const ['https','http'].contains(uri.scheme) ? () => launchUrl(uri, mode: LaunchMode.externalApplication) : null,
        child: ClipRRect(borderRadius: BorderRadius.circular(20), child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [scheme.primary, Color.lerp(scheme.primary, Colors.black, .18)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
            border: Border.all(color: scheme.primary.withValues(alpha: .12)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (imageUrl.isNotEmpty)
              Image.network(imageUrl, width: double.infinity, height: 132, fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => const SizedBox(height: 8)),
            Padding(padding: const EdgeInsets.all(15), child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(sponsored ? 'PATROCINADO · ${_str(ad['sponsorName'])}' : 'ESHOK · PROMOCIÓN', style: const TextStyle(color: Colors.white70, fontSize: 8, fontWeight: FontWeight.w900, letterSpacing: .6)),
                const SizedBox(height: 4),
                Text(_str(ad['title']), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
                if (_str(ad['description']).isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(_str(ad['description']), style: const TextStyle(color: Colors.white, fontSize: 10, height: 1.4)),
                ],
              ])),
              if (target.isNotEmpty) const Icon(Icons.open_in_new_rounded, color: Colors.white, size: 20),
            ])),
          ]),
        )),
      ),
    );
  }
}
class _DashboardSponsorPlaceholder extends StatelessWidget {
  @override Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(width: double.infinity, padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: .62), borderRadius: BorderRadius.circular(18), border: Border.all(color: scheme.outlineVariant)),
      child: Row(children: [
        Icon(Icons.storefront_outlined, color: scheme.primary, size: 25),
        const SizedBox(width: 11),
        const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Tu marca puede aparecer aquí', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
          SizedBox(height: 3),
          Text('Espacio disponible para promociones y patrocinadores.', style: TextStyle(fontSize: 10, color: Color(0xFF81778D), height: 1.35)),
        ])),
        const Text('ANÚNCIATE', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900, color: Color(0xFF81778D))),
      ]),
    );
  }
}

class DashboardAdsAdminPage extends StatefulWidget {
  const DashboardAdsAdminPage({super.key, required this.store});
  final LocalStore store;
  @override State<DashboardAdsAdminPage> createState() => _DashboardAdsAdminPageState();
}
class _DashboardAdsAdminPageState extends State<DashboardAdsAdminPage> {
  List<Map<String, Object?>> _ads = [];
  bool _loading = true, _saving = false;
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final raw = await widget.store.setting('dashboard.ads', fallback: '[]');
      _ads = (jsonDecode(raw) as List).map((e) => Map<String, Object?>.from(e as Map)).toList();
    } catch (_) { _ads = []; }
    if (mounted) setState(() => _loading = false);
  }
  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.store.saveSetting('dashboard.ads', jsonEncode(_ads));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Anuncios guardados. Inicio se actualizará al volver.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo guardar: $e')));
    } finally { if (mounted) setState(() => _saving = false); }
  }
  Future<void> _edit([Map<String, Object?>? current]) async {
    final title = TextEditingController(text: _str(current?['title']));
    final description = TextEditingController(text: _str(current?['description']));
    final sponsor = TextEditingController(text: _str(current?['sponsorName']));
    final image = TextEditingController(text: _str(current?['imageUrl']));
    final target = TextEditingController(text: _str(current?['targetUrl']));
    final start = TextEditingController(text: _str(current?['startDate']));
    final end = TextEditingController(text: _str(current?['endDate']));
    String kind = _str(current?['kind'], 'OWN');
    bool active = current?['active'] != false;
    final result = await showDialog<Map<String, Object?>>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
      title: Text(current == null ? 'Nuevo anuncio' : 'Editar anuncio'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(initialValue: kind, decoration: const InputDecoration(labelText: 'Tipo de anuncio'), items: const [
          DropdownMenuItem(value: 'OWN', child: Text('Promoción propia de eShok')),
          DropdownMenuItem(value: 'SPONSOR', child: Text('Patrocinador externo')),
        ], onChanged: (v) => setDialog(() => kind = v ?? kind)),
        const SizedBox(height: 9),
        TextField(controller: title, decoration: const InputDecoration(labelText: 'Título *')),
        const SizedBox(height: 8),
        TextField(controller: description, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Descripción')),
        if (kind == 'SPONSOR') ...[
          const SizedBox(height: 8),
          TextField(controller: sponsor, decoration: const InputDecoration(labelText: 'Nombre del patrocinador *')),
        ],
        const SizedBox(height: 8),
        TextField(controller: image, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'URL de imagen (opcional)', hintText: 'https://...')),
        const SizedBox(height: 8),
        TextField(controller: target, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Enlace al abrir (opcional)', hintText: 'https://...')),
        const SizedBox(height: 8),
        TextField(controller: start, decoration: const InputDecoration(labelText: 'Inicio (AAAA-MM-DD, opcional)')),
        const SizedBox(height: 8),
        TextField(controller: end, decoration: const InputDecoration(labelText: 'Fin (AAAA-MM-DD, opcional)')),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: active, title: const Text('Anuncio activo'), onChanged: (v) => setDialog(() => active = v)),
        const Text('Los anuncios activos solo aparecen dentro de su periodo. Las imágenes y enlaces deben usar HTTPS.', style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, {
          'id': _str(current?['id'], DateTime.now().microsecondsSinceEpoch.toString()),
          'kind': kind, 'title': title.text.trim(), 'description': description.text.trim(),
          'sponsorName': sponsor.text.trim(), 'imageUrl': image.text.trim(), 'targetUrl': target.text.trim(),
          'startDate': start.text.trim(), 'endDate': end.text.trim(), 'active': active,
        }), child: const Text('Guardar')),
      ],
    )));
    title.dispose(); description.dispose(); sponsor.dispose(); image.dispose(); target.dispose(); start.dispose(); end.dispose();
    if (result == null) return;
    if (_str(result['title']).isEmpty || (result['kind'] == 'SPONSOR' && _str(result['sponsorName']).isEmpty)) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Completa el título y el nombre del patrocinador.')));
      return;
    }
    for (final key in ['imageUrl','targetUrl']) {
      final value = _str(result[key]);
      if (value.isNotEmpty) {
        final uri = Uri.tryParse(value);
        if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('La dirección de ${key == 'imageUrl' ? 'imagen' : 'destino'} no es válida.')));
          return;
        }
      }
    }
    for (final key in ['startDate','endDate']) {
      final value = _str(result[key]);
      if (value.isNotEmpty && DateTime.tryParse(value) == null) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Usa fechas válidas con formato AAAA-MM-DD.')));
        return;
      }
    }
    final from = DateTime.tryParse(_str(result['startDate']));
    final until = DateTime.tryParse(_str(result['endDate']));
    if (from != null && until != null && until.isBefore(from)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('La fecha final no puede ser anterior a la inicial.')));
      }
      return;
    }
    setState(() {
      final index = _ads.indexWhere((ad) => ad['id'] == result['id']);
      if (index >= 0) {
        _ads[index] = result;
      } else {
        _ads.insert(0, result);
      }
    });
  }
  Future<void> _delete(Map<String, Object?> ad) async {
    final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Eliminar anuncio'),
      content: Text('¿Eliminar "${_str(ad['title'])}"?'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Eliminar'))],
    ));
    if (yes == true) {
      setState(() => _ads.removeWhere((item) => item['id'] == ad['id']));
    }
  }
  @override Widget build(BuildContext context) => PageFrame(child: Column(children: [
    const SectionHeading('Anuncios y patrocinadores', subtitle: 'Administra las promociones que aparecen en Inicio.'),
    const SizedBox(height: 12),
    Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) : _ads.isEmpty
      ? const Center(child: Text('Todavía no hay anuncios. Agrega una promoción propia o registra un patrocinador.'))
      : ListView.separated(itemCount: _ads.length, separatorBuilder: (_, _) => const SizedBox(height: 8), itemBuilder: (context, index) {
        final ad = _ads[index]; final sponsor = ad['kind'] == 'SPONSOR';
        return GlassCard(child: Row(children: [
          Icon(sponsor ? Icons.storefront_outlined : Icons.campaign_outlined, color: eShokPurple, size: 25),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_str(ad['title']), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12)),
            Text(sponsor ? 'Patrocinador · ${_str(ad['sponsorName'])}' : 'Promoción eShok', style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
            Text(ad['active'] == true ? 'Activo' : 'Pausado', style: TextStyle(fontSize: 9, color: ad['active'] == true ? const Color(0xFF258A62) : const Color(0xFFB65E69))),
          ])),
          IconButton(tooltip: 'Editar', onPressed: _saving ? null : () => _edit(ad), icon: const Icon(Icons.edit_outlined)),
          IconButton(tooltip: 'Eliminar', onPressed: _saving ? null : () => _delete(ad), icon: const Icon(Icons.delete_outline)),
        ]));
      })),
    const SizedBox(height: 10),
    Row(children: [
      Expanded(child: OutlinedButton.icon(onPressed: _loading || _saving ? null : () => _edit(), icon: const Icon(Icons.add), label: const Text('Nuevo anuncio'))),
      const SizedBox(width: 8),
      Expanded(child: FilledButton.icon(onPressed: _loading || _saving ? null : _save, icon: const Icon(Icons.save_outlined), label: Text(_saving ? 'Guardando…' : 'Guardar cambios'))),
    ]),
  ]));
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
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(22));
    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Ink(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                eShokSelectedPalette.primary,
                Color.lerp(eShokSelectedPalette.primary, Colors.white, .22)!,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: radius,
            boxShadow: [
              BoxShadow(
                color: eShokSelectedPalette.primary.withValues(alpha: .22),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .18),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: Colors.white, size: 20),
              ),
              const SizedBox(height: 5),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    )),
                    const SizedBox(height: 4),
                    Text(description, style: TextStyle(
                      color: Colors.white.withValues(alpha: .88),
                      fontSize: 9,
                      height: 1.2,
                    )),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              const Align(
                alignment: Alignment.centerRight,
                child: Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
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


  Future<void> _openCatalogSearch({bool scanImmediately = false}) async {
    final selected = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => QuoteCatalogSearchDialog(
        store: widget.store,
        scanImmediately: scanImmediately,
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _model.text = _str(selected['device_model'], _model.text);
      _part.text = _str(selected['name']);
      final suggested = _num(selected['suggested_price']);
      if (suggested > 0) _total.text = suggested.toStringAsFixed(2);
    });
  }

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
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    body: SafeArea(child: Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Row(children: [
            Expanded(child: FilledButton.icon(
              onPressed: _working ? null : _openCatalogSearch,
              icon: const Icon(Icons.search),
              label: const Text('Buscar refacción'),
            )),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Escanear código de barras de refacción',
              onPressed: _working ? null : () => _openCatalogSearch(scanImmediately: true),
              icon: const Icon(Icons.qr_code_scanner),
              style: IconButton.styleFrom(
                foregroundColor: eShokPurple,
                backgroundColor: eShokPurpleLight.withValues(alpha: .45),
                minimumSize: const Size(52, 52),
              ),
            ),
          ]),
          const SizedBox(height: 14),
          const SectionHeading('Datos del equipo'),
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

class QuoteCatalogSearchDialog extends StatefulWidget {
  const QuoteCatalogSearchDialog({super.key, required this.store, this.scanImmediately = false});
  final LocalStore store;
  final bool scanImmediately;
  @override
  State<QuoteCatalogSearchDialog> createState() => _QuoteCatalogSearchDialogState();
}

class _QuoteCatalogSearchDialogState extends State<QuoteCatalogSearchDialog> {
  final _query = TextEditingController();
  bool _scanning = false;
  bool _busy = false;
  List<Map<String, Object?>> _results = [];

  @override
  void initState() {
    super.initState();
    _scanning = widget.scanImmediately;
  }

  @override
  void dispose() { _query.dispose(); super.dispose(); }

  Future<void> _search([String? value]) async {
    if (value != null) _query.text = value;
    final term = _query.text.trim();
    if (term.isEmpty) { setState(() => _results = []); return; }
    setState(() => _busy = true);
    try {
      final like = '%$term%';
      final own = await widget.store.db.rawQuery(
        """SELECT id, name, barcode, sku, category, stock, cost,
          price AS suggested_price, 'INVENTARIO PROPIO' AS source,
          '' AS supplier_name, '' AS device_model
          FROM inventory_items
          WHERE is_demo=0 AND UPPER(COALESCE(category,'')) LIKE '%REFACC%'
            AND (name LIKE ? OR barcode LIKE ? OR sku LIKE ?)
          ORDER BY name LIMIT 35""", [like, like, like]);
      final providers = await widget.store.db.rawQuery(
        """SELECT c.id, c.name, c.barcode, c.sku, c.category, c.stock, c.cost,
          CASE WHEN c.markup_type='FIXED' THEN c.cost+c.markup_value
               ELSE c.cost+(c.cost*c.markup_value/100.0) END AS suggested_price,
          'PROVEEDOR' AS source, s.name AS supplier_name, '' AS device_model
          FROM supplier_catalog_items c
          JOIN suppliers s ON s.id=c.supplier_id
          WHERE c.active=1 AND UPPER(COALESCE(c.category,'')) LIKE '%REFACC%'
            AND (c.name LIKE ? OR c.barcode LIKE ? OR c.sku LIKE ? OR s.name LIKE ?)
          ORDER BY s.name, c.name LIMIT 60""", [like, like, like, like]);
      if (!mounted) return;
      setState(() {
        _results = [...own, ...providers];
        _busy = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo consultar el catálogo: $error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(14),
    child: SizedBox(
      width: 560,
      height: MediaQuery.of(context).size.height * .82,
      child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 14, 8, 8), child: Row(children: [
          const Expanded(child: Text('Buscar piezas y proveedores', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
        ])),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onSubmitted: _search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Código de barras, proveedor o nombre',
            suffixIcon: IconButton(
              tooltip: 'Escanear código de barras',
              onPressed: () => setState(() => _scanning = !_scanning),
              icon: Icon(_scanning ? Icons.keyboard : Icons.qr_code_scanner),
            ),
          ),
        )),
        if (_scanning) SizedBox(
          height: 190,
          child: MobileScanner(
            onDetect: (capture) {
              final code = (capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue);
              if (code == null || code.isEmpty || !_scanning) return;
              setState(() => _scanning = false);
              _search(code);
            },
          ),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 4), child: SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _search,
            icon: const Icon(Icons.manage_search),
            label: const Text('Buscar'),
          ),
        )),
        if (_busy) const LinearProgressIndicator(),
        Expanded(child: _results.isEmpty
          ? Center(child: Text(_query.text.isEmpty ? 'Escribe un código, proveedor o nombre.' : 'Sin resultados. Prueba otra búsqueda.',
              textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF81778D))))
          : ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: _results.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final item = _results[index];
                final isProvider = _str(item['source']) == 'PROVEEDOR';
                return ListTile(
                  dense: true,
                  leading: Icon(isProvider ? Icons.storefront_outlined : Icons.inventory_2_outlined, color: eShokPurple),
                  title: Text(_str(item['name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                  subtitle: Text([
                    isProvider ? _str(item['supplier_name']) : 'Inventario propio',
                    if (_str(item['barcode']).isNotEmpty) 'CB: ${item['barcode']}',
                    'Existencia: ${_num(item['stock']).toStringAsFixed(0)}',
                    'Costo: ${_money(item['cost'])}',
                  ].join(' · '), style: const TextStyle(fontSize: 10)),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(_money(item['suggested_price']), style: const TextStyle(fontWeight: FontWeight.w900, color: eShokPurple)),
                    const Text('Precio sugerido', style: TextStyle(fontSize: 8)),
                  ]),
                  onTap: () => Navigator.pop(context, item),
                );
              },
            )),
      ]),
    ),
  );
}

const Map<String, Object?>? _activeDashboardAnnouncement = null;

class _DashboardAnnouncementCard extends StatelessWidget {
  const _DashboardAnnouncementCard({required this.announcement});
  final Map<String, Object?> announcement;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14), border: Border.all(color: Theme.of(context).dividerColor)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.campaign_outlined, color: Theme.of(context).colorScheme.secondary),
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
      Expanded(child: Text(label, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700))),
      Text(_money(value), style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w800)),
    ]),
    const SizedBox(height: 5),
    ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: fraction, minHeight: 7, backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest, color: color)),
  ]);
}

class OrderListTile extends StatelessWidget {
  const OrderListTile({super.key, required this.order, required this.onTap});
  final Map<String, Object?> order;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final status = OrderWorkflow.normalizeStatus(_str(order['status']));
    final deliveredWithoutWarranty = status == 'ENTREGADO' &&
        ((_num(order['warranty_days']) <= 0) ||
         _str(order['warranty_status']).toUpperCase() == 'EXPIRED' ||
         _str(order['warranty_status']).toUpperCase() == 'NOT_APPLICABLE');
    final statusAccent = status == 'NO_REPARABLE'
        ? const Color(0xFF7A243E)
        : deliveredWithoutWarranty
            ? const Color(0xFF7655B3)
            : _statusColor(status);
    return Padding(padding: const EdgeInsets.only(top: 8), child: Material(
      color: Theme.of(context).cardColor, borderRadius: BorderRadius.circular(16),
      child: InkWell(borderRadius: BorderRadius.circular(16), onTap: onTap, child: Container(
        padding: const EdgeInsets.all(13), decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: Theme.of(context).dividerColor)),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondary.withValues(alpha: .27),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(Icons.phone_android, color: Theme.of(context).colorScheme.primary),
          ),
          const SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_str(order['brand'], 'Equipo')} ${_str(order['model'])}'.trim(), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Theme.of(context).colorScheme.onSurface), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3), Text('${_str(order['folio'])}  ·  ${_str(order['client_name'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
          ])),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            _OrderStatusBadge(status: status, color: statusAccent),
            const SizedBox(height: 5),
            Text(_money(order['total']), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
          ]),
        ]),
      )),
    ));
  }
}

Color _statusColor(String status) => switch (status) {
  'NO_REPARABLE' => const Color(0xFF7A243E),
  'ENTREGADO' => const Color(0xFF279B78),
  'REPARACION' || 'PRUEBAS' => const Color(0xFF7655B3),
  'DIAGNOSTICO' => const Color(0xFF477FC1),
  'ESPERA_AUTORIZACION' || 'ESPERA_REFACCION' => const Color(0xFFB58A32),
  'LISTO' => const Color(0xFF258A62),
  'CANCELADO' => const Color(0xFFB15B65),
  _ => const Color(0xFF64748B),
};

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});
  final String status;
  @override
  Widget build(BuildContext context) => _OrderStatusBadge(status: status, color: _statusColor(status));
}

class _OrderStatusBadge extends StatelessWidget {
  const _OrderStatusBadge({required this.status, required this.color});
  final String status;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withValues(alpha: .22)),
    ),
    child: Text(
      OrderWorkflow.label(status),
      style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: color),
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, required this.message});
  final String title, message;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 34), child: Column(children: [
    Container(width: 58, height: 58, decoration: BoxDecoration(color: eShokPurpleLight.withValues(alpha: .25), shape: BoxShape.circle), child: const Icon(Icons.inbox_outlined, color: eShokPurple, size: 27)),
    const SizedBox(height: 12), Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
    const SizedBox(height: 4), Text(message, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant), textAlign: TextAlign.center),
  ]));
}

class MorePage extends StatelessWidget {
  const MorePage({super.key, required this.open, required this.role});
  final ValueChanged<String> open;
  final String role;

  @override
  Widget build(BuildContext context) => PageFrame(child: ListView(children: [
    const SizedBox(height: 2),
    GridView.count(
      key: _interfaceTourKey('more_modules'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 2,
      childAspectRatio: 1.48,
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
        if (AuthService.can(role, 'settings.manage'))
          _moduleTile(context, 'Anuncios', 'Promociones y patrocinadores', Icons.campaign_outlined, 'anuncios', open),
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
    Container(width: 38, height: 38, decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: Theme.of(context).colorScheme.secondary, size: 21)),
    const SizedBox(height: 14),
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
