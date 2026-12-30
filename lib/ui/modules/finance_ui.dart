part of '../app.dart';

class CashPage extends StatefulWidget { const CashPage({super.key, required this.store}); final LocalStore store; @override State<CashPage> createState() => _CashPageState(); }
class _CashPageState extends State<CashPage> {
  late Future<Map<String, double>> _summary;
  late Future<List<Map<String, Object?>>> _movements;
  @override void initState() { super.initState(); _refresh(); widget.store.dataRevision.addListener(_onDataChanged); }
  void _refresh() { _summary = widget.store.cashSummary(); _movements = widget.store.cashMovements(); }
  void _onDataChanged() { if (mounted) setState(_refresh); }
  @override void dispose() { widget.store.dataRevision.removeListener(_onDataChanged); super.dispose(); }
  Future<void> _movement() async { final ok = await showDialog<bool>(context: context, builder: (_) => CashMovementDialog(store: widget.store)); if (ok == true && mounted) setState(_refresh); }
  Future<void> _cut(double expected) async { final c = TextEditingController(text: expected.toStringAsFixed(2)); final note = TextEditingController(); final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Cerrar corte de caja'), content: Column(mainAxisSize: MainAxisSize.min, children: [Text('Efectivo esperado: ${_money(expected)}'), const SizedBox(height: 8), TextField(controller: c, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Efectivo contado')), const SizedBox(height: 8), TextField(controller: note, decoration: const InputDecoration(labelText: 'Observaciones'))]), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cerrar corte'))])); if (ok == true) { try { await widget.store.closeCashCut(double.parse(c.text), note.text); if (mounted) setState(_refresh); } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'))); } } }
  @override Widget build(BuildContext context) => PageFrame(child: FutureBuilder<Map<String, double>>(future: _summary, builder: (context, snap) {
    if (!snap.hasData) return const Center(child: CircularProgressIndicator());
    final s = snap.data!;
    return RefreshIndicator(onRefresh: () async { setState(_refresh); await Future.wait([_summary, _movements]); }, child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      children: [
        SectionHeading('Cortes de caja', subtitle: 'Movimientos, efectivo y arqueos', trailing: PopupMenuButton<String>(onSelected: (v) { if (v == 'movement') _movement(); if (v == 'cut') _cut(s['balance'] ?? 0); }, itemBuilder: (_) => const [PopupMenuItem(value: 'movement', child: Text('Nuevo movimiento')), PopupMenuItem(value: 'cut', child: Text('Cerrar corte'))], child: const Icon(Icons.more_vert))),
        const SizedBox(height: 12),
        GlassCard(gradient: LinearGradient(colors: [Theme.of(context).colorScheme.surfaceContainerHighest, Theme.of(context).cardColor]), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Efectivo esperado', style: TextStyle(fontSize: 11, color: Color(0xFF80768C), fontWeight: FontWeight.w700)),
          const SizedBox(height: 4), Text(_money(s['balance']), style: const TextStyle(fontSize: 30, color: eShokPurple, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          Row(children: [Expanded(child: _smallStat(context, 'Entradas efectivo', _money(s['income']), const Color(0xFF258A62))), Expanded(child: _smallStat(context, 'Salidas efectivo', _money(s['expense']), const Color(0xFFB65E69)))]),
          const SizedBox(height: 7), Align(alignment: Alignment.centerLeft, child: _smallStat(context, 'Saldo electrónico del periodo', _money(s['digital_balance']), const Color(0xFF4774B5))),
          const SizedBox(height: 11), const Divider(height: 22),
          const Align(alignment: Alignment.centerLeft, child: Text('Rentabilidad del corte', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900))),
          const SizedBox(height: 8),
          Row(children: [Expanded(child: _smallStat(context, 'Mano de obra', _money(s['labor_revenue']), const Color(0xFF4774B5))), Expanded(child: _smallStat(context, 'Piezas cobradas', _money(s['parts_revenue']), const Color(0xFF4774B5)))]),
          const SizedBox(height: 7), Row(children: [Expanded(child: _smallStat(context, 'Costo de piezas', _money(s['parts_cost']), const Color(0xFFB65E69))), Expanded(child: _smallStat(context, 'Utilidad en piezas', _money(s['parts_profit']), const Color(0xFF258A62)))]),
          const SizedBox(height: 7), Row(children: [Expanded(child: _smallStat(context, 'Costo mercancía POS', _money(s['pos_cost']), const Color(0xFFB65E69))), Expanded(child: _smallStat(context, 'Utilidad POS', _money(s['pos_profit']), const Color(0xFF258A62)))]),
          const SizedBox(height: 7), Align(alignment: Alignment.centerLeft, child: _smallStat(context, 'Utilidad bruta del periodo', _money(s['gross_profit']), const Color(0xFF258A62))),
          const SizedBox(height: 11), Row(children: [Expanded(child: OutlinedButton.icon(onPressed: _movement, icon: const Icon(Icons.add), label: const Text('Movimiento'))), const SizedBox(width: 8), Expanded(child: FilledButton.icon(onPressed: () => _cut(s['balance'] ?? 0), icon: const Icon(Icons.lock_clock), label: const Text('Cerrar corte')))]),
        ])),
        const SizedBox(height: 18), const SectionHeading('Últimos movimientos'), const SizedBox(height: 7),
        FutureBuilder<List<Map<String, Object?>>>(future: _movements, builder: (context, m) {
          if (!m.hasData) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
          final rows = m.data!;
          if (rows.isEmpty) return const EmptyState(title: 'Sin movimientos', message: 'Las entradas de ventas y pagos aparecerán aquí.');
          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: Scrollbar(
              thumbVisibility: rows.length > 4,
              child: ListView.separated(
                shrinkWrap: true,
                primary: false,
                physics: const ClampingScrollPhysics(),
                itemCount: rows.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final inc = row['movement_type'] == 'IN';
                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: CircleAvatar(
                      backgroundColor: (inc ? const Color(0xFF29966F) : const Color(0xFFB65E69)).withValues(alpha: .12),
                      child: Icon(inc ? Icons.south_west : Icons.north_east, color: inc ? const Color(0xFF29966F) : const Color(0xFFB65E69)),
                    ),
                    title: Text(_str(row['concept']), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    subtitle: Text('${_date(row['created_at'])} · ${_str(row['payment_method'], 'EFECTIVO')}', style: const TextStyle(fontSize: 9)),
                    trailing: Text('${inc ? '+' : '-'}${_money(row['amount'])}', style: TextStyle(fontWeight: FontWeight.w900, color: inc ? const Color(0xFF258A62) : const Color(0xFFB65E69))),
                  );
                },
              ),
            ),
          );
        }),
        const SizedBox(height: 18),
      ],
    ));
  }));
}
Widget _smallStat(BuildContext context, String label, String value, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)), const SizedBox(height: 2), Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: color))]);

class CashMovementDialog extends StatefulWidget { const CashMovementDialog({super.key, required this.store}); final LocalStore store; @override State<CashMovementDialog> createState() => _CashMovementDialogState(); }
class _CashMovementDialogState extends State<CashMovementDialog> {
  final amount = TextEditingController();
  final concept = TextEditingController();
  bool income = true;
  String method = 'EFECTIVO';

  @override
  void dispose() {
    amount.dispose();
    concept.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Movimiento de caja'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: true, label: Text('Entrada')),
          ButtonSegment(value: false, label: Text('Salida')),
        ],
        selected: {income},
        onSelectionChanged: (value) => setState(() => income = value.first),
      ),
      const SizedBox(height: 9),
      _field(amount, 'Importe', required: true, number: true),
      const SizedBox(height: 8),
      _field(concept, 'Concepto', required: true),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: method,
        decoration: const InputDecoration(labelText: 'Medio de pago'),
        items: const ['EFECTIVO', 'TRANSFERENCIA', 'TARJETA', 'OTRO']
          .map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(),
        onChanged: (value) => setState(() => method = value ?? method),
      ),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
      FilledButton(
        onPressed: () async {
          try {
            await widget.store.addCashMovement(
              income: income,
              amount: double.parse(amount.text.replaceAll(',', '.')),
              concept: concept.text,
              paymentMethod: method,
            );
            if (context.mounted) Navigator.pop(context, true);
          } catch (e) {
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
          }
        },
        child: const Text('Guardar'),
      ),
    ],
  );
}

class WarrantiesPage extends StatefulWidget {
  const WarrantiesPage({super.key, required this.store});
  final LocalStore store;
  @override
  State<WarrantiesPage> createState() => _WarrantiesPageState();
}

class _WarrantiesPageState extends State<WarrantiesPage> {
  late Future<List<Map<String, Object?>>> _future;

  @override
  void initState() {
    super.initState();
    _refresh();
    widget.store.dataRevision.addListener(_onDataChanged);
  }

  void _refresh() => _future = widget.store.warranties();

  void _onDataChanged() {
    if (mounted) setState(_refresh);
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onDataChanged);
    super.dispose();
  }

  int _remainingDays(DateTime? end) {
    if (end == null) return 0;
    final seconds = end.difference(DateTime.now()).inSeconds;
    return seconds <= 0 ? 0 : (seconds / Duration.secondsPerDay).ceil();
  }

  Future<void> _openWarranty(Map<String, Object?> warranty) async {
    final end = DateTime.tryParse(_str(warranty['ends_at']))?.toLocal();
    final start = DateTime.tryParse(_str(warranty['starts_at']))?.toLocal();
    final days = int.tryParse(_str(warranty['days'])) ?? 0;
    final remainingDays = _remainingDays(end);
    final valid = days > 0 && end != null && end.isAfter(DateTime.now());
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    final accent = valid ? const Color(0xFF278C70) : scheme.primary;
    final firefly = valid ? const Color(0xFF31A77D) : scheme.primary;
    final gradient = dark
        ? LinearGradient(colors: [scheme.surfaceContainerHigh, scheme.surfaceContainer])
        : valid
            ? const LinearGradient(colors: [Color(0xFFDDF5E9), Color(0xFFF0FBF5)])
            : LinearGradient(colors: [scheme.primary.withValues(alpha: .13), scheme.surface]);
    final storedStatus = _str(warranty['status']);
    final statusLabel = valid
        ? 'GARANTÍA VIGENTE'
        : storedStatus == 'SIN_GARANTIA'
            ? 'SIN GARANTÍA'
            : 'GARANTÍA VENCIDA';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .9,
          ),
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
            border: Border.all(color: accent.withValues(alpha: .28)),
          ),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(child: _WarrantyFireflies(color: firefly)),
                ),
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 34, 22, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Detalle de garantía',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: Theme.of(sheetContext).colorScheme.onSurface),
                      ),
                      const SizedBox(height: 20),
                      Icon(
                        valid ? Icons.verified_user_rounded : Icons.shield_outlined,
                        color: accent,
                        size: 54,
                      ),
                      const SizedBox(height: 9),
                      Text(
                        statusLabel,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: accent, letterSpacing: .45),
                      ),
                      const SizedBox(height: 22),
                      _warrantyRow('Folio', _str(warranty['folio'])),
                      _warrantyRow('Cliente', _str(warranty['client_name'])),
                      _warrantyRow('Equipo', '${_str(warranty['brand'])} ${_str(warranty['model'])}'.trim()),
                      _warrantyRow('Tipo', _str(warranty['type_name'])),
                      _warrantyRow('Duración', days > 0 ? '$days días' : '0 días'),
                      _warrantyRow('Inicio', start == null ? '' : _day(warranty['starts_at'])),
                      _warrantyRow('Tiempo restante', end == null ? '' : valid ? '$remainingDays días' : 'Vencida'),
                      _warrantyRow('Cobertura', _str(warranty['coverage'])),
                      _warrantyRow('Cómo hacerla válida', _str(warranty['claim_process'])),
                      _warrantyRow('Resolución', _str(warranty['resolution'])),
                      _warrantyRow('Condiciones', _str(warranty['conditions'])),
                      _warrantyRow('Términos', _str(warranty['terms'])),
                      if (_str(warranty['was_order_deleted']) == '1' || warranty['was_order_deleted'] == 1) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFB65E69).withValues(alpha: .09),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: const Text(
                            'Esta orden fue eliminada previamente. La garantía se conserva en consulta histórica durante cinco días.',
                            style: TextStyle(fontSize: 11, color: Color(0xFFB65E69), fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      Align(
                        alignment: Alignment.center,
                        child: TextButton.icon(
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: const Icon(Icons.close_rounded),
                          label: const Text('Cerrar'),
                          style: TextButton.styleFrom(foregroundColor: accent),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _warrantyRow(String label, String value) {
    if (value.trim().isEmpty || value == 'Sin detalle') {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(label, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700))),
        const SizedBox(width: 12),
        Flexible(child: Text(value, textAlign: TextAlign.end, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w700))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => PageFrame(child: Column(children: [
    const SizedBox(height: 4),
    Expanded(child: FutureBuilder<List<Map<String, Object?>>>(
      future: _future,
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final rows = snap.data!;
        if (rows.isEmpty) {
          return const EmptyState(
            title: 'Todavía no hay garantías',
            message: 'Las garantías configuradas en las órdenes aparecerán aquí.',
          );
        }
        return RefreshIndicator(
          onRefresh: () async => setState(_refresh),
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: rows.length,
            itemBuilder: (context, i) {
              final warranty = rows[i];
              final end = DateTime.tryParse(_str(warranty['ends_at']))?.toLocal();
              final days = int.tryParse(_str(warranty['days'])) ?? 0;
              final remainingDays = _remainingDays(end);
              final valid = days > 0 && end != null && end.isAfter(DateTime.now());
              final scheme = Theme.of(context).colorScheme;
              final accent = valid ? const Color(0xFF278C70) : scheme.primary;
              final gradient = Theme.of(context).brightness == Brightness.dark
                  ? LinearGradient(colors: [scheme.surfaceContainerHigh, scheme.surfaceContainer])
                  : valid
                      ? const LinearGradient(colors: [Color(0xFFE5F8EF), Color(0xFFF4FCF7)])
                      : LinearGradient(colors: [scheme.primary.withValues(alpha: .13), scheme.surface]);
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: GestureDetector(
                  onDoubleTap: () => _openWarranty(warranty),
                  child: GlassCard(
                    gradient: gradient,
                    child: Row(children: [
                      Icon(valid ? Icons.verified_user_rounded : Icons.shield_outlined, color: accent, size: 29),
                      const SizedBox(width: 11),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_str(warranty['folio']), style: const TextStyle(fontWeight: FontWeight.w800)),
                        Text('${_str(warranty['client_name'])} · ${_str(warranty['brand'])} ${_str(warranty['model'])}',
                          style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                        Text(valid ? 'Le quedan $remainingDays ${remainingDays == 1 ? 'día' : 'días'}' : end == null ? 'Sin fecha' : 'Garantía vencida', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                      ])),
                      Text(valid ? 'VIGENTE' : 'VENCIDA', style: TextStyle(fontSize: 9,
                        color: accent, fontWeight: FontWeight.w900)),
                    ]),
                  ),
                ),
              );
            },
          ),
        );
      },
    )),
  ]));
}

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key, required this.store});
  final LocalStore store;
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  late Future<Map<String, double>> _future;
  late Future<List<Map<String, Object?>>> _technicianFuture;
  int _section = 0;
  static const _sections = <String>[
    'Resumen general', 'Órdenes y servicios', 'Ventas',
    'Finanzas y caja', 'Inventario', 'Clientes y garantías',
  ];

  @override
  void initState() {
    super.initState();
    _future = widget.store.reportTotals();
    _technicianFuture = widget.store.reportTechnicianSummary();
  }

  void _refresh() => setState(() {
    _future = widget.store.reportTotals();
    _technicianFuture = widget.store.reportTechnicianSummary();
  });

  @override
  Widget build(BuildContext context) => PageFrame(
    child: FutureBuilder<Map<String, double>>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return Center(child: Text('No se pudieron cargar los reportes: ${snap.error}'));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final r = snap.data!;
        final pending = (r['orders_total'] ?? 0) - (r['orders_paid'] ?? 0);
        final visibleSections = <int>[
          if (widget.store.canAccess('reports.overview.view') || widget.store.canAccess('reports.view')) 0,
          if (widget.store.canAccess('reports.orders.view') || widget.store.canAccess('reports.overview.view') || widget.store.canAccess('reports.view')) 1,
          if (widget.store.canAccess('reports.sales.view') || widget.store.canAccess('reports.overview.view') || widget.store.canAccess('reports.view')) 2,
          if (widget.store.canAccess('reports.finance.view') || widget.store.canAccess('reports.overview.view') || widget.store.canAccess('reports.view')) 3,
          if (widget.store.canAccess('reports.inventory.view') || widget.store.canAccess('reports.overview.view') || widget.store.canAccess('reports.view')) 4,
          if (widget.store.canAccess('reports.customers.view') || widget.store.canAccess('reports.overview.view') || widget.store.canAccess('reports.view')) 5,
        ];
        if (visibleSections.isEmpty) return const Center(child: Text('No tienes permisos para ver reportes.'));
        if (!visibleSections.contains(_section)) _section = visibleSections.first;
        final content = <Widget>[
          _overviewReport(r),
          _ordersReport(r, pending),
          _salesReport(r),
          _financeReport(r, pending),
          _inventoryReport(r),
          _customersReport(r),
        ];
        return Column(children: [
          SectionHeading('Reportes', subtitle: 'Indicadores del taller · datos locales', trailing: IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh, color: eShokPurple))),
          const SizedBox(height: 10),
          SizedBox(
            height: 42,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: visibleSections.length,
              separatorBuilder: (_, _) => const SizedBox(width: 7),
              itemBuilder: (context, index) {
                final sectionIndex = visibleSections[index];
                return ChoiceChip(
                  label: Text(_sections[sectionIndex], style: const TextStyle(fontSize: 11)),
                  selected: _section == sectionIndex,
                  onSelected: (_) => setState(() => _section = sectionIndex),
                  selectedColor: Theme.of(context).colorScheme.secondaryContainer,
                  labelStyle: TextStyle(color: _section == sectionIndex ? eShokPurple : Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w700),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Expanded(child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: KeyedSubtree(key: ValueKey(_section), child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 18),
              child: content[_section],
            )),
          )),
        ]);
      },
    ),
  );

  Widget _overviewReport(Map<String, double> r) => Column(children: [
    GridView.count(
      shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 2, childAspectRatio: 1.25,
      mainAxisSpacing: 9, crossAxisSpacing: 9,
      children: [
        MetricCard(title: 'Órdenes', value: (r['orders_count'] ?? 0).toStringAsFixed(0), icon: Icons.assignment_outlined),
        MetricCard(title: 'Ventas POS', value: (r['sales_count'] ?? 0).toStringAsFixed(0), icon: Icons.point_of_sale_outlined, tint: const Color(0xFF4D8CBE)),
        MetricCard(title: 'Valor órdenes', value: _money(r['orders_total']), icon: Icons.build_outlined),
        MetricCard(title: 'Cobrado en órdenes', value: _money(r['orders_paid']), icon: Icons.payments_outlined, tint: const Color(0xFF29966F)),
      ],
    ),
    const SizedBox(height: 10),
    GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Pulso del taller', style: TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      Row(children: [
        SizedBox(width: 94, height: 94, child: Stack(alignment: Alignment.center, children: [
          SizedBox.expand(child: CircularProgressIndicator(value: 1, strokeWidth: 9, backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest, valueColor: const AlwaysStoppedAnimation(eShokPurple))),
          Text((r['orders_count'] ?? 0).toStringAsFixed(0), style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
        ])),
        const SizedBox(width: 16),
        Expanded(child: Column(children: [
          _reportLine(context, 'Pendiente por cobrar', _money((r['orders_total'] ?? 0) - (r['orders_paid'] ?? 0))),
          _reportLine(context, 'Ventas registradas', _money(r['sales_total'])),
          _reportLine(context, 'Saldo efectivo', _money(r['cash_balance'])),
        ])),
      ]),
    ])),
  ]);

  Widget _ordersReport(Map<String, double> r, double pending) => GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Órdenes y servicios', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
    const SizedBox(height: 5),
    Text('Volumen de órdenes y recuperación de servicios', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
    const SizedBox(height: 18),
    _horizontalBar('Valor registrado', r['orders_total'] ?? 0, (r['orders_total'] ?? 0) + pending, eShokPurple),
    _horizontalBar('Importe cobrado', r['orders_paid'] ?? 0, r['orders_total'] ?? 0, const Color(0xFF29966F)),
    _horizontalBar('Saldo pendiente', pending, r['orders_total'] ?? 0, const Color(0xFFE0A34B)),
    const Divider(height: 24),
    _reportLine(context, 'Órdenes registradas', (r['orders_count'] ?? 0).toStringAsFixed(0)),
    _reportLine(context, 'Ticket promedio', _money((r['orders_count'] ?? 0) == 0 ? 0 : (r['orders_total'] ?? 0) / (r['orders_count'] ?? 1))),
    const Divider(height: 24),
    const Text('Actividad por responsable', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
    const SizedBox(height: 8),
    FutureBuilder<List<Map<String, Object?>>>(
      future: _technicianFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Text('No se pudo cargar la actividad por responsable.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D)));
        if (!snapshot.hasData) return const Padding(padding: EdgeInsets.all(8), child: Center(child: CircularProgressIndicator()));
        if (snapshot.data!.isEmpty) return const Text('Aún no hay órdenes registradas.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D)));
        return Column(children: snapshot.data!.map((row) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            const Icon(Icons.engineering_outlined, size: 18, color: eShokPurple),
            const SizedBox(width: 8),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_str(row['technician']), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              Text('${(row['orders_count'] as num).toInt()} órdenes · Cobrado ${_money(row['collected_total'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ])),
            Text(_money(row['orders_total']), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
          ]),
        )).toList());
      },
    ),
  ]));

  Widget _salesReport(Map<String, double> r) => GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Ventas POS', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
    const SizedBox(height: 16),
    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(child: Text(_money(r['sales_total']), style: TextStyle(fontSize: 29, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface))),
      Text('${(r['sales_count'] ?? 0).toStringAsFixed(0)} tickets', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ]),
    const SizedBox(height: 16),
    _verticalBars([
      r['sales_total'] ?? 0,
      r['orders_paid'] ?? 0,
      r['cash_balance'] ?? 0,
      r['digital_balance'] ?? 0,
    ], const [Color(0xFF6C4AB6), Color(0xFF4D8CBE), Color(0xFF29966F), Color(0xFFB28AD8)]),
    const SizedBox(height: 8),
    Text('Ventas · cobros de órdenes · efectivo · electrónico', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
    const SizedBox(height: 12),
    _reportLine(context, 'Operaciones POS', (r['sales_count'] ?? 0).toStringAsFixed(0)),
    _reportLine(context, 'Venta promedio', _money((r['sales_count'] ?? 0) == 0 ? 0 : (r['sales_total'] ?? 0) / (r['sales_count'] ?? 1))),
  ]));

  Widget _financeReport(Map<String, double> r, double pending) => GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Finanzas y caja', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
    const SizedBox(height: 16),
    Center(child: SizedBox(width: 170, height: 170, child: Stack(alignment: Alignment.center, children: [
      SizedBox.expand(child: CircularProgressIndicator(value: 1, strokeWidth: 17, backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest, valueColor: const AlwaysStoppedAnimation(Color(0xFF29966F)))),
      const SizedBox(width: 132, height: 132, child: CircularProgressIndicator(value: 0.64, strokeWidth: 15, backgroundColor: Colors.transparent, valueColor: AlwaysStoppedAnimation(Color(0xFF6C4AB6)))),
      Column(mainAxisSize: MainAxisSize.min, children: [
        Text(_money(r['cash_balance']), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 19)),
        Text('Efectivo', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
    ]))),
    const SizedBox(height: 16),
    _reportLine(context, 'Saldo efectivo', _money(r['cash_balance'])),
    _reportLine(context, 'Saldo electrónico', _money(r['digital_balance'])),
    _reportLine(context, 'Pendiente de servicios', _money(pending)),
    _reportLine(context, 'Ventas POS', _money(r['sales_total'])),
    const Divider(height: 22),
    const Text('Rentabilidad interna', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
    const SizedBox(height: 8),
    _reportLine(context, 'Mano de obra / servicio', _money(r['labor_revenue'])),
    _reportLine(context, 'Piezas cobradas', _money(r['parts_revenue'])),
    _reportLine(context, 'Costo de piezas de órdenes', _money(r['parts_cost'])),
    _reportLine(context, 'Utilidad en piezas', _money(r['parts_profit'])),
    _reportLine(context, 'Costo de mercancía POS', _money(r['pos_cost'])),
    _reportLine(context, 'Utilidad bruta total', _money(r['gross_profit'])),
    const SizedBox(height: 5),
    const Text('Las ventas POS anteriores a .0122 no conservan el costo histórico de cada pieza; su rentabilidad no puede reconstruirse con precisión.', style: TextStyle(fontSize: 9, color: Color(0xFF8B8296))),
  ]));

  Widget _inventoryReport(Map<String, double> r) => GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Inventario', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
    const SizedBox(height: 6),
    Text('Existencias y alertas de reposición', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
    const SizedBox(height: 16),
    _reportLine(context, 'Productos registrados', (r['inventory_items'] ?? 0).toStringAsFixed(0)),
    _reportLine(context, 'Productos en mínimo o agotados', (r['inventory_low_stock'] ?? 0).toStringAsFixed(0)),
    const SizedBox(height: 10),
    _horizontalBar('Alertas de reposición', r['inventory_low_stock'] ?? 0, r['inventory_items'] ?? 0, const Color(0xFFE0A34B)),
  ]));

  Widget _customersReport(Map<String, double> r) => GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Clientes y garantías', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
    const SizedBox(height: 14),
    Row(children: [
      Expanded(child: _customerStat('Órdenes', (r['orders_count'] ?? 0).toStringAsFixed(0), Icons.people_alt_outlined)),
      const SizedBox(width: 10),
      Expanded(child: _customerStat('Garantías', 'Consulta pendiente', Icons.verified_user_outlined)),
    ]),
    const SizedBox(height: 14),
    _reportLine(context, 'Garantías registradas', (r['warranties_count'] ?? 0).toStringAsFixed(0)),
    _horizontalBar('Servicios cobrados', r['orders_paid'] ?? 0, r['orders_total'] ?? 0, const Color(0xFF29966F)),
    _horizontalBar('Servicios por cobrar', (r['orders_total'] ?? 0) - (r['orders_paid'] ?? 0), r['orders_total'] ?? 0, const Color(0xFFE0A34B)),
  ]));

  Widget _customerStat(String label, String value, IconData icon) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(15)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, color: eShokPurple, size: 20),
      const SizedBox(height: 8),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
      Text(label, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ]),
  );

  Widget _horizontalBar(String label, double value, double max, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: Text(label, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant))), Text(_money(value), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800))]),
      const SizedBox(height: 6),
      ClipRRect(borderRadius: BorderRadius.circular(20), child: LinearProgressIndicator(value: max <= 0 ? 0 : (value / max).clamp(0, 1).toDouble(), minHeight: 9, backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest, valueColor: AlwaysStoppedAnimation(color))),
    ]),
  );

  Widget _verticalBars(List<double> values, List<Color> colors) {
    final max = values.fold<double>(0, (a, b) => a > b ? a : b);
    return SizedBox(height: 130, child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List.generate(values.length, (i) => Expanded(child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
          Text(values[i] >= 1000 ? '${(values[i] / 1000).toStringAsFixed(1)}k' : values[i].toStringAsFixed(0), style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
          AnimatedContainer(duration: const Duration(milliseconds: 450), height: max <= 0 ? 3 : (78 * values[i] / max).clamp(3, 78).toDouble(), decoration: BoxDecoration(color: colors[i], borderRadius: const BorderRadius.vertical(top: Radius.circular(8)))),
        ]),
      ))),
    ));
  }
}
Widget _reportLine(BuildContext context, String label, String value) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(children: [Expanded(child: Text(label, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant))), Text(value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface))]));
