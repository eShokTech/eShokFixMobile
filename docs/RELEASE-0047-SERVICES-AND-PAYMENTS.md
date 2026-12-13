# .0047 · Servicios configurables y cobro dependiente del servicio

**Repositorio exclusivo:** eShokTech/eShokFixMobile  
**Referencia funcional:** proyecto de PC, solo lectura. No modificar el proyecto de PC.

## Objetivo
Reducir al mínimo razonable los pasos para recibir un equipo. El formulario debe adaptarse al servicio elegido y no exigir datos administrativos que no sean necesarios para abrir el expediente.

## Catálogo de servicios
Crear en Configuración > Servicios un catálogo editable y persistido localmente. Incluir servicios iniciales típicos (Diagnóstico, Reparación, Mantenimiento, Liberación/Desbloqueo y otros que el taller decida) y permitir agregar, editar, activar/desactivar y ordenar servicios. No eliminar servicios que ya estén referenciados por expedientes; conservar su nombre histórico.

Cada servicio define:
- Nombre visible.
- Modalidad de cobro: `DEPOSIT` (anticipo y saldo), `FIXED` (cobro fijo al registrar), `PENDING` (cobro pendiente, sin pago inicial) o `NONE` (sin cobro inicial).
- Si solicita anticipo.
- Importe sugerido/fijo opcional.
- Si permite capturar cotización variable.
- Activo/inactivo.

## Recepción de equipo
1. Seleccionar cliente y servicio mediante controles seleccionables, nunca texto libre para el tipo de servicio.
2. Capturar únicamente lo necesario para identificar el equipo y la falla. Datos secundarios (IMEI, serie, accesorios, condición, notas, técnico y garantía) deben ser opcionales o tener valores predeterminados.
3. Cuando el servicio sea Diagnóstico: no mostrar paso ni campos de anticipo; registrar el expediente directamente.
4. Cuando el servicio tenga modalidad DEPOSIT: mostrar el paso de anticipo y el total cotizado.
5. FIXED: mostrar el importe fijo configurado y registrar el cobro inicial según la configuración.
6. PENDING/NONE: no mostrar un paso de anticipo. El expediente se registra con el importe/cobro pendiente según corresponda.

## Cambio de servicio en expediente
- Un expediente creado como Diagnóstico puede cambiar a otro servicio solo con autorización explícita.
- Registrar actor, fecha, servicio anterior, servicio nuevo y motivo/autorización en historial/auditoría.
- Confirmar el cambio antes de aplicar la nueva política de cobro.
- Si el nuevo servicio requiere anticipo, mostrar el flujo de anticipo inmediatamente después de confirmar el cambio.
- El total cotizado debe actualizarse con la cotización confirmada; no borrar pagos previos ni alterar su historial.
- Validar que el anticipo no exceda el saldo pendiente. Todo movimiento debe conservar pagos, caja, auditoría y outbox de sincronización.
- No permitir que un cambio de servicio elimine autorizaciones o pagos existentes.

## Compatibilidad y sincronización
- Migración SQLite incremental, sin borrar ni recrear tablas existentes.
- Expedientes previos deben conservarse y recibir un valor de servicio compatible (por ejemplo, servicio heredado configurable o Reparación), sin cambiar importes, pagos, folios ni estados existentes.
- Incluir `service_type`/identificador estable en los nuevos expedientes y en los eventos de sincronización.
- Probar apertura de una base v1 existente, creación de expediente nuevo, pagos, cambio autorizado de servicio y serialización del outbox.

## Flujo OrderWorkflow
Simplificar estados y transiciones visibles sin eliminar controles de autorización, pagos, historial, garantías o sincronización. La simplificación no debe permitir saltarse autorización requerida ni entregar una orden con saldo pendiente cuando la política comercial no lo permita.

## Criterios de aceptación
- Diagnóstico: selección y registro directo, sin UI de anticipo.
- Servicio con anticipo: UI de anticipo visible y cálculo correcto del saldo.
- Servicio fijo/pendiente/sin cobro: comportamiento según la política configurada.
- Cambio de Diagnóstico: exige autorización y deja rastro auditable; el cobro aparece solo después de confirmar.
- Catálogo de servicios editable desde Configuración y cambios persistentes.
- Los expedientes existentes abren sin pérdida ni alteración de datos.
- Pagos, caja, autorizaciones, historial y sincronización permanecen íntegros.
- El formulario evita convertir la recepción en un formulario administrativo extenso.
- Todos los cambios se realizan exclusivamente en este repositorio.
