# Instala o Armagedon para o usuario atual (sem administrador):
#   copia o app para %LOCALAPPDATA%\Programs\Armagedon e cria os atalhos
#   na area de trabalho e no menu Iniciar, com o icone da Global LED.
$ErrorActionPreference = 'Stop'
$origem  = $PSScriptRoot
$destino = Join-Path $env:LOCALAPPDATA 'Programs\Armagedon'

Write-Host ''
Write-Host '  ARMAGEDON - central de testes Global LED' -ForegroundColor DarkYellow
Write-Host ''

# Fecha uma copia aberta, para poder substituir os arquivos
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like "*$destino*Armagedon.ps1*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

New-Item -ItemType Directory -Path $destino -Force | Out-Null
foreach ($item in 'Armagedon.ps1','remoto.ps1','dhcp.ps1','pc-de-testes.ps1','Armagedon.vbs','Armagedon.ico','ui') {
    $src = Join-Path $origem $item
    if (-not (Test-Path $src)) { Write-Host "  Falta $item no pacote." -ForegroundColor Red; exit 1 }
    Copy-Item $src $destino -Recurse -Force
}
# Arquivos baixados da internet vem "bloqueados" pelo Windows
Get-ChildItem $destino -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
Write-Host "  App copiado para $destino" -ForegroundColor Green

$sh = New-Object -ComObject WScript.Shell
function New-Atalho([string]$arq) {
    $a = $sh.CreateShortcut($arq)
    $a.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
    $a.Arguments = "`"$(Join-Path $destino 'Armagedon.vbs')`""
    $a.WorkingDirectory = $destino
    $a.IconLocation = (Join-Path $destino 'Armagedon.ico') + ',0'
    $a.Description = 'Armagedon - central de testes Global LED'
    $a.Save()
}
New-Atalho (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Armagedon.lnk')
New-Atalho (Join-Path ([Environment]::GetFolderPath('Programs')) 'Armagedon.lnk')
Write-Host '  Atalho "Armagedon" criado na area de trabalho e no menu Iniciar.' -ForegroundColor Green
Write-Host ''
Write-Host '  Kit e instaladores sao achados sozinhos (GitHub e Downloads).' -ForegroundColor Gray
Write-Host '  Na primeira vez, confira a aba Configuracoes (senhas nao vem no pacote).' -ForegroundColor Gray
Write-Host ''
Start-Process (Join-Path $env:WINDIR 'System32\wscript.exe') "`"$(Join-Path $destino 'Armagedon.vbs')`""
