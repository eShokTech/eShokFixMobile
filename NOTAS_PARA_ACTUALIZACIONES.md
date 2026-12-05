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

---

## Limpieza de Interconexión multisucursal y del apartado Mi licencia

**Estado:** pendiente de implementación  
**Módulos:** Interconexión multisucursal / Mi licencia  
**Objetivo:** retirar flujos antiguos que ya serán sustituidos por la sincronización remota mediante el túnel de App Manager y simplificar la información visible al cliente.

### 1. Interconexión multisucursal: retirar conexión directa teléfono a teléfono

Eliminar completamente de la interfaz y del flujo de la aplicación el apartado **Conexión directa de teléfono a teléfono**.

Retirar todo lo relacionado con el mecanismo anterior, incluyendo:

- Teléfono principal que envía datos.
- Teléfono receptor que recibe la invitación.
- Generación, copia, envío y recepción de códigos.
- Respuestas o códigos de conexión.
- Pantallas, instrucciones, estados, botones y procesos asociados a esa conexión directa/P2P.
- Cualquier flujo duplicado de transferencia manual de la base de datos entre teléfonos.

**Sustitución prevista:** la sincronización de la base de datos debe realizarse mediante el servicio remoto que ya se desarrolló, asociado a la licencia y operando a través del túnel actual de App Manager. Ese servicio debe encargarse de mantener actualizada la base de datos de las sucursales autorizadas, sin que el usuario tenga que generar ni intercambiar invitaciones o códigos manualmente.

**Importante:** este mecanismo de sincronización todavía está pendiente de una prueba funcional real. Antes de retirar definitivamente cualquier componente técnico que pudiera ser necesario para la nueva sincronización, verificar que el servicio remoto puede actualizar correctamente la base de datos de una sucursal autorizada. La interfaz y el flujo antiguo sí quedan marcados para eliminación; no se debe eliminar infraestructura compartida que utilice el nuevo servicio.

### 2. Mi licencia: limpieza completa de la información visible

Rediseñar el apartado **Mi licencia** para mostrar únicamente la información que el cliente necesita conocer:

1. **Producto**
2. **Sucursal**
3. **Tipo de dispositivo** (principal o secundario)
4. **Dispositivo** (fabricante y modelo)
5. **Límite de sucursales**
6. **Equipos por sucursal**
7. **Vigencia**

No mostrar en la vista del cliente identificadores internos, IDs de organización, IDs de dispositivo, datos técnicos, claves, tokens, firmas, detalles de autorización ni información de diagnóstico.

La presentación debe ser limpia, profesional, visualmente ordenada y fácil de entender. No debe parecer una pantalla técnica de administración.

### 3. Normalización del fabricante del dispositivo

Corregir la presentación del nombre del fabricante:

- Mostrar **Samsung**, no **samsung**.
- Aplicar capitalización profesional al fabricante de cualquier dispositivo.
- Mantener el modelo del dispositivo tal como corresponda, separado claramente del fabricante.

Ejemplo: **Samsung SM-S921B**, en lugar de **samsung SM-S921B**.

### 4. Opciones que se conservan temporalmente solo para administración

- **Conexión de App Manager:** conservarla por ahora como herramienta administrativa/de contingencia, para el caso de que falle el túnel actual o sea necesario cambiar su dirección. No debe presentarse como una opción de uso normal para el cliente. Se retirará antes del lanzamiento público de la aplicación real.
- **Clave comercial:** conservarla temporalmente solo para administración y recuperación excepcional. No debe mostrarse como información ordinaria del cliente. Se retirará antes del lanzamiento público, cuando ya no sea necesaria para el flujo administrativo.

### 5. Recuperación y mantenimiento: revisar antes de decidir su destino

No eliminar todavía este apartado. Primero documentar su función y confirmar qué acciones siguen siendo necesarias con el nuevo esquema de App Manager.

En el código actual, este apartado contiene funciones relacionadas con:
- Guardar o introducir la **clave comercial ESHK** para recuperar el cupo principal.
- **Recuperar en este dispositivo** la autorización del dispositivo principal cuando se perdió o cambió el identificador local. La operación solicita al App Manager recuperar el cupo principal existente y advierte que la autorización anterior puede dejar de funcionar.
- **Comprobar licencia**, que consulta el estado de la licencia y verifica la respuesta/autorización del servidor.
- Mostrar una indicación específica para sucursales secundarias: si pierden su autorización local, el dispositivo principal debe emitir una nueva invitación.

Estas funciones son de recuperación y diagnóstico, no datos que un cliente necesite consultar de manera cotidiana. Revisar si App Manager ya cubre cada caso y, después de comprobarlo, decidir si:
- se elimina el apartado de la interfaz del cliente;
- se conserva una herramienta de diagnóstico oculta o exclusiva para administración; o
- se reemplaza por una recuperación automática mediante el túnel.

**Decisión pendiente:** no borrar la lógica de recuperación hasta comprobar que existe un procedimiento alternativo funcional para recuperar el dispositivo principal y volver a autorizar una sucursal secundaria.

### 6. Criterios de aceptación

- [ ] Desaparece por completo de Interconexión multisucursal la sección **Conexión directa de teléfono a teléfono**.
- [ ] Ya no existen pantallas ni controles para generar, copiar, enviar, recibir o responder códigos de conexión directa.
- [ ] La sincronización de sucursales se realiza mediante el servicio remoto de App Manager asociado a la licencia y al túnel actual.
- [ ] Se prueba en dispositivos reales que la base de datos de la sucursal se actualiza correctamente antes de retirar componentes técnicos compartidos.
- [ ] **Mi licencia** muestra exclusivamente producto, sucursal, tipo de dispositivo, dispositivo, límite de sucursales, equipos por sucursal y vigencia.
- [ ] Se ocultan IDs internos, claves, tokens, firmas y detalles técnicos de la vista del cliente.
- [ ] El fabricante se presenta con capitalización profesional, por ejemplo **Samsung**.
- [ ] La conexión de App Manager se conserva temporalmente como herramienta administrativa de contingencia, no como opción normal del cliente.
- [ ] La clave comercial se conserva temporalmente solo para administración.
- [ ] Se documenta y valida la función de Recuperación y mantenimiento antes de decidir si se elimina, se oculta o se sustituye.
- [ ] No se rompe la recuperación de la licencia principal ni la reautorización de sucursales secundarias.

