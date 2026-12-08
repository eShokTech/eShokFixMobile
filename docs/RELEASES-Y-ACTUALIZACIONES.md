# Publicación y actualización de eShokFix Mobile

## Canal estable

La última publicación estable confirmada antes de la Etapa B es:

- Versión: `0.0.1.0038`
- Release: `mobile-790`
- `versionCode`: `790`
- APK: `eShokFix-Mobile-release.apk`

La siguiente publicación de esta rama es **`0.0.1.0039`**, con un `versionCode` generado por `github.run_number` superior a 790.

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

La publicación de `0.0.1.0039` se compila desde:

`feature/mobile-total-sync-0024`

Las ramas que actualmente tienen reglas de publicación firmada también incluyen `main`, `feature/mobile-navigation-pos-ux`, `feature/lectura-eshok-mobile-sync` y `feature/appmanager-secure-activation-sync`. La rama activa de integración multisucursal debe conservarse en esa allowlist.

Cada publicación crea un GitHub Release `mobile-<run_number>` y adjunta `eShokFix-Mobile-release.apk`. Antes de publicar, el workflow comprueba package ID, versionName, versionCode, tamaño y certificado de firma, y exige que el versionCode supere 790.

## Distribución desde App Manager

eShok App Manager obtiene la publicación privada más reciente con su token de solo lectura y expone:

- `GET /api/v1/apps/eshokfix/updates/latest`
- `GET /api/v1/apps/eshokfix/updates/latest/apk`

eShokFix utiliza la autoridad HTTPS de App Manager guardada durante la activación empresarial. No debe fijar `127.0.0.1` como dirección del servidor en un teléfono, porque esa dirección apunta al propio dispositivo.

El móvil valida el paquete `com.eshokfix.mobile` y que el versionCode sea mayor. Android conserva los datos privados cuando el APK nuevo usa el mismo package ID y certificado.

## Lista de comprobación de .0039

1. `flutter analyze --fatal-infos` sin errores, warnings ni infos fatales.
2. Todos los tests Flutter y de SQLite pasan.
3. Pruebas de App Manager para autorización de adjuntos, integridad SHA-256, aislamiento de licencia y cursor bloqueado hasta que el archivo esté listo.
4. APK release firmado con versionName `0.0.1.0039` y versionCode superior a 790.
5. Firma verificada contra la huella histórica y package ID `com.eshokfix.mobile`.
6. APK publicado como `eShokFix-Mobile-release.apk` en el canal estable.
7. App Manager puede consultar y descargar el APK.
8. Instalación in-place sobre .0038 y prueba física entre el teléfono principal y al menos una sucursal.

La publicación automatizada no sustituye la última comprobación física entre dos dispositivos autorizados.
