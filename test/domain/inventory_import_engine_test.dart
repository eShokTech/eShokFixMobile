import 'package:flutter_test/flutter_test.dart';
import 'package:eshokfix_mobile/domain/inventory_import_engine.dart';

void main() {
  group('InventoryImportEngine', () {
    test('maps common POS headers and recognizes repair parts', () {
      final result = InventoryImportEngine.analyze([
        ['Código', 'Descripción', 'Existencia', 'Costo', 'Precio venta', 'Departamento'],
        ['PANT-A15', 'Display Samsung A15 OLED', '4', '350.00', '650.00', 'Telefonía'],
        ['CC-RN12', 'Centro de carga Redmi Note 12', '8', '45', '120', 'Refacciones'],
        ['BAT-G54', 'Batería Motorola G54', '2', '180', '350', 'Piezas'],
      ], fileName: 'inventario-eleventa.xlsx');

      expect(result.source, 'Eleventa');
      expect(result.rows, hasLength(3));
      expect(result.parts, 3);
      expect(result.rows.first.category, 'Telefonía');
      expect(result.rows.first.sku, 'PANT-A15');
      expect(result.rows.first.barcode, '');
      expect(result.rows.first.toInventoryMap()['category'], 'Refacciones');
      expect(result.rows.first.stock, 4);
      expect(result.rows.first.cost, 350);
    });


    test('maps supplier catalog price to purchase cost, never retail price', () {
      final result = InventoryImportEngine.analyze([
        ['Producto', 'Costo proveedor'],
        ['L+T CUBOT KING KONG 8 F653359VA ORI BLACK', '230'],
        ['L+T HUA HONOR X8B AMOLED BLACK', '450'],
      ], fileName: 'lista-precios-proveedor.pdf');

      expect(result.rows, hasLength(2));
      expect(result.rows.first.name, 'L+T CUBOT KING KONG 8 F653359VA ORI BLACK');
      expect(result.rows.first.cost, 230);
      expect(result.rows.first.price, 0);
      expect(result.rows.first.kind, 'Refacción');
      expect(result.rows.last.cost, 450);
      expect(result.rows.last.price, 0);
    });

    test('keeps barcode separate from internal SKU', () {
      final result = InventoryImportEngine.analyze([
        ['Código', 'Código de barras', 'Nombre', 'Existencia'],
        ['SKU-01', '7501234567890', 'Centro de carga USB-C', '5'],
      ]);
      expect(result.rows.single.sku, 'SKU-01');
      expect(result.rows.single.barcode, '7501234567890');
    });

    test('does not classify service descriptions as spare parts', () {
      final service = InventoryImportEngine.classify(
        'Cambio de pantalla Samsung A15',
        'Servicio reparación pantalla',
      );
      expect(service.kind, 'Servicio');
      expect(service.review, isTrue);
    });

    test('recognizes technician abbreviations and common misspellings', () {
      expect(InventoryImportEngine.classify('Flex carga A32', '').kind, 'Refacción');
      expect(InventoryImportEngine.classify('Pntalla iPhone 11', '').kind, 'Refacción');
      expect(InventoryImportEngine.classify('Tapa trasera Redmi Note 12', '').kind, 'Refacción');
    });


    test('recognizes L+T spare parts even when a PDF line includes a supplier address and phone prefix', () {
      final result = InventoryImportEngine.classify(
        '(FRENTE A SORIANA). 899-257-6690 L+T CUBOT KING KONG 8 F653359VA ORI BLACK',
        '(FRENTE A SORIANA). 899-257-6690 L+T CUBOT KING KONG 8 F653359VA ORI BLACK',
      );
      expect(result.kind, 'Refacción');
    });

    test('keeps accessories as products, not repair parts', () {
      final result = InventoryImportEngine.classify(
        'Protector de pantalla Samsung A15',
        'Accesorios',
      );
      expect(result.kind, 'Producto');
    });

    test('recognizes part words in any cell in the row', () {
      final result = InventoryImportEngine.analyze([
        ['Artículo', 'Notas internas', 'Stock'],
        ['Samsung A15', 'Display OLED original', '2'],
      ]);
      expect(result.rows.single.kind, 'Refacción');
    });

    test('parses quoted CSV cells, delimiters and line breaks', () {
      final rows = InventoryImportEngine.parseCsv(
        'SKU;Descripción;Existencia\r\n'
        'A1;"Pantalla, Samsung A15";3\r\n'
        'B2;"Tapa trasera\nMotorola G54";2',
      );
      expect(rows, hasLength(3));
      expect(rows[1][1], 'Pantalla, Samsung A15');
      expect(rows[2][1], 'Tapa trasera\nMotorola G54');
    });

    test('uses the detected delimiter and preserves other punctuation', () {
      final rows = InventoryImportEngine.parseCsv(
        'SKU;Nombre;Costo;Precio\n'
        'A1;Pantalla, Samsung A15;250,50;499,90',
      );
      expect(rows, hasLength(2));
      expect(rows[1], ['A1', 'Pantalla, Samsung A15', '250,50', '499,90']);
    });

    test('detects tab-delimited exports', () {
      final rows = InventoryImportEngine.parseCsv(
        'SKU\tNombre\tExistencia\n'
        'A1\tCentro de carga\t4',
      );
      expect(rows, hasLength(2));
      expect(rows[1], ['A1', 'Centro de carga', '4']);
    });

    test('preserves decimal commas in semicolon-delimited POS exports', () {
      final rows = InventoryImportEngine.parseCsv(
        'SKU;Nombre;Existencia;Costo;Precio\n'
        'A1;Pantalla OLED;1,5;250,50;499,90',
      );
      final result = InventoryImportEngine.analyze(rows);
      expect(result.rows.single.stock, 1.5);
      expect(result.rows.single.cost, 250.5);
      expect(result.rows.single.price, 499.9);
    });

    test('does not invent negative or invalid numeric values', () {
      final result = InventoryImportEngine.analyze([
        ['Nombre', 'Existencia', 'Costo', 'Precio'],
        ['Centro de carga USB-C', '-3', 'no disponible', '150'],
      ]);
      expect(result.rows.single.stock, 0);
      expect(result.rows.single.cost, 0);
      expect(result.rows.single.price, 150);
    });
  });
}
