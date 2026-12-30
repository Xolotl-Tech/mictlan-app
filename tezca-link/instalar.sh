#!/bin/sh
# Instala tezca-link junto al panel. Uso: sudo sh instalar.sh DIRECCION_LOCAL_DEL_PANEL
#   Tezcapanel: sudo sh instalar.sh http://127.0.0.1:8080
#   aaPanel:    sudo sh instalar.sh https://127.0.0.1:PUERTO
set -eu
target=${1:-}
printf '%s' "$target" | grep -Eq '^https?://[A-Za-z0-9.-]+(:[0-9]+)?$' || {
  echo "Falta la dirección local del panel, sin ruta al final. Ejemplo: http://127.0.0.1:8080" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "Ejecútalo con sudo." >&2; exit 1; }
case $(uname -m) in
  x86_64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;;
  *) echo "Procesador no compatible: $(uname -m)" >&2; exit 1 ;;
esac
cd "$(dirname "$0")"
install -m755 "dist/tezca-link-linux-$arch" /usr/local/bin/tezca-link
sed "s|http://127.0.0.1:8080|$target|" systemd/tezca-link-agent.service > /etc/systemd/system/tezca-link-agent.service
systemctl daemon-reload
systemctl enable tezca-link-agent
systemctl restart tezca-link-agent
sleep 1
systemctl is-active --quiet tezca-link-agent || { journalctl -u tezca-link-agent -n 20 --no-pager; exit 1; }
echo "Listo. tezca-link espera a cloudflared en http://127.0.0.1:7445"
