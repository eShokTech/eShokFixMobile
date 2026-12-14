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
  bool loading = true;
  bool saving = false;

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
    super.dispose();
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
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_items.isEmpty) const EmptyState(
          title: 'No hay existencias disponibles',
          message: 'Registra artículos y existencias antes de asignar refacciones a una orden.',
        ) else DropdownButtonFormField<int>(
          initialValue: _itemId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Artículo de inventario'),
          items: _items.map((item) => DropdownMenuItem(
            value: item['id'] as int,
            child: Text('${_str(item['name'])} · stock ${_num(item['stock']).toStringAsFixed(2)}',
              overflow: TextOverflow.ellipsis),
          )).toList(),
          onChanged: (value) {
            Map<String, Object?>? selected;
            for (final item in _items) {
              if (item['id'] == value) { selected = item; break; }
            }
            if (selected != null) {
              setState(() {
              _itemId = value;
            });
            }
          },
        ),
        const SizedBox(height: 9),
        _field(quantity, 'Cantidad', required: true, number: true),
        const SizedBox(height: 10),
        const Text('La refacción solo descuenta existencias. Su importe ya está incluido en la cotización del técnico y no genera otro cargo.', style: TextStyle(fontSize: 12, color: Color(0xFF746A80))),
      ])),
      actions: [
        TextButton(onPressed: saving ? null : () => Navigator.pop(context, false), child: const Text('Cancelar')),
        FilledButton(onPressed: saving || _items.isEmpty ? null : _save,
          child: Text(saving ? 'Guardando…' : 'Agregar refacción')),
      ],
    );
  }
}
