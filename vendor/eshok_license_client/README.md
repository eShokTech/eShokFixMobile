# eShok License Client (vendored)

Este paquete es un espejo local del SDK de
`eShokTech/eShokAppManager/clients/dart/eshok_license_client`, sincronizado
desde el commit de integración de Fase 5.

La fuente de verdad permanece en eShok App Manager. Se mantiene esta copia
para que eShokFix Mobile pueda compilar en CI sin requerir credenciales de
lectura cruzada entre dos repositorios privados.

Al actualizar el SDK:

1. Sincronizar los archivos de `lib/` desde App Manager.
2. Mantener el `pubspec.yaml` del paquete alineado con el upstream.
3. Ejecutar `flutter pub get`, `flutter analyze` y `flutter test`.
4. Registrar el SHA upstream en el commit de sincronización.

No modificar el contrato criptográfico ni el transporte desde el consumidor.
La app solo implementa el almacenamiento seguro y la experiencia de usuario.
