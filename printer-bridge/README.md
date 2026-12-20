# eShokFix Printer Bridge

Puente de impresión para talleres que conectan sus impresoras a una PC Windows y quieren utilizarlas desde eShokFix Mobile.

## Estado
Primera versión del servicio y contrato HTTP. El empaquetado descargable se genera mediante GitHub Actions en Windows. La integración de configuración desde eShokFix Mobile se realizará en el siguiente paso.

## Funcionamiento
- Servicio de Windows con inicio automático.
- Escucha en el puerto TCP 8787.
- Detecta impresoras instaladas en Windows.
- Permite asignar impresoras distintas para `pos`, `service` y `labels`.
- Recibe tickets y etiquetas como PNG o JPEG y los envía al spooler de Windows.
- Autenticación mediante token aleatorio en el encabezado `X-eShok-Token`.
- Configuración persistente en `%ProgramData%\eShokFix\PrinterBridge\bridge.json`.

## Instalación
1. Descarga y extrae el artefacto `eShokFix-printer-bridge-win-x64`.
2. Abre PowerShell como administrador.
3. Ejecuta `Set-ExecutionPolicy -Scope Process Bypass`.
4. Ejecuta `./install.ps1`.
5. Consulta la IP local de la PC y el token en el archivo de configuración indicado por el instalador.
6. En eShokFix Mobile abre **Configuración → Impresoras y tickets → Impresoras**, captura la URL y el token, pulsa **Conectar y buscar**, asigna cada destino y guarda la configuración.

Las impresoras deben estar instaladas para todos los usuarios o disponibles para la cuenta del servicio de Windows.

## API
Todas las rutas excepto `GET /health` requieren `X-eShok-Token`.

- `GET /health`
- `GET /api/v1/printers`
- `GET /api/v1/assignments`
- `PUT /api/v1/assignments`

Ejemplo de asignación:
```json
{
  "assignments": {
    "pos": "EPSON TM-T20",
    "service": "EPSON TM-T20",
    "labels": "ZDesigner GK420d"
  }
}
```

- `POST /api/v1/print`

Ejemplo:
```json
{
  "destination": "service",
  "contentType": "image/png",
  "dataBase64": "<base64>",
  "jobName": "EF-000012",
  "copies": 1,
  "landscape": false
}
```

Destinos válidos: `pos`, `service`, `labels`.

## Seguridad
- No expongas el puerto 8787 a Internet.
- Usa redes privadas de confianza.
- No compartas el token; cambia `ApiToken` en el archivo de configuración y reinicia el servicio.
- La app móvil deberá guardar el token de forma segura y usarlo solo en la red local del taller.

## Limitaciones de esta versión
- Usa el controlador de impresión de Windows; corte, márgenes y densidad dependen del driver.
- No envía comandos ESC/POS RAW ni controla cortadores/cajones de dinero todavía.
- La API confirma que Windows aceptó el trabajo de impresión, no que el papel haya salido físicamente.
