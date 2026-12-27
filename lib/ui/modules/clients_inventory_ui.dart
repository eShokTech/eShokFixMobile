part of '../app.dart';

class ClientsPage extends StatefulWidget {
  const ClientsPage({super.key, required this.store});
  final LocalStore store;
  @override
  State<ClientsPage> createState() => _ClientsPageState();
}
class _ClientsPageState extends State<ClientsPage> {
  final _query = TextEditingController();
  late Future<List<Map<String, Object?>>> _future;
  int? _expandedClientId;
  @override
  void initState() {
    super.initState();
    _refresh();
    widget.store.dataRevision.addListener(_onStoreDataChanged);
  }
  void _onStoreDataChanged() {
    if (mounted) setState(_refresh);
  }
  void _refresh() => _future = widget.store.clients(query: _query.text);
  bool _can(String permission) => AuthService.can(widget.store.authenticatedUser?.role ?? '', permission);
  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreDataChanged);
    _query.dispose();
    super.dispose();
  }
  Future<void> _edit([Map<String, Object?>? item]) async {
    final result = await Navigator.push<int>(
      context,
      MaterialPageRoute(builder: (_) => ClientFormDialog(store: widget.store, client: item)),
    );
    if (result == null || !mounted) return;
    final freshClients = await widget.store.clients(query: _query.text);
    if (!mounted) return;
    setState(() => _future = Future.value(freshClients));
  }
  @override
  Widget build(BuildContext context) => PageFrame(child: Column(children: [
    Row(children: [
      Expanded(child: TextField(
        key: _interfaceTourKey('clients_search'),
        controller: _query,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: 'Buscar nombre o teléfono',
        ),
        onChanged: (_) => setState(_refresh),
      )),
      if (_can('clients.manage')) ...[
        const SizedBox(width: 8),
        FilledButton.icon(
          key: _interfaceTourKey('clients_new'),
          onPressed: () => _edit(),
          icon: const Icon(Icons.person_add_alt_1, size: 17),
          label: const Text('Nuevo'),
        ),
      ],
    ]),
    const SizedBox(height: 10),
    Expanded(child: KeyedSubtree(key: _interfaceTourKey('clients_list'), child: FutureBuilder<List<Map<String, Object?>>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return EmptyState(title: 'No se pudieron cargar los clientes', message: '${snap.error}');
        }
        final clients = snap.data ?? [];
        if (clients.isEmpty) {
          return const EmptyState(
            title: 'No hay clientes',
            message: 'Registra clientes para relacionarlos con sus equipos y órdenes.',
          );
        }
        return ListView.separated(
          itemCount: clients.length,
          separatorBuilder: (_, index) => const SizedBox(height: 8),
          itemBuilder: (tileContext, i) {
            final client = clients[i];
            final clientId = client['id'] as int;
            final expanded = _expandedClientId == clientId;
            return GestureDetector(
              onTap: () => setState(() => _expandedClientId = expanded ? null : clientId),
              onDoubleTap: () => Navigator.push(tileContext, MaterialPageRoute(
                builder: (_) => ClientRecordPage(store: widget.store, client: client),
              )),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                child: GlassCard(child: Row(children: [
                  CircleAvatar(
                    radius: 23,
                    backgroundColor: Theme.of(tileContext).colorScheme.secondaryContainer,
                    foregroundColor: Theme.of(tileContext).colorScheme.secondary,
                    child: Text(_str(client['name'], '?').substring(0, 1).toUpperCase()),
                  ),
                  const SizedBox(width: 11),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_str(client['name']), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                    const SizedBox(height: 3),
                    Text(_str(client['phone'], 'Sin teléfono'), style: const TextStyle(fontSize: 11, color: Color(0xFF81778D))),
                    const SizedBox(height: 5),
                    Wrap(spacing: 10, children: [
                      _clientCount(context, Icons.devices_other_outlined, '${client['device_count']} equipos'),
                      _clientCount(context, Icons.receipt_long_outlined, '${client['order_count']} órdenes'),
                    ]),
                  ])),
                  if (_can('clients.manage') && expanded) ...[
                    IconButton(
                      tooltip: 'Editar cliente',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _edit(client),
                      icon: Icon(Icons.edit_outlined, color: Theme.of(tileContext).colorScheme.secondary),
                    ),
                    if (_can('clients.delete'))
                      IconButton(
                        tooltip: 'Eliminar cliente',
                        visualDensity: VisualDensity.compact,
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(tileContext);
                          final confirmed = await showDialog<bool>(
                            context: tileContext,
                            builder: (dialogContext) => AlertDialog(
                              title: const Text('Eliminar cliente'),
                              content: Text('¿Quieres eliminar a ${_str(client['name'])}?'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
                                FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Eliminar')),
                              ],
                            ),
                          );
                          if (confirmed != true || !mounted) return;
                          try {
                            await widget.store.deleteClient(clientId);
                            if (mounted) {
                              setState(() {
                                _expandedClientId = null;
                                _refresh();
                              });
                            }
                          } catch (error) {
                            if (mounted) {
                              messenger.showSnackBar(SnackBar(content: Text('$error')));
                            }
                          }
                        },
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFB65E69)),
                      ),
                  ] else
                    Icon(expanded ? Icons.keyboard_arrow_up : Icons.chevron_right, color: Theme.of(tileContext).colorScheme.secondary),
                ])),
              ),
            );
          },
        );
      },
    ))),
  ]));

  Widget _clientCount(BuildContext context, IconData icon, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
    Icon(icon, size: 13, color: Theme.of(context).colorScheme.secondary),
    const SizedBox(width: 3),
    Text(label, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.secondary, fontWeight: FontWeight.w700)),
  ]);

}

class ClientRecordPage extends StatefulWidget {
  const ClientRecordPage({super.key, required this.store, required this.client});
  final LocalStore store;
  final Map<String, Object?> client;
  @override
  State<ClientRecordPage> createState() => _ClientRecordPageState();
}

class _ClientRecordPageState extends State<ClientRecordPage> {
  late Future<List<Object>> _future;
  bool _can(String permission) =>
      AuthService.can(widget.store.authenticatedUser?.role ?? '', permission);

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final clientId = widget.client['id'] as int;
    _future = Future.wait<Object>([
      widget.store.clientDevices(clientId),
      _can('orders.view') ? widget.store.orders() : Future.value(<Map<String, Object?>>[]),
      widget.store.deletedClientOrders(clientId),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Expediente del cliente')),
    body: PageFrame(child: FutureBuilder<List<Object>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return EmptyState(
            title: 'No se pudo cargar el expediente',
            message: '${snapshot.error}',
          );
        }
        final devices = snapshot.data![0] as List<Map<String, Object?>>;
        final allOrders = snapshot.data![1] as List<Map<String, Object?>>;
        final deletedOrders = snapshot.data![2] as List<Map<String, Object?>>;
        final clientId = widget.client['id'];
        final orders = allOrders.where((row) => row['client_id'] == clientId).toList();
        return ListView(children: [
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(radius: 25, backgroundColor: eShokSelectedPalette.light.withValues(alpha: .35),
                foregroundColor: eShokSelectedPalette.primary,
                child: Text(_str(widget.client['name'], '?').substring(0, 1).toUpperCase())),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_str(widget.client['name']), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                Text('ID de cliente #${_str(widget.client['id'])}', style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
                Text(_str(widget.client['phone'], 'Sin teléfono'), style: const TextStyle(fontSize: 11, color: Color(0xFF81778D))),
              ])),
            ]),
            const Divider(height: 22),
            _detail('Número / WhatsApp', _str(widget.client['phone'], 'No registrado')),
            if (_str(widget.client['secondary_phone']).trim().isNotEmpty)
              _detail('Otro número', _str(widget.client['secondary_phone'])),
          ])),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _clientMetric('Equipos', devices.length.toString(), Icons.devices_other_outlined)),
            const SizedBox(width: 8),
            Expanded(child: _clientMetric('Órdenes', orders.length.toString(), Icons.receipt_long_outlined)),
          ]),
          const SizedBox(height: 14),
          const SectionHeading('Historial de equipos', subtitle: 'Equipos registrados por este cliente'),
          if (devices.isEmpty)
            const EmptyState(title: 'Sin equipos registrados', message: 'Los equipos aparecerán cuando se registren sus órdenes.')
          else
            ...devices.map((device) => Padding(
              padding: const EdgeInsets.only(top: 7),
              child: GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(width: 40, height: 40, decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(12)),
                    child: Icon(Icons.smartphone_outlined, color: Theme.of(context).colorScheme.secondary)),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${_str(device['brand'])} ${_str(device['model'])}'.trim(),
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                    Text('IMEI: ${_str(device['imei'], 'No registrado')}',
                      style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
                  ])),
                ]),
                Builder(builder: (context) {
                  final deviceId = device['id'];
                  final deviceOrders = orders.where((order) =>
                    order['device_id'] == deviceId).toList();
                  final deletedDeviceOrders = deletedOrders.where((order) => order['device_id'] == deviceId).toList();
                  if ((deviceOrders.isEmpty && deletedDeviceOrders.isEmpty) || !_can('orders.view')) return const SizedBox.shrink();
                  return Padding(padding: const EdgeInsets.only(top: 8), child: Column(
                    children: [
                      ...deviceOrders.map((order) => ListTile(
                        dense: true, contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.receipt_long_outlined, color: eShokSelectedPalette.primary, size: 19),
                        title: Text('${_str(order['folio'])} · ${_str(order['status'])}',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                        subtitle: Text(_str(order['service_name']), style: const TextStyle(fontSize: 10)),
                        trailing: const Icon(Icons.open_in_new, size: 16),
                        onTap: () async {
                          await Navigator.push(context, MaterialPageRoute(
                            builder: (_) => OrderDetailPage(store: widget.store, orderId: order['id'] as int),
                          ));
                          if (mounted) setState(_load);
                        },
                      )),
                      ...deletedDeviceOrders.map((order) => ListTile(
                        dense: true, contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.history, color: Color(0xFFB65E69), size: 19),
                        title: Text('${_str(order['folio'])} · Orden eliminada',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                        subtitle: const Text('Esta orden fue eliminada previamente',
                          style: TextStyle(fontSize: 10, color: Color(0xFFB65E69))),
                      )),
                    ],
                  ));
                }),
              ])),
            )),
          if (_can('orders.view') && deletedOrders.isNotEmpty) ...[
            const SizedBox(height: 14),
            const SectionHeading('Órdenes eliminadas', subtitle: 'Referencias históricas disponibles durante cinco días'),
            ...deletedOrders.map((order) => Padding(
              padding: const EdgeInsets.only(top: 7),
              child: GlassCard(child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history, color: Color(0xFFB65E69)),
                title: Text('${_str(order['folio'])} · ${_str(order['service_name'])}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                subtitle: const Text('Esta orden fue eliminada previamente',
                  style: TextStyle(fontSize: 10, color: Color(0xFFB65E69))),
                trailing: const Icon(Icons.lock_outline, size: 17),
              )),
            )),
          ],
          const SizedBox(height: 14),
          const SectionHeading('Historial de órdenes', subtitle: 'Cada ingreso, diagnóstico, reparación y entrega'),
          if (!_can('orders.view'))
            const EmptyState(title: 'Acceso restringido', message: 'Tu rol no tiene permiso para consultar las órdenes.')
          else if (orders.isEmpty)
            const EmptyState(title: 'Sin órdenes', message: 'Este cliente todavía no tiene órdenes de servicio.')
          else
            ...orders.map((order) => Padding(
              padding: const EdgeInsets.only(top: 7),
              child: GlassCard(child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.assignment_outlined, color: Theme.of(context).colorScheme.secondary),
                title: Text('${_str(order['folio'])} · ${_str(order['status'])}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                subtitle: Text('${_str(order['brand'])} ${_str(order['model'])} · ${_str(order['service_name'])}',
                  style: const TextStyle(fontSize: 10)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => OrderDetailPage(store: widget.store, orderId: order['id'] as int),
                  ));
                  if (mounted) setState(_load);
                },
              )),
            )),
        ]);
      },
    )),
  );

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 85, child: Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF81778D)))),
      Expanded(child: Text(value, style: const TextStyle(fontSize: 11))),
    ]),
  );

  Widget _clientMetric(String label, String value, IconData icon) => GlassCard(
    child: Row(children: [
      Icon(icon, color: Theme.of(context).colorScheme.secondary),
      const SizedBox(width: 8),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
      ])),
    ]),
  );
}

class ClientFormDialog extends StatefulWidget {
  const ClientFormDialog({super.key, required this.store, this.client});
  final LocalStore store;
  final Map<String, Object?>? client;
  @override
  State<ClientFormDialog> createState() => _ClientFormDialogState();
}
class _ClientFormDialogState extends State<ClientFormDialog> {
  late final _name = TextEditingController(text: _str(widget.client?['name']));
  late final _phone = TextEditingController(text: _str(widget.client?['phone']));
  late final _secondaryPhone = TextEditingController(text: _str(widget.client?['secondary_phone']));
  final _form = GlobalKey<FormState>();
  @override
  void dispose() { for (final c in [_name,_phone,_secondaryPhone]) { c.dispose(); } super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back)),
      title: Text(widget.client == null ? 'Nuevo cliente' : 'Editar cliente'),
    ),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _field(_name, 'Nombre completo', required: true),
          const SizedBox(height: 12),
          _field(_phone, 'Número / WhatsApp'),
          const SizedBox(height: 12),
          _field(_secondaryPhone, 'Otro número (opcional)'),
        ],
      ),
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton.icon(
          onPressed: () async {
            if (!_form.currentState!.validate()) return;
            try {
              final id = await widget.store.saveClient(
                id: widget.client?['id'] as int?, name: _name.text,
                phone: _phone.text, whatsapp: _phone.text,
                secondaryPhone: _secondaryPhone.text,
              );
              if (context.mounted) Navigator.pop(context, id);
            } catch (error) {
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
            }
          },
          icon: const Icon(Icons.save_outlined),
          label: const Text('Guardar cliente'),
        ),
      ),
    ),
  );
}

class InventoryPage extends StatefulWidget {
  const InventoryPage({super.key, required this.store});
  final LocalStore store;
  @override
  State<InventoryPage> createState() => _InventoryPageState();
}
class _InventoryPageState extends State<InventoryPage> with SingleTickerProviderStateMixin {
  final _query = TextEditingController();
  late Future<List<Map<String, Object?>>> _future;
  int? _selectedItemId;
  bool _actionsVisible = false;
  late final AnimationController _pulse;
  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
    _refresh();
    widget.store.dataRevision.addListener(_onStoreDataChanged);
  }
  void _onStoreDataChanged() { if (mounted) setState(_refresh); }
  void _refresh() => _future = widget.store.inventory(query: _query.text);
  bool _canManage() => AuthService.can(widget.store.authenticatedUser?.role ?? '', 'inventory.manage');
  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreDataChanged);
    _pulse.dispose();
    _query.dispose();
    super.dispose();
  }
  Future<void> _edit([Map<String, Object?>? item]) async {
    final r = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => InventoryFormDialog(store: widget.store, item: item)));
    if (r == true && mounted) setState(_refresh);
  }
  Future<void> _adjust(Map<String, Object?> item) async {
    final r = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => StockDialog(store: widget.store, item: item)));
    if (r == true && mounted) setState(_refresh);
  }
  Future<void> _history(Map<String, Object?> item) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => InventoryMovementHistoryDialog(store: widget.store, item: item)));
  }
  Future<void> _delete(Map<String, Object?> item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar artículo'),
        content: Text('¿Eliminar "${_str(item['name'])}" del inventario? Esta acción solo estará disponible después de validar el PIN de administrador.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continuar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final pinController = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('PIN de administrador'),
        content: TextField(
          controller: pinController,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          decoration: const InputDecoration(labelText: 'PIN de 6 dígitos'),
          onSubmitted: (value) => Navigator.pop(ctx, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, pinController.text), child: const Text('Validar y eliminar')),
        ],
      ),
    );
    pinController.dispose();
    if (pin == null || !mounted) return;
    try {
      await AuthService(widget.store.db).verifyAdministratorPin(pin);
      final archived = await widget.store.deleteInventoryItem(item['id'] as int);
      if (!mounted) return;
      setState(() {
        _selectedItemId = null;
        _actionsVisible = false;
        _refresh();
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        archived
          ? 'Artículo archivado. Se conservó su historial y ya no aparece en el inventario activo.'
          : 'Artículo eliminado del inventario.',
      )));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }
  Future<void> _rotationInsight(Map<String, Object?> item) async {
    final created = DateTime.tryParse(_str(item['created_at']));
    final lastSale = DateTime.tryParse(_str(item['last_sale_at']));
    final days = DateTime.now().difference(lastSale ?? created ?? DateTime.now()).inDays;
    final sold7 = _num(item['sold_7d']);
    final sold30 = _num(item['sold_30d']);
    final title = sold7 >= 5 ? 'Buena rotación' : 'Rotación lenta o nula';
    final suggestion = sold7 >= 5
      ? 'Este artículo está teniendo movimiento. Mantén una existencia adecuada y revisa su reposición.'
      : sold30 > 0
        ? 'Ha tenido ventas, pero su movimiento es bajo. Puedes probar una promoción pequeña o colocarlo junto a productos de mayor salida.'
        : 'No registra ventas en los últimos 60 días. Considera crear una promoción, ofrecerlo en paquete o reducir futuras compras.';
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Row(children: [Icon(Icons.lightbulb, color: Theme.of(ctx).colorScheme.primary), const SizedBox(width: 8), Expanded(child: Text(title))]),
      content: Text('Artículo: ${_str(item['name'])}\n\nUnidades vendidas en 7 días: ${sold7.toStringAsFixed(0)}\nUnidades vendidas en 30 días: ${sold30.toStringAsFixed(0)}\nTiempo desde el último movimiento de venta: $days días.\n\n$suggestion'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Entendido'))],
    ));
  }
  bool _isStagnant(Map<String, Object?> item) {
    final created = DateTime.tryParse(_str(item['created_at']));
    if (created == null || DateTime.now().difference(created).inDays < 60) return false;
    final lastSale = DateTime.tryParse(_str(item['last_sale_at']));
    final reference = lastSale ?? created;
    return DateTime.now().difference(reference).inDays >= 60;
  }
  @override
  Widget build(BuildContext context) => PageFrame(child: Stack(children: [
    Column(children: [
      SectionHeading('Inventario', subtitle: 'Catálogo, existencias y movimientos', trailing: _canManage() ? Wrap(
        alignment: WrapAlignment.end, spacing: 7, runSpacing: 7,
        children: [
          OutlinedButton.icon(onPressed: () async {
            final imported = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => InventoryImportPage(store: widget.store)));
            if (imported == true && mounted) setState(_refresh);
          }, icon: const Icon(Icons.file_upload_outlined, size: 16), label: const Text('Importar')),
          FilledButton.tonalIcon(onPressed: () => _edit(), icon: const Icon(Icons.add, size: 17), label: const Text('Artículo')),
        ],
      ) : null),
      const SizedBox(height: 13),
      TextField(controller: _query, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar nombre o código de barras'), onChanged: (_) => setState(_refresh)),
      const SizedBox(height: 9),
      Expanded(child: FutureBuilder<List<Map<String, Object?>>>(future: _future, builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final rows = snap.data!;
        if (rows.isEmpty) return const EmptyState(title: 'Inventario vacío', message: 'Agrega productos, refacciones y accesorios para controlar existencias.');
        return ListView.builder(
          itemCount: rows.length,
          padding: const EdgeInsets.only(bottom: 94),
          itemBuilder: (context, i) {
            final item = rows[i];
            final stock = _num(item['stock']);
            final minimum = _num(item['min_stock']);
            final out = stock <= 0;
            final low = !out && stock <= minimum;
            final stagnant = _isStagnant(item);
            final selected = _selectedItemId == item['id'];
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Material(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(17),
                child: InkWell(
                  borderRadius: BorderRadius.circular(17),
                  onTap: () => setState(() { _selectedItemId = item['id'] as int; _actionsVisible = false; }),
                  onDoubleTap: () => setState(() { _selectedItemId = item['id'] as int; _actionsVisible = true; }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(color: selected ? eShokSelectedPalette.light : Theme.of(context).dividerColor, width: selected ? 1.5 : 1),
                    ),
                    child: Row(children: [
                      Expanded(child: Text(_str(item['name']), maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Theme.of(context).colorScheme.onSurface))),
                      const SizedBox(width: 7),
                      Text(stock.toStringAsFixed(0), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                        color: out ? const Color(0xFFB42318) : low ? const Color(0xFF9A6700) : Theme.of(context).colorScheme.onSurface)),
                      const SizedBox(width: 3),
                      Text('un.', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      if (low || out) ...[
                        const SizedBox(width: 5),
                        AnimatedBuilder(animation: _pulse, builder: (_, _) => Opacity(
                          opacity: 0.45 + (_pulse.value * 0.55),
                          child: Container(
                            width: out ? 21 : 22, height: 21,
                            decoration: out ? BoxDecoration(color: const Color(0xFFD92D20), borderRadius: BorderRadius.circular(5))
                              : null,
                            child: out
                              ? const Icon(Icons.priority_high, color: Colors.white, size: 16)
                              : const Icon(Icons.warning_amber_rounded, color: Color(0xFFE5A000), size: 22),
                          ),
                        )),
                      ],
                      if (stagnant) ...[
                        const SizedBox(width: 4),
                        GestureDetector(
                          onTap: () => _rotationInsight(item),
                          child: AnimatedBuilder(animation: _pulse, builder: (_, _) => Opacity(
                            opacity: 0.4 + (_pulse.value * 0.6),
                            child: SizedBox(
                              width: 22, height: 22,
                              child: Stack(alignment: Alignment.center, children: [
                                Icon(Icons.change_history, color: Theme.of(context).colorScheme.secondary, size: 25),
                                const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.lightbulb, color: Colors.white, size: 11)),
                              ]),
                            ),
                          )),
                        ),
                      ],
                      const SizedBox(width: 9),
                      Text(_money(item['price']), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.secondary)),
                    ]),
                  ),
                ),
              ),
            );
          },
        );
      })),
    ]),
    if (_selectedItemId != null && _actionsVisible)
      Positioned(
        left: 18, right: 18, bottom: 8,
        child: AnimatedOpacity(
          opacity: _actionsVisible ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          child: AnimatedSlide(
            offset: _actionsVisible ? Offset.zero : const Offset(0, 0.25),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            child: Center(child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: const Color(0xFFCBB9E8), width: 1.5),
                boxShadow: [BoxShadow(color: eShokPurple.withValues(alpha: 0.14), blurRadius: 20, offset: const Offset(0, 7))],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (_canManage()) _floatingAction(Icons.edit_outlined, 'Editar artículo', () {
                  final itemId = _selectedItemId;
                  _future.then((rows) {
                    final matches = rows.where((row) => row['id'] == itemId);
                    if (matches.isNotEmpty && mounted) _edit(matches.first);
                  });
                }),
                if (_canManage()) _floatingAction(Icons.tune_rounded, 'Ajustar existencias', () {
                  final itemId = _selectedItemId;
                  _future.then((rows) {
                    final matches = rows.where((row) => row['id'] == itemId);
                    if (matches.isNotEmpty && mounted) _adjust(matches.first);
                  });
                }),
                _floatingAction(Icons.history_rounded, 'Historial de movimientos', () {
                  final itemId = _selectedItemId;
                  _future.then((rows) {
                    final matches = rows.where((row) => row['id'] == itemId);
                    if (matches.isNotEmpty && mounted) _history(matches.first);
                  });
                }),
                if (_canManage()) _floatingAction(Icons.archive_outlined, 'Eliminar o archivar artículo', () {
                  final itemId = _selectedItemId;
                  _future.then((rows) {
                    final matches = rows.where((row) => row['id'] == itemId);
                    if (matches.isNotEmpty && mounted) _delete(matches.first);
                  });
                }),
              ]),
            )),
          ),
        ),
      ),
  ]));
  Widget _floatingAction(IconData icon, String tooltip, VoidCallback onPressed) => SizedBox(
    width: 46,
    height: 46,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 22, color: tooltip.startsWith('Eliminar') ? const Color(0xFFB65E69) : eShokPurple),
      style: IconButton.styleFrom(
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
  );
}

class InventoryMovementHistoryDialog extends StatelessWidget {
  const InventoryMovementHistoryDialog({super.key, required this.store, required this.item});
  final LocalStore store;
  final Map<String, Object?> item;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Historial del artículo')),
    body: FutureBuilder<List<Map<String, Object?>>>(
      future: store.inventoryMovementHistory(item['id'] as int),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final rows = snapshot.data!;
        if (rows.isEmpty) return const EmptyState(title: 'Sin movimientos', message: 'Este artículo todavía no tiene movimientos registrados.');
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: rows.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final row = rows[index];
            final incoming = _str(row['movement_type']).toUpperCase() == 'IN';
            return ListTile(
              leading: Icon(incoming ? Icons.south_west : Icons.north_east, color: incoming ? const Color(0xFF16865B) : const Color(0xFFB54708)),
              title: Text('${incoming ? '+' : '-'}${_num(row['quantity']).toStringAsFixed(0)} unidades'),
              subtitle: Text('${_str(row['reason'])}\n${_date(row['created_at'])}'),
              isThreeLine: true,
            );
          },
        );
      },
    ),
  );
}

class InventoryFormDialog extends StatefulWidget {
  const InventoryFormDialog({super.key, required this.store, this.item});
  final LocalStore store; final Map<String, Object?>? item;
  @override
  State<InventoryFormDialog> createState() => _InventoryFormDialogState();
}
class _InventoryFormDialogState extends State<InventoryFormDialog> {
  late final sku = TextEditingController(text: _str(widget.item?['sku']));
  late final barcode = TextEditingController(text: _str(widget.item?['barcode']));
  late final name = TextEditingController(text: _str(widget.item?['name']));
  late final category = TextEditingController(text: _str(widget.item?['category'], 'General'));
  List<String> categories = ['General'];
  String pricingMode = 'direct';
  bool _updatingPrice = false;
  late final stock = TextEditingController(text: _str(widget.item?['stock'], '0'));
  late final minStock = TextEditingController(text: _str(widget.item?['min_stock'], '0'));
  late final cost = TextEditingController(text: _str(widget.item?['cost'], '0'));
  late final price = TextEditingController(text: _str(widget.item?['price'], '0'));
  late final location = TextEditingController(text: _str(widget.item?['location']));
  late final pricingValue = TextEditingController(text: '30');
  late final priceReason = TextEditingController();
  final form = GlobalKey<FormState>();
  @override
  void initState() {
    super.initState();
    _loadCategories();
    price.addListener(_syncMarginFromPrice);
  }

  Future<void> _loadCategories() async {
    try {
      final rows = await widget.store.inventory();
      final values = rows.map((row) => _str(row['category']).trim())
        .where((value) => value.isNotEmpty).toSet().toList()..sort();
      if (!mounted) return;
      setState(() {
        categories = {'General', ...values, if (category.text.trim().isNotEmpty) category.text.trim()}.toList()..sort();
        if (category.text.trim().isEmpty) category.text = 'General';
      });
    } catch (_) {}
  }

  Future<void> _createCategory() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Crear categoría'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Nombre', hintText: 'Ej. Refacciones'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          FilledButton(onPressed: () {
            final name = controller.text.trim();
            if (name.isNotEmpty) Navigator.pop(dialogContext, name);
          }, child: const Text('Crear')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    final normalized = value.trim();
    setState(() {
      if (!categories.any((item) => item.toLowerCase() == normalized.toLowerCase())) categories.add(normalized);
      category.text = normalized;
    });
  }

  double _calculatedPrice() {
    final base = val(cost);
    final factor = val(pricingValue);
    if (pricingMode == 'markup') return base * (1 + factor / 100);
    if (pricingMode == 'margin') return factor >= 100 ? base : base / (1 - factor / 100);
    return val(price);
  }

  void _recalculatePrice() {
    if (pricingMode == 'direct' || _updatingPrice) return;
    _updatingPrice = true;
    price.text = _calculatedPrice().toStringAsFixed(2);
    _updatingPrice = false;
  }

  void _syncMarginFromPrice() {
    if (_updatingPrice || pricingMode == 'direct') return;
    final base = val(cost), sale = val(price);
    if (base <= 0 || sale <= 0) return;
    final ratio = pricingMode == 'markup' ? ((sale / base) - 1) * 100 : ((sale - base) / sale) * 100;
    _updatingPrice = true;
    pricingValue.text = ratio.toStringAsFixed(2);
    _updatingPrice = false;
    if (mounted) setState(() {});
  }

  @override
  void dispose() { price.removeListener(_syncMarginFromPrice); for (final c in [sku,barcode,name,category,stock,minStock,cost,price,location,pricingValue,priceReason]) { c.dispose(); } super.dispose(); }
  double val(TextEditingController c) => double.tryParse(c.text) ?? 0;
  bool get priceChanged => widget.item != null &&
      (val(price) - _num(widget.item?['price'])).abs() >= 0.01;
  Future<void> _scanBarcode() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (code != null && mounted) setState(() => barcode.text = code);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        tooltip: 'Regresar',
        onPressed: () => Navigator.pop(context, false),
        icon: const Icon(Icons.arrow_back),
      ),
      title: Text(widget.item == null ? 'Nuevo artículo' : 'Editar artículo'),
    ),
    body: SafeArea(
      child: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            _field(name, 'Nombre', required: true),
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _field(barcode, 'Código QR / barras')),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: IconButton.filledTonal(
                  tooltip: 'Escanear con cámara',
                  onPressed: _scanBarcode,
                  icon: const Icon(Icons.qr_code_scanner),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: AnimatedSelectField<String>(
                value: categories.contains(category.text) ? category.text : 'General',
                label: 'Categoría',
                options: categories.map((value) => AnimatedSelectOption(value, value)).toList(),
                onChanged: (value) => setState(() => category.text = value),
              )),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: IconButton.filledTonal(
                  tooltip: 'Crear categoría',
                  onPressed: _createCategory,
                  icon: const Icon(Icons.create_new_folder_outlined),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: widget.item == null
                ? _field(stock, 'Existencia inicial', number: true)
                : InputDecorator(
                    decoration: const InputDecoration(labelText: 'Existencia actual'),
                    child: Text(_str(widget.item?['stock'], '0')),
                  )),
              const SizedBox(width: 8),
              Expanded(child: _field(minStock, 'Mínimo', number: true)),
            ]),
            if (widget.item != null) ...[
              const SizedBox(height: 8),
              const Text('Para modificar existencias, registra un movimiento de inventario. Así se conserva el historial.',
                style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
            ],
            const SizedBox(height: 12),
            _field(cost, 'Costo para el taller', number: true,
              onChanged: (_) { _recalculatePrice(); setState(() {}); }),
            const SizedBox(height: 12),
            AnimatedSelectField<String>(
              value: pricingMode,
              label: '¿Cómo quieres definir la venta al público?',
              options: const [
                AnimatedSelectOption('direct', 'Precio directo'),
                AnimatedSelectOption('markup', 'Margen sobre costo (%)'),
                AnimatedSelectOption('margin', 'Margen sobre venta (%)'),
              ],
              onChanged: (value) => setState(() {
                pricingMode = value;
                if (pricingMode != 'direct') {
                  pricingValue.text = pricingMode == 'markup' ? '30' : '23.08';
                  _recalculatePrice();
                }
              }),
            ),
            if (pricingMode != 'direct') ...[
              const SizedBox(height: 10),
              _field(pricingValue,
                pricingMode == 'markup' ? 'Porcentaje sobre costo (%)' : 'Margen deseado sobre venta (%)',
                number: true,
                onChanged: (_) { _recalculatePrice(); setState(() {}); }),
              const SizedBox(height: 5),
              Text(pricingMode == 'markup'
                ? 'El precio se calcula sumando este porcentaje al costo del taller.'
                : 'El precio se calcula para que la utilidad represente este porcentaje de la venta.',
                style: const TextStyle(fontSize: 11, color: Color(0xFF81778D))),
            ],
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _field(price, 'Venta al público', number: true,
                onChanged: (_) => setState(() {}))),
              const SizedBox(width: 8),
              Expanded(child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Margen real'),
                child: Text(cost.text.trim().isEmpty || val(price) <= 0
                  ? '—'
                  : '${(((val(price) - val(cost)) / val(price)) * 100).toStringAsFixed(1)}%',
                  style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.secondary)),
              )),
            ]),
            if (pricingMode != 'direct') ...[
              const SizedBox(height: 4),
              const Text('Si cambias manualmente la venta al público, el porcentaje se ajusta automáticamente.',
                style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
            ],
            if (priceChanged) ...[
              const SizedBox(height: 12),
              _field(priceReason, 'Motivo del cambio de precio', required: true, lines: 2),
              const SizedBox(height: 4),
              const Text('El cambio quedará registrado con el usuario, precio anterior y nuevo precio.',
                style: TextStyle(fontSize: 10, color: Color(0xFF81778D))),
            ],
            const SizedBox(height: 12),
            _field(location, 'Ubicación'),
          ],
        ),
      ),
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton.icon(
          onPressed: () async {
            if (!form.currentState!.validate()) return;
            try {
              await widget.store.saveInventoryItem(
                id: widget.item?['id'] as int?, sku: barcode.text, barcode: barcode.text,
                name: name.text, category: category.text,
                stock: widget.item == null ? val(stock) : _num(widget.item?['stock']),
                minStock: val(minStock), cost: val(cost), price: val(price),
                location: location.text, priceChangeReason: priceReason.text,
              );
              if (widget.item == null) unawaited(AppSoundService.play(AppSound.itemCreated));
              if (context.mounted) Navigator.pop(context, true);
            } catch (error) {
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
            }
          },
          icon: const Icon(Icons.save_outlined),
          label: const Text('Guardar artículo'),
        ),
      ),
    ),
  );
}

class StockDialog extends StatefulWidget {
  const StockDialog({super.key, required this.store, required this.item});
  final LocalStore store; final Map<String, Object?> item;
  @override
  State<StockDialog> createState() => _StockDialogState();
}
class _StockDialogState extends State<StockDialog> {
  final qty = TextEditingController(); final reason = TextEditingController(); bool incoming = true;
  @override
  void dispose() { qty.dispose(); reason.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(onPressed: () => Navigator.pop(context, false), icon: const Icon(Icons.arrow_back)),
      title: const Text('Movimiento de inventario'),
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(_str(widget.item['name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        const SizedBox(height: 5),
        Text('Existencia actual: ${_num(widget.item['stock'])}', style: const TextStyle(color: Color(0xFF857B91))),
        const SizedBox(height: 18),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Entrada'), icon: Icon(Icons.add)),
            ButtonSegment(value: false, label: Text('Salida'), icon: Icon(Icons.remove)),
          ],
          selected: {incoming},
          onSelectionChanged: (s) => setState(() => incoming = s.first),
        ),
        const SizedBox(height: 14),
        TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Cantidad')),
        const SizedBox(height: 12),
        TextField(controller: reason, maxLines: 2, decoration: const InputDecoration(labelText: 'Motivo')),
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton.icon(
          onPressed: () async {
            final q = double.tryParse(qty.text.replaceAll(',', '.')) ?? 0;
            if (q <= 0 || reason.text.trim().isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Indica una cantidad válida y el motivo.')));
              return;
            }
            try {
              await widget.store.adjustInventory(widget.item['id'] as int, incoming ? q : -q, reason.text);
              if (context.mounted) Navigator.pop(context, true);
            } catch (e) {
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
            }
          },
          icon: const Icon(Icons.check),
          label: const Text('Aplicar movimiento'),
        ),
      ),
    ),
  );
}

class InventoryPriceHistoryDialog extends StatelessWidget {
  const InventoryPriceHistoryDialog({
    super.key,
    required this.store,
    required this.item,
  });
  final LocalStore store;
  final Map<String, Object?> item;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back)),
      title: const Text('Historial de precios'),
    ),
    body: SafeArea(
      child: FutureBuilder<List<Map<String, Object?>>>(
        future: store.inventoryPriceHistory(item['id'] as int),
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('No se pudo cargar el historial: ${snapshot.error}'));
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data!;
          if (rows.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Este artículo todavía no tiene cambios de precio registrados.'),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: rows.length,
            separatorBuilder: (_, _) => const Divider(height: 20),
            itemBuilder: (context, index) {
              final row = rows[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${_money(row['old_price'])}  →  ${_money(row['new_price'])}',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text('${_str(row['changed_by_name'], 'Usuario')} · ${_date(row['created_at'])}\n${_str(row['reason'])}'),
                ),
              );
            },
          );
        },
      ),
    ),
  );
}

