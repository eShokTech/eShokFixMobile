# eShokFix Printer Bridge

Servicio gratuito e independiente para compartir impresoras instaladas en Windows con eShokFix Mobile dentro de la red local. No requiere eShok App Manager, cuenta, licencia comercial ni conexión a Internet para imprimir.

## Qué hace
- Servicio de Windows con inicio automático.
- Puerto TCP local predeterminado: 8790 (no interfiere con App Manager).
- Descubre impresoras instaladas por Windows, incluidas USB, Bluetooth y red.
- Destinos independientes: \`pos\`, \`service\`, \`labels\`, \`documents\`.
- Recibe PNG/JPEG y entrega el trabajo al spooler/controlador de Windows.
- Token de uso para descubrimiento e impresión y clave administrativa separada para modificar asignaciones.
- Diagnóstico local en \`GET /api/v1/diagnostics\`.
- Configuración persistente en \`%ProgramData%\eShokFix\PrinterBridge\bridge.json\`.

## Instalación
1. Descarga y extrae \`eShokFix-printer-bridge-win-x64.zip\`.
2. Abre PowerShell como administrador.
3. Ejecuta \`Set-ExecutionPolicy -Scope Process Bypass -Force\`.
4. Ejecuta \`./install.ps1\`.
5. Copia la URL local y ambos tokens desde el archivo de configuración de ProgramData.
6. En eShokFix Mobile abre **Configuración → Impresoras y tickets → Impresoras**, captura URL, token de acceso y clave de administrador.
7. Pulsa **Conectar y buscar**, asigna impresoras y guarda.

El instalador conserva la configuración existente al actualizar el ejecutable. No elimina asignaciones ni credenciales. La regla de firewall se limita al perfil Private.

## API
Excepto \`GET /health\`, las rutas requieren \`X-eShok-Token\`.
Las modificaciones de asignaciones también requieren \`X-eShok-Admin-Token\`.

- \`GET /health\`
- \`GET /api/v1/printers\`
- \`GET /api/v1/assignments\`
- \`PUT /api/v1/assignments\` (administrador)
- \`GET /api/v1/diagnostics\`
- \`POST /api/v1/print\`

Destinos: \`pos\`, \`service\`, \`labels\`, \`documents\`.

## Seguridad y soporte
- No publiques el puerto 8790 en Internet.
- Usa únicamente redes privadas de confianza.
- No compartas los tokens. El token de administrador permite cambiar la configuración.
- Diagnóstico: \`http://IP-DE-LA-PC:8790/api/v1/diagnostics\` con el token de acceso.
- Para soporte, recopila estado del servicio, lista de impresoras y errores del spooler. No compartas el archivo bridge.json completo porque contiene credenciales.

## Alcance actual
La impresión utiliza los controladores instalados en Windows. Esto permite usar térmicas, impresoras de etiquetas y equipos convencionales siempre que el controlador pueda imprimir la imagen enviada. El Bridge no interpreta todavía comandos ESC/POS RAW, corte automático ni apertura de cajón. La API confirma que Windows aceptó el trabajo, no que el papel haya salido físicamente.
