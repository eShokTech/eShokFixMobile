part of '../app.dart';

class InventoryImportPage extends StatefulWidget {
  const InventoryImportPage({super.key, required this.store});
  final LocalStore store;
  @override
  State<InventoryImportPage> createState() => _InventoryImportPageState();
}

class _InventoryImportPageState extends State<InventoryImportPage> {
  InventoryImportAnalysis? _analysis;
  String? _fileName;
  String? _error;
  bool _busy = false;
  String _formatHint = 'Auto';
  Map<String, int>? _result;

  Future<void> _downloadTemplate() async {
    try {
      final workbook = Excel.createExcel();
      final sheet = workbook['Sheet1'];
      sheet.appendRow([
        TextCellValue('SKU'), TextCellValue('Código de barras'),
        TextCellValue('Nombre'), TextCellValue('Categoría'),
        TextCellValue('Existencia'), TextCellValue('Stock mínimo'),
        TextCellValue('Costo'), TextCellValue('Precio venta'),
        TextCellValue('Ubicación'),
      ]);
      final bytes = workbook.encode();
      if (bytes == null) throw StateError('No se pudo generar la plantilla Excel.');
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(Uint8List.fromList(bytes),
          name: 'Plantilla_Inventario_eShokFix.xlsx',
          mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        fileNameOverrides: ['Plantilla_Inventario_eShokFix.xlsx'],
        text: 'Plantilla oficial de inventario eShokFix. Agrega tus artículos debajo de los encabezados y vuelve a importarla.',
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo generar la plantilla: $error')));
    }
  }

  Future<void> _exportConverted() async {
    final analysis = _analysis;
    if (analysis == null) return;
    try {
      final workbook = Excel.createExcel();
      final sheet = workbook['Sheet1'];
      sheet.appendRow([
        TextCellValue('SKU'), TextCellValue('Código de barras'),
        TextCellValue('Nombre'), TextCellValue('Categoría'),
        TextCellValue('Existencia'), TextCellValue('Stock mínimo'),
        TextCellValue('Costo'), TextCellValue('Precio venta'),
        TextCellValue('Ubicación'), TextCellValue('Tipo de artículo'),
      ]);
      for (final row in analysis.rows.where((item) => item.kind != 'Servicio')) {
        sheet.appendRow([
          TextCellValue(row.sku),
          TextCellValue(row.barcode),
          TextCellValue(row.name),
          TextCellValue(row.kind == 'Refacción' ? 'Refacciones' : row.category),
          row.stock > 0 ? DoubleCellValue(row.stock) : TextCellValue(''),
          row.minStock > 0 ? DoubleCellValue(row.minStock) : TextCellValue(''),
          row.cost > 0 ? DoubleCellValue(row.cost) : TextCellValue(''),
          row.price > 0 ? DoubleCellValue(row.price) : TextCellValue(''),
          TextCellValue(row.location),
          TextCellValue(row.kind),
        ]);
      }
      final bytes = workbook.encode();
      if (bytes == null) throw StateError('No se pudo generar el Excel convertido.');
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(Uint8List.fromList(bytes),
          name: 'Inventario_Convertido_eShokFix.xlsx',
          mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        fileNameOverrides: ['Inventario_Convertido_eShokFix.xlsx'],
        text: 'Archivo convertido al formato eShokFix. Revisa y completa las celdas vacías antes de volver a cargarlo.',
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo convertir el archivo: $error')));
    }
  }

  Future<void> _pickFile() async {
    setState(() { _busy = true; _error = null; _result = null; });
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['xlsx', 'csv'], withData: true);
      if (picked == null || picked.files.isEmpty) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) throw StateError('El archivo está vacío o no se pudo leer.');
      final extension = (file.extension ?? '').toLowerCase();
      late final List<List<String>> rows;
      if (extension == 'csv') {
        rows = InventoryImportEngine.parseCsv(utf8.decode(bytes, allowMalformed: true));
      } else if (extension == 'xlsx') {
        final workbook = Excel.decodeBytes(bytes);
        if (workbook.tables.isEmpty) throw StateError('El Excel no contiene hojas con datos.');
        rows = workbook.tables.values.first.rows
          .map((row) => row.map((cell) {
            final value = cell?.value;
            if (value is TextCellValue) return value.value.text ?? '';
            if (value is IntCellValue) return value.value.toString();
            if (value is DoubleCellValue) return value.value.toString();
            if (value is BoolCellValue) return value.value.toString();
            return value?.toString() ?? '';
          }).toList()).toList();
      } else {
        throw StateError('Formato no compatible. Utiliza .xlsx o .csv.');
      }
      final hint = _formatHint == 'Auto' ? '' : '${_formatHint}_';
      final analysis = InventoryImportEngine.analyze(rows, fileName: '$hint${file.name}');
      if (analysis.rows.isEmpty) throw StateError('No encontré filas de artículos. Revisa los encabezados y los datos.');
      if (mounted) setState(() { _fileName = file.name; _analysis = analysis; _busy = false; });
    } catch (error) {
      if (mounted) setState(() { _error = '$error'; _busy = false; });
    }
  }

  Future<void> _import() async {
    final analysis = _analysis;
    if (analysis == null || _busy) return;
    final candidates = analysis.rows.where((row) => row.kind != 'Servicio').toList();
    if (candidates.isEmpty) {
      setState(() => _error = 'No hay artículos importables. Los servicios se administran desde el catálogo de servicios.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirmar importación'),
        content: Text('Se intentarán importar ${candidates.length} artículos. Los servicios se omiten y los SKU o códigos de barras duplicados no se sobrescriben. ¿Continuar?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Importar')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await widget.store.bulkImportInventoryItems(
        candidates.map((row) => row.toInventoryMap()).toList());
      if (mounted) setState(() { _result = result; _busy = false; });
    } catch (error) {
      if (mounted) setState(() { _error = '$error'; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back)),
      title: const Text('Importar inventario'),
    ),
    body: SafeArea(child: ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Carga masiva inteligente', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          const Text('Importa catálogos de otros puntos de venta o utiliza la plantilla oficial. eShokFix reconoce encabezados y vocabulario técnico para clasificar refacciones automáticamente.'),
          const SizedBox(height: 14),
          FilledButton.icon(onPressed: _busy ? null : _downloadTemplate,
            icon: const Icon(Icons.download_outlined), label: const Text('Descargar plantilla Excel eShokFix')),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _busy ? null : _pickFile,
            icon: const Icon(Icons.upload_file), label: const Text('Cargar Excel o CSV')),
          const SizedBox(height: 14),
          const Text('Formato de origen', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final format in ['Auto', 'Eleventa', 'SICAR', 'Aspel SAE', 'CONTPAQi', 'Loyverse', 'Bind ERP'])
              ChoiceChip(label: Text(format), selected: _formatHint == format,
                onSelected: _busy ? null : (_) => setState(() => _formatHint = format)),
          ]),
          const SizedBox(height: 7),
          const Text('Compatible con .xlsx y .csv. Los archivos .xls antiguos deben guardarse primero como .xlsx o CSV.',
            style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
        ])),
        if (_busy) ...[
          const SizedBox(height: 16), const LinearProgressIndicator(),
          const SizedBox(height: 6), const Text('Procesando archivo e inventario…', textAlign: TextAlign.center),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          GlassCard(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.error_outline, color: Color(0xFFB45D68)),
            const SizedBox(width: 9), Expanded(child: Text(_error!, style: const TextStyle(color: Color(0xFF9A5360)))),
          ])),
        ],
        if (_fileName != null && _analysis != null) ...[
          const SizedBox(height: 14),
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Archivo reconocido', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            const SizedBox(height: 5), Text(_fileName!, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 3), Text(_analysis!.source, style: const TextStyle(color: eShokPurple, fontWeight: FontWeight.w800)),
            const Divider(height: 22),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _metric('Refacciones', _analysis!.parts, const Color(0xFF29966F)),
              _metric('Productos', _analysis!.products, eShokPurple),
              _metric('Servicios omitidos', _analysis!.services, const Color(0xFFB17A37)),
            ]),
            const SizedBox(height: 12), const Text('Vista previa', style: TextStyle(fontWeight: FontWeight.w900)),
            const SizedBox(height: 6),
            ..._analysis!.rows.take(18).map((row) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(row.kind == 'Refacción' ? Icons.build_circle_outlined :
                  row.kind == 'Servicio' ? Icons.handyman_outlined : Icons.inventory_2_outlined,
                  size: 18, color: row.kind == 'Refacción' ? const Color(0xFF29966F) : eShokPurple),
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(row.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                  Text('${row.kind} · ${row.sku.isEmpty ? 'Sin SKU' : row.sku} · Existencia ${row.stock.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
                  if (row.needsReview) Text(row.reviewReason, style: const TextStyle(fontSize: 10, color: Color(0xFFB17A37))),
                ])),
              ]),
            )),
            if (_analysis!.rows.length > 18)
              Text('Y ${_analysis!.rows.length - 18} artículos más…', style: const TextStyle(fontSize: 11, color: Color(0xFF81778D))),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _exportConverted,
              icon: const Icon(Icons.file_download_outlined),
              label: const Text('Convertir y descargar Excel eShokFix'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(onPressed: _busy || _result != null ? null : _import,
              icon: const Icon(Icons.inventory_2_outlined), label: const Text('Importar artículos al inventario')),
          ])),
        ],
        if (_result != null) ...[
          const SizedBox(height: 14),
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Importación terminada', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            const SizedBox(height: 9),
            _resultLine('Artículos agregados', _result!['imported'] ?? 0, const Color(0xFF29966F)),
            _resultLine('Duplicados omitidos', _result!['duplicates'] ?? 0, const Color(0xFFB17A37)),
            _resultLine('Filas inválidas', _result!['invalid'] ?? 0, const Color(0xFFB45D68)),
            const SizedBox(height: 10),
            const Text('Las piezas clasificadas como Refacción se guardaron en el mismo inventario que utilizan el POS y los expedientes.',
              style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Volver al inventario')),
          ])),
        ],
      ],
    )),
  );

  Widget _metric(String label, int value, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(12)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('$value', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: color)),
      Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
    ]),
  );

  Widget _resultLine(String label, int value, Color color) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(children: [
      Expanded(child: Text(label)),
      Text('$value', style: TextStyle(fontWeight: FontWeight.w900, color: color)),
    ]),
  );
}
