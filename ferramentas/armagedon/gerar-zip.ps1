# Gera public\downloads\Armagedon.zip (o pacote para baixar e instalar).
# Uso: powershell -ExecutionPolicy Bypass -File ferramentas\armagedon\gerar-zip.ps1
$ErrorActionPreference = 'Stop'
$app  = $PSScriptRoot
$raiz = Split-Path -Parent (Split-Path -Parent $app)
$tmp  = Join-Path $env:TEMP ('armagedon-zip-' + [guid]::NewGuid().ToString('N'))
$pac  = Join-Path $tmp 'Armagedon'
New-Item -ItemType Directory -Path $pac -Force | Out-Null
foreach ($i in 'Armagedon.ps1','remoto.ps1','dhcp.ps1','Armagedon.vbs','Armagedon.ico','INSTALAR.cmd','instalar.ps1','ui') { Copy-Item (Join-Path $app $i) $pac -Recurse }
Copy-Item (Join-Path $raiz 'ferramentas\pc-de-testes.ps1') $pac
# Nunca: senhas
Get-ChildItem $pac -Recurse -Include 'rede-teste.json','config-local.json' | Remove-Item -Force
$zip = Join-Path $raiz 'public\downloads\Armagedon.zip'
Remove-Item $zip -Force -ErrorAction SilentlyContinue
Compress-Archive -Path $pac -DestinationPath $zip
Remove-Item $tmp -Recurse -Force
Write-Host "Gerado: $zip ($([Math]::Round((Get-Item $zip).Length / 1KB)) KB)"
