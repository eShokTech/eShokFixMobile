# Publicación y actualización de eShokFix Mobile

## Canal estable

La última publicación estable confirmada es:

- Versión: `0.0.1.0048`
- Release: `mobile-958`
- `versionCode`: `958`
- APK: `eShokFix-Mobile-release.apk`

La siguiente compilación de funciones será **`0.0.1.0049`** y debe generar un `versionCode` superior a 958.

## Reglas obligatorias de continuidad

Cada APK que se distribuya como actualización debe conservar:

- Android `applicationId`: `com.eshokfix.mobile`.
- El certificado persistente de publicación estable.
- Un `versionCode` superior al de la instalación previa.
- Un APK `release` firmado, con nombre `eShokFix-Mobile-release.apk`.

El APK debug es únicamente un artefacto auxiliar de diagnóstico. No debe entregarse como reemplazo de la actualización estable.

## Certificado de firma

La huella SHA-256 histórica del certificado estable es:

`ecaa2ef2860ab4157aaff88260ddda142d67b0dce90b0b06f5a345b3c2bae3e9`

El workflow compara la firma del APK nuevo con esta huella. Si faltan los secretos de firma o cambia el certificado, la publicación debe detenerse. No se permite publicar silenciosamente un APK debug ni generar una nueva identidad de firma.

## Workflow y ramas autorizadas

`0.0.1.0048` se compila desde:

`feature/mobile-total-sync-0024`

Las ramas que actualmente tienen reglas de publicación firmada también incluyen `main`, `feature/mobile-navigation-pos-ux`, `feature/lectura-eshok-mobile-sync` y `feature/appmanager-secure-activation-sync`. La rama activa de integración multisucursal debe conservarse en esa allowlist.

Cada publicación crea un GitHub Release `mobile-<run_number>` y adjunta `eShokFix-Mobile-release.apk`. Antes de publicar, el workflow comprueba package ID, versionName, versionCode, tamaño y certificado de firma, y exige que el versionCode supere 930.

## Distribución administrada desde App Manager

GitHub Releases conserva el código fuente y los APK firmados. App Manager es la autoridad única para importar, almacenar, asignar y entregar cada versión:

- El panel local permite importar la última publicación o una publicación concreta desde GitHub.
- Cada APK importado se conserva en el almacenamiento de App Manager con su etiqueta, versión, `versionCode`, tamaño y SHA-256.
- Las asignaciones se pueden dirigir a todos los dispositivos, una licencia, un dispositivo concreto o un grupo.
- El grupo permite incorporar varios dispositivos y asignarles una misma versión.
- Una asignación posterior del mismo destino sustituye la activa anterior. Retirar una asignación no elimina el APK ni el historial.
- Las asignaciones específicas tienen prioridad sobre la asignación global: dispositivo, grupo, licencia y global.
- El gateway HTTPS exige el token de activación y el ID de instalación del dispositivo; no permite descargar una versión que no esté asignada a ese equipo.
- Antes de instalar, el móvil comprueba tamaño, cabecera ZIP y SHA-256 del APK recibido desde App Manager.

La app utiliza la URL HTTPS, el token y el ID de instalación ya guardados durante la activación empresarial. No consulta GitHub directamente ni fija `127.0.0.1` como servidor. App Manager descarga el APK desde GitHub una vez y lo entrega desde su propio almacenamiento.

Rutas administrativas del panel local:
- `GET /api/v1/apps/eshokfix/updates/releases`
- `POST /api/v1/apps/eshokfix/updates/releases/import-latest`
- `POST /api/v1/apps/eshokfix/updates/assignments`
- `GET /api/v1/apps/eshokfix/updates/assignments`

Rutas del gateway móvil:
- `GET /api/v1/apps/eshokfix/updates/assigned`
- `GET /api/v1/apps/eshokfix/updates/{release_id}/apk`

El APK estable debe estar firmado y pasar validaciones package/versionCode/certificado.

## Lista de comprobación de .0040

1. `flutter analyze --fatal-infos` sin errores, warnings ni infos fatales.
2. Todos los tests Flutter y de SQLite pasan.
3. Pruebas de App Manager para autorización de adjuntos, integridad SHA-256, aislamiento de licencia y cursor bloqueado hasta que el archivo esté listo.
4. APK release firmado con versionName `0.0.1.0040` y versionCode superior a 817.
5. Firma verificada contra la huella histórica y package ID `com.eshokfix.mobile`.
6. APK publicado como `eShokFix-Mobile-release.apk` en el canal estable.
7. App Manager puede consultar y descargar el APK.
8. Instalación in-place sobre .0040 y prueba física entre el teléfono principal y al menos una sucursal.

La publicación automatizada no sustituye la última comprobación física entre dos dispositivos autorizados.


## Corrección de evidencias y sesión en segundo plano (.0040)

- Tocar la miniatura de una evidencia abre la imagen a pantalla completa y permite ampliarla con gesto de zoom.
- El comportamiento es común a los registros locales y a los archivos recibidos desde Lectura eShok, por lo que funciona en el teléfono principal y en las sucursales.
- El botón **Exportar** abre el selector de documentos de Android para guardar la fotografía en la ubicación elegida.
- Compartir directamente por WhatsApp queda reservado para una siguiente actualización.
- Cambiar a otra aplicación, abrir la cámara o utilizar el selector de archivos no revoca la sesión. La autenticación continúa aplicando el límite de inactividad de 30 minutos y la vigencia absoluta de 12 horas; cerrar sesión manualmente sigue revocándola.


## Corrección de evidencias remotas (.0040, publicación correctiva)

- La sincronización vuelve a intentar adjuntos pendientes al terminar de aplicar el lote de cambios, cuando ya existen los expedientes y sus relaciones locales.
- La fotografía provisional se vincula por expediente y nombre de archivo cuando el formato de fecha del snapshot no coincide exactamente con el evento binario.
- El botón de actualización del expediente solicita una sincronización real a Lectura; ya no se limita a volver a consultar SQLite local.
- Mientras el archivo no esté disponible se identifica como pendiente de sincronizar, y tocar la miniatura intenta recuperar el adjunto.
- Se conserva la verificación de tamaño y SHA-256 antes de guardar el archivo.


## Servicios configurables y recepción rápida (.0047)

- El técnico selecciona el servicio desde el catálogo de Configuración; no necesita escribirlo manualmente.
- Diagnóstico abre el expediente directamente en estado DIAGNOSTICO y no muestra el paso de anticipo.
- Los servicios admiten cuatro reglas: anticipo y saldo, tarifa fija, cobro pendiente o sin cobro inicial.
- Los expedientes de diagnóstico solo cambian de servicio después de que el cliente autoriza y la autorización queda registrada.
- Después de confirmar el servicio y su cotización, el paso 2 de anticipo aparece únicamente si la regla del servicio lo requiere.
- Los datos secundarios de recepción se agrupan como opcionales para mantener corto el registro.
- Los estados de espera, reparación y pruebas se presentan como En proceso. Se mantienen los estados internos y las transiciones que protegen autorizaciones, pagos e historial.
- La migración aprovecha el esquema existente y conserva expedientes, pagos y datos de Lectura eShok.
- La actualización se distribuye por el mismo canal de App Manager / GitHub Releases, con `com.eshokfix.mobile`, certificado estable y APK release firmado `eShokFix-Mobile-release.apk`. No se distribuye un APK debug como actualización.


## Flujo de órdenes y compatibilidad de estados (.0048)

- Estados principales: REGISTRADO, DIAGNOSTICO, ESPERANDO_AUTORIZACION, EN_REPARACION, LISTO y ENTREGADO. CANCELADO es terminal.
- REGISTRADO avanza a DIAGNOSTICO; DIAGNOSTICO pasa a ESPERANDO_AUTORIZACION; la reparación no puede comenzar hasta registrar la autorización del cliente; después avanza a EN_REPARACION, LISTO y ENTREGADO.
- Espera de refacciones y pruebas quedan como información operativa del expediente y eventos de historial. No sustituyen el estado principal ni agregan pantallas obligatorias.
- La migración SQLite 16 a 17 normaliza los códigos antiguos: RECIBIDO → REGISTRADO; ESPERA_AUTORIZACION → ESPERANDO_AUTORIZACION; ESPERA_REFACCION, REPARACION y PRUEBAS → EN_REPARACION. Los eventos históricos no se reescriben y las marcas de refacción/pruebas se conservan en operational_stage.
- En Lectura eShok, status mantiene los códigos conocidos por clientes PC existentes y workflow_status comunica el estado canónico móvil. El móvil acepta workflow_status o, en su ausencia, normaliza status heredado.
- Para una reparación, la recepción presenta Total y Anticipo. Restante se calcula como Total menos Anticipo. El importe del anticipo permanece en payments, cash_movements y sync_outbox; no se reemplaza ni se pierde el historial de cobros.
- El APK .0048 debe conservar applicationId com.eshokfix.mobile y el certificado SHA-256 estable ya validado en .0047. La publicación solo se considera terminada después de validar el APK release firmado y el GitHub Release.


## Informes de diagnóstico y evidencias clasificadas (.0049)

- Migración SQLite 17 a 18 crea diagnostic_reports y agrega category a evidences, conservando las fotografías existentes con categoría GENERAL.
- El diagnóstico reparable registra fallas, recomendación, servicio propuesto y cotización. El expediente pasa a ESPERANDO_AUTORIZACION, pero la cotización no se agrega al total ni genera pagos hasta que el cliente autorice y el técnico confirme el servicio.
- El diagnóstico no reparable registra fallas y motivo, pasa a LISTO para recogida y mantiene total y pagos sin cambios.
- Ambos resultados preparan un mensaje personalizado de WhatsApp usando el número del cliente. La aplicación registra que abrió WhatsApp, no que el mensaje fue enviado.
- Las evidencias se clasifican por lote como DAÑO_PREVIO, DIAGNOSTICO, HALLAZGO_ADICIONAL, PROCESO o ENTREGA. La categoría y descripción viajan en los metadatos de sincronización.
- Se conservan applicationId, certificado estable, nombre del APK release y canal de App Manager / GitHub Releases. .0049 debe usar versionCode superior a 958.


## Flujo integral de recepción, diagnóstico y fallas extra (.0049)

- Recepción: cuando el servicio elegido es Diagnóstico, el expediente entra en DIAGNOSTICO. Cualquier servicio preestablecido entra directamente en EN_REPARACION y queda marcado como preautorizado por el servicio seleccionado. En recepción se captura Total y Anticipo; Restante se calcula y se guarda con el historial de pagos y caja.
- Expedientes heredados: migración SQLite 18 a 19 convierte órdenes antiguas RECIBIDO/REGISTRADO con servicios distintos de Diagnóstico en EN_REPARACION y registra la preautorización en los campos de autorización. Los estados antiguos de reparación conservan su trabajo y reciben la marca de autorización cuando faltaba.
- Pantalla de expediente: se reemplaza la cuadrícula de estados por una tarjeta de progreso con acciones contextuales. Un servicio preautorizado no requiere un botón de inicio. En reparación se puede notificar terminado; en LISTO se finaliza la entrega. CANCELADO sigue siendo terminal.
- Diagnóstico reparable: el técnico registra fallas, recomendación, servicio propuesto y cotización. El informe abre WhatsApp para pedir autorización; el total de la reparación no se incorpora hasta que se registre la autorización y se confirme el servicio.
- Diagnóstico no reparable: registra fallas y motivo, abre WhatsApp para solicitar recogida y pasa a LISTO sin crear cargos ni garantía de reparación. El resultado se conserva visible en el expediente.
- Falla extra durante reparación: el técnico registra descripción, recomendación y cotización, y abre WhatsApp para pedir aprobación. La cotización queda pendiente y no altera el total. La autorización agrega mano de obra, refacciones y descuento al expediente original; el rechazo queda auditado. No se permite finalizar mientras existan fallas extra pendientes.
- Evidencias: clasificación por lote en DAÑO_PREVIO, DIAGNOSTICO, HALLAZGO_ADICIONAL, PROCESO o ENTREGA. Categoría y descripción se replican con Lectura eShok.
- Sincronización: los snapshots de órdenes incluyen informes de diagnóstico, fallas extra, autorizaciones y categorías de evidencia. Se mantiene la traducción de status legado para compatibilidad PC.
- Publicación: mismo applicationId com.eshokfix.mobile, certificado estable y canal GitHub Releases / App Manager. Solo se considera completa después de análisis, pruebas, compilación release firmada, validación del certificado y publicación in-app.


## Flujo de evidencias obligatorias y cierre de expediente (.0050)

- Servicios preestablecidos heredados que llegan desde PC en REGISTRADO se inician automáticamente en EN_REPARACION, con autorización de servicio registrada. Diagnóstico conserva su flujo separado.
- El bloque de trabajo contiene un único acceso principal a Evidencias. La sección inferior queda destinada a consultar, ampliar y exportar las fotografías.
- La acción «Registrar entrega y notificar al cliente» abre primero la cámara. El técnico debe capturar y guardar al menos una fotografía con categoría ENTREGA. Si cancela o no guarda, la orden no pasa a LISTO y no se prepara el mensaje de WhatsApp.
- Para el cierre se revisa el cumplimiento de evidencias: DAÑO_PREVIO, ENTREGA, DIAGNOSTICO cuando el servicio fue diagnóstico y HALLAZGO_ADICIONAL cuando el expediente tuvo fallas extra. Las categorías ausentes se guardan en evidence_missing_categories y generan un aviso permanente al cerrar.
- Al pasar a ENTREGADO o CANCELADO se fija evidence_locked_at. No se pueden agregar evidencias después del cierre.
- El permiso exclusivo orders.evidence.admin, reservado a ADMIN, permite consultar evidencias de expedientes cerrados, eliminar evidencias o borrar el aviso de faltantes. Cada acción administrativa se registra en auditoría y la eliminación se replica mediante el snapshot del expediente.
- Migración SQLite 19 a 20 agrega los campos de cumplimiento y bloqueo. Se conservan las evidencias existentes.
- Publicación .0050: mismo package ID, certificado estable y canal de actualización GitHub Releases / App Manager.


## Resumen operativo del expediente y estado visual (.0051)

- La fecha de ingreso se muestra con la etiqueta «Registrado» en todos los estados.
- El encabezado prioriza folio, estado, marca/modelo, cliente, servicio, técnico, teléfono de contacto y fecha estimada de entrega cuando existe.
- Cuando hay importe cotizado, el encabezado presenta total, anticipo pagado y restante en una franja compacta.
- El icono del flujo de trabajo tiene un aro con resplandor lila animado durante diagnóstico y reparación; verde en LISTO; morado fijo en ENTREGADO; rojo fijo en CANCELADO.
- Se mantiene el apartado de piezas para una siguiente definición funcional, sin alterar su lógica ni el POS.
- Publicación .0051: mismo identificador de paquete, certificado estable y canal oficial App Manager / GitHub Releases.


## Encabezado de expediente y consulta de garantía (.0052)

- La fecha de ingreso se presenta con la etiqueta «Registrado» en todos los expedientes, incluidos los históricos que se muestran con la misma fecha de recepción.
- El encabezado mantiene folio, estado, marca/modelo y cliente; prioriza servicio, técnico asignado, contacto, entrega estimada y falla reportada.
- El resumen económico existente se conserva: total, anticipo y restante.
- El icono de estado del flujo de trabajo tiene resplandor neón lila animado durante diagnóstico y reparación, verde fijo en LISTO, morado fijo en ENTREGADO y rojo fijo en CANCELADO.
- Al terminar la reparación, si el expediente tiene días de garantía asignados, aparece un botón en la esquina inferior derecha del encabezado. En LISTO indica que el periodo inicia al entregar el equipo. Después de la entrega muestra garantía vigente o vencida.
- El botón abre un registro de solo consulta con folio, equipo, servicio, cliente, duración, fecha de inicio y vencimiento. El inicio se calcula desde delivered_at para no consumir garantía antes de que el cliente reciba el equipo.
- No se altera el apartado de piezas ni el POS; quedan para una definición funcional posterior.
- Publicación .0052: mismo package ID, certificado estable y canal oficial App Manager / GitHub Releases.


## Ajuste visual minimalista del encabezado (.0053)

- Se conserva la tarjeta original y se eliminan las etiquetas tipo pastilla, iconos decorativos y recuadros añadidos para los datos secundarios.
- Fecha, servicio, técnico, contacto, entrega estimada y falla reportada se presentan únicamente como texto con jerarquía tipográfica discreta.
- El acceso a la garantía se presenta como texto interactivo, sin icono ni contorno.
- Se conservan el indicador de estado, su animación por estado, el resumen económico y la consulta de garantía.
- Publicación .0053: mismo package ID, certificado estable y canal oficial App Manager / GitHub Releases.


## Refacciones de taller separadas del cobro POS (.0054)

- El inventario es un catálogo único de artículos disponibles para venta en POS y para consumo interno en expedientes.
- En POS, agregar el artículo al carrito conserva su precio de venta, genera una venta normal y registra el ingreso correspondiente.
- En un expediente, el botón «Agregar refacción» solo solicita artículo y cantidad. No solicita ni muestra precio al cliente.
- Al confirmar una refacción, se valida existencia suficiente, se descuenta el stock y se registra el movimiento OUT vinculado al folio del expediente.
- La refacción queda registrada con importe facturable cero: no modifica parts_total, total, saldo, pagos ni caja. Su importe ya está incluido en la cotización del técnico y no debe cobrarse dos veces.
- La sincronización de la salida incluye los indicadores inventory_only=true y billing_mode=INCLUDED_IN_QUOTE para distinguirla de una venta POS.
- Los registros históricos que ya tenían precio en order_parts conservan sus importes y se muestran como registros anteriores; no se recalculan ni se alteran.
- Publicación .0054: mismo package ID, certificado estable y canal oficial App Manager / GitHub Releases.


## Búsqueda por código y reversión de refacciones (.0055)

- El selector de refacciones permite filtrar por nombre, SKU o código de barras.
- El botón de escáner abre el lector de cámara existente de eShokFix. Al reconocer un código, busca el artículo en inventario y lo selecciona si tiene existencias.
- Si el código no existe o el artículo no tiene existencias, se informa al técnico sin modificar el expediente.
- Cada refacción asignada tiene una acción para quitarla, disponible mientras el expediente no esté ENTREGADO ni CANCELADO y el usuario tenga permiso de gestión.
- Al confirmar la eliminación, se borra la asignación, se devuelve la cantidad al inventario y se registra un movimiento IN de reversión.
- La eliminación queda en auditoría y sync_outbox. No cambia parts_total, total, pagos ni caja, porque la refacción del expediente es solo consumo de inventario.
- Publicación .0055: mismo package ID, certificado estable y canal oficial App Manager / GitHub Releases.


## Reversión segura de registros históricos de refacciones (.0056)

- Al quitar una refacción antigua que tenía un importe facturable, el sistema resta ese importe de parts_total y recalcula el total de la orden.
- La operación se rechaza si el nuevo total quedaría por debajo de los pagos ya registrados, evitando inconsistencias de saldo o caja.
- Las refacciones nuevas de consumo interno tienen importe cero y su retiro únicamente devuelve existencias.
- Publicación .0056: mismo package ID, certificado estable y canal oficial App Manager / GitHub Releases.
