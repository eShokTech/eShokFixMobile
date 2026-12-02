# Lectura eShok Mobile

## Alcance de esta integración

La rama `feature/lectura-eshok-mobile-sync` integra eShokFix Mobile con el gateway de Lectura de eShok App Manager. El cliente HTTP y WebSocket vive en `lib/data/lectura_sync_client.dart`; el adaptador SQLite y la cola durable viven en `lib/data/lectura_sync_service.dart`.

### Adaptadores activos

| Módulo | Entidad de Lectura | Comportamiento |
|---|---|---|
| Clientes | `crm.client` | Alta, actualización y baja cuando no existen dependencias locales |
| Proveedores | `crm.supplier` | Alta, actualización y baja cuando no existen compras vinculadas |
| Inventario / catálogo | `catalog.product` | Alta, actualización y baja cuando el artículo no tiene movimientos o referencias |

Los IDs autoincrementales de SQLite no se comparten. `lectura_entity_map` mantiene un UUID remoto estable por entidad y por ID local. `lectura_outbox_state` conserva el UUID de operación y su versión base para que los reintentos sean idempotentes incluso si la app se cierra después de enviar una operación.

El cursor del servidor queda en `lectura_sync_state`. Los conflictos, entidades que todavía no tienen adaptador y errores de aplicación se conservan en `lectura_inbox`. Un conflicto nunca se aplica automáticamente encima de los datos locales.

## Ejecución

La sincronización se intenta después de restaurar/iniciar sesión y al regresar a primer plano. También está disponible desde **Más > Interconexión multisucursal > Lectura eShok > Sincronizar ahora**. El trabajo de negocio local no se bloquea cuando App Manager no está disponible; las operaciones siguen en la cola para otro intento.

La licencia debe tener un lease firmado vigente. El cliente toma el token de activación y el fingerprint ya almacenados por `MultibranchLicenseService`. Para el servidor local transforma el puerto administrativo 8787 en el puerto del gateway 8788. Los servidores remotos deben usar HTTPS; HTTP solo se acepta para loopback durante desarrollo.

## Entidades pendientes

Las acciones existentes de órdenes, pagos, piezas, ventas, devoluciones, compras, caja, garantías, evidencias y usuarios todavía generan eventos en `sync_outbox`, pero permanecen como `LOCAL_ONLY` hasta que tengan adaptadores seguros. El panel muestra cuántas operaciones siguen pendientes sin adaptador.

No se replica directamente un archivo SQLite completo ni se copian claves primarias locales. Los módulos pendientes contienen relaciones entre tablas, movimientos financieros inmutables y/o archivos que requieren contratos y mapeo propios. No deben sincronizarse mediante una copia genérica de filas.

## Migración SQLite

La base local pasa de la versión 13 a la 14. La migración crea las tablas de identidad remota, metadatos de idempotencia, cursor y bandeja de entrada. Las copias de seguridad antiguas de versión 13 siguen siendo restaurables y se migran al volver a abrir la app. La transferencia P2P de una base entre sucursales exige que ambos teléfonos usen la misma versión de esquema.

## Pruebas

- Transporte HTTP push/pull y WebSocket.
- Rechazo de HTTP remoto no cifrado y URLs ambiguas.
- Persistencia de IDs remotos y UUID de operación.
- Aplicación de cambios remotos de clientes.
- Adaptadores de inventario y proveedores.
- Conservación de conflictos.
- Aislamiento del cursor por organización licenciada.

La sincronización completa de eShokFix no debe anunciarse hasta implementar y probar los adaptadores de órdenes, ventas, inventario como movimientos entre sucursales, compras, caja, archivos de evidencia, resolución de conflictos y recuperación ante cierres/reconexiones de red.
