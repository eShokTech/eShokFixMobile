$ErrorActionPreference = "Stop"

$serviceName = "eShokFixPrinterBridge"
$displayName = "eShokFix Printer Bridge"
$exe = Join-Path $PSScriptRoot "EShokFix.PrinterBridge.exe"
$dataDir = Join-Path $env:ProgramData "eShokFix\PrinterBridge"
$configPath = Join-Path $dataDir "bridge.json"
$firewallName = "eShokFix Printer Bridge (Private LAN)"
$port = 8790

function New-SecureToken {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $rng.GetBytes($bytes)
        return [Convert]::ToBase64String($bytes)
    }
    finally { $rng.Dispose() }
}

if (-not (Test-Path $exe)) { throw "No se encontró EShokFix.PrinterBridge.exe en $PSScriptRoot" }
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null

if (Test-Path $configPath) {
    $config = Get-Content $configPath -Raw | ConvertFrom-Json
} else {
    $config = [PSCustomObject]@{
        Port = $port
        ApiToken = New-SecureToken
        AdminToken = New-SecureToken
        Assignments = [PSCustomObject]@{ pos = ""; service = ""; labels = ""; quote = ""; documents = "" }
    }
}

if ([string]::IsNullOrWhiteSpace([string]$config.ApiToken)) {
    $config | Add-Member -NotePropertyName ApiToken -NotePropertyValue (New-SecureToken) -Force
}
if ([string]::IsNullOrWhiteSpace([string]$config.AdminToken)) {
    $config | Add-Member -NotePropertyName AdminToken -NotePropertyValue (New-SecureToken) -Force
}

# Printer Bridge is intentionally isolated from App Manager: always TCP 8790.
$config.Port = $port
if (-not $config.Assignments) {
    $config | Add-Member -NotePropertyName Assignments -NotePropertyValue ([PSCustomObject]@{}) -Force
}
foreach ($name in @("pos", "service", "labels", "quote", "documents")) {
    if ($null -eq $config.Assignments.PSObject.Properties[$name]) {
        $config.Assignments | Add-Member -NotePropertyName $name -NotePropertyValue "" -Force
    }
}
$config | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 $configPath

# Stop and replace only the Printer Bridge Windows service.
$existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existing) {
    if ($existing.Status -ne "Stopped") {
        Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
        (Get-Service -Name $serviceName).WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Stopped, [TimeSpan]::FromSeconds(20))
    }
    sc.exe delete $serviceName | Out-Null
    Start-Sleep -Seconds 2
}

$binPath = '"' + $exe + '"'
sc.exe create $serviceName binPath= $binPath start= auto DisplayName= $displayName | Out-Null
if ($LASTEXITCODE -ne 0) { throw "No se pudo registrar el servicio $serviceName." }
sc.exe description $serviceName "Servicio local gratuito de impresión para eShokFix Mobile. Puerto TCP 8790." | Out-Null

$rule = Get-NetFirewallRule -DisplayName $firewallName -ErrorAction SilentlyContinue
if (-not $rule) {
    New-NetFirewallRule -DisplayName $firewallName -Direction Inbound -Protocol TCP -LocalPort $port -Action Allow -Profile Private | Out-Null
}

Start-Service -Name $serviceName
$service = Get-Service -Name $serviceName
if ($service.Status -ne "Running") { throw "El servicio se registró, pero no está en ejecución." }

Write-Host ""
Write-Host "eShokFix Printer Bridge instalado correctamente."
Write-Host "Servicio: $serviceName ($($service.Status))"
Write-Host "Puerto TCP: $port (independiente de App Manager: 8787)"
Write-Host "Configuración: $configPath"
Write-Host "Los tokens se conservaron o se generaron de forma segura. No compartas bridge.json."
