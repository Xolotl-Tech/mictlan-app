#!/bin/sh
# Arma mictlan-VERSION.zip, listo para importar en aaPanel. Necesita Go.
# Uso: sh construir.sh [carpeta de salida]
set -eu
cd "$(dirname "$0")"
out=$(mkdir -p "${1:-salida}" && cd "${1:-salida}" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -R mictlan "$tmp/"
p=$tmp/mictlan
rm -rf "$p/__pycache__"
mkdir "$p/dist"
for arch in amd64 arm64; do
  (cd ../server && CGO_ENABLED=0 GOOS=linux GOARCH=$arch go build -trimpath -ldflags='-s -w' -o "$p/dist/mictlan-linux-$arch" .)
done
sed -n 's/^const version = "\(.*\)"$/\1/p' ../server/main.go > "$p/dist/version"
[ -s "$p/dist/version" ]
cp ../server/systemd/mictlan.service ../server/migrar.sh "$p/dist/"
cp ../LICENSE ../NOTICE ../THIRD_PARTY_LICENSES.txt "$p/"
# aaPanel inserta index.html como un fragmento: la biblioteca del QR va dentro.
sed -i.bak -e '/\/\*QRCODE\*\//{r terceros/qrcode-generator-2.0.4.js
d
}' "$p/index.html" && rm "$p/index.html.bak"
version=$(sed -n 's/.*"versions": "\(.*\)".*/\1/p' "$p/info.json")
zip=$out/mictlan-$version.zip
rm -f "$zip"
(cd "$p" && zip -qr "$zip" .)
echo "$zip"
