# eShok License Client SDK

El paquete `packages/eshok_license_client` implementa el lado cliente del protocolo de licencias Ed25519 de eShok App Manager. No contiene autoridad de firma ni acceso administrativo.

## Responsabilidades

- Crear y conservar un identificador aleatorio por instalación. No utiliza IMEI, número de serie ni identificadores de hardware.
- Activar una licencia con `license_id` y el código de activación.
- Verificar la firma Ed25519 del documento de licencia y del comprobante de validación.
- Exigir una clave pública fijada en el producto. La clave recibida por red se compara con esa clave fijada; nunca se confía en ella como raíz de confianza.
- Guardar el token de activación y los documentos firmados mediante una implementación de `LicenseKeyValueStore`.
- Validar online y comprobar localmente el vencimiento, permisos, producto, instalación, gracia offline y retroceso del reloj.
- No guardar el código de activación después de usarlo.

## Almacenamiento

La aplicación debe proporcionar un `LicenseKeyValueStore` respaldado por almacenamiento seguro del sistema. eShokFix Mobile incluye `FlutterSecureLicenseKeyValueStore`, basado en `flutter_secure_storage`. En Android el paquete usa cifrado RSA-OAEP + AES-GCM por defecto y requiere Android API 23 o superior. El proyecto fija `minSdk` en al menos 23 y ya tiene `android:allowBackup="false"` para evitar restaurar datos cifrados sin la clave local del dispositivo.

No implementar el contrato con SharedPreferences sin cifrar, SQLite, archivos JSON ordinarios ni logs. El token de activación es un secreto equivalente a una credencial.

## Clave pública fijada

La autoridad local publica su clave con:

```http
GET /api/v1/licensing/public-key
```

El valor Base64 debe copiarse desde una fuente confiable y fijarse en la configuración de compilación del producto. La aplicación debe distribuir una clave conocida antes de recibir su primera activación. No debe descargar y aceptar automáticamente una clave desconocida en la misma conexión de activación.

Una rotación de clave requiere distribuir una nueva versión del producto o un mecanismo de actualización de confianza diseñado expresamente. El SDK falla de forma cerrada si la clave del servidor no coincide.

## Transporte y límite de red actual

`IoLicenseTransport` usa validación TLS normal del sistema operativo. Rechaza HTTP hacia direcciones remotas. Solo permite HTTP en loopback para desarrollo o pruebas locales.

**eShok App Manager sigue ligado a 127.0.0.1.** Por eso, esta entrega permite probar la lógica completa con transporte simulado y en una aplicación que se ejecute en la misma PC, pero todavía no permite que un teléfono Android alcance el servidor de la PC por Wi-Fi. No se ha abierto el firewall ni se ha cambiado el host del servicio. El acceso desde otros equipos requiere una fase posterior con HTTPS real y una configuración segura de red.

## Uso básico

```dart
final licenseClient = LicenseClient(
  baseUrl: serverUrl,
  productCode: 'eshokfix',
  trustedPublicKey: pinnedPublicKeyBase64,
  store: const FlutterSecureLicenseKeyValueStore(),
  requiredPermissions: const {'use'},
);

final activated = await licenseClient.activate(
  licenseId: licenseId,
  activationCode: activationCode,
  deviceLabel: 'Equipo de taller',
);

final localStatus = await licenseClient.checkLocal();

try {
  final onlineStatus = await licenseClient.validateOnline();
} on LicenseClientException {
  // Decide con localStatus/checkLocal si aún hay gracia offline.
}

licenseClient.close();
```

El ejemplo es de integración del SDK, no una pantalla funcional. La activación y las acciones de licencia se integrarán en la pantalla de Licenciamiento existente en una fase posterior.

## Estados locales

- `active`: documento y comprobante válidos, dentro de la vigencia y de la gracia offline.
- `pending`: la fecha de inicio todavía no llega.
- `expired`: la licencia ya venció.
- `offlineExpired`: terminó la gracia desde la última validación online.
- `revoked` / `suspended`: último estado comunicado por el servidor.
- `clockRollback`: el reloj local retrocedió respecto del último instante observado.
- `invalid`: los datos guardados o sus firmas no superaron la verificación.
- `unactivated`: esta instalación todavía no tiene una licencia.

Un cliente desconectado no puede detectar una revocación que aún no ha sincronizado. El límite offline firmado reduce la ventana, pero no sustituye una validación online.
