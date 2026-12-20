$ErrorActionPreference = "Continue"
$serviceName = "eShokFixPrinterBridge"
Stop-Service -Name $serviceName -Force
sc.exe delete $serviceName | Out-Null
Remove-NetFirewallRule -DisplayName "eShokFix Printer Bridge (Private LAN)" -ErrorAction SilentlyContinue
Write-Host "Servicio y regla de firewall eliminados. La configuración se conserva en ProgramData."
