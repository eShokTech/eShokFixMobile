import 'package:flutter_test/flutter_test.dart';
import 'package:eshokfix_mobile/domain/commercial_profile.dart';

void main() {
  group('CommercialProfile', () {
    test('parses known organization profile identifiers', () {
      expect(
        CommercialProfile.parse('seller_only'),
        CommercialProfile.sellerOnly,
      );
      expect(
        CommercialProfile.parse('workshop_and_supplier'),
        CommercialProfile.workshopAndSupplier,
      );
    });

    test('defaults unknown values to the safe workshop profile', () {
      expect(
        CommercialProfile.parse('unrecognized'),
        CommercialProfile.workshopOnly,
      );
      expect(CommercialProfile.parse(null), CommercialProfile.workshopOnly);
    });
  });

  group('CommercialCapabilities', () {
    test('seller-only profile disables all repair workflows', () {
      final capabilities = CommercialCapabilities.forProfile(
        CommercialProfile.sellerOnly,
      );

      expect(capabilities.serviceOrders, isFalse);
      expect(capabilities.serviceDiagnostics, isFalse);
      expect(capabilities.serviceWarranties, isFalse);
      expect(capabilities.commercialSales, isTrue);
      expect(capabilities.inventory, isTrue);
      expect(capabilities.wholesalePricing, isTrue);
      expect(capabilities.historicalServiceReadOnly, isTrue);
    });

    test('workshop and supplier profile keeps workshop and enables supplier', () {
      final capabilities = CommercialCapabilities.forProfile(
        CommercialProfile.workshopAndSupplier,
      );

      expect(capabilities.serviceOrders, isTrue);
      expect(capabilities.serviceWarranties, isTrue);
      expect(capabilities.supplierPortal, isTrue);
      expect(capabilities.commercialSales, isTrue);
    });

    test('distributor profile has commercial workflows without repair intake', () {
      final capabilities = CommercialCapabilities.forProfile(
        CommercialProfile.distributor,
      );

      expect(capabilities.serviceOrders, isFalse);
      expect(capabilities.commercialSales, isTrue);
      expect(capabilities.deliveryManagement, isTrue);
      expect(capabilities.wholesalePricing, isTrue);
    });
  });
}
