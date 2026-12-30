import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:eshokfix_mobile/data/local_store.dart';
import 'package:eshokfix_mobile/data/auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalStore store;
  late String databasePath;
  const databaseName = 'eshokfix_mobile_local_store_test.db';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    databasePath = p.join(await getDatabasesPath(), databaseName);
    await deleteDatabase(databasePath);
    store = await LocalStore.open(databaseName: databaseName);
    store.setAuthenticatedUser(const AuthUser(id: 1, username: 'test-admin', displayName: 'Administrador de pruebas', role: 'ADMIN'));
  });

  tearDown(() async {
    await store.close();
    await deleteDatabase(databasePath);
  });

  test('enterprise empty store reopens without duplicating default settings', () async {
    await store.close();
    await deleteDatabase(databasePath);

    // A licensed secondary installation is intentionally empty and must not
    // get demo clients/users. Reopening it must not insert shop_name again.
    store = await LocalStore.open(
      databaseName: databaseName,
      seedDemo: false,
    );
    var shopNameRows = await store.db.query(
      'settings',
      columns: ['value'],
      where: 'key=?',
      whereArgs: ['shop_name'],
      limit: 1,
    );
    expect(shopNameRows.single['value'], 'Computech · eShokFix');
    expect(await store.db.query('clients'), isEmpty);
    expect(await store.db.query('users'), isEmpty);

    // Simulate the existing branch database created by the previous release:
    // settings already exist, but the new bootstrap marker does not.
    await store.db.delete(
      'settings',
      where: 'key=?',
      whereArgs: ['local_store_bootstrap_complete'],
    );
    await store.close();
    store = await LocalStore.open(
      databaseName: databaseName,
      seedDemo: false,
    );

    shopNameRows = await store.db.query(
      'settings',
      columns: ['value'],
      where: 'key=?',
      whereArgs: ['shop_name'],
      limit: 1,
    );
    expect(shopNameRows.single['value'], 'Computech · eShokFix');
    expect(await store.db.query('clients'), isEmpty);
    expect(await store.db.query('users'), isEmpty);
    final duplicateShopName = await store.db.rawQuery(
      "SELECT COUNT(*) AS total FROM settings WHERE key='shop_name'",
    );
    expect(duplicateShopName.single['total'], 1);
  });



  test('users table supports enterprise identity and deletion tombstones', () async {
    final columns = await store.db.rawQuery('PRAGMA table_info(users)');
    final names = columns.map((row) => row['name']).toSet();
    expect(names, contains('enterprise_user_id'));
    expect(names, contains('enterprise_deleted'));
    await store.db.insert('users', {
      'username': 'shared-user',
      'display_name': 'Usuario compartido',
      'role': 'TECNICO',
      'active': 1,
      'password_salt': 'salt',
      'password_hash': 'hash',
      'enterprise_user_id': 'enterprise-user-123',
      'enterprise_deleted': 0,
      'created_at': DateTime.now().toIso8601String(),
    });
    final user = await store.db.query(
      'users',
      where: 'username=?',
      whereArgs: ['shared-user'],
      limit: 1,
    );
    expect(user.single['enterprise_user_id'], 'enterprise-user-123');
    expect(user.single['enterprise_deleted'], 0);
  });

  test('sale split payments, partial returns and full cancellation stay consistent', () async {
    final itemId = await store.saveInventoryItem(
      name: 'Pantalla de prueba',
      sku: 'TEST-DISPLAY',
      stock: 5,
      cost: 40,
      price: 100,
    );
    await store.saveInventoryItem(
      id: itemId, name: 'Pantalla de prueba', sku: 'TEST-DISPLAY',
      stock: 999, cost: 40, price: 105,
      priceChangeReason: 'Ajuste de precio en prueba',
    );
    final preSaleInventory = await store.inventory(query: 'Pantalla de prueba');
    expect(preSaleInventory.single['stock'], 5);

    final saleId = await store.createSaleCart(
      items: [{
        'item_id': itemId, 'description': 'Pantalla de prueba',
        'quantity': 2, 'unit_price': 100,
      }],
      paymentMethod: 'EFECTIVO',
      paymentBreakdown: [
        {'method': 'EFECTIVO', 'amount': 100},
        {'method': 'TARJETA', 'amount': 100},
      ],
    );

    var inventory = await store.inventory(query: 'Pantalla de prueba');
    expect(inventory.single['stock'], 3);
    final payments = await store.salePayments(saleId);
    expect(payments, hasLength(2));
    expect(payments.fold<double>(0, (sum, row) => sum + (row['amount'] as num).toDouble()), 200);

    final lines = await store.saleItems(saleId);
    await store.returnSaleItem(
      saleId: saleId, saleItemId: lines.single['id'] as int,
      quantity: 1, refundMethod: 'EFECTIVO',
      reason: 'Prueba de devolución parcial',
    );
    inventory = await store.inventory(query: 'Pantalla de prueba');
    expect(inventory.single['stock'], 4);
    final saleAfterPartial = (await store.sales()).singleWhere((row) => row['id'] == saleId);
    expect(saleAfterPartial['status'], 'PARTIAL_RETURN');
    expect((saleAfterPartial['refunded_total'] as num).toDouble(), 100);

    await store.returnSaleItem(
      saleId: saleId, saleItemId: lines.single['id'] as int,
      quantity: 1, refundMethod: 'TARJETA',
      reason: 'Prueba de devolución total',
    );
    inventory = await store.inventory(query: 'Pantalla de prueba');
    expect(inventory.single['stock'], 5);
    final saleAfterFull = (await store.sales()).singleWhere((row) => row['id'] == saleId);
    expect(saleAfterFull['status'], 'VOID');
    expect((saleAfterFull['refunded_total'] as num).toDouble(), 200);
    expect(await store.saleReturns(saleId), hasLength(2));
  });

  test('POS checkout stores transfer reference on payment and cash ledger', () async {
    final saleId = await store.createSaleCart(
      items: [
        {
          'description': 'Servicio de diagnóstico',
          'quantity': 1,
          'unit_price': 250,
        },
      ],
      paymentMethod: 'TRANSFERENCIA',
      paymentBreakdown: [
        {'method': 'TRANSFERENCIA', 'amount': 250},
      ],
      paymentReference: 'SPEI-ESHK-2026-001',
    );

    final payments = await store.salePayments(saleId);
    expect(payments, hasLength(1));
    expect(payments.single['reference'], 'SPEI-ESHK-2026-001');

    final movements = await store.cashMovements();
    final saleMovement = movements.firstWhere(
      (row) => row['related_sale_id'] == saleId,
    );
    expect(saleMovement['reference'], 'SPEI-ESHK-2026-001');
    expect(saleMovement['payment_method'], 'TRANSFERENCIA');
  });

  test('purchase order receipts only increase stock as goods physically arrive', () async {
    final supplierId = await store.saveSupplier(name: 'Proveedor de prueba');
    final itemId = await store.saveInventoryItem(
      name: 'Batería de prueba', sku: 'TEST-BATTERY',
      stock: 0, cost: 50, price: 120,
    );
    final purchaseId = await store.createPurchase(
      supplierId: supplierId,
      items: [{'item_id': itemId, 'quantity': 5, 'unit_cost': 50}],
      discount: 50,
      receiveImmediately: false,
      paid: 100,
      paymentMethod: 'TRANSFERENCIA',
    );

    var inventory = await store.inventory(query: 'Batería de prueba');
    expect(inventory.single['stock'], 0);
    var purchase = (await store.purchases()).singleWhere((row) => row['id'] == purchaseId);
    expect(purchase['status'], 'ORDERED');

    final lines = await store.purchaseItems(purchaseId);
    final purchaseItemId = lines.single['id'] as int;
    await store.receivePurchaseItem(purchaseId, purchaseItemId, 2);
    inventory = await store.inventory(query: 'Batería de prueba');
    expect(inventory.single['stock'], 2);
    purchase = (await store.purchases()).singleWhere((row) => row['id'] == purchaseId);
    expect(purchase['status'], 'PARTIAL_RECEIVED');

    await store.receivePurchaseItem(purchaseId, purchaseItemId, 3);
    inventory = await store.inventory(query: 'Batería de prueba');
    expect(inventory.single['stock'], 5);
    purchase = (await store.purchases()).singleWhere((row) => row['id'] == purchaseId);
    expect(purchase['status'], 'RECEIVED');

    await expectLater(
      store.receivePurchaseItem(purchaseId, purchaseItemId, 1),
      throwsA(isA<StateError>()),
    );
    await store.returnPurchaseItem(
      purchaseId: purchaseId, purchaseItemId: purchaseItemId,
      quantity: 1, refundMethod: 'EFECTIVO', reason: 'Primera devolución',
    );
    inventory = await store.inventory(query: 'Batería de prueba');
    expect(inventory.single['stock'], 4);
    var purchaseAfterReturn = (await store.purchases()).singleWhere((row) => row['id'] == purchaseId);
    expect((purchaseAfterReturn['total'] as num).toDouble(), 160);
    await store.returnPurchaseItem(
      purchaseId: purchaseId, purchaseItemId: purchaseItemId,
      quantity: 1, refundMethod: 'EFECTIVO', reason: 'Segunda devolución',
    );
    inventory = await store.inventory(query: 'Batería de prueba');
    expect(inventory.single['stock'], 3);
    final returnedLines = await store.purchaseItems(purchaseId);
    expect((returnedLines.single['returned_quantity'] as num).toDouble(), 2);
    purchaseAfterReturn = (await store.purchases()).singleWhere((row) => row['id'] == purchaseId);
    expect((purchaseAfterReturn['total'] as num).toDouble(), 120);
    final returns = await store.purchaseReturns(purchaseId);
    expect(returns, hasLength(2));
    expect(returns.fold<double>(0, (sum, row) => sum + (row['amount'] as num).toDouble()), 80);
    await store.recordPurchasePayment(
      purchaseId,
      20,
      'EFECTIVO',
      paymentBreakdown: [
        {'method': 'EFECTIVO', 'amount': 10},
        {'method': 'TARJETA', 'amount': 10},
      ],
    );
    purchaseAfterReturn = (await store.purchases()).singleWhere((row) => row['id'] == purchaseId);
    expect((purchaseAfterReturn['paid'] as num).toDouble(), 120);
    expect(purchaseAfterReturn['payment_status'], 'PAGADA');
    final purchasePayments = await store.purchasePayments(purchaseId);
    expect(purchasePayments, hasLength(3));
    expect(purchasePayments.fold<double>(0, (sum, row) => sum + (row['amount'] as num).toDouble()), 120);
  });

  test('quick order customer is kept out of the registered customer directory', () async {
    final orderId = await store.createOrder(
      quickCustomerName: 'Cliente de mostrador',
      quickCustomerWhatsapp: '8991234567',
      serviceName: 'Diagnóstico',
      brand: 'Samsung',
      model: 'A26',
      failure: 'No enciende',
      condition: 'Pantalla íntegra',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
      contactType: 'DIRECT',
      contactPhone: '8991234567',
    );

    final order = await store.order(orderId);
    expect(order, isNotNull);
    expect(order!['client_name'], 'Cliente de mostrador');
    expect(order['client_phone'], '8991234567');

    final clientRows = await store.db.query(
      'clients',
      where: 'name=?',
      whereArgs: ['Cliente de mostrador'],
      limit: 1,
    );
    expect(clientRows, hasLength(1));
    expect(clientRows.single['active'], 0);
    expect(
      await store.clients(query: 'Cliente de mostrador'),
      isEmpty,
    );

    final clientSync = await store.db.query(
      'sync_outbox',
      where: "entity='client' AND entity_id=? AND operation='CREATE'",
      whereArgs: [clientRows.single['id']],
      limit: 1,
    );
    expect(clientSync, hasLength(1));
    final payload = jsonDecode(clientSync.single['payload'] as String) as Map;
    expect(payload['name'], 'Cliente de mostrador');
    expect(payload['active'], 0);

    final orderSync = await store.db.query(
      'sync_outbox',
      where: "entity='service_order' AND entity_id=? AND operation='CREATE'",
      whereArgs: [orderId],
      limit: 1,
    );
    final orderPayload = jsonDecode(orderSync.single['payload'] as String) as Map;
    expect(orderPayload['client_id'], clientRows.single['id']);
  });

  test('preset repair intake starts directly in preauthorized work with total and deposit', () async {
    final clientId = await store.saveClient(name: 'Cliente flujo .0049');
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Cambio de pantalla',
      brand: 'Samsung',
      model: 'A26',
      failure: 'Cristal roto',
      condition: 'Equipo íntegro',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
      labor: 500,
      deposit: 150,
    );

    var order = await store.order(orderId);
    expect(order!['status'], 'EN_REPARACION');
    expect(order['authorization_status'], 'APPROVED');
    expect(order['authorization_method'], 'SERVICIO_PREAUTORIZADO');
    expect((order['total'] as num).toDouble(), 500);
    expect((order['paid'] as num).toDouble(), 150);
    expect((order['deposit'] as num).toDouble(), 150);
    expect((500 - (order['paid'] as num).toDouble()), 350);
    expect(await store.orderPayments(orderId), hasLength(1));

    final createOutbox = await store.db.query(
      'sync_outbox',
      where: "entity='service_order' AND entity_id=? AND operation='CREATE'",
      whereArgs: [orderId],
      limit: 1,
    );
    final createPayload = jsonDecode(createOutbox.single['payload'] as String) as Map;
    expect(createPayload['status'], 'REPARACION');
    expect(createPayload['workflow_status'], 'EN_REPARACION');
    expect(createPayload['authorization_status'], 'APPROVED');

    await store.setOrderOperationalStage(orderId, stage: 'ESPERA_REFACCION');
    order = await store.order(orderId);
    expect(order!['status'], 'EN_REPARACION');
    expect(order['operational_stage'], 'ESPERA_REFACCION');

    await store.setOrderOperationalStage(orderId, stage: 'PRUEBAS');
    order = await store.order(orderId);
    expect(order!['status'], 'EN_REPARACION');
    expect(order['operational_stage'], 'PRUEBAS');

    final deliveryPhoto = File(p.join(Directory.systemTemp.path, 'delivery-$orderId.jpg'));
    await deliveryPhoto.writeAsBytes([1, 2, 3, 4]);
    await store.addEvidence(orderId, deliveryPhoto.path, 'Equipo terminado', category: 'ENTREGA');
    await store.setOrderStatus(orderId, 'LISTO');
    order = await store.order(orderId);
    expect(order!['status'], 'LISTO');
    expect(order['operational_stage'], '');

    // .0059: service delivery is unlocked only after the remaining balance
    // is settled and the workshop warranty is recorded.
    await store.addOrderPayment(orderId, 350, 'EFECTIVO');
    await store.activateOrderWarranty(
      orderId,
      days: 30,
      terms: 'Garantía de prueba del taller',
    );
    order = await store.order(orderId);
    expect((order!['paid'] as num).toDouble(), 500);
    expect(await store.orderWarrantyRecordCount(orderId), 1);

    await store.setOrderStatus(orderId, 'ENTREGADO');
    order = await store.order(orderId);
    expect(order!['status'], 'ENTREGADO');
    expect(jsonDecode(order['evidence_missing_categories'] as String), contains('RECEPCION'));
    expect((order['evidence_locked_at'] as String).isNotEmpty, isTrue);
    await expectLater(
      store.addEvidence(orderId, deliveryPhoto.path, 'Intento posterior', category: 'DAÑO_PREVIO'),
      throwsA(isA<StateError>()),
    );
    final closedEvidence = await store.orderEvidence(orderId);
    expect(closedEvidence, hasLength(1));
    store.setAuthenticatedUser(const AuthUser(id: 2, username: 'technician', displayName: 'Técnico', role: 'TECNICO'));
    await expectLater(
      store.orderEvidence(orderId),
      throwsA(isA<StateError>()),
    );
    store.setAuthenticatedUser(const AuthUser(id: 1, username: 'test-admin', displayName: 'Administrador de pruebas', role: 'ADMIN'));
    await store.deleteOrderEvidence(closedEvidence.single['id'] as int);
    expect(await store.orderEvidence(orderId), isEmpty);
    await store.deleteEvidenceComplianceNotice(orderId);
    order = await store.order(orderId);
    expect((order!['evidence_notice_deleted_at'] as String).isNotEmpty, isTrue);
  });

  test('diagnostic order cannot start repair until authorized service and quote are recorded', () async {
    final clientId = await store.saveClient(name: 'Cliente diagnóstico autorizado');
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Diagnóstico',
      initialStatus: 'DIAGNOSTICO',
      brand: 'Samsung',
      model: 'A26',
      failure: 'No enciende',
      condition: 'Equipo íntegro',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
    );
    await store.saveDiagnosticReport(
      orderId,
      repairable: true,
      findings: 'Falla en circuito de encendido',
      recommendation: 'Reemplazo de componente',
      proposedService: 'Cambio de pantalla',
      labor: 500,
    );
    await store.authorizeOrder(
      orderId,
      authorizedBy: 'Cliente diagnóstico autorizado',
      method: 'WHATSAPP',
    );
    await expectLater(
      store.setOrderStatus(orderId, 'EN_REPARACION'),
      throwsA(isA<StateError>()),
    );

    await store.convertDiagnosticOrder(
      orderId,
      serviceName: 'Cambio de pantalla',
      labor: 500,
      parts: 0,
      discount: 0,
      deposit: 150,
      paymentMethod: 'EFECTIVO',
    );
    final order = await store.order(orderId);
    expect(order!['status'], 'EN_REPARACION');
    expect(order['service_name'], 'Cambio de pantalla');
    expect((order['total'] as num).toDouble(), 500);
    expect((order['paid'] as num).toDouble(), 150);
  });

  test('preset service enters preauthorized repair without a working button', () async {
    final clientId = await store.saveClient(name: 'Cliente servicio preautorizado');
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Cambio de pantalla',
      initialStatus: 'REGISTRADO',
      brand: 'Samsung',
      model: 'A26',
      failure: 'Pantalla rota',
      condition: 'Daño en pantalla',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
      labor: 650,
      deposit: 150,
    );
    final order = await store.order(orderId);
    expect(order!['status'], 'EN_REPARACION');
    expect(order['authorization_status'], 'APPROVED');
    expect(order['authorization_method'], 'SERVICIO_PREAUTORIZADO');
    expect((order['total'] as num).toDouble(), 650);
    expect((order['paid'] as num).toDouble(), 150);
  });

  test('extra finding does not affect total until customer authorizes it', () async {
    final clientId = await store.saveClient(name: 'Cliente falla extra');
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Cambio de pantalla',
      brand: 'Xiaomi',
      model: 'Poco',
      failure: 'Pantalla rota',
      condition: 'Daño frontal',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
      labor: 500,
    );
    final before = await store.order(orderId);
    final findingId = await store.createExtraFinding(
      orderId,
      description: 'Flex de volumen dañado',
      recommendation: 'Reemplazar flex lateral',
      labor: 180,
      parts: 120,
    );
    final pending = await store.order(orderId);
    expect((pending!['total'] as num).toDouble(), (before!['total'] as num).toDouble());
    final findings = await store.extraFindings(orderId);
    expect(findings.single['status'], 'PENDING');
    await store.authorizeExtraFinding(
      findingId,
      authorizedBy: 'Cliente',
      method: 'WHATSAPP',
    );
    final approved = await store.order(orderId);
    expect((approved!['total'] as num).toDouble(), 800);
    expect((approved['labor'] as num).toDouble(), 680);
    expect((approved['parts_total'] as num).toDouble(), 120);
    expect((await store.extraFindings(orderId)).single['status'], 'APPROVED');
  });

  test('repairable diagnostic report stores findings and proposed quote, then waits for authorization', () async {
    final clientId = await store.saveClient(name: 'Cliente diagnóstico reparable');
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Diagnóstico',
      initialStatus: 'DIAGNOSTICO',
      brand: 'Samsung',
      model: 'A26',
      failure: 'No carga',
      condition: 'Equipo íntegro',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
    );
    await store.saveDiagnosticReport(
      orderId,
      repairable: true,
      findings: 'Centro de carga desprendido',
      recommendation: 'Reemplazar centro de carga y revisar flex',
      proposedService: 'Centro de carga',
      labor: 250,
      parts: 180,
    );
    final order = await store.order(orderId);
    final report = await store.latestDiagnosticReport(orderId);
    expect(order!['status'], 'ESPERANDO_AUTORIZACION');
    expect(order['authorization_status'], 'PENDING');
    expect(order['diagnosis'], 'Centro de carga desprendido');
    expect(report!['outcome'], 'REPAIRABLE');
    expect(report['proposed_service'], 'Centro de carga');
    expect((report['quote_total'] as num).toDouble(), 430);
    expect(report['report_status'], 'READY');
  });

  test('non-repairable diagnostic report moves order to NO_REPARABLE for pickup without charging', () async {
    final clientId = await store.saveClient(name: 'Cliente sin reparación');
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Diagnóstico',
      initialStatus: 'DIAGNOSTICO',
      brand: 'Apple',
      model: 'iPhone',
      failure: 'No enciende',
      condition: 'Equipo íntegro',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
    );
    final pickupPhoto = File(p.join(Directory.systemTemp.path, 'pickup-$orderId.jpg'));
    await pickupPhoto.writeAsBytes([1, 2, 3, 4]);
    await store.addEvidence(orderId, pickupPhoto.path, 'Condición de equipo no reparable', category: 'ENTREGA');
    await store.saveDiagnosticReport(
      orderId,
      repairable: false,
      findings: 'Placa con daño severo por líquido',
      recommendation: 'Daño en circuito principal, reparación no viable.',
    );
    final order = await store.order(orderId);
    final listedOrders = await store.orders();
    final listedOrder = listedOrders.firstWhere((item) => item['id'] == orderId);
    final report = await store.latestDiagnosticReport(orderId);
    expect(order!['status'], 'NO_REPARABLE');
    expect(listedOrder['status'], 'NO_REPARABLE');
    expect((order['total'] as num).toDouble(), 0);
    expect((order['paid'] as num).toDouble(), 0);
    expect(report!['outcome'], 'UNREPAIRABLE');
    expect((report['quote_total'] as num).toDouble(), 0);
    await store.setOrderStatus(orderId, 'ENTREGADO');
    expect((await store.order(orderId))!['status'], 'ENTREGADO');
  });

  test('evidence photos preserve their selected category', () async {
    final clientId = await store.saveClient(name: 'Cliente evidencias');
    final orderId = await store.createOrder(
      clientId: clientId,
      brand: 'Samsung',
      model: 'A26',
      failure: 'Pantalla rota',
      condition: 'Daño visible',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
    );
    final file = File("$databasePath.evidence.jpg");
    await file.writeAsBytes([1, 2, 3, 4, 5]);
    addTearDown(() async { if (await file.exists()) await file.delete(); });
    await store.addEvidence(
      orderId,
      file.path,
      'Conector dañado descubierto durante revisión',
      category: 'HALLAZGO_ADICIONAL',
    );
    final evidence = await store.orderEvidence(orderId);
    expect(evidence, hasLength(1));
    expect(evidence.single['category'], 'HALLAZGO_ADICIONAL');
    expect(evidence.single['caption'], 'Conector dañado descubierto durante revisión');
  });

  test('cancelled service order refunds collected money and rejects future payments', () async {
    final clientId = await store.saveClient(name: 'Cliente de prueba');
    final orderId = await store.createOrder(
      clientId: clientId, brand: 'Samsung', model: 'A26',
      failure: 'No enciende', condition: 'Pantalla intacta',
      accessories: 'Equipo solamente', technician: 'Técnico de prueba',
      labor: 350, deposit: 100,
    );
    await store.cancelOrder(
      orderId, refundMethod: 'TRANSFERENCIA',
      reason: 'Cliente desistió del servicio',
    );

    final order = await store.order(orderId);
    expect(order!['status'], 'CANCELADO');
    expect((order['paid'] as num).toDouble(), 0);
    expect((order['refunded_total'] as num).toDouble(), 100);
    final refunds = await store.orderRefunds(orderId);
    expect(refunds, hasLength(1));
    expect(refunds.single['method'], 'TRANSFERENCIA');
    final cash = await store.cashSummary();
    expect(cash['balance'], 100);
    expect(cash['digital_balance'], -100);
    expect(
      () => store.addOrderPayment(orderId, 10, 'EFECTIVO'),
      throwsA(isA<StateError>()),
    );
  });

  test('repair parts require customer authorization and consumed stock is not restored on cancellation', () async {
    final clientId = await store.saveClient(name: 'Cliente autorización');
    final itemId = await store.saveInventoryItem(
      name: 'Centro de carga',
      sku: 'TEST-CHARGE',
      stock: 2,
      cost: 30,
      price: 90,
    );
    final orderId = await store.createOrder(
      clientId: clientId,
      brand: 'Motorola',
      model: 'G54',
      failure: 'No carga',
      condition: 'Equipo íntegro',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
      labor: 150,
    );

    await expectLater(
      store.addOrderPart(orderId, itemId, 1),
      throwsA(isA<StateError>()),
    );
    var inventory = await store.inventory(query: 'TEST-CHARGE');
    expect(inventory.single['stock'], 2);

    await store.saveDiagnosticReport(
      orderId,
      repairable: true,
      findings: 'Centro de carga dañado',
      recommendation: 'Sustituir centro de carga',
      proposedService: 'Reparación de centro de carga',
      labor: 150,
    );
    await store.authorizeOrder(
      orderId,
      authorizedBy: 'Cliente autorización',
      method: 'WHATSAPP',
      note: 'Presupuesto aprobado',
    );
    await store.convertDiagnosticOrder(
      orderId,
      serviceName: 'Reparación de centro de carga',
      labor: 150,
      parts: 0,
      discount: 0,
      deposit: 0,
      paymentMethod: 'EFECTIVO',
    );
    await store.addOrderPart(orderId, itemId, 1);

    inventory = await store.inventory(query: 'TEST-CHARGE');
    expect(inventory.single['stock'], 1);
    var order = await store.order(orderId);
    expect((order!['parts_total'] as num).toDouble(), 0);
    expect((order['total'] as num).toDouble(), 150);
    var assignedParts = await store.orderParts(orderId);
    expect(assignedParts, hasLength(1));

    await store.removeOrderPart(orderId, assignedParts.single['id'] as int);
    inventory = await store.inventory(query: 'TEST-CHARGE');
    expect(inventory.single['stock'], 2);
    order = await store.order(orderId);
    expect((order!['parts_total'] as num).toDouble(), 0);
    expect((order['total'] as num).toDouble(), 150);
    expect(await store.orderParts(orderId), isEmpty);

    await store.addOrderPart(orderId, itemId, 1);
    await expectLater(
      store.addOrderPart(orderId, itemId, 2),
      throwsA(isA<StateError>()),
    );
    inventory = await store.inventory(query: 'TEST-CHARGE');
    expect(inventory.single['stock'], 1);

    await store.addOrderPayment(
      orderId,
      100,
      'EFECTIVO',
      paymentBreakdown: [
        {'method': 'EFECTIVO', 'amount': 60},
        {'method': 'TRANSFERENCIA', 'amount': 40},
      ],
    );
    final orderPayments = await store.orderPayments(orderId);
    expect(orderPayments, hasLength(2));
    await store.cancelOrder(
      orderId,
      refundMethod: 'EFECTIVO',
      reason: 'El cliente decidió no continuar',
    );
    inventory = await store.inventory(query: 'TEST-CHARGE');
    expect(inventory.single['stock'], 1);
    order = await store.order(orderId);
    expect(order!['status'], 'CANCELADO');
    expect((order['paid'] as num).toDouble(), 0);
    expect((order['refunded_total'] as num).toDouble(), 100);
    final refunds = await store.orderRefunds(orderId);
    expect(refunds, hasLength(1));
    expect(refunds.single['amount'], 100);
  });

  test('customer history cannot be deleted and closed order diagnosis cannot be edited', () async {
    final clientId = await store.saveClient(name: 'Cliente con historial');
    final orderId = await store.createOrder(
      clientId: clientId,
      brand: 'Xiaomi', model: 'POCO F6', failure: 'No carga',
      condition: 'Sin golpes', accessories: 'Equipo solamente',
      technician: 'Técnico', labor: 200,
    );
    await store.cancelOrder(
      orderId, refundMethod: 'EFECTIVO', reason: 'Prueba de cierre',
    );
    await expectLater(
      store.updateDiagnosis(orderId, 'Editar después de cancelar', ''),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      store.deleteClient(clientId),
      throwsA(isA<StateError>()),
    );
    final clients = await store.clients(query: 'Cliente con historial');
    expect(clients, hasLength(1));
  });


  test('first-run setup stores a salted hash for the six-digit PIN', () async {
    final auth = AuthService(store.db);
    expect(await auth.needsInitialSetup(), isTrue);
    await auth.createInitialAdmin(
      username: 'admin',
      displayName: 'Administrador principal',
      password: '123456',
    );
    expect(await auth.needsInitialSetup(), isFalse);
    final rows = await store.db.query(
      'users',
      columns: ['password_salt', 'password_hash'],
      where: 'username=?',
      whereArgs: ['admin'],
      limit: 1,
    );
    expect(rows, hasLength(1));
    expect(rows.single['password_salt'], isNotEmpty);
    expect(rows.single['password_hash'], isNot('123456'));
    expect((rows.single['password_hash'] as String).length, greaterThan(40));
    await expectLater(
      auth.createInitialAdmin(
        username: 'admin',
        displayName: 'Segundo intento',
        password: '654321',
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('role permissions are enforced at the data layer', () async {
    store.setAuthenticatedUser(const AuthUser(
      id: 2, username: 'tecnico', displayName: 'Técnico', role: 'TECNICO',
    ));
    expect(await store.clients(), isA<List<Map<String, Object?>>>());
    expect(await store.inventory(), isA<List<Map<String, Object?>>>());
    final clientId = await store.saveClient(name: 'Cliente técnico');
    await expectLater(
      store.createOrder(
        clientId: clientId,
        brand: 'Samsung',
        model: 'A26',
        failure: 'No carga',
        condition: 'Sin golpes',
        accessories: 'Equipo',
        technician: 'Técnico',
        labor: 300,
        deposit: 100,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      store.saveInventoryItem(name: 'No autorizado', stock: 1),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      store.cashSummary(),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      store.createSaleCart(
        items: [{'description': 'Servicio', 'quantity': 1, 'unit_price': 100}],
        paymentMethod: 'EFECTIVO',
      ),
      throwsA(isA<StateError>()),
    );
  });


  test('business profile settings are saved atomically and can be read for tickets', () async {
    await store.saveSettings({
      'shop_name': 'Computech',
      'business.phone': '899 123 4567',
      'business.whatsapp': '899 765 4321',
      'business.facebook': 'facebook.com/computech',
      'business.address': 'Zona Centro, Reynosa, Tamaulipas',
      'default_warranty_days': '30',
    });

    expect(await store.setting('shop_name'), 'Computech');
    expect(await store.setting('business.phone'), '899 123 4567');
    expect(await store.setting('business.whatsapp'), '899 765 4321');
    expect(await store.setting('business.facebook'), 'facebook.com/computech');
    expect(await store.setting('business.address'), 'Zona Centro, Reynosa, Tamaulipas');
    expect(await store.setting('warranty.types', fallback: '[]'), '[]');
  });

  test('global search finds real clients and inventory items without exposing demo data', () async {
    await store.saveClient(
      name: 'Nadia Global Search',
      phone: '8991234567',
      whatsapp: '8991234567',
    );
    await store.saveInventoryItem(
      name: 'Batería Global Search',
      sku: 'ESH-GLOBAL-2026',
      barcode: '7501234567890',
      stock: 8,
      minStock: 2,
      cost: 100,
      price: 180,
    );

    final clientResults = await store.globalSearch('Nadia Global');
    expect(
      clientResults.any((row) =>
        row['type'] == 'CLIENTE' && row['title'] == 'Nadia Global Search'),
      isTrue,
    );

    final productResults = await store.globalSearch('ESH-GLOBAL-2026');
    expect(
      productResults.any((row) =>
        row['type'] == 'PRODUCTO' && row['title'] == 'Batería Global Search'),
      isTrue,
    );

    final deviceClientId = await store.saveClient(
      name: 'Cliente Equipo A26',
      phone: '8997654321',
    );
    await store.db.insert('devices', {
      'client_id': deviceClientId,
      'brand': 'Samsung',
      'model': 'Galaxy A26 5G',
      'color': 'Negro',
      'imei': '359111111111111',
      'serial': 'A26-TEST-001',
      'created_at': DateTime.now().toIso8601String(),
    });

    final deviceResults = await store.globalSearch('A26');
    expect(
      deviceResults.any((row) =>
        row['type'] == 'EQUIPO' &&
        row['title'] == 'Samsung Galaxy A26 5G'),
      isTrue,
    );

    final barcodeResults = await store.globalSearch('7501234567890');
    expect(
      barcodeResults.any((row) =>
        row['type'] == 'PRODUCTO' && row['title'] == 'Batería Global Search'),
      isTrue,
    );

    final scannedProduct = await store.inventoryItemByCode('7501234567890');
    expect(scannedProduct?['name'], 'Batería Global Search');

    final skuProduct = await store.inventoryItemByCode('ESH-GLOBAL-2026');
    expect(skuProduct?['name'], 'Batería Global Search');

    await store.saveSetting('pos.accept_usd_cash', '1');
    await store.saveSetting('pos.usd_exchange_rate', '17.5000');
    expect(await store.setting('pos.accept_usd_cash'), '1');
    expect(await store.setting('pos.usd_exchange_rate'), '17.5000');

    final demoResults = await store.globalSearch('Cliente de demostración');
    expect(demoResults.any((row) => row['type'] == 'CLIENTE'), isFalse);
  });

  test('operational notifications are persisted, permission-filtered and markable as read', () async {
    final itemId = await store.saveInventoryItem(
      name: 'Refacción con stock crítico',
      sku: 'TEST-LOW-STOCK',
      stock: 1,
      minStock: 3,
      cost: 50,
      price: 100,
    );

    await store.refreshOperationalNotifications();
    final unread = await store.notifications(unreadOnly: true);
    final alert = unread.where((row) =>
      row['type'] == 'LOW_STOCK' && row['target_id'] == itemId);
    expect(alert, hasLength(1));

    await store.markNotificationRead(alert.single['id'] as int);
    final unreadAfter = await store.notifications(unreadOnly: true);
    expect(
      unreadAfter.any((row) =>
        row['type'] == 'LOW_STOCK' && row['target_id'] == itemId),
      isFalse,
    );

    final allActive = await store.notifications();
    expect(
      allActive.any((row) =>
        row['type'] == 'LOW_STOCK' && row['target_id'] == itemId),
      isTrue,
    );
  });


  test('inventory price changes require a reason and retain actor and before/after values', () async {
    final itemId = await store.saveInventoryItem(
      name: 'Cable con historial de precio',
      sku: 'PRICE-HISTORY-01',
      stock: 4,
      cost: 100,
      price: 150,
    );

    await expectLater(
      store.saveInventoryItem(
        id: itemId,
        name: 'Cable con historial de precio',
        sku: 'PRICE-HISTORY-01',
        stock: 4,
        cost: 100,
        price: 165,
      ),
      throwsArgumentError,
    );
    expect(await store.inventoryPriceHistory(itemId), isEmpty);

    await store.saveInventoryItem(
      id: itemId,
      name: 'Cable con historial de precio',
      sku: 'PRICE-HISTORY-01',
      stock: 4,
      cost: 100,
      price: 165,
      priceChangeReason: 'Nuevo costo del proveedor',
    );

    final history = await store.inventoryPriceHistory(itemId);
    expect(history, hasLength(1));
    expect((history.single['old_price'] as num).toDouble(), 150);
    expect((history.single['new_price'] as num).toDouble(), 165);
    expect(history.single['changed_by'], 1);
    expect(history.single['reason'], 'Nuevo costo del proveedor');
  });


  test('saving order evidence persists the file, audit, and binary-transfer outbox atomically', () async {
    final clientId = await store.saveClient(name: 'Cliente evidencia');
    final orderId = await store.createOrder(
      clientId: clientId,
      brand: 'Samsung',
      model: 'Galaxy A26',
      failure: 'Pantalla dañada',
      condition: 'Cristal roto',
      accessories: 'Equipo solamente',
      technician: 'Técnico de prueba',
    );
    final directory = await Directory.systemTemp.createTemp('eshok-evidence-test-');
    final photo = File(p.join(directory.path, 'evidence.jpg'));
    await photo.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);

    try {
      await store.addEvidence(orderId, photo.path, 'Estado al recibir');

      final evidences = await store.orderEvidence(orderId);
      expect(evidences, hasLength(1));
      expect(evidences.single['file_path'], photo.path);
      expect(evidences.single['caption'], 'Estado al recibir');

      final evidenceId = evidences.single['id'] as int;
      final audit = await store.db.query(
        'audit_log',
        where: "entity='evidence' AND entity_id=?",
        whereArgs: [evidenceId],
      );
      expect(audit, hasLength(1));

      final outbox = await store.db.query(
        'sync_outbox',
        where: "entity='evidence' AND entity_id=?",
        whereArgs: [evidenceId],
      );
      expect(outbox, hasLength(1));
      expect(outbox.single['sync_state'], 'LOCAL_ONLY');
      final payload = jsonDecode(outbox.single['payload'] as String) as Map;
      expect(payload['order_id'], orderId);
      expect(payload['_lectura_evidence_transfer_version'], 1);

      final orderOutbox = await store.db.query(
        'sync_outbox',
        where: "entity='service_order' AND entity_id=?",
        whereArgs: [orderId],
      );
      expect(orderOutbox, isNotEmpty);
    } finally {
      await directory.delete(recursive: true);
    }
  });


 
  test('pending extra repair must be authorized or rejected before marking order ready', () async {
    final clientId = await store.saveClient(name: 'Cliente extra pendiente');
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Cambio de batería',
      brand: 'Motorola',
      model: 'G',
      failure: 'Batería dañada',
      condition: 'Equipo íntegro',
      accessories: 'Equipo solamente',
      technician: 'Técnico',
      labor: 450,
    );
    final findingId = await store.createExtraFinding(
      orderId,
      description: 'Marco deformado',
      recommendation: 'Sustituir marco',
      labor: 100,
      parts: 150,
    );
    final deliveryPhoto = File(p.join(Directory.systemTemp.path, 'delivery-extra-$orderId.jpg'));
    await deliveryPhoto.writeAsBytes([1, 2, 3, 4]);
    await store.addEvidence(orderId, deliveryPhoto.path, 'Equipo terminado', category: 'ENTREGA');
    await expectLater(
      store.setOrderStatus(orderId, 'LISTO'),
      throwsA(isA<StateError>()),
    );
    await store.rejectExtraFinding(findingId, reason: 'Cliente no acepta el costo');
    expect((await store.extraFindings(orderId)).single['status'], 'REJECTED');
    await store.setOrderStatus(orderId, 'LISTO');
    expect((await store.order(orderId))!['status'], 'LISTO');
  });


  test('service order snapshots a configured warranty type instead of a fixed service duration', () async {
    final clientId = await store.saveClient(name: 'Cliente garantía tipo');
    final warrantyType = <String, Object?>{
      'id': 'wty_standard_30',
      'name': 'Garantía estándar',
      'days': 30,
      'coverage': 'Falla de la pieza instalada y mano de obra.',
      'claim_process': 'Presentar ticket y llevar el equipo al taller para revisión.',
      'resolution': 'El taller repara o sustituye la pieza según diagnóstico.',
      'conditions': 'No cubre golpes, humedad ni manipulación externa.',
    };
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Cambio de pantalla',
      brand: 'Samsung',
      model: 'Galaxy A26',
      failure: 'Pantalla dañada',
      condition: 'Cristal roto',
      accessories: 'Equipo solamente',
      technician: 'Técnico de prueba',
      labor: 650,
      warrantyType: warrantyType,
    );

    final order = await store.order(orderId);
    expect(order?['warranty_type_id'], 'wty_standard_30');
    expect(order?['warranty_type_name'], 'Garantía estándar');
    expect(order?['warranty_days'], 30);
    expect(order?['warranty_coverage'], contains('pieza instalada'));
    expect(order?['warranty_claim_process'], contains('ticket'));
    expect(order?['warranty_resolution'], contains('sustituye'));
    expect(order?['warranty_conditions'], contains('humedad'));
  });

  test('permanent order deletion restores consumed inventory, removes evidence files and queues multisucursal tombstone', () async {
    final clientId = await store.saveClient(name: 'Cliente para eliminar expediente');
    final itemId = await store.saveInventoryItem(
      name: 'Pantalla usada en expediente',
      sku: 'DELETE-ORDER-PART',
      stock: 4,
      cost: 120,
      price: 250,
    );
    final orderId = await store.createOrder(
      clientId: clientId,
      serviceName: 'Cambio de pantalla',
      brand: 'Samsung',
      model: 'Galaxy A26',
      failure: 'Pantalla dañada',
      condition: 'Cristal roto',
      accessories: 'Equipo solamente',
      technician: 'Técnico de prueba',
      labor: 650,
    );
    await store.addOrderPayment(orderId, 100, 'EFECTIVO');
    final cashBefore = await store.db.query(
      'cash_movements',
      columns: ['id'],
      where: 'related_order_id=?',
      whereArgs: [orderId],
    );
    expect(cashBefore, hasLength(1));
    await store.addOrderPart(orderId, itemId, 2);
    final directory = await Directory.systemTemp.createTemp('eshok-delete-order-');
    final evidence = File(p.join(directory.path, 'before.jpg'));
    await evidence.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);
    await store.addEvidence(orderId, evidence.path, 'Condición de ingreso');

    final reduced = await store.inventory(query: 'Pantalla usada en expediente');
    expect((reduced.single['stock'] as num).toDouble(), 2);

    await store.deleteOrderPermanently(orderId);

    expect(await store.order(orderId), isNull);
    final restored = await store.inventory(query: 'Pantalla usada en expediente');
    expect((restored.single['stock'] as num).toDouble(), 4);
    final inventoryHistory = await store.db.query(
      'inventory_movements',
      where: 'item_id=?',
      whereArgs: [itemId],
    );
    expect(inventoryHistory, isNotEmpty);
    expect(inventoryHistory.every((movement) => movement['related_order_id'] == null), isTrue);
    expect(await evidence.exists(), isFalse);
    final preservedCash = await store.db.query(
      'cash_movements',
      where: 'id=?',
      whereArgs: [cashBefore.single['id']],
    );
    expect(preservedCash, hasLength(1));
    expect(preservedCash.single['related_order_id'], isNull);
    final tombstone = await store.db.query(
      'sync_outbox',
      where: "entity='service_order' AND entity_id=? AND operation='DELETE'",
      whereArgs: [orderId],
    );
    expect(tombstone, hasLength(1));
    final audit = await store.db.query(
      'audit_log',
      where: "entity='service_order' AND entity_id=? AND action='ADMIN_DELETE'",
      whereArgs: [orderId],
    );
    expect(audit, hasLength(1));
    await directory.delete(recursive: true);
  });



  test('administrator PIN can be verified independently for destructive actions', () async {
    final auth = AuthService(store.db);
    await auth.createInitialAdmin(
      username: 'pin-admin-test',
      displayName: 'Administrador PIN',
      password: '123456',
    );
    expect(await auth.verifyAdministratorPin('123456'), isTrue);
  });


  test('bulk inventory import creates shared spare parts and skips duplicate codes', () async {
    final first = await store.bulkImportInventoryItems([
      {
        'sku': 'IMPORT-001',
        'barcode': '750000000099',
        'name': 'Pantalla OLED Samsung A15',
        'category': 'Refacciones',
        'stock': 3,
        'min_stock': 1,
        'cost': 350,
        'price': 650,
        'location': 'Vitrina A',
      },
    ]);
    expect(first['imported'], 1);
    final item = await store.inventoryItemByCode('750000000099');
    expect(item, isNotNull);
    expect(item!['category'], 'Refacciones');
    expect((item['stock'] as num).toDouble(), 3);
    final second = await store.bulkImportInventoryItems([
      {
        'sku': 'IMPORT-001',
        'barcode': '750000000099',
        'name': 'Pantalla OLED Samsung A15 duplicada',
        'category': 'Refacciones',
        'stock': 99,
        'min_stock': 0,
        'cost': 1,
        'price': 1,
        'location': '',
      },
    ]);
    expect(second['imported'], 0);
    expect(second['duplicates'], 1);
    final unchanged = await store.inventoryItemByCode('IMPORT-001');
    expect((unchanged!['stock'] as num).toDouble(), 3);
    final movements = await store.db.query(
      'inventory_movements',
      where: 'item_id=?',
      whereArgs: [item['id']],
    );
    expect(movements, hasLength(1));
  });


}
