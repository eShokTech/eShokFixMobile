/// Organization-level commercial profile contract.
///
/// The profile is delivered by the authorized business configuration service.
/// It must never be inferred from local navigation or user behavior.
enum CommercialProfile {
  workshopOnly('workshop_only'),
  sellerOnly('seller_only'),
  workshopAndSupplier('workshop_and_supplier'),
  distributor('distributor');

  const CommercialProfile(this.wireValue);

  final String wireValue;

  static CommercialProfile parse(Object? value) {
    final normalized = value?.toString().trim().toLowerCase();
    return CommercialProfile.values.firstWhere(
      (profile) => profile.wireValue == normalized,
      orElse: () => CommercialProfile.workshopOnly,
    );
  }
}

/// Central capability map shared by navigation, route guards and services.
///
/// UI visibility is not authorization. Every write must still be validated
/// by the relevant service against the user's role and organization.
class CommercialCapabilities {
  const CommercialCapabilities({
    required this.serviceOrders,
    required this.serviceDiagnostics,
    required this.serviceWarranties,
    required this.commercialSales,
    required this.supplierPortal,
    required this.wholesalePricing,
    required this.deliveryManagement,
    required this.inventory,
    required this.purchases,
    required this.cashManagement,
    required this.customers,
    required this.historicalServiceReadOnly,
  });

  final bool serviceOrders;
  final bool serviceDiagnostics;
  final bool serviceWarranties;
  final bool commercialSales;
  final bool supplierPortal;
  final bool wholesalePricing;
  final bool deliveryManagement;
  final bool inventory;
  final bool purchases;
  final bool cashManagement;
  final bool customers;
  final bool historicalServiceReadOnly;

  static CommercialCapabilities forProfile(CommercialProfile profile) {
    switch (profile) {
      case CommercialProfile.workshopOnly:
        return const CommercialCapabilities(
          serviceOrders: true,
          serviceDiagnostics: true,
          serviceWarranties: true,
          commercialSales: true,
          supplierPortal: false,
          wholesalePricing: false,
          deliveryManagement: false,
          inventory: true,
          purchases: true,
          cashManagement: true,
          customers: true,
          historicalServiceReadOnly: false,
        );
      case CommercialProfile.sellerOnly:
        return const CommercialCapabilities(
          serviceOrders: false,
          serviceDiagnostics: false,
          serviceWarranties: false,
          commercialSales: true,
          supplierPortal: false,
          wholesalePricing: true,
          deliveryManagement: true,
          inventory: true,
          purchases: true,
          cashManagement: true,
          customers: true,
          historicalServiceReadOnly: true,
        );
      case CommercialProfile.workshopAndSupplier:
        return const CommercialCapabilities(
          serviceOrders: true,
          serviceDiagnostics: true,
          serviceWarranties: true,
          commercialSales: true,
          supplierPortal: true,
          wholesalePricing: true,
          deliveryManagement: true,
          inventory: true,
          purchases: true,
          cashManagement: true,
          customers: true,
          historicalServiceReadOnly: false,
        );
      case CommercialProfile.distributor:
        return const CommercialCapabilities(
          serviceOrders: false,
          serviceDiagnostics: false,
          serviceWarranties: false,
          commercialSales: true,
          supplierPortal: true,
          wholesalePricing: true,
          deliveryManagement: true,
          inventory: true,
          purchases: true,
          cashManagement: true,
          customers: true,
          historicalServiceReadOnly: true,
        );
    }
  }
}
