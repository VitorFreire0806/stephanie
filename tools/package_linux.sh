#!/bin/bash
# Gera dist/Stephanie-linux-x64.tar.gz a partir de build/linux/x64/release/bundle.
# Rode depois de "flutter build linux --release". Usado também pelo GitHub Actions.
set -e
cd "$(dirname "$0")/.."
B=build/linux/x64/release/bundle
[ -x "$B/stephanie" ] || { echo "Compile antes: flutter build linux --release"; exit 1; }
rm -rf dist/stephanie && mkdir -p dist/stephanie
cp -r "$B/." dist/stephanie/
cp linux/packaging/install.sh linux/packaging/dev.techlab.stephanie.desktop linux/packaging/stephanie.png dist/stephanie/
cp LICENSE NOTICE dist/stephanie/ 2>/dev/null || true
chmod +x dist/stephanie/stephanie dist/stephanie/install.sh
tar -C dist -czf dist/Stephanie-linux-x64.tar.gz stephanie
rm -rf dist/stephanie
ls -lh dist/Stephanie-linux-x64.tar.gz
