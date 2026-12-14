part of '../app.dart';

class OrderPartDialog extends StatefulWidget {
  const OrderPartDialog({super.key, required this.store, required this.orderId});
  final LocalStore store;
  final int orderId;
  @override
  State<OrderPartDialog> createState() => _OrderPartDialogState();
}

class _OrderPartDialogState extends State<OrderPartDialog> {
  List<Map<String, Object?>> _items = [];
  int? _itemId;
  final quantity = TextEditingController(text: '1');
  final search = TextEditingController();
  bool loading = true;
  bool saving = false;

  List<Map<String, Object?>> get _filteredItems {
    final query = search.text.trim().toLowerCase();
    if (query.isEmpty) return _items;
    final compact = query.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
    return _items.where((item) {
      final name = _str(item['name']).toLowerCase();
      final sku = _str(item['sku']).toLowerCase();
      final barcode = _str(item['barcode']).toLowerCase();
      final compactSku = sku.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
      final compactBarcode = barcode.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
      return name.contains(query) || sku.contains(query) || barcode.contains(query) ||
          compactSku.contains(compact) || compactBarcode.contains(compact);
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await widget.store.inventory();
    if (!mounted) return;
    setState(() {
      _items = items.where((item) => _num(item['stock']) > 0).toList();
      if (_items.isNotEmpty) {
        _itemId = _items.first['id'] as int;
      }
      loading = false;
    });
  }

  @override
  void dispose() {
    quantity.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> _scanBarcode() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    final normalized = code.trim();
    final item = await widget.store.inventoryItemByCode(normalized);
    if (!mounted) return;
    if (item == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se encontró una pieza con el código $normalized.')),
      );
      return;
    }
    final id = item['id'] as int;
    final available = _items.any((entry) => entry['id'] == id);
    if (!available) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${_str(item['name'])} no tiene existencias disponibles.')),
      );
      return;
    }
    setState(() {
      _itemId = id;
      search.text = normalized;
    });
  }

  Future<void> _save() async {
    final qty = double.tryParse(quantity.text.trim());
    if (_itemId == null || qty == null || !qty.isFinite || qty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Selecciona una refacción e indica una cantidad válida.'),
      ));
      return;
    }
    setState(() => saving = true);
    try {
      await widget.store.addOrderPart(widget.orderId, _itemId!, qty);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const AlertDialog(
      content: SizedBox(height: 80, child: Center(child: CircularProgressIndicator())),
    );
    }
    return AlertDialog(
      title: const Text('Agregar refacción a la orden'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: TextField(
                controller: search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Buscar pieza',
                  hintText: 'Nombre, SKU o código de barras',
                  prefixIcon: Icon(Icons.search),
                  isDense: true,
                ),
              )),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Escanear código de barras',
                onPressed: saving ? null : _scanBarcode,
                icon: const Icon(Icons.qr_code_scanner),
              ),
            ]),
            const SizedBox(height: 10),
            if (_items.isEmpty) const EmptyState(
              title: 'No hay existencias disponibles',
              message: 'Registra artículos y existencias antes de asignar refacciones a una orden.',
            ) else if (_filteredItems.isEmpty) const EmptyState(
              title: 'No se encontraron piezas',
              message: 'Prueba con otro nombre, SKU o código de barras.',
            ) else DropdownButtonFormField<int>(
              initialValue: _filteredItems.any((item) => item['id'] == _itemId)
                  ? _itemId
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Artículo de inventario'),
              items: _filteredItems.map((item) => DropdownMenuItem(
                value: item['id'] as int,
                child: Text('${_str(item['name'])} · stock ${_num(item['stock']).toStringAsFixed(2)}',
                  overflow: TextOverflow.ellipsis),
              )).toList(),
              onChanged: (value) => setState(() => _itemId = value),
            ),
            const SizedBox(height: 9),
            _field(quantity, 'Cantidad', required: true, number: true),
            const SizedBox(height: 10),
            const Text('La refacción solo descuenta existencias. Su importe ya está incluido en la cotización del técnico y no genera otro cargo.', style: TextStyle(fontSize: 12, color: Color(0xFF746A80))),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: saving ? null : () => Navigator.pop(context, false), child: const Text('Cancelar')),
        FilledButton(onPressed: saving || _items.isEmpty || _itemId == null ? null : _save,
          child: Text(saving ? 'Guardando…' : 'Agregar refacción')),
      ],
    );
  }
}
