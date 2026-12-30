# Lectura eShok Mobile

## Propósito

Lectura eShok conecta todas las sucursales autorizadas de una misma licencia empresarial mediante el gateway HTTPS/WebSocket de eShok App Manager. La PC conserva la autoridad única de licencias, empresas, dispositivos, sucursales y auditoría. Cada teléfono conserva su SQLite local y una cola durable de operaciones.

La interconexión no replica archivos SQLite ni comparte claves primarias locales. Cada entidad usa un UUID remoto estable y cada operación conserva un UUID idempotente, una secuencia base y su estado de entrega.

## Módulos conectados

| Módulo | Entidad Lectura | Contrato |
|---|---|---|
| Clientes | `crm.client` | Altas, cambios y bajas, con protección de dependencias |
| Proveedores | `crm.supplier` | Altas, cambios y bajas, conservando referencias de compras |
| Catálogo / artículos | `catalog.product` | Datos de artículo e identidad remota |
| Órdenes de servicio | `service.order` | Cliente, equipo, folio, diagnóstico, estado, eventos, autorización, piezas, pagos, devoluciones, garantía y datos del expediente |
| Evidencias | `service.evidence` | Metadatos más transferencia independiente del archivo binario |
| Ventas / POS | `sales.ticket` | Ticket completo, artículos, referencias, pagos y devoluciones |
| Compras | `purchases.order` | Proveedor, artículos, costos, recepción y pagos |
| Inventario | `inventory.movement` / `catalog.stock` | Movimientos como deltas; los dispositivos compiten sobre la identidad remota del mismo artículo |
| Caja | `cash.movement` | Entradas y salidas con referencias de venta u orden |
| Cortes | `cash.cut` | Apertura, cierre, valores esperados, conteo y diferencia |
| Identidad empresarial | Directorio de App Manager | Usuarios, roles y PIN compartidos por licencia; solo el principal administra el directorio |

Los movimientos financieros y de inventario no se sincronizan reemplazando saldos arbitrariamente. Se transmiten como operaciones idempotentes y conservan su relación con la entidad de origen. Cuando la misma entidad recibe cambios concurrentes, Lectura registra el conflicto en la bandeja local para resolución explícita.

## Evidencias: transferencia de archivo

Las órdenes publican primero sus metadatos de evidencia. Cada evidencia con archivo tiene además una operación `service.evidence` con un UUID de operación estable, tamaño, MIME y SHA-256. Las operaciones nuevas llevan un marcador explícito de transferencia binaria para que el normalizador de filas legacy no las convierta en simples actualizaciones de orden; los registros antiguos de metadatos conservan su ruta de compatibilidad.

El flujo de archivo es independiente del JSON de la operación:

1. El dispositivo de origen guarda en la cola un snapshot inmutable de la evidencia y su huella.
2. Envía la operación a Lectura usando el UUID idempotente.
3. Sube los bytes mediante `PUT /api/v1/lectura/attachments/{operation_id}`, autenticado con el token de activación y el ID de instalación.
4. App Manager valida que la operación pertenezca a esa licencia/dispositivo y a una evidencia; limita el archivo a 20 MB; verifica tamaño, MIME y SHA-256; y lo guarda bajo la carpeta de datos de la licencia.
5. El gateway notifica a las otras sucursales. El servidor no entrega el evento a una sucursal ni mueve su cursor más allá de esa evidencia hasta que el binario está almacenado y validado.
6. El dispositivo receptor descarga por `GET /api/v1/lectura/attachments/{operation_id}`, valida tamaño y SHA-256, guarda el archivo en almacenamiento privado y actualiza la evidencia pendiente del expediente.
7. Si se pierde una respuesta o se interrumpe la red, el mismo UUID permite reintentar sin duplicar ni reemplazar otro archivo. Los fallos de descarga quedan en `lectura_inbox` y se reintentan en la siguiente sincronización.

Tipos MIME admitidos: JPEG, PNG, WebP, PDF y binario genérico. El límite de transferencia es 20 MB por archivo. Los nombres originales se conservan como metadatos; no se utilizan como rutas de almacenamiento.

## Sincronización automática

- Cada escritura que agrega una operación a `sync_outbox` emite una señal local; el cliente agrupa cambios durante 300 ms y los envía a App Manager sin esperar al ciclo de respaldo.
- Los avisos WebSocket `noise` despiertan la descarga de cambios remotos. El polling durable sigue siendo una red de seguridad para cambios locales o remotos cuando Android suspende la conexión.
- Cada minuto se consulta `/api/v1/lectura/status`. Si el cursor del servidor supera el cursor local, hay operaciones locales pendientes o el servidor reporta cambios por recoger, se ejecuta una sincronización de recuperación.
- Los cursores solo avanzan después de aplicar el lote localmente. Las operaciones conservan UUID idempotentes y los archivos de evidencia mantienen su validación de tamaño y SHA-256.
- Los reportes son vistas calculadas a partir de órdenes, ventas, compras, pagos, caja e inventario sincronizados; no se replica un PDF o agregado aislado como sustituto de sus datos fuente.
- La visibilidad sigue dependiendo de los permisos del usuario autenticado en cada dispositivo. La sincronización empresarial no concede permisos de interfaz ni sustituye el control de acceso.

## Offline-first, cursor y conflictos

La app sigue operando localmente aunque App Manager o Internet no estén disponibles. Las escrituras permanecen en `sync_outbox`; cada operación conserva su UUID y secuencia base. Los cambios remotos se aplican a SQLite en transacciones antes de confirmar el cursor. Las notificaciones WebSocket son avisos; la fuente durable es el pull HTTP paginado.

- La cola vuelve a intentar operaciones y archivos pendientes al sincronizar.
- Los UUID duplicados con el mismo payload son reintentos idempotentes; reutilizar un UUID con un payload diferente se rechaza.
- Los conflictos y operaciones no aplicables no se pisan silenciosamente.
- Las evidencias binarias no se consideran entregadas hasta verificar el archivo.
- La cola y los cursores están aislados por organización/licencia.
- El principal publica el snapshot inicial de entidades ya existentes; las sucursales secundarias no reemplazan el ámbito empresarial por sí solas.

## Endpoints del gateway

- `POST /api/v1/lectura/operations`: publicar operación de negocio.
- `POST /api/v1/lectura/changes`: descargar operaciones y confirmar cursor.
- `POST /api/v1/lectura/status`: estado del cursor y operaciones pendientes.
- `GET /api/v1/lectura/listen`: notificaciones WebSocket.
- `PUT /api/v1/lectura/attachments/{operation_id}`: cargar evidencia binaria.
- `GET /api/v1/lectura/attachments/{operation_id}`: descargar evidencia binaria.

Todos los servidores remotos utilizan HTTPS. Las credenciales no se guardan en preferencias sin cifrar ni se requieren conexiones ADB para la sincronización remota.

## Validación requerida para .0039

- Análisis estático Flutter sin errores, warnings ni infos fatales.
- Pruebas unitarias y de SQLite para push/pull, mapeos, idempotencia y conflictos.
- Pruebas de archivo: tamaño, MIME, hash, archivo ausente, reintento de subida, reintento de descarga y no duplicación.
- Pruebas del servidor para autorización de dispositivo, aislamiento de licencia, cursor bloqueado hasta que el archivo esté listo y descarga autenticada.
- APK release con `applicationId com.eshokfix.mobile`, certificado estable y `versionCode` mayor que 790.
- Instalación in-place sobre .0038 y prueba física con dos teléfonos, uno principal y una sucursal.

La conclusión de sincronización total solo se declara cuando CI y las pruebas entre dispositivos reales terminan correctamente.
