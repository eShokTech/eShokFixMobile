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
                        backgroundColor: eShokPurpleLight.withValues(alpha: .35),
                        child: Text(
                          name.trim().isEmpty
                              ? 'P'
                              : name.trim().characters.first.toUpperCase(),
                          style: const TextStyle(
                            color: eShokPurple,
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
                      trailing: const Icon(
                        Icons.chevron_right,
                        color: eShokPurple,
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
    backgroundColor: eShokCanvas,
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
