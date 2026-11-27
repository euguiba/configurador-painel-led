# Prepara ESTE PC (o de testes) para falar com o notebook pelo cabo.
# Rodar como administrador, uma vez, com o adaptador USB-rede plugado.
#   -SemPausa : nao espera tecla no fim (usado pelo app ServidorTestesLED)
param([switch]$SemPausa)
$IpPc = '192.168.50.1'; $Faixa = '192.168.50.*'
$cabo = Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
        Where-Object { $_.MediaType -eq '802.3' -and $_.InterfaceDescription -notmatch '(?i)wi-?fi|wireless|802\.11' } |
        Sort-Object { $_.Status -ne 'Up' } | Select-Object -First 1
if (-not $cabo) { Write-Host 'Nenhum adaptador de cabo encontrado. Plugue o adaptador USB-rede.' -ForegroundColor Red; if (-not $SemPausa) { pause }; exit 1 }
Write-Host "Adaptador: $($cabo.InterfaceDescription) ($($cabo.Status))"
Remove-NetIPAddress -InterfaceIndex $cabo.ifIndex -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
# Sem gateway: a internet continua saindo pelo Wi-Fi
New-NetIPAddress -InterfaceIndex $cabo.ifIndex -IPAddress $IpPc -PrefixLength 24 | Out-Null
Start-Sleep -Seconds 3
Set-NetConnectionProfile -InterfaceIndex $cabo.ifIndex -NetworkCategory Private -ErrorAction SilentlyContinue
Set-Service WinRM -StartupType Manual; Start-Service WinRM
# Confia em qualquer notebook da rede do cabo (o Armagedon da os IPs por DHCP)
Set-Item WSMan:\localhost\Client\TrustedHosts -Value $Faixa -Force
# DHCP do Armagedon: so na placa do cabo (192.168.50.1)
Get-NetFirewallRule -Group 'Armagedon' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName 'Armagedon - DHCP da rede do cabo' -Group 'Armagedon' -Direction Inbound -Protocol UDP -LocalPort 67 -LocalAddress $IpPc -Action Allow | Out-Null
Write-Host "Pronto: este PC = $IpPc, da IPs aos notebooks e confia em $Faixa." -ForegroundColor Green
if (-not $SemPausa) { pause }
exit 0
