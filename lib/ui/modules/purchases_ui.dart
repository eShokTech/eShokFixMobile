part of '../app.dart';

/// Supplier directory. Purchase entry and receiving screens are intentionally
/// not exposed from the mobile navigation.
class SuppliersPage extends StatefulWidget {
  const SuppliersPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<SuppliersPage> createState() => _SuppliersPageState();
}

class _SuppliersPageState extends State<SuppliersPage> {
  final TextEditingController _search = TextEditingController();
  late Future<List<Map<String, Object?>>> _suppliers;

  @override
  void initState() {
    super.initState();
    _refresh();
    widget.store.dataRevision.addListener(_onDataChanged);
  }

  void _refresh() {
    _suppliers = widget.store.suppliers(query: _search.text);
  }

  void _onDataChanged() {
    if (mounted) setState(_refresh);
  }

  Future<void> _openCatalog(Map<String, Object?> supplier) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => SupplierCatalogPage(store: widget.store, supplier: supplier),
    ));
  }

  Future<void> _openSupplier([Map<String, Object?>? supplier]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SupplierFormPage(
          store: widget.store,
          supplier: supplier,
        ),
      ),
    );
    if (saved == true && mounted) setState(_refresh);
  }

  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onDataChanged);
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    child: Column(
      children: [
        SectionHeading(
          'Proveedores',
          subtitle: 'Directorio de proveedores de tu negocio',
          trailing: FilledButton.tonalIcon(
            onPressed: () => _openSupplier(),
            icon: const Icon(Icons.person_add_alt_1, size: 17),
            label: const Text('Agregar'),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _search,
          onChanged: (_) => setState(_refresh),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Buscar por nombre, teléfono o RFC',
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: FutureBuilder<List<Map<String, Object?>>>(
            future: _suppliers,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return EmptyState(
                  title: 'No se pudieron cargar los proveedores',
                  message: '${snapshot.error}',
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final rows = snapshot.data!;
              if (rows.isEmpty) {
                return EmptyState(
                  title: _search.text.trim().isEmpty
                      ? 'Todavía no hay proveedores'
                      : 'No se encontraron proveedores',
                  message: _search.text.trim().isEmpty
                      ? 'Agrega los proveedores con los que trabajas. Después podrás relacionarlos con tus artículos.'
                      : 'Prueba con otro nombre, teléfono o RFC.',
                );
              }
              return ListView.separated(
                itemCount: rows.length,
                separatorBuilder: (_, _) => const SizedBox(height: 7),
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final name = _str(row['name'], 'Proveedor');
                  final details = <String>[
                    _str(row['phone']),
                    _str(row['email']),
                    if (_str(row['tax_id']).isNotEmpty)
                      'RFC ${_str(row['tax_id'])}',
                  ].where((value) => value.isNotEmpty).toList();

                  return GlassCard(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: eShokSelectedPalette.light.withValues(alpha: .35),
                        child: Text(
                          name.trim().isEmpty
                              ? 'P'
                              : name.trim().substring(0, 1).toUpperCase(),
                          style: const TextStyle(
                            color: eShokSelectedPalette.primary,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      title: Text(
                        name,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        details.isEmpty ? 'Sin datos de contacto' : details.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        tooltip: 'Administrar catálogo',
                        icon: const Icon(Icons.inventory_2_outlined, color: eShokPurple),
                        onPressed: () => _openCatalog(row),
                      ),
                      onTap: () => _openSupplier(row),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

class SupplierCatalogPage extends StatefulWidget {
  const SupplierCatalogPage({super.key, required this.store, required this.supplier});
  final LocalStore store;
  final Map<String, Object?> supplier;
  @override
  State<SupplierCatalogPage> createState() => _SupplierCatalogPageState();
}

class _SupplierCatalogPageState extends State<SupplierCatalogPage> {
  late Future<List<Map<String, Object?>>> _items;
  @override
  void initState() { super.initState(); _refresh(); }
  void _refresh() => _items = widget.store.db.query('supplier_catalog_items',
    where: 'supplier_id=?', whereArgs: [widget.supplier['id']], orderBy: 'name COLLATE NOCASE');
  Future<void> _addItem() async {
    final name = TextEditingController();
    final barcode = TextEditingController();
    final sku = TextEditingController();
    final stock = TextEditingController(text: '0');
    final cost = TextEditingController(text: '0');
    final markup = TextEditingController(text: '0');
    String category = 'Refacciones';
    String markupType = 'PERCENT';
    final saved = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Agregar artículo al catálogo'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Nombre del artículo')),
          TextField(controller: barcode, decoration: const InputDecoration(labelText: 'Código de barras'), keyboardType: TextInputType.number),
          TextField(controller: sku, decoration: const InputDecoration(labelText: 'SKU / código proveedor')),
          DropdownButtonFormField<String>(
            initialValue: category,
            decoration: const InputDecoration(labelText: 'Categoría'),
            items: const ['Refacciones','Pantallas','Baterías','Centros de carga','Accesorios','Otros']
              .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) => setDialog(() => category = v ?? category),
          ),
          TextField(controller: stock, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Existencia disponible')),
          TextField(controller: cost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Costo del proveedor')),
          DropdownButtonFormField<String>(
            initialValue: markupType,
            decoration: const InputDecoration(labelText: 'Tipo de incremento'),
            items: const [DropdownMenuItem(value: 'PERCENT', child: Text('Porcentaje')), DropdownMenuItem(value: 'FIXED', child: Text('Cantidad fija'))],
            onChanged: (v) => setDialog(() => markupType = v ?? markupType),
          ),
          TextField(controller: markup, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Incremento (%) o MXN')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar artículo')),
        ],
      ),
    ));
    if (saved == true && name.text.trim().isNotEmpty) {
      final now = DateTime.now().toIso8601String();
      await widget.store.db.insert('supplier_catalog_items', {
        'supplier_id': widget.supplier['id'], 'name': name.text.trim(),
        'barcode': barcode.text.trim(), 'sku': sku.text.trim(), 'category': category,
        'stock': _num(stock.text), 'cost': _num(cost.text),
        'markup_type': markupType, 'markup_value': _num(markup.text),
        'active': 1, 'updated_at': now,
      });
      if (mounted) setState(_refresh);
    }
    for (final controller in [name, barcode, sku, stock, cost, markup]) { controller.dispose(); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
    appBar: AppBar(title: Text('Catálogo · ${_str(widget.supplier['name'])}')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _addItem, icon: const Icon(Icons.add), label: const Text('Artículo'),
    ),
    body: FutureBuilder<List<Map<String, Object?>>>(
      future: _items,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Error al cargar catálogo: ${snapshot.error}'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final rows = snapshot.data!;
        if (rows.isEmpty) {
          return const EmptyState(
            title: 'Catálogo vacío',
            message: 'Agrega piezas y registra su existencia. Los artículos aparecerán en el buscador de Cotización.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(16), itemCount: rows.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            final item = rows[i];
            final cost = _num(item['cost']);
            final markup = _num(item['markup_value']);
            final price = _str(item['markup_type']) == 'FIXED' ? cost + markup : cost * (1 + markup / 100);
            return GlassCard(child: ListTile(
              title: Text(_str(item['name']), style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('CB: ${_str(item['barcode'], 'Sin código')} · Stock: ${_num(item['stock']).toStringAsFixed(0)}\nCosto: ${_money(cost)} · Incremento: ${_str(item['markup_type']) == 'FIXED' ? _money(markup) : '${markup.toStringAsFixed(1)}%'}'),
              isThreeLine: true,
              trailing: Text(_money(price), style: const TextStyle(fontWeight: FontWeight.w900, color: eShokSelectedPalette.primary)),
            ));
          },
        );
      },
    ),
  );
}

class SupplierFormPage extends StatefulWidget {
  const SupplierFormPage({
    super.key,
    required this.store,
    this.supplier,
  });

  final LocalStore store;
  final Map<String, Object?>? supplier;

  @override
  State<SupplierFormPage> createState() => _SupplierFormPageState();
}

class _SupplierFormPageState extends State<SupplierFormPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _name =
      TextEditingController(text: _str(widget.supplier?['name']));
  late final TextEditingController _taxId =
      TextEditingController(text: _str(widget.supplier?['tax_id']));
  late final TextEditingController _phone =
      TextEditingController(text: _str(widget.supplier?['phone']));
  late final TextEditingController _whatsapp =
      TextEditingController(text: _str(widget.supplier?['whatsapp']));
  late final TextEditingController _email =
      TextEditingController(text: _str(widget.supplier?['email']));
  late final TextEditingController _address =
      TextEditingController(text: _str(widget.supplier?['address']));
  late final TextEditingController _notes =
      TextEditingController(text: _str(widget.supplier?['notes']));
  bool _saving = false;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _taxId,
      _phone,
      _whatsapp,
      _email,
      _address,
      _notes,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.store.saveSupplier(
        id: widget.supplier?['id'] as int?,
        name: _name.text,
        taxId: _taxId.text,
        phone: _phone.text,
        whatsapp: _whatsapp.text,
        email: _email.text,
        address: _address.text,
        notes: _notes.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo guardar el proveedor: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
    appBar: AppBar(
      title: Text(
        widget.supplier == null ? 'Nuevo proveedor' : 'Editar proveedor',
      ),
      actions: [
        TextButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check),
          label: const Text('Guardar'),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: SafeArea(
      child: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            const SectionHeading('Datos del proveedor'),
            const SizedBox(height: 12),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Razón social / nombre',
                prefixIcon: Icon(Icons.store_outlined),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'El nombre del proveedor es obligatorio.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _taxId,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'RFC',
                prefixIcon: Icon(Icons.badge_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Teléfono',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _whatsapp,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'WhatsApp',
                prefixIcon: Icon(Icons.chat_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Correo electrónico',
                prefixIcon: Icon(Icons.email_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _address,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Domicilio',
                prefixIcon: Icon(Icons.location_on_outlined),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _notes,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Notas',
                prefixIcon: Icon(Icons.notes_outlined),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: Text(
                _saving ? 'Guardando…' : 'Guardar proveedor',
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
