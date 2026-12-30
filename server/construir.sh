#!/bin/sh
# Arma mictlan-servidor-VERSION.zip, para instalar sin el plugin. Necesita Go.
# Uso: sh construir.sh [carpeta de salida]
set -eu
cd "$(dirname "$0")"
out=$(mkdir -p "${1:-dist}" && cd "${1:-dist}" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
p=$tmp/mictlan-servidor
mkdir -p "$p/dist"
for arch in amd64 arm64; do
  CGO_ENABLED=0 GOOS=linux GOARCH=$arch go build -trimpath -ldflags='-s -w' -o "$p/dist/mictlan-linux-$arch" .
done
cp -R systemd instalar.sh migrar.sh README.md ../LICENSE ../NOTICE ../THIRD_PARTY_LICENSES.txt "$p/"
zip=$out/mictlan-servidor-$(sed -n 's/^const version = "\(.*\)"$/\1/p' main.go).zip
rm -f "$zip"
(cd "$tmp" && zip -qr "$zip" mictlan-servidor)
echo "$zip"
