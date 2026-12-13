class OrderWorkflow {
  static const statuses = <String>[
    'RECIBIDO',
    'DIAGNOSTICO',
    'REPARACION',
    'LISTO',
    'ENTREGADO',
    'CANCELADO',
  ];

  static const labels = <String, String>{
    'RECIBIDO': 'Recibido',
    'DIAGNOSTICO': 'Diagnóstico',
    'ESPERA_AUTORIZACION': 'En proceso',
    'ESPERA_REFACCION': 'En proceso',
    'REPARACION': 'En proceso',
    'PRUEBAS': 'En proceso',
    'LISTO': 'Listo para entregar',
    'ENTREGADO': 'Entregado',
    'CANCELADO': 'Cancelado',
  };

  static const transitions = <String, Set<String>>{
    'RECIBIDO': {'DIAGNOSTICO', 'CANCELADO'},
    'DIAGNOSTICO': {'ESPERA_AUTORIZACION', 'ESPERA_REFACCION', 'REPARACION', 'CANCELADO'},
    'ESPERA_AUTORIZACION': {'ESPERA_REFACCION', 'REPARACION', 'CANCELADO'},
    'ESPERA_REFACCION': {'REPARACION', 'CANCELADO'},
    'REPARACION': {'PRUEBAS', 'ESPERA_REFACCION', 'ESPERA_AUTORIZACION', 'CANCELADO'},
    'PRUEBAS': {'REPARACION', 'LISTO'},
    'LISTO': {'ENTREGADO', 'REPARACION'},
    'ENTREGADO': {},
    'CANCELADO': {},
  };

  static bool canTransition(String from, String to) =>
      from == to || (transitions[from]?.contains(to) ?? false);

  static String label(String status) => labels[status] ?? status;

  static bool isInProgress(String status) => const {'ESPERA_AUTORIZACION', 'ESPERA_REFACCION', 'REPARACION', 'PRUEBAS'}.contains(status);
}
