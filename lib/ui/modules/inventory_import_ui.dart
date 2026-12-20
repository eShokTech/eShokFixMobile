part of '../app.dart';

class _XlsxCodec {
  static String _escape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String _columnName(int index) {
    var value = index + 1;
    var result = '';
    while (value > 0) {
      final remainder = (value - 1) % 26;
      result = String.fromCharCode(65 + remainder) + result;
      value = (value - 1) ~/ 26;
    }
    return result;
  }

  static List<int> encode(List<List<String>> rows) {
    final sheet = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetData>');
    for (var r = 0; r < rows.length; r++) {
      sheet.write('<row r="${r + 1}">');
      for (var c = 0; c < rows[r].length; c++) {
        final value = rows[r][c];
        final ref = '${_columnName(c)}${r + 1}';
        final numeric = double.tryParse(value);
        if (value.isNotEmpty && numeric != null && numeric.isFinite) {
          sheet.write('<c r="$ref"><v>$value</v></c>');
        } else {
          sheet.write('<c r="$ref" t="inlineStr"><is><t xml:space="preserve">${_escape(value)}</t></is></c>');
        }
      }
      sheet.write('</row>');
    }
    sheet.write('</sheetData></worksheet>');
    final files = <String, String>{
      '[Content_Types].xml': '<?xml version="1.0" encoding="UTF-8"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '</Types>',
      '_rels/.rels': '<?xml version="1.0" encoding="UTF-8"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>',
      'xl/workbook.xml': '<?xml version="1.0" encoding="UTF-8"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets><sheet name="Inventario eShokFix" sheetId="1" r:id="rId1"/></sheets></workbook>',
      'xl/_rels/workbook.xml.rels': '<?xml version="1.0" encoding="UTF-8"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        '</Relationships>',
      'xl/worksheets/sheet1.xml': sheet.toString(),
    };
    final archive = Archive();
    for (final entry in files.entries) {
      final data = Uint8List.fromList(utf8.encode(entry.value));
      archive.addFile(ArchiveFile(entry.key, data.length, data));
    }
    return ZipEncoder().encode(archive);
  }

  static List<List<String>> decode(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final sheetFile = archive.findFile('xl/worksheets/sheet1.xml');
    if (sheetFile == null) throw const FormatException('El Excel no contiene la primera hoja esperada.');
    final sheetBytes = sheetFile.content;
    final sheetDoc = XmlDocument.parse(utf8.decode(sheetBytes));
    final shared = <String>[];
    final sharedFile = archive.findFile('xl/sharedStrings.xml');
    if (sharedFile != null) {
      final sharedBytes = sharedFile.content;
      final sharedDoc = XmlDocument.parse(utf8.decode(sharedBytes));
      for (final item in sharedDoc.findAllElements('si')) {
        shared.add(item.findAllElements('t').map((node) => node.innerText).join());
      }
    }
    final rows = <List<String>>[];
    for (final rowNode in sheetDoc.findAllElements('row')) {
      final cells = <int, String>{};
      var maxColumn = -1;
      for (final cell in rowNode.findAllElements('c')) {
        final reference = cell.getAttribute('r') ?? '';
        final letters = RegExp(r'^[A-Z]+').firstMatch(reference)?.group(0) ?? '';
        var column = 0;
        for (final letter in letters.codeUnits) {
          column = column * 26 + letter - 64;
        }
        column--;
        if (column < 0) continue;
        final type = cell.getAttribute('t') ?? '';
        String value;
        if (type == 'inlineStr') {
          value = cell.findAllElements('t').map((node) => node.innerText).join();
        } else {
          final raw = cell.getElement('v')?.innerText ?? '';
          if (type == 's') {
            final index = int.tryParse(raw);
            value = index != null && index >= 0 && index < shared.length ? shared[index] : '';
          } else {
            value = raw;
          }
        }
        cells[column] = value;
        if (column > maxColumn) maxColumn = column;
      }
      if (maxColumn >= 0) {
        rows.add(List<String>.generate(maxColumn + 1, (index) => cells[index] ?? ''));
      }
    }
    return rows;
  }
}



class _PdfCatalogCodec {
  static List<List<String>> decode(List<int> bytes) {
    sf.PdfDocument? document;
    try {
      document = sf.PdfDocument(inputBytes: Uint8List.fromList(bytes));
      final extractor = sf.PdfTextExtractor(document);
      final lines = <({int page, double y, List<sf.TextWord> words})>[];
      for (var page = 0; page < document.pages.count; page++) {
        for (final line in extractor.extractTextLines(startPageIndex: page, endPageIndex: page)) {
          if (line.wordCollection.isEmpty) continue;
          lines.add((page: page, y: line.bounds.center.dy, words: line.wordCollection));
        }
      }
      if (lines.isEmpty) {
        throw const FormatException('El PDF no contiene texto seleccionable. Este archivo parece escaneado y requiere OCR.');
      }
      lines.sort((a, b) => a.page != b.page ? a.page.compareTo(b.page) : a.y.compareTo(b.y));
      final pageWidths = <int, double>{};
      for (final entry in lines) {
        final right = entry.words.map((word) => word.bounds.right).fold<double>(0, (a, b) => a > b ? a : b);
        final current = pageWidths[entry.page] ?? 0;
        pageWidths[entry.page] = current > right ? current : right;
      }
      final pending = <int, String>{0: '', 1: ''};
      final output = <List<String>>[];
      final money = RegExp(r'\$\s*\d[\d,]*(?:\.\d{1,2})?');
      for (final line in lines) {
        final pageWidth = pageWidths[line.page] ?? 600;
        final halves = <int, List<sf.TextWord>>{0: [], 1: []};
        for (final word in line.words) {
          final text = word.text.trim();
          if (text.isEmpty) continue;
          final normalized = text.toLowerCase();
          if (normalized == 'producto' || normalized == 'precio') continue;
          final side = word.bounds.center.dx < pageWidth * .50 ? 0 : 1;
          halves[side]!.add(word);
        }
        for (var side = 0; side < 2; side++) {
          final words = halves[side]!..sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
          if (words.isEmpty) continue;
          final text = words.map((word) => word.text.trim()).join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
          if (text.isEmpty) continue;
          if (text.toLowerCase().contains('avenida oriente') ||
              text.toLowerCase().contains('servicio, garantia') ||
              text.toLowerCase().contains('zona centro') ||
              text.toLowerCase().contains('newtec')) continue;
          final matches = money.allMatches(text).toList();
          if (matches.isNotEmpty) {
            final match = matches.last;
            final namePart = text.substring(0, match.start).trim();
            final price = text.substring(match.start).replaceAll(RegExp(r'[^0-9,.]'), '');
            final name = [pending[side] ?? '', namePart]
                .where((part) => part.trim().isNotEmpty).join(' ')
                .replaceAll(RegExp(r'\s+'), ' ').trim();
            if (name.isNotEmpty && price.isNotEmpty) output.add([name, price]);
            pending[side] = '';
          } else if (!RegExp(r'^\$?\s*\d[\d,.]*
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
      final bytes = _XlsxCodec.encode([
        ['SKU', 'Código de barras', 'Nombre', 'Categoría', 'Existencia', 'Stock mínimo', 'Costo', 'Precio venta', 'Ubicación'],
      ]);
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
      final rows = <List<String>>[
        ['SKU', 'Código de barras', 'Nombre', 'Categoría', 'Existencia', 'Stock mínimo', 'Costo', 'Precio venta', 'Ubicación', 'Tipo de artículo'],
        ...analysis.rows.where((item) => item.kind != 'Servicio').map((row) => [
          row.sku, row.barcode, row.name,
          row.kind == 'Refacción' ? 'Refacciones' : row.category,
          row.stock > 0 ? row.stock.toString() : '',
          row.minStock > 0 ? row.minStock.toString() : '',
          row.cost > 0 ? row.cost.toString() : '',
          row.price > 0 ? row.price.toString() : '',
          row.location, row.kind,
        ]),
      ];
      final bytes = _XlsxCodec.encode(rows);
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
      // Android opens the system document picker as a separate Activity.
      // Keep the authenticated workshop session alive until the picker returns;
      // otherwise MainActivity.onStop marks the session for logout.
      final file = await ExternalActivitySessionGuard.run(
        () => FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['xlsx', 'csv', 'pdf'],
        ),
      );
      if (file == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw StateError('El archivo está vacío o no se pudo leer.');
      final extension = (file.extension ?? '').toLowerCase();
      late final List<List<String>> rows;
      if (extension == 'csv') {
        rows = InventoryImportEngine.parseCsv(utf8.decode(bytes, allowMalformed: true));
      } else if (extension == 'xlsx') {
        rows = _XlsxCodec.decode(bytes);
      } else if (extension == 'pdf') {
        rows = _PdfCatalogCodec.decode(bytes);
      } else {
        throw StateError('Formato no compatible. Utiliza .xlsx, .csv o PDF con texto seleccionable.');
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
            icon: const Icon(Icons.upload_file), label: const Text('Cargar Excel, CSV o PDF')),
          const SizedBox(height: 14),
          const Text('Formato de origen', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final format in ['Auto', 'Eleventa', 'SICAR', 'Aspel SAE', 'CONTPAQi', 'Loyverse', 'Bind ERP'])
              ChoiceChip(label: Text(format), selected: _formatHint == format,
                onSelected: _busy ? null : (_) => setState(() => _formatHint = format)),
          ]),
          const SizedBox(height: 7),
          const Text('Compatible con .xlsx, .csv y PDF con texto seleccionable. Los PDF escaneados requieren OCR; los .xls antiguos deben guardarse como .xlsx o CSV.',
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
).hasMatch(text)) {
            final previous = pending[side] ?? '';
            pending[side] = [previous, text].where((part) => part.isNotEmpty).join(' ').trim();
          }
        }
      }
      if (output.isEmpty) {
        throw const FormatException('No pude relacionar nombres con precios en este PDF. Verifica que tenga texto seleccionable y columnas legibles.');
      }
      return [['Producto', 'Costo'], ...output];
    } finally {
      document?.dispose();
    }
  }
}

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
      final bytes = _XlsxCodec.encode([
        ['SKU', 'Código de barras', 'Nombre', 'Categoría', 'Existencia', 'Stock mínimo', 'Costo', 'Precio venta', 'Ubicación'],
      ]);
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
      final rows = <List<String>>[
        ['SKU', 'Código de barras', 'Nombre', 'Categoría', 'Existencia', 'Stock mínimo', 'Costo', 'Precio venta', 'Ubicación', 'Tipo de artículo'],
        ...analysis.rows.where((item) => item.kind != 'Servicio').map((row) => [
          row.sku, row.barcode, row.name,
          row.kind == 'Refacción' ? 'Refacciones' : row.category,
          row.stock > 0 ? row.stock.toString() : '',
          row.minStock > 0 ? row.minStock.toString() : '',
          row.cost > 0 ? row.cost.toString() : '',
          row.price > 0 ? row.price.toString() : '',
          row.location, row.kind,
        ]),
      ];
      final bytes = _XlsxCodec.encode(rows);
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
      // Android opens the system document picker as a separate Activity.
      // Keep the authenticated workshop session alive until the picker returns;
      // otherwise MainActivity.onStop marks the session for logout.
      final file = await ExternalActivitySessionGuard.run(
        () => FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['xlsx', 'csv'],
        ),
      );
      if (file == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw StateError('El archivo está vacío o no se pudo leer.');
      final extension = (file.extension ?? '').toLowerCase();
      late final List<List<String>> rows;
      if (extension == 'csv') {
        rows = InventoryImportEngine.parseCsv(utf8.decode(bytes, allowMalformed: true));
      } else if (extension == 'xlsx') {
        rows = _XlsxCodec.decode(bytes);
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
            icon: const Icon(Icons.upload_file), label: const Text('Cargar Excel, CSV o PDF')),
          const SizedBox(height: 14),
          const Text('Formato de origen', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final format in ['Auto', 'Eleventa', 'SICAR', 'Aspel SAE', 'CONTPAQi', 'Loyverse', 'Bind ERP'])
              ChoiceChip(label: Text(format), selected: _formatHint == format,
                onSelected: _busy ? null : (_) => setState(() => _formatHint = format)),
          ]),
          const SizedBox(height: 7),
          const Text('Compatible con .xlsx, .csv y PDF con texto seleccionable. Los PDF escaneados requieren OCR; los .xls antiguos deben guardarse como .xlsx o CSV.',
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
