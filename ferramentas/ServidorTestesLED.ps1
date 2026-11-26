<#
=====================================================================
 SERVIDOR DE TESTES LED  (roda no PC principal de testes)
 Controla o notebook ligado pelo cabo (rede de teste 192.168.50.x):
   - configura este PC (IP 192.168.50.1, WinRM, TrustedHosts)
   - detecta o notebook (192.168.50.2:5985)
   - mostra ao vivo o log do modo automatico e a etapa atual
   - painel de verificacao (AnyDesk, LedVision, LED Tool, logon...)
   - acoes: enviar arquivos, abrir programa na tela, reiniciar,
     diagnostico, desligar a rede de teste
 Credencial: 192.168.50.2\Global + campo SenhaTeste de
 instaladores-locais\rede-teste.json. A senha NUNCA e exibida,
 gravada em log nem copiada para lugar nenhum.
 Uso: ServidorTestesLED.cmd (ou powershell -STA -File ServidorTestesLED.ps1)
=====================================================================
#>
param([string]$ArquivoSenha = '')

if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    Start-Process powershell.exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',"`"$PSCommandPath`"")
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

$script:IpPc     = '192.168.50.1'
$script:IpNote   = '192.168.50.2'
$script:Usuario  = '192.168.50.2\Global'
$script:Pasta    = $PSScriptRoot
$script:Raiz     = Split-Path -Parent $PSScriptRoot
$script:Kit      = Join-Path $script:Raiz 'public\downloads'
$script:PastaDiag = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'DiagnosticosLED'
$script:Cred     = $null
$script:Conectado = $false
$script:Info     = $null
$script:LogArq   = ''
$script:LogLinhas = 0
$script:Ocupado  = @{}

# ---------------------------------------------------------------------
# Credencial (a senha so vive como SecureString dentro do PSCredential)
# ---------------------------------------------------------------------
function Find-ArquivoSenha {
    if ($ArquivoSenha -and (Test-Path -LiteralPath $ArquivoSenha)) { return $ArquivoSenha }
    # Sobe a partir desta pasta: funciona no repositorio e numa worktree dele
    $d = $script:Pasta
    while ($d) {
        $c = Join-Path $d 'instaladores-locais\rede-teste.json'
        if (Test-Path -LiteralPath $c) { return $c }
        $p = Split-Path -Parent $d
        if ($p -eq $d) { break }
        $d = $p
    }
    return ''
}

function Read-Credencial([string]$arq) {
    try {
        $senha = [string]((Get-Content -LiteralPath $arq -Raw -ErrorAction Stop | ConvertFrom-Json).SenhaTeste)
        if (-not $senha) { return $null }
        $seg = ConvertTo-SecureString $senha -AsPlainText -Force
        $senha = $null
        return New-Object Management.Automation.PSCredential($script:Usuario, $seg)
    } catch { return $null }
}

# ---------------------------------------------------------------------
# Trabalho em segundo plano (a janela nunca trava)
# ---------------------------------------------------------------------
$script:Pool = [runspacefactory]::CreateRunspacePool(1, 6)
$script:Pool.ApartmentState = 'MTA'
$script:Pool.Open()
$script:Tarefas = New-Object Collections.ArrayList

function Start-Tarefa {
    param([string]$Chave, [scriptblock]$Trabalho, [object[]]$Argumentos = @(), [scriptblock]$Fim)
    if ($Chave) {
        if ($script:Ocupado[$Chave]) { return $false }
        $script:Ocupado[$Chave] = $true
    }
    $ps = [powershell]::Create()
    $ps.RunspacePool = $script:Pool
    [void]$ps.AddScript($Trabalho.ToString())
    foreach ($a in $Argumentos) { [void]$ps.AddArgument($a) }
    $h = $ps.BeginInvoke()
    [void]$script:Tarefas.Add(@{ PS = $ps; H = $h; Fim = $Fim; Chave = $Chave })
    return $true
}

function Complete-Tarefas {
    foreach ($t in @($script:Tarefas)) {
        if (-not $t.H.IsCompleted) { continue }
        $script:Tarefas.Remove($t)
        $res = $null; $erro = ''
        try { $res = $t.PS.EndInvoke($t.H) } catch { $erro = $_.Exception.InnerException.Message; if (-not $erro) { $erro = $_.Exception.Message } }
        if (-not $erro -and $t.PS.Streams.Error.Count) { $erro = [string]$t.PS.Streams.Error[0].Exception.Message }
        $t.PS.Dispose()
        if ($t.Chave) { $script:Ocupado[$t.Chave] = $false }
        if ($t.Fim) {
            try { & $t.Fim $res (Format-Erro $erro) }
            catch { Add-Aviso "Erro interno: $($_.Exception.Message)" 'erro' }
        }
    }
}

# Mensagens do WinRM traduzidas para algo que se entenda
function Format-Erro([string]$e) {
    if (-not $e) { return '' }
    if ($e -match '(?i)access is denied|acesso negado|logon failure|nome de usu') { return 'Acesso negado: a senha do rede-teste.json nao bate com a do notebook (ou a rede de teste nao foi ligada nele).' }
    if ($e -match '(?i)TrustedHosts') { return 'Este PC ainda nao confia no notebook: clique em "Configurar este PC".' }
    if ($e -match '(?i)cannot connect|nao.*conectar|WinRM cannot complete|unavailable|timed out|tempo limite|network path') { return 'Notebook nao conectado (sem resposta em 192.168.50.2).' }
    return $e
}

# Roda um bloco NO NOTEBOOK. $codigo e texto; $argsR vai como -ArgumentList.
$script:Remoto = {
    param($ip, $cred, $codigo, $argsR)
    $so = New-PSSessionOption -OpenTimeout 8000 -OperationTimeout 300000
    Invoke-Command -ComputerName $ip -Credential $cred -SessionOption $so -ScriptBlock ([scriptblock]::Create($codigo)) -ArgumentList $argsR -ErrorAction Stop
}

function Invoke-Notebook {
    param([string]$Chave, [scriptblock]$Codigo, [object[]]$ArgsR = @(), [scriptblock]$Fim, [switch]$Silencioso)
    if (-not $script:Cred) { if (-not $Silencioso) { Add-Aviso 'Sem credencial: falta instaladores-locais\rede-teste.json (campo SenhaTeste).' 'erro' }; return }
    if (-not $script:Conectado) { if (-not $Silencioso) { Add-Aviso 'Notebook nao conectado: ligue o cabo e espere o indicador ficar verde.' 'warn' }; return }
    [void](Start-Tarefa -Chave $Chave -Trabalho $script:Remoto -Argumentos @($script:IpNote, $script:Cred, $Codigo.ToString(), $ArgsR) -Fim $Fim)
}

# ---------------------------------------------------------------------
# Codigo que roda no notebook
# ---------------------------------------------------------------------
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
    $ip = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object IPAddress -eq '192.168.50.2')
    $senhaDisco = Test-Path 'C:\ConfiguradorLED\rede-teste.json'
    I 'Rede de teste' $null ("{0}{1}" -f $(if ($ip.Count) { "LIGADA (IP 192.168.50.2 em $($ip[0].InterfaceAlias))" } else { 'sem o IP 192.168.50.2 (adaptador trocou de porta?)' }), $(if ($senhaDisco) { '; rede-teste.json no disco do notebook' } else { '' }))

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

# ---------------------------------------------------------------------
# Interface
# ---------------------------------------------------------------------
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Servidor de testes - Painel LED" Width="1180" Height="760" MinWidth="900" MinHeight="560"
        Background="#11151C" WindowStartupLocation="CenterScreen" FontFamily="Segoe UI">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Background" Value="#243042"/><Setter Property="Foreground" Value="#E7EAF0"/>
      <Setter Property="BorderBrush" Value="#34445C"/><Setter Property="Padding" Value="10,6"/>
      <Setter Property="Margin" Value="0,0,0,6"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
    </Style>
    <Style TargetType="TextBlock"><Setter Property="Foreground" Value="#E7EAF0"/></Style>
  </Window.Resources>
  <Grid Margin="12">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Grid.ColumnDefinitions><ColumnDefinition Width="260"/><ColumnDefinition Width="*"/><ColumnDefinition Width="360"/></Grid.ColumnDefinitions>

    <!-- Topo: estado da conexao -->
    <Border Grid.Row="0" Grid.ColumnSpan="3" Background="#1A2130" CornerRadius="6" Padding="12" Margin="0,0,0,10">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <Ellipse x:Name="elStatus" Width="18" Height="18" Fill="#7A8699" VerticalAlignment="Center" Margin="0,0,12,0"/>
        <StackPanel Grid.Column="1">
          <TextBlock x:Name="txtStatus" Text="Procurando o notebook..." FontSize="16" FontWeight="SemiBold"/>
          <TextBlock x:Name="txtInfo" Text="" Foreground="#9AA6B8" Margin="0,2,0,0"/>
        </StackPanel>
        <StackPanel Grid.Column="2" HorizontalAlignment="Right">
          <TextBlock x:Name="txtPc" Text="" Foreground="#9AA6B8" TextAlignment="Right"/>
          <TextBlock x:Name="txtCred" Text="" Foreground="#9AA6B8" TextAlignment="Right" Margin="0,2,0,0"/>
        </StackPanel>
      </Grid>
    </Border>

    <!-- Esquerda: acoes -->
    <ScrollViewer Grid.Row="1" Grid.Column="0" VerticalScrollBarVisibility="Auto" Margin="0,0,10,0">
      <StackPanel>
        <TextBlock Text="ESTE PC" Foreground="#7A8699" FontSize="11" Margin="0,0,0,4"/>
        <Button x:Name="btnConfigPc" Content="Configurar este PC (admin)"/>
        <Button x:Name="btnSenha" Content="Escolher o rede-teste.json..."/>
        <TextBlock Text="NOTEBOOK" Foreground="#7A8699" FontSize="11" Margin="0,10,0,4"/>
        <Button x:Name="btnPainel" Content="Atualizar verificacao"/>
        <Button x:Name="btnLogLimpar" Content="Recarregar o log do inicio"/>
        <TextBlock Text="Abrir na tela do notebook:" Foreground="#9AA6B8" Margin="0,6,0,4"/>
        <ComboBox x:Name="cbPrograma" Margin="0,0,0,6" SelectedIndex="0">
          <ComboBoxItem Content="LedVision"/><ComboBoxItem Content="LED Tool"/><ComboBoxItem Content="AnyDesk"/>
          <ComboBoxItem Content="NovaLCT"/><ComboBoxItem Content="LEDBatchController"/>
          <ComboBoxItem Content="Explorador de arquivos"/><ComboBoxItem Content="Pasta de logs"/>
        </ComboBox>
        <Button x:Name="btnAbrir" Content="Abrir programa"/>
        <TextBlock Text="Enviar arquivos do kit para:" Foreground="#9AA6B8" Margin="0,6,0,4"/>
        <ComboBox x:Name="cbDestino" Margin="0,0,0,6" SelectedIndex="0">
          <ComboBoxItem Content="C:\ConfiguradorLED"/><ComboBoxItem Content="Pendrive do notebook"/>
        </ComboBox>
        <Button x:Name="btnEnviarKit" Content="Enviar scripts do kit"/>
        <Button x:Name="btnEnviarArq" Content="Enviar arquivos escolhidos..."/>
        <Button x:Name="btnDiag" Content="Rodar diagnostico e trazer"/>
        <Button x:Name="btnReiniciar" Content="Reiniciar o notebook"/>
        <Button x:Name="btnDesligarRede" Content="Desligar a rede de teste"/>
      </StackPanel>
    </ScrollViewer>

    <!-- Centro: log ao vivo -->
    <Border Grid.Row="1" Grid.Column="1" Background="#0B0E13" CornerRadius="6" Padding="6">
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <StackPanel Margin="4,0,4,6">
          <TextBlock x:Name="txtEtapa" Text="Etapa: -" FontSize="14" FontWeight="SemiBold"/>
          <TextBlock x:Name="txtLogArq" Text="Log: -" Foreground="#7A8699"/>
        </StackPanel>
        <RichTextBox x:Name="rtLog" Grid.Row="1" IsReadOnly="True" Background="#0B0E13" BorderThickness="0"
                     Foreground="#C9D1DD" FontFamily="Consolas" FontSize="12" VerticalScrollBarVisibility="Auto"/>
      </Grid>
    </Border>

    <!-- Direita: painel de verificacao -->
    <Border Grid.Row="1" Grid.Column="2" Background="#1A2130" CornerRadius="6" Padding="10" Margin="10,0,0,0">
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <TextBlock Text="Verificacao" FontSize="14" FontWeight="SemiBold" Margin="0,0,0,8"/>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="spPainel"/>
        </ScrollViewer>
      </Grid>
    </Border>

    <!-- Rodape: mensagens -->
    <ListBox x:Name="lbAvisos" Grid.Row="2" Grid.ColumnSpan="3" Height="110" Margin="0,10,0,0"
             Background="#0B0E13" BorderBrush="#243042" Foreground="#C9D1DD" FontFamily="Consolas" FontSize="12"/>
  </Grid>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
$ui = @{}
$xaml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml'); if ($n) { $ui[$n] = $win.FindName($n) } }

function New-Pincel([string]$c) { New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($c)) }
$script:Cor = @{ ok = (New-Pincel '#4ADE80'); warn = (New-Pincel '#FACC15'); erro = (New-Pincel '#F87171'); title = (New-Pincel '#60A5FA'); info = (New-Pincel '#C9D1DD'); cinza = (New-Pincel '#7A8699') }

function Add-Aviso([string]$texto, [string]$nivel = 'info') {
    $it = New-Object Windows.Controls.ListBoxItem
    $it.Content = "{0:HH:mm:ss}  {1}" -f (Get-Date), $texto
    $it.Foreground = $script:Cor[$nivel]
    [void]$ui.lbAvisos.Items.Add($it)
    while ($ui.lbAvisos.Items.Count -gt 300) { $ui.lbAvisos.Items.RemoveAt(0) }
    $ui.lbAvisos.ScrollIntoView($it)
}

function Get-NivelLinha([string]$l) {
    if ($l -match '\[OK\]') { return 'ok' }
    if ($l -match '\[ERRO\]|\[X\]') { return 'erro' }
    if ($l -match '\[!\]') { return 'warn' }
    if ($l -match '===') { return 'title' }
    return 'info'
}

function Add-LinhasLog([string[]]$linhas) {
    $doc = $ui.rtLog.Document
    $noFim = ($ui.rtLog.VerticalOffset + $ui.rtLog.ViewportHeight) -ge ($ui.rtLog.ExtentHeight - 20)
    foreach ($l in $linhas) {
        $p = New-Object Windows.Documents.Paragraph
        $p.Margin = New-Object Windows.Thickness 0
        $r = New-Object Windows.Documents.Run $l
        $r.Foreground = $script:Cor[(Get-NivelLinha $l)]
        $p.Inlines.Add($r)
        $doc.Blocks.Add($p)
    }
    while ($doc.Blocks.Count -gt 4000) { $doc.Blocks.Remove($doc.Blocks.FirstBlock) }
    if ($noFim) { $ui.rtLog.ScrollToEnd() }
}

function Clear-Log { $ui.rtLog.Document.Blocks.Clear(); $script:LogArq = ''; $script:LogLinhas = 0 }

function Set-Painel($itens) {
    $ui.spPainel.Children.Clear()
    foreach ($i in @($itens)) {
        if (-not $i) { continue }
        $b = New-Object Windows.Controls.Border
        $b.Background = New-Pincel '#11151C'; $b.CornerRadius = 4; $b.Padding = 8; $b.Margin = New-Object Windows.Thickness 0,0,0,6
        $sp = New-Object Windows.Controls.StackPanel
        $t1 = New-Object Windows.Controls.TextBlock
        $simbolo = if ($i.Ok -eq $true) { '[OK] ' } elseif ($i.Ok -eq $false) { '[X]  ' } else { '[i]  ' }
        $t1.Text = $simbolo + $i.Item; $t1.FontWeight = 'SemiBold'
        $t1.Foreground = if ($i.Ok -eq $true) { $script:Cor.ok } elseif ($i.Ok -eq $false) { $script:Cor.erro } else { $script:Cor.title }
        $t2 = New-Object Windows.Controls.TextBlock
        $t2.Text = $i.Detalhe; $t2.Foreground = $script:Cor.cinza; $t2.TextWrapping = 'Wrap'
        [void]$sp.Children.Add($t1); [void]$sp.Children.Add($t2); $b.Child = $sp
        [void]$ui.spPainel.Children.Add($b)
    }
}

function Set-PainelMensagem([string]$m) {
    $ui.spPainel.Children.Clear()
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $m; $t.Foreground = $script:Cor.cinza; $t.TextWrapping = 'Wrap'
    [void]$ui.spPainel.Children.Add($t)
}

# ---------------------------------------------------------------------
# Estado deste PC
# ---------------------------------------------------------------------
function Update-EstadoPc {
    $tem = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object IPAddress -eq $script:IpPc)
    if ($tem.Count) { $ui.txtPc.Text = "Este PC: $($script:IpPc) em $($tem[0].InterfaceAlias)"; $ui.txtPc.Foreground = $script:Cor.ok }
    else { $ui.txtPc.Text = "Este PC SEM o IP $($script:IpPc): clique em Configurar este PC"; $ui.txtPc.Foreground = $script:Cor.warn }
    return [bool]$tem.Count
}

function Update-Credencial([string]$arq) {
    if (-not $arq) { $arq = Find-ArquivoSenha }
    $script:Cred = if ($arq) { Read-Credencial $arq } else { $null }
    if ($script:Cred) { $ui.txtCred.Text = "Credencial: $($script:Usuario) (senha do rede-teste.json)"; $ui.txtCred.Foreground = $script:Cor.ok }
    elseif ($arq) { $ui.txtCred.Text = 'rede-teste.json sem o campo SenhaTeste'; $ui.txtCred.Foreground = $script:Cor.erro }
    else { $ui.txtCred.Text = 'Falta instaladores-locais\rede-teste.json'; $ui.txtCred.Foreground = $script:Cor.erro }
}

# ---------------------------------------------------------------------
# Deteccao do notebook
# ---------------------------------------------------------------------
$TrabTestaPorta = {
    param($ip)
    $c = New-Object Net.Sockets.TcpClient
    try { $a = $c.BeginConnect($ip, 5985, $null, $null); $ok = $a.AsyncWaitHandle.WaitOne(1200) -and $c.Connected } catch { $ok = $false }
    finally { $c.Close() }
    return $ok
}

function Set-Conexao([bool]$ok) {
    if ($ok -eq $script:Conectado) { return }
    $script:Conectado = $ok
    if ($ok) {
        $ui.elStatus.Fill = $script:Cor.ok
        $ui.txtStatus.Text = "Notebook conectado ($($script:IpNote))"
        $ui.txtInfo.Text = 'Lendo nome, modelo e serie...'
        Add-Aviso 'Notebook respondeu no cabo.' 'ok'
        $script:Info = $null
        Invoke-Notebook -Chave 'info' -Codigo $RemInfo -Silencioso -Fim {
            param($r, $e)
            if ($e) { $ui.txtInfo.Text = $e; Add-Aviso $e 'erro'; return }
            $script:Info = $r[0]
            $ui.txtInfo.Text = "{0}  |  {1} {2}  |  serie {3}" -f $script:Info.Nome, $script:Info.Fabricante, $script:Info.Modelo, $script:Info.Serie
            $ui.txtStatus.Text = "Notebook conectado: $($script:Info.Nome)"
        }
        Update-Painel -Silencioso
    } else {
        $ui.elStatus.Fill = $script:Cor.erro
        $ui.txtStatus.Text = 'Notebook nao conectado'
        $ui.txtInfo.Text = "Sem resposta em $($script:IpNote):5985. Confira o cabo, a rede de teste no notebook e o IP deste PC (se o adaptador USB trocou de porta, clique em Configurar este PC para reaplicar o IP)."
        $ui.txtEtapa.Text = 'Etapa: - (notebook nao conectado)'
        Set-PainelMensagem 'Notebook nao conectado.'
        Add-Aviso 'Notebook nao conectado.' 'warn'
    }
}

function Update-Painel([switch]$Silencioso) {
    if (-not $script:Conectado) { if (-not $Silencioso) { Add-Aviso 'Notebook nao conectado: nada para verificar.' 'warn' }; return }
    Set-PainelMensagem 'Verificando (o AnyDesk pode levar ate 15 s)...'
    Invoke-Notebook -Chave 'painel' -Codigo $RemPainel -Silencioso:$Silencioso -Fim {
        param($r, $e)
        if ($e) { Set-PainelMensagem $e; Add-Aviso "Verificacao: $e" 'erro'; return }
        Set-Painel @($r | ForEach-Object { $_ })
        Add-Aviso 'Verificacao atualizada.' 'info'
    }
}

function Update-Log {
    if (-not $script:Conectado -or -not $script:Cred) { return }
    Invoke-Notebook -Chave 'log' -Codigo $RemLog -ArgsR @($script:LogArq, $script:LogLinhas) -Silencioso -Fim {
        param($r, $e)
        if ($e) { $ui.txtLogArq.Text = "Log: $e"; return }
        $r = $r[0]
        $etapa = if ($r.EtapaRodando) { "Etapa em andamento: $($r.EtapaRodando)" } elseif ($r.Arquivo -match '^auto-(\w+)-') { "Ultima etapa executada: $($Matches[1]) (nao esta rodando agora)" } else { 'Etapa: nenhuma em andamento' }
        if ($r.EtapaAgendada) { $etapa += "  |  agendada para o proximo logon: $($r.EtapaAgendada)" }
        $ui.txtEtapa.Text = $etapa
        if (-not $r.Arquivo) { $ui.txtLogArq.Text = 'Log: nenhum arquivo em C:\ProgramData\GlobalLED\logs ainda'; return }
        if ($r.Reinicio) { $ui.rtLog.Document.Blocks.Clear(); Add-Aviso "Acompanhando o log $($r.Arquivo)" 'info' }
        $script:LogArq = $r.Arquivo; $script:LogLinhas = [int]$r.Total
        $ui.txtLogArq.Text = "Log: $($r.Arquivo)  ($($r.Total) linhas)"
        $novas = @($r.Linhas)
        if ($novas.Count) { Add-LinhasLog $novas }
    }
}

# ---------------------------------------------------------------------
# Acoes
# ---------------------------------------------------------------------
$ui.btnConfigPc.Add_Click({
    $ps1 = Join-Path $script:Pasta 'pc-de-testes.ps1'
    if (-not (Test-Path $ps1)) { Add-Aviso "Falta $ps1" 'erro'; return }
    Add-Aviso 'Configurando este PC (confirme a janela de administrador)...' 'info'
    [void](Start-Tarefa -Chave 'configpc' -Argumentos @($ps1) -Trabalho {
        param($ps1)
        $p = Start-Process powershell.exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$ps1`"",'-SemPausa') -Verb RunAs -PassThru -Wait
        return $p.ExitCode
    } -Fim {
        param($r, $e)
        if ($e) { Add-Aviso "Configurar este PC: $e (a elevacao foi recusada?)" 'erro'; return }
        if ($r[0] -eq 0) { Add-Aviso 'Este PC configurado: IP 192.168.50.1, WinRM e TrustedHosts.' 'ok' }
        else { Add-Aviso "Configurar este PC terminou com codigo $($r[0]) (adaptador de cabo plugado?)." 'erro' }
        [void](Update-EstadoPc)
    })
})

$ui.btnSenha.Add_Click({
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Filter = 'rede-teste.json|rede-teste.json|JSON|*.json'
    if ($d.ShowDialog()) { Update-Credencial $d.FileName; Add-Aviso 'Credencial recarregada.' 'info' }
})

$ui.btnPainel.Add_Click({ Update-Painel })
$ui.btnLogLimpar.Add_Click({ Clear-Log; Update-Log })

$ui.btnAbrir.Add_Click({
    $nome = [string]$ui.cbPrograma.SelectedItem.Content
    Add-Aviso "Abrindo $nome na tela do notebook..." 'info'
    Invoke-Notebook -Chave 'abrir' -ArgsR @($nome) -Codigo {
        param($nome)
        $exe = switch ($nome) {
            'LedVision'              { Join-Path ${env:ProgramFiles(x86)} 'ColorLight\LEDVISION.exe' }
            'LED Tool'               { Join-Path $env:ProgramFiles 'LEDTool\client\LED Tool.exe' }
            'AnyDesk'                { Join-Path ${env:ProgramFiles(x86)} 'AnyDesk\AnyDesk.exe' }
            'NovaLCT'                { 'C:\Users\Global\AppData\Roaming\Nova Star\NovaLCT\Bin\NovaLCT.exe' }
            'LEDBatchController'     { Join-Path ${env:ProgramFiles(x86)} 'LEDBatchController\LEDBatchController\LEDBatchController.exe' }
            'Explorador de arquivos' { 'C:\Windows\explorer.exe' }
            'Pasta de logs'          { 'C:\Windows\explorer.exe' }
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
        "resultado da tarefa: $($info.LastTaskResult); usuario na tela: $logado"
    } -Fim {
        param($r, $e)
        if ($e) { Add-Aviso "Abrir: $e" 'erro' } else { Add-Aviso "Abrir: $($r[0])" 'ok' }
    }
})

# Destino no notebook: C:\ConfiguradorLED ou o pendrive (a unidade com GO.cmd)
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

function Send-Itens($itens) {
    if (-not $script:Conectado) { Add-Aviso 'Notebook nao conectado: nada foi enviado.' 'warn'; return }
    if (-not $script:Cred) { Add-Aviso 'Sem credencial (rede-teste.json).' 'erro'; return }
    $alvo = if ($ui.cbDestino.SelectedIndex -eq 0) { 'C:\ConfiguradorLED' } else { 'pendrive' }
    Add-Aviso "Enviando $(@($itens).Count) item(ns) para $alvo..." 'info'
    [void](Start-Tarefa -Chave 'enviar' -Trabalho $TrabEnviar -Argumentos @($script:IpNote, $script:Cred, $RemDestino.ToString(), $alvo, @($itens)) -Fim {
        param($r, $e)
        if ($e) { Add-Aviso "Enviar: $e" 'erro' } else { Add-Aviso "Enviar: $($r[-1])" 'ok' }
    })
}

$ui.btnEnviarKit.Add_Click({
    # So os scripts e .cmd do kit: os instaladores nao mudam entre os testes.
    # rede-teste.json e config-local.json NUNCA saem daqui por este botao.
    if (-not (Test-Path $script:Kit)) { Add-Aviso "Nao achei o kit em $($script:Kit)" 'erro'; return }
    $itens = @()
    foreach ($f in Get-ChildItem $script:Kit -File | Where-Object { $_.Extension -in '.ps1','.cmd','.txt' -or $_.Name -eq 'versao.json' }) { $itens += @{ Local = $f.FullName; Sub = '' } }
    foreach ($f in Get-ChildItem (Join-Path $script:Kit '_sistema') -File -Filter *.ps1 -ErrorAction SilentlyContinue) { $itens += @{ Local = $f.FullName; Sub = '_sistema' } }
    Send-Itens $itens
})

$ui.btnEnviarArq.Add_Click({
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Multiselect = $true; $d.InitialDirectory = $script:Kit; $d.Title = 'Arquivos para enviar (vao para a raiz do destino)'
    if (-not $d.ShowDialog()) { return }
    $nomes = @($d.FileNames)
    if ($nomes | Where-Object { (Split-Path $_ -Leaf) -in 'config-local.json' }) {
        if ([Windows.MessageBox]::Show('Um dos arquivos e o config-local.json (tem senhas). Enviar mesmo assim?', 'Confirmar', 'YesNo', 'Warning') -ne 'Yes') { return }
    }
    Send-Itens @($nomes | ForEach-Object { @{ Local = $_; Sub = '' } })
})

$ui.btnReiniciar.Add_Click({
    if (-not $script:Conectado) { Add-Aviso 'Notebook nao conectado.' 'warn'; return }
    if ([Windows.MessageBox]::Show('Reiniciar o notebook agora?', 'Confirmar', 'YesNo', 'Question') -ne 'Yes') { return }
    Invoke-Notebook -Chave 'reiniciar' -Codigo { & shutdown.exe /r /t 5 /d p:4:1; 'ok' } -Fim {
        param($r, $e)
        if ($e) { Add-Aviso "Reiniciar: $e" 'erro' } else { Add-Aviso 'Notebook reiniciando em 5 s. O indicador fica vermelho ate ele voltar.' 'ok' }
    }
})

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

$ui.btnDiag.Add_Click({
    if (-not $script:Conectado) { Add-Aviso 'Notebook nao conectado: diagnostico nao rodou.' 'warn'; return }
    if (-not $script:Cred) { Add-Aviso 'Sem credencial (rede-teste.json).' 'erro'; return }
    Add-Aviso 'Rodando o diagnostico no notebook (pode levar alguns minutos)...' 'info'
    [void](Start-Tarefa -Chave 'diag' -Trabalho $TrabDiag -Argumentos @($script:IpNote, $script:Cred, $script:PastaDiag) -Fim {
        param($r, $e)
        if ($e) { Add-Aviso "Diagnostico: $e" 'erro'; return }
        $pasta = [string]$r[-1]
        Add-Aviso "Diagnostico salvo em $pasta" 'ok'
        $res = Join-Path $pasta 'resumo.txt'
        if (Test-Path $res) { Start-Process notepad.exe -ArgumentList "`"$res`"" } else { Start-Process explorer.exe $pasta }
    })
})

$ui.btnDesligarRede.Add_Click({
    if (-not $script:Conectado) { Add-Aviso 'Notebook nao conectado.' 'warn'; return }
    $m = "Desligar a rede de teste no notebook?`n`nTira a senha temporaria, o IP fixo e o acesso remoto. Depois disso este app NAO alcanca mais o notebook ate rodar o TESTE-REDE.cmd de novo nele."
    if ([Windows.MessageBox]::Show($m, 'Confirmar', 'YesNo', 'Warning') -ne 'Yes') { return }
    Invoke-Notebook -Chave 'desligar' -Codigo {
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
    } -Fim {
        param($r, $e)
        if ($e) { Add-Aviso "Desligar rede de teste: $e" 'erro' } else { Add-Aviso 'Rede de teste sendo desligada no notebook. A conexao vai cair.' 'ok' }
    }
})

# ---------------------------------------------------------------------
# Relogios
# ---------------------------------------------------------------------
$script:Ciclo = 0
$tTarefas = New-Object Windows.Threading.DispatcherTimer
$tTarefas.Interval = [TimeSpan]::FromMilliseconds(200)
$tTarefas.Add_Tick({ Complete-Tarefas })

$tPoll = New-Object Windows.Threading.DispatcherTimer
$tPoll.Interval = [TimeSpan]::FromSeconds(3)
$tPoll.Add_Tick({
    $script:Ciclo++
    [void](Start-Tarefa -Chave 'porta' -Trabalho $TrabTestaPorta -Argumentos @($script:IpNote) -Fim {
        param($r, $e)
        Set-Conexao ([bool]($r | Select-Object -Last 1))
    })
    Update-Log
    if ($script:Ciclo % 5 -eq 0) { [void](Update-EstadoPc) }
})

$win.Add_Loaded({
    Update-Credencial ''
    if (-not (Update-EstadoPc)) { Add-Aviso 'Este PC ainda nao tem o IP 192.168.50.1: clique em "Configurar este PC".' 'warn' }
    if (-not $script:Cred) { Add-Aviso 'Sem a senha de teste: coloque instaladores-locais\rede-teste.json ou use "Escolher o rede-teste.json...".' 'erro' }
    $ui.elStatus.Fill = $script:Cor.erro
    $ui.txtStatus.Text = 'Notebook nao conectado'
    $ui.txtInfo.Text = "Procurando em $($script:IpNote):5985 a cada 3 segundos..."
    Set-PainelMensagem 'Notebook nao conectado.'
    $tTarefas.Start(); $tPoll.Start()
    Add-Aviso 'Servidor de testes iniciado.' 'info'
})
$win.Add_Closed({
    $tPoll.Stop(); $tTarefas.Stop()
    try { $script:Pool.Close() } catch { }
})

[void]$win.ShowDialog()
