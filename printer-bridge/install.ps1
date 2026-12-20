$ErrorActionPreference = "Stop"
$serviceName = "eShokFixPrinterBridge"
$exe = Join-Path $PSScriptRoot "EShokFix.PrinterBridge.exe"
if (-not (Test-Path $exe)) { throw "No se encontró EShokFix.PrinterBridge.exe." }
$dataDir = Join-Path $env:ProgramData "eShokFix\PrinterBridge"
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
$configPath = Join-Path $dataDir "bridge.json"
if (-not (Test-Path $configPath)) {
  $token = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
  @{ Port = 8787; ApiToken = $token; Assignments = @{ pos = ""; service = ""; labels = "" } } |
    ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 $configPath
}
$existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existing) {
  Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
  sc.exe delete $serviceName | Out-Null
  Start-Sleep -Seconds 2
}
$binPath = '"' + $exe + '"'
sc.exe create $serviceName binPath= $binPath start= auto DisplayName= "eShokFix Printer Bridge" | Out-Null
sc.exe description $serviceName "Puente local de impresión para eShokFix Mobile." | Out-Null
New-NetFirewallRule -DisplayName "eShokFix Printer Bridge (Private LAN)" -Direction Inbound -Protocol TCP -LocalPort 8787 -Action Allow -Profile Private -ErrorAction SilentlyContinue | Out-Null
Start-Service -Name $serviceName
Write-Host "Servicio instalado y en ejecución. Puerto: 8787"
Write-Host "Token guardado en: $configPath"
Write-Host "Configura la IP de esta PC y el token en eShokFix Mobile."
