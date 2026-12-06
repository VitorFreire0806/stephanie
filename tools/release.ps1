# Publica uma versão da Stephanie no GitHub.
#
# Uso (na pasta do projeto):
#   powershell -ExecutionPolicy Bypass -File tools\release.ps1            # testa, compila e publica
#   powershell -ExecutionPolicy Bypass -File tools\release.ps1 -DryRun    # só gera os pacotes em dist\
#
# O que faz:
#   1. Lê a versão do pubspec.yaml e as notas dela em lib/services/updates.dart.
#   2. Roda os testes (sem os testes "live", que baixam coisas) e compila para Windows.
#   3. Assina o stephanie.exe, se houver certificado (veja "Assinatura" abaixo).
#   4. Gera dist\Stephanie-windows-x64.zip (usado pela atualização automática) e
#      dist\Stephanie-Setup-x64.exe (instalador, com o Inno Setup 6).
#   5. Cria a release vX.Y.Z no GitHub com os dois arquivos (precisa do gh logado).
#
# Assinatura (tira o aviso "Editor desconhecido" do Windows):
#   defina STEPHANIE_SIGN_PFX (caminho do certificado .pfx de assinatura de código)
#   e STEPHANIE_SIGN_PASSWORD. Precisa do signtool (Windows SDK). Sem isso, os
#   arquivos saem sem assinatura e o script avisa.

param([switch]$DryRun)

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
# Notas completas (em inglês, português e espanhol) em docs\releases\<tag>.md, se houver.
$notesDoc = Join-Path 'docs\releases' "$tag.md"
$notes = if (Test-Path $notesDoc) { [IO.File]::ReadAllText((Resolve-Path $notesDoc)) } elseif ($m.Success) { ([regex]::Matches($m.Groups[1].Value, "'((?:[^'\\]|\\.)*)'") | ForEach-Object { $_.Groups[1].Value }) -join '' } else { "Stephanie $tag" }

$gh = 'C:\Program Files\GitHub CLI\gh.exe'
if (-not (Test-Path $gh)) { $gh = 'gh' }
if (-not $DryRun) {
  & $gh release view $tag *> $null
  if ($LASTEXITCODE -eq 0) { throw "A release $tag já existe. Aumente a versão no pubspec.yaml." }
}

Write-Host 'Rodando os testes…'
flutter test --exclude-tags live
if ($LASTEXITCODE -ne 0) { throw 'Os testes falharam: nada foi publicado.' }

Write-Host 'Compilando…'
flutter build windows --release
if ($LASTEXITCODE -ne 0) { throw 'A compilação falhou.' }

# ---- Assinatura (opcional)
function Find-SignTool {
  $cmd = Get-Command signtool.exe -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $kits = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
  if (Test-Path $kits) {
    return Get-ChildItem $kits -Recurse -Filter signtool.exe -ErrorAction SilentlyContinue |
      Where-Object { $_.FullName -match '\\x64\\' } | Sort-Object FullName -Descending |
      Select-Object -First 1 -ExpandProperty FullName
  }
}
$signtool = Find-SignTool
$canSign = $env:STEPHANIE_SIGN_PFX -and (Test-Path $env:STEPHANIE_SIGN_PFX) -and $signtool
function Sign-File($path) {
  if (-not $canSign) { return }
  & $signtool sign /f $env:STEPHANIE_SIGN_PFX /p $env:STEPHANIE_SIGN_PASSWORD /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 $path
  if ($LASTEXITCODE -ne 0) { throw "Não consegui assinar $path." }
  Write-Host "Assinado: $path"
}
if ($canSign) {
  Sign-File 'build\windows\x64\runner\Release\stephanie.exe'
} else {
  Write-Warning 'Sem certificado de assinatura (STEPHANIE_SIGN_PFX): o Windows vai mostrar "Editor desconhecido".'
}

# ---- Pacotes
New-Item -ItemType Directory -Force dist | Out-Null
$zip = 'dist\Stephanie-windows-x64.zip'
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path 'build\windows\x64\runner\Release\*' -DestinationPath $zip -ErrorAction Stop
Write-Host ("Pacote: {0} ({1:N1} MB)" -f $zip, ((Get-Item $zip).Length / 1MB))

$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
          "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
          "$env:ProgramFiles\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
$setup = 'dist\Stephanie-Setup-x64.exe'
$assets = @($zip)
if ($iscc) {
  & $iscc /Q "/DAppVersion=$version" installer\stephanie.iss
  if ($LASTEXITCODE -ne 0) { throw 'O Inno Setup não gerou o instalador.' }
  Sign-File $setup
  Write-Host ("Instalador: {0} ({1:N1} MB)" -f $setup, ((Get-Item $setup).Length / 1MB))
  $assets += $setup
} else {
  Write-Warning 'Inno Setup não encontrado (winget install JRSoftware.InnoSetup): sem instalador .exe.'
}

if ($DryRun) {
  Write-Host 'DryRun: pacotes gerados em dist\, nada foi publicado.'
  return
}

$install = if ($assets -contains $setup) {
  @"
- 🇬🇧 **Install:** download ``Stephanie-Setup-x64.exe`` and open it. No administrator needed.
- 🇧🇷 **Como instalar:** baixe ``Stephanie-Setup-x64.exe`` e abra. Não precisa de administrador.
- 🇪🇸 **Cómo instalar:** descarga ``Stephanie-Setup-x64.exe`` y ábrelo. No necesita administrador.
"@
} else {
  @"
- 🇬🇧 **Install:** download ``Stephanie-windows-x64.zip``, extract it and open ``stephanie.exe``.
- 🇧🇷 **Como instalar:** baixe ``Stephanie-windows-x64.zip``, extraia numa pasta e abra ``stephanie.exe``.
- 🇪🇸 **Cómo instalar:** descarga ``Stephanie-windows-x64.zip``, extráelo y abre ``stephanie.exe``.
"@
}
$linux = @"
- 🐧 **Linux:** ``Stephanie-linux-x64.tar.gz`` (attached by GitHub Actions a few minutes after this release · anexado pelo GitHub em alguns minutos · adjuntado por GitHub en unos minutos): ``tar -xzf Stephanie-linux-x64.tar.gz && bash stephanie/install.sh``
"@
$body = @"
$notes

---

$install
$linux
- 🇬🇧 Already using Stephanie? Click **Update** next to her name, or go to Settings > Updates.
- 🇧🇷 Já usa a Stephanie? Clique em **Atualização** ao lado do nome dela, ou vá em Configurações > Atualizações.
- 🇪🇸 ¿Ya usas Stephanie? Haz clic en **Actualización** junto a su nombre, o ve a Configuración > Actualizaciones.
"@
# Notas por arquivo: o PowerShell 5.1 quebra aspas em argumentos de programas.
$notesFile = Join-Path $env:TEMP "stephanie-release-notes.md"
[IO.File]::WriteAllText($notesFile, $body, (New-Object Text.UTF8Encoding $false))
& $gh release create $tag @assets --title "Stephanie $tag" --notes-file $notesFile
if ($LASTEXITCODE -ne 0) { throw 'O GitHub recusou a release.' }
Write-Host "Publicada: $tag"
