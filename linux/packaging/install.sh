#!/bin/bash
# Instala a Stephanie só para o seu usuário (não precisa de sudo).
#   bash install.sh             instala ou atualiza
#   bash install.sh --remover   desinstala (as suas configurações ficam em ~/.config)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/.local/share/stephanie"
APPS="$HOME/.local/share/applications"
ICONS="$HOME/.local/share/icons/hicolor/256x256/apps"

if [ "$1" = "--remover" ] || [ "$1" = "--uninstall" ]; then
  rm -rf "$DEST" "$APPS/dev.techlab.stephanie.desktop" "$ICONS/stephanie.png"
  echo "Stephanie removida."
  exit 0
fi

mkdir -p "$DEST" "$APPS" "$ICONS"
# Copia o app (tudo menos os arquivos de instalação).
cp -r "$HERE/stephanie" "$HERE/lib" "$HERE/data" "$DEST/"
cp "$HERE/install.sh" "$DEST/install.sh"   # para remover depois: bash ~/.local/share/stephanie/install.sh --remover
cp "$HERE/stephanie.png" "$ICONS/stephanie.png"
sed "s|@STEPHANIE_DIR@|$DEST|" "$HERE/dev.techlab.stephanie.desktop" > "$APPS/dev.techlab.stephanie.desktop"
chmod +x "$DEST/stephanie" "$APPS/dev.techlab.stephanie.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database "$APPS" >/dev/null 2>&1 || true

echo "Stephanie instalada em $DEST"
echo "Abra pelo menu de aplicativos ou rode: $DEST/stephanie"
echo
echo "Opcionais (voz, PDF, vídeo, chaves, microfone, letras japonesas/chinesas):"
echo "  sudo apt install espeak-ng poppler-utils ffmpeg libsecret-tools alsa-utils fonts-noto-cjk"
