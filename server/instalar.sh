#!/bin/sh
# Instala mictlan junto al panel. Uso: sudo sh instalar.sh DIRECCION_LOCAL_DEL_PANEL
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
. ./migrar.sh
migrate_start || { echo "No se pudo copiar la instalación anterior; sigue funcionando." >&2; exit 1; }
install -m755 "dist/mictlan-linux-$arch" /usr/local/bin/mictlan
sed "s|http://127.0.0.1:8080|$target|" systemd/mictlan.service > /etc/systemd/system/mictlan.service
systemctl daemon-reload
systemctl enable mictlan
systemctl restart mictlan
sleep 1
systemctl is-active --quiet mictlan || { journalctl -u mictlan -n 20 --no-pager; migrate_undo; exit 1; }
migrate_done
echo "Listo. Mictlan espera a cloudflared en http://127.0.0.1:7445"
