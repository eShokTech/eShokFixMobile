part of '../app.dart';

class PriceCheckerPage extends StatefulWidget {
  const PriceCheckerPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<PriceCheckerPage> createState() => _PriceCheckerPageState();
}

class _PriceCheckerPageState extends State<PriceCheckerPage> {
  late final MobileScannerController _scannerController;
  final TextEditingController _searchController = TextEditingController();
  Map<String, Object?>? _item;
  List<Map<String, Object?>> _matches = <Map<String, Object?>>[];
  String _lastCode = '';
  String _searchError = '';
  bool _loadingScan = false;
  bool _searching = false;
  int _searchRequest = 0;

  @override
  void initState() {
    super.initState();
    // El checador abre directamente con la cámara activa. No hay pantalla
    // intermedia ni botón adicional para iniciar el escáner.
    _scannerController = MobileScannerController(
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
    );
  }

  @override
  void dispose() {
    _scannerController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_loadingScan) return;
    String? code;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue?.trim();
      if (value != null && value.isNotEmpty) {
        code = value;
        break;
      }
    }
    if (code == null || code == _lastCode) return;

    _lastCode = code;
    _searchController.text = code;
    setState(() {
      _loadingScan = true;
      _searchError = '';
      _item = null;
      _matches = <Map<String, Object?>>[];
    });
    try {
      final item = await widget.store.inventoryItemByCode(code);
      if (!mounted) return;
      setState(() {
        _item = item;
        _loadingScan = false;
      });
      if (item == null) {
        unawaited(AppSoundService.play(AppSound.scanError));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No existe un artículo con el código $code. Puedes buscarlo manualmente.')),
        );
      } else {
        unawaited(AppSoundService.play(AppSound.scanSuccess));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingScan = false;
        _searchError = 'No se pudo consultar el código: $error';
      });
    }
  }

  Future<void> _searchManual(String value) async {
    final query = value.trim();
    final request = ++_searchRequest;
    if (query.isEmpty) {
      setState(() {
        _matches = <Map<String, Object?>>[];
        _searching = false;
        _searchError = '';
      });
      return;
    }
    if (query.length < 2) {
      setState(() {
        _matches = <Map<String, Object?>>[];
        _searching = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searchError = '';
      _item = null;
    });
    try {
      final rows = await widget.store.inventory(query: query);
      if (!mounted || request != _searchRequest) return;
      setState(() {
        _matches = rows.take(8).toList();
        _searching = false;
      });
    } catch (error) {
      if (!mounted || request != _searchRequest) return;
      setState(() {
        _matches = <Map<String, Object?>>[];
        _searching = false;
        _searchError = 'No se pudo buscar el artículo: $error';
      });
    }
  }

  void _selectItem(Map<String, Object?> item) {
    setState(() {
      _item = item;
      _matches = <Map<String, Object?>>[];
      _searchError = '';
    });
    FocusScope.of(context).unfocus();
  }

  void _clearSelection() {
    setState(() {
      _item = null;
      _lastCode = '';
      _searchError = '';
    });
    _searchController.clear();
    _searchManual('');
  }

  Widget _productResult(Map<String, Object?> item) {
    final stock = item['stock'];
    final location = _str(item['location']);
    final sku = _str(item['sku']);
    final barcode = _str(item['barcode']);
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle, color: Color(0xFF258A62)),
              const SizedBox(width: 8),
              const Expanded(child: Text('Artículo encontrado',
                style: TextStyle(fontWeight: FontWeight.w900))),
              IconButton(
                tooltip: 'Limpiar consulta',
                onPressed: _clearSelection,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Text(_str(item['name']),
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface)),
          const SizedBox(height: 12),
          Text(_money(item['price']),
            style: TextStyle(fontSize: 34, color: Theme.of(context).colorScheme.secondary, fontWeight: FontWeight.w900)),
          Text('Precio de venta',
            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const Divider(height: 22),
          if (stock != null)
            _priceInfoRow('Existencias', '$stock unidades'),
          if (sku.isNotEmpty) _priceInfoRow('SKU', sku),
          if (barcode.isNotEmpty) _priceInfoRow('Código de barras', barcode),
          if (location.isNotEmpty) _priceInfoRow('Ubicación', location),
        ],
      ),
    );
  }

  Widget _priceInfoRow(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label, style: TextStyle(
          fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant))),
        const SizedBox(width: 12),
        Flexible(child: Text(value, textAlign: TextAlign.end,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PageFrame(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeading('Checador de precios',
            subtitle: 'Escanea el código del artículo. También puedes buscarlo manualmente.'),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: SizedBox(
              height: 270,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MobileScanner(
                    controller: _scannerController,
                    onDetect: _onDetect,
                  ),
                  IgnorePointer(
                    child: Center(
                      child: Container(
                        width: 278,
                        height: 132,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white, width: 3),
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: const [
                            BoxShadow(color: Colors.black26, blurRadius: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Material(
                      color: Colors.black.withValues(alpha: .55),
                      borderRadius: BorderRadius.circular(30),
                      child: IconButton(
                        tooltip: 'Linterna',
                        color: Colors.white,
                        onPressed: () => _scannerController.toggleTorch(),
                        icon: const Icon(Icons.flashlight_on_outlined),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .62),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _loadingScan ? 'Consultando artículo…' : 'Centra el código de barras en el recuadro',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _searchController,
            onChanged: _searchManual,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Buscar por nombre, modelo, SKU o código',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchController.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Limpiar búsqueda',
                    onPressed: () {
                      _searchController.clear();
                      _searchManual('');
                    },
                    icon: const Icon(Icons.close),
                  ),
              filled: true,
              fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: eShokBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: eShokBorder),
              ),
            ),
          ),
          if (_searching) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(minHeight: 2),
          ],
          if (_matches.isNotEmpty) ...[
            const SizedBox(height: 8),
            GlassCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < _matches.length; i++) ...[
                    ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                        child: Icon(Icons.inventory_2_outlined, color: Theme.of(context).colorScheme.secondary),
                      ),
                      title: Text(_str(_matches[i]['name']),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                      subtitle: Text(
                        'Existencia: ${_matches[i]['stock'] ?? 0}',
                        style: const TextStyle(fontSize: 11)),
                      trailing: Text(_money(_matches[i]['price']),
                        style: TextStyle(fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.secondary)),
                      onTap: () => _selectItem(_matches[i]),
                    ),
                    if (i != _matches.length - 1) const Divider(height: 1),
                  ],
                ],
              ),
            ),
          ],
          if (_searchError.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_searchError, style: const TextStyle(color: Colors.red, fontSize: 12)),
          ],
          if (_item != null) ...[
            const SizedBox(height: 12),
            _productResult(_item!),
          ] else if (_matches.isEmpty && _searchController.text.trim().length >= 2 && !_searching && _searchError.isEmpty) ...[
            const SizedBox(height: 12),
            Text('No se encontraron artículos con esa búsqueda.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
          ],
        ],
      ),
    ),
  );
}

class SalesPage extends StatefulWidget {
  const SalesPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends State<SalesPage> {
  late Future<List<Map<String, Object?>>> _sales;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => _sales = widget.store.sales();

  Future<void> _newSale() async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => SaleCartPage(store: widget.store)),
    );
    // Refresh after every return from the sale flow. A successful checkout
    // can complete its nested receipt route before the cart route returns.
    if (!mounted) return;
    final freshSales = await widget.store.sales();
    if (!mounted) return;
    setState(() => _sales = Future.value(freshSales));
  }


  Future<void> _openSale(Map<String, Object?> sale) async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => SaleDetailDialog(store: widget.store, sale: sale),
    );
    if (updated == true && mounted) {
      final freshSales = await widget.store.sales();
      if (!mounted) return;
      setState(() => _sales = Future.value(freshSales));
    }
  }

  Widget _actionCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
    bool primary = false,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: GlassCard(
          padding: const EdgeInsets.all(15),
          gradient: primary
              ? LinearGradient(
                  colors: [Theme.of(context).colorScheme.surfaceContainerHighest, Theme.of(context).cardColor],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: eShokSelectedPalette.light.withValues(alpha: .30),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: eShokSelectedPalette.primary, size: 25),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
                    const SizedBox(height: 3),
                    Text(subtitle,
                      style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Color(0xFF9B91A5)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    child: ListView(
      children: [
        const SectionHeading(
          'Punto de venta',
          subtitle: 'Ventas rápidas y herramientas de mostrador',
        ),
        const SizedBox(height: 12),
        KeyedSubtree(key: _interfaceTourKey('sales_new'), child: _actionCard(
          title: 'Nueva venta',
          subtitle: 'Buscar productos, escanear y cobrar',
          icon: Icons.point_of_sale_outlined,
          onTap: _newSale,
          primary: true,
        )),
        const SizedBox(height: 17),
        const SectionHeading('Ventas recientes', subtitle: 'Tickets y operaciones registradas'),
        const SizedBox(height: 7),
        KeyedSubtree(key: _interfaceTourKey('sales_history'), child: FutureBuilder<List<Map<String, Object?>>>(
          future: _sales,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return EmptyState(
                title: 'No se pudo cargar el historial',
                message: '${snapshot.error}',
              );
            }
            if (!snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.all(18),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final rows = snapshot.data!;
            if (rows.isEmpty) {
              return const EmptyState(
                title: 'Todavía no hay ventas',
                message: 'Las ventas que registres aparecerán aquí.',
              );
            }
            return Column(
              children: rows.map((sale) => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: GlassCard(
                  child: ListTile(
                    onTap: () => _openSale(sale),
                    leading: Icon(Icons.receipt_long_outlined, color: Theme.of(context).colorScheme.secondary),
                    title: Text(_str(sale['folio']),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Text(
                      '${_date(sale['created_at'])} · ${_str(sale['client_name'], 'Venta general')}',
                      style: const TextStyle(fontSize: 9, color: Color(0xFF8A8095)),
                    ),
                    trailing: Text(
                      _money(sale['total']),
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
              )).toList(),
            );
          },
        )),
      ],
    ),
  );
}

class _SaleCartLine {
  _SaleCartLine({
    required this.description,
    required this.quantity,
    required this.unitPrice,
    this.itemId,
  });

  factory _SaleCartLine.fromDraftMap(Map<String, Object?> map) {
    final line = _SaleCartLine(
      itemId: map['item_id'] is num ? (map['item_id'] as num).toInt() : null,
      description: _str(map['description']),
      quantity: _num(map['quantity']),
      unitPrice: _num(map['unit_price']),
    );
    line.wholesaleName = map['wholesale_name'] as String?;
    line.wholesaleType = map['wholesale_type'] as String?;
    line.wholesaleValue = map['wholesale_value'] is num ? _num(map['wholesale_value']) : null;
    return line;
  }

  final int? itemId;
  final String description;
  double quantity;
  final double unitPrice;
  String? wholesaleName;
  String? wholesaleType;
  double? wholesaleValue;

  bool get hasWholesale => wholesaleType != null && wholesaleValue != null;

  double get effectiveUnitPrice => !hasWholesale
      ? unitPrice
      : PosWholesaleRules.unitPriceAfterDiscount(
          unitPrice: unitPrice,
          type: wholesaleType!,
          value: wholesaleValue!,
        );

  double get discountPerUnit => FinancialRules.money(unitPrice - effectiveUnitPrice);

  double get total => FinancialRules.money(quantity * effectiveUnitPrice);

  void applyWholesaleRule(Map<String, Object?> rule) {
    wholesaleName = _str(rule['name']);
    wholesaleType = _str(rule['type']);
    wholesaleValue = _num(rule['value']);
  }

  Map<String, Object?> toDraftMap() => {
    'item_id': itemId,
    'description': description,
    'quantity': quantity,
    'unit_price': unitPrice,
    'wholesale_name': wholesaleName,
    'wholesale_type': wholesaleType,
    'wholesale_value': wholesaleValue,
  };

  Map<String, Object?> toMap() => {
    'item_id': itemId,
    'description': description,
    'quantity': quantity,
    // Only the sale line receives this price; inventory catalog price remains unchanged.
    'unit_price': effectiveUnitPrice,
  };
}

class _SaleEntryDraft {
  const _SaleEntryDraft({
    required this.description,
    required this.unitPrice,
    this.quantity = 1,
  });

  final String description;
  final double unitPrice;
  final int quantity;
}

class _SaleEntryDialog extends StatefulWidget {
  const _SaleEntryDialog({
    required this.title,
    required this.descriptionLabel,
    required this.priceLabel,
    this.includeQuantity = false,
  });

  final String title;
  final String descriptionLabel;
  final String priceLabel;
  final bool includeQuantity;

  @override
  State<_SaleEntryDialog> createState() => _SaleEntryDialogState();
}

class _SaleEntryDialogState extends State<_SaleEntryDialog> {
  late final TextEditingController _description;
  late final TextEditingController _amount;
  late final TextEditingController _quantity;
  String? _validationMessage;

  @override
  void initState() {
    super.initState();
    _description = TextEditingController();
    _amount = TextEditingController();
    _quantity = TextEditingController(text: '1');
  }

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    _quantity.dispose();
    super.dispose();
  }

  void _submit() {
    final description = _description.text.trim();
    final amount = double.tryParse(_amount.text.trim().replaceAll(',', '.'));
    final quantity = widget.includeQuantity
        ? int.tryParse(_quantity.text.trim())
        : 1;

    if (description.isEmpty ||
        amount == null || !amount.isFinite || amount < 0 ||
        quantity == null || quantity < 1) {
      setState(() {
        _validationMessage = widget.includeQuantity
            ? 'Indica nombre, precio válido y cantidad mayor que cero.'
            : 'Indica una descripción y un precio válido.';
      });
      return;
    }

    Navigator.of(context).pop(
      _SaleEntryDraft(
        description: description,
        unitPrice: amount,
        quantity: quantity,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _description,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: widget.descriptionLabel),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: widget.priceLabel,
              prefixText: r'$ ',
            ),
          ),
          if (widget.includeQuantity) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _quantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Cantidad'),
            ),
          ],
          if (_validationMessage != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _validationMessage!,
                style: const TextStyle(
                  color: Color(0xFFB65E69),
                  fontSize: 11,
                ),
              ),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: _submit,
        child: Text(widget.includeQuantity ? 'Agregar al carrito' : 'Agregar'),
      ),
    ],
  );
}

class SaleCartPage extends StatefulWidget {
  const SaleCartPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<SaleCartPage> createState() => _SaleCartPageState();
}

class _SaleCartPageState extends State<SaleCartPage> with WidgetsBindingObserver {
  final TextEditingController _search = TextEditingController();
  final TextEditingController _discount = TextEditingController(text: '0');
  List<Map<String, Object?>> _products = [];
  List<Map<String, Object?>> _clients = [];
  final List<_SaleCartLine> _cart = [];
  List<Map<String, Object?>> _wholesaleRules = [];
  Map<String, Object?>? _saleWideWholesaleRule;
  _SaleCartLine? _selectedLine;
  int? _clientId;
  bool _loading = true;
  String? _ticketId;
  String _ticketTitle = 'Ticket 1';
  List<Map<String, Object?>> _draftTickets = [];
  Future<void> _draftWriteQueue = Future<void>.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _scheduleDraftSave();
    }
  }

  Map<String, Object?> _draftPayload() => {
    'title': _ticketTitle,
    'client_id': _clientId,
    'discount': _discount.text,
    'sale_wide_rule': _saleWideWholesaleRule,
    'items': _cart.map((line) => line.toDraftMap()).toList(),
    'selected_line_index': _selectedLine == null ? null : _cart.indexOf(_selectedLine!),
  };

  void _scheduleDraftSave() {
    final id = _ticketId;
    if (id == null || _loading) return;
    final payload = jsonEncode(_draftPayload());
    _draftWriteQueue = _draftWriteQueue
        .catchError((_) {})
        .then((_) => widget.store.savePosDraftTicket(id, payload))
        .then((_) {
          final index = _draftTickets.indexWhere((ticket) => _str(ticket['id']) == id);
          if (index >= 0) {
            _draftTickets[index] = {
              'id': id,
              'payload_json': payload,
              'updated_at': DateTime.now().toIso8601String(),
            };
          }
        });
  }

  Future<void> _flushDraftSave() async {
    _scheduleDraftSave();
    await _draftWriteQueue;
  }

  void _restoreDraftRow(Map<String, Object?> row) {
    final id = _str(row['id']);
    Map<String, Object?> payload = {};
    try {
      final decoded = jsonDecode(_str(row['payload_json'], '{}'));
      if (decoded is Map) payload = Map<String, Object?>.from(decoded);
    } catch (_) {}
    final rawItems = payload['items'];
    final restored = <_SaleCartLine>[];
    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is Map) {
          try {
            restored.add(_SaleCartLine.fromDraftMap(Map<String, Object?>.from(item)));
          } catch (_) {}
        }
      }
    }
    final client = payload['client_id'];
    final selectedIndex = payload['selected_line_index'];
    setState(() {
      _ticketId = id;
      _ticketTitle = _str(payload['title'], 'Ticket ${_draftTickets.length + 1}');
      _cart..clear()..addAll(restored);
      _clientId = client is num ? client.toInt() : null;
      _discount.text = _str(payload['discount'], '0');
      final rule = payload['sale_wide_rule'];
      _saleWideWholesaleRule = rule is Map ? Map<String, Object?>.from(rule) : null;
      _selectedLine = selectedIndex is num &&
              selectedIndex.toInt() >= 0 &&
              selectedIndex.toInt() < _cart.length
          ? _cart[selectedIndex.toInt()]
          : null;
      _search.clear();
    });
  }

  Future<void> _createDraftTicket() async {
    try {
    await _flushDraftSave();
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final title = 'Ticket ${_draftTickets.length + 1}';
    final payload = jsonEncode({
      'title': title,
      'client_id': null,
      'discount': '0',
      'sale_wide_rule': null,
      'items': <Object?>[],
      'selected_line_index': null,
    });
    await widget.store.savePosDraftTicket(id, payload);
    final row = {
      'id': id,
      'payload_json': payload,
      'updated_at': DateTime.now().toIso8601String(),
    };
    if (!mounted) return;
    setState(() => _draftTickets = [..._draftTickets, row]);
    _restoreDraftRow(row);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo crear el ticket: $error')),
        );
      }
    }
  }

  Future<void> _closeDraftTicket(String id) async {
    if (_draftTickets.isEmpty || id == _str(_draftTickets.first['id'])) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('El ticket principal no se puede eliminar.')),
        );
      }
      return;
    }
    final row = _draftTickets.firstWhere((ticket) => _str(ticket['id']) == id);
    Map<String, Object?> payload = {};
    try {
      final decoded = jsonDecode(_str(row['payload_json'], '{}'));
      if (decoded is Map) payload = Map<String, Object?>.from(decoded);
    } catch (_) {}
    final items = payload['items'] is List ? (payload['items'] as List) : const [];
    if (items.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Cerrar ticket con artículos?'),
          content: Text('Este ticket tiene ${items.length} partida(s) cargada(s). Si lo cierras, se eliminará el borrador y sus artículos. ¿Deseas continuar?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Seguir usando')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Cerrar y eliminar'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    await _flushDraftSave();
    await widget.store.deletePosDraftTicket(id);
    if (!mounted) return;
    final remaining = _draftTickets.where((ticket) => _str(ticket['id']) != id).toList(growable: true);
    setState(() => _draftTickets = remaining);
    if (_ticketId == id && remaining.isNotEmpty) {
      _restoreDraftRow(remaining.first);
    }
  }

  Future<void> _switchDraftTicket(String id) async {
    if (id == _ticketId) return;
    await _flushDraftSave();
    final row = await widget.store.posDraftTicket(id);
    if (!mounted || row == null) return;
    _restoreDraftRow(row);
  }

  Future<void> _load() async {
    try {
      final values = await Future.wait([
        widget.store.inventory(),
        widget.store.clients(),
      ]);
      final draftRows = await widget.store.posDraftTickets();
      final rawRules = await widget.store.setting('pos.wholesale_rules', fallback: '[]');
      final rules = <Map<String, Object?>>[];
      try {
        final decoded = jsonDecode(rawRules);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is! Map) continue;
            final rule = Map<String, Object?>.from(entry);
            final type = _str(rule['type']);
            final value = _num(rule['value']);
            if (_str(rule['id']).isEmpty ||
                _str(rule['name']).trim().isEmpty ||
                (type != 'fixed' && type != 'percentage') ||
                !value.isFinite || value <= 0 ||
                (type == 'percentage' && value > 100)) {
              continue;
            }
            rules.add(rule);
          }
        }
      } catch (_) {
        // Ignore malformed settings instead of blocking a sale.
      }
      if (!mounted) return;
      setState(() {
        _products = values[0]
            .where((item) => (item['is_demo'] as num?)?.toInt() != 1)
            .toList();
        _clients = values[1]
            .where((client) => (client['is_demo'] as num?)?.toInt() != 1)
            .toList();
        _wholesaleRules = rules;
        _draftTickets = List<Map<String, Object?>>.of(draftRows);
        _loading = false;
      });
      if (draftRows.isEmpty) {
        await _createDraftTicket();
      } else {
        _restoreDraftRow(draftRows.first);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo cargar el catálogo: $error')),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scheduleDraftSave();
    _search.dispose();
    _discount.dispose();
    super.dispose();
  }

  String get _normalizedQuery => _search.text.trim().toLowerCase();

  List<Map<String, Object?>> get _filteredProducts {
    final query = _normalizedQuery;
    if (query.isEmpty) return const [];
    final compactQuery = query
        .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
        .toUpperCase();
    return _products.where((item) {
      final name = _str(item['name']).toLowerCase();
      final sku = _str(item['sku']).toLowerCase();
      final barcode = _str(item['barcode']).toLowerCase();
      final compactSku = sku
          .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
          .toUpperCase();
      final compactBarcode = barcode
          .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
          .toUpperCase();
      return name.contains(query) ||
          sku.contains(query) ||
          barcode.contains(query) ||
          compactSku.contains(compactQuery) ||
          compactBarcode.contains(compactQuery);
    }).take(30).toList();
  }

  double get _subtotal => FinancialRules.money(
    _cart.fold<double>(0, (sum, line) => sum + line.total),
  );

  double get _discountValue =>
      double.tryParse(_discount.text.trim().replaceAll(',', '.')) ?? 0;

  double get _total => PurchaseAccounting.total(_subtotal, _discountValue);

  int _addProduct(Map<String, Object?> product, {bool fromScanner = false}) {
    final id = product['id'] as int;
    final index = _cart.indexWhere((line) => line.itemId == id);
    late int nextQuantity;
    setState(() {
      if (index >= 0) {
        _cart[index].quantity += 1;
        nextQuantity = _cart[index].quantity.round();
      } else {
        final line = _SaleCartLine(
          itemId: id,
          description: _str(product['name']),
          quantity: 1,
          unitPrice: _num(product['price']),
        );
        if (_saleWideWholesaleRule != null) {
          line.applyWholesaleRule(_saleWideWholesaleRule!);
        }
        _cart.add(line);
        nextQuantity = 1;
      }
    });
    _scheduleDraftSave();
    if (!fromScanner) {
      _search.clear();
      FocusScope.of(context).unfocus();
    }
    return nextQuantity;
  }

  Future<ScanItemFeedback> _addScannedProduct(String code) async {
    final product = await widget.store.inventoryItemByCode(code);
    if (product == null) {
      throw StateError('No se encontró un producto real con el código $code.');
    }
    final itemId = product['id'] as int;
    final isNew = !_cart.any((line) => line.itemId == itemId);
    final cartQuantity = _addProduct(product, fromScanner: true);
    return ScanItemFeedback(
      itemId: itemId,
      name: _str(product['name']),
      unitPrice: _num(product['price']),
      cartQuantity: cartQuantity,
      addedNew: isNew,
    );
  }

  Future<void> _scanAndAdd() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => BarcodeScannerPage(onContinuousScan: _addScannedProduct),
      ),
    );
  }

  Future<void> _addQuickItem() async {
    final draft = await showDialog<_SaleEntryDraft>(
      context: context,
      builder: (_) => const _SaleEntryDialog(
        title: 'Venta común',
        descriptionLabel: 'Nombre del artículo',
        priceLabel: 'Precio de venta',
        includeQuantity: true,
      ),
    );
    if (draft == null || !mounted) return;

    setState(() {
      final line = _SaleCartLine(
        description: draft.description,
        quantity: draft.quantity.toDouble(),
        unitPrice: draft.unitPrice,
      );
      if (_saleWideWholesaleRule != null) {
        line.applyWholesaleRule(_saleWideWholesaleRule!);
      }
      _cart.add(line);
    });
    _scheduleDraftSave();
  }

  Future<void> _showWholesaleMenu() async {
    if (_wholesaleRules.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Primero configura tus precios de mayoreo en Configuración.')),
      );
      return;
    }
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Agrega un artículo antes de aplicar mayoreo.')),
      );
      return;
    }
    String selectedId = _str(_wholesaleRules.first['id']);
    bool applyToWholeSale = false;
    final result = await showDialog<Map<String, Object?>?>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Aplicar precio de mayoreo'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Descuento configurado'),
                  items: _wholesaleRules.map((rule) {
                    final fixed = _str(rule['type']) == 'fixed';
                    final value = _num(rule['value']);
                    final label = fixed
                        ? '${_str(rule['name'])} · Restar ${_money(value)} por unidad'
                        : '${_str(rule['name'])} · Restar ${value.toStringAsFixed(2)}%';
                    return DropdownMenuItem<String>(
                      value: _str(rule['id']),
                      child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
                    );
                  }).toList(),
                  onChanged: (value) => setDialogState(() {
                    selectedId = value ?? selectedId;
                  }),
                ),
                const Divider(),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: applyToWholeSale,
                  onChanged: (value) => setDialogState(() {
                    applyToWholeSale = value ?? false;
                  }),
                  title: const Text('Aplicar a toda la venta',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  subtitle: const Text(
                    'Incluye los artículos que agregues después.',
                    style: TextStyle(fontSize: 10, color: Color(0xFF81778D)),
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                final selected = _wholesaleRules.firstWhere(
                  (rule) => _str(rule['id']) == selectedId,
                );
                Navigator.pop(dialogContext, {
                  'rule': selected,
                  'apply_all': applyToWholeSale,
                });
              },
              child: const Text('Aplicar descuento'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    final rule = Map<String, Object?>.from(result['rule'] as Map);
    final applyAll = result['apply_all'] == true;
    if (!applyAll && _selectedLine == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selecciona primero un artículo del carrito o activa “Aplicar a toda la venta”.')),
      );
      return;
    }
    setState(() {
      if (applyAll) {
        _saleWideWholesaleRule = rule;
        for (final line in _cart) {
          line.applyWholesaleRule(rule);
        }
      } else {
        _selectedLine!.applyWholesaleRule(rule);
      }
    });
    _scheduleDraftSave();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(applyAll
            ? 'Mayoreo aplicado a toda la venta y a los artículos nuevos.'
            : 'Mayoreo aplicado a ${_selectedLine!.description}.'),
      ),
    );
  }

  Future<void> _addService() async {
    final draft = await showDialog<_SaleEntryDraft>(
      context: context,
      builder: (_) => const _SaleEntryDialog(
        title: 'Agregar servicio',
        descriptionLabel: 'Descripción del servicio',
        priceLabel: 'Precio',
      ),
    );
    if (draft == null || !mounted) return;

    setState(() {
      final line = _SaleCartLine(
        description: draft.description,
        quantity: 1,
        unitPrice: draft.unitPrice,
      );
      if (_saleWideWholesaleRule != null) {
        line.applyWholesaleRule(_saleWideWholesaleRule!);
      }
      _cart.add(line);
    });
    _scheduleDraftSave();
  }

  Future<void> _continueToPayment() async {
    if (_cart.isEmpty) return;
    if (!_discountValue.isFinite || _discountValue < 0 || _discountValue > _subtotal) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('El descuento no puede ser mayor que el subtotal.')),
      );
      return;
    }
    final receipt = await Navigator.push<_SaleReceipt>(
      context,
      MaterialPageRoute(
        builder: (_) => SaleCheckoutPage(
          store: widget.store,
          items: _cart.map((line) => line.toMap()).toList(),
          clientId: _clientId,
          discount: _discountValue,
          total: _total,
        ),
      ),
    );
    if (receipt == null || !mounted) return;
    await _draftWriteQueue;
    final completedTicketId = _ticketId;
    if (completedTicketId != null) {
      await widget.store.deletePosDraftTicket(completedTicketId);
      if (!mounted) return;
      _draftTickets = _draftTickets.where((ticket) => _str(ticket['id']) != completedTicketId).toList(growable: true);
    }
    if (!mounted) return;
    setState(() {
      _cart.clear();
      _clientId = null;
      _selectedLine = null;
      _saleWideWholesaleRule = null;
      _discount.text = '0';
      _search.clear();
    });
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => _SaleSuccessPage(receipt: receipt)),
    );
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final products = _filteredProducts;
    return Scaffold(
      appBar: AppBar(title: const Text('Nueva venta')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 38,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: _draftTickets.map((ticket) {
                              final id = _str(ticket['id']);
                              String label = 'Ticket';
                              try {
                                final data = jsonDecode(_str(ticket['payload_json'], '{}'));
                                if (data is Map) label = _str(data['title'], label);
                              } catch (_) {}
                              final isPrimary = _draftTickets.isNotEmpty &&
                                  id == _str(_draftTickets.first['id']);
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: InputChip(
                                  label: Text(label, style: const TextStyle(fontSize: 10)),
                                  selected: id == _ticketId,
                                  onPressed: () => _switchDraftTicket(id),
                                  onDeleted: isPrimary ? null : () => _closeDraftTicket(id),
                                  deleteIcon: const Icon(Icons.close, size: 15),
                                  visualDensity: VisualDensity.compact,
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Crear otro ticket',
                        onPressed: _createDraftTicket,
                        icon: Icon(Icons.add_circle, color: Theme.of(context).colorScheme.secondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  DropdownButtonFormField<int?>(
                    initialValue: _clientId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Cliente'),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Venta general / mostrador'),
                      ),
                      ..._clients.map((client) => DropdownMenuItem<int?>(
                        value: client['id'] as int,
                        child: Text(_str(client['name']), overflow: TextOverflow.ellipsis),
                      )),
                    ],
                    onChanged: (value) {
                      setState(() => _clientId = value);
                      _scheduleDraftSave();
                    },
                  ),
                  const SizedBox(height: 9),
                  TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Buscar producto, SKU o código',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Limpiar',
                              onPressed: () {
                                _search.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: FilledButton.tonalIcon(
                            onPressed: _addQuickItem,
                            icon: const Icon(Icons.add_shopping_cart_outlined, size: 17),
                            label: const Text('Venta común', style: TextStyle(fontSize: 10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: FilledButton.tonalIcon(
                            onPressed: _showWholesaleMenu,
                            icon: const Icon(Icons.sell_outlined, size: 17),
                            label: const Text('Mayoreo', style: TextStyle(fontSize: 10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: FilledButton.icon(
                            onPressed: _scanAndAdd,
                            icon: const Icon(Icons.qr_code_scanner, size: 17),
                            label: const Text('Escanear', style: TextStyle(fontSize: 10)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_search.text.trim().isNotEmpty)
              SizedBox(
                height: 190,
                child: products.isEmpty
                    ? const Center(
                        child: Text('No hay productos que coincidan con esa búsqueda.'),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: products.length,
                        separatorBuilder: (_, index) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final product = products[index];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            onTap: () => _addProduct(product),
                            title: Text(_str(product['name']),
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                            subtitle: Text(
                              '${_str(product['sku'], 'Sin SKU')} · ${_num(product['stock']).toStringAsFixed(0)} disponibles',
                              style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_money(product['price']),
                                  style: const TextStyle(fontWeight: FontWeight.w800)),
                                const SizedBox(width: 5),
                                Icon(Icons.add_circle, color: Theme.of(context).colorScheme.secondary),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            const Divider(height: 1),
            Expanded(
              child: _cart.isEmpty
                  ? const EmptyState(
                      title: 'Carrito vacío',
                      message: 'Busca un producto, usa Venta común o escanea varios artículos.',
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text('Productos de la venta',
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                            ),
                            TextButton.icon(
                              onPressed: _addService,
                              icon: const Icon(Icons.add, size: 17),
                              label: const Text('Servicio'),
                            ),
                          ],
                        ),
                        ..._cart.asMap().entries.map((entry) {
                          final index = entry.key;
                          final line = entry.value;
                          final selected = identical(_selectedLine, line);
                          final wholesaleDetail = line.wholesaleType == 'fixed'
                              ? '${line.wholesaleName ?? 'Mayoreo'} (-${_money(line.discountPerUnit)}/unidad)'
                              : '${line.wholesaleName ?? 'Mayoreo'} (-${(line.wholesaleValue ?? 0).toStringAsFixed(2)}%)';
                          final priceSummary = line.hasWholesale
                              ? '${_money(line.unitPrice)} base · $wholesaleDetail · ${_money(line.effectiveUnitPrice)} c/u · ${_money(line.total)}'
                              : '${_money(line.unitPrice)} c/u · ${_money(line.total)}';
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: GlassCard(
                              gradient: selected
                                  ? LinearGradient(
                                      colors: [Theme.of(context).colorScheme.surfaceContainerHighest, Theme.of(context).cardColor],
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                    )
                                  : null,
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () {
                                  setState(() => _selectedLine = line);
                                  _scheduleDraftSave();
                                },
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(line.description,
                                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                          const SizedBox(height: 3),
                                          Text(priceSummary,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: line.hasWholesale ? eShokSelectedPalette.primary : const Color(0xFF81778D),
                                              fontWeight: line.hasWholesale ? FontWeight.w700 : FontWeight.normal,
                                            )),
                                          if (selected)
                                            Text('Seleccionado para aplicar mayoreo',
                                              style: TextStyle(fontSize: 9, color: eShokSelectedPalette.primary, fontWeight: FontWeight.w700)),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Disminuir cantidad',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        setState(() {
                                          if (line.quantity > 1) {
                                            line.quantity -= 1;
                                          } else {
                                            _cart.removeAt(index);
                                            if (identical(_selectedLine, line)) _selectedLine = null;
                                          }
                                        });
                                        _scheduleDraftSave();
                                      },
                                      icon: const Icon(Icons.remove_circle_outline),
                                    ),
                                    Text(line.quantity.toStringAsFixed(0),
                                      style: const TextStyle(fontWeight: FontWeight.w800)),
                                    IconButton(
                                      tooltip: 'Aumentar cantidad',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        setState(() => line.quantity += 1);
                                        _scheduleDraftSave();
                                      },
                                      icon: Icon(Icons.add_circle_outline, color: Theme.of(context).colorScheme.secondary),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _discount,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) {
                            setState(() {});
                            _scheduleDraftSave();
                          },
                          decoration: const InputDecoration(
                            labelText: 'Descuento global',
                            prefixText: r'$ ',
                          ),
                        ),
                      ],
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('Total de la venta',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                      ),
                      Text(_money(_total),
                        style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.secondary)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _cart.isEmpty ? null : _continueToPayment,
                      icon: const Icon(Icons.arrow_forward),
                      label: const Text('Continuar al cobro'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SaleReceipt {
  const _SaleReceipt({
    required this.saleId,
    required this.folio,
    required this.total,
    required this.change,
    required this.paymentSummary,
    required this.cashPayment,
  });

  final int saleId;
  final String folio;
  final double total;
  final double change;
  final String paymentSummary;
  final bool cashPayment;
}

class SaleCheckoutPage extends StatefulWidget {
  const SaleCheckoutPage({
    super.key,
    required this.store,
    required this.items,
    required this.clientId,
    required this.discount,
    required this.total,
  });

  final LocalStore store;
  final List<Map<String, Object?>> items;
  final int? clientId;
  final double discount;
  final double total;

  @override
  State<SaleCheckoutPage> createState() => _SaleCheckoutPageState();
}

class _SaleCheckoutPageState extends State<SaleCheckoutPage> {
  final TextEditingController _received = TextEditingController();
  final TextEditingController _exchangeRate = TextEditingController();
  final TextEditingController _transferReference = TextEditingController();
  final TextEditingController _cardReference = TextEditingController();
  String _method = 'EFECTIVO';
  String _cashCurrency = 'MXN';
  bool _saveRateAsDefault = false;
  bool _acceptUsdCash = false;
  bool _saving = false;
  String _defaultRate = '';

  @override
  void initState() {
    super.initState();
    _loadDefaultRate();
  }

  Future<void> _loadDefaultRate() async {
    try {
      final values = await Future.wait([
        widget.store.setting('pos.usd_exchange_rate'),
        widget.store.setting('pos.accept_usd_cash', fallback: '0'),
      ]);
      if (!mounted) return;
      setState(() {
        _defaultRate = values[0];
        _acceptUsdCash = values[1] == '1';
        if (_defaultRate.isNotEmpty) _exchangeRate.text = _defaultRate;
        if (!_acceptUsdCash) _cashCurrency = 'MXN';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _acceptUsdCash = false;
        _cashCurrency = 'MXN';
      });
    }
  }

  @override
  void dispose() {
    _received.dispose();
    _exchangeRate.dispose();
    _transferReference.dispose();
    _cardReference.dispose();
    super.dispose();
  }

  double _number(String value) =>
      double.tryParse(value.trim().replaceAll(',', '.')) ?? 0;

  double get _rate => _number(_exchangeRate.text);
  double get _receivedAmount => _number(_received.text);
  double get _receivedInPesos {
    if (_isUsdCash && _rate <= 0) return 0;
    return PosCheckoutRules.receivedInMxn(
      amount: _receivedAmount,
      currency: _isCash ? _cashCurrency : 'MXN',
      exchangeRate: _isUsdCash ? _rate : 1,
    );
  }

  double get _change => PosCheckoutRules.changeDue(
    saleTotal: widget.total,
    receivedInMxn: _receivedInPesos,
  );
  bool get _isCash => _method == 'EFECTIVO';
  bool get _isUsdCash => _isCash && _cashCurrency == 'USD';
  bool get _canSaveRate => AuthService.can(
    widget.store.authenticatedUser?.role ?? '',
    'settings.manage',
  );

  String get _paymentSummary {
    if (_isUsdCash) {
      return 'Efectivo USD · TC ${_rate.toStringAsFixed(2)}';
    }
    return switch (_method) {
      'EFECTIVO' => 'Efectivo MXN',
      'TRANSFERENCIA' => 'Transferencia',
      'TARJETA' => 'Tarjeta',
      _ => _method,
    };
  }

  Future<void> _complete({required bool printTicket}) async {
    if (_saving) return;
    if (_isCash) {
      if (_isUsdCash && (!_rate.isFinite || _rate <= 0)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Indica un tipo de cambio válido para recibir dólares.')),
        );
        return;
      }
      if (_receivedAmount <= 0 || !PosCheckoutRules.isSufficient(saleTotal: widget.total, receivedInMxn: _receivedInPesos)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('El efectivo recibido no cubre el total de la venta.')),
        );
        return;
      }
    }
    if (_method == 'TRANSFERENCIA' && _transferReference.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Indica la referencia de la transferencia.')),
      );
      return;
    }

    setState(() => _saving = true);
    final dbMethod = _method;
    String reference = '';
    String note = '';
    if (_isUsdCash) {
      reference = 'USD ${_receivedAmount.toStringAsFixed(2)} · TC ${_rate.toStringAsFixed(2)}';
      note = 'Recibido USD ${_receivedAmount.toStringAsFixed(2)} · Tipo de cambio ${_rate.toStringAsFixed(2)} · Recibido equivalente ${_money(_receivedInPesos)} · Cambio ${_money(_change)}';
    } else if (_isCash) {
      reference = 'Efectivo recibido ${_money(_receivedAmount)} · Cambio ${_money(_change)}';
      note = reference;
    } else if (_method == 'TRANSFERENCIA') {
      reference = _transferReference.text.trim();
      note = 'Referencia de transferencia: ${_transferReference.text.trim()}';
    } else if (_method == 'TARJETA' && _cardReference.text.trim().isNotEmpty) {
      reference = _cardReference.text.trim();
      note = 'Referencia de tarjeta: ${_cardReference.text.trim()}';
    }

    try {
      if (_isUsdCash && _saveRateAsDefault && _canSaveRate) {
        await widget.store.saveSetting(
          'pos.usd_exchange_rate',
          _rate.toStringAsFixed(4),
        );
      }
      final saleId = await widget.store.createSaleCart(
        clientId: widget.clientId,
        items: widget.items,
        paymentMethod: dbMethod,
        paymentBreakdown: [
          {'method': dbMethod, 'amount': widget.total},
        ],
        discount: widget.discount,
        notes: note,
        paymentReference: reference,
      );

      final sales = await widget.store.sales();
      final sale = sales.firstWhere((row) => row['id'] == saleId);
      if (printTicket) {
        final saleItems = await widget.store.saleItems(saleId);
        try {
          await _printPosTicket(widget.store, sale, saleItems);
        } catch (printError) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('La venta quedó cobrada, pero no se pudo imprimir: $printError')),
            );
          }
        }
      }
      if (!mounted) return;
      unawaited(AppSoundService.play(AppSound.saleComplete));
      Navigator.pop(
        context,
        _SaleReceipt(
          saleId: saleId,
          folio: _str(sale['folio']),
          total: widget.total,
          change: _isCash ? _change : 0,
          paymentSummary: _paymentSummary,
          cashPayment: _isCash,
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo completar el cobro: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final shortfall = _isCash
        ? FinancialRules.money((widget.total - _receivedInPesos).clamp(0.0, double.infinity).toDouble())
        : 0.0;

    return Scaffold(
      appBar: AppBar(title: const Text('Cobrar venta')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            const SectionHeading('Forma de pago'),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'EFECTIVO', label: Text('Efectivo'), icon: Icon(Icons.payments_outlined)),
                ButtonSegment(value: 'TRANSFERENCIA', label: Text('Transferencia'), icon: Icon(Icons.account_balance_outlined)),
                ButtonSegment(value: 'TARJETA', label: Text('Tarjeta'), icon: Icon(Icons.credit_card_outlined)),
              ],
              selected: {_method},
              onSelectionChanged: (value) => setState(() {
                _method = value.first;
                _received.clear();
                _transferReference.clear();
                _cardReference.clear();
              }),
            ),
            const SizedBox(height: 14),
            if (_isCash) ...[
              const SizedBox(height: 14),
              const Text('Moneda recibida',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              const SizedBox(height: 7),
              SegmentedButton<String>(
                segments: [
                  const ButtonSegment(value: 'MXN', label: Text('Pesos MXN')),
                  if (_acceptUsdCash)
                    const ButtonSegment(value: 'USD', label: Text('Dólares USD')),
                ],
                selected: {_acceptUsdCash ? _cashCurrency : 'MXN'},
                onSelectionChanged: (value) => setState(() {
                  _cashCurrency = value.first;
                  _received.clear();
                }),
              ),
              const SizedBox(height: 10),
              if (_isUsdCash) ...[
                TextField(
                  controller: _exchangeRate,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Tipo de cambio predeterminado (MXN por USD)',
                    prefixText: r'$ ',
                  ),
                ),
                if (_defaultRate.isEmpty && _canSaveRate)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _saveRateAsDefault,
                    onChanged: (value) => setState(() => _saveRateAsDefault = value ?? false),
                    title: const Text('Guardar como tipo de cambio predeterminado',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                if (_defaultRate.isNotEmpty && _canSaveRate && _rate.toStringAsFixed(4) != _defaultRate)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _saveRateAsDefault,
                    onChanged: (value) => setState(() => _saveRateAsDefault = value ?? false),
                    title: const Text('Actualizar tipo de cambio predeterminado',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
              ],
              GlassCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_isUsdCash ? 'Dólares recibidos' : 'Efectivo recibido',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _received,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
                      decoration: InputDecoration(
                        prefixText: _isUsdCash ? r'US$ ' : r'$ ',
                        hintText: '0.00',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: GlassCard(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text('Total a cobrar', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                          const SizedBox(height: 5),
                          Text(_money(widget.total), style: TextStyle(fontSize: 29, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.secondary)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GlassCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(_isUsdCash ? 'Cambio en MXN' : 'Cambio a entregar',
                            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                          const SizedBox(height: 5),
                          Text(_money(_change), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFF279B70))),
                          if (shortfall > 0)
                            Text('Faltan ${_money(shortfall)}',
                              style: const TextStyle(fontSize: 10, color: Color(0xFFB65E69), fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_method == 'TRANSFERENCIA') ...[
              const SizedBox(height: 14),
              TextField(
                controller: _transferReference,
                decoration: const InputDecoration(
                  labelText: 'Referencia de transferencia',
                  prefixIcon: Icon(Icons.receipt_long_outlined),
                ),
              ),
            ],
            if (_method == 'TARJETA') ...[
              const SizedBox(height: 14),
              TextField(
                controller: _cardReference,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Referencia de tarjeta (opcional)',
                  hintText: 'Autorización / últimos dígitos / folio',
                  prefixIcon: Icon(Icons.credit_card_outlined),
                ),
              ),
            ],
            const SizedBox(height: 16),
            _reportLine(context, 'Artículos', widget.items.length.toString()),
            _reportLine(context, 'Total', _money(widget.total)),
            _reportLine(context, 'Medio de pago', _paymentSummary),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _saving ? null : () => _complete(printTicket: false),
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Cobrar sin imprimir ticket'),
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _saving ? null : () => _complete(printTicket: true),
                icon: const Icon(Icons.print_outlined),
                label: const Text('Cobrar e imprimir ticket'),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
              ),
            ),
            if (_saving)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}

class _SaleSuccessPage extends StatelessWidget {
  const _SaleSuccessPage({required this.receipt});
  final _SaleReceipt receipt;

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(automaticallyImplyLeading: false, title: const Text('Venta completada')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const Spacer(),
              Container(
                width: 78,
                height: 78,
                decoration: BoxDecoration(
                  color: const Color(0xFFE6F5EE),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 900),
                  builder: (context, progress, child) {
                    final scale = TweenSequence<double>([
                      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.28).chain(CurveTween(curve: Curves.easeOutBack)), weight: 55),
                      TweenSequenceItem(tween: Tween(begin: 1.28, end: 0.90).chain(CurveTween(curve: Curves.easeInOut)), weight: 20),
                      TweenSequenceItem(tween: Tween(begin: 0.90, end: 1.0).chain(CurveTween(curve: Curves.elasticOut)), weight: 25),
                    ]).transform(progress);
                    final opacity = Curves.easeOut.transform(progress.clamp(0.0, 1.0));
                    return Opacity(
                      opacity: opacity,
                      child: Transform.scale(
                        scale: scale,
                        child: Transform.rotate(
                          angle: (1 - progress) * -0.12,
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: const Icon(Icons.check_circle, color: Color(0xFF279B70), size: 48),
                ),
              ),
              const SizedBox(height: 16),
              Text('¡Cobro registrado!',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface)),
              const SizedBox(height: 5),
              Text('Folio ${receipt.folio}',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 26),
              GlassCard(
                padding: const EdgeInsets.all(19),
                gradient: LinearGradient(
                  colors: [Theme.of(context).colorScheme.surfaceContainerHighest, Theme.of(context).cardColor],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                child: Column(
                  children: [
                    const Text('TOTAL COBRADO',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF81778D))),
                    const SizedBox(height: 4),
                    Text(_money(receipt.total),
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.secondary)),
                    const Divider(height: 24),
                    if (receipt.cashPayment) ...[
                      const Text('CAMBIO A ENTREGAR',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF81778D))),
                      const SizedBox(height: 4),
                      Text(_money(receipt.change),
                        style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w900, color: Color(0xFF279B70))),
                    ] else
                      Text(receipt.paymentSummary,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
                  ],
                ),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.check),
                  label: const Text('Terminar'),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
}

class ScanItemFeedback {
  const ScanItemFeedback({
    required this.itemId,
    required this.name,
    required this.unitPrice,
    required this.cartQuantity,
    required this.addedNew,
  });

  final int itemId;
  final String name;
  final double unitPrice;
  final int cartQuantity;
  final bool addedNew;
}

class _ScannedProductCounter {
  const _ScannedProductCounter({
    required this.name,
    required this.quantity,
    required this.code,
  });

  final String name;
  final int quantity;
  final String code;
}

class BarcodeScannerPage extends StatefulWidget {
  const BarcodeScannerPage({
    super.key,
    this.onContinuousScan,
    this.qrOnly = false,
  });

  final Future<ScanItemFeedback> Function(String code)? onContinuousScan;
  final bool qrOnly;

  @override
  State<BarcodeScannerPage> createState() => _BarcodeScannerPageState();
}

class _BarcodeScannerPageState extends State<BarcodeScannerPage> {
  late final MobileScannerController _controller;
  bool _finished = false;
  bool _processing = false;
  String? _lastAcceptedCode;
  String? _activeCode;
  String? _pendingCode;
  final Map<int, _ScannedProductCounter> _scannedProducts = {};
  String? _feedbackTitle;
  String? _feedbackDetail;
  bool _feedbackIsError = false;

  bool get _continuous => widget.onContinuousScan != null;
  int get _totalUnits =>
      _scannedProducts.values.fold<int>(0, (sum, item) => sum + item.quantity);

  @override
  void initState() {
    super.initState();
    // This scanner is embedded in eShokFix, not an external Android activity.
    // Normal app backgrounding from this route must therefore expire the session.
    _controller = MobileScannerController(
      detectionSpeed: DetectionSpeed.normal,
      formats: widget.qrOnly ? const [BarcodeFormat.qrCode] : const [],
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    String? value;
    for (final barcode in capture.barcodes) {
      final candidate = barcode.rawValue?.trim();
      if (candidate != null && candidate.isNotEmpty) {
        value = candidate;
        break;
      }
    }

    if (value == null) {
      _lastAcceptedCode = null;
      return;
    }
    if (_finished) return;

    if (!_continuous) {
      _finished = true;
      unawaited(AppSoundService.play(AppSound.scanSuccess));
      Navigator.pop(context, value);
      return;
    }

    // Ignora los frames repetidos del mismo código, pero acepta otro distinto.
    if (value == _lastAcceptedCode || value == _activeCode || value == _pendingCode) return;
    _lastAcceptedCode = value;

    if (_processing) {
      // Conserva el siguiente código distinto mientras termina la operación actual.
      _pendingCode = value;
      return;
    }

    _startContinuousCode(value);
  }

  void _startContinuousCode(String code) {
    if (_finished || _processing) return;
    _processing = true;
    _activeCode = code;
    unawaited(_processContinuousCode(code));
  }

  Future<void> _addOneMore(String code) async {
    if (_processing || _finished) return;
    _lastAcceptedCode = code;
    _startContinuousCode(code);
  }

  Future<void> _processContinuousCode(String code) async {
    try {
      final result = await widget.onContinuousScan!(code);
      if (!mounted) return;
      unawaited(AppSoundService.play(AppSound.scanSuccess));
      setState(() {
        final previous = _scannedProducts[result.itemId]?.quantity ?? 0;
        _scannedProducts[result.itemId] = _ScannedProductCounter(
          name: result.name,
          quantity: previous + 1,
          code: code,
        );
        _feedbackTitle = result.addedNew
            ? 'Producto agregado correctamente'
            : 'Cantidad actualizada';
        _feedbackDetail = result.addedNew
            ? '${result.name} · ${_money(result.unitPrice)}. Se agregó al carrito.'
            : 'Se sumó otra unidad de ${result.name} · ${_money(result.unitPrice)} c/u. Cantidad en el carrito: ${result.cartQuantity}.';
        _feedbackIsError = false;
      });
    } catch (error) {
      unawaited(AppSoundService.play(AppSound.scanError));
      if (!mounted) return;
      setState(() {
        _feedbackTitle = 'No se pudo agregar el código';
        _feedbackDetail = '$error';
        _feedbackIsError = true;
      });
    } finally {
      if (mounted) {
        final nextCode = _pendingCode;
        _pendingCode = null;
        _activeCode = null;
        _processing = false;
        if (nextCode != null && !_finished) _startContinuousCode(nextCode);
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_continuous
          ? 'Escaneo de venta'
          : widget.qrOnly ? 'Escanear código QR' : 'Escanear código de barras'),
      actions: [
        IconButton(
          tooltip: 'Encender o apagar linterna',
          onPressed: () => _controller.toggleTorch(),
          icon: const Icon(Icons.flashlight_on_outlined),
        ),
        IconButton(
          tooltip: 'Cambiar cámara',
          onPressed: () => _controller.switchCamera(),
          icon: const Icon(Icons.cameraswitch_outlined),
        ),
      ],
    ),
    body: LayoutBuilder(
      builder: (context, constraints) {
        final qrSide = math.min(constraints.maxWidth * .76, 300.0);
        final scanSide = widget.qrOnly ? qrSide : 290.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              controller: _controller,
              scanWindow: widget.qrOnly
                  ? Rect.fromCenter(
                      center: Offset(constraints.maxWidth / 2, constraints.maxHeight / 2),
                      width: scanSide,
                      height: scanSide,
                    )
                  : null,
              onDetect: _onDetect,
            ),
            IgnorePointer(
              child: Center(
                child: Container(
                  width: scanSide,
                  height: widget.qrOnly ? scanSide : 160,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white, width: 3),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
                  ),
                ),
              ),
            ),
            if (_continuous)
              Positioned(
                top: 8,
                left: 10,
                right: 10,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .68),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(children: [
                        const Expanded(child: Text('Productos escaneados',
                          style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800))),
                        Text('${_scannedProducts.length} diferentes · $_totalUnits unidades',
                          style: const TextStyle(color: Colors.white70, fontSize: 9)),
                      ]),
                      const SizedBox(height: 5),
                      SizedBox(
                        height: 90,
                        child: _scannedProducts.isEmpty
                            ? const Center(child: Text('Los contadores aparecerán aquí al leer productos.',
                                style: TextStyle(color: Colors.white70, fontSize: 10)))
                            : ListView(
                                scrollDirection: Axis.horizontal,
                                children: _scannedProducts.entries.map((entry) {
                                  final item = entry.value;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: _ScanProductBubble(
                                      name: item.name,
                                      quantity: item.quantity,
                                      onTap: _processing ? null : () => _addOneMore(item.code),
                                    ),
                                  );
                                }).toList(),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_continuous && _feedbackTitle != null)
              Positioned(
                left: 14,
                right: 14,
                bottom: 88,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _feedbackIsError
                        ? const Color(0xFF9E3F4C).withValues(alpha: .96)
                        : const Color(0xFF4E347D).withValues(alpha: .96),
                    borderRadius: BorderRadius.circular(15),
                    boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 14, offset: Offset(0, 5))],
                  ),
                  child: Row(children: [
                    Icon(_feedbackIsError ? Icons.error_outline : Icons.check_circle, color: Colors.white),
                    const SizedBox(width: 9),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_feedbackTitle!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
                        const SizedBox(height: 2),
                        Text(_feedbackDetail ?? '', style: const TextStyle(color: Colors.white, fontSize: 10)),
                      ],
                    )),
                  ]),
                ),
              ),
            if (_continuous)
              Positioned(
                left: 14,
                right: 14,
                bottom: 10,
                child: SafeArea(
                  top: false,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.check),
                    label: Text(_totalUnits == 0 ? 'Terminar escaneo' : 'Terminar escaneo · $_totalUnits unidades'),
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                  ),
                ),
              )
            else
              Positioned(
                left: 24,
                right: 24,
                bottom: 34,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .65),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    widget.qrOnly
                        ? 'Centra el código QR dentro del recuadro. La lectura se realiza automáticamente.'
                        : 'Coloca el código dentro del recuadro. La lectura se realiza automáticamente.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _ScanProductBubble extends StatelessWidget {
  const _ScanProductBubble({
    required this.name,
    required this.quantity,
    required this.onTap,
  });

  final String name;
  final int quantity;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 92,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: Ink(
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                color: eShokSelectedPalette.primary,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [
                  BoxShadow(color: Colors.black26, blurRadius: 7, offset: Offset(0, 3)),
                ],
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Text(
                    quantity.toString(),
                    style: const TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w900),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 10, height: 1.1, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

Future<void> _printPosTicket(
  LocalStore store,
  Map<String, Object?> sale,
  List<Map<String, Object?>> items,
) async {
  final business = await _ticketBusinessInfo(store);
  final ticketHeading = await store.setting('print.pos_heading', fallback: 'Ticket de venta');
  final ticketFooter = await store.setting('print.footer', fallback: 'Gracias por tu compra');
  final extraLinesRaw = await store.setting('print.pos_extra_lines', fallback: '[]');
  final List<String> extraLines = (jsonDecode(extraLinesRaw) as List).whereType<String>().map((line) => line.trim()).where((line) => line.isNotEmpty).toList();
  final doc = pw.Document();
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.roll80,
    margin: const pw.EdgeInsets.all(12),
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        ..._ticketBusinessHeader(business),
        pw.Center(child: pw.Text(ticketHeading, style: const pw.TextStyle(fontSize: 9))),
        pw.SizedBox(height: 8),
        pw.Divider(),
        pw.Text('Folio: ${sale['folio']}'),
        pw.Text('Fecha: ${_date(sale['created_at'])}'),
        pw.Text('Cliente: ${_str(sale['client_name'], 'Venta general')}'),
        pw.Divider(),
        ...items.map((item) => pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 5),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('${item['description']}'),
              pw.Text(
                '${_num(item['quantity'])} × ${_money(item['unit_price'])} = ${_money(item['line_total'])}',
                style: const pw.TextStyle(fontSize: 9),
              ),
            ],
          ),
        )),
        pw.Divider(),
        pw.Text('Subtotal: ${_money(sale['subtotal'])}'),
        pw.Text('Descuento: ${_money(sale['discount'])}'),
        pw.Text('TOTAL: ${_money(sale['total'])}',
          style: const pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13)),
        pw.Text('Pago: ${_str(sale['payment_method'])}'),
        if (_str(sale['notes']).isNotEmpty)
          pw.Text('Detalle: ${_str(sale['notes'])}',
            style: const pw.TextStyle(fontSize: 8)),
        ...extraLines.map((line) => pw.Text(line, style: const pw.TextStyle(fontSize: 8))),
        pw.SizedBox(height: 10),
        pw.Center(child: pw.Text(ticketFooter, style: const pw.TextStyle(fontSize: 8))),
      ],
    ),
  ));
  await ExternalActivitySessionGuard.run(
    () => _printForDestination(store, destination: 'pos',
      onLayout: (_) async => doc.save(),
      name: 'eShokFix-${sale['folio']}.pdf',
    ),
  );
}

class SaleDetailDialog extends StatefulWidget {
  const SaleDetailDialog({super.key, required this.store, required this.sale});
  final LocalStore store;
  final Map<String, Object?> sale;
  @override
  State<SaleDetailDialog> createState() => _SaleDetailDialogState();
}

class _SaleDetailDialogState extends State<SaleDetailDialog> {
  late Future<List<Map<String, Object?>>> _items;
  late Future<List<Map<String, Object?>>> _payments;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _items = widget.store.saleItems(widget.sale['id'] as int);
    _payments = widget.store.salePayments(widget.sale['id'] as int);
  }

  Future<void> _returnLine(Map<String, Object?> line) async {
    final remaining = FinancialRules.remainingQuantity(
      _num(line['quantity']), _num(line['returned_quantity']),
    );
    if (remaining <= 0) return;
    final qty = TextEditingController(text: remaining.toStringAsFixed(2));
    final reason = TextEditingController();
    String method = 'EFECTIVO';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Devolver partida'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_str(line['description'])),
          const SizedBox(height: 8),
          TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: 'Cantidad por devolver (máximo ${remaining.toStringAsFixed(2)})')),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: method,
            decoration: const InputDecoration(labelText: 'Medio de reembolso'),
            items: const ['EFECTIVO', 'TRANSFERENCIA', 'TARJETA', 'OTRO']
              .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) => setDialog(() => method = v ?? method),
          ),
          const SizedBox(height: 8),
          TextField(controller: reason, decoration: const InputDecoration(labelText: 'Motivo')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Registrar devolución')),
        ],
      )),
    );
    if (confirmed != true) return;
    try {
      await widget.store.returnSaleItem(
        saleId: widget.sale['id'] as int,
        saleItemId: line['id'] as int,
        quantity: double.parse(qty.text.trim().replaceAll(',', '.')),
        refundMethod: method,
        reason: reason.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      qty.dispose();
      reason.dispose();
    }
  }

  Future<void> _cancelSale() async {
    final reason = TextEditingController();
    String method = 'EFECTIVO';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Cancelar y reembolsar venta'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Se devolverán las existencias pendientes y se registrará la salida del reembolso en caja. Esta operación no se puede deshacer.'),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: method,
            decoration: const InputDecoration(labelText: 'Medio de reembolso'),
            items: const ['EFECTIVO', 'TRANSFERENCIA', 'TARJETA', 'OTRO']
              .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) => setDialog(() => method = v ?? method),
          ),
          const SizedBox(height: 8),
          TextField(controller: reason, maxLines: 2, decoration: const InputDecoration(labelText: 'Motivo obligatorio')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Conservar venta')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancelar venta'),
          ),
        ],
      )),
    );
    if (confirmed != true) { reason.dispose(); return; }
    try {
      await widget.store.cancelSale(
        widget.sale['id'] as int, refundMethod: method, reason: reason.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      reason.dispose();
    }
  }

  Future<void> _printTicket(List<Map<String, Object?>> items) async {
    final sale = widget.sale;
    final business = await _ticketBusinessInfo(widget.store);
    final ticketHeading = await widget.store.setting('print.pos_heading', fallback: 'Ticket de venta');
    final ticketFooter = await widget.store.setting('print.footer', fallback: 'Gracias por tu compra');
    final extraLinesRaw = await widget.store.setting('print.pos_extra_lines', fallback: '[]');
    final List<String> extraLines = (jsonDecode(extraLinesRaw) as List).whereType<String>().map((line) => line.trim()).where((line) => line.isNotEmpty).toList();
    final doc = pw.Document();
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.roll80,
      margin: const pw.EdgeInsets.all(12),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          ..._ticketBusinessHeader(business),
          pw.Center(child: pw.Text(ticketHeading, style: const pw.TextStyle(fontSize: 9))),
          pw.SizedBox(height: 8),
          pw.Divider(),
          pw.Text('Folio: ${sale['folio']}'),
          pw.Text('Fecha: ${_date(sale['created_at'])}'),
          pw.Text('Cliente: ${_str(sale['client_name'], 'Venta de mostrador')}'),
          pw.Divider(),
          ...items.map((item) => pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 5),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('${item['description']}'),
              pw.Text('${_num(item['quantity'])} × ${_money(item['unit_price'])} = ${_money(item['line_total'])}',
                style: const pw.TextStyle(fontSize: 9)),
            ]),
          )),
          pw.Divider(),
          pw.Text('Subtotal: ${_money(sale['subtotal'])}'),
          pw.Text('Descuento: ${_money(sale['discount'])}'),
          pw.Text('TOTAL: ${_money(sale['total'])}', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13)),
          pw.Text('Pago: ${_str(sale['payment_method'])}'),
          ...extraLines.map((line) => pw.Text(line, style: const pw.TextStyle(fontSize: 8))),
          pw.SizedBox(height: 10),
          pw.Center(child: pw.Text(ticketFooter, style: const pw.TextStyle(fontSize: 8))),
        ],
      ),
    ));
    await ExternalActivitySessionGuard.run(
      () => _printForDestination(widget.store, destination: 'pos',
        onLayout: (_) async => doc.save(),
        name: 'eShokFix-${sale['folio']}.pdf',
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('Ticket ${_str(widget.sale['folio'])}'),
    content: SizedBox(width: 440, child: FutureBuilder<List<Map<String, Object?>>>(
      future: _items,
      builder: (context, snap) {
        if (snap.hasError) return Text('No se pudieron cargar las partidas: ${snap.error}');
        if (!snap.hasData) return const LinearProgressIndicator();
        final rows = snap.data!;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${_str(widget.sale['client_name'], 'Venta de mostrador')} · ${_date(widget.sale['created_at'])}',
            style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          ...rows.map((item) => ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(_str(item['description'])),
            subtitle: Text('${_num(item['quantity'])} × ${_money(item['unit_price'])} · Devuelto ${_num(item['returned_quantity'])}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(_money(item['line_total']), style: const TextStyle(fontWeight: FontWeight.w800)),
              IconButton(
                tooltip: 'Devolver partida',
                onPressed: widget.sale['status'] == 'VOID' || _num(item['returned_quantity']) >= _num(item['quantity'])
                  ? null : () => _returnLine(item),
                icon: Icon(Icons.assignment_return_outlined, color: Theme.of(context).colorScheme.secondary),
              ),
            ]),
          )),
          const Divider(),
          _reportLine(context, 'Subtotal', _money(widget.sale['subtotal'])),
          _reportLine(context, 'Descuento', _money(widget.sale['discount'])),
          _reportLine(context, 'Total', _money(widget.sale['total'])),
          _reportLine(context, 'Método de pago', _str(widget.sale['payment_method'])),
          FutureBuilder<List<Map<String, Object?>>>(
            future: _payments,
            builder: (context, paymentSnap) {
              if (!paymentSnap.hasData || paymentSnap.data!.isEmpty) return const SizedBox.shrink();
              return Column(children: [
                const SizedBox(height: 6),
                const Align(alignment: Alignment.centerLeft, child: Text('Desglose del cobro', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800))),
                ...paymentSnap.data!.map((payment) => _reportLine(
                  context, _str(payment['method']), _money(payment['amount']),
                )),
              ]);
            },
          ),
          _reportLine(context, 'Estado', _str(widget.sale['status'], 'COMPLETED')),
          _reportLine(context, 'Reembolsado', _money(widget.sale['refunded_total'])),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: () => _printTicket(rows),
              icon: const Icon(Icons.print_outlined),
              label: const Text('Imprimir / PDF'),
            ),
          ),
        ]);
      },
    )),
    actions: [
      if (widget.sale['status'] != 'VOID')
        TextButton(
          onPressed: saving ? null : _cancelSale,
          child: const Text('Cancelar y reembolsar'),
        ),
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cerrar')),
    ],
  );
}
