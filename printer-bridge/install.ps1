$ErrorActionPreference = "Stop"
$serviceName = "eShokFixPrinterBridge"
$exe = Join-Path $PSScriptRoot "EShokFix.PrinterBridge.exe"
if (-not (Test-Path $exe)) { throw "No se encontró EShokFix.PrinterBridge.exe." }
$dataDir = Join-Path $env:ProgramData "eShokFix\PrinterBridge"
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
$configPath = Join-Path $dataDir "bridge.json"
if (-not (Test-Path $configPath)) {
  $apiToken = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
  $adminToken = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
  @{ Port = 8790; ApiToken = $apiToken; AdminToken = $adminToken; Assignments = @{ pos = ""; service = ""; labels = ""; documents = "" } } |
    ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 $configPath
}
$config = Get-Content $configPath -Raw | ConvertFrom-Json
if (-not $config.AdminToken) {
  $config | Add-Member -NotePropertyName AdminToken -NotePropertyValue ([Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))) -Force
}
if (-not $config.Port -or $config.Port -eq 8787) { $config.Port = 8790 }
if (-not $config.Assignments.documents) {
  $config.Assignments | Add-Member -NotePropertyName documents -NotePropertyValue "" -Force
}
$config | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 $configPath
$existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existing) {
  Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
  sc.exe delete $serviceName | Out-Null
  Start-Sleep -Seconds 2
}
$binPath = '"' + $exe + '"'
sc.exe create $serviceName binPath= $binPath start= auto DisplayName= "eShokFix Printer Bridge" | Out-Null
sc.exe description $serviceName "Servicio local gratuito de impresión para eShokFix Mobile." | Out-Null
New-NetFirewallRule -DisplayName "eShokFix Printer Bridge (Private LAN)" -Direction Inbound -Protocol TCP -LocalPort 8790 -Action Allow -Profile Private -ErrorAction SilentlyContinue | Out-Null
Start-Service -Name $serviceName
Write-Host "eShokFix Printer Bridge instalado y en ejecución. Puerto: 8790"
Write-Host "Configuración y credenciales guardadas en: $configPath"
Write-Host "Token de usuario y token de administrador son independientes. No compartas el archivo."
