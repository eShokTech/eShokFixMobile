# Perfiles comerciales de eShokFix

## Objetivo

eShokFix debe adaptar su navegación y capacidades al tipo de establecimiento definido desde eShokProveedor. No se crearán aplicaciones paralelas ni inventarios duplicados: se reutilizan los módulos de negocio existentes y se controla su disponibilidad mediante un perfil comercial persistido por organización/licencia.

## Perfiles iniciales

| Perfil | Descripción | Experiencia |
|---|---|---|
| `workshop_only` | Taller de reparación | eShokFix conserva su experiencia de taller actual. |
| `seller_only` | Negocio dedicado a vender piezas/productos | eShokFix adopta una experiencia comercial; oculta órdenes, diagnósticos, reparaciones y garantías de servicio. |
| `workshop_and_supplier` | Taller que también vende/suministra piezas | eShokFix conserva la experiencia de taller y muestra eShokProveedor como acceso especial. |
| `distributor` | Distribuidor/mayorista | Experiencia comercial con catálogo, compras, existencias, listas de precios, ventas y pedidos. |

El perfil debe poder ampliarse sin alterar el historial de operaciones.

## Reglas de experiencia

### seller_only y distributor

La navegación prioriza:
- Inicio comercial y reportes.
- Catálogo e inventario.
- Compras y recepción.
- Ventas y punto de venta.
- Clientes y listas de precios (menudeo/mayoreo).
- Caja y movimientos.
- Pedidos y entregas.
- Administración de repartidores propios.

No deben mostrarse accesos de taller: órdenes de servicio, diagnóstico, flujo de reparación, garantías de reparación ni expedientes de equipos.

### workshop_only

La experiencia actual de taller se conserva. No se habilita el módulo de proveedor salvo que la organización cambie de perfil mediante un proceso autorizado.

### workshop_and_supplier

La experiencia de taller permanece como aplicación principal. eShokProveedor aparece como botón/módulo de acceso especial para administrar el catálogo comercial, abastecimiento y relación con otros negocios.

## Inventario compartido

Un mismo artículo puede:
1. venderse mediante POS;
2. utilizarse como refacción de una orden;
3. recibirse mediante una compra;
4. ajustarse mediante un movimiento autorizado.

Todas las rutas deben afectar el mismo registro de existencias y generar movimientos auditables. Nunca mantener un inventario paralelo para eShokProveedor.

## Configuración, autoridad y migraciones

- El perfil pertenece a la organización/licencia, no a una instalación individual.
- La configuración inicial se origina en eShokProveedor y se valida mediante la autoridad empresarial existente (App Manager).
- La app no debe inferir el perfil por los módulos que el usuario utiliza.
- Cambiar de perfil requiere permiso administrativo y confirmación explícita.
- El cambio de perfil no elimina tablas, órdenes, ventas, clientes, garantías ni movimientos históricos.
- Las operaciones existentes conservan sus identificadores, relaciones e idempotencia de Lectura eShok.
- Si una organización pasa de taller a negocio comercial, las órdenes históricas permanecen consultables desde administración/auditoría, aunque la navegación operativa deje de ofrecer nuevas órdenes.
- Si pasa a taller + proveedor, se habilitan las funciones de taller sin recrear inventario ni duplicar productos.

## Seguridad y pruebas

- La interfaz no es un límite de seguridad: cada operación debe validar rol, organización y permiso en la capa de dominio/servicio.
- Las sucursales de una misma licencia reciben el mismo perfil autorizado.
- El modo comercial no debe permitir entrar a rutas de reparación mediante enlaces profundos o navegación residual.
- Probar los cuatro perfiles, cambio autorizado/no autorizado, datos históricos, inventario compartido, sincronización entre sucursales y restauración offline.

## Secuencia propuesta

1. Definir contrato de perfil en App Manager/eShokProveedor.
2. Persistir y sincronizar el perfil por organización.
3. Implementar un resolvedor de capacidades central en eShokFix.
4. Adaptar navegación y dashboard sin borrar módulos existentes.
5. Aplicar guards en servicios y rutas.
6. Añadir pruebas de regresión para inventario, POS, compras, órdenes y Lectura eShok.
7. Solo después generar y validar un APK firmado.
