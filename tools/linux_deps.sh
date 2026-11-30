#!/bin/bash
# Instala o que é preciso para compilar e testar a Stephanie no Linux (Ubuntu/Debian).
# Uso: bash tools/linux_deps.sh   (pede a senha do sudo)
set -e
sudo apt-get update
# Para compilar
sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev
# Usados pela Stephanie em tempo de execução (todos opcionais)
sudo apt-get install -y espeak-ng ffmpeg poppler-utils libsecret-tools alsa-utils fonts-noto-cjk
echo
echo "Pronto: dependências da Stephanie instaladas."
