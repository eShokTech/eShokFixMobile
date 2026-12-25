import 'package:flutter_test/flutter_test.dart';
import 'package:eshokfix_mobile/domain/workflow.dart';
import 'package:eshokfix_mobile/domain/financial_rules.dart';

void main() {
  group('OrderWorkflow', () {
    test('allows the compact canonical repair lifecycle', () {
      expect(OrderWorkflow.canTransition('REGISTRADO', 'DIAGNOSTICO'), isTrue);
      expect(OrderWorkflow.canTransition('DIAGNOSTICO', 'ESPERANDO_AUTORIZACION'), isTrue);
      expect(OrderWorkflow.canTransition('ESPERANDO_AUTORIZACION', 'EN_REPARACION'), isTrue);
      expect(OrderWorkflow.canTransition('EN_REPARACION', 'LISTO'), isTrue);
      expect(OrderWorkflow.canTransition('LISTO', 'ENTREGADO'), isTrue);
      expect(OrderWorkflow.canTransition('NO_REPARABLE', 'ENTREGADO'), isTrue);
      expect(OrderWorkflow.canTransition('NO_REPARABLE', 'EN_REPARACION'), isFalse);
    });

    test('keeps cancellation terminal and blocks skipped workflow states', () {
      expect(OrderWorkflow.canTransition('REGISTRADO', 'LISTO'), isFalse);
      expect(OrderWorkflow.canTransition('DIAGNOSTICO', 'EN_REPARACION'), isFalse);
      expect(OrderWorkflow.canTransition('ENTREGADO', 'EN_REPARACION'), isFalse);
      expect(OrderWorkflow.canTransition('CANCELADO', 'REGISTRADO'), isFalse);
      expect(OrderWorkflow.canTransition('CANCELADO', 'CANCELADO'), isTrue);
    });

    test('normalizes old mobile and PC statuses to canonical states', () {
      expect(OrderWorkflow.normalizeStatus('RECIBIDO'), 'REGISTRADO');
      expect(OrderWorkflow.normalizeStatus('ESPERA_AUTORIZACION'), 'ESPERANDO_AUTORIZACION');
      expect(OrderWorkflow.normalizeStatus('ESPERA_REFACCION'), 'EN_REPARACION');
      expect(OrderWorkflow.normalizeStatus('REPARACION'), 'EN_REPARACION');
      expect(OrderWorkflow.normalizeStatus('PRUEBAS'), 'EN_REPARACION');
    });

    test('keeps legacy PC status values on the synchronization boundary', () {
      expect(OrderWorkflow.legacyStatus('REGISTRADO'), 'RECIBIDO');
      expect(OrderWorkflow.legacyStatus('ESPERANDO_AUTORIZACION'), 'ESPERA_AUTORIZACION');
      expect(OrderWorkflow.legacyStatus('EN_REPARACION'), 'REPARACION');
    });

    test('preserves waiting-for-parts and testing as operational metadata', () {
      expect(OrderWorkflow.operationalStageForLegacyStatus('ESPERA_REFACCION'), 'ESPERA_REFACCION');
      expect(OrderWorkflow.operationalStageForLegacyStatus('PRUEBAS'), 'PRUEBAS');
      expect(OrderWorkflow.operationalStageForLegacyStatus('REPARACION'), '');
    });

    test('provides readable labels and descriptions for the six active states', () {
      expect(OrderWorkflow.statuses, [
        'REGISTRADO',
        'DIAGNOSTICO',
        'ESPERANDO_AUTORIZACION',
        'EN_REPARACION',
        'LISTO',
        'NO_REPARABLE',
        'ENTREGADO',
        'CANCELADO',
      ]);
      expect(OrderWorkflow.label('ESPERA_AUTORIZACION'), 'Esperando autorización');
      expect(OrderWorkflow.label('ESPERA_REFACCION'), 'En reparación');
      expect(OrderWorkflow.label('NO_REPARABLE'), 'No reparable');
      expect(OrderWorkflow.description('NO_REPARABLE'), 'Diagnóstico concluido, pendiente de devolución del equipo.');
      expect(OrderWorkflow.description('REGISTRADO'), 'El equipo acaba de ingresar al taller.');
      expect(OrderWorkflow.description('EN_REPARACION'), 'Trabajo técnico en curso.');
    });
  });

  group('PurchaseAccounting', () {
    test('calculates line and purchase totals', () {
      expect(PurchaseAccounting.lineTotal(3, 125), 375);
      expect(PurchaseAccounting.total(375, 25), 350);
    });

    test('keeps balances non-negative', () {
      expect(PurchaseAccounting.balance(350, 100), 250);
      expect(PurchaseAccounting.balance(350, 400), 0);
      expect(PurchaseAccounting.total(100, 150), 0);
    });

    test('classifies pending, partial and paid purchases', () {
      expect(PurchaseAccounting.paymentStatus(350, 0), 'PENDIENTE');
      expect(PurchaseAccounting.paymentStatus(350, 100), 'PARCIAL');
      expect(PurchaseAccounting.paymentStatus(350, 350), 'PAGADA');
      expect(PurchaseAccounting.paymentStatus(350, 351), 'PAGADA');
    });
  });


  group('OrderPartAccounting', () {
    test('calculates material line totals', () {
      expect(OrderPartAccounting.lineTotal(2, 180), 360);
    });

    test('recalculates order total with labor, parts and discount', () {
      expect(OrderPartAccounting.orderTotal(labor: 350, parts: 180, discount: 30), 500);
      expect(OrderPartAccounting.orderTotal(labor: 100, parts: 0, discount: 150), 0);
    });
  });


  group('FinancialRules', () {
    test('validates single and split tender exactly', () {
      expect(FinancialRules.normalizePayments(total: 250, fallbackMethod: 'EFECTIVO'), [
        {'method': 'EFECTIVO', 'amount': 250.0},
      ]);
      expect(FinancialRules.normalizePayments(total: 250, fallbackMethod: 'EFECTIVO', payments: [
        {'method': 'EFECTIVO', 'amount': 100},
        {'method': 'TARJETA', 'amount': 150},
      ]), [
        {'method': 'EFECTIVO', 'amount': 100.0},
        {'method': 'TARJETA', 'amount': 150.0},
      ]);
    });

    test('rejects tender mismatches and unsupported methods', () {
      expect(() => FinancialRules.normalizePayments(total: 100, fallbackMethod: 'EFECTIVO',
        payments: [{'method': 'EFECTIVO', 'amount': 99}]), throwsArgumentError);
      expect(() => FinancialRules.normalizePayments(total: 100, fallbackMethod: 'EFECTIVO',
        payments: [{'method': 'BITCOIN', 'amount': 100}]), throwsArgumentError);
    });

    test('calculates returned balances and discount-adjusted refunds', () {
      expect(FinancialRules.remainingQuantity(5, 2), 3);
      expect(FinancialRules.saleLineRefund(quantity: 1, unitPrice: 100, saleSubtotal: 200, saleTotal: 180), 90);
    });

    test('calculates supplier cash refund only after payable is cleared', () {
      expect(FinancialRules.supplierCashRefund(purchaseTotal: 500, paid: 200, returnAmount: 100), 0);
      expect(FinancialRules.supplierCashRefund(purchaseTotal: 500, paid: 500, returnAmount: 100), 100);
    });
  });

}
