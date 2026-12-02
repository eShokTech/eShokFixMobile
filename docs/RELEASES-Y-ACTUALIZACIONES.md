# Publicación y actualización de eShokFix Mobile

## Regla de distribución

Cada versión que se entrega para probar o usar como actualización debe conservar:

- applicationId Android: `com.eshokfix.mobile`;
- certificado persistente de la publicación estable;
- un `versionCode` mayor al ya instalado;
- APK de tipo **release** firmado, publicado como `eShokFix-Mobile-release.apk`.

El APK `eShokFix-Mobile-debug` es solo un artefacto auxiliar de diagnóstico. No debe entregarse como reemplazo de la actualización estable.

## Certificado de continuidad

La versión estable `mobile-486` (`0.0.1.012`, versionCode `486`) se verificó con este SHA-256 de certificado:

`ecaa2ef2860ab4157aaff88260ddda142d67b0dce90b0b06f5a345b3c2bae3e9`

El workflow compara las firmas de debug y release y exige que coincidan con esta huella. Si faltan secretos de firma o cambia el certificado, la publicación se detiene. No se permite completar silenciosamente solo con un APK debug.

## Versionado y workflow

La versión de aplicación se incrementa de `0.0.1.012` a `0.0.1.013`. El workflow asigna el `versionCode` con `github.run_number`, que debe ser superior al último publicado.

Las ramas autorizadas para crear una actualización firmada son:

- `main`;
- `feature/mobile-navigation-pos-ux`;
- `feature/lectura-eshok-mobile-sync`.

Cada publicación crea un GitHub Release `mobile-<run_number>` y adjunta `eShokFix-Mobile-release.apk` como última versión. El workflow verifica applicationId, versionName, versionCode y certificado antes de publicar.

## Cómo la encuentra e instala el teléfono

App Manager consulta la publicación más reciente de GitHub usando su token de solo lectura y expone:

- `GET /api/v1/apps/eshokfix/updates/latest`;
- `GET /api/v1/apps/eshokfix/updates/latest/apk`.

El móvil usa la dirección de App Manager guardada durante la activación de la licencia. No debe fijar `127.0.0.1` como servidor, porque en Android esa dirección representa al propio teléfono y no a la PC que ejecuta App Manager.

Android valida que el APK pertenezca a `com.eshokfix.mobile` y tenga un versionCode mayor. Al instalarse sobre la misma firma y el mismo applicationId, Android conserva los datos privados de la instalación existente.

## Lista de comprobación de cada entrega

1. Flutter analyze y todos los tests pasan.
2. Se configura la keystore estable. La falta de secretos debe fallar la ejecución.
3. Se compila el APK release con la versión y versionCode nuevos.
4. Se verifica la firma contra la huella histórica y el package ID.
5. Se valida que versionCode supere la última versión publicada.
6. Se publica el GitHub Release como última versión.
7. App Manager puede consultar/descargar esa publicación y el teléfono puede instalarla sobre la instalación existente.
