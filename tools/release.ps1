# Publica uma versão da Stephanie no GitHub.
#
# Uso (na pasta do projeto):
#   powershell -ExecutionPolicy Bypass -File tools\release.ps1
#
# O que faz:
#   1. Lê a versão do pubspec.yaml e as notas dela em lib/services/updates.dart.
#   2. Roda os testes e compila o app para Windows (release).
#   3. Gera dist\Stephanie-windows-x64.zip.
#   4. Cria a release vX.Y.Z no GitHub com o zip anexado (precisa do gh logado).
#
# O app instalado em outros computadores encontra essa release em
# Configurações > Versão > Verificar atualizações e se atualiza sozinho.

# 'Continue': no PowerShell 5.1, qualquer linha em stderr de um programa (gh,
# flutter) viraria erro fatal. As falhas são checadas pelo $LASTEXITCODE.
$ErrorActionPreference = 'Continue'
Set-Location (Split-Path $PSScriptRoot -Parent)

$version = (Select-String -Path pubspec.yaml -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value
$tag = "v$version"
Write-Host "Versão: $tag"

# Notas: o texto da versão no histórico do app.
$updates = Get-Content lib\services\updates.dart -Raw -Encoding UTF8
$m = [regex]::Match($updates, "'" + [regex]::Escape($version) + "',\s*((?:'(?:[^'\\]|\\.)*'\s*)+)\)")
$notes = if ($m.Success) { ([regex]::Matches($m.Groups[1].Value, "'((?:[^'\\]|\\.)*)'") | ForEach-Object { $_.Groups[1].Value }) -join '' } else { "Stephanie $tag" }

$gh = 'C:\Program Files\GitHub CLI\gh.exe'
if (-not (Test-Path $gh)) { $gh = 'gh' }
& $gh release view $tag *> $null
if ($LASTEXITCODE -eq 0) { throw "A release $tag já existe. Aumente a versão no pubspec.yaml." }

Write-Host 'Rodando os testes…'
flutter test
if ($LASTEXITCODE -ne 0) { throw 'Os testes falharam: nada foi publicado.' }

Write-Host 'Compilando…'
flutter build windows --release
if ($LASTEXITCODE -ne 0) { throw 'A compilação falhou.' }

New-Item -ItemType Directory -Force dist | Out-Null
$zip = 'dist\Stephanie-windows-x64.zip'
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path 'build\windows\x64\runner\Release\*' -DestinationPath $zip -ErrorAction Stop
Write-Host ("Pacote: {0} ({1:N1} MB)" -f $zip, ((Get-Item $zip).Length / 1MB))

$body = @"
$notes

**Como instalar:** baixe ``Stephanie-windows-x64.zip``, extraia numa pasta e abra ``stephanie.exe``.
Quem já usa a Stephanie pode atualizar em Configurações > Versão > Verificar atualizações.
"@
# Notas por arquivo: o PowerShell 5.1 quebra aspas em argumentos de programas.
$notesFile = Join-Path $env:TEMP "stephanie-release-notes.md"
[IO.File]::WriteAllText($notesFile, $body, (New-Object Text.UTF8Encoding $false))
& $gh release create $tag $zip --title "Stephanie $tag" --notes-file $notesFile
if ($LASTEXITCODE -ne 0) { throw 'O GitHub recusou a release.' }
Write-Host "Publicada: $tag"
