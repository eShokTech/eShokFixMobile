# Lectura eShok en eShokFix Mobile

## Flujo conectado

La aplicación utiliza la URL de App Manager ya verificada en la pantalla de licenciamiento empresarial. Recupera del almacenamiento seguro:

- `eshok.license.state.v1`: estado firmado y token de activación.
- `eshok.license.installation_id.v1`: identidad estable de la instalación.
- `eshok.license.server_url.v1`: autoridad HTTPS verificada.

No copia credenciales a preferencias normales ni requiere ADB.

## Operaciones de clientes

Cada cliente local sincronizable tiene un UUID estable independiente del ID SQLite. La tabla `lectura_outbox` conserva un operation_id UUID, tipo de entidad, ID estable, acción, payload completo, secuencia base y estado de entrega.

Las altas y modificaciones generan `upsert`; las eliminaciones generan `delete`. Las modificaciones pendientes del mismo cliente se agrupan para evitar una cola de escrituras redundantes. Los reintentos reutilizan el operation_id, por lo que el servidor puede responder idempotentemente.

Los clientes locales previos a esta versión reciben un UUID y se encolan automáticamente al iniciar Lectura, salvo datos marcados como demostración. Esto permite subir clientes reales ya existentes sin volver a capturarlos.

## Descarga y confirmación

El móvil consulta `/api/v1/lectura/changes` con su cursor persistente. Las operaciones recibidas se aplican en una transacción SQLite junto con el avance del cursor. El cursor no avanza por separado de los cambios locales.

El servicio sincroniza al iniciar la aplicación, cada 15 segundos mientras la app está activa, al volver a primer plano y cuando se pulsa el icono de nube en la barra superior. Además mantiene un WebSocket saliente autenticado en `/api/v1/lectura/listen`: cuando otro dispositivo registra una operación, el aviso `noise` dispara inmediatamente un pull HTTP paginado. El WebSocket solo es un aviso; el registro HTTP persistente sigue siendo la fuente de verdad. Si Android cierra el socket o no hay red, el sondeo periódico y el evento de reanudación recuperan los cambios.

## Estado de sincronización y límites

El icono de nube muestra el estado de conexión y permite iniciar una sincronización manual. El servicio también consulta `/api/v1/lectura/status` para mostrar cambios pendientes en el servidor.

Las operaciones en conflicto y las entidades que aún no tienen adaptador se conservan en `lectura_conflicts`. No se aplican como si fueran exitosas ni se eliminan de forma silenciosa.

**Adaptador conectado en esta entrega:** clientes (alta, edición, eliminación y descarga entre dispositivos).

**Pendiente de adaptador:** órdenes y expedientes con su relación cliente/dispositivo, inventario y movimientos, proveedores, POS/ventas, pagos, caja, cortes, garantías y evidencias. No debe anunciarse la sincronización de esos módulos hasta que sus payloads, relaciones, aplicación remota e idempotencia estén implementados y probados entre dos instalaciones.
