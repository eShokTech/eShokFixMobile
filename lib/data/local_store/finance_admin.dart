part of '../local_store.dart';

extension LocalStoreFinanceAdminOperations on LocalStore {
  Future<Map<String, double>> cashSummary() async {
    requirePermission('cash.view');
    
    

    const period = "created_at > COALESCE((SELECT MAX(closed_at) FROM cash_cuts),'0000-01-01')";
    final cashRows = await db.rawQuery('''SELECT
      COALESCE(SUM(CASE WHEN movement_type='IN' THEN amount ELSE -amount END),0) balance,
      COALESCE(SUM(CASE WHEN movement_type='IN' THEN amount ELSE 0 END),0) income,
      COALESCE(SUM(CASE WHEN movement_type='OUT' THEN amount ELSE 0 END),0) expense
      FROM cash_movements WHERE $period AND payment_method='EFECTIVO' ''');
    final electronicRows = await db.rawQuery('''SELECT
      COALESCE(SUM(CASE WHEN movement_type='IN' THEN amount ELSE -amount END),0) balance,
      COALESCE(SUM(CASE WHEN movement_type='IN' THEN amount ELSE 0 END),0) income,
      COALESCE(SUM(CASE WHEN movement_type='OUT' THEN amount ELSE 0 END),0) expense
      FROM cash_movements WHERE $period AND payment_method!='EFECTIVO' ''');
    final periodRows = await db.rawQuery(
      "SELECT MAX(closed_at) closed_at FROM cash_cuts",
    );
    final lastClosed = periodRows.first['closed_at']?.toString() ?? '0000-01-01';
    final orderOperations = await db.rawQuery("""
      SELECT o.id, o.total, o.labor, o.parts_total, o.refunded_total,
        COALESCE((SELECT SUM(op.quantity * op.unit_cost) FROM order_parts op WHERE op.order_id=o.id),0)
        + COALESCE((SELECT SUM(ep.quantity * ep.unit_cost) FROM order_external_parts ep WHERE ep.order_id=o.id),0) parts_cost,
        COALESCE(SUM(CASE WHEN cm.movement_type='IN' THEN cm.amount ELSE -cm.amount END),0) collected
      FROM service_orders o JOIN cash_movements cm ON cm.related_order_id=o.id
      WHERE cm.created_at>? AND o.status!='CANCELADO' AND COALESCE(o.is_demo,0)=0
      GROUP BY o.id
    """, [lastClosed]);
    var laborRevenue = 0.0;
    var partsRevenue = 0.0;
    var partsCost = 0.0;
    var workshopProfit = 0.0;
    for (final operation in orderOperations) {
      final total = ((operation['total'] as num?)?.toDouble() ?? 0)
          - ((operation['refunded_total'] as num?)?.toDouble() ?? 0);
      if (total <= 0) continue;
      final fraction = (((operation['collected'] as num).toDouble()) / total)
          .clamp(0.0, 1.0).toDouble();
      final labor = (operation['labor'] as num).toDouble() * fraction;
      final parts = (operation['parts_total'] as num).toDouble() * fraction;
      final cost = (operation['parts_cost'] as num).toDouble() * fraction;
      laborRevenue += labor;
      partsRevenue += parts;
      partsCost += cost;
      workshopProfit += ((operation['collected'] as num).toDouble()) - cost;
    }
    final posOperations = await db.rawQuery("""
      SELECT s.id, s.total, s.refunded_total,
        COALESCE((SELECT SUM((si.quantity-COALESCE(si.returned_quantity,0))*COALESCE(si.unit_cost,0))
          FROM sale_items si WHERE si.sale_id=s.id),0) item_cost,
        COALESCE(SUM(CASE WHEN cm.movement_type='IN' THEN cm.amount ELSE -cm.amount END),0) collected
      FROM sales s JOIN cash_movements cm ON cm.related_sale_id=s.id
      WHERE cm.created_at>? AND s.status!='VOID'
      GROUP BY s.id
    """, [lastClosed]);
    var posCost = 0.0;
    var posProfit = 0.0;
    for (final operation in posOperations) {
      final total = ((operation['total'] as num).toDouble())
          - ((operation['refunded_total'] as num?)?.toDouble() ?? 0);
      if (total <= 0) continue;
      final fraction = (((operation['collected'] as num).toDouble()) / total)
          .clamp(0.0, 1.0).toDouble();
      final cost = (operation['item_cost'] as num).toDouble() * fraction;
      posCost += cost;
      posProfit += (operation['collected'] as num).toDouble() - cost;
    }
    final partsProfit = partsRevenue - partsCost;
    final grossProfit = workshopProfit + posProfit;
    return {
      'labor_revenue': laborRevenue,
      'parts_revenue': partsRevenue,
      'parts_cost': partsCost,
      'parts_profit': partsProfit,
      'pos_cost': posCost,
      'pos_profit': posProfit,
      'gross_profit': grossProfit,
      'balance': (cashRows.first['balance'] as num).toDouble(),
      'income': (cashRows.first['income'] as num).toDouble(),
      'expense': (cashRows.first['expense'] as num).toDouble(),
      'digital_balance': (electronicRows.first['balance'] as num).toDouble(),
      'digital_income': (electronicRows.first['income'] as num).toDouble(),
      'digital_expense': (electronicRows.first['expense'] as num).toDouble(),
    };
  }
  Future<void> addCashMovement({ 
    required bool income,
    required double amount,
    required String concept,
    String reference = '',
    String paymentMethod = 'EFECTIVO',
  }) async {
    requirePermission('cash.manage');
    

    if (!amount.isFinite || amount <= 0) throw ArgumentError('El importe debe ser mayor a cero y válido.');
    if (concept.trim().isEmpty) throw ArgumentError('El concepto es obligatorio.');
    final normalizedMethod = paymentMethod.trim().toUpperCase();
    if (!FinancialRules.paymentMethods.contains(normalizedMethod)) throw ArgumentError('Medio de pago no válido.');
    final normalizedAmount = FinancialRules.money(amount);
    final now = _now();
    final id = await db.insert('cash_movements', {
      'movement_type': income ? 'IN' : 'OUT',
      'amount': normalizedAmount,
      'concept': concept.trim(),
      'reference': reference.trim(),
      'payment_method': normalizedMethod,
      'created_at': now,
    });
    await _audit('cash_movement', id, income ? 'IN' : 'OUT', '$normalizedAmount · ${concept.trim()} · $normalizedMethod');
    await _outbox('cash_movement', id, 'CREATE', {
      'amount': normalizedAmount, 'type': income ? 'IN' : 'OUT',
      'concept': concept.trim(), 'payment_method': normalizedMethod,
    });
  }
  Future<void> closeCashCut(double counted, String notes) async {
    requirePermission('cash.manage');
    
    

    if (!counted.isFinite || counted < 0) throw ArgumentError('El efectivo contado debe ser un importe válido no negativo.');
    final now = _now();
    await db.transaction((tx) async {
      final latest = await tx.rawQuery("SELECT MAX(closed_at) closed_at FROM cash_cuts");
      final lastClosed = latest.first['closed_at'] as String? ?? '0000-01-01';
      final rows = await tx.rawQuery('''SELECT
        COALESCE(SUM(CASE WHEN movement_type='IN' THEN amount ELSE -amount END),0) balance
        FROM cash_movements
        WHERE created_at > ? AND payment_method='EFECTIVO' ''', [lastClosed]);
      final expected = (rows.first['balance'] as num).toDouble();
      final difference = counted - expected;
      final id = await tx.insert('cash_cuts', {
        'opened_at': lastClosed, 'closed_at': now,
        'expected': expected, 'counted': counted,
        'difference': difference, 'notes': notes.trim(),
      });
      await tx.insert('audit_log', {
        'entity': 'cash_cut', 'entity_id': id, 'action': 'CLOSE',
        'detail': 'Esperado $expected · contado $counted', 'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'cash_cut', 'entity_id': id, 'operation': 'CREATE',
        'payload': jsonEncode({'expected': expected, 'counted': counted, 'difference': difference}),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }
  Future<List<Map<String, Object?>>> cashMovements() {
    requirePermission('cash.view'); return db.query('cash_movements', orderBy: 'id DESC', limit: 100); }
  Future<List<Map<String, Object?>>> cashCuts() {
    requirePermission('cash.view'); return db.query('cash_cuts', orderBy: 'id DESC', limit: 30); }
  Future<List<Map<String, Object?>>> warranties() async {
    requirePermission('warranties.view');
    final now = _now();
    await db.delete('deleted_order_history', where: 'purge_at<=?', whereArgs: [now]);
    return db.rawQuery('''
      SELECT
        w.id, w.order_id,
        COALESCE(NULLIF(w.starts_at,''), o.received_at) AS starts_at,
        CASE
          WHEN COALESCE(o.warranty_days,w.days,0)>0
            THEN datetime(COALESCE(NULLIF(w.starts_at,''),o.received_at),
              '+' || COALESCE(o.warranty_days,w.days) || ' days')
          ELSE w.ends_at
        END AS ends_at,
        COALESCE(o.warranty_days,w.days,0) AS days,
        COALESCE(NULLIF(w.terms,''),'Garantía conforme a las condiciones registradas en el expediente.') AS terms,
        CASE
          WHEN COALESCE(o.warranty_days,w.days,0)<=0 THEN 'SIN_GARANTIA'
          WHEN date(datetime(COALESCE(NULLIF(w.starts_at,''),o.received_at),
              '+' || COALESCE(o.warranty_days,w.days) || ' days')) >= date(?) THEN 'VIGENTE'
          ELSE 'VENCIDA'
        END AS status,
        COALESCE(NULLIF(w.type_id,''),o.warranty_type_id,'') AS type_id,
        COALESCE(NULLIF(w.type_name,''),o.warranty_type_name,'') AS type_name,
        COALESCE(NULLIF(w.coverage,''),o.warranty_coverage,'') AS coverage,
        COALESCE(NULLIF(w.claim_process,''),o.warranty_claim_process,'') AS claim_process,
        COALESCE(NULLIF(w.resolution,''),o.warranty_resolution,'') AS resolution,
        COALESCE(NULLIF(w.conditions,''),o.warranty_conditions,'') AS conditions,
        o.folio, c.name client_name, d.brand, d.model,
        0 AS was_order_deleted, '' AS deleted_at
      FROM warranties w
      JOIN service_orders o ON o.id=w.order_id
      JOIN clients c ON c.id=o.client_id
      LEFT JOIN devices d ON d.id=o.device_id
      UNION ALL
      SELECT
        -o.id AS id, o.id AS order_id, o.received_at AS starts_at,
        datetime(o.received_at, '+' || o.warranty_days || ' days') AS ends_at,
        o.warranty_days AS days,
        'Garantía conforme a las condiciones registradas en el expediente.' AS terms,
        CASE WHEN date(datetime(o.received_at, '+' || o.warranty_days || ' days')) >= date(?)
          THEN 'VIGENTE' ELSE 'VENCIDA' END AS status,
        COALESCE(o.warranty_type_id,'') AS type_id,
        COALESCE(o.warranty_type_name,'') AS type_name,
        COALESCE(o.warranty_coverage,'') AS coverage,
        COALESCE(o.warranty_claim_process,'') AS claim_process,
        COALESCE(o.warranty_resolution,'') AS resolution,
        COALESCE(o.warranty_conditions,'') AS conditions,
        o.folio, c.name client_name, d.brand, d.model,
        0 AS was_order_deleted, '' AS deleted_at
      FROM service_orders o
      JOIN clients c ON c.id=o.client_id
      LEFT JOIN devices d ON d.id=o.device_id
      WHERE COALESCE(o.warranty_days,0)>0
        AND COALESCE(o.is_demo,0)=0
        AND NOT EXISTS (SELECT 1 FROM warranties existing WHERE existing.order_id=o.id)
      UNION ALL
      SELECT h.id, h.original_order_id AS order_id, h.warranty_starts_at AS starts_at,
        h.warranty_ends_at AS ends_at, h.warranty_days AS days, h.warranty_terms AS terms,
        CASE WHEN h.warranty_days>0 AND date(h.warranty_ends_at)>=date(?)
          THEN 'VIGENTE' WHEN h.warranty_days>0 THEN 'VENCIDA' ELSE 'SIN_GARANTIA' END AS status,
        '' AS type_id, h.warranty_type_name AS type_name, h.warranty_coverage AS coverage,
        h.warranty_claim_process AS claim_process, h.warranty_resolution AS resolution,
        h.warranty_conditions AS conditions, h.folio, h.client_name, h.brand, h.model,
        1 AS was_order_deleted, h.deleted_at
      FROM deleted_order_history h WHERE h.purge_at>?
      ORDER BY id DESC
    ''', [now, now, now, now]);
  }
  Future<List<Map<String, Object?>>> reportTechnicianSummary() async {
    if (!(canAccess('reports.orders.view') || canAccess('reports.view') || canAccess('reports.overview.view'))) {
      throw StateError('No tienes permiso para consultar actividad por responsable.');
    }
    return db.rawQuery("""
      SELECT COALESCE(NULLIF(TRIM(technician), ''), 'Sin responsable') AS technician,
             COUNT(*) AS orders_count,
             COALESCE(SUM(total), 0) AS orders_total,
             COALESCE(SUM(paid), 0) AS collected_total
      FROM service_orders
      WHERE status != 'CANCELADO'
      GROUP BY COALESCE(NULLIF(TRIM(technician), ''), 'Sin responsable')
      ORDER BY orders_count DESC, technician COLLATE NOCASE
    """);
  }

  Future<Map<String, double>> reportTotals() async {
    final canOverview = canAccess('reports.overview.view') || canAccess('reports.view');
    final canOrders = canAccess('reports.orders.view') || canOverview;
    final canSales = canAccess('reports.sales.view') || canOverview;
    final canFinance = canAccess('reports.finance.view') || canOverview;
    final canInventory = canAccess('reports.inventory.view') || canOverview;
    final canCustomers = canAccess('reports.customers.view') || canOverview;
    if (!(canOrders || canSales || canFinance || canInventory || canCustomers)) {
      throw StateError('No tienes acceso a ningún apartado de reportes.');
    }
    final result = <String, double>{
      'orders_total': 0, 'orders_paid': 0, 'orders_count': 0,
      'sales_total': 0, 'sales_count': 0,
      'labor_revenue': 0, 'parts_revenue': 0, 'parts_cost': 0,
      'parts_profit': 0, 'gross_profit': 0, 'pos_cost': 0, 'pos_profit': 0,
      'cash_balance': 0, 'digital_balance': 0,
      'inventory_items': 0, 'inventory_low_stock': 0,
      'clients_count': 0, 'warranties_count': 0, 'warranties_active': 0,
    };
    if (canOrders || canFinance) {
      final orders = await db.rawQuery("SELECT COALESCE(SUM(total),0) total, COALESCE(SUM(paid),0) paid, COUNT(*) count FROM service_orders WHERE status!='CANCELADO'");
      if (canOrders) {
        result['orders_total'] = (orders.first['total'] as num).toDouble();
        result['orders_count'] = (orders.first['count'] as num).toDouble();
      }
      if (canFinance) {
        result['orders_paid'] = (orders.first['paid'] as num).toDouble();
        final orderMargins = await db.rawQuery("""
          SELECT
            COALESCE(SUM(o.labor),0) labor_revenue,
            COALESCE(SUM(o.parts_total),0) parts_revenue,
            COALESCE(SUM((SELECT COALESCE(SUM(op.quantity * op.unit_cost),0)
              FROM order_parts op WHERE op.order_id=o.id)
              + (SELECT COALESCE(SUM(ep.quantity * ep.unit_cost),0)
              FROM order_external_parts ep WHERE ep.order_id=o.id)),0) parts_cost,
            COALESCE(SUM(o.total),0) total_revenue
          FROM service_orders o
          WHERE o.status!='CANCELADO' AND COALESCE(o.is_demo,0)=0
        """);
        final margin = orderMargins.first;
        final partsRevenue = (margin['parts_revenue'] as num).toDouble();
        final partsCost = (margin['parts_cost'] as num).toDouble();
        result['labor_revenue'] = (margin['labor_revenue'] as num).toDouble();
        result['parts_revenue'] = partsRevenue;
        result['parts_cost'] = partsCost;
        result['parts_profit'] = partsRevenue - partsCost;
        result['gross_profit'] = (margin['total_revenue'] as num).toDouble() - partsCost;
      }
    }
    if (canSales || canFinance) {
      final sales = await db.rawQuery("SELECT COALESCE(SUM(total - COALESCE(refunded_total,0)),0) total, COALESCE(SUM(CASE WHEN status!='VOID' THEN 1 ELSE 0 END),0) count FROM sales");
      if (canSales) {
        result['sales_total'] = (sales.first['total'] as num).toDouble();
        result['sales_count'] = (sales.first['count'] as num).toDouble();
      }
      if (canFinance) {
        final posCostRows = await db.rawQuery("""
          SELECT COALESCE(SUM((si.quantity - COALESCE(si.returned_quantity,0)) * COALESCE(si.unit_cost,0)),0) cost
          FROM sale_items si JOIN sales s ON s.id=si.sale_id
          WHERE s.status!='VOID'
        """);
        final posCost = (posCostRows.first['cost'] as num).toDouble();
        result['pos_cost'] = posCost;
        result['pos_profit'] = (sales.first['total'] as num).toDouble() - posCost;
        result['gross_profit'] = (result['gross_profit'] ?? 0) + result['pos_profit']!;
      }
    }
    if (canInventory) {
      final inventory = await db.rawQuery("SELECT COUNT(*) item_count, COALESCE(SUM(CASE WHEN stock <= min_stock THEN 1 ELSE 0 END),0) low_stock FROM inventory_items");
      result['inventory_items'] = (inventory.first['item_count'] as num).toDouble();
      result['inventory_low_stock'] = (inventory.first['low_stock'] as num).toDouble();
    }
    if (canCustomers) {
      final clients = await db.rawQuery("SELECT COUNT(*) count FROM clients WHERE COALESCE(is_demo,0)=0");
      final warranties = await db.rawQuery("SELECT COUNT(*) count, COALESCE(SUM(CASE WHEN status='VIGENTE' THEN 1 ELSE 0 END),0) active FROM warranties");
      result['clients_count'] = (clients.first['count'] as num).toDouble();
      result['warranties_count'] = (warranties.first['count'] as num).toDouble();
      result['warranties_active'] = (warranties.first['active'] as num).toDouble();
    }
    if (canFinance && canAccess('cash.view')) {
      final cashRows = await db.rawQuery("SELECT COALESCE(SUM(CASE WHEN movement_type='IN' THEN amount ELSE -amount END),0) balance FROM cash_movements WHERE created_at > COALESCE((SELECT MAX(closed_at) FROM cash_cuts),'0000-01-01') AND payment_method='EFECTIVO'");
      final digitalRows = await db.rawQuery("SELECT COALESCE(SUM(CASE WHEN movement_type='IN' THEN amount ELSE -amount END),0) balance FROM cash_movements WHERE created_at > COALESCE((SELECT MAX(closed_at) FROM cash_cuts),'0000-01-01') AND payment_method!='EFECTIVO'");
      result['cash_balance'] = (cashRows.first['balance'] as num).toDouble();
      result['digital_balance'] = (digitalRows.first['balance'] as num).toDouble();
    }
    return result;
  }
  Future<String> setting(String key, {String fallback = ''}) async {
    requirePermission('settings.read');
    
    

    final rows = await db.query('settings', columns: ['value'], where: 'key=?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? fallback : rows.first['value'] as String;
  }
  Future<void> saveSetting(String key, String value) async {
    requirePermission('settings.manage');
    
    

    await db.insert('settings', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }
  Future<void> saveSettings(Map<String, String> values) async {
    requirePermission('settings.manage');
    await db.transaction((tx) async {
      for (final entry in values.entries) {
        await tx.insert(
          'settings',
          {'key': entry.key, 'value': entry.value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
  Future<List<Map<String, Object?>>> whatsappEvents() {
    requirePermission('settings.read'); return db.rawQuery('''SELECT w.*, o.folio, c.name client_name FROM whatsapp_events w JOIN service_orders o ON o.id=w.order_id JOIN clients c ON c.id=o.client_id ORDER BY w.id DESC'''); }
  Future<Map<String, int>> demoDataCounts() async {
    requirePermission('settings.manage');
    
    
    


    final clientsCount = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM clients WHERE is_demo=1'),
    ) ?? 0;
    final ordersCount = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM service_orders WHERE is_demo=1'),
    ) ?? 0;
    final itemsCount = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM inventory_items WHERE is_demo=1'),
    ) ?? 0;
    return {'clients': clientsCount, 'orders': ordersCount, 'items': itemsCount};
  }
  Future<void> removeDemoData() async {
    requirePermission('settings.manage');
    await _removeDemoDataRows();
  }

  /// Removes only records explicitly marked as demo data on licensed installs.
  /// It bypasses UI permissions because this is a migration, not a user action.
  Future<void> removeDemoDataForEnterprise() => _removeDemoDataRows();

  Future<void> _removeDemoDataRows() async {

    
    

    await db.transaction((tx) async {
      // The original single-device demo seeded an empty local ADMIN row.
      // Remove only that unconfigured placeholder; never touch a PIN-protected user.
      await tx.delete(
        'users',
        where: "LOWER(username)='admin' AND COALESCE(password_hash,'')='' AND COALESCE(password_salt,'')=''",
      );

      final demoOrders = await tx.query(
        'service_orders', columns: ['id'], where: 'is_demo=1',
      );
      for (final row in demoOrders) {
        final orderId = row['id'] as int;
        final evidence = await tx.query(
          'evidences', columns: ['id'], where: 'order_id=?', whereArgs: [orderId],
        );
        for (final item in evidence) {
          await tx.delete('sync_outbox', where: 'entity=? AND entity_id=?',
            whereArgs: ['evidence', item['id']]);
        }
        await tx.delete('warranties', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('whatsapp_events', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('payments', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('evidences', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('order_events', where: 'order_id=?', whereArgs: [orderId]);
        await tx.delete('cash_movements', where: 'related_order_id=?', whereArgs: [orderId]);
        await tx.delete('sync_outbox', where: 'entity_id=? AND entity IN (?,?,?)',
          whereArgs: [orderId, 'service_order', 'payment', 'order_part']);
        await tx.delete('audit_log', where: 'entity=? AND entity_id=?',
          whereArgs: ['service_order', orderId]);
      }
      await tx.delete('service_orders', where: 'is_demo=1');

      final demoClients = await tx.query(
        'clients', columns: ['id'], where: 'is_demo=1',
      );
      for (final row in demoClients) {
        final clientId = row['id'] as int;
        final realOrders = Sqflite.firstIntValue(await tx.rawQuery(
          'SELECT COUNT(*) FROM service_orders WHERE client_id=?',
          [clientId],
        )) ?? 0;
        final relatedSales = Sqflite.firstIntValue(await tx.rawQuery(
          'SELECT COUNT(*) FROM sales WHERE client_id=?',
          [clientId],
        )) ?? 0;
        if (realOrders > 0 || relatedSales > 0) {
          await tx.update('clients', {'is_demo': 0}, where: 'id=?', whereArgs: [clientId]);
        } else {
          await tx.delete('devices', where: 'client_id=?', whereArgs: [clientId]);
          await tx.delete('sync_outbox', where: 'entity=? AND entity_id=?',
            whereArgs: ['client', clientId]);
          await tx.delete('audit_log', where: 'entity=? AND entity_id=?',
            whereArgs: ['client', clientId]);
          await tx.delete('clients', where: 'id=?', whereArgs: [clientId]);
        }
      }

      final demoItems = await tx.query(
        'inventory_items', columns: ['id'], where: 'is_demo=1',
      );
      for (final row in demoItems) {
        final itemId = row['id'] as int;
        final sold = Sqflite.firstIntValue(await tx.rawQuery(
          'SELECT COUNT(*) FROM sale_items WHERE item_id=?', [itemId],
        )) ?? 0;
        final purchased = Sqflite.firstIntValue(await tx.rawQuery(
          'SELECT COUNT(*) FROM purchase_items WHERE item_id=?', [itemId],
        )) ?? 0;
        final usedInOrders = Sqflite.firstIntValue(await tx.rawQuery(
          'SELECT COUNT(*) FROM order_parts WHERE item_id=?', [itemId],
        )) ?? 0;
        if (sold > 0 || purchased > 0 || usedInOrders > 0) {
          await tx.update('inventory_items', {'is_demo': 0},
            where: 'id=?', whereArgs: [itemId]);
        } else {
          await tx.delete('inventory_movements', where: 'item_id=?', whereArgs: [itemId]);
          await tx.delete('sync_outbox', where: 'entity=? AND entity_id=?',
            whereArgs: ['inventory_item', itemId]);
          await tx.delete('inventory_items', where: 'id=?', whereArgs: [itemId]);
        }
      }
      await tx.insert('settings', {
        'key': 'demo_mode', 'value': '0',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await tx.insert('audit_log', {
        'entity': 'system', 'entity_id': null,
        'action': 'DEMO_DATA_CLEANUP',
        'detail': 'Se retiraron registros de demostración sin afectar registros reales.',
        'created_at': _now(),
      });
    });
  }


}
