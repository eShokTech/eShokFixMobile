# Contrato de perfil comercial para eShokFix Mobile

La aplicación incorpora un mapa de capacidades puro en `lib/domain/commercial_profile.dart`. Este contrato es la única fuente para resolver qué experiencias pueden exponerse según el perfil comercial de la organización.

## Identificadores wire

- `workshop_only`
- `seller_only`
- `workshop_and_supplier`
- `distributor`

El perfil pertenece a la organización/licencia, no al dispositivo ni al usuario. La fuente autorizada debe ser App Manager/eShokProveedor. Hasta conectar ese contrato, el comportamiento existente permanece sin cambios.

## Seguridad

- La capacidad controla navegación y experiencia, no sustituye permisos de usuario.
- Los servicios de escritura deben validar rol, organización, licencia y permiso.
- Un valor desconocido se resuelve temporalmente al perfil de taller para mantener compatibilidad con instalaciones existentes; no se activa un perfil comercial por inferencia.
- Las órdenes y garantías históricas no se eliminan. En perfiles sin taller quedan disponibles únicamente mediante una ruta de consulta histórica con autorización.
- El inventario es compartido entre POS, compras y refacciones. No se crea un segundo stock para el portal de proveedor.

## Próxima integración

1. App Manager expone el perfil firmado/autorizado por organización.
2. Lectura eShok sincroniza perfil y revisión de configuración.
3. eShokFix persiste la última versión válida para operación offline.
4. El shell resuelve navegación desde `CommercialCapabilities`.
5. Los guards de ruta y los servicios validan capacidades y permisos.
6. Se prueban cambios de perfil, sucursales, modo offline y preservación de datos.
