<#
=====================================================================
 ARMAGEDON - central de testes Global LED (PC principal de testes)
 Controla o notebook ligado pelo cabo (rede de teste 192.168.50.x).

 Como funciona: este script e o "motor". Ele abre um servidor so para
 ESTE PC (http://127.0.0.1, com codigo aleatorio a cada abertura) e
 mostra a interface (pasta ui\) numa janela propria do Edge em modo app.
 Quando a janela fecha, o motor encerra sozinho.

 Rede do cabo: o Armagedon distribui os IPs (DHCP, 192.168.50.10 a .99).
 Credencial: <ip>\Global + campo SenhaTeste do rede-teste.json.
 A senha NUNCA e exibida, gravada em log nem enviada a interface: so o
 CAMINHO do arquivo fica salvo em %APPDATA%\Armagedon\config.json.
=====================================================================
#>
param([switch]$SemJanela)

$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms, System.Web

$script:Versao   = '1.0.0'
$script:IpPc     = '192.168.50.1'
$script:IpFixoAntigo = '192.168.50.2'   # pendrives de teste antigos (IP fixo)
$script:Usuario  = 'Global'
$script:Pasta    = $PSScriptRoot
$script:PastaUi  = Join-Path $PSScriptRoot 'ui'
$script:PastaCfg = Join-Path $env:APPDATA 'Armagedon'
$script:ArqCfg   = Join-Path $script:PastaCfg 'config.json'
$script:PastaDiag = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Armagedon\Diagnosticos'
New-Item -ItemType Directory -Path $script:PastaCfg -Force | Out-Null

. (Join-Path $PSScriptRoot 'remoto.ps1')
. (Join-Path $PSScriptRoot 'dhcp.ps1')
$script:ArqLeases = Join-Path $script:PastaCfg 'leases.json'

# ---------------------------------------------------------------------
# Estado (o que a interface le em /api/estado)
# ---------------------------------------------------------------------
$script:S = @{
    Conectado = $false; Info = $null; Pc = $null
    Alvo = ''; Maquinas = @(); Dhcp = @{ ativo = $false; erro = '' }
    Cred = $false; CredArq = ''; Kit = ''
    Etapa = @{ Rodando = ''; Agendada = ''; Arquivo = ''; Total = 0 }
    Painel = @(); PainelEm = ''
    Ocupado = @{}
}
$script:Cred = $null
$script:Log = New-Object Collections.Generic.List[string]
$script:LogBase = 0          # quantas linhas antigas ja foram descartadas
$script:LogGeracao = 0       # muda quando troca de arquivo de log
$script:LogArq = ''; $script:LogTotalRemoto = 0
$script:Avisos = New-Object Collections.ArrayList
$script:AvisoId = 0

function Add-Aviso([string]$texto, [string]$nivel = 'info') {
    $script:AvisoId++
    [void]$script:Avisos.Add(@{ id = $script:AvisoId; hora = (Get-Date -Format 'HH:mm:ss'); nivel = $nivel; texto = $texto })
    while ($script:Avisos.Count -gt 200) { $script:Avisos.RemoveAt(0) }
}

# ---------------------------------------------------------------------
# Configuracao (so caminhos, nunca a senha)
# ---------------------------------------------------------------------
function Get-Cfg { try { Get-Content $script:ArqCfg -Raw -ErrorAction Stop | ConvertFrom-Json } catch { [pscustomobject]@{ RedeTeste = ''; Kit = ''; PastaConfig = '' } } }
function Save-Cfg {
    [ordered]@{ RedeTeste = $script:S.CredArq; Kit = $script:S.Kit; PastaConfig = $script:S.PastaConfig } | ConvertTo-Json | Set-Content $script:ArqCfg -Encoding UTF8
}

function Find-Acima([string]$relativo) {
    foreach ($ini in @($script:Pasta, (Get-Location).Path)) {
        $d = $ini
        while ($d) {
            $c = Join-Path $d $relativo
            if (Test-Path -LiteralPath $c) { return $c }
            $p = Split-Path -Parent $d; if (-not $p -or $p -eq $d) { break }; $d = $p
        }
    }
    return ''
}

function Set-Credencial([string]$arq) {
    $script:Cred = $null; $script:S.Cred = $false; $script:S.CredArq = $arq
    if (-not $arq -or -not (Test-Path -LiteralPath $arq)) { return }
    try {
        $senha = [string]((Get-Content -LiteralPath $arq -Raw -ErrorAction Stop | ConvertFrom-Json).SenhaTeste)
        if ($senha) {
            $script:Cred = New-Object Management.Automation.PSCredential($script:Usuario, (ConvertTo-SecureString $senha -AsPlainText -Force))
            $script:S.Cred = $true
        }
        $senha = $null
    } catch { }
}

# Tudo o que o Armagedon usa fica com ele (nada de escolher pasta):
#   %APPDATA%\Armagedon\config        -> config-local.json e rede-teste.json
#   %LOCALAPPDATA%\Armagedon\kit      -> kit baixado do GitHub (main)
#   %LOCALAPPDATA%\Armagedon\Instaladores -> lugar extra para instaladores
$script:PastaConfig = Join-Path $script:PastaCfg 'config'
$script:PastaLocal  = Join-Path $env:LOCALAPPDATA 'Armagedon'
$script:PastaKit    = Join-Path $script:PastaLocal 'kit'
$script:PastaInst   = Join-Path $script:PastaLocal 'Instaladores'
$script:Repo        = 'euguiba/configurador-painel-led'
New-Item -ItemType Directory -Path $script:PastaConfig, $script:PastaKit, $script:PastaInst -Force | Out-Null

# Pastas instaladores-locais conhecidas (repositorio do projeto neste PC)
function Get-PastasLocais {
    $c = @((Find-Acima 'instaladores-locais'),
           (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'configurador-painel-led\instaladores-locais'),
           (Join-Path $env:USERPROFILE 'configurador-painel-led\instaladores-locais'))
    $cfg = Get-Cfg
    if ($cfg.PastaConfig) { $c += [string]$cfg.PastaConfig }
    if ($cfg.RedeTeste) { $c += (Split-Path ([string]$cfg.RedeTeste)) }
    @($c | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | ForEach-Object { (Resolve-Path -LiteralPath $_).Path } | Select-Object -Unique)
}

function Initialize-Cfg {
    # Primeira vez: traz a configuracao que ja existia (instaladores-locais)
    foreach ($nome in 'config-local.json', 'rede-teste.json') {
        $dest = Join-Path $script:PastaConfig $nome
        if (Test-Path -LiteralPath $dest) { continue }
        $orig = Get-PastasLocais | ForEach-Object { Join-Path $_ $nome } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if ($orig) { Copy-Item -LiteralPath $orig $dest; Add-Aviso "Configuracao importada: $nome" 'info' }
    }
    Set-Credencial (Join-Path $script:PastaConfig 'rede-teste.json')
    $script:S.PastaConfig = $script:PastaConfig
    Update-KitLocal
    Update-Pendrives
    Save-Cfg
}

# ---------------------------------------------------------------------
# Kit: sempre o mais novo do GitHub (main). Copia guardada para usar sem
# internet; o repositorio local so e usado se nunca houve download.
# ---------------------------------------------------------------------
$script:S.KitInfo = @{ fonte = ''; versao = ''; quando = ''; erro = '' }
function Get-VersaoKit([string]$pasta) {
    try { [string](Get-Content (Join-Path $pasta 'versao.json') -Raw -Encoding UTF8 | ConvertFrom-Json).versao } catch { '' }
}
function Update-KitLocal {
    if (Test-Path (Join-Path $script:PastaKit 'GO.cmd')) {
        $script:S.Kit = $script:PastaKit
        $m = Get-Item (Join-Path $script:PastaKit '.manifesto.json') -ErrorAction SilentlyContinue
        $script:S.KitInfo = @{ fonte = 'github'; versao = (Get-VersaoKit $script:PastaKit); quando = $(if ($m) { $m.LastWriteTime.ToString('dd/MM HH:mm') } else { '' }); erro = $script:S.KitInfo.erro }
    } else {
        $k = Find-Acima 'public\downloads\ConfiguradorPainelLED.ps1'
        $script:S.Kit = if ($k) { Split-Path $k } else { '' }
        $script:S.KitInfo = @{ fonte = $(if ($k) { 'local' } else { '' }); versao = $(if ($k) { Get-VersaoKit (Split-Path $k) } else { '' }); quando = ''; erro = $script:S.KitInfo.erro }
    }
}

$script:TrabSincKit = {
    param($repo, $dest)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $h = @{ 'User-Agent' = 'Armagedon' }
    $arv = Invoke-RestMethod "https://api.github.com/repos/$repo/git/trees/main?recursive=1" -Headers $h -TimeoutSec 25
    $itens = @($arv.tree | Where-Object { $_.type -eq 'blob' -and $_.path -like 'public/downloads/*' -and $_.path -notlike '*.zip' })
    if (-not ($itens | Where-Object { $_.path -eq 'public/downloads/GO.cmd' })) { throw 'O GitHub nao devolveu o kit (falta o GO.cmd).' }
    $arqMan = Join-Path $dest '.manifesto.json'
    $man = @{}; try { (Get-Content $arqMan -Raw -ErrorAction Stop | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $man[$_.Name] = [string]$_.Value } } catch { }
    $novos = 0; $wc = New-Object Net.WebClient; $wc.Headers['User-Agent'] = 'Armagedon'
    foreach ($i in $itens) {
        $rel = $i.path.Substring('public/downloads/'.Length)
        $local = Join-Path $dest ($rel -replace '/', '\')
        if ($man[$rel] -eq $i.sha -and (Test-Path -LiteralPath $local)) { continue }
        New-Item -ItemType Directory -Path (Split-Path $local) -Force | Out-Null
        $url = "https://raw.githubusercontent.com/$repo/main/" + (($i.path -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/')
        $tmp = "$local.baixando"
        $wc.DownloadFile($url, $tmp)
        Move-Item -LiteralPath $tmp $local -Force
        $man[$rel] = $i.sha; $novos++
    }
    # Arquivos que sairam do kit tambem saem da copia
    $validos = @($itens | ForEach-Object { ($_.path.Substring('public/downloads/'.Length)) -replace '/', '\' })
    Get-ChildItem $dest -Recurse -File | Where-Object { $_.Name -ne '.manifesto.json' } | ForEach-Object {
        $rel = $_.FullName.Substring($dest.TrimEnd('\').Length + 1)
        if ($validos -notcontains $rel) { Remove-Item -LiteralPath $_.FullName -Force; $man.Remove(($rel -replace '\\', '/')) }
    }
    $man | ConvertTo-Json | Set-Content $arqMan -Encoding UTF8
    (Get-Item $arqMan).LastWriteTime = Get-Date
    return $novos
}

# Baixa o kit e depois roda $Depois (ou so atualiza). Sem internet: usa a copia.
function Sync-Kit([scriptblock]$Depois) {
    $ok = Start-Tarefa -Chave 'kit' -Trabalho $script:TrabSincKit -Argumentos @($script:Repo, $script:PastaKit) -Fim {
        param($r, $e)
        $script:S.KitInfo.erro = [string]$e
        Update-KitLocal
        if ($e) { Add-Aviso "Nao consegui atualizar o kit pelo GitHub ($e). Usando a copia guardada." 'warn' }
        elseif ([int]$r[-1] -gt 0) { Add-Aviso "Kit atualizado do GitHub: $($r[-1]) arquivo(s) novo(s), versao $($script:S.KitInfo.versao)." 'ok' }
        if ($script:DepoisKit) { $d = $script:DepoisKit; $script:DepoisKit = $null; & $d }
    }
    if ($Depois) { $script:DepoisKit = $Depois }
    return $ok
}

# ---------------------------------------------------------------------
# Configuracao unica do lote (config-local.json + rede-teste.json)
# As senhas nunca vao para a interface: ela so sabe se estao definidas.
# ---------------------------------------------------------------------
$script:ProgramasEsperados = @(
    @{ Nome = 'AnyDesk'; Arquivo = 'AnyDesk*.exe' }, @{ Nome = 'LedVision'; Arquivo = 'LEDVISION*.exe' },
    @{ Nome = 'NovaLCT'; Arquivo = 'NovaLCT*.exe'; Preferir = '*5.6*' }, @{ Nome = 'LED Tool'; Arquivo = 'LEDTool*.exe' },
    @{ Nome = 'LEDBatchController'; Arquivo = 'LEDBatchController*.exe' },
    @{ Nome = 'Removedor McAfee'; Arquivo = 'MCPR*.exe' })

# Onde procurar instaladores: Downloads, area de trabalho, instaladores-locais
# e a pasta do proprio Armagedon. Vale o arquivo mais NOVO de cada programa,
# menos o NovaLCT: a 5.6 e a que reconhece as processadoras (as 5.9 nao).
function Get-FontesInstaladores {
    @(@($script:PastaInst) + (Get-PastasLocais) + @(
        (Join-Path $env:USERPROFILE 'Downloads'), [Environment]::GetFolderPath('Desktop'), (Join-Path $env:PUBLIC 'Desktop')) |
        Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique)
}
function Find-Instaladores {
    $fontes = Get-FontesInstaladores
    foreach ($p in $script:ProgramasEsperados) {
        $a = $fontes | ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter $p.Arquivo -File -ErrorAction SilentlyContinue } |
             Where-Object { $_.Length -gt 100KB -and $_.Name -notmatch '\.baixando$|\(\d+\)\.exe$' } |
             Sort-Object @{ e = { -not ($p.Preferir -and $_.Name -like $p.Preferir) } }, @{ e = 'LastWriteTime'; Descending = $true } | Select-Object -First 1
        @{ nome = $p.Nome; padrao = $p.Arquivo; arquivo = $(if ($a) { $a.Name } else { '' }); caminho = $(if ($a) { $a.FullName } else { '' })
           origem = $(if ($a) { Split-Path $a.DirectoryName -Leaf } else { '' })
           data = $(if ($a) { $a.LastWriteTime.ToString('dd/MM/yyyy') } else { '' }); mb = $(if ($a) { [Math]::Round($a.Length / 1MB) } else { 0 }) }
    }
}

function Read-JsonArq([string]$arq) {
    $o = [ordered]@{}
    if ($arq -and (Test-Path -LiteralPath $arq)) {
        try { (Get-Content -LiteralPath $arq -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $o[$_.Name] = $_.Value } } catch { }
    }
    return $o
}
function Get-Valor($o, [string]$k) { $v = [string]$o[$k]; if ($v -match '^COLOQUE') { '' } else { $v.Trim() } }

function Get-ConfigLote {
    $pasta = $script:PastaConfig
    $c = Read-JsonArq (Join-Path $pasta 'config-local.json')
    $r = Read-JsonArq (Join-Path $pasta 'rede-teste.json')
    @{
        pasta = $pasta; existe = $true
        wifiNome = (Get-Valor $c 'WifiNome'); prefixo = (Get-Valor $c 'PrefixoNome')
        hora = $(if (Get-Valor $c 'HoraAtualizacao') { Get-Valor $c 'HoraAtualizacao' } else { '00:30' })
        anydeskDefinida = [bool](Get-Valor $c 'AnyDeskSenha'); wifiSenhaDefinida = [bool](Get-Valor $c 'WifiSenha')
        senhaTesteDefinida = [bool](Get-Valor $r 'SenhaTeste')
        programas = @(Find-Instaladores | ForEach-Object { $x = $_.Clone(); $x.Remove('caminho'); $x })
        fontes = @(Get-FontesInstaladores)
        kit = $script:S.KitInfo
    }
}

function Save-ConfigLote($p) {
    $pasta = $script:PastaConfig
    $hora = ([string]$p.hora).Trim()
    if ($hora -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { return @{ ok = $false; msg = 'Horario de atualizacao invalido: use HH:MM, por exemplo 00:30.' } }
    $prefixo = ([string]$p.prefixo).Trim().ToUpper()
    if ($prefixo -and $prefixo -notmatch '^[A-Z0-9-]{1,10}$') { return @{ ok = $false; msg = 'Prefixo do nome: so letras, numeros e hifen, ate 10 caracteres.' } }
    $wifi = ([string]$p.wifiNome).Trim()

    $arqC = Join-Path $pasta 'config-local.json'
    $c = Read-JsonArq $arqC
    if (-not $c.Contains('_LEIA')) { $c['_LEIA'] = 'Tem senhas: nao envie para ninguem. O modo automatico apaga a copia do notebook quando termina. Editado pelo Armagedon.' }
    $c['WifiNome'] = $wifi; $c['PrefixoNome'] = $prefixo; $c['HoraAtualizacao'] = $hora
    # Campo de senha vazio = manter a atual
    if ([string]$p.anydeskSenha) { $c['AnyDeskSenha'] = [string]$p.anydeskSenha } elseif (-not $c.Contains('AnyDeskSenha')) { $c['AnyDeskSenha'] = '' }
    if ([string]$p.wifiSenha) { $c['WifiSenha'] = [string]$p.wifiSenha } elseif (-not $c.Contains('WifiSenha')) { $c['WifiSenha'] = '' }
    if ($p.limparWifiSenha) { $c['WifiSenha'] = '' }
    if (Test-Path -LiteralPath $arqC) { Copy-Item -LiteralPath $arqC "$arqC.anterior" -Force }
    $c | ConvertTo-Json | Set-Content -LiteralPath $arqC -Encoding UTF8

    if ([string]$p.senhaTeste) {
        $arqR = Join-Path $pasta 'rede-teste.json'
        $r = Read-JsonArq $arqR
        $r['SenhaTeste'] = [string]$p.senhaTeste
        $r | ConvertTo-Json | Set-Content -LiteralPath $arqR -Encoding UTF8
        Set-Credencial $arqR; Save-Cfg
    }
    $p = $null
    $avisos = @()
    if (-not $wifi) { $avisos += 'sem Wi-Fi' }
    if (-not (Get-Valor $c 'AnyDeskSenha')) { $avisos += 'sem senha do AnyDesk' }
    $msg = 'Configuracao salva' + $(if ($avisos) { " (atencao: $($avisos -join ', '))" } else { '' }) + '.'
    Add-Aviso $msg $(if ($avisos) { 'warn' } else { 'ok' })
    return @{ ok = $true; msg = $msg }
}

function Update-Pendrives {
    $script:S.Pendrives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' -ErrorAction SilentlyContinue | Where-Object { $_.Size -gt 200MB } | ForEach-Object {
        $raiz = "$($_.DeviceID)\"
        $modo = ''
        try { $modo = [string](Get-Content (Join-Path $raiz '_sistema\pendrive.json') -Raw -ErrorAction Stop | ConvertFrom-Json).Modo } catch { }
        if (-not $modo -and (Test-Path (Join-Path $raiz 'ConfiguradorPainelLED.ps1'))) { $modo = $(if (Test-Path (Join-Path $raiz 'rede-teste.json')) { 'teste' } else { 'kit' }) }
        @{ unidade = [string]$_.DeviceID; nome = [string]$_.VolumeName; totalGb = [Math]::Round($_.Size / 1GB, 1); livreGb = [Math]::Round($_.FreeSpace / 1GB, 1); modo = $modo }
    })
}

# Monta o pendrive: kit + Instaladores (o mais novo de cada) + config-local.json
# (+ rede-teste no de TESTE). Nao apaga nada do usuario; tira do pendrive as
# versoes velhas dos instaladores e, no OFICIAL, o que e de teste.
$script:TrabMontar = {
    param($kit, $instaladores, $pastaCfg, $unidade, $modo, $versao)
    $raiz = "$unidade\"
    if (-not (Test-Path $raiz)) { throw "O pendrive $unidade nao esta mais plugado." }
    if (-not (Test-Path (Join-Path $kit 'GO.cmd'))) { throw 'Kit nao encontrado (sem internet e sem copia guardada).' }
    $log = New-Object Collections.ArrayList
    $soTeste = @('TESTE-REDE.cmd', 'rede-teste.ps1', 'rede-teste.json')
    $fora = @('*.zip', 'config-local.exemplo.json', 'config-local.json', 'rede-teste.json', '.manifesto.json', '*.baixando')
    if ($modo -ne 'teste') { $fora += $soTeste }
    & robocopy.exe $kit $raiz /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XF @fora /XD diagnostico Backups Inventario | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Falha ao copiar o kit (robocopy codigo $LASTEXITCODE). O pendrive tem espaco?" }
    [void]$log.Add('kit copiado')
    $inst = Join-Path $raiz 'Instaladores'
    New-Item -ItemType Directory -Path $inst -Force | Out-Null
    $n = 0
    foreach ($i in $instaladores) {
        if (-not $i.caminho) { continue }
        # Versoes antigas do mesmo programa saem do pendrive
        Get-ChildItem $inst -Filter $i.padrao -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne $i.arquivo } | Remove-Item -Force
        $dest = Join-Path $inst $i.arquivo
        $orig = Get-Item -LiteralPath $i.caminho
        $ja = Get-Item -LiteralPath $dest -ErrorAction SilentlyContinue
        if (-not $ja -or $ja.Length -ne $orig.Length -or $ja.LastWriteTime -ne $orig.LastWriteTime) { Copy-Item -LiteralPath $orig.FullName $dest -Force }
        $n++
    }
    [void]$log.Add("$n instalador(es)")
    $cfgArq = Join-Path $pastaCfg 'config-local.json'
    if (Test-Path $cfgArq) { Copy-Item $cfgArq $raiz -Force; [void]$log.Add('config-local.json') } else { [void]$log.Add('SEM config-local.json') }
    if ($modo -eq 'teste') {
        $rt = Join-Path $pastaCfg 'rede-teste.json'
        if (-not (Test-Path $rt)) { throw 'Pendrive de TESTE precisa da senha de teste (aba Configuracoes).' }
        Copy-Item $rt $raiz -Force; [void]$log.Add('rede de teste')
    } else {
        foreach ($x in @((Join-Path $raiz 'TESTE-REDE.cmd'), (Join-Path $raiz 'rede-teste.json'), (Join-Path $raiz '_sistema\rede-teste.ps1'))) {
            if (Test-Path $x) { Remove-Item $x -Force; [void]$log.Add("removido $(Split-Path $x -Leaf)") }
        }
    }
    New-Item -ItemType Directory -Path (Join-Path $raiz '_sistema') -Force | Out-Null
    $vk = try { [string](Get-Content (Join-Path $kit 'versao.json') -Raw | ConvertFrom-Json).versao } catch { '' }
    [ordered]@{ Modo = $modo; Kit = $vk; MontadoEm = (Get-Date -Format 'dd/MM/yyyy HH:mm'); PorArmagedon = $versao } | ConvertTo-Json |
        Set-Content (Join-Path $raiz '_sistema\pendrive.json') -Encoding UTF8
    if (-not (Test-Path (Join-Path $raiz 'GO.cmd'))) { throw 'O GO.cmd nao chegou ao pendrive.' }
    return "kit $vk, " + ($log -join ', ')
}# ---------------------------------------------------------------------
# Trabalho em segundo plano
# ---------------------------------------------------------------------
$script:Pool = [runspacefactory]::CreateRunspacePool(1, 6); $script:Pool.Open()
$script:Tarefas = New-Object Collections.ArrayList

function Start-Tarefa([string]$Chave, [scriptblock]$Trabalho, [object[]]$Argumentos = @(), [scriptblock]$Fim, [switch]$Sta) {
    if ($Chave) { if ($script:S.Ocupado[$Chave]) { return $false }; $script:S.Ocupado[$Chave] = $true }
    $ps = [powershell]::Create()
    if ($Sta) { $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open(); $ps.Runspace = $rs }
    else { $ps.RunspacePool = $script:Pool }
    [void]$ps.AddScript($Trabalho.ToString())
    foreach ($a in $Argumentos) { [void]$ps.AddArgument($a) }
    [void]$script:Tarefas.Add(@{ PS = $ps; H = $ps.BeginInvoke(); Fim = $Fim; Chave = $Chave })
    return $true
}

function Complete-Tarefas {
    foreach ($t in @($script:Tarefas)) {
        if (-not $t.H.IsCompleted) { continue }
        $script:Tarefas.Remove($t)
        $res = $null; $erro = ''
        try { $res = $t.PS.EndInvoke($t.H) } catch { $erro = $_.Exception.InnerException.Message; if (-not $erro) { $erro = $_.Exception.Message } }
        if (-not $erro -and $t.PS.Streams.Error.Count) { $erro = [string]$t.PS.Streams.Error[0].Exception.Message }
        $rsProprio = if (-not $t.PS.RunspacePool) { $t.PS.Runspace } else { $null }
        $t.PS.Dispose(); if ($rsProprio) { $rsProprio.Dispose() }
        if ($t.Chave) { $script:S.Ocupado[$t.Chave] = $false }
        if ($t.Fim) { try { & $t.Fim $res (Format-Erro $erro) } catch { Add-Aviso "Erro interno: $($_.Exception.Message)" 'erro' } }
    }
}

function Format-Erro([string]$e) {
    if (-not $e) { return '' }
    if ($e -match '(?i)access is denied|acesso negado|logon failure|nome de usu') { return 'Acesso negado: a senha do rede-teste.json nao bate com a do notebook (ou a rede de teste nao foi ligada nele).' }
    if ($e -match '(?i)TrustedHosts') { return 'Este PC ainda nao confia no notebook: use "Configurar este PC".' }
    if ($e -match '(?i)cannot connect|nao.*conectar|WinRM cannot complete|unavailable|timed out|tempo limite|network path') { return "Notebook nao conectado (sem resposta em $($script:S.Alvo))." }
    return $e
}

$script:Remoto = {
    param($ip, $cred, $codigo, $argsR)
    $so = New-PSSessionOption -OpenTimeout 8000 -OperationTimeout 300000
    Invoke-Command -ComputerName $ip -Credential $cred -SessionOption $so -ScriptBlock ([scriptblock]::Create($codigo)) -ArgumentList $argsR -ErrorAction Stop
}

# A conta e a mesma em todas; o usuario leva o IP da maquina na frente
function Get-CredAlvo { if (-not $script:Cred) { return $null }; New-Object Management.Automation.PSCredential("$($script:S.Alvo)\Global", $script:Cred.Password) }

# Devolve '' se pode falar com o notebook, ou o motivo
function Test-Pronto {
    if (-not $script:Cred) { return 'Sem a senha de teste: escolha o rede-teste.json na aba Ajustes.' }
    if (-not $script:S.Conectado) { return 'Notebook nao conectado: ligue o cabo e espere o indicador ficar verde.' }
    return ''
}

function Invoke-Notebook([string]$Chave, [scriptblock]$Codigo, [object[]]$ArgsR = @(), [scriptblock]$Fim) {
    if (Test-Pronto) { return $false }
    return (Start-Tarefa -Chave $Chave -Trabalho $script:Remoto -Argumentos @($script:S.Alvo, (Get-CredAlvo), $Codigo.ToString(), $ArgsR) -Fim $Fim)
}

# ---------------------------------------------------------------------
# Rotinas periodicas
# ---------------------------------------------------------------------
function Update-EstadoPc {
    $tem = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object IPAddress -eq $script:IpPc)
    $falta = @()
    if (-not $tem.Count) { $falta += 'IP 192.168.50.1 no adaptador de cabo' }
    $th = try { [string](Get-Item WSMan:\localhost\Client\TrustedHosts -ErrorAction Stop).Value } catch { '?' }
    if ($th -ne '?' -and $th -notmatch '192\.168\.50\.\*|^\*$') { $falta += 'confiar em toda a rede do cabo' }
    if (-not (Get-NetFirewallRule -Group 'Armagedon' -ErrorAction SilentlyContinue)) { $falta += 'liberar os IPs automaticos no firewall' }
    $script:S.Pc = @{ ok = (-not $falta.Count); temIp = [bool]$tem.Count; adaptador = $(if ($tem.Count) { [string]$tem[0].InterfaceAlias } else { '' }); falta = @($falta) }
}

# ---------------------------------------------------------------------
# Maquinas na rede do cabo (DHCP do Armagedon + quem responde no WinRM)
# ---------------------------------------------------------------------
function Import-Leases {
    try { foreach ($l in @(Get-Content $script:ArqLeases -Raw -ErrorAction Stop | ConvertFrom-Json)) { [ArmDhcp]::Carregar([string]$l.mac, [string]$l.ip, [string]$l.nome) } } catch { }
}
function Save-Leases {
    try { @([ArmDhcp]::Lista() | ForEach-Object { [ordered]@{ mac = $_.Mac; ip = $_.Ip; nome = $_.Nome } }) | ConvertTo-Json | Set-Content $script:ArqLeases -Encoding UTF8 } catch { }
}
function Update-Dhcp {
    if (-not [ArmDhcp]::Ativo -and $script:S.Pc.temIp) { [ArmDhcp]::Iniciar() }
    $script:S.Dhcp = @{ ativo = [ArmDhcp]::Ativo; erro = [string][ArmDhcp]::Erro }
    Save-Leases
}

$script:TrabSondar = {
    param($ips)
    $con = foreach ($ip in $ips) { $c = New-Object Net.Sockets.TcpClient; @{ Ip = $ip; C = $c; A = $c.BeginConnect($ip, 5985, $null, $null) } }
    Start-Sleep -Milliseconds 1200
    foreach ($x in $con) { if ($x.A.IsCompleted -and $x.C.Connected) { $x.Ip }; try { $x.C.Close() } catch { } }
}

function Reset-Alvo([string]$ip) {
    $script:S.Alvo = $ip
    $script:S.Conectado = $false; $script:S.Info = $null; $script:S.Painel = @(); $script:S.PainelEm = ''
    $script:Log.Clear(); $script:LogBase = 0; $script:LogGeracao++; $script:LogArq = ''; $script:LogTotalRemoto = 0
}

function Update-Maquinas([string[]]$online) {
    $leases = @([ArmDhcp]::Lista())
    $lista = @(foreach ($l in $leases) {
        @{ ip = $l.Ip; mac = $l.Mac; nome = $l.Nome; online = ($online -contains $l.Ip); dhcp = $true
           visto = $(if ($l.Visto -gt [datetime]'2000-01-01') { $l.Visto.ToString('HH:mm') } else { '' }) }
    })
    foreach ($ip in $online) { if (-not ($lista | Where-Object { $_.ip -eq $ip })) { $lista += @{ ip = $ip; mac = ''; nome = ''; online = $true; dhcp = $false; visto = '' } } }
    # Nome real (vindo do WinRM) para a maquina selecionada
    foreach ($m in $lista) { if ($m.ip -eq $script:S.Alvo -and $script:S.Info) { $m.nome = $script:S.Info.nome } }
    $script:S.Maquinas = @($lista | Sort-Object { -[int]$_.online }, { [version]$_.ip })
    # Se a maquina escolhida saiu, passa para a primeira que estiver ligada
    if ((-not $script:S.Alvo -or $online -notcontains $script:S.Alvo) -and $online.Count -and -not $script:AlvoFixo) {
        $novo = $online[0]
        if ($novo -ne $script:S.Alvo) { Reset-Alvo $novo; Add-Aviso "Acompanhando a maquina $novo." 'info' }
    }
    Set-Conexao ([bool]($script:S.Alvo -and $online -contains $script:S.Alvo))
}

function Set-Conexao([bool]$ok) {
    if ($ok -eq $script:S.Conectado) { return }
    $script:S.Conectado = $ok
    if ($ok) {
        Add-Aviso "Notebook $($script:S.Alvo) respondeu no cabo." 'ok'
        $script:S.Info = $null
        [void](Invoke-Notebook -Chave 'info' -Codigo $RemInfo -Fim {
            param($r, $e)
            if ($e) { Add-Aviso $e 'erro'; return }
            $i = $r[0]
            $script:S.Info = @{ nome = [string]$i.Nome; fabricante = [string]$i.Fabricante; modelo = [string]$i.Modelo; serie = [string]$i.Serie }
            Add-Aviso "Conectado a $($i.Nome) ($($i.Fabricante) $($i.Modelo))." 'ok'
        })
        Update-Painel
    } else {
        $script:S.Info = $null
        $script:S.Etapa = @{ Rodando = ''; Agendada = ''; Arquivo = $script:LogArq; Total = 0 }
        Add-Aviso 'Notebook nao conectado.' 'warn'
    }
}

function Update-Painel {
    $ok = Invoke-Notebook -Chave 'painel' -Codigo $RemPainel -Fim {
        param($r, $e)
        if ($e) { Add-Aviso "Verificacao: $e" 'erro'; return }
        $script:S.Painel = @($r | ForEach-Object { $_ } | Where-Object { $_ } | ForEach-Object {
            @{ item = [string]$_.Item; ok = $_.Ok; detalhe = [string]$_.Detalhe } })
        $script:S.PainelEm = (Get-Date -Format 'HH:mm:ss')
        Add-Aviso 'Verificacao atualizada.' 'info'
    }
    return $ok
}

function Update-Log {
    [void](Invoke-Notebook -Chave 'log' -Codigo $RemLog -ArgsR @($script:LogArq, $script:LogTotalRemoto) -Fim {
        param($r, $e)
        if ($e) { return }
        $r = $r[0]
        $script:S.Etapa = @{ Rodando = [string]$r.EtapaRodando; Agendada = [string]$r.EtapaAgendada; Arquivo = [string]$r.Arquivo; Total = [int]$r.Total }
        if (-not $r.Arquivo) { return }
        if ($r.Reinicio) {
            $script:Log.Clear(); $script:LogBase = 0; $script:LogGeracao++
            Add-Aviso "Acompanhando o log $($r.Arquivo)" 'info'
        }
        $script:LogArq = [string]$r.Arquivo; $script:LogTotalRemoto = [int]$r.Total
        foreach ($l in @($r.Linhas)) { $script:Log.Add([string]$l) }
        if ($script:Log.Count -gt 6000) { $n = $script:Log.Count - 5000; $script:Log.RemoveRange(0, $n); $script:LogBase += $n }
    })
}

# ---------------------------------------------------------------------
# Janelas de escolha de arquivo. Rodam a parte (o app continua respondendo)
# e sao forcadas para a frente: o Windows nao deixa um programa em segundo
# plano abrir janela por cima, por isso o truque da tecla Alt.
$script:TrabEscolher = {
    param($titulo, $filtro, $inicial, $varios)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -ErrorAction SilentlyContinue -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public class ArmFrente {
  [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  public static void Trazer(IntPtr h) { keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero); SetForegroundWindow(h); }
}
"@
    $dono = New-Object Windows.Forms.Form
    $dono.TopMost = $true; $dono.ShowInTaskbar = $false; $dono.FormBorderStyle = 'None'
    $dono.StartPosition = 'CenterScreen'; $dono.Size = New-Object Drawing.Size 1, 1; $dono.Opacity = 0
    $dono.Show(); [ArmFrente]::Trazer($dono.Handle); $dono.Activate()
    $d = New-Object Windows.Forms.OpenFileDialog
    $d.Title = $titulo; $d.Filter = $filtro; $d.Multiselect = [bool]$varios
    if ($inicial -and (Test-Path -LiteralPath $inicial)) { $d.InitialDirectory = $inicial }
    try { if ($d.ShowDialog($dono) -eq 'OK') { $d.FileNames } } finally { $dono.Close(); $dono.Dispose() }
}

function Start-Escolha([string]$titulo, [string]$filtro, [string]$inicial, [switch]$Varios, [scriptblock]$Fim) {
    $ok = Start-Tarefa -Chave 'escolher' -Sta -Trabalho $script:TrabEscolher -Argumentos @($titulo, $filtro, $inicial, [bool]$Varios) -Fim $Fim
    if ($ok) { return @{ ok = $true; msg = 'Janela de escolha aberta (se nao aparecer, olhe na barra de tarefas).' } }
    return @{ ok = $false; msg = 'Ja existe uma janela de escolha aberta: termine ou feche ela primeiro.' }
}
# ---------------------------------------------------------------------
# Acoes pedidas pela interface
# ---------------------------------------------------------------------
function Send-Itens($itens, [string]$destino) {
    $alvo = if ($destino -eq 'pendrive') { 'pendrive' } else { 'C:\ConfiguradorLED' }
    $ok = Start-Tarefa -Chave 'enviar' -Trabalho $TrabEnviar -Argumentos @($script:S.Alvo, (Get-CredAlvo), $RemDestino.ToString(), $alvo, @($itens)) -Fim {
        param($r, $e)
        if ($e) { Add-Aviso "Enviar: $e" 'erro' } else { Add-Aviso "Enviar: $($r[-1])" 'ok' }
    }
    if ($ok) { return @{ ok = $true; msg = "Enviando $(@($itens).Count) item(ns) para $alvo..." } }
    return @{ ok = $false; msg = 'Ja existe um envio em andamento.' }
}

function Invoke-Acao($p) {
    $acao = [string]$p.acao
    $precisaNote = 'painel','abrir','enviarKit','enviarArquivos','diag','reiniciar','desligarRede','recarregarLog'
    if ($acao -in $precisaNote) { $m = Test-Pronto; if ($m) { return @{ ok = $false; msg = $m } } }

    switch ($acao) {
        'configPc' {
            $ps1 = @((Join-Path $script:Pasta 'pc-de-testes.ps1'), (Join-Path (Split-Path $script:Pasta) 'pc-de-testes.ps1')) | Where-Object { Test-Path $_ } | Select-Object -First 1
            if (-not $ps1) { return @{ ok = $false; msg = 'Falta o pc-de-testes.ps1 junto do app.' } }
            [void](Start-Tarefa -Chave 'configPc' -Argumentos @($ps1) -Trabalho {
                param($ps1)
                (Start-Process powershell.exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$ps1`"",'-SemPausa') -Verb RunAs -PassThru -Wait).ExitCode
            } -Fim {
                param($r, $e)
                if ($e) { Add-Aviso "Configurar este PC: a permissao de administrador foi recusada." 'erro' }
                elseif ($r[0] -eq 0) { Add-Aviso 'Este PC configurado: IP 192.168.50.1, WinRM e TrustedHosts.' 'ok' }
                else { Add-Aviso "Configurar este PC terminou com codigo $($r[0]) (o adaptador de cabo esta plugado?)." 'erro' }
                Update-EstadoPc
            })
            return @{ ok = $true; msg = 'Confirme a janela de administrador do Windows.' }
        }
        'escolherSenha' {
            return (Start-Escolha 'Escolha o rede-teste.json' 'rede-teste.json|rede-teste.json|JSON|*.json' $(if ($script:S.CredArq) { Split-Path $script:S.CredArq } else { '' }) -Fim {
                param($r, $e)
                $arq = @($r) | Where-Object { $_ } | Select-Object -First 1
                if ($e) { Add-Aviso "Escolher arquivo: $e" 'erro'; return }
                if (-not $arq) { Add-Aviso 'Nenhum arquivo escolhido.' 'info'; return }
                Set-Credencial ([string]$arq); Save-Cfg
                if ($script:S.Cred) { Add-Aviso 'Senha de teste carregada.' 'ok' } else { Add-Aviso 'Esse arquivo nao tem o campo SenhaTeste.' 'erro' }
            })
        }
        'painel' {
            if (Update-Painel) { return @{ ok = $true; msg = 'Verificando (o AnyDesk pode levar ate 15 s)...' } }
            return @{ ok = $false; msg = 'A verificacao ja esta rodando.' }
        }
        'recarregarLog' {
            $script:LogArq = ''; $script:LogTotalRemoto = 0
            return @{ ok = $true; msg = 'Recarregando o log do inicio...' }
        }
        'abrir' {
            $nome = [string]$p.programa
            $ok = Invoke-Notebook -Chave 'abrir' -Codigo $RemAbrir -ArgsR @($nome) -Fim {
                param($r, $e) if ($e) { Add-Aviso "Abrir: $e" 'erro' } else { Add-Aviso ([string]$r[-1]) 'ok' } }
            return @{ ok = [bool]$ok; msg = $(if ($ok) { "Abrindo $nome na tela do notebook..." } else { 'Aguarde a abertura anterior terminar.' }) }
        }
        'enviarKit' {
            # So scripts, .cmd e textos do kit. rede-teste.json e config-local.json NUNCA vao por aqui.
            if (-not $script:S.Kit) { return @{ ok = $false; msg = 'Escolha a pasta do kit na aba Ajustes.' } }
            $itens = @()
            foreach ($f in Get-ChildItem $script:S.Kit -File | Where-Object { $_.Extension -in '.ps1','.cmd','.txt' -or $_.Name -eq 'versao.json' }) { $itens += @{ Local = $f.FullName; Sub = '' } }
            foreach ($f in Get-ChildItem (Join-Path $script:S.Kit '_sistema') -File -Filter *.ps1 -ErrorAction SilentlyContinue) { $itens += @{ Local = $f.FullName; Sub = '_sistema' } }
            return (Send-Itens $itens ([string]$p.destino))
        }
        'enviarArquivos' {
            $destino = [string]$p.destino
            $script:DestinoEscolha = $destino
            return (Start-Escolha 'Arquivos para enviar (vao para a raiz do destino)' 'Todos|*.*' $script:S.Kit -Varios -Fim {
                param($r, $e)
                if ($e) { Add-Aviso "Escolher arquivos: $e" 'erro'; return }
                $fs = @(@($r) | Where-Object { $_ } | ForEach-Object { [string]$_ })
                if (-not $fs.Count) { Add-Aviso 'Nenhum arquivo escolhido.' 'info'; return }
                $fs = @($fs | Where-Object { (Split-Path $_ -Leaf) -notin 'rede-teste.json','config-local.json' })
                if (-not $fs.Count) { Add-Aviso 'rede-teste.json e config-local.json tem senhas e nunca sao enviados por aqui.' 'warn'; return }
                $m = Test-Pronto; if ($m) { Add-Aviso $m 'warn'; return }
                $res = Send-Itens @($fs | ForEach-Object { @{ Local = $_; Sub = '' } }) $script:DestinoEscolha
                Add-Aviso $res.msg $(if ($res.ok) { 'info' } else { 'warn' })
            })
        }        'diag' {
            $ok = Start-Tarefa -Chave 'diag' -Trabalho $TrabDiag -Argumentos @($script:S.Alvo, (Get-CredAlvo), $script:PastaDiag) -Fim {
                param($r, $e)
                if ($e) { Add-Aviso "Diagnostico: $e" 'erro'; return }
                $pasta = [string]$r[-1]
                Add-Aviso "Diagnostico salvo em $pasta" 'ok'
                $res = Join-Path $pasta 'resumo.txt'
                if (Test-Path $res) { Start-Process notepad.exe -ArgumentList "`"$res`"" } else { Start-Process explorer.exe $pasta }
            }
            return @{ ok = [bool]$ok; msg = $(if ($ok) { 'Rodando o diagnostico (pode levar alguns minutos)...' } else { 'O diagnostico ja esta rodando.' }) }
        }
        'abrirPastaDiag' {
            New-Item -ItemType Directory -Path $script:PastaDiag -Force | Out-Null
            Start-Process explorer.exe $script:PastaDiag
            return @{ ok = $true; msg = '' }
        }
        'reiniciar' {
            $ok = Invoke-Notebook -Chave 'reiniciar' -Codigo $RemReiniciar -Fim {
                param($r, $e) if ($e) { Add-Aviso "Reiniciar: $e" 'erro' } else { Add-Aviso 'Notebook reiniciando. O indicador fica vermelho ate ele voltar.' 'ok' } }
            return @{ ok = [bool]$ok; msg = 'Pedindo o reinicio...' }
        }
        'desligarRede' {
            $ok = Invoke-Notebook -Chave 'desligarRede' -Codigo $RemDesligarRede -Fim {
                param($r, $e) if ($e) { Add-Aviso "Desligar rede de teste: $e" 'erro' } else { Add-Aviso 'Rede de teste sendo desligada no notebook. A conexao vai cair.' 'ok' } }
            return @{ ok = [bool]$ok; msg = 'Desligando a rede de teste...' }
        }
        'selecionar' {
            $ip = [string]$p.ip
            if ($ip -notmatch '^192\.168\.50\.\d{1,3}$') { return @{ ok = $false; msg = 'IP invalido.' } }
            $script:AlvoFixo = $true
            if ($ip -ne $script:S.Alvo) { Reset-Alvo $ip }
            return @{ ok = $true; msg = "Acompanhando $ip." }
        }
        'lerConfig' { return @{ ok = $true; msg = ''; config = (Get-ConfigLote) } }
        'salvarConfig' { return (Save-ConfigLote $p) }
        'atualizarKit' {
            $ok = Sync-Kit
            return @{ ok = [bool]$ok; msg = $(if ($ok) { 'Buscando o kit mais novo no GitHub...' } else { 'O kit ja esta sendo atualizado.' }) }
        }
        'atualizarPendrives' { Update-Pendrives; return @{ ok = $true; msg = '' } }
        'montarPendrive' {
            $u = [string]$p.unidade; $modo = $(if ($p.modo -eq 'teste') { 'teste' } else { 'oficial' })
            if (-not (@($script:S.Pendrives) | Where-Object { $_.unidade -eq $u })) { return @{ ok = $false; msg = 'Esse pendrive nao esta na lista. Plugue e atualize.' } }
            if ($script:S.Ocupado['montar'] -or $script:S.Ocupado['kit']) { return @{ ok = $false; msg = 'Ja existe um pendrive sendo montado.' } }
            $script:MontarPedido = @{ u = $u; modo = $modo }
            $script:S.Ocupado['montar'] = $true
            # 1) kit mais novo do GitHub  2) instaladores mais novos  3) copia
            $ok = Sync-Kit -Depois {
                $pd = $script:MontarPedido; $script:S.Ocupado['montar'] = $false
                $inst = @(Find-Instaladores)
                $ok2 = Start-Tarefa -Chave 'montar' -Trabalho $script:TrabMontar -Argumentos @($script:S.Kit, $inst, $script:PastaConfig, $pd.u, $pd.modo, $script:Versao) -Fim {
                    param($r, $e)
                    Update-Pendrives
                    if ($e) { Add-Aviso "Montar pendrive: $e" 'erro' } else { Add-Aviso "Pendrive pronto: $($r[-1])." 'ok' }
                }
                if (-not $ok2) { Add-Aviso 'Nao consegui iniciar a montagem.' 'erro' }
            }
            if (-not $ok) { $script:S.Ocupado['montar'] = $false; return @{ ok = $false; msg = 'O kit esta sendo atualizado, tente de novo em instantes.' } }
            return @{ ok = $true; msg = "Buscando o kit mais novo e montando o pendrive $u ($modo)..." }
        }        'enviarConfig' {
            $m = Test-Pronto; if ($m) { return @{ ok = $false; msg = $m } }
            $arq = Join-Path $script:PastaConfig 'config-local.json'
            if (-not (Test-Path $arq)) { return @{ ok = $false; msg = 'Ainda nao existe config-local.json: salve a configuracao primeiro.' } }
            return (Send-Itens @(@{ Local = $arq; Sub = '' }) ([string]$p.destino))
        }
        default { return @{ ok = $false; msg = "Acao desconhecida: $acao" } }
    }
}

# ---------------------------------------------------------------------
# Servidor local
# ---------------------------------------------------------------------
$script:Token = -join ((1..32) | ForEach-Object { '{0:x}' -f (Get-Random -Maximum 16) })
$script:Listener = $null
foreach ($tent in 1..20) {
    $porta = Get-Random -Minimum 47000 -Maximum 48999
    $l = New-Object Net.HttpListener
    $l.Prefixes.Add("http://127.0.0.1:$porta/")
    try { $l.Start(); $script:Listener = $l; $script:Porta = $porta; break } catch { $l.Close() }
}
if (-not $script:Listener) { [Windows.Forms.MessageBox]::Show('Nao consegui abrir o servidor local do Armagedon.', 'Armagedon') | Out-Null; exit 1 }

$script:Tipos = @{ '.html' = 'text/html; charset=utf-8'; '.css' = 'text/css; charset=utf-8'; '.js' = 'application/javascript; charset=utf-8'
                   '.svg' = 'image/svg+xml'; '.png' = 'image/png'; '.otf' = 'font/otf'; '.ico' = 'image/x-icon'; '.json' = 'application/json' }

function Send-Resposta($ctx, [int]$codigo, [byte[]]$corpo, [string]$tipo) {
    try {
        $ctx.Response.StatusCode = $codigo
        $ctx.Response.ContentType = $tipo
        $ctx.Response.Headers['Cache-Control'] = 'no-store'
        $ctx.Response.ContentLength64 = $corpo.Length
        $ctx.Response.OutputStream.Write($corpo, 0, $corpo.Length)
    } catch { } finally { try { $ctx.Response.Close() } catch { } }
}

function Send-Json($ctx, $obj, [int]$codigo = 200) {
    Send-Resposta $ctx $codigo ([Text.Encoding]::UTF8.GetBytes(($obj | ConvertTo-Json -Depth 6 -Compress))) 'application/json; charset=utf-8'
}

function Get-Estado($q) {
    $num = { param($v) $n = 0; [void][int]::TryParse([string]$v, [ref]$n); $n }
    $desdeLog = & $num $q['log']; $ger = & $num $q['ger']; $desdeAviso = & $num $q['aviso']
    if ($ger -ne $script:LogGeracao) { $desdeLog = 0 }
    $ini = [Math]::Max(0, $desdeLog - $script:LogBase)
    $novas = if ($ini -lt $script:Log.Count) { $script:Log.GetRange($ini, $script:Log.Count - $ini).ToArray() } else { @() }
    @{
        versao = $script:Versao
        conectado = $script:S.Conectado; info = $script:S.Info; pc = $script:S.Pc
        cred = $script:S.Cred; credArq = $script:S.CredArq; kit = $script:S.Kit; pastaDiag = $script:PastaDiag
        pastaConfig = $script:PastaConfig; kitInfo = $script:S.KitInfo; pendrives = @($script:S.Pendrives)
        alvo = $script:S.Alvo; maquinas = @($script:S.Maquinas); dhcp = $script:S.Dhcp
        etapa = $script:S.Etapa
        painel = @($script:S.Painel); painelEm = $script:S.PainelEm
        ocupado = @($script:S.Ocupado.Keys | Where-Object { $script:S.Ocupado[$_] })
        log = @{ ger = $script:LogGeracao; fim = $script:LogBase + $script:Log.Count; linhas = @($novas) }
        avisos = @($script:Avisos | Where-Object { $_.id -gt $desdeAviso })
    }
}

$script:UltimoPedido = $null
function Invoke-Pedido($ctx) {
    $req = $ctx.Request
    $caminho = $req.Url.AbsolutePath
    if ($caminho -like '/api/*') {
        # Codigo aleatorio: nenhuma pagina da internet consegue mandar comandos
        if ($req.Headers['X-Armagedon'] -ne $script:Token) { Send-Json $ctx @{ ok = $false; msg = 'negado' } 403; return }
        $script:UltimoPedido = Get-Date
        switch ($caminho) {
            '/api/estado' { Send-Json $ctx (Get-Estado $req.QueryString); return }
            '/api/acao' {
                $sr = New-Object IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8); $corpo = $sr.ReadToEnd(); $sr.Close()
                $p = try { $corpo | ConvertFrom-Json } catch { $null }
                if (-not $p) { Send-Json $ctx @{ ok = $false; msg = 'pedido invalido' } 400; return }
                $r = try { Invoke-Acao $p } catch { @{ ok = $false; msg = $_.Exception.Message } }
                if ($r.msg) { Add-Aviso $r.msg $(if ($r.ok) { 'info' } else { 'warn' }) }
                Send-Json $ctx $r; return
            }
            '/api/sair' { Send-Json $ctx @{ ok = $true }; $script:Rodando = $false; return }
        }
        Send-Json $ctx @{ ok = $false; msg = 'nao existe' } 404; return
    }
    if ($caminho -eq '/') { $caminho = '/index.html' }
    $rel = [Uri]::UnescapeDataString($caminho.TrimStart('/')) -replace '/', '\'
    $arq = [IO.Path]::GetFullPath((Join-Path $script:PastaUi $rel))
    if (-not $arq.StartsWith($script:PastaUi, [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $arq -PathType Leaf)) {
        Send-Resposta $ctx 404 ([Text.Encoding]::UTF8.GetBytes('nao encontrado')) 'text/plain'; return
    }
    $tipo = $script:Tipos[[IO.Path]::GetExtension($arq).ToLower()]; if (-not $tipo) { $tipo = 'application/octet-stream' }
    Send-Resposta $ctx 200 ([IO.File]::ReadAllBytes($arq)) $tipo
}

# ---------------------------------------------------------------------
# Janela
# ---------------------------------------------------------------------
$url = "http://127.0.0.1:$($script:Porta)/#$($script:Token)"
function Open-Janela {
    $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($edge) {
        $perfil = Join-Path $script:PastaCfg 'janela'
        Start-Process $edge -ArgumentList @("--app=$url", "--user-data-dir=`"$perfil`"", '--window-size=1440,900', '--no-first-run', '--no-default-browser-check', '--disable-features=Translate')
    } else { Start-Process $url }
}

# ---------------------------------------------------------------------
# Laco principal
# ---------------------------------------------------------------------
Initialize-Cfg
[void](Sync-Kit)   # ja abre com o kit mais novo do GitHub
Update-EstadoPc
Import-Leases
Update-Dhcp
Add-Aviso "Armagedon $($script:Versao) iniciado." 'info'
if (-not $script:S.Pc.ok) { Add-Aviso ('Este PC precisa ser configurado (' + ($script:S.Pc.falta -join ', ') + '): use "Configurar este PC".') 'warn' }
if (-not $script:S.Cred) { Add-Aviso 'Sem a senha de teste: escolha o rede-teste.json na aba Ajustes.' 'erro' }
if (-not $SemJanela) { Open-Janela } else { Write-Host "Armagedon em $url" }

$script:Rodando = $true
$inicio = Get-Date
$relPorta = [Diagnostics.Stopwatch]::StartNew(); $relPc = [Diagnostics.Stopwatch]::StartNew()
$espera = $script:Listener.GetContextAsync()
while ($script:Rodando) {
    if ($espera.Wait(150)) {
        $ctx = $espera.Result
        try { Invoke-Pedido $ctx } catch { try { Send-Json $ctx @{ ok = $false; msg = "erro interno: $($_.Exception.Message)" } 500 } catch { } }
        $espera = $script:Listener.GetContextAsync()
    }
    Complete-Tarefas
    if ($relPorta.Elapsed.TotalSeconds -ge 3) {
        $relPorta.Restart()
        $ips = @(@([ArmDhcp]::Lista() | ForEach-Object { $_.Ip }) + $script:IpFixoAntigo + $(if ($script:S.Alvo) { $script:S.Alvo }) | Select-Object -Unique)
        [void](Start-Tarefa -Chave 'porta' -Trabalho $script:TrabSondar -Argumentos @(, $ips) -Fim { param($r, $e) Update-Maquinas @($r | ForEach-Object { [string]$_ }) })
        if ($script:S.Conectado) { Update-Log }
    }
    if ($relPc.Elapsed.TotalSeconds -ge 15) { $relPc.Restart(); Update-EstadoPc; Update-Pendrives; Update-Dhcp }
    # A janela pergunta o estado a cada ~1 s. Sem perguntas = janela fechada.
    if (-not $SemJanela) {
        if ($script:UltimoPedido) { if (((Get-Date) - $script:UltimoPedido).TotalSeconds -gt 20) { $script:Rodando = $false } }
        elseif (((Get-Date) - $inicio).TotalSeconds -gt 90) { $script:Rodando = $false }
    }
}
try { $script:Listener.Stop(); $script:Listener.Close() } catch { }
Save-Leases; [ArmDhcp]::Parar()
try { $script:Pool.Close() } catch { }
