# eShokFix Mobile .0058

## Expediente de servicio
- La pantalla principal del expediente se compacta y conserva folio, cliente, equipo y estado.
- Se eliminan los datos de técnico y contacto de la cabecera/resumen superior.
- El flujo de trabajo queda antes de los accesos secundarios y las acciones de edición se centran.
- Información de equipo, cobros y garantía, evidencias, notas/diagnóstico e historial de trabajo se abren en pantallas internas independientes con regreso al expediente.
- El historial de pagos/reembolsos no se añade como apartado independiente; la gestión de pagos permanece dentro de Cobros y garantía para su integración posterior en el flujo de entrega.

## Credenciales opcionales al recibir
- Se puede indicar que el cliente no proporciona acceso, o que proporciona contraseña, PIN o patrón.
- Contraseña y PIN se capturan como campos ocultos.
- El patrón se dibuja en una cuadrícula 3x3, con estrella de inicio, flechas de recorrido y marcador final tipo aurora.
- El patrón exige al menos cuatro puntos.
- Las credenciales se guardan mediante almacenamiento seguro del sistema operativo, no en texto plano en SQLite ni en la lista de expedientes.
- SQLite conserva únicamente el tipo de credencial. La migración de esquema mantiene expedientes existentes.

## Validación
- Pendiente de ejecución del workflow de GitHub Actions: análisis Dart, pruebas Flutter y compilación APK debug.
