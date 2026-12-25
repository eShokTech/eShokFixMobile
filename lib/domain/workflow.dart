class OrderWorkflow {
  /// Canonical workflow states used by the mobile app.
  /// Legacy PC / server values are normalized at every database and sync boundary.
  static const statuses = <String>[
    'REGISTRADO',
    'DIAGNOSTICO',
    'ESPERANDO_AUTORIZACION',
    'EN_REPARACION',
    'LISTO',
    'NO_REPARABLE',
    'ENTREGADO',
    'CANCELADO',
  ];

  static const labels = <String, String>{
    'REGISTRADO': 'Registrado',
    'RECIBIDO': 'Registrado',
    'DIAGNOSTICO': 'Diagnóstico',
    'ESPERANDO_AUTORIZACION': 'Esperando autorización',
    'ESPERA_AUTORIZACION': 'Esperando autorización',
    'EN_REPARACION': 'En reparación',
    'REPARACION': 'En reparación',
    'ESPERA_REFACCION': 'En reparación',
    'PRUEBAS': 'En reparación',
    'LISTO': 'Listo',
    'NO_REPARABLE': 'No reparable',
    'ENTREGADO': 'Entregado',
    'CANCELADO': 'Cancelado',
  };

  static const descriptions = <String, String>{
    'REGISTRADO': 'El equipo acaba de ingresar al taller.',
    'DIAGNOSTICO': 'El técnico revisa el equipo.',
    'ESPERANDO_AUTORIZACION': 'Pendiente de aprobación del cliente.',
    'EN_REPARACION': 'Trabajo técnico en curso.',
    'LISTO': 'Reparación terminada, pendiente de entrega.',
    'NO_REPARABLE': 'Diagnóstico concluido, pendiente de devolución del equipo.',
    'ENTREGADO': 'Equipo devuelto al cliente.',
    'CANCELADO': 'Expediente cancelado.',
  };

  static const transitions = <String, Set<String>>{
    'REGISTRADO': {'DIAGNOSTICO', 'EN_REPARACION'},
    'DIAGNOSTICO': {'ESPERANDO_AUTORIZACION'},
    'ESPERANDO_AUTORIZACION': {'EN_REPARACION'},
    'EN_REPARACION': {'LISTO'},
    'LISTO': {'EN_REPARACION', 'ENTREGADO'},
    'NO_REPARABLE': {'ENTREGADO'},
    'ENTREGADO': {},
    'CANCELADO': {},
  };

  static String normalizeStatus(String status) => switch (status.trim().toUpperCase()) {
    'RECIBIDO' => 'REGISTRADO',
    'ESPERA_AUTORIZACION' => 'ESPERANDO_AUTORIZACION',
    'ESPERA_REFACCION' || 'REPARACION' || 'PRUEBAS' => 'EN_REPARACION',
    'REGISTRADO' || 'DIAGNOSTICO' || 'ESPERANDO_AUTORIZACION' ||
    'EN_REPARACION' || 'LISTO' || 'NO_REPARABLE' || 'ENTREGADO' || 'CANCELADO' =>
      status.trim().toUpperCase(),
    '' => 'REGISTRADO',
    _ => status.trim().toUpperCase(),
  };

  /// Maps canonical mobile states to values understood by existing PC clients.
  static String legacyStatus(String status) => switch (normalizeStatus(status)) {
    'REGISTRADO' => 'RECIBIDO',
    'ESPERANDO_AUTORIZACION' => 'ESPERA_AUTORIZACION',
    'EN_REPARACION' => 'REPARACION',
    final value => value,
  };

  /// Legacy internal stages become operational metadata, not workflow steps.
  static String operationalStageForLegacyStatus(String status) =>
      switch (status.trim().toUpperCase()) {
        'ESPERA_REFACCION' => 'ESPERA_REFACCION',
        'PRUEBAS' => 'PRUEBAS',
        _ => '',
      };

  static bool canTransition(String from, String to) {
    final current = normalizeStatus(from);
    final next = normalizeStatus(to);
    return current == next || (transitions[current]?.contains(next) ?? false);
  }

  static String label(String status) =>
      labels[status.trim().toUpperCase()] ?? labels[normalizeStatus(status)] ?? status;

  static String description(String status) =>
      descriptions[normalizeStatus(status)] ?? 'Estado operativo del expediente.';
}

class PurchaseAccounting {
  static double lineTotal(double quantity, double unitCost) =>
      quantity * unitCost;

  static double total(double subtotal, double discount) =>
      (subtotal - discount).clamp(0.0, double.infinity).toDouble();

  static double balance(double total, double paid) =>
      (total - paid).clamp(0.0, double.infinity).toDouble();

  static String paymentStatus(double total, double paid) {
    if (paid <= 0) return 'PENDIENTE';
    if (balance(total, paid) <= 0.01) return 'PAGADA';
    return 'PARCIAL';
  }
}

class OrderPartAccounting {
  static double lineTotal(double quantity, double unitPrice) =>
      quantity * unitPrice;

  static double orderTotal({
    required double labor,
    required double parts,
    required double discount,
  }) => (labor + parts - discount).clamp(0.0, double.infinity).toDouble();
}
