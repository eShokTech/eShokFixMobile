import 'package:flutter_test/flutter_test.dart';
import 'package:eshokfix_mobile/data/auth_service.dart';

void main() {
  group('AuthService role permissions', () {
    test('administrator has every permission and cannot be replaced by a default role', () {
      expect(AuthService.can('ADMIN', 'users.manage'), isTrue);
      expect(AuthService.can('ADMIN', 'reports.customers.view'), isTrue);
      expect(AuthService.rolePermissions.keys.toSet(), {'ADMIN', 'CAJA'});
    });

    test('cashier retains only the built-in cashier permissions', () {
      expect(AuthService.can('CAJA', 'orders.view'), isTrue);
      expect(AuthService.can('CAJA', 'cash.manage'), isTrue);
      expect(AuthService.can('CAJA', 'orders.manage'), isFalse);
      expect(AuthService.can('CAJA', 'users.manage'), isFalse);
    });

    test('legacy role permissions remain available for safe migration', () {
      expect(AuthService.can('TECNICO', 'orders.manage'), isTrue);
      expect(AuthService.can('TECNICO', 'cash.manage'), isFalse);
      expect(AuthService.can('ENCARGADO', 'users.manage'), isTrue);
    });

    test('unknown roles are denied by default', () {
      expect(AuthService.can('INVITADO', 'orders.view'), isFalse);
      expect(AuthService.can('INVITADO', 'users.manage'), isFalse);
    });
  });
}
