part of '../local_store.dart';

extension LocalStoreWorkshopOperations on LocalStore {
  Future<Map<String, Object?>> dashboard() async {
    requirePermission('dashboard.view');
    
    

    final active = Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM service_orders WHERE COALESCE(is_demo,0)=0 AND status NOT IN ('ENTREGADO','CANCELADO')")) ?? 0;
    final ready = Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM service_orders WHERE COALESCE(is_demo,0)=0 AND status='LISTO'")) ?? 0;
    final clients = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM clients WHERE COALESCE(is_demo,0)=0 AND COALESCE(active,1)=1')) ?? 0;
    final lowStock = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM inventory_items WHERE COALESCE(is_demo,0)=0 AND stock <= min_stock')) ?? 0;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final sales = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM sales WHERE substr(created_at,1,10)=?', [today])) ?? 0;
    final income = await db.rawQuery("SELECT COALESCE(SUM(amount),0) total FROM cash_movements WHERE movement_type='IN' AND substr(created_at,1,10)=?", [today]);
    final recent = await db.rawQuery('''SELECT o.*, c.name client_name, d.brand, d.model
      FROM service_orders o JOIN clients c ON c.id=o.client_id
      LEFT JOIN devices d ON d.id=o.device_id WHERE COALESCE(o.is_demo,0)=0 ORDER BY o.id DESC LIMIT 6''');
    final pending = Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM sync_outbox WHERE sync_state='LOCAL_ONLY'")) ?? 0;
    return {'active': active, 'ready': ready, 'clients': clients, 'low_stock': lowStock,
      'sales_today': sales, 'income_today': (income.first['total'] as num?)?.toDouble() ?? 0.0,
      'recent': recent, 'pending_local': pending};
  }
  Future<List<Map<String, Object?>>> clients({String query = ''}) async {
    requirePermission('clients.view');
    
    

    final q = '%${query.trim()}%';
    return db.rawQuery('''SELECT c.*, (SELECT COUNT(*) FROM devices d WHERE d.client_id=c.id) device_count,
      (SELECT COUNT(*) FROM service_orders o WHERE o.client_id=c.id) order_count
      FROM clients c WHERE COALESCE(c.is_demo,0)=0 AND COALESCE(c.active,1)=1 AND (c.name LIKE ? OR COALESCE(c.phone,'') LIKE ? OR COALESCE(c.whatsapp,'') LIKE ?)
      ORDER BY c.name COLLATE NOCASE''', [q, q, q]);
  }
  Future<int> saveClient({int? id, required String name, String phone = '', String whatsapp = '', String secondaryPhone = '', String email = '', String address = '', String notes = ''}) async {
    requirePermission('clients.manage');
    
    

    if (name.trim().isEmpty) throw ArgumentError('El nombre del cliente es obligatorio.');
    final now = _now();
    final data = {'name': name.trim(), 'phone': phone.trim(), 'whatsapp': whatsapp.trim(), 'secondary_phone': secondaryPhone.trim(), 'email': email.trim(), 'address': address.trim(), 'notes': notes.trim(), 'updated_at': now};
    final clientId = await db.transaction((tx) async {
      late final int clientId;
      final creating = id == null;
      if (creating) {
        clientId = await tx.insert('clients', {...data, 'created_at': now});
      } else {
        final existing = await tx.query(
          'clients',
          columns: ['id'],
          where: 'id=?',
          whereArgs: [id],
          limit: 1,
        );
        if (existing.isEmpty) throw StateError('Cliente no encontrado.');
        clientId = id;
        await tx.update('clients', data, where: 'id=?', whereArgs: [id]);
      }
      await tx.insert('audit_log', {
        'entity': 'client',
        'entity_id': clientId,
        'action': creating ? 'CREATE' : 'UPDATE',
        'detail': name,
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'client',
        'entity_id': clientId,
        'operation': creating ? 'CREATE' : 'UPDATE',
        'payload': jsonEncode(data),
        'created_at': now,
      });
      return clientId;
    });
    notifyDataChanged();
    return clientId;
  }
  Future<void> deleteClient(int id) async {
    requirePermission('clients.delete');
    
    

    await db.transaction((tx) async {
      final client = await tx.query('clients', columns: ['id', 'name'],
        where: 'id=?', whereArgs: [id], limit: 1);
      if (client.isEmpty) throw StateError('Cliente no encontrado.');
      final orderCount = Sqflite.firstIntValue(await tx.rawQuery(
        'SELECT COUNT(*) FROM service_orders WHERE client_id=?', [id],
      )) ?? 0;
      if (orderCount > 0) throw StateError('Este cliente tiene expedientes. No se puede eliminar; conserva su historial.');
      final salesCount = Sqflite.firstIntValue(await tx.rawQuery(
        'SELECT COUNT(*) FROM sales WHERE client_id=?', [id],
      )) ?? 0;
      if (salesCount > 0) throw StateError('Este cliente tiene ventas vinculadas. Conserva su historial.');
      await tx.delete('devices', where: 'client_id=?', whereArgs: [id]);
      await tx.delete('clients', where: 'id=?', whereArgs: [id]);
      await tx.insert('audit_log', {
        'entity': 'client', 'entity_id': id, 'action': 'DELETE',
        'detail': 'Cliente eliminado · ${client.first['name']}', 'created_at': _now(),
      });
      await tx.insert('sync_outbox', {
        'entity': 'client', 'entity_id': id, 'operation': 'DELETE',
        'payload': jsonEncode({'id': id}), 'created_at': _now(),
      });
    });
    notifyDataChanged();
  }
  Future<List<Map<String, Object?>>> clientDevices(int clientId) {
    requirePermission('clients.view'); return db.query('devices', where: 'client_id=?', whereArgs: [clientId], orderBy: 'id DESC'); }
  Future<List<Map<String, Object?>>> orders({String query = '', String status = ''}) async {
    requirePermission('orders.view');
    
    
    


    final filters = <String>['COALESCE(o.is_demo,0)=0'];
    final args = <Object?>[];
    if (query.trim().isNotEmpty) {
      filters.add('(o.folio LIKE ? OR c.name LIKE ? OR COALESCE(c.phone,\'\') LIKE ? OR COALESCE(d.model,\'\') LIKE ?)');
      final q = '%${query.trim()}%'; args.addAll([q, q, q, q]);
    }
    if (status.isNotEmpty) {
      final canonical = OrderWorkflow.normalizeStatus(status);
      final compatibleStatuses = switch (canonical) {
        'REGISTRADO' => ['REGISTRADO', 'RECIBIDO'],
        'ESPERANDO_AUTORIZACION' => ['ESPERANDO_AUTORIZACION', 'ESPERA_AUTORIZACION'],
        'EN_REPARACION' => ['EN_REPARACION', 'REPARACION', 'ESPERA_REFACCION', 'PRUEBAS'],
        _ => [canonical],
      };
      if (canonical == 'NO_REPARABLE') {
        // Legacy records were saved as LISTO before NO_REPARABLE became a
        // first-class state. Include them in the correct filter as well.
        filters.add("(o.status IN (?) OR (o.status='LISTO' AND EXISTS (SELECT 1 FROM diagnostic_reports dr WHERE dr.order_id=o.id AND dr.outcome='UNREPAIRABLE')))");
        args.add(canonical);
      } else {
        filters.add('o.status IN (${List.filled(compatibleStatuses.length, '?').join(',')})');
        args.addAll(compatibleStatuses);
      }
    }
    final where = filters.isEmpty ? '' : 'WHERE ${filters.join(' AND ')}';
    final rows = await db.rawQuery('''SELECT o.*,
      CASE WHEN o.status='LISTO' AND EXISTS (
        SELECT 1 FROM diagnostic_reports dr WHERE dr.order_id=o.id AND dr.outcome='UNREPAIRABLE'
      ) THEN 'NO_REPARABLE' ELSE o.status END resolved_status,
      c.name client_name, c.phone client_phone, d.brand, d.model, d.device_type, d.imei,
      CASE WHEN EXISTS(SELECT 1 FROM payments p WHERE p.order_id=o.id)
        THEN COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.order_id=o.id),0)
          - COALESCE((SELECT SUM(r.amount) FROM order_refunds r WHERE r.order_id=o.id),0)
        ELSE o.paid END payment_ledger_paid
      FROM service_orders o JOIN clients c ON c.id=o.client_id LEFT JOIN devices d ON d.id=o.device_id
      $where ORDER BY o.id DESC''', args);
    final result = rows.map((row) {
      final item = Map<String, Object?>.from(row);
      item['status'] = row['resolved_status'] ?? row['status'];
      item['paid'] = ((row['payment_ledger_paid'] as num?)?.toDouble() ?? (row['paid'] as num? ?? 0).toDouble())
          .clamp(0.0, double.infinity).toDouble();
      return item;
    }).toList();

    int priority(Map<String, Object?> order) {
      final state = OrderWorkflow.normalizeStatus(order['status']?.toString() ?? '');
      final total = (order['total'] as num?)?.toDouble() ?? 0;
      final paid = (order['paid'] as num?)?.toDouble() ?? 0;
      return switch (state) {
        'EN_REPARACION' => 0,
        'ESPERANDO_AUTORIZACION' => 1,
        'DIAGNOSTICO' => 2,
        'REGISTRADO' => 3,
        'LISTO' => 4,
        'NO_REPARABLE' => 4,
        'ENTREGADO' when paid + 0.01 >= total => 7,
        'ENTREGADO' => 6,
        'CANCELADO' => 5,
        _ => 4,
      };
    }

    DateTime receivedAt(Map<String, Object?> order) =>
        DateTime.tryParse(order['received_at']?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0);

    result.sort((a, b) {
      final byPriority = priority(a).compareTo(priority(b));
      if (byPriority != 0) return byPriority;
      final byArrival = receivedAt(a).compareTo(receivedAt(b));
      if (byArrival != 0) return byArrival;
      return ((a['id'] as num?)?.toInt() ?? 0)
          .compareTo((b['id'] as num?)?.toInt() ?? 0);
    });
    return result;
  }
  Future<List<Map<String, Object?>>> deletedClientOrders(int clientId) async {
    requirePermission('clients.view');
    final now = _now();
    await db.delete('deleted_order_history', where: 'purge_at<=?', whereArgs: [now]);
    return db.query('deleted_order_history',
      where: 'client_id=? AND purge_at>?', whereArgs: [clientId, now],
      orderBy: 'deleted_at DESC');
  }

  Future<Map<String, Object?>?> order(int id) async {
    requirePermission('orders.view');
    
    

    final rows = await db.rawQuery('''SELECT o.*, c.name client_name, c.phone client_phone, c.whatsapp,
      d.brand, d.model, d.device_type, d.color, d.imei, d.serial, d.accessories, d.condition_note,
      (SELECT starts_at FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_starts_at,
      (SELECT ends_at FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_ends_at,
      (SELECT terms FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_terms,
      (SELECT type_id FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_record_type_id,
      (SELECT type_name FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_record_type_name,
      (SELECT coverage FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_record_coverage,
      (SELECT claim_process FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_record_claim_process,
      (SELECT resolution FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_record_resolution,
      (SELECT conditions FROM warranties w WHERE w.order_id=o.id ORDER BY w.id DESC LIMIT 1) warranty_record_conditions,
      CASE WHEN EXISTS(SELECT 1 FROM payments p WHERE p.order_id=o.id)
        THEN COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.order_id=o.id),0)
          - COALESCE((SELECT SUM(r.amount) FROM order_refunds r WHERE r.order_id=o.id),0)
        ELSE o.paid END payment_ledger_paid
      FROM service_orders o JOIN clients c ON c.id=o.client_id LEFT JOIN devices d ON d.id=o.device_id WHERE o.id=?''', [id]);
    if (rows.isEmpty) return null;
    final result = Map<String, Object?>.from(rows.first);
    result['paid'] = ((rows.first['payment_ledger_paid'] as num?)?.toDouble() ?? (rows.first['paid'] as num? ?? 0).toDouble())
        .clamp(0.0, double.infinity).toDouble();

    // Repair records created by older builds: before NO_REPARABLE existed,
    // an unrepairable diagnostic was persisted as LISTO. Recover the actual
    // workflow state from its diagnostic report so the detail screen never
    // offers repair settlement or warranty for an unrepairable device.
    if (OrderWorkflow.normalizeStatus('${result['status']}') == 'LISTO') {
      final reports = await db.query(
        'diagnostic_reports',
        columns: ['outcome'],
        where: 'order_id=?',
        whereArgs: [id],
        orderBy: 'id DESC',
        limit: 1,
      );
      if (reports.isNotEmpty && reports.first['outcome'] == 'UNREPAIRABLE') {
        result['status'] = 'NO_REPARABLE';
      }
    }
    return result;
  }

  Future<void> updateOrderIntakeRecord({
    required int orderId,
    required String clientName,
    required String clientPhone,
    required String clientWhatsapp,
    required String brand,
    required String model,
    String modelCode = '',
    required String equipmentType,
    required String serviceName,
    required String failure,
    required String condition,
    required String accessories,
    required String imei,
    required String serial,
    required double labor,
    required double parts,
    required double discount,
    required double targetPaid,
    String paymentMethod = 'EFECTIVO',
    int warrantyDays = 0,
  }) async {
    requirePermission('orders.manage');
    final actor = _authenticatedUser;
    if (actor == null || actor.role.toUpperCase() != 'ADMIN') {
      throw StateError('Esta herramienta interna solo está disponible para el administrador.');
    }
    if (clientName.trim().isEmpty ||
        brand.trim().isEmpty ||
        model.trim().isEmpty ||
        serviceName.trim().isEmpty ||
        failure.trim().isEmpty) {
      throw ArgumentError('Cliente, marca, modelo, servicio y falla son obligatorios.');
    }

    final values = [labor, parts, discount, targetPaid];
    if (warrantyDays < 0 || warrantyDays > 3650) {
      throw ArgumentError('La garantía debe ser de 0 a 3650 días.');
    }
    if (values.any((value) => !value.isFinite || value < 0)) {
      throw ArgumentError('Los importes deben ser válidos y no negativos.');
    }
    final laborAmount = FinancialRules.money(labor);
    final partsAmount = FinancialRules.money(parts);
    final discountAmount = FinancialRules.money(discount);
    final nextPaid = FinancialRules.money(targetPaid);
    final subtotal = FinancialRules.money(laborAmount + partsAmount);
    if (discountAmount > subtotal) {
      throw ArgumentError('El descuento no puede superar la suma de mano de obra y refacciones.');
    }
    final nextTotal = FinancialRules.money(subtotal - discountAmount);
    if (nextPaid > nextTotal) {
      throw ArgumentError('El anticipo no puede superar el total del servicio.');
    }
    final method = paymentMethod.trim().toUpperCase();
    if (!FinancialRules.paymentMethods.contains(method)) {
      throw ArgumentError('Selecciona un medio de pago válido para el ajuste.');
    }

    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query(
        'service_orders',
        columns: ['id', 'folio', 'client_id', 'device_id', 'paid', 'refunded_total', 'received_at'],
        where: 'id=?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('El expediente ya no existe.');
      final order = rows.first;
      final clientId = (order['client_id'] as num).toInt();
      final deviceId = (order['device_id'] as num?)?.toInt();
      if (deviceId == null) {
        throw StateError('El expediente no tiene un equipo asociado para editar.');
      }

      final existingPaymentRows = await tx.query(
        'payments',
        columns: ['id'],
        where: 'order_id=?',
        whereArgs: [orderId],
        limit: 1,
      );
      final refundRows = await tx.rawQuery(
        'SELECT COALESCE(SUM(amount),0) total FROM order_refunds WHERE order_id=?',
        [orderId],
      );
      final ledgerRefunds = (refundRows.first['total'] as num?)?.toDouble() ?? 0;
      final currentPaid = FinancialRules.money(
        existingPaymentRows.isEmpty
            ? ((order['paid'] as num?)?.toDouble() ?? 0).clamp(0.0, double.infinity).toDouble()
            : ((((await tx.rawQuery(
                  'SELECT COALESCE(SUM(amount),0) total FROM payments WHERE order_id=?',
                  [orderId],
                )).first['total'] as num?)?.toDouble() ?? 0) - ledgerRefunds)
                .clamp(0.0, double.infinity).toDouble(),
      );
      // Legacy orders may only have service_orders.paid and no payment rows.
      // Seed a baseline ledger entry before adding/removing the edited advance.
      if (existingPaymentRows.isEmpty && currentPaid + ledgerRefunds > 0) {
        await tx.insert('payments', {
          'order_id': orderId,
          'amount': FinancialRules.money(currentPaid + ledgerRefunds),
          'method': 'EFECTIVO',
          'reference': 'LEGACY_BASELINE',
          'notes': 'Saldo histórico importado al editor interno.',
          'created_at': now,
        });
      }
      final difference = FinancialRules.money(nextPaid - currentPaid);
      final folio = order['folio']?.toString() ?? '';
      final previousRefunds = (order['refunded_total'] as num?)?.toDouble() ?? 0;

      await tx.update('clients', {
        'name': clientName.trim(),
        'phone': clientPhone.trim(),
        'whatsapp': clientWhatsapp.trim(),
        'updated_at': now,
      }, where: 'id=?', whereArgs: [clientId]);

      await tx.update('devices', {
        'brand': brand.trim(),
        'model': model.trim(),
        'model_code': modelCode.trim(),
        'device_type': equipmentType.trim(),
        'imei': imei.trim(),
        'serial': serial.trim(),
        'accessories': accessories.trim(),
        'condition_note': condition.trim(),
      }, where: 'id=?', whereArgs: [deviceId]);

      if (difference > 0) {
        await tx.insert('payments', {
          'order_id': orderId,
          'amount': difference,
          'method': method,
          'reference': 'AJUSTE_ADMIN',
          'notes': 'Ajuste de anticipo desde editor interno.',
          'created_at': now,
        });
        await tx.insert('cash_movements', {
          'movement_type': 'IN',
          'amount': difference,
          'concept': 'Ajuste de anticipo de orden $folio',
          'reference': 'AJUSTE_ADMIN',
          'payment_method': method,
          'related_order_id': orderId,
          'created_at': now,
        });
      } else if (difference < 0) {
        final refundAmount = -difference;
        await tx.insert('order_refunds', {
          'order_id': orderId,
          'amount': refundAmount,
          'method': method,
          'reason': 'Corrección de anticipo desde editor interno.',
          'created_at': now,
        });
        await tx.insert('cash_movements', {
          'movement_type': 'OUT',
          'amount': refundAmount,
          'concept': 'Corrección de anticipo de orden $folio',
          'reference': 'AJUSTE_ADMIN',
          'payment_method': method,
          'related_order_id': orderId,
          'created_at': now,
        });
      }

      final receivedAt = order['received_at']?.toString();
      if (receivedAt == null || receivedAt.isEmpty) {
        throw StateError('La orden no tiene fecha original de registro para calcular la garantía.');
      }
      final warrantyStart = DateTime.parse(receivedAt);
      final warrantyEnd = warrantyStart.add(Duration(days: warrantyDays)).toIso8601String();
      final warrantyRows = await tx.query(
        'warranties',
        columns: ['id'],
        where: 'order_id=?',
        whereArgs: [orderId],
        orderBy: 'id DESC',
        limit: 1,
      );
      final warrantyData = {
        'starts_at': warrantyStart.toIso8601String(),
        'ends_at': warrantyEnd,
        'days': warrantyDays,
        'terms': warrantyDays == 0
            ? 'Sin garantía asignada por administración.'
            : 'Garantía conforme a las condiciones registradas en el expediente.',
        'status': warrantyDays == 0
            ? 'SIN_GARANTIA'
            : (DateTime.now().isAfter(DateTime.parse(warrantyEnd)) ? 'VENCIDA' : 'VIGENTE'),
      };
      if (warrantyRows.isEmpty) {
        await tx.insert('warranties', {'order_id': orderId, ...warrantyData});
      } else {
        await tx.update('warranties', warrantyData,
            where: 'id=?', whereArgs: [warrantyRows.first['id']]);
      }

      await tx.update('service_orders', {
        'service_name': serviceName.trim(),
        'failure_description': failure.trim(),
        'labor': laborAmount,
        'parts_total': partsAmount,
        'discount': discountAmount,
        'total': nextTotal,
        'paid': nextPaid,
        'deposit': nextPaid,
        'warranty_days': warrantyDays,
        'refunded_total': FinancialRules.money(previousRefunds + (difference < 0 ? -difference : 0)),
      }, where: 'id=?', whereArgs: [orderId]);

      final detail = 'Editor interno autorizado · total $nextTotal · anticipo $currentPaid → $nextPaid · ajuste ${difference.toStringAsFixed(2)} $method.';
      await tx.insert('audit_log', {
        'entity': 'service_order',
        'entity_id': orderId,
        'action': 'INTAKE_EDIT',
        'detail': detail,
        'created_at': now,
        'actor': actor.displayName,
      });
      await tx.insert('order_events', {
        'order_id': orderId,
        'from_status': null,
        'to_status': null,
        'description': 'Registro de ingreso y datos financieros corregidos por administración.',
        'created_at': now,
        'actor': actor.displayName,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': orderId,
        'operation': 'UPDATE',
        'payload': jsonEncode({
          'intake_updated': true,
          'financials_updated': true,
          'warranty_updated': true,
          'warranty_days': warrantyDays,
          'warranty_starts_at': warrantyStart.toIso8601String(),
          'warranty_ends_at': warrantyEnd,
          'client_id': clientId,
          'device_id': deviceId,
          'model_code': modelCode.trim(),
          'total': nextTotal,
          'paid': nextPaid,
          'updated_at': now,
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  Future<int> createOrder({ 
    int? clientId,
    String quickCustomerName = '',
    String quickCustomerWhatsapp = '',
    String serviceName = 'Diagnóstico',
    String initialStatus = 'REGISTRADO',
    String equipmentType = 'Teléfono',
    required String brand,
    required String model,
    String modelCode = '',
    required String failure,
    required String condition,
    required String accessories,
    required String technician,
    double labor = 0,
    double parts = 0,
    double discount = 0,
    double deposit = 0,
    String depositMethod = 'EFECTIVO',
    String notes = '',
    String imei = '',
    String serial = '',
    int warrantyDays = 0,
    Map<String, Object?>? warrantyType,
    List<Map<String, String>> receptionEvidence = const <Map<String, String>>[],
    String contactType = 'DIRECT', String contactPhone = '', String pickupTime = '',
  }) async {
    requirePermission('orders.manage');
    if (deposit > 0) requirePermission('orders.pay');
    

    final selectedWarranty = warrantyType == null ? <String, Object?>{} : Map<String, Object?>.from(warrantyType);
    final resolvedWarrantyDays = warrantyType == null ? warrantyDays : ((selectedWarranty['days'] as num?)?.toInt() ?? int.tryParse('${selectedWarranty['days']}') ?? 0);
    if (resolvedWarrantyDays < 0 || resolvedWarrantyDays > 3650) throw ArgumentError('La duración de garantía debe estar entre 0 y 3650 días.');
    final inputs = [labor, parts, discount, deposit];
    if (inputs.any((value) => !value.isFinite) ||
        inputs.any((value) => value < 0) || warrantyDays < 0) {
      throw ArgumentError('Los importes y días de garantía deben ser valores válidos no negativos.');
    }
    if (brand.trim().isEmpty || model.trim().isEmpty || failure.trim().isEmpty) {
      throw ArgumentError('Marca, modelo y falla reportada son obligatorios.');
    }
    final laborAmount = FinancialRules.money(labor);
    final partsAmount = FinancialRules.money(parts);
    final discountAmount = FinancialRules.money(discount);
    final depositAmount = FinancialRules.money(deposit);
    final subtotal = FinancialRules.money(laborAmount + partsAmount);
    if (discountAmount > subtotal) {
      throw ArgumentError('El descuento no puede superar el subtotal del servicio.');
    }
    final computedTotal = FinancialRules.money(subtotal - discountAmount);
    final isDiagnosticService = serviceName.trim().toLowerCase() == 'diagnóstico';
    final canonicalInitialStatus = isDiagnosticService ? 'DIAGNOSTICO' : 'EN_REPARACION';
    if (depositAmount > computedTotal) {
      throw ArgumentError('El anticipo no puede superar el total del servicio.');
    }
    final depositTender = FinancialRules.normalizePayments(
      total: depositAmount,
      fallbackMethod: depositMethod,
    );
    final storedDepositMethod = depositTender.length > 1
        ? 'MIXTO'
        : (depositTender.isEmpty ? depositMethod : depositTender.first['method'] as String);
    final quickName = quickCustomerName.trim();
    final quickWhatsapp = quickCustomerWhatsapp.trim();
    Map<String, Object?>? clientRecord;
    if (quickName.isNotEmpty) {
      if (clientId != null) {
        throw ArgumentError('Selecciona un cliente registrado o captura los datos del cliente rápido, no ambos.');
      }
    } else {
      if (clientId == null) throw ArgumentError('Selecciona un cliente registrado o captura el nombre del cliente rápido.');
      final rows = await db.query(
        'clients',
        columns: ['id', 'phone', 'whatsapp'],
        where: 'id=? AND COALESCE(active,1)=1',
        whereArgs: [clientId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('El cliente seleccionado ya no existe o está inactivo.');
      clientRecord = rows.first;
    }
    final normalizedContactType = const {'DIRECT', 'PICKUP', 'FAMILY'}.contains(contactType) ? contactType : 'DIRECT';
    final normalizedContactPhone = contactPhone.trim();
    if (normalizedContactType == 'PICKUP' && pickupTime.trim().isEmpty) throw ArgumentError('Indica la hora exacta en que el cliente pasará por el equipo.');
    if (normalizedContactType == 'FAMILY' && normalizedContactPhone.isEmpty) throw ArgumentError('Registra el número de contacto para esta orden.');
    for (final evidence in receptionEvidence) {
      final path = evidence['path']?.trim() ?? '';
      if (path.isEmpty) throw ArgumentError('La evidencia de recepción no tiene una ruta válida.');
      final file = File(path);
      if (!await file.exists()) throw StateError('No se encontró una fotografía de recepción.');
      final size = await file.length();
      if (size < 1 || size > 20 * 1024 * 1024) {
        throw StateError('Cada fotografía de recepción debe pesar entre 1 byte y 20 MB.');
      }
    }
    final now = _now();
    final result = await db.transaction((tx) async {
      late final int resolvedClientId;
      if (quickName.isNotEmpty) {
        resolvedClientId = await tx.insert('clients', {
          'name': quickName,
          'phone': quickWhatsapp,
          'whatsapp': quickWhatsapp,
          'secondary_phone': '',
          'email': '',
          'address': '',
          'notes': 'CLIENTE_RAPIDO_ORDEN',
          'created_at': now,
          'updated_at': now,
          'is_demo': 0,
          'active': 0,
        });
        await tx.insert('audit_log', {
          'entity': 'client',
          'entity_id': resolvedClientId,
          'action': 'QUICK_ORDER_CREATE',
          'detail': 'Contacto temporal de orden; no se agregó al directorio de clientes.',
          'created_at': now,
        });
        await tx.insert('sync_outbox', {
          'entity': 'client',
          'entity_id': resolvedClientId,
          'operation': 'CREATE',
          'payload': jsonEncode({
            'name': quickName,
            'phone': quickWhatsapp,
            'whatsapp': quickWhatsapp,
            'secondary_phone': '',
            'email': '',
            'address': '',
            'notes': 'CLIENTE_RAPIDO_ORDEN',
            'active': 0,
          }),
          'created_at': now,
        });
      } else {
        resolvedClientId = clientId!;
      }
      final deviceId = await tx.insert('devices', {
        'client_id': resolvedClientId, 'brand': brand.trim(), 'model': model.trim(), 'model_code': modelCode.trim(), 'device_type': equipmentType.trim(),
        'color': '', 'imei': imei.trim(), 'serial': serial.trim(),
        'accessories': accessories.trim(), 'condition_note': condition.trim(),
        'notes': '', 'created_at': now,
      });
      final orderId = await tx.insert('service_orders', {
        'folio': 'PENDING-${DateTime.now().microsecondsSinceEpoch}',
        'client_id': resolvedClientId, 'device_id': deviceId, 'status': canonicalInitialStatus,
        'failure_description': failure.trim(), 'service_name': serviceName, 'diagnosis': '',
        'technician': technician.trim(), 'received_at': now,
        'estimated_delivery_at': null, 'delivered_at': null,
        'labor': laborAmount, 'parts_total': partsAmount, 'discount': discountAmount,
        'total': computedTotal, 'paid': 0, 'deposit': 0,
        'warranty_days': resolvedWarrantyDays,
        'warranty_type_id': (selectedWarranty['id'] ?? '').toString(),
        'warranty_type_name': (selectedWarranty['name'] ?? '').toString(),
        'warranty_coverage': (selectedWarranty['coverage'] ?? '').toString(),
        'warranty_claim_process': (selectedWarranty['claim_process'] ?? '').toString(),
        'warranty_resolution': (selectedWarranty['resolution'] ?? '').toString(),
        'warranty_conditions': (selectedWarranty['conditions'] ?? '').toString(),
        'notes': notes.trim(),
        'authorization_status': isDiagnosticService ? 'PENDING' : 'APPROVED',
        'authorized_at': isDiagnosticService ? null : now,
        'authorized_by': isDiagnosticService ? '' : 'Preautorización por servicio seleccionado',
        'authorization_method': isDiagnosticService ? '' : 'SERVICIO_PREAUTORIZADO',
        'authorization_note': isDiagnosticService ? '' : 'Servicio preestablecido seleccionado al recibir el equipo.',
        'contact_type': normalizedContactType,
        'contact_phone': normalizedContactPhone,
        'pickup_time': pickupTime.trim(),
      });
      if (normalizedContactType == 'DIRECT' && normalizedContactPhone.isNotEmpty) {
        final savedPhone = '${clientRecord?['phone'] ?? ''}'.trim();
        final savedWhatsapp = '${clientRecord?['whatsapp'] ?? ''}'.trim();
        if (savedPhone.isEmpty && savedWhatsapp.isEmpty) {
          await tx.update('clients', {'phone': normalizedContactPhone, 'whatsapp': normalizedContactPhone, 'updated_at': now}, where: 'id=?', whereArgs: [resolvedClientId]);
          await tx.insert('audit_log', {'entity': 'client', 'entity_id': resolvedClientId, 'action': 'UPDATE', 'detail': 'Número agregado desde la recepción de una orden.', 'created_at': now});
          await tx.insert('sync_outbox', {'entity': 'client', 'entity_id': resolvedClientId, 'operation': 'UPDATE', 'payload': jsonEncode({'phone': normalizedContactPhone, 'whatsapp': normalizedContactPhone}), 'created_at': now});
        }
      }
      final folio = _moneyFolio('EF', orderId);
      await tx.update('service_orders', {'folio': folio}, where: 'id=?', whereArgs: [orderId]);
      await tx.insert('order_events', {
        'order_id': orderId, 'from_status': null, 'to_status': OrderWorkflow.legacyStatus(canonicalInitialStatus),
        'description': isDiagnosticService ? 'Equipo recibido para diagnóstico' : 'Equipo recibido con servicio preautorizado · trabajo iniciado', 'created_at': now,
      });
      await tx.insert('whatsapp_events', {
        'order_id': orderId, 'event_type': 'RECEIVED',
        'message': 'Recibimos tu equipo. Folio $folio.', 'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'service_order', 'entity_id': orderId,
        'action': 'CREATE', 'detail': folio, 'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order', 'entity_id': orderId, 'operation': 'CREATE',
        'payload': jsonEncode({'folio': folio, 'client_id': resolvedClientId, 'service_name': serviceName, 'status': OrderWorkflow.legacyStatus(canonicalInitialStatus), 'workflow_status': canonicalInitialStatus, 'authorization_status': isDiagnosticService ? 'PENDING' : 'APPROVED', 'authorized_by': isDiagnosticService ? '' : 'Preautorización por servicio seleccionado', 'authorization_method': isDiagnosticService ? '' : 'SERVICIO_PREAUTORIZADO', 'authorized_at': isDiagnosticService ? null : now, 'total': computedTotal, 'model_code': modelCode.trim(), 'contact_type': normalizedContactType, 'contact_phone': normalizedContactPhone, 'pickup_time': pickupTime.trim()}),
        'created_at': now,
      });
      for (final evidence in receptionEvidence) {
        final caption = evidence['caption']?.trim() ?? '';
        final evidenceId = await tx.insert('evidences', {
          'order_id': orderId,
          'file_path': evidence['path']!.trim(),
          'caption': caption,
          'kind': 'photo',
          'category': 'RECEPCION',
          'created_at': now,
        });
        await tx.insert('audit_log', {
          'entity': 'evidence',
          'entity_id': evidenceId,
          'action': 'CREATE',
          'detail': caption,
          'created_at': now,
        });
        await tx.insert('sync_outbox', {
          'entity': 'service_order',
          'entity_id': orderId,
          'operation': 'UPDATE',
          'payload': jsonEncode({'evidence_added': evidenceId, 'category': 'RECEPCION'}),
          'created_at': now,
        });
        await tx.insert('sync_outbox', {
          'entity': 'evidence',
          'entity_id': evidenceId,
          'operation': 'CREATE',
          'payload': jsonEncode({
            'order_id': orderId,
            '_lectura_evidence_transfer_version': 1,
          }),
          'created_at': now,
        });
      }
      if (depositAmount > 0) {
        for (final part in depositTender) {
          final method = part['method'] as String;
          final amount = part['amount'] as double;
          await tx.insert('payments', {
            'order_id': orderId, 'amount': amount, 'method': method,
            'reference': '', 'notes': 'Anticipo de recepción', 'created_at': now,
          });
          await tx.insert('cash_movements', {
            'movement_type': 'IN', 'amount': amount,
            'concept': 'Anticipo $folio', 'reference': folio,
            'created_at': now, 'related_order_id': orderId,
            'payment_method': method,
          });
        }
        await tx.update('service_orders', {
          'paid': depositAmount, 'deposit': depositAmount,
        }, where: 'id=?', whereArgs: [orderId]);
        await tx.insert('audit_log', {
          'entity': 'payment', 'entity_id': orderId, 'action': 'DEPOSIT',
          'detail': '$depositAmount · $storedDepositMethod', 'created_at': now,
        });
        await tx.insert('sync_outbox', {
          'entity': 'payment', 'entity_id': orderId, 'operation': 'CREATE',
          'payload': jsonEncode({
            'amount': depositAmount, 'method': storedDepositMethod, 'folio': folio,
            'breakdown': depositTender,
          }),
          'created_at': now,
        });
      }
      return orderId;
    });
    notifyDataChanged();
    return result;
  }
  Future<void> convertDiagnosticOrder(
    int orderId, {
    required String serviceName,
    required double labor,
    required double parts,
    required double discount,
    required double deposit,
    required String paymentMethod,
    int warrantyDays = 0,
    Map<String, Object?>? warrantyType,
  }) async {
    requirePermission('orders.manage');
    if (deposit > 0) requirePermission('orders.pay');
    final selectedWarranty = warrantyType == null ? <String, Object?>{} : Map<String, Object?>.from(warrantyType);
    final resolvedWarrantyDays = warrantyType == null ? warrantyDays : ((selectedWarranty['days'] as num?)?.toInt() ?? int.tryParse('${selectedWarranty['days']}') ?? 0);
    if (resolvedWarrantyDays < 0 || resolvedWarrantyDays > 3650) throw ArgumentError('La duración de garantía debe estar entre 0 y 3650 días.');
    final values = [labor, parts, discount, deposit];
    if (values.any((v) => !v.isFinite || v < 0)) throw ArgumentError('Los importes deben ser válidos y no negativos.');
    final total = FinancialRules.money(labor + parts - discount);
    final paid = FinancialRules.money(deposit);
    if (discount > labor + parts || paid > total) throw ArgumentError('Revisa el total, descuento y anticipo.');
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('service_orders', columns: ['status','authorization_status','folio','paid'], where: 'id=?', whereArgs: [orderId], limit: 1);
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      final order = rows.first;
      if (order['authorization_status'] != 'APPROVED') throw StateError('Primero registra la autorización del cliente.');
      if (!const {'DIAGNOSTICO','ESPERANDO_AUTORIZACION'}.contains(OrderWorkflow.normalizeStatus(order['status']?.toString() ?? ''))) throw StateError('Este cambio solo está disponible para órdenes de diagnóstico.');
      final newPaid = (order['paid'] as num).toDouble() + paid;
      if (newPaid > total + 0.01) throw StateError('El total cotizado no puede quedar por debajo de los pagos ya registrados.');
      await tx.update('diagnostic_reports', {'report_status': 'AUTHORIZED'}, where: 'order_id=? AND report_status IN (?,?)', whereArgs: [orderId, 'READY', 'OPENED']);
      await tx.update('service_orders', {
        'service_name': serviceName, 'labor': FinancialRules.money(labor),
        'parts_total': FinancialRules.money(parts), 'discount': FinancialRules.money(discount),
        'total': total, 'status': 'EN_REPARACION', 'paid': newPaid, 'deposit': paid,
        'warranty_days': resolvedWarrantyDays,
        'warranty_type_id': (selectedWarranty['id'] ?? '').toString(),
        'warranty_type_name': (selectedWarranty['name'] ?? '').toString(),
        'warranty_coverage': (selectedWarranty['coverage'] ?? '').toString(),
        'warranty_claim_process': (selectedWarranty['claim_process'] ?? '').toString(),
        'warranty_resolution': (selectedWarranty['resolution'] ?? '').toString(),
        'warranty_conditions': (selectedWarranty['conditions'] ?? '').toString(),
      }, where: 'id=?', whereArgs: [orderId]);
      await tx.insert('order_events', {
        'order_id': orderId, 'from_status': OrderWorkflow.legacyStatus(order['status']?.toString() ?? ''), 'to_status': 'REPARACION',
        'description': 'Diagnóstico autorizado. Servicio cambiado a $serviceName y reparación iniciada.',
        'created_at': now,
      });
      if (paid > 0) {
        await tx.insert('payments', {'order_id': orderId, 'amount': paid, 'method': paymentMethod, 'reference': '', 'notes': 'Anticipo después de autorizar el diagnóstico.', 'created_at': now});
        await tx.insert('cash_movements', {
          'movement_type': 'IN', 'amount': paid, 'concept': 'Anticipo de orden',
          'reference': order['folio'], 'created_at': now, 'related_order_id': orderId,
          'payment_method': paymentMethod,
        });
      }
      await tx.insert('audit_log', {'entity': 'service_order', 'entity_id': orderId, 'action': 'DIAGNOSTIC_CONVERTED', 'detail': '$serviceName · total $total · anticipo $paid', 'created_at': now});
      await tx.insert('sync_outbox', {
        'entity': 'service_order', 'entity_id': orderId, 'operation': 'UPDATE',
        'payload': jsonEncode({'service_name': serviceName, 'status': 'REPARACION', 'workflow_status': 'EN_REPARACION', 'total': total, 'paid': newPaid}),
        'created_at': now,
      });
      if (paid > 0) {
        await tx.insert('sync_outbox', {
        'entity': 'payment', 'entity_id': orderId, 'operation': 'CREATE',
        'payload': jsonEncode({'amount': paid, 'method': paymentMethod, 'folio': order['folio']}),
        'created_at': now,
        });
      }
    });
    notifyDataChanged();
  }

  Future<List<Map<String, Object?>>> orderParts(int orderId) {
    requirePermission('orders.view'); return db.query('order_parts', where: 'order_id=?', whereArgs: [orderId], orderBy: 'id DESC'); }
  Future<List<Map<String, Object?>>> extraFindings(int orderId) async {
    requirePermission('orders.view');
    return db.query('extra_findings', where: 'order_id=?', whereArgs: [orderId], orderBy: 'id DESC');
  }

  Future<int> createExtraFinding(
    int orderId, {
    required String description,
    required String recommendation,
    required double labor,
    required double parts,
    double discount = 0,
  }) async {
    requirePermission('orders.manage');
    final values = [labor, parts, discount];
    if (values.any((value) => !value.isFinite || value < 0)) {
      throw ArgumentError('Los importes de la falla extra deben ser válidos y no negativos.');
    }
    if (description.trim().isEmpty) throw ArgumentError('Describe la falla adicional encontrada.');
    if (discount > labor + parts) throw ArgumentError('El descuento supera la cotización adicional.');
    final quote = FinancialRules.money(labor + parts - discount);
    if (quote <= 0) throw ArgumentError('La cotización adicional debe ser mayor a cero.');
    final now = _now();
    late int findingId;
    await db.transaction((tx) async {
      final rows = await tx.query(
        'service_orders',
        columns: ['folio', 'status', 'authorization_status'],
        where: 'id=?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      if (OrderWorkflow.normalizeStatus(rows.first['status']?.toString() ?? '') != 'EN_REPARACION') {
        throw StateError('Las fallas extra solo se registran durante una reparación en curso.');
      }
      if (rows.first['authorization_status'] != 'APPROVED') {
        throw StateError('El servicio principal debe estar autorizado.');
      }
      findingId = await tx.insert('extra_findings', {
        'order_id': orderId,
        'description': description.trim(),
        'recommendation': recommendation.trim(),
        'labor': FinancialRules.money(labor),
        'parts': FinancialRules.money(parts),
        'discount': FinancialRules.money(discount),
        'quote_total': quote,
        'status': 'PENDING',
        'created_at': now,
      });
      await tx.insert('order_events', {
        'order_id': orderId,
        'from_status': 'REPARACION',
        'to_status': 'REPARACION',
        'description': 'Falla extra detectada y enviada para autorización · cotización $quote.',
        'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'extra_finding',
        'entity_id': findingId,
        'action': 'PROPOSED',
        'detail': '${description.trim()} · $quote',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': orderId,
        'operation': 'UPDATE',
        'payload': jsonEncode({
          'extra_finding': {
            'id': findingId,
            'description': description.trim(),
            'recommendation': recommendation.trim(),
            'labor': FinancialRules.money(labor),
            'parts': FinancialRules.money(parts),
            'discount': FinancialRules.money(discount),
            'quote_total': quote,
            'status': 'PENDING',
            'created_at': now,
          },
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
    return findingId;
  }

  Future<void> rejectExtraFinding(int findingId, {String reason = ''}) async {
    requirePermission('orders.authorize');
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('extra_findings', columns: ['order_id', 'status'], where: 'id=?', whereArgs: [findingId], limit: 1);
      if (rows.isEmpty) throw StateError('No se encontró la falla adicional.');
      if (rows.first['status'] != 'PENDING') throw StateError('Esta falla adicional ya fue resuelta.');
      final orderId = rows.first['order_id'] as int;
      await tx.update('extra_findings', {'status': 'REJECTED'}, where: 'id=?', whereArgs: [findingId]);
      await tx.insert('order_events', {
        'order_id': orderId,
        'from_status': 'REPARACION',
        'to_status': 'REPARACION',
        'description': 'Cliente no autorizó la falla extra. ${reason.trim()}'.trim(),
        'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'extra_finding',
        'entity_id': findingId,
        'action': 'REJECTED',
        'detail': reason.trim(),
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': orderId,
        'operation': 'UPDATE',
        'payload': jsonEncode({'extra_finding_rejected': findingId, 'reason': reason.trim(), 'status': 'REJECTED'}),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  Future<void> authorizeExtraFinding(
    int findingId, {
    required String authorizedBy,
    required String method,
  }) async {
    requirePermission('orders.authorize');
    if (authorizedBy.trim().isEmpty) throw ArgumentError('Indica quién autorizó la reparación adicional.');
    const methods = {'PRESENCIAL', 'LLAMADA', 'WHATSAPP', 'OTRO'};
    final normalizedMethod = method.trim().toUpperCase();
    if (!methods.contains(normalizedMethod)) throw ArgumentError('Medio de autorización no válido.');
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('extra_findings', where: 'id=?', whereArgs: [findingId], limit: 1);
      if (rows.isEmpty) throw StateError('No se encontró la falla adicional.');
      final finding = rows.first;
      if (finding['status'] != 'PENDING') throw StateError('Esta falla adicional ya fue resuelta.');
      final orderId = finding['order_id'] as int;
      final orderRows = await tx.query(
        'service_orders',
        columns: ['folio', 'status', 'labor', 'parts_total', 'discount', 'total', 'paid'],
        where: 'id=?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (orderRows.isEmpty) throw StateError('Orden no encontrada.');
      final order = orderRows.first;
      if (OrderWorkflow.normalizeStatus(order['status']?.toString() ?? '') != 'EN_REPARACION') {
        throw StateError('La reparación principal ya no está en curso.');
      }
      final newLabor = FinancialRules.money((order['labor'] as num).toDouble() + (finding['labor'] as num).toDouble());
      final newParts = FinancialRules.money((order['parts_total'] as num).toDouble() + (finding['parts'] as num).toDouble());
      final newDiscount = FinancialRules.money((order['discount'] as num).toDouble() + (finding['discount'] as num).toDouble());
      final newTotal = FinancialRules.money(newLabor + newParts - newDiscount);
      if (newTotal + 0.01 < (order['paid'] as num).toDouble()) {
        throw StateError('La cotización adicional no puede reducir el total por debajo de los pagos recibidos.');
      }
      await tx.update('extra_findings', {
        'status': 'APPROVED',
        'authorized_by': authorizedBy.trim(),
        'authorization_method': normalizedMethod,
        'authorized_at': now,
      }, where: 'id=?', whereArgs: [findingId]);
      await tx.update('service_orders', {
        'labor': newLabor,
        'parts_total': newParts,
        'discount': newDiscount,
        'total': newTotal,
      }, where: 'id=?', whereArgs: [orderId]);
      await tx.insert('order_events', {
        'order_id': orderId,
        'from_status': 'REPARACION',
        'to_status': 'REPARACION',
        'description': 'Cliente autorizó falla extra · $authorizedBy · nuevo total $newTotal.',
        'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'extra_finding',
        'entity_id': findingId,
        'action': 'AUTHORIZED',
        'detail': '$authorizedBy · $normalizedMethod · total $newTotal',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': orderId,
        'operation': 'UPDATE',
        'payload': jsonEncode({
          'extra_finding_authorized': findingId,
          'authorized_by': authorizedBy.trim(),
          'authorization_method': normalizedMethod,
          'authorized_at': now,
          'labor': newLabor,
          'parts_total': newParts,
          'discount': newDiscount,
          'total': newTotal,
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  Future<void> addOrderPart(
    int orderId,
    int itemId,
    double quantity, {
    double? unitPrice,
  }) async {
    requirePermission('orders.manage');
    
    
    


    if (!quantity.isFinite || quantity <= 0) throw ArgumentError('La cantidad debe ser mayor a cero y válida.');
    final now = _now();
    await db.transaction((tx) async {
      final orderRows = await tx.query(
        'service_orders',
        columns: ['folio', 'status', 'labor', 'parts_total', 'discount', 'paid', 'authorization_status'],
        where: 'id=?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (orderRows.isEmpty) throw StateError('Orden no encontrada.');
      final orderRow = orderRows.first;
      final status = orderRow['status'] as String;
      if (orderRow['authorization_status'] != 'APPROVED') {
        throw StateError('Primero registra la autorización del cliente.');
      }
      if (status == 'ENTREGADO' || status == 'CANCELADO') {
        throw StateError('No se pueden agregar refacciones a una orden cerrada.');
      }

      final inventoryRows = await tx.query(
        'inventory_items',
        columns: ['name', 'stock', 'cost'],
        where: 'id=?',
        whereArgs: [itemId],
        limit: 1,
      );
      if (inventoryRows.isEmpty) throw StateError('Artículo de inventario no encontrado.');
      final inventoryItem = inventoryRows.first;
      final stock = (inventoryItem['stock'] as num).toDouble();
      if (stock + 0.000001 < quantity) throw StateError('Existencia insuficiente para esta refacción.');

      // A workshop part is an inventory issue only. Its value is already
      // included in the technician's quote and must never be billed twice.
      final cost = (inventoryItem['cost'] as num).toDouble();
      const normalizedPrice = 0.0;
      const lineTotal = 0.0;

      await tx.insert('order_parts', {
        'order_id': orderId,
        'item_id': itemId,
        'description': inventoryItem['name'],
        'quantity': quantity,
        'unit_cost': cost,
        'unit_price': normalizedPrice,
        'line_total': lineTotal,
        'created_at': now,
      });
      await tx.update('inventory_items', {
        'stock': stock - quantity, 'updated_at': now,
      }, where: 'id=?', whereArgs: [itemId]);
      await tx.update('service_orders', {'materials_reviewed_at': null}, where: 'id=?', whereArgs: [orderId]);
      await _recordInventoryMovement(
        tx, itemId, quantity, 'OUT',
        'Refacción utilizada en expediente ${orderRow['folio']} · incluida en cotización',
        now,
        relatedOrderId: orderId,
      );
      await tx.insert('audit_log', {
        'entity': 'service_order', 'entity_id': orderId,
        'action': 'PART_ADDED',
        'detail': '${inventoryItem['name']} · ${quantity.toString()} · solo salida de inventario; sin cargo adicional',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'order_part', 'entity_id': orderId,
        'operation': 'CREATE',
        'payload': jsonEncode({
          'order_id': orderId,
          'item_id': itemId,
          'description': inventoryItem['name'],
          'quantity': quantity,
          'unit_cost': cost,
          'unit_price': 0,
          'line_total': 0,
          'inventory_only': true,
          'billing_mode': 'INCLUDED_IN_QUOTE',
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }
  Future<List<Map<String, Object?>>> orderExternalParts(int orderId) async {
    requirePermission('orders.view');
    return db.query('order_external_parts', where: 'order_id=?', whereArgs: [orderId], orderBy: 'id DESC');
  }

  Future<List<Map<String, Object?>>> orderPartSupplierOptions() async {
    requirePermission('orders.manage');
    return db.query('suppliers', columns: ['id', 'name'], orderBy: 'name COLLATE NOCASE');
  }

  Future<void> addExternalOrderPart(
    int orderId, {
    required String description,
    required double quantity,
    required double unitPrice,
    String supplierName = '',
    int? supplierId,
  }) async {
    requirePermission('orders.manage');
    if (description.trim().isEmpty) throw ArgumentError('Describe la refacción externa.');
    if (!quantity.isFinite || quantity <= 0 || !unitPrice.isFinite || unitPrice < 0) {
      throw ArgumentError('La cantidad y el importe deben ser válidos.');
    }
    final now = _now();
    final lineTotal = FinancialRules.money(quantity * unitPrice);
    await db.transaction((tx) async {
      final rows = await tx.query('service_orders',
        columns: ['folio', 'status', 'authorization_status', 'labor', 'parts_total', 'discount'],
        where: 'id=?', whereArgs: [orderId], limit: 1);
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      final order = rows.first;
      final status = OrderWorkflow.normalizeStatus(order['status']?.toString() ?? '');
      if (order['authorization_status'] != 'APPROVED' || const {'ENTREGADO','CANCELADO'}.contains(status)) {
        throw StateError('La orden debe estar autorizada y abierta para agregar materiales.');
      }
      var resolvedSupplierId = supplierId;
      var resolvedSupplierName = supplierName.trim();
      if (resolvedSupplierId != null) {
        final supplier = await tx.query('suppliers', columns: ['id','name'],
          where: 'id=?', whereArgs: [resolvedSupplierId], limit: 1);
        if (supplier.isEmpty) throw StateError('El proveedor seleccionado ya no existe.');
        resolvedSupplierName = supplier.first['name']?.toString() ?? '';
      } else if (resolvedSupplierName.isNotEmpty) {
        final existing = await tx.query('suppliers', columns: ['id','name'],
          where: 'name=? COLLATE NOCASE', whereArgs: [resolvedSupplierName], limit: 1);
        if (existing.isNotEmpty) {
          resolvedSupplierId = existing.first['id'] as int;
          resolvedSupplierName = existing.first['name']?.toString() ?? resolvedSupplierName;
        } else {
          resolvedSupplierId = await tx.insert('suppliers', {
            'name': resolvedSupplierName, 'phone': '', 'whatsapp': '', 'email': '',
            'tax_id': '', 'address': '', 'notes': 'Alta automática desde refacción externa',
            'created_at': now, 'updated_at': now,
          });
          await tx.insert('sync_outbox', {
            'entity': 'supplier', 'entity_id': resolvedSupplierId, 'operation': 'CREATE',
            'payload': jsonEncode({'name': resolvedSupplierName, 'notes': 'Alta automática desde refacción externa'}),
            'created_at': now,
          });
        }
      }
      final partId = await tx.insert('order_external_parts', {
        'order_id': orderId, 'description': description.trim(), 'quantity': quantity,
        'supplier_id': resolvedSupplierId, 'supplier_name': resolvedSupplierName,
        'unit_cost': FinancialRules.money(unitPrice), 'line_total': lineTotal, 'created_at': now,
      });
      final newParts = FinancialRules.money((order['parts_total'] as num).toDouble() + lineTotal);
      final newTotal = OrderPartAccounting.orderTotal(
        labor: (order['labor'] as num).toDouble(),
        parts: newParts,
        discount: (order['discount'] as num).toDouble(),
      );
      await tx.update('service_orders', {
        'parts_total': newParts, 'total': newTotal, 'materials_reviewed_at': null,
      }, where: 'id=?', whereArgs: [orderId]);
      await tx.insert('audit_log', {
        'entity': 'service_order', 'entity_id': orderId, 'action': 'EXTERNAL_PART_ADDED',
        'detail': '${description.trim()} · ${quantity.toString()} · ${resolvedSupplierName.isEmpty ? 'Proveedor no especificado' : resolvedSupplierName} · ${lineTotal.toStringAsFixed(2)}',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'order_external_part', 'entity_id': orderId, 'operation': 'CREATE',
        'payload': jsonEncode({
          'id': partId, 'order_id': orderId, 'description': description.trim(),
          'quantity': quantity, 'supplier_id': resolvedSupplierId,
          'supplier_name': resolvedSupplierName, 'unit_cost': FinancialRules.money(unitPrice),
          'line_total': lineTotal, 'parts_total': newParts, 'total': newTotal,
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  Future<void> removeExternalOrderPart(int orderId, int partId) async {
    requirePermission('orders.manage');
    final now = _now();
    await db.transaction((tx) async {
      final orders = await tx.query('service_orders',
        columns: ['status','labor','parts_total','discount','paid'],
        where: 'id=?', whereArgs: [orderId], limit: 1);
      if (orders.isEmpty) throw StateError('Orden no encontrada.');
      final order = orders.first;
      final status = OrderWorkflow.normalizeStatus(order['status']?.toString() ?? '');
      if (const {'ENTREGADO','CANCELADO'}.contains(status)) throw StateError('El expediente ya está cerrado.');
      final rows = await tx.query('order_external_parts',
        where: 'id=? AND order_id=?', whereArgs: [partId,orderId], limit: 1);
      if (rows.isEmpty) throw StateError('La pieza externa ya no existe en el expediente.');
      final part = rows.first;
      final newParts = FinancialRules.money(((order['parts_total'] as num).toDouble() - (part['line_total'] as num).toDouble()).clamp(0.0,double.infinity).toDouble());
      final newTotal = OrderPartAccounting.orderTotal(
        labor: (order['labor'] as num).toDouble(), parts: newParts,
        discount: (order['discount'] as num).toDouble());
      if (newTotal + 0.01 < (order['paid'] as num).toDouble()) {
        throw StateError('No se puede quitar: el total quedaría por debajo de lo ya cobrado.');
      }
      await tx.delete('order_external_parts', where: 'id=?', whereArgs: [partId]);
      await tx.update('service_orders', {
        'parts_total': newParts, 'total': newTotal, 'materials_reviewed_at': null,
      }, where: 'id=?', whereArgs: [orderId]);
      await tx.insert('audit_log', {
        'entity':'service_order','entity_id':orderId,'action':'EXTERNAL_PART_REMOVED',
        'detail':'${part['description']} · ${part['quantity']} · ${part['supplier_name']}',
        'created_at':now,
      });
      await tx.insert('sync_outbox', {
        'entity':'order_external_part','entity_id':orderId,'operation':'DELETE',
        'payload':jsonEncode({'order_id':orderId,'external_part_id':partId,'parts_total':newParts,'total':newTotal}),
        'created_at':now,
      });
    });
    notifyDataChanged();
  }

  Future<void> confirmOrderMaterialsReview(int orderId) async {
    requirePermission('orders.manage');
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('service_orders', columns: ['status'],
        where: 'id=?', whereArgs: [orderId], limit: 1);
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      final status = OrderWorkflow.normalizeStatus(rows.first['status']?.toString() ?? '');
      if (const {'ENTREGADO','CANCELADO'}.contains(status)) {
        throw StateError('El expediente ya está cerrado.');
      }
      await tx.update('service_orders', {'materials_reviewed_at': now},
        where: 'id=?', whereArgs: [orderId]);
      await tx.insert('audit_log', {
        'entity': 'service_order', 'entity_id': orderId,
        'action': 'MATERIALS_REVIEWED',
        'detail': 'Refacciones y materiales verificados antes de liquidar.',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order', 'entity_id': orderId, 'operation': 'UPDATE',
        'payload': jsonEncode({'materials_reviewed_at': now}),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  Future<void> removeOrderPart(int orderId, int orderPartId) async {
    requirePermission('orders.manage');
    final now = _now();
    await db.transaction((tx) async {
      final orders = await tx.query(
        'service_orders',
        columns: ['folio', 'status', 'labor', 'parts_total', 'discount', 'paid'],
        where: 'id=?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (orders.isEmpty) throw StateError('Orden no encontrada.');
      final status = OrderWorkflow.normalizeStatus(orders.first['status']?.toString() ?? '');
      if (const {'ENTREGADO', 'CANCELADO'}.contains(status)) {
        throw StateError('No se pueden modificar refacciones de un expediente cerrado.');
      }
      final parts = await tx.query(
        'order_parts',
        where: 'id=? AND order_id=?',
        whereArgs: [orderPartId, orderId],
        limit: 1,
      );
      if (parts.isEmpty) throw StateError('La refacción ya no existe en este expediente.');
      final part = parts.first;
      final order = orders.first;
      final previousLineTotal = (part['line_total'] as num?)?.toDouble() ?? 0;
      final oldPartsTotal = (order['parts_total'] as num).toDouble();
      final newPartsTotal = FinancialRules.money((oldPartsTotal - previousLineTotal).clamp(0, double.infinity));
      final newTotal = OrderPartAccounting.orderTotal(
        labor: (order['labor'] as num).toDouble(),
        parts: newPartsTotal,
        discount: (order['discount'] as num).toDouble(),
      );
      final alreadyPaid = (order['paid'] as num).toDouble();
      if (newTotal + 0.01 < alreadyPaid) {
        throw StateError('No se puede quitar esta refacción porque el nuevo total quedaría por debajo de lo ya cobrado.');
      }
      if (previousLineTotal > 0) {
        await tx.update('service_orders', {
          'parts_total': newPartsTotal,
          'total': newTotal,
        }, where: 'id=?', whereArgs: [orderId]);
      }
      final itemId = part['item_id'] as int?;
      final quantity = (part['quantity'] as num).toDouble();
      if (itemId != null) {
        final items = await tx.query(
          'inventory_items',
          columns: ['stock'],
          where: 'id=?',
          whereArgs: [itemId],
          limit: 1,
        );
        if (items.isEmpty) throw StateError('No se encontró el artículo para devolver la existencia.');
        final stock = (items.first['stock'] as num).toDouble();
        await tx.update(
          'inventory_items',
          {'stock': stock + quantity, 'updated_at': now},
          where: 'id=?',
          whereArgs: [itemId],
        );
        await _recordInventoryMovement(
          tx,
          itemId,
          quantity,
          'IN',
          'Reverso de refacción del expediente ${orders.first['folio']}',
          now,
          relatedOrderId: orderId,
        );
      }
      await tx.delete('order_parts', where: 'id=?', whereArgs: [orderPartId]);
      await tx.insert('audit_log', {
        'entity': 'service_order',
        'entity_id': orderId,
        'action': 'PART_REMOVED',
        'detail': '${part['description']} · ${quantity.toString()} · existencia devuelta',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'order_part',
        'entity_id': orderId,
        'operation': 'DELETE',
        'payload': jsonEncode({
          'order_id': orderId,
          'order_part_id': orderPartId,
          'item_id': itemId,
          'quantity': quantity,
          'inventory_restore': true,
          'removed_line_total': previousLineTotal,
          'parts_total': newPartsTotal,
          'total': newTotal,
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  Future<void> authorizeOrder(
    int id, {
    required String authorizedBy,
    required String method,
    String note = '',
  }) async {
    requirePermission('orders.authorize');
    
    

    if (authorizedBy.trim().isEmpty) {
      throw ArgumentError('Registra quién autorizó el servicio.');
    }
    const methods = {'PRESENCIAL', 'LLAMADA', 'WHATSAPP', 'OTRO'};
    final normalizedMethod = method.trim().toUpperCase();
    if (!methods.contains(normalizedMethod)) {
      throw ArgumentError('Selecciona un medio de autorización válido.');
    }
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query(
        'service_orders',
        columns: ['folio', 'status'],
        where: 'id=?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      if (OrderWorkflow.normalizeStatus(rows.first['status']?.toString() ?? '') != 'ESPERANDO_AUTORIZACION') {
        throw StateError('La orden debe estar esperando autorización para registrar el consentimiento.');
      }
      await tx.update('service_orders', {
        'authorization_status': 'APPROVED',
        'authorized_at': now,
        'authorized_by': authorizedBy.trim(),
        'authorization_method': normalizedMethod,
        'authorization_note': note.trim(),
      }, where: 'id=?', whereArgs: [id]);
      await tx.insert('order_events', {
        'order_id': id,
        'from_status': 'ESPERA_AUTORIZACION',
        'to_status': 'ESPERA_AUTORIZACION',
        'description': 'Autorización del cliente registrada · ${authorizedBy.trim()} · $normalizedMethod',
        'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'service_order',
        'entity_id': id,
        'action': 'CUSTOMER_AUTHORIZED',
        'detail': '${authorizedBy.trim()} · $normalizedMethod · ${note.trim()}',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': id,
        'operation': 'CUSTOMER_AUTHORIZED',
        'payload': jsonEncode({
          'authorized_by': authorizedBy.trim(),
          'method': normalizedMethod,
          'note': note.trim(),
          'authorized_at': now,
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }
  Future<Map<String, Object?>?> latestDiagnosticReport(int orderId) async {
    requirePermission('orders.view');
    final rows = await db.query(
      'diagnostic_reports',
      where: 'order_id=?',
      whereArgs: [orderId],
      orderBy: 'id DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> saveDiagnosticReport(
    int orderId, {
    required bool repairable,
    required String findings,
    required String recommendation,
    String proposedService = '',
    double labor = 0,
    double parts = 0,
    double discount = 0,
  }) async {
    requirePermission('orders.manage');
    final values = [labor, parts, discount];
    if (values.any((value) => !value.isFinite || value < 0)) {
      throw ArgumentError('La cotización contiene importes no válidos.');
    }
    if (findings.trim().isEmpty) {
      throw ArgumentError('Describe al menos una falla encontrada.');
    }
    if (repairable && proposedService.trim().isEmpty) {
      throw ArgumentError('Selecciona el servicio que se propone realizar.');
    }
    final total = FinancialRules.money(labor + parts - discount);
    if (repairable && total <= 0) throw ArgumentError('La cotización debe ser mayor a cero.');
    if (discount > labor + parts) {
      throw ArgumentError('El descuento no puede superar la cotización.');
    }
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query(
        'service_orders',
        columns: ['folio', 'status', 'service_name'],
        where: 'id=?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      final status = OrderWorkflow.normalizeStatus(rows.first['status']?.toString() ?? '');
      if (status != 'DIAGNOSTICO' && status != 'ESPERANDO_AUTORIZACION') {
        throw StateError('El informe solo se puede emitir desde Diagnóstico o Esperando autorización.');
      }
      if (!repairable) {
        final deliveryEvidence = await tx.query(
          'evidences',
          columns: ['id'],
          where: 'order_id=? AND category=?',
          whereArgs: [orderId, 'ENTREGA'],
          limit: 1,
        );
        if (deliveryEvidence.isEmpty) {
          throw StateError('Antes de notificar un diagnóstico no reparable, registra una fotografía de cómo se entrega el equipo.');
        }
      }
      final outcome = repairable ? 'REPAIRABLE' : 'UNREPAIRABLE';
      final nextStatus = repairable ? 'ESPERANDO_AUTORIZACION' : 'NO_REPARABLE';
      final reportId = await tx.insert('diagnostic_reports', {
        'order_id': orderId,
        'outcome': outcome,
        'findings': findings.trim(),
        'recommendation': recommendation.trim(),
        'proposed_service': repairable ? proposedService.trim() : '',
        'quote_labor': repairable ? FinancialRules.money(labor) : 0,
        'quote_parts': repairable ? FinancialRules.money(parts) : 0,
        'quote_discount': repairable ? FinancialRules.money(discount) : 0,
        'quote_total': repairable ? total : 0,
        'report_status': 'READY',
        'created_at': now,
      });
      await tx.update('service_orders', {
        'diagnosis': findings.trim(),
        'status': nextStatus,
        'authorization_status': 'PENDING',
        'authorized_at': null,
        'authorized_by': '',
        'authorization_method': '',
        'authorization_note': '',
      }, where: 'id=?', whereArgs: [orderId]);
      await tx.insert('order_events', {
        'order_id': orderId,
        'from_status': OrderWorkflow.legacyStatus(status),
        'to_status': OrderWorkflow.legacyStatus(nextStatus),
        'description': repairable
            ? 'Diagnóstico enviado para autorización · Cotización ${FinancialRules.money(total)}'
            : 'Diagnóstico sin reparación viable · Se notificó al cliente para recoger el equipo.',
        'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'diagnostic_report',
        'entity_id': reportId,
        'action': 'CREATE',
        'detail': '${repairable ? 'REPARABLE' : 'NO_REPARABLE'} · ${findings.trim()}',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': orderId,
        'operation': 'UPDATE',
        'payload': jsonEncode({
          'status': OrderWorkflow.legacyStatus(nextStatus),
          'workflow_status': nextStatus,
          'diagnostic_report': {
            'id': reportId,
            'outcome': outcome,
            'findings': findings.trim(),
            'recommendation': recommendation.trim(),
            'proposed_service': repairable ? proposedService.trim() : '',
            'quote_labor': repairable ? FinancialRules.money(labor) : 0,
            'quote_parts': repairable ? FinancialRules.money(parts) : 0,
            'quote_discount': repairable ? FinancialRules.money(discount) : 0,
            'quote_total': repairable ? total : 0,
          },
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }


  Future<void> deliverUnrepairableOrder(int orderId, {
    required double diagnosticCharge,
    required String paymentMethod,
    String paymentReference = '',
  }) async {
    requirePermission('orders.manage');
    if (!diagnosticCharge.isFinite || diagnosticCharge < 0) {
      throw ArgumentError('El cobro de diagnóstico no es válido.');
    }
    final method = paymentMethod.trim().toUpperCase();
    if (!FinancialRules.paymentMethods.contains(method)) {
      throw ArgumentError('Selecciona un medio de pago válido.');
    }
    if (diagnosticCharge > 0) requirePermission('orders.pay');
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.rawQuery('''
        SELECT o.folio, o.status,
          EXISTS(SELECT 1 FROM diagnostic_reports dr
            WHERE dr.order_id=o.id AND UPPER(dr.outcome)='UNREPAIRABLE') AS has_unrepairable_report
        FROM service_orders o WHERE o.id=? LIMIT 1
      ''', [orderId]);
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      final currentStatus = OrderWorkflow.normalizeStatus(rows.first['status']?.toString() ?? '');
      final hasUnrepairableReport = (rows.first['has_unrepairable_report'] as num?)?.toInt() == 1;
      if (currentStatus != 'NO_REPARABLE' && !(currentStatus == 'LISTO' && hasUnrepairableReport)) {
        throw StateError('Solo se pueden devolver equipos con diagnóstico no reparable.');
      }
      final evidence = await tx.query('evidences', columns: ['id'],
        where: 'order_id=? AND category=?', whereArgs: [orderId, 'ENTREGA'], limit: 1);
      if (evidence.isEmpty) throw StateError('Registra la evidencia de entrega antes de devolver el equipo.');
      final amount = FinancialRules.money(diagnosticCharge);
      final enteredReference = method == 'EFECTIVO' ? '' : paymentReference.trim();
      if (amount > 0) {
        await tx.insert('payments', {'order_id': orderId, 'amount': amount,
          'method': method, 'reference': enteredReference,
          'notes': 'Cobro de diagnóstico de equipo no reparable.', 'created_at': now});
        await tx.insert('cash_movements', {'movement_type': 'IN', 'amount': amount,
          'concept': 'Diagnóstico no reparable ${rows.first['folio']}',
          'reference': enteredReference, 'payment_method': method,
          'related_order_id': orderId, 'created_at': now});
        await tx.insert('sync_outbox', {
          'entity': 'payment', 'entity_id': orderId, 'operation': 'CREATE',
          'payload': jsonEncode({'amount': amount, 'method': method,
            'reference': enteredReference, 'folio': rows.first['folio']}),
          'created_at': now,
        });
      }
      await tx.update('service_orders', {'status': 'ENTREGADO', 'delivered_at': now,
        'total': amount, 'paid': amount, 'deposit': amount, 'warranty_days': 0},
        where: 'id=?', whereArgs: [orderId]);
      await tx.insert('order_events', {'order_id': orderId, 'from_status': currentStatus,
        'to_status': 'ENTREGADO', 'description': amount > 0
          ? 'Equipo no reparable devuelto al cliente · diagnóstico cobrado ${amount.toStringAsFixed(2)}.'
          : 'Equipo no reparable devuelto al cliente · diagnóstico sin costo.',
        'created_at': now});
      await tx.insert('audit_log', {'entity': 'service_order', 'entity_id': orderId,
        'action': 'UNREPAIRABLE_DELIVERED', 'detail': 'Diagnóstico ${amount.toStringAsFixed(2)} · $method${enteredReference.isEmpty ? '' : ' · Ref. $enteredReference'}',
        'created_at': now});
      await tx.insert('sync_outbox', {'entity': 'service_order', 'entity_id': orderId,
        'operation': 'UPDATE', 'payload': jsonEncode({'status': 'ENTREGADO',
          'workflow_status': 'ENTREGADO', 'total': amount, 'paid': amount,
          'unrepairable_delivered': true, 'diagnostic_charge': amount}), 'created_at': now});
    });
    notifyDataChanged();
  }

  Future<void> markDiagnosticReportSent(int reportId) async {
    requirePermission('orders.manage');
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('diagnostic_reports', columns: ['order_id'], where: 'id=?', whereArgs: [reportId], limit: 1);
      if (rows.isEmpty) throw StateError('No se encontró el informe de diagnóstico.');
      await tx.update('diagnostic_reports', {'report_status': 'OPENED', 'sent_at': now}, where: 'id=?', whereArgs: [reportId]);
      await tx.insert('audit_log', {'entity': 'diagnostic_report', 'entity_id': reportId, 'action': 'WHATSAPP_OPENED', 'detail': 'Se abrió WhatsApp para enviar el informe.', 'created_at': now});
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': rows.first['order_id'],
        'operation': 'UPDATE',
        'payload': jsonEncode({'diagnostic_report_opened_at': now}),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  Future<void> updateDiagnosis(int id, String diagnosis, String notes) async {
    requirePermission('orders.manage');
    
    

    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('service_orders',
        columns: ['status'], where: 'id=?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      if (const {'ENTREGADO', 'CANCELADO'}.contains(rows.first['status'])) {
        throw StateError('No se puede modificar el diagnóstico de una orden cerrada.');
      }
      await tx.update('service_orders', {
        'diagnosis': diagnosis.trim(), 'notes': notes.trim(),
      }, where: 'id=?', whereArgs: [id]);
      await tx.insert('order_events', {
        'order_id': id, 'from_status': null, 'to_status': null,
        'description': 'Diagnóstico o notas actualizadas', 'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'service_order', 'entity_id': id,
        'action': 'DIAGNOSIS_UPDATE', 'detail': diagnosis.trim(),
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order', 'entity_id': id,
        'operation': 'DIAGNOSIS_UPDATE',
        'payload': jsonEncode({'diagnosis': diagnosis.trim(), 'notes': notes.trim()}),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }
  Future<void> reconcileEvidenceCompliance(int orderId) async {
    final orders = await db.query('service_orders',
      columns: ['status', 'service_name', 'evidence_missing_categories'],
      where: 'id=?', whereArgs: [orderId], limit: 1);
    if (orders.isEmpty) return;
    final status = OrderWorkflow.normalizeStatus(orders.first['status']?.toString() ?? '');
    if (!const {'ENTREGADO', 'CANCELADO'}.contains(status)) return;
    final evidence = await db.query('evidences', columns: ['category'],
      where: 'order_id=?', whereArgs: [orderId]);
    final categories = evidence.map((row) => row['category']?.toString() ?? '').toSet();
    final hasReception = categories.contains('RECEPCION') || categories.contains('DAÑO_PREVIO');
    final required = <String>{
      if (!hasReception) 'RECEPCION',
      'ENTREGA',
      if (orders.first['service_name']?.toString() == 'Diagnóstico') 'DIAGNOSTICO',
    };
    final extraCount = Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM extra_findings WHERE order_id=?', [orderId])) ?? 0;
    if (extraCount > 0) required.add('HALLAZGO_ADICIONAL');
    final missing = required.where((category) => !categories.contains(category)).toList()..sort();
    final encoded = jsonEncode(missing);
    if ((orders.first['evidence_missing_categories']?.toString() ?? '[]') == encoded) return;
    await db.update('service_orders', {
      'evidence_missing_categories': encoded,
      if (missing.isEmpty) 'evidence_notice_deleted_at': null,
      if (missing.isEmpty) 'evidence_notice_deleted_by': null,
    }, where: 'id=?', whereArgs: [orderId]);
    await db.insert('audit_log', {
      'entity': 'service_order', 'entity_id': orderId,
      'action': 'EVIDENCE_COMPLIANCE_RECONCILED',
      'detail': 'Evidencias faltantes recalculadas: ${missing.isEmpty ? 'ninguna' : missing.join(', ')}',
      'created_at': _now(),
    });
  }

  Future<void> setOrderStatus(
    int id,
    String next, {
    String note = '',
    bool allowMissingDeliveryEvidence = false,
  }) async {
    requirePermission('orders.manage');
    final canonicalNext = OrderWorkflow.normalizeStatus(next);
    if (allowMissingDeliveryEvidence &&
        !const {'LISTO', 'ENTREGADO'}.contains(canonicalNext)) {
      throw StateError('La excepción de evidencia solo aplica al cierre o entrega de una orden.');
    }
    if (canonicalNext == 'CANCELADO') {
      throw StateError('Usa la acción Cancelar orden para registrar motivo y reembolso.');
    }
    final current = await order(id);
    if (current == null) throw StateError('No se encontró el expediente.');
    final old = OrderWorkflow.normalizeStatus(current['status']?.toString() ?? '');
    if (!OrderWorkflow.canTransition(old, canonicalNext)) {
      throw StateError('No se permite pasar de ${OrderWorkflow.label(old)} a ${OrderWorkflow.label(canonicalNext)}.');
    }
    if (old == canonicalNext) return;
    if (canonicalNext == 'ESPERANDO_AUTORIZACION') {
      final report = await latestDiagnosticReport(id);
      if (report == null || !const {'READY', 'OPENED'}.contains(report['report_status'])) {
        throw StateError('Primero finaliza el diagnóstico y guarda el informe para el cliente.');
      }
    }
    if (canonicalNext == 'ENTREGADO') {
      final total = (current['total'] as num?)?.toDouble() ?? 0;
      final balance = FinancialRules.money(total - ((current['paid'] as num?)?.toDouble() ?? 0));
      // A non-repairable diagnostic has no service charge and no warranty to activate.
      if (total > 0.01) {
        if (balance > 0.01) throw StateError('Primero liquida el servicio antes de registrar la entrega física.');
        final settled = await orderWarrantyRecordCount(id);
        if (settled == 0) throw StateError('Primero finaliza la liquidación y registra la garantía del servicio.');
      }
    }
    if (canonicalNext == 'LISTO') {
      final deliveryEvidence = await db.query(
        'evidences',
        columns: ['id'],
        where: 'order_id=? AND category=?',
        whereArgs: [id, 'ENTREGA'],
        limit: 1,
      );
      if (deliveryEvidence.isEmpty && !allowMissingDeliveryEvidence) {
        throw StateError('Antes de notificar al cliente, registra al menos una fotografía de cómo se entrega el equipo.');
      }
      final pendingFindings = await db.query(
        'extra_findings',
        columns: ['id'],
        where: 'order_id=? AND status=?',
        whereArgs: [id, 'PENDING'],
      );
      if (pendingFindings.isNotEmpty) {
        throw StateError('Hay fallas adicionales pendientes de autorización. Registra la respuesta del cliente antes de finalizar.');
      }
    }
    final legacyPresetService = canonicalNext == 'EN_REPARACION' &&
        old == 'REGISTRADO' &&
        current['service_name']?.toString() != 'Diagnóstico';
    if (canonicalNext == 'EN_REPARACION' &&
        current['authorization_status'] != 'APPROVED' &&
        !legacyPresetService) {
      throw StateError('Primero registra la autorización del cliente.');
    }
    if (canonicalNext == 'EN_REPARACION' &&
        current['service_name']?.toString() == 'Diagnóstico') {
      throw StateError('Primero convierte el diagnóstico al servicio autorizado y registra su cotización.');
    }
    final now = _now();
    await db.transaction((tx) async {
      await tx.update('service_orders', {
        'status': canonicalNext,
        if (legacyPresetService) 'authorization_status': 'APPROVED',
        if (legacyPresetService) 'authorized_at': now,
        if (legacyPresetService) 'authorized_by': 'Preautorización por servicio seleccionado',
        if (legacyPresetService) 'authorization_method': 'SERVICIO_PREAUTORIZADO',
        if (legacyPresetService) 'authorization_note': 'Orden heredada con servicio preestablecido; se continúa el trabajo sin solicitar autorización de diagnóstico.',
        if (canonicalNext == 'ENTREGADO') 'delivered_at': now,
        if (canonicalNext == 'ESPERANDO_AUTORIZACION') 'authorization_status': 'PENDING',
        if (canonicalNext == 'ESPERANDO_AUTORIZACION') 'authorized_at': null,
        if (canonicalNext == 'ESPERANDO_AUTORIZACION') 'authorized_by': '',
        if (canonicalNext == 'ESPERANDO_AUTORIZACION') 'authorization_method': '',
        if (canonicalNext == 'ESPERANDO_AUTORIZACION') 'authorization_note': '',
        if (canonicalNext != 'EN_REPARACION') 'operational_stage': '',
      }, where: 'id=?', whereArgs: [id]);
      await tx.insert('order_events', {
        'order_id': id, 'from_status': OrderWorkflow.legacyStatus(old), 'to_status': OrderWorkflow.legacyStatus(canonicalNext),
        'description': note.trim().isEmpty ? OrderWorkflow.description(canonicalNext) : note.trim(),
        'created_at': now,
      });
      if (canonicalNext == 'LISTO') {
        await tx.insert('whatsapp_events', {'order_id': id, 'event_type': 'READY', 'message': 'Tu equipo está listo para recoger. Folio ${current['folio']}.', 'created_at': now});
      }
      if (allowMissingDeliveryEvidence) {
        final actor = _authenticatedUser;
        final operator = actor?.displayName ?? 'Usuario no identificado';
        final detail = 'Continuó sin evidencia fotográfica de entrega bajo responsabilidad de $operator (usuario: ${actor?.username ?? 'desconocido'}, ID: ${actor?.id ?? 'N/D'}, rol: ${actor?.role ?? 'N/D'}). Nota: ${note.trim().isEmpty ? 'Sin nota adicional.' : note.trim()}';
        await tx.insert('audit_log', {
          'entity': 'service_order',
          'entity_id': id,
          'action': 'DELIVERY_WITHOUT_EVIDENCE',
          'detail': detail,
          'created_at': now,
        });
        await tx.insert('sync_outbox', {
          'entity': 'service_order',
          'entity_id': id,
          'operation': 'DELIVERY_WITHOUT_EVIDENCE',
          'payload': jsonEncode({
            'folio': current['folio'],
            'operator': operator,
            'operator_user_id': actor?.id,
            'operator_username': actor?.username,
            'operator_role': actor?.role,
            'status': canonicalNext,
            'reason': note.trim(),
            'evidence_missing': true,
            'recorded_at': now,
          }),
          'created_at': now,
        });
      }
      if (canonicalNext == 'ENTREGADO') {
        final evidenceRows = await tx.query(
          'evidences',
          columns: ['category'],
          where: 'order_id=?',
          whereArgs: [id],
        );
        final categories = evidenceRows.map((row) => row['category']?.toString() ?? '').toSet();
        final required = <String>{
          'RECEPCION',
          'ENTREGA',
          if (current['service_name']?.toString() == 'Diagnóstico') 'DIAGNOSTICO',
        };
        final extraCount = Sqflite.firstIntValue(await tx.rawQuery(
          "SELECT COUNT(*) FROM extra_findings WHERE order_id=?",
          [id],
        )) ?? 0;
        if (extraCount > 0) required.add('HALLAZGO_ADICIONAL');
        final missing = required.difference(categories).toList()..sort();
        await tx.update('service_orders', {
          'evidence_missing_categories': jsonEncode(missing),
          'evidence_locked_at': now,
        }, where: 'id=?', whereArgs: [id]);
        if (missing.isNotEmpty) {
          await tx.insert('audit_log', {
            'entity': 'service_order',
            'entity_id': id,
            'action': 'EVIDENCE_COMPLIANCE_MISSING',
            'detail': 'Evidencias faltantes al cerrar: ${missing.join(', ')}',
            'created_at': now,
          });
        }
        final reports = await tx.query(
          'diagnostic_reports',
          columns: ['outcome'],
          where: 'order_id=?',
          whereArgs: [id],
          orderBy: 'id DESC',
          limit: 1,
        );
        final noRepair = reports.isNotEmpty && reports.first['outcome'] == 'UNREPAIRABLE';
        if (!noRepair) {
          final days = (current['warranty_days'] as num?)?.toInt() ?? 0;
          final receivedAt = current['received_at']?.toString();
          if (receivedAt == null || receivedAt.isEmpty) {
            throw StateError('No se encontró la fecha original de recepción para activar la garantía.');
          }
          final start = DateTime.parse(receivedAt);
          final end = start.add(Duration(days: days)).toIso8601String();
          final existingWarranty = await tx.query(
            'warranties',
            columns: ['id'],
            where: 'order_id=?',
            whereArgs: [id],
            orderBy: 'id DESC',
            limit: 1,
          );
          final warrantyData = {
            'starts_at': start.toIso8601String(),
            'ends_at': end,
            'days': days,
            'terms': days == 0
                ? 'Sin garantía asignada para este servicio.'
                : 'Garantía conforme a las condiciones registradas en el expediente.',
            'status': days == 0
                ? 'SIN_GARANTIA'
                : (DateTime.now().isAfter(DateTime.parse(end)) ? 'VENCIDA' : 'VIGENTE'),
          };
          if (existingWarranty.isEmpty) {
            await tx.insert('warranties', {'order_id': id, ...warrantyData});
          } else {
            await tx.update('warranties', warrantyData,
                where: 'id=?', whereArgs: [existingWarranty.first['id']]);
          }
        }
        await tx.insert('whatsapp_events', {
          'order_id': id,
          'event_type': noRepair ? 'PICKED_UP_NO_REPAIR' : 'DELIVERED',
          'message': noRepair
              ? 'El equipo del folio ${current['folio']} fue recogido después del diagnóstico. No se realizó reparación.'
              : 'Gracias por tu compra. Adjuntamos el comprobante y condiciones de garantía del folio ${current['folio']}.',
          'created_at': now,
        });
      }
      await tx.insert('audit_log', {'entity': 'service_order', 'entity_id': id, 'action': 'STATUS_CHANGE', 'detail': '$old → $canonicalNext', 'created_at': now});
      await tx.insert('sync_outbox', {
        'entity': 'service_order', 'entity_id': id, 'operation': 'STATUS_CHANGE',
        'payload': jsonEncode({
          'from': OrderWorkflow.legacyStatus(old),
          'to': OrderWorkflow.legacyStatus(canonicalNext),
          'workflow_from': old, 'workflow_to': canonicalNext, 'note': note,
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  /// Records parts-waiting / testing information without changing the main workflow state.
  Future<void> setOrderOperationalStage(int id, {required String stage, String note = ''}) async {
    requirePermission('orders.manage');
    const allowed = {'', 'ESPERA_REFACCION', 'PRUEBAS'};
    if (!allowed.contains(stage)) throw ArgumentError('Información operativa no válida.');
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('service_orders', columns: ['status'], where: 'id=?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      final status = OrderWorkflow.normalizeStatus(rows.first['status']?.toString() ?? '');
      if (status != 'EN_REPARACION') throw StateError('La información de refacciones y pruebas solo aplica durante la reparación.');
      await tx.update('service_orders', {'operational_stage': stage}, where: 'id=?', whereArgs: [id]);
      final description = switch (stage) {
        'ESPERA_REFACCION' => 'Información operativa: esperando refacción',
        'PRUEBAS' => 'Información operativa: equipo en pruebas',
        _ => 'Información operativa: sin espera de refacción ni pruebas pendientes',
      };
      await tx.insert('order_events', {'order_id': id, 'from_status': OrderWorkflow.legacyStatus(status), 'to_status': OrderWorkflow.legacyStatus(status), 'description': note.trim().isEmpty ? description : '$description · ${note.trim()}', 'created_at': now});
      await tx.insert('audit_log', {'entity': 'service_order', 'entity_id': id, 'action': 'OPERATIONAL_STAGE', 'detail': '$stage · ${note.trim()}', 'created_at': now});
      await tx.insert('sync_outbox', {
        'entity': 'service_order', 'entity_id': id, 'operation': 'OPERATIONAL_STAGE',
        'payload': jsonEncode({'status': 'REPARACION', 'workflow_status': 'EN_REPARACION', 'operational_stage': stage, 'note': note.trim()}),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }
  Future<List<Map<String, Object?>>> orderPayments(int orderId) {
    requirePermission('orders.payments.view'); return db.query('payments', where: 'order_id=?', whereArgs: [orderId], orderBy: 'id DESC'); }
  Future<List<Map<String, Object?>>> orderRefunds(int orderId) {
    requirePermission('orders.payments.view'); return db.query('order_refunds', where: 'order_id=?', whereArgs: [orderId], orderBy: 'id DESC'); }
  Future<void> cancelOrder(
    int orderId, {
    required String refundMethod,
    required String reason,
  }) async {
    requirePermission('orders.cancel');
    
    
    
    


    if (reason.trim().isEmpty) throw ArgumentError('Indica el motivo de cancelación.');
    final method = refundMethod.trim().toUpperCase();
    if (!FinancialRules.paymentMethods.contains(method)) {
      throw ArgumentError('Selecciona un medio de reembolso válido.');
    }
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('service_orders',
        columns: ['folio', 'status', 'paid', 'refunded_total', 'service_name'],
        where: 'id=?', whereArgs: [orderId], limit: 1);
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      final row = rows.first;
      final status = row['status'] as String;
      if (status == 'CANCELADO') throw StateError('La orden ya está cancelada.');
      if (status == 'ENTREGADO') {
        throw StateError('Una orden entregada no se cancela desde este flujo. Atiéndela mediante garantía o devolución.');
      }
      final paid = (row['paid'] as num).toDouble();
      final previousRefunds = (row['refunded_total'] as num).toDouble();
      // service_orders.paid is stored as the net amount still held by the
      // workshop. Earlier refunds have already been deducted from it.
      final refund = FinancialRules.money(
        paid.clamp(0.0, double.infinity).toDouble(),
      );
      if (refund > 0) {
        await tx.insert('order_refunds', {
          'order_id': orderId, 'amount': refund, 'method': method,
          'reason': reason.trim(), 'created_at': now,
        });
        await tx.insert('cash_movements', {
          'movement_type': 'OUT', 'amount': refund,
          'concept': 'Reembolso de orden ${row['folio']}',
          'reference': method, 'payment_method': method,
          'related_order_id': orderId, 'created_at': now,
        });
      }
      final evidenceRows = await tx.query(
        'evidences',
        columns: ['category'],
        where: 'order_id=?',
        whereArgs: [orderId],
      );
      final categories = evidenceRows.map((row) => row['category']?.toString() ?? '').toSet();
      final required = <String>{
        'DAÑO_PREVIO',
        if (row['service_name']?.toString() == 'Diagnóstico') 'DIAGNOSTICO',
      };
      final extraCount = Sqflite.firstIntValue(await tx.rawQuery(
        'SELECT COUNT(*) FROM extra_findings WHERE order_id=?',
        [orderId],
      )) ?? 0;
      if (extraCount > 0) required.add('HALLAZGO_ADICIONAL');
      final missing = required.difference(categories).toList()..sort();
      await tx.update('service_orders', {
        'status': 'CANCELADO',
        'paid': FinancialRules.money((paid - refund).clamp(0.0, double.infinity).toDouble()),
        'refunded_total': previousRefunds + refund,
        'evidence_missing_categories': jsonEncode(missing),
        'evidence_locked_at': now,
      }, where: 'id=?', whereArgs: [orderId]);
      await tx.insert('order_events', {
        'order_id': orderId, 'from_status': OrderWorkflow.legacyStatus(status), 'to_status': 'CANCELADO',
        'description': 'Orden cancelada · ${reason.trim()} · Reembolso ${refund.toStringAsFixed(2)}',
        'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'service_order', 'entity_id': orderId,
        'action': 'CANCEL_WITH_REFUND',
        'detail': '${row['folio']} · reembolso $refund · $method · ${reason.trim()}',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order', 'entity_id': orderId,
        'operation': 'CANCEL_WITH_REFUND',
        'payload': jsonEncode({
          'folio': row['folio'], 'refund': refund,
          'method': method, 'reason': reason.trim(),
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }
  Future<List<Map<String, Object?>>> orderEvents(int id) {
    requirePermission('orders.view'); return db.query('order_events', where: 'order_id=?', whereArgs: [id], orderBy: 'id DESC'); }
  Future<List<Map<String, Object?>>> orderEvidence(int id) async {
    requirePermission('orders.view');
    final current = await db.query(
      'service_orders',
      columns: ['status'],
      where: 'id=?',
      whereArgs: [id],
      limit: 1,
    );
    if (current.isEmpty) throw StateError('No se encontró el expediente.');
    final closed = const {'ENTREGADO', 'CANCELADO'}.contains(current.first['status']);
    if (closed) requirePermission('orders.evidence.admin');
    return db.query('evidences', where: 'order_id=?', whereArgs: [id], orderBy: 'id DESC');
  }

  Future<void> deleteOrderEvidence(int evidenceId) async {
    requirePermission('orders.evidence.admin');
    var removedFilePath = '';
    await db.transaction((tx) async {
      final rows = await tx.rawQuery('''
        SELECT e.id, e.order_id, e.file_path, o.status
        FROM evidences e JOIN service_orders o ON o.id=e.order_id
        WHERE e.id=? LIMIT 1
      ''', [evidenceId]);
      if (rows.isEmpty) throw StateError('No se encontró la evidencia.');
      if (!const {'ENTREGADO', 'CANCELADO'}.contains(rows.first['status'])) {
        throw StateError('Las evidencias solo pueden eliminarse con permiso de administrador después de cerrar el expediente.');
      }
      removedFilePath = rows.first['file_path']?.toString() ?? '';
      await tx.delete('evidences', where: 'id=?', whereArgs: [evidenceId]);
      await tx.insert('audit_log', {
        'entity': 'evidence',
        'entity_id': evidenceId,
        'action': 'ADMIN_DELETE',
        'detail': 'Evidencia eliminada de expediente cerrado.',
        'created_at': _now(),
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': rows.first['order_id'],
        'operation': 'UPDATE',
        'payload': jsonEncode({'evidence_removed': evidenceId}),
        'created_at': _now(),
      });
    });
    if (removedFilePath.isNotEmpty) {
      try {
        final file = File(removedFilePath);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // The database and sync record remain authoritative if storage cleanup fails.
      }
    }
    notifyDataChanged();
  }

  Future<void> deleteEvidenceComplianceNotice(int orderId) async {
    requirePermission('orders.evidence.admin');
    final now = _now();
    final rows = await db.query(
      'service_orders',
      columns: ['evidence_missing_categories'],
      where: 'id=?',
      whereArgs: [orderId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('No se encontró el expediente.');
    final missing = jsonDecode((rows.first['evidence_missing_categories'] as String?) ?? '[]');
    if (missing is! List || missing.isEmpty) return;
    await db.update('service_orders', {
      'evidence_notice_deleted_at': now,
      'evidence_notice_deleted_by': _authenticatedUser?.displayName ?? 'Administrador',
    }, where: 'id=?', whereArgs: [orderId]);
    await db.insert('audit_log', {
      'entity': 'service_order',
      'entity_id': orderId,
      'action': 'EVIDENCE_NOTICE_ADMIN_DELETE',
      'detail': 'Aviso de evidencias faltantes eliminado por administrador.',
      'created_at': now,
    });
    await db.insert('sync_outbox', {
      'entity': 'service_order',
      'entity_id': orderId,
      'operation': 'UPDATE',
      'payload': jsonEncode({
        'evidence_notice_deleted_at': now,
        'evidence_notice_deleted_by': _authenticatedUser?.displayName ?? 'Administrador',
      }),
      'created_at': now,
    });
    notifyDataChanged();
  }

  Future<void> addEvidence(int orderId, String path, String caption, {String category = 'GENERAL'}) async {
    requirePermission('orders.manage');
    if (path.trim().isEmpty) {
      throw ArgumentError('Selecciona una fotografía para guardar.');
    }
    final file = File(path);
    if (!await file.exists()) {
      throw StateError('El archivo de evidencia ya no existe.');
    }
    final fileSize = await file.length();
    if (fileSize < 1 || fileSize > 20 * 1024 * 1024) {
      throw StateError('La evidencia debe pesar entre 1 byte y 20 MB.');
    }

    final now = _now();
    late final int id;
    await db.transaction((tx) async {
      final orderRows = await tx.query(
        'service_orders',
        columns: ['status', 'evidence_locked_at'],
        where: 'id=?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (orderRows.isEmpty) throw StateError('No se encontró el expediente.');
      if (const {'ENTREGADO', 'CANCELADO'}.contains(orderRows.first['status']) ||
          (orderRows.first['evidence_locked_at'] as String?)?.isNotEmpty == true) {
        throw StateError('El expediente está cerrado. Ya no se pueden agregar evidencias.');
      }
      id = await tx.insert('evidences', {
        'order_id': orderId,
        'file_path': path,
        'caption': caption.trim(),
        'kind': 'photo',
        'category': category,
        'created_at': now,
      });
      await tx.insert('audit_log', {
        'entity': 'evidence',
        'entity_id': id,
        'action': 'CREATE',
        'detail': caption.trim(),
        'created_at': now,
      });
      // Evidence metadata travels with the immutable service-order aggregate.
      // File bytes are handled by the dedicated attachment transfer phase.
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': orderId,
        'operation': 'UPDATE',
        'payload': jsonEncode({'evidence_added': id, 'category': category}),
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'evidence',
        'entity_id': id,
        'operation': 'CREATE',
        'payload': jsonEncode({
          'order_id': orderId,
          '_lectura_evidence_transfer_version': 1,
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }
  Future<void> addOrderPayment(
    int orderId,
    double amount,
    String method, {
    String reference = '',
    String notes = '',
    List<Map<String, Object?>>? paymentBreakdown,
  }) async {
    requirePermission('orders.pay');
    
    

    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('El importe debe ser mayor a cero y válido.');
    }
    final tender = FinancialRules.normalizePayments(
      total: FinancialRules.money(amount),
      fallbackMethod: method,
      payments: paymentBreakdown,
    );
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query(
        'service_orders',
        columns: ['paid', 'total', 'folio', 'status'],
        where: 'id=?', whereArgs: [orderId], limit: 1,
      );
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      if (const {'CANCELADO', 'ENTREGADO'}.contains(rows.first['status'])) {
        throw StateError('No se pueden registrar pagos en una orden cerrada.');
      }
      final paid = (rows.first['paid'] as num).toDouble();
      final total = (rows.first['total'] as num).toDouble();
      if (FinancialRules.money(amount) > total - paid + 0.01) {
        throw StateError('El pago supera el saldo pendiente.');
      }
      final storedMethod = tender.length > 1 ? 'MIXTO' : tender.first['method'] as String;
      for (final part in tender) {
        final partMethod = part['method'] as String;
        final partAmount = part['amount'] as double;
        await tx.insert('payments', {
          'order_id': orderId, 'amount': partAmount, 'method': partMethod,
          'reference': reference.trim(), 'notes': notes.trim(), 'created_at': now,
        });
        await tx.insert('cash_movements', {
          'movement_type': 'IN', 'amount': partAmount,
          'concept': 'Pago de reparación ${rows.first['folio']}',
          'reference': reference.trim().isEmpty ? partMethod : reference.trim(),
          'created_at': now, 'related_order_id': orderId,
          'payment_method': partMethod,
        });
      }
      await tx.update('service_orders', {
        'paid': FinancialRules.money(paid + amount),
      }, where: 'id=?', whereArgs: [orderId]);
      await tx.insert('audit_log', {
        'entity': 'payment', 'entity_id': orderId, 'action': 'CREATE',
        'detail': '${FinancialRules.money(amount)} · $storedMethod', 'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'payment', 'entity_id': orderId, 'operation': 'CREATE',
        'payload': jsonEncode({
          'amount': FinancialRules.money(amount), 'method': storedMethod,
          'breakdown': tender, 'reference': reference.trim(),
        }),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }

  Future<int> orderWarrantyRecordCount(int orderId) async {
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM warranties WHERE order_id=?', [orderId],
    )) ?? 0;
  }

  Future<void> activateOrderWarranty(
    int orderId, {
    required int days,
    required String terms,
    String typeId = '',
    String typeName = '',
    String coverage = '',
    String claimProcess = '',
    String resolution = '',
    String conditions = '',
  }) async {
    requirePermission('orders.pay');
    if (days < 0 || days > 3650) throw ArgumentError('La garantía debe estar entre 0 y 3650 días.');
    final now = _now();
    await db.transaction((tx) async {
      final rows = await tx.query('service_orders',
        columns: ['status', 'total', 'paid', 'folio'],
        where: 'id=?', whereArgs: [orderId], limit: 1);
      if (rows.isEmpty) throw StateError('Orden no encontrada.');
      final row = rows.first;
      if (row['status'] != 'LISTO') throw StateError('La garantía solo se activa al liquidar un servicio listo.');
      final total = (row['total'] as num).toDouble();
      final paid = (row['paid'] as num).toDouble();
      if (FinancialRules.money(total - paid) > 0.01) throw StateError('Primero liquida el saldo del servicio.');
      await tx.update('service_orders', {
        'warranty_days': days,
        'warranty_type_id': typeId,
        'warranty_type_name': typeName,
        'warranty_coverage': coverage,
        'warranty_claim_process': claimProcess,
        'warranty_resolution': resolution,
        'warranty_conditions': conditions.isNotEmpty ? conditions : terms,
      }, where: 'id=?', whereArgs: [orderId]);
      await tx.delete('warranties', where: 'order_id=?', whereArgs: [orderId]);
      final end = DateTime.parse(now).add(Duration(days: days)).toIso8601String();
      await tx.insert('warranties', {
        'order_id': orderId, 'starts_at': now, 'ends_at': end,
        'days': days,
        'terms': days == 0 ? 'Servicio liquidado sin garantía.' : (terms.trim().isEmpty ? 'Garantía conforme a las condiciones del taller.' : terms.trim()),
        'status': days > 0 ? 'VIGENTE' : 'SIN_GARANTIA',
        'type_id': typeId, 'type_name': typeName, 'coverage': coverage,
        'claim_process': claimProcess, 'resolution': resolution,
        'conditions': conditions.isNotEmpty ? conditions : terms.trim(),
      });
      await tx.insert('audit_log', {
        'entity': 'warranty', 'entity_id': orderId,
        'action': days > 0 ? 'ACTIVATED' : 'NO_WARRANTY',
        'detail': days > 0 ? '$days días · ${terms.trim()}' : 'Servicio liquidado sin garantía.',
        'created_at': now,
      });
      await tx.insert('sync_outbox', {
        'entity': 'service_order', 'entity_id': orderId,
        'operation': 'WARRANTY_ACTIVATED',
        'payload': jsonEncode({'warranty_days': days, 'warranty_terms': terms.trim(), 'starts_at': now}),
        'created_at': now,
      });
    });
    notifyDataChanged();
  }




  Future<void> deleteOrderPermanently(int orderId) async {
    requirePermission('orders.delete');
    final evidencePaths = <String>[];
    final now = _now();
    late String folio;
    await db.transaction((tx) async {
      final rows = await tx.rawQuery('''
        SELECT o.*, c.name client_name, d.brand, d.model, d.imei,
          w.starts_at warranty_starts_at, w.ends_at warranty_ends_at,
          w.terms warranty_terms, w.type_name warranty_type_name,
          w.coverage warranty_coverage, w.claim_process warranty_claim_process,
          w.resolution warranty_resolution, w.conditions warranty_conditions
        FROM service_orders o
        JOIN clients c ON c.id=o.client_id
        LEFT JOIN devices d ON d.id=o.device_id
        LEFT JOIN warranties w ON w.order_id=o.id
        WHERE o.id=? LIMIT 1
      ''', [orderId]);
      if (rows.isEmpty) throw StateError('El expediente ya no existe.');
      final orderRow = rows.first;
      folio = orderRow['folio']?.toString() ?? '';
      final purgeAt = DateTime.parse(now).add(const Duration(days: 5)).toIso8601String();
      await tx.insert('deleted_order_history', {
        'original_order_id': orderId,
        'client_id': orderRow['client_id'],
        'device_id': orderRow['device_id'],
        'folio': folio,
        'client_name': orderRow['client_name'] ?? '',
        'brand': orderRow['brand'] ?? '',
        'model': orderRow['model'] ?? '',
        'imei': orderRow['imei'] ?? '',
        'service_name': orderRow['service_name'] ?? '',
        'status': orderRow['status'] ?? '',
        'failure_description': orderRow['failure_description'] ?? '',
        'received_at': orderRow['received_at'] ?? '',
        'delivered_at': orderRow['delivered_at'] ?? '',
        'total': orderRow['total'] ?? 0,
        'paid': orderRow['paid'] ?? 0,
        'warranty_days': orderRow['warranty_days'] ?? 0,
        'warranty_starts_at': orderRow['warranty_starts_at'] ?? '',
        'warranty_ends_at': orderRow['warranty_ends_at'] ?? '',
        'warranty_terms': orderRow['warranty_terms'] ?? '',
        'warranty_type_name': orderRow['warranty_type_name'] ?? '',
        'warranty_coverage': orderRow['warranty_coverage'] ?? '',
        'warranty_claim_process': orderRow['warranty_claim_process'] ?? '',
        'warranty_resolution': orderRow['warranty_resolution'] ?? '',
        'warranty_conditions': orderRow['warranty_conditions'] ?? '',
        'deleted_at': now,
        'purge_at': purgeAt,
      });

      final evidenceRows = await tx.query(
        'evidences',
        columns: ['id', 'file_path'],
        where: 'order_id=?',
        whereArgs: [orderId],
      );
      evidencePaths.addAll(evidenceRows
          .map((row) => row['file_path']?.toString() ?? '')
          .where((path) => path.isNotEmpty));
      for (final evidence in evidenceRows) {
        final evidenceId = (evidence['id'] as num).toInt();
        await tx.delete('sync_outbox',
          where: "entity='evidence' AND entity_id=?",
          whereArgs: [evidenceId]);
        await tx.delete('lectura_entity_map',
          where: "entity='evidence' AND local_id=?",
          whereArgs: [evidenceId]);
      }
      final cashRows = await tx.query(
        'cash_movements',
        columns: ['id'],
        where: 'related_order_id=?',
        whereArgs: [orderId],
      );
      for (final movement in cashRows) {
        await tx.update('cash_movements', {'related_order_id': null},
          where: 'id=?', whereArgs: [movement['id']]);
        final cashMapping = await tx.query(
          'lectura_entity_map',
          columns: ['remote_id'],
          where: "entity='cash_movement' AND local_id=?",
          whereArgs: [movement['id']],
          limit: 1,
        );
        final pendingCashSync = await tx.query(
          'sync_outbox',
          columns: ['id'],
          where: "entity='cash_movement' AND entity_id=? AND sync_state='LOCAL_ONLY'",
          whereArgs: [movement['id']],
          limit: 1,
        );
        if (cashMapping.isNotEmpty && pendingCashSync.isEmpty) {
          await tx.insert('sync_outbox', {
            'entity': 'cash_movement',
            'entity_id': movement['id'],
            'operation': 'UPDATE',
            'payload': '{}',
            'created_at': now,
          });
        }
      }

      final partRows = await tx.query(
        'order_parts',
        columns: ['item_id', 'quantity', 'description'],
        where: 'order_id=?',
        whereArgs: [orderId],
      );
      for (final part in partRows) {
        final itemId = (part['item_id'] as num).toInt();
        final quantity = (part['quantity'] as num).toDouble();
        final items = await tx.query(
          'inventory_items',
          columns: ['stock'],
          where: 'id=?',
          whereArgs: [itemId],
          limit: 1,
        );
        if (items.isEmpty) continue;
        final stock = (items.first['stock'] as num).toDouble();
        await tx.update('inventory_items', {
          'stock': stock + quantity,
          'updated_at': now,
        }, where: 'id=?', whereArgs: [itemId]);
        await _recordInventoryMovement(
          tx,
          itemId,
          quantity,
          'IN',
          'Reversión por eliminación administrativa del expediente $folio · ${part['description']?.toString() ?? ''}',
          now,
        );
      }

      await tx.update('inventory_movements', {'related_order_id': null},
        where: 'related_order_id=?', whereArgs: [orderId]);
      await tx.delete('order_refunds', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete('warranties', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete('whatsapp_events', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete('payments', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete('order_events', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete('evidences', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete('diagnostic_reports', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete('extra_findings', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete('order_parts', where: 'order_id=?', whereArgs: [orderId]);
      await tx.delete(
        'sync_outbox',
        where: "entity IN ('service_order','payment','order_part') AND entity_id=?",
        whereArgs: [orderId],
      );
      await tx.delete(
        'lectura_entity_map',
        where: "entity IN ('payment','order_part') AND local_id=?",
        whereArgs: [orderId],
      );
      await tx.delete('service_orders', where: 'id=?', whereArgs: [orderId]);

      // Keep the client device record as reusable master data.

      await tx.insert('audit_log', {
        'entity': 'service_order',
        'entity_id': orderId,
        'action': 'ADMIN_DELETE',
        'detail': 'Expediente $folio eliminado definitivamente con PIN de administrador. Refacciones consumidas revertidas; movimientos de caja conservados sin vínculo al expediente.',
        'created_at': now,
        'actor': 'Administrador',
      });
      // Keep Lectura's entity map so the remote branch receives a real DELETE.
      await tx.insert('sync_outbox', {
        'entity': 'service_order',
        'entity_id': orderId,
        'operation': 'DELETE',
        'payload': jsonEncode({'folio': folio, 'deleted_at': now}),
        'created_at': now,
      });
    });

    for (final path in evidencePaths) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // The database deletion and sync tombstone remain authoritative.
      }
    }
    await LocalStore.clearOrderAccessCredential(orderId);
    notifyDataChanged();
  }


}
