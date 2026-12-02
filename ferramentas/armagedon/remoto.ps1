# Codigo que roda NO NOTEBOOK (ou em segundo plano) - usado pelo Armagedon.ps1
# Tudo aqui so le, exceto as acoes pedidas na interface.

$TrabTestaPorta = {
    param($ip)
    $c = New-Object Net.Sockets.TcpClient
    try { $a = $c.BeginConnect($ip, 5985, $null, $null); $ok = $a.AsyncWaitHandle.WaitOne(1200) -and $c.Connected } catch { $ok = $false }
    finally { $c.Close() }
    return $ok
}

$RemInfo = {
    $cs = Get-CimInstance Win32_ComputerSystem; $b = Get-CimInstance Win32_BIOS
    @{ Nome = $env:COMPUTERNAME; Fabricante = [string]$cs.Manufacturer; Modelo = [string]$cs.Model; Serie = [string]$b.SerialNumber }
}

$RemLog = {
    param($nome, $pular)
    $r = @{ Arquivo = ''; Linhas = @(); Total = 0; Reinicio = $false; EtapaRodando = ''; EtapaAgendada = '' }
    try {
        $t = Get-ScheduledTask -TaskName 'PainelLED - Modo automatico' -ErrorAction SilentlyContinue
        if ($t -and "$($t.Actions[0].Arguments)" -match '-Etapa\s+(\w+)') { $r.EtapaAgendada = $Matches[1] }
        $p = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
             Where-Object { $_.CommandLine -match '-Automatico' } | Select-Object -First 1
        if ($p -and $p.CommandLine -match '-Etapa\s+(\w+)') { $r.EtapaRodando = $Matches[1] }
    } catch { }
    $f = Get-ChildItem 'C:\ProgramData\GlobalLED\logs' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $f) { return $r }
    $r.Arquivo = $f.Name
    if ($f.Name -ne $nome) { $pular = 0; $r.Reinicio = $true }
    try {
        # Leitura compartilhada: o Start-Transcript mantem o arquivo aberto
        $fs = New-Object IO.FileStream($f.FullName, 'Open', 'Read', 'ReadWrite')
        $sr = New-Object IO.StreamReader($fs, $true)
        $txt = $sr.ReadToEnd(); $sr.Close()
    } catch { return $r }
    $todas = $txt -split "`r?`n"
    if ($todas.Count -and $todas[-1] -eq '') { $todas = $todas[0..($todas.Count - 2)] }
    $r.Total = $todas.Count
    if ($pular -gt $todas.Count) { $pular = 0; $r.Reinicio = $true }
    if ($todas.Count -gt $pular) { $r.Linhas = @($todas[$pular..($todas.Count - 1)]) }
    return $r
}

$RemPainel = {
    $itens = New-Object Collections.ArrayList
    function I($nome, $ok, $det) { [void]$itens.Add(@{ Item = $nome; Ok = $ok; Detalhe = [string]$det }) }
    Add-Type -ErrorAction SilentlyContinue -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public class SrvTok {
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool OpenProcessToken(IntPtr h, uint a, out IntPtr t);
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool GetTokenInformation(IntPtr t, int c, out int v, int l, out int r);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint a, bool i, int pid);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  public static int Elevado(int pid) {
    IntPtr p = OpenProcess(0x1000, false, pid); if (p == IntPtr.Zero) return -1;
    IntPtr t; if (!OpenProcessToken(p, 0x8, out t)) { CloseHandle(p); return -1; }
    int v, r; bool ok = GetTokenInformation(t, 20, out v, 4, out r);
    CloseHandle(t); CloseHandle(p); return ok ? (v != 0 ? 1 : 0) : -1;
  }
}
'@
    # AnyDesk
    $any = Join-Path ${env:ProgramFiles(x86)} 'AnyDesk\AnyDesk.exe'
    if (Test-Path $any) {
        $id = ''
        try {
            $psi = New-Object Diagnostics.ProcessStartInfo $any, '--get-id'
            $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.CreateNoWindow = $true
            $pr = [Diagnostics.Process]::Start($psi)
            $le = $pr.StandardOutput.ReadToEndAsync()
            if (-not $pr.WaitForExit(15000)) { try { $pr.Kill() } catch { } }
            if ($le.Wait(2000)) { $id = "$($le.Result)".Trim() }
        } catch { }
        $svc = Get-Service AnyDesk -ErrorAction SilentlyContinue
        if ($id -match '^\d{6,}$') { I 'AnyDesk' $true "ID $id (servico: $($svc.Status))" }
        else { I 'AnyDesk' $false "instalado, mas o ID nao respondeu (servico: $($svc.Status))" }
    } else { I 'AnyDesk' $false 'nao instalado' }

    # LedVision
    $lv = @(Get-Process LEDVISION -ErrorAction SilentlyContinue)
    if (-not $lv.Count) { I 'LedVision' $false 'nao esta aberto' }
    else {
        $el = [SrvTok]::Elevado($lv[0].Id)
        I 'LedVision' ($el -eq 1) $(if ($el -eq 1) { 'aberto como administrador' } elseif ($el -eq 0) { 'aberto, mas SEM administrador' } else { 'aberto (nao consegui ler a elevacao)' })
    }
    $tl = Get-ScheduledTask -TaskName 'PainelLED - LedVision' -ErrorAction SilentlyContinue
    I 'Tarefa do LedVision' ([bool]$tl) $(if ($tl) { "existe ($($tl.State))" } else { 'nao existe' })

    # LED Tool
    $lt = @(Get-Process 'LED Tool' -ErrorAction SilentlyContinue); $ng = @(Get-Process nginx -ErrorAction SilentlyContinue)
    $porta = @(Get-NetTCPConnection -LocalPort 9090 -State Listen -ErrorAction SilentlyContinue)
    I 'LED Tool' ($lt.Count -gt 0 -and $porta.Count -gt 0) ("LED Tool: {0} processo(s), nginx: {1}, porta 9090: {2}" -f $lt.Count, $ng.Count, $(if ($porta.Count) { 'ouvindo' } else { 'FECHADA' }))

    # Logon automatico
    $wl = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    I 'Logon automatico' ($wl.AutoAdminLogon -eq '1') "AutoAdminLogon=$($wl.AutoAdminLogon) usuario=$($wl.DefaultUserName)"

    # Rede de teste
    $ip = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -like '192.168.50.*' })
    $senhaDisco = Test-Path 'C:\ConfiguradorLED\rede-teste.json'
    I 'Rede de teste' $null ("{0}{1}" -f $(if ($ip.Count) { "LIGADA (IP $($ip[0].IPAddress) em $($ip[0].InterfaceAlias), $(if ($ip[0].PrefixOrigin -eq 'Dhcp') { 'automatico' } else { 'fixo' }))" } else { 'sem IP da rede do cabo' }), $(if ($senhaDisco) { '; rede-teste.json no disco do notebook' } else { '' }))

    # Modo automatico
    $ta = Get-ScheduledTask -TaskName 'PainelLED - Modo automatico' -ErrorAction SilentlyContinue
    I 'Tarefa do modo automatico' $null $(if ($ta -and "$($ta.Actions[0].Arguments)" -match '-Etapa\s+(\w+)') { "proxima etapa: $($Matches[1])" } else { 'nenhuma etapa pendente' })

    # Inventario / programas
    $pj = 'C:\ProgramData\GlobalLED\programas.json'
    if (Test-Path $pj) {
        $lista = @(Get-Content $pj -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ })
        foreach ($p in $lista) {
            I "Programa: $($p.Programa)" ($p.Status -in 'OK','JA INSTALADO') ("$($p.Status) $($p.Detalhe)").Trim()
        }
    } else { I 'programas.json' $null 'ainda nao existe (a etapa Configurar grava no fim)' }
    return ,$itens.ToArray()
}

$RemDestino = {
    param($alvo)
    if ($alvo -eq 'C:\ConfiguradorLED') { return 'C:\ConfiguradorLED' }
    $u = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' | Where-Object { Test-Path (Join-Path "$($_.DeviceID)\" 'GO.cmd') } | Select-Object -First 1
    if (-not $u) { throw 'Nenhum pendrive com GO.cmd plugado no notebook.' }
    return "$($u.DeviceID)\"
}

$TrabEnviar = {
    param($ip, $cred, $codDestino, $alvo, $itens)
    $so = New-PSSessionOption -OpenTimeout 8000
    $s = New-PSSession -ComputerName $ip -Credential $cred -SessionOption $so -ErrorAction Stop
    try {
        $dest = Invoke-Command -Session $s -ScriptBlock ([scriptblock]::Create($codDestino)) -ArgumentList $alvo -ErrorAction Stop
        $enviados = 0
        foreach ($i in $itens) {
            $alvoDir = if ($i.Sub) { Join-Path $dest $i.Sub } else { $dest }
            Invoke-Command -Session $s -ScriptBlock { param($d) New-Item -ItemType Directory -Path $d -Force | Out-Null } -ArgumentList $alvoDir
            Copy-Item -LiteralPath $i.Local -Destination $alvoDir -ToSession $s -Recurse -Force -ErrorAction Stop
            $enviados++
        }
        return "$enviados item(ns) enviados para $dest"
    } finally { Remove-PSSession $s }
}

$TrabDiag = {
    param($ip, $cred, $pastaLocal)
    $so = New-PSSessionOption -OpenTimeout 8000 -OperationTimeout 600000
    $s = New-PSSession -ComputerName $ip -Credential $cred -SessionOption $so -ErrorAction Stop
    try {
        $remota = Invoke-Command -Session $s -ErrorAction Stop -ScriptBlock {
            $ps1 = @('C:\ConfiguradorLED\_sistema\diagnostico.ps1') + @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' | ForEach-Object { "$($_.DeviceID)\_sistema\diagnostico.ps1" }) |
                   Where-Object { Test-Path $_ } | Select-Object -First 1
            if (-not $ps1) { throw 'diagnostico.ps1 nao encontrado no notebook (C:\ConfiguradorLED nem pendrive).' }
            $saida = 'C:\Windows\Temp\DiagLED'
            Remove-Item $saida -Recurse -Force -ErrorAction SilentlyContinue
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ps1 -Saida $saida *> $null
            $d = Get-ChildItem (Join-Path $saida 'diagnostico') -Directory | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if (-not $d) { throw 'O diagnostico nao gerou a pasta de saida.' }
            $d.FullName
        }
        New-Item -ItemType Directory -Path $pastaLocal -Force | Out-Null
        Copy-Item -Path $remota -Destination $pastaLocal -Recurse -FromSession $s -Force -ErrorAction Stop
        Invoke-Command -Session $s -ScriptBlock { Remove-Item 'C:\Windows\Temp\DiagLED' -Recurse -Force -ErrorAction SilentlyContinue }
        return (Join-Path $pastaLocal (Split-Path $remota -Leaf))
    } finally { Remove-PSSession $s }
}

$RemAbrir = {
    param($nome)
    $exe = switch ($nome) {
        'LedVision'          { Join-Path ${env:ProgramFiles(x86)} 'ColorLight\LEDVISION.exe' }
        'LED Tool'           { Join-Path $env:ProgramFiles 'LEDTool\client\LED Tool.exe' }
        'AnyDesk'            { Join-Path ${env:ProgramFiles(x86)} 'AnyDesk\AnyDesk.exe' }
        'NovaLCT'            { 'C:\Users\Global\AppData\Roaming\Nova Star\NovaLCT\Bin\NovaLCT.exe' }
        'LEDBatchController' { Join-Path ${env:ProgramFiles(x86)} 'LEDBatchController\LEDBatchController\LEDBatchController.exe' }
        default              { 'C:\Windows\explorer.exe' }
    }
    if (-not (Test-Path -LiteralPath $exe)) { throw "Nao achei $exe no notebook." }
    # Comando remoto nao tem area de trabalho: uma tarefa interativa na
    # conta Global abre a janela na tela de quem esta logado.
    $tn = 'PainelLED - Abrir remoto'
    $acao = if ($nome -eq 'Pasta de logs') { New-ScheduledTaskAction -Execute $exe -Argument 'C:\ProgramData\GlobalLED\logs' }
            else { New-ScheduledTaskAction -Execute $exe -WorkingDirectory (Split-Path $exe) }
    $nivel = if ($nome -in 'LedVision','LED Tool','NovaLCT') { 'Highest' } else { 'Limited' }
    $pri = New-ScheduledTaskPrincipal -UserId 'Global' -LogonType Interactive -RunLevel $nivel
    $conf = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -Priority 4
    Register-ScheduledTask -TaskName $tn -Action $acao -Principal $pri -Settings $conf -Force -ErrorAction Stop | Out-Null
    Start-ScheduledTask -TaskName $tn -ErrorAction Stop
    Start-Sleep -Seconds 3
    $info = Get-ScheduledTaskInfo -TaskName $tn
    Unregister-ScheduledTask -TaskName $tn -Confirm:$false -ErrorAction SilentlyContinue
    $logado = (Get-CimInstance Win32_ComputerSystem).UserName
    if (-not $logado) { return "$nome agendado, mas ninguem esta logado na tela do notebook." }
    "$nome aberto na tela de $logado (resultado da tarefa: $($info.LastTaskResult))"
}

$RemReiniciar = { & shutdown.exe /r /t 5 /d p:4:1; 'ok' }

$RemDesligarRede = {
    $ps1 = @('C:\ConfiguradorLED\_sistema\rede-teste.ps1') + @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' | ForEach-Object { "$($_.DeviceID)\_sistema\rede-teste.ps1" }) |
           Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $ps1) { throw 'rede-teste.ps1 nao encontrado no notebook.' }
    # Copia para fora (o -Desligar apaga a copia em C:\ConfiguradorLED) e
    # roda como SYSTEM numa tarefa: a sessao remota cai quando o IP sai.
    $tmp = 'C:\Windows\Temp\rede-teste-desligar.ps1'
    Copy-Item $ps1 $tmp -Force
    $tn = 'PainelLED - Desligar rede de teste'
    $cmd = "& '$tmp' -Desligar *> 'C:\Windows\Temp\rede-teste-desligar.log'; Remove-Item '$tmp' -Force; Unregister-ScheduledTask -TaskName '$tn' -Confirm:`$false"
    $acao = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -Command `"$cmd`""
    $pri = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $tn -Action $acao -Principal $pri -Force -ErrorAction Stop | Out-Null
    Start-ScheduledTask -TaskName $tn
    'ok'
}
