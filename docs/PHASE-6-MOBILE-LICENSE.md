# Fase 6: integración de licencias en eShokFix Mobile

## Alcance implementado en esta rama

- La opción **Licenciamiento** del menú abre un formulario integrado en la pantalla existente.
- La activación acepta pegar ID y código; el código aparece oculto por defecto y se limpia después de una activación válida.
- La pantalla ofrece validación online y comprobación offline.
- La app fija en el código fuente la clave pública Ed25519 de desarrollo registrada en App Manager; no descarga ni adopta claves de confianza durante la activación.
- El SDK guarda el token, ID estable de instalación y documentos firmados mediante `FlutterSecureLicenseStore`.
- El código de activación no se persiste.
- El SDK continúa rechazando HTTP remoto y exige HTTPS para servidores remotos.
- El SDK se mantiene como copia vendorizada para que el build de este repositorio privado no necesite credenciales para clonar otro repositorio privado. La fuente de verdad sigue en App Manager.

## Clave fijada

- Producto: `eshokfix`.
- Algoritmo: Ed25519.
- Key ID: `3f2e657a6554c522`.
- Clave pública Base64: `HavTjwX0oZ6cc+i9U6u2oxcKnSjnTx3zW71nEjBMXTc=`.
- Registro versionado: `eShokAppManager/docs/RELEASE-SIGNING-KEYS.md`.

El valor es una clave pública, no un secreto. La clave privada permanece en App Manager y no se distribuye con el APK. Si la autoridad cambia de clave, el pin del producto debe actualizarse y la app debe recompilarse mediante un procedimiento coordinado de rotación.

## Almacenamiento y Android

Se usa `flutter_secure_storage 10.3.4`. La versión 10.x mantiene compatibilidad con Android API 23; el mínimo del proyecto se fija en 23. El manifiesto ya deshabilita Android Auto Backup (`allowBackup=false`) para no restaurar valores cifrados sin la clave del Keystore del dispositivo.

## Toolchain Android fijado

- JDK 17 (también fijado en CI).
- Gradle Wrapper 9.5.0.
- Android Gradle Plugin 9.1.1.
- Kotlin integrado administrado por AGP 9; se retiró el plugin `org.jetbrains.kotlin.android` y se fijó el bytecode JVM en 17.
- `android.builtInKotlin=true`.
- `android.newDsl=false` temporalmente para mantener compatibilidad con los tipos DSL heredados de los plugins; la adopción del nuevo DSL queda separada de esta integración.

Flutter 3.50.1 exige AGP 9.1.1 o superior. Flutter 3.50 recomienda AGP 9.3.1 y Gradle 9.5.0 para proyectos nuevos; aquí usamos AGP 9.1.1 con Gradle 9.5.0 para respetar el mínimo que exige este Flutter y no introducir otra actualización mayor sin necesidad.

El paquete SDK se sincronizó desde App Manager después de integrar la Fase 5. No se guardan secretos del SDK en SQLite, preferencias planas ni logs.

## Prueba local desde un teléfono por USB

App Manager continúa escuchando solo en `127.0.0.1:8787`. No se debe abrir el firewall ni cambiar el host a `0.0.0.0`.

Con el teléfono conectado por USB y la depuración USB autorizada, ejecuta en la PC:

```powershell
adb devices
adb reverse tcp:8787 tcp:8787
```

Después compila/ejecuta eShokFix Mobile en ese teléfono:

```powershell
flutter pub get
flutter run
```

El teléfono puede usar `http://127.0.0.1:8787` a través del puente USB de ADB. Esto es una vía de desarrollo, no un mecanismo de acceso de producción por Wi-Fi.

Para una PC accesible por red, configurar una dirección HTTPS real y usarla en la compilación con:

```powershell
flutter run --dart-define=ESHOK_LICENSE_SERVER=https://servidor.example
```

No uses HTTP con una IP de LAN. El SDK lo rechazará.

## Verificaciones

- `flutter pub get`
- `flutter analyze`
- `flutter test`
- `flutter build apk --debug`

El CI de este repositorio ejecuta estos pasos en cada Pull Request y publica el APK debug como artefacto en los builds de main.

## Límites pendientes

- Ejecutar el ciclo en un teléfono físico con `adb reverse`.
- Comprobar persistencia de la autorización tras cerrar y volver a abrir la app.
- Revocar una licencia desde App Manager y comprobar que el siguiente `Validar online` refleja la revocación.
- Antes de distribución comercial, congelar el registro de release y verificar custodia/backup de la clave privada.
- El acceso remoto por Wi-Fi permanece fuera de alcance hasta que App Manager tenga TLS, autenticación de dispositivo y endurecimiento de red.
