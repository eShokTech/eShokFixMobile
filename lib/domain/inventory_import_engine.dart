class InventoryImportRow {
  const InventoryImportRow({
    required this.name,
    required this.sku,
    required this.barcode,
    required this.category,
    required this.stock,
    required this.minStock,
    required this.cost,
    required this.price,
    required this.location,
    required this.kind,
    required this.sourceRow,
    this.needsReview = false,
    this.reviewReason = '',
  });

  final String name, sku, barcode, category, location, kind, reviewReason;
  final double stock, minStock, cost, price;
  final int sourceRow;
  final bool needsReview;

  Map<String, Object?> toInventoryMap() => {
    'name': name,
    'sku': sku,
    'barcode': barcode,
    'category': kind == 'Refacción' ? 'Refacciones' : category,
    'stock': stock,
    'min_stock': minStock,
    'cost': cost,
    'price': price,
    'location': location,
  };
}

class InventoryImportAnalysis {
  const InventoryImportAnalysis({
    required this.source,
    required this.rows,
    required this.headerRow,
    required this.detectedColumns,
  });
  final String source;
  final int headerRow;
  final int detectedColumns;
  final List<InventoryImportRow> rows;
  int get parts => rows.where((r) => r.kind == 'Refacción').length;
  int get products => rows.where((r) => r.kind == 'Producto').length;
  int get services => rows.where((r) => r.kind == 'Servicio').length;
  int get review => rows.where((r) => r.needsReview).length;
}

class InventoryImportEngine {
  static String normalize(String value) {
    const from = 'áéíóúüñÁÉÍÓÚÜÑ';
    const to = 'aeiouunAEIOUUN';
    var result = value;
    for (var i = 0; i < from.length; i++) {
      result = result.replaceAll(from[i], to[i]);
    }
    return result.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  static List<List<String>> parseCsv(String input) {
    final firstLine = input.split(RegExp(r'\r?\n')).first;
    const delimiters = [',', ';', '\t'];
    var delimiter = ',';
    var highestCount = -1;
    for (final candidate in delimiters) {
      final count = candidate.allMatches(firstLine).length;
      if (count > highestCount) { highestCount = count; delimiter = candidate; }
    }
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var quoted = false;
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (ch == '"') {
        if (quoted && i + 1 < input.length && input[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (!quoted && ch == delimiter) {
        row.add(cell.toString());
        cell.clear();
      } else if (!quoted && (ch == '\n' || ch == '\r')) {
        if (ch == '\r' && i + 1 < input.length && input[i + 1] == '\n') i++;
        row.add(cell.toString());
        cell.clear();
        if (row.any((v) => v.trim().isNotEmpty)) rows.add(row);
        row = <String>[];
      } else {
        cell.write(ch);
      }
    }
    row.add(cell.toString());
    if (row.any((v) => v.trim().isNotEmpty)) rows.add(row);
    return rows;
  }

  static InventoryImportAnalysis analyze(List<List<String>> sourceRows, {String fileName = ''}) {
    if (sourceRows.isEmpty) {
      return const InventoryImportAnalysis(source: 'Excel / CSV', rows: [], headerRow: 0, detectedColumns: 0);
    }
    var headerIndex = 0;
    var bestScore = -1;
    Map<String, int> columns = {};
    for (var i = 0; i < sourceRows.length && i < 12; i++) {
      final candidate = _mapHeaders(sourceRows[i]);
      final score = candidate.length;
      if (score > bestScore) {
        bestScore = score;
        headerIndex = i;
        columns = candidate;
      }
    }
    final source = _detectSource(fileName, sourceRows[headerIndex]);
    final output = <InventoryImportRow>[];
    for (var i = headerIndex + 1; i < sourceRows.length; i++) {
      final cells = sourceRows[i];
      if (cells.every((v) => v.trim().isEmpty)) continue;
      String get(String key) {
        final index = columns[key];
        return index == null || index >= cells.length ? '' : cells[index].trim();
      }
      var name = get('name');
      if (name.isEmpty) {
        name = cells.firstWhere((v) => v.trim().isNotEmpty, orElse: () => '').trim();
      }
      if (name.isEmpty) continue;
      final rowText = cells.where((v) => v.trim().isNotEmpty).join(' ');
      final kind = classify(name, rowText);
      final category = get('category');
      output.add(InventoryImportRow(
        name: name,
        sku: get('sku'),
        barcode: get('barcode'),
        category: category.isEmpty ? 'General' : category,
        stock: _number(get('stock')),
        minStock: _number(get('minStock')),
        cost: _number(get('cost')),
        price: _number(get('price')),
        location: get('location'),
        kind: kind.kind,
        sourceRow: i + 1,
        needsReview: kind.review,
        reviewReason: kind.reason,
      ));
    }
    return InventoryImportAnalysis(
      source: source,
      rows: output,
      headerRow: headerIndex + 1,
      detectedColumns: columns.length,
    );
  }

  static ({String kind, bool review, String reason}) classify(String name, String rowText) {
    final all = normalize('$name $rowText');
    const serviceTerms = [
      'cambio de', 'cambio pantalla', 'reemplazo de', 'reparacion', 'servicio', 'mano de obra',
      'diagnostico', 'instalacion', 'revision', 'desbloqueo',
      'formateo', 'mantenimiento', 'reballing', 'microsoldadura',
    ];
    const partTerms = [
      'pantalla', 'pntalla', 'pantla', 'display', 'displey', 'lcd', 'oled', 'amoled', 'modulo',
      'centro de carga', 'centro carga', 'centro de caraga', 'pin de carga', 'puerto usb', 'conector tipo c',
      'flex de carga', 'flex carga', 'flex centro carga', 'tapa', 'tapa trasera', 'back cover', 'backcover', 'carcasa trasera',
      'tapa de bateria', 'bateria', 'battery', 'batt', 'camara frontal',
      'camara trasera', 'cam frontal', 'cam trasera', 'modulo de camara', 'lente de camara',
      'bocina', 'boc', 'altavoz', 'auricular', 'speaker', 'microfono',
      'flex de encendido', 'flex de volumen', 'boton power', 'boton home',
      'marco', 'chasis', 'housing', 'subplaca', 'placa de carga',
      'vibrador', 'antena', 'lector sim', 'lector de huella',
      'jack de audio', 'conector fpc', 'flex', 'touch',
    ];
    const accessoryTerms = [
      'funda', 'case', 'protector', 'mica', 'cristal templado',
      'cable', 'cargador', 'adaptador', 'audifonos',
      'memoria micro sd', 'soporte', 'pop socket',
    ];
    final hasService = serviceTerms.any((term) => all.contains(term));
    final hasPart = partTerms.any((term) => all.contains(term)) ||
        all.contains('refaccion') ||
        RegExp(r'(^| )l t( |$)').hasMatch(all);
    final hasAccessory = accessoryTerms.any((term) => all.contains(term));
    if (hasService && hasPart) {
      return (kind: 'Servicio', review: true, reason: 'Contiene una operación de servicio y una pieza; revisar para evitar importarlo como refacción.');
    }
    if (hasService) return (kind: 'Servicio', review: false, reason: '');
    if (hasAccessory) return (kind: 'Producto', review: false, reason: '');
    if (hasPart) return (kind: 'Refacción', review: false, reason: '');
    return (kind: 'Producto', review: false, reason: '');
  }

  static Map<String, int> _mapHeaders(List<String> headers) {
    final aliases = <String, List<String>>{
      'name': ['nombre', 'nombre producto', 'nombre articulo', 'producto', 'descripcion', 'descripcion corta', 'articulo', 'description', 'item name', 'item', 'name'],
      'sku': ['sku', 'item sku', 'codigo interno', 'clave producto', 'clave', 'codigo producto', 'referencia', 'codigo'],
      'barcode': ['codigo de barras', 'codigo barras', 'ean', 'upc', 'barcode', 'gtin'],
      'category': ['categoria', 'clasificacion', 'departamento', 'familia', 'grupo', 'linea', 'category'],
      'stock': ['existencia', 'existencias', 'stock actual', 'stock', 'inventario', 'cantidad', 'disponible', 'in stock', 'on hand', 'quantity'],
      'minStock': ['stock minimo', 'existencia minima', 'minimo', 'min stock', 'minstock'],
      'cost': ['costo proveedor', 'precio proveedor', 'precio de proveedor', 'costo promedio', 'costo', 'precio compra', 'costo unitario', 'ultimo costo', 'cost', 'unit cost'],
      'price': ['precio venta', 'precio publico', 'precio menudeo', 'precio 1', 'precio1', 'precio 2', 'precio2', 'pvp', 'price', 'unit price', 'precio'],
      'location': ['ubicacion', 'almacen', 'estante', 'location', 'bodega'],
    };
    final result = <String, int>{};
    for (var i = 0; i < headers.length; i++) {
      final header = normalize(headers[i]);
      for (final entry in aliases.entries) {
        if (result.containsKey(entry.key)) continue;
        if (entry.value.any((alias) => header == alias || (alias.length >= 7 && header.contains(alias)))) {
          result[entry.key] = i;
        }
      }
    }
    return result;
  }

  static String _detectSource(String fileName, List<String> headers) {
    final name = normalize(fileName);
    final head = normalize(headers.join(' '));
    if (name.contains('eleventa') || head.contains('precio mayoreo') && head.contains('departamento')) return 'Eleventa';
    if (name.contains('sicar') || head.contains('clave alterna') || head.contains('unidad de medida')) return 'SICAR';
    if (name.contains('aspel') || head.contains('clave producto') && head.contains('linea')) return 'Aspel SAE';
    if (name.contains('contpaqi') || head.contains('codigo alterno') && head.contains('familia')) return 'CONTPAQi';
    if (name.contains('loyverse') || head.contains('variant sku') || head.contains('track stock')) return 'Loyverse';
    if (name.contains('bind') || head.contains('clave sat') && head.contains('unidad sat')) return 'Bind ERP';
    return 'Formato Excel / CSV reconocido automáticamente';
  }

  static double _number(String value) {
    var normalized = value.trim().replaceAll(r'$','').replaceAll(' ', '');
    if (normalized.isEmpty) return 0;
    if (normalized.contains(',') && normalized.contains('.')) {
      normalized = normalized.lastIndexOf(',') > normalized.lastIndexOf('.')
          ? normalized.replaceAll('.', '').replaceAll(',', '.')
          : normalized.replaceAll(',', '');
    } else if (normalized.contains(',')) {
      normalized = normalized.replaceAll(',', '.');
    }
    final parsed = double.tryParse(normalized);
    return parsed != null && parsed.isFinite && parsed >= 0 ? parsed : 0;
  }
}
