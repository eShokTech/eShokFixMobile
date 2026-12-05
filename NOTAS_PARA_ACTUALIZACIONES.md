# Notas para actualizaciones

## Gestión de órdenes de servicio y eliminación de clientes

**Estado:** pendiente de implementación  
**Módulo:** Órdenes de servicio / Clientes  
**Prioridad:** funcionalidad necesaria para liberar espacio y permitir la depuración de clientes.

### 1. Cancelar y después eliminar una orden

Actualmente la aplicación no ofrece una forma de eliminar una orden de servicio. El flujo solicitado es:

1. **No mostrar un botón para eliminar una orden activa** al abrirla.
2. Para retirar una orden, primero se debe ejecutar el proceso normal de **cancelación**.
3. Una vez que la orden quede cancelada, habilitar dentro de la vista de esa orden el botón **Eliminar orden**.
4. Al confirmar la eliminación, retirar la orden y sus datos operativos del dispositivo para liberar espacio.
5. **Conservar únicamente el registro histórico de la orden en Registros**, incluyendo la información necesaria para dejar constancia de que existió y fue cancelada/eliminada.

La eliminación no debe borrar el historial ni convertir la orden en una orden activa. El botón de eliminación solo debe estar disponible después de completar correctamente la cancelación.

### 2. Efecto en el expediente del cliente

La cancelación y posterior eliminación de la orden debe actualizar también la información relacionada con el cliente:

- La orden cancelada deja de contar como servicio pendiente.
- Los equipos asociados a esa orden dejan de aparecer como equipos actualmente en servicio o pendientes del cliente.
- El cliente debe reflejar correctamente que ya no tiene servicios pendientes ni equipos vinculados operativamente cuando todos sus servicios hayan sido cancelados y eliminados.
- Los registros históricos de las órdenes deben conservarse, pero no deben bloquear la eliminación del cliente.

### 3. Permitir eliminar clientes con historial cancelado

Actualmente no se puede eliminar un cliente si tiene servicios o expedientes, incluso cuando estos ya están cancelados. El nuevo flujo debe permitir desvincularlo:

- Los servicios activos o pendientes deben seguir impidiendo la eliminación del cliente.
- Los servicios cancelados que ya fueron eliminados del área operativa y permanecen únicamente en Registros no deben impedirla.
- Si el cliente ya no tiene servicios pendientes ni equipos vinculados operativamente, debe poder eliminarse.
- La eliminación del cliente no debe borrar los registros históricos que deban conservarse en Registros; estos deberán permanecer consultables sin depender de que el cliente siga existiendo como registro activo.

### 4. Criterios de aceptación

- [ ] Una orden activa no muestra la acción **Eliminar orden**.
- [ ] La orden debe cancelarse antes de que aparezca esa acción.
- [ ] Después de cancelar, aparece **Eliminar orden** en la vista de la orden.
- [ ] Al eliminarla, se liberan sus datos operativos del dispositivo.
- [ ] El historial de la orden permanece en **Registros**.
- [ ] El cliente deja de mostrar como pendientes los servicios cancelados y eliminados.
- [ ] Los equipos de esas órdenes dejan de figurar como vinculados operativamente al cliente.
- [ ] Un cliente con servicios activos o pendientes no puede eliminarse.
- [ ] Un cliente sin servicios pendientes ni equipos vinculados operativamente sí puede eliminarse, aunque conserve historial de órdenes canceladas.
- [ ] La conservación de los registros históricos no depende de mantener al cliente como registro activo.

**Nota de diseño:** la cancelación es el paso obligatorio que cierra la operación; la eliminación posterior sirve para limpiar los datos operativos del dispositivo, mientras que Registros conserva la trazabilidad histórica.

---

## Expediente completo del cliente y ajustes de botones

**Estado:** pendiente de implementación  
**Módulo:** Clientes  
**Objetivo:** centralizar en un solo apartado toda la información y actividad relacionada con cada cliente.

### 1. Cambiar la acción «Editar» por «Expediente»

Actualmente, al seleccionar un cliente, aparecen dos botones: **Editar** y **Eliminar**.

- Cambiar el nombre y la función del botón **Editar** para que diga **Expediente**.
- Al pulsar **Expediente**, abrir una vista con el expediente completo de ese cliente.
- No abrir directamente el formulario de edición desde la lista de clientes.

### 2. Contenido de la vista Expediente

La vista debe funcionar como el lugar central para consultar todo lo referente al cliente e incluir:

- **Datos del cliente:** información de contacto y demás datos registrados.
- **Botón Editar:** ubicado dentro del expediente, para modificar los datos personales y de contacto del cliente.
- **Equipos registrados:** equipos asociados al cliente y su información.
- **Servicios actuales:** órdenes y servicios que continúan activos o pendientes.
- **Servicios pasados:** servicios finalizados y sus detalles.
- **Registros históricos:** historial de movimientos, servicios y demás registros relacionados con el cliente.
- **Toda la información adicional** que forme parte de su expediente.

Desde este apartado se debe poder consultar directamente la información del cliente sin tener que buscarla en diferentes secciones de la aplicación.

### 3. Diferenciación visual de los botones

Al seleccionar un cliente, conservar los dos botones, con estos cambios:

- **Expediente:** usar el morado que actualmente tiene el botón **Eliminar**.
- **Eliminar:** cambiarlo a un tono lila más claro.
- La diferencia de color debe hacer que **Expediente** sea la acción principal y que **Eliminar** se distinga como una acción secundaria y destructiva.

### 4. Criterios de aceptación

- [ ] Al seleccionar un cliente se muestran **Expediente** y **Eliminar**.
- [ ] Ya no aparece **Editar** en esa vista; su función de acceso se sustituye por **Expediente**.
- [ ] Al pulsar **Expediente**, se abre el expediente completo del cliente.
- [ ] Dentro del expediente aparece un botón **Editar** para modificar los datos del cliente.
- [ ] El expediente muestra los equipos registrados, servicios actuales, servicios pasados y registros históricos.
- [ ] Toda la información relacionada con ese cliente puede consultarse desde su expediente.
- [ ] El botón **Expediente** utiliza el morado que actualmente tiene **Eliminar**.
- [ ] El botón **Eliminar** utiliza un lila más claro.

