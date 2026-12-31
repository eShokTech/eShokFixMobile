$ErrorActionPreference = "Stop"
$serviceName = "eShokFixPrinterBridge"
$firewallName = "eShokFix Printer Bridge (Private LAN)"

$service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($service) {
    if ($service.Status -ne "Stopped") {
        Stop-Service -Name $serviceName -Force
        (Get-Service -Name $serviceName).WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Stopped, [TimeSpan]::FromSeconds(20))
    }
    sc.exe delete $serviceName | Out-Null
    Start-Sleep -Seconds 2
}

Get-NetFirewallRule -DisplayName $firewallName -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue

# Keep ProgramData settings/tokens/assignments for a future reinstall.
Write-Host "eShokFix Printer Bridge detenido y desinstalado."
Write-Host "Solo se eliminó su servicio y su regla de firewall."
Write-Host "La configuración se conserva en %ProgramData%\eShokFix\PrinterBridge."
Write-Host "App Manager y el puerto 8787 no fueron modificados."
