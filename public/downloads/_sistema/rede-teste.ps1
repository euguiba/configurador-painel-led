# =====================================================================
#  REDE DE TESTE (somente pendrive TESTE - nunca usar em campo)
#  Liga o acesso remoto do notebook pelo CABO (adaptador USB-rede), para o
#  PC de testes (192.168.50.1) acompanhar e mexer na instalacao.
#    Ligar:    rede-teste.ps1
#    Desligar: rede-teste.ps1 -Desligar   (tira senha e acesso remoto)
#  A senha temporaria vem de rede-teste.json (raiz do pendrive, nunca no Git).
# =====================================================================
param([switch]$Desligar)
$ErrorActionPreference = 'Continue'
$IpPc = '192.168.50.1'
$raiz = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
function T([string]$s, [string]$c = 'Gray') { Write-Host $s -ForegroundColor $c }

# Adaptador de cabo: fisico, nao Wi-Fi
$cabo = Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
        Where-Object { $_.MediaType -eq '802.3' -and $_.InterfaceDescription -notmatch '(?i)wi-?fi|wireless|802\.11' } |
        Sort-Object { $_.Status -ne 'Up' } | Select-Object -First 1

$TarefaIp = 'PainelLED - Rede de teste (IP)'
$VigiaIp  = 'C:\ProgramData\GlobalLED\rede-teste-ip.ps1'

if ($Desligar) {
    T 'Desligando a rede de teste...' Yellow
    Unregister-ScheduledTask -TaskName $TarefaIp -Confirm:$false -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*rede-teste-ip.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Remove-Item $VigiaIp -Force -ErrorAction SilentlyContinue
    Get-NetFirewallRule -Group 'GlobalLED Teste' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Disable-PSRemoting -Force -WarningAction SilentlyContinue | Out-Null
    Stop-Service WinRM -Force -ErrorAction SilentlyContinue; Set-Service WinRM -StartupType Manual
    Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name LocalAccountTokenFilterPolicy -ErrorAction SilentlyContinue
    # So devolve o cabo ao automatico se o IP for da rede de teste; IP fixo
    # colocado a mao (rede do painel) fica como esta
    $manual = $cabo -and [bool](Get-NetIPAddress -InterfaceIndex $cabo.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.PrefixOrigin -eq 'Manual' -and $_.IPAddress -notlike '192.168.50.*' })
    if ($cabo -and -not $manual) {
        Remove-NetIPAddress -InterfaceIndex $cabo.ifIndex -Confirm:$false -ErrorAction SilentlyContinue
        Set-NetIPInterface -InterfaceIndex $cabo.ifIndex -Dhcp Enabled -ErrorAction SilentlyContinue
    }
    # Volta a conta Global para SEM senha, com logon automatico como antes
    & net.exe user Global '""' | Out-Null
    Set-ItemProperty $wl -Name AutoAdminLogon -Value '1'
    Set-ItemProperty $wl -Name DefaultUserName -Value 'Global'
    Set-ItemProperty $wl -Name DefaultPassword -Value '' -ErrorAction SilentlyContinue
    # A copia que o GO.cmd fez no disco tambem sai (a senha nao fica no notebook)
    Remove-Item 'C:\ConfiguradorLED\rede-teste.json', 'C:\ConfiguradorLED\_sistema\rede-teste.ps1' -Force -ErrorAction SilentlyContinue
    T 'Pronto: senha removida, acesso remoto desligado, cabo de volta ao normal.' Green
    exit 0
}

$cfgArq = Join-Path $raiz 'rede-teste.json'
if (-not (Test-Path $cfgArq)) { T "Falta $cfgArq no pendrive." Red; exit 1 }
$senha = (Get-Content $cfgArq -Raw | ConvertFrom-Json).SenhaTeste
if (-not $cabo) { T 'Nenhum adaptador de CABO encontrado. Plugue o adaptador USB-rede e rode de novo.' Red; exit 1 }

T "Adaptador: $($cabo.InterfaceDescription) ($($cabo.Status))"
# Versao antiga: tira o IP fixo 192.168.50.2 e a tarefa que vigiava o IP
Unregister-ScheduledTask -TaskName $TarefaIp -Confirm:$false -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*rede-teste-ip.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Remove-Item $VigiaIp -Force -ErrorAction SilentlyContinue
Get-NetIPAddress -IPAddress '192.168.50.2' -ErrorAction SilentlyContinue | Where-Object PrefixOrigin -eq 'Manual' | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
# Todo adaptador de cabo pede IP automatico (padrao do Windows): o Armagedon responde
# EXCETO se alguem colocou um IP fixo a mao (ex.: rede da processadora do
# painel): esse IP e do tecnico e nunca e trocado por este script.
function Test-IpManual($idx) { [bool](Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.PrefixOrigin -eq 'Manual' -and $_.IPAddress -notlike '192.168.50.*' }) }
Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.MediaType -eq '802.3' } |
    ForEach-Object {
        if (Test-IpManual $_.ifIndex) { T "Cabo '$($_.Name)' com IP fixo do tecnico: mantido." Yellow }
        else { Set-NetIPInterface -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -Dhcp Enabled -ErrorAction SilentlyContinue }
    }
& ipconfig.exe /renew *>$null
# Senha temporaria na conta Global (o Windows nao aceita acesso remoto sem
# senha) mantendo o logon automatico
& net.exe user Global $senha | Out-Null
Set-ItemProperty $wl -Name AutoAdminLogon -Value '1'
Set-ItemProperty $wl -Name DefaultUserName -Value 'Global'
Set-ItemProperty $wl -Name DefaultPassword -Value $senha
# Sem contador: o Windows apagaria o logon automatico depois de N entradas
Remove-ItemProperty $wl -Name AutoLogonCount -ErrorAction SilentlyContinue

Enable-PSRemoting -SkipNetworkProfileCheck -Force -WarningAction SilentlyContinue | Out-Null
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name LocalAccountTokenFilterPolicy -Value 1 -Type DWord
# So o PC de testes entra (WinRM e ping)
Get-NetFirewallRule -Group 'GlobalLED Teste' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName 'GlobalLED Teste - WinRM' -Group 'GlobalLED Teste' -Direction Inbound -Protocol TCP -LocalPort 5985 -RemoteAddress $IpPc -Action Allow | Out-Null
New-NetFirewallRule -DisplayName 'GlobalLED Teste - Ping' -Group 'GlobalLED Teste' -Direction Inbound -Protocol ICMPv4 -IcmpType 8 -RemoteAddress $IpPc -Action Allow | Out-Null

# Espera o IP do Armagedon (ate 30 s). Sem o Armagedon aberto no PC, o
# notebook fica sem IP da rede do cabo, mas tudo o mais segue normal.
$meu = $null
for ($i = 0; $i -lt 15 -and -not $meu; $i++) {
    $meu = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -like '192.168.50.*' } | Select-Object -First 1
    if (-not $meu) { Start-Sleep -Seconds 2 }
}
if ($meu) { Set-NetConnectionProfile -InterfaceIndex $meu.InterfaceIndex -NetworkCategory Private -ErrorAction SilentlyContinue }
$ok = Test-Connection $IpPc -Count 2 -Quiet
T ''
T "Notebook: $(if ($meu) { $meu.IPAddress } else { 'sem IP ainda (o Armagedon esta aberto no PC?)' }) | PC de testes: $IpPc | PC responde: $(if ($ok) { 'SIM' } else { 'ainda nao (confira o cabo e o PC)' })" $(if ($ok) { 'Green' } else { 'Yellow' })
T 'REDE DE TESTE LIGADA. Para desligar: TESTE-REDE.cmd desligar' Green
