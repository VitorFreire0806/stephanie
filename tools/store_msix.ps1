# Gera o pacote da Microsoft Store: dist\Stephanie-Store.msix
#
# Os três dados abaixo vêm do Partner Center, em Gerenciamento de produtos >
# Identidade do produto, depois de reservar o nome "Stephanie":
#   powershell -ExecutionPolicy Bypass -File tools\store_msix.ps1 `
#     -IdentityName "TechLabDevelopment.Stephanie" `
#     -Publisher "CN=XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX" `
#     -PublisherName "Tech Lab Development"
#
# A versão da loja é compilada com STEPHANIE_STORE=true: ela não baixa nem
# instala atualizações sozinha (quem atualiza é a Store). Não precisa de
# certificado: a própria Microsoft assina o pacote quando ele é aprovado.
param(
  [Parameter(Mandatory)] [string]$IdentityName,
  [Parameter(Mandatory)] [string]$Publisher,
  [Parameter(Mandatory)] [string]$PublisherName
)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

$version = ([regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')).Groups[1].Value
Write-Host "Stephanie $version para a Microsoft Store"

Get-Process stephanie -ErrorAction SilentlyContinue | Stop-Process -Force
flutter build windows --release --dart-define=STEPHANIE_STORE=true
if ($LASTEXITCODE -ne 0) { throw 'A compilação falhou.' }

# O msix prepara o manifesto e os ícones; quem empacota é o makeappx do Windows
# SDK (o que vem junto com o pacote msix não roda em todo Windows).
dart run msix:build --store --version "$version.0" `
  --identity-name $IdentityName --publisher $Publisher --publisher-display-name $PublisherName
if ($LASTEXITCODE -ne 0) { throw 'O msix não conseguiu preparar os arquivos.' }
$makeappx = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Recurse -Filter makeappx.exe -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -match '\\x64\\' } | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
if (-not $makeappx) { throw 'Instale o Windows SDK (ele traz o makeappx.exe).' }
New-Item -ItemType Directory -Force dist | Out-Null
& $makeappx pack /o /d 'build\windows\x64\runner\Release' /p 'dist\Stephanie-Store.msix' | Select-Object -Last 2
if ($LASTEXITCODE -ne 0) { throw 'O makeappx recusou o pacote.' }

# Limpa o que o msix deixou na pasta do programa e volta a compilação normal
# (com atualização própria), para o zip do GitHub e o uso no dia a dia.
$rel = 'build\windows\x64\runner\Release'
Remove-Item "$rel\AppxManifest.xml", "$rel\resources*.pri" -ErrorAction SilentlyContinue
Remove-Item "$rel\Images" -Recurse -ErrorAction SilentlyContinue
flutter build windows --release | Select-Object -Last 1
Write-Host 'Pronto: dist\Stephanie-Store.msix (envie em Partner Center > Pacotes).'
