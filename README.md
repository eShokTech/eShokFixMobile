# eShokFix Mobile

Aplicación Android Flutter para operación de talleres, con SQLite local y arquitectura offline-first. La sincronización empresarial se realiza con **eShok App Manager**, que conserva la autoridad central de licencias, organizaciones, dispositivos, sucursales y auditoría.

## Arquitectura

- **eShok App Manager PC:** autoridad de licencias y gateway central de Lectura eShok.
- **eShokFix Mobile:** aplicación operativa para el taller; cada teléfono mantiene sus datos locales y una cola durable.
- **Sucursales:** se incorporan a la misma empresa mediante la licencia y aprobación de App Manager.
- **Lectura eShok:** transporte HTTPS/WebSocket para publicar operaciones y recuperar cambios confirmados.
- **Identidad:** UUID remotos por entidad y UUID idempotentes por operación; las claves primarias SQLite no se comparten.
- **Offline-first:** si se pierde Internet, el taller continúa trabajando y las operaciones pendientes se reintentan al recuperar conexión.

No se utiliza una base administrativa paralela en cada sucursal ni se requiere ADB para el transporte remoto. Las conexiones remotas deben usar HTTPS.

## Módulos de negocio conectados

Lectura eShok sincroniza clientes, proveedores, catálogo, órdenes de servicio, ventas/POS, compras, recepción, movimientos de inventario, pagos, caja, cortes y evidencias. Las órdenes conservan sus relaciones con cliente/equipo, eventos, estados, autorización, piezas, pagos, devoluciones y garantías.

Los movimientos financieros y de inventario se transmiten como operaciones idempotentes. Los cambios concurrentes se conservan como conflictos para resolución explícita, en lugar de sobrescribir silenciosamente datos de otra sucursal.

### Evidencias y archivos

Los metadatos del expediente se sincronizan junto con la orden. Los archivos binarios se transfieren por una ruta autenticada separada:

- UUID de operación estable.
- Límite de 20 MB por archivo.
- MIME, tamaño y SHA-256 verificados.
- Almacenamiento asociado a la licencia en App Manager.
- Descarga autenticada por la sucursal autorizada.
- Reintentos idempotentes y actualización de la evidencia pendiente, sin duplicar filas.

Consulta el contrato técnico en [docs/LECTURA-MOBILE-SYNC.md](docs/LECTURA-MOBILE-SYNC.md).

## Licenciamiento y autoridad

La activación empresarial, las invitaciones de sucursales, la aprobación de dispositivos, los leases Ed25519, los usuarios compartidos por licencia y las revocaciones se administran desde eShok App Manager. El teléfono principal administra el directorio empresarial; las sucursales autorizadas consumen ese directorio y conservan una caché local para operar sin conexión.

La app no crea licencias ni mantiene políticas comerciales propias. App Manager PC sigue siendo la autoridad única.

## Actualizaciones Android

El canal estable publica APK release firmado desde GitHub Releases. App Manager consulta la publicación privada con su token de solo lectura y entrega los metadatos y el APK a eShokFix. El teléfono valida el package ID, la firma y el versionCode antes de solicitar la instalación nativa.

- Package ID: `com.eshokfix.mobile`
- Última versión estable previa a esta etapa: `0.0.1.0038`, release `mobile-790`
- Versión objetivo de esta etapa: `0.0.1.0039`
- El APK debe conservar la firma estable y superar el versionCode 790 para instalarse encima sin borrar datos.

Consulta las reglas en [docs/RELEASES-Y-ACTUALIZACIONES.md](docs/RELEASES-Y-ACTUALIZACIONES.md).

## Compilar y probar

Requiere Flutter estable, Android SDK Platform 36 y JDK 17.

```bash
flutter pub get
flutter analyze --fatal-infos
flutter test
flutter build apk --debug
```

Para distribución se utiliza el workflow firmado de GitHub Actions. El APK debug es diagnóstico y no sustituye el APK release firmado.

## Seguridad y datos

- Los PIN/credenciales no se envían en texto plano ni se guardan en preferencias ordinarias.
- El token de activación se conserva en almacenamiento seguro.
- App Manager verifica la licencia, instalación, dispositivo y autorización.
- Los datos operativos permanecen en SQLite local; las copias de seguridad y migraciones deben conservarse entre actualizaciones.
- Las revocaciones explícitas confirmadas por App Manager son terminales, aunque el dispositivo pueda continuar trabajando localmente ante una desconexión temporal.


## Perfiles comerciales

La definición inicial de perfiles por organización está documentada en:
- [Perfiles comerciales](docs/PERFILES-COMERCIALES.md)
- [Contrato de capacidades de la app](docs/CONTRATO-PERFIL-COMERCIAL.md)

La capa de dominio y sus pruebas están en `lib/domain/commercial_profile.dart` y `test/domain/commercial_profile_test.dart`. La navegación existente se mantiene sin cambios hasta recibir el perfil autorizado desde App Manager/eShokProveedor.
