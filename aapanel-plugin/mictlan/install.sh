#!/bin/bash
# Lo ejecuta aaPanel al importar, actualizar o desinstalar el plugin.
#   install    instala o repara mictlan; se puede repetir sin perder nada
#   retarget   apunta mictlan a este aaPanel
#   uninstall  deja el servidor como estaba antes del plugin
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

here=$(cd "$(dirname "$0")" && pwd)
panel=/www/server/panel
bin=/usr/local/bin/mictlan
service=mictlan
unit=/etc/systemd/system/$service.service
state=/var/lib/mictlan
# Existe solo si mictlan lo puso el plugin. Si ya estaba, desinstalar el
# plugin no debe llevarse una instalación que no es suya.
owned=$here/instalado-por-mictlan
errors=$here/error.log

. "$here/dist/migrar.sh"

fail() { migrate_undo; echo "$1" | tee "$errors" >&2; exit 1; }

panel_url() {
  local port scheme=http
  port=$(tr -dc 0-9 < "$panel/data/port.pl" 2>/dev/null)
  [ -f "$panel/data/ssl.pl" ] && scheme=https
  echo "$scheme://127.0.0.1:${port:-7800}"
}

need_systemd() {
  [ "$(id -u)" = 0 ] || fail "El plugin necesita permisos de root."
  [ -d /run/systemd/system ] || fail "Este servidor no usa systemd, y Mictlan lo necesita para seguir funcionando cuando el panel se cae."
}

restart_service() {
  systemctl daemon-reload
  systemctl enable "$service" >/dev/null 2>&1
  systemctl restart "$service"
  # Con Restart=always, un fallo al arrancar tarda un momento en notarse.
  sleep 2
  systemctl is-active --quiet "$service" && return
  fail "Mictlan no arrancó: $(journalctl -u "$service" -n 4 --no-pager -o cat 2>/dev/null)"
}

set_target() {
  if grep -Eq '^ExecStart=.* -{1,2}target[ =]' "$unit"; then
    sed -Ei "/^ExecStart=/s#( -{1,2}target[ =])[^ ]+#\1$1#" "$unit"
  else
    sed -Ei "/^ExecStart=/s#\$# -target $1#" "$unit"
  fi
}

api() {
  local python=$panel/pyenv/bin/python3
  [ -x "$python" ] || python=python3
  "$python" "$here/api.py" "$1" "$panel/config/api.json" "$state"
}

install_plugin() {
  rm -f "$errors"
  need_systemd
  local arch have new
  case $(uname -m) in
    x86_64) arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) fail "Procesador no compatible: $(uname -m)" ;;
  esac
  new=$(cat "$here/dist/version") || fail "El paquete está incompleto: impórtalo de nuevo."
  migrate_start || fail "No se pudo copiar la instalación anterior de tezca-link; sigue funcionando."
  # Antes de tocar nada: una instalación a medias también es nuestra.
  [ -e "$unit" ] || [ -e "$bin" ] || touch "$owned"

  # Las versiones anteriores a 1.4.0 no conocen "version".
  have=$("$bin" version 2>/dev/null) || have=0
  if [ "$have" != "$new" ] && [ "$(printf '%s\n' "$have" "$new" | sort -V | tail -1)" = "$new" ]; then
    install -m755 "$here/dist/mictlan-linux-$arch" "$bin" || fail "No se pudo copiar Mictlan a $bin."
  fi
  if [ ! -e "$unit" ]; then
    install -m644 "$here/dist/$service.service" "$unit" || fail "No se pudo crear el servicio."
    set_target "$(panel_url)"
  elif [ -e "$owned" ]; then
    set_target "$(panel_url)" # el puerto del panel pudo cambiar
  fi
  restart_service
  migrate_done
  # Si Mictlan ya podía usar la API, que entre desde su propia dirección.
  api allow ||
    echo "Mictlan sigue entrando al panel como 127.0.0.1."
  # aaPanel copia encima sin borrar los archivos de la versión anterior.
  rm -f "$here"/dist/tezca-link-*
  echo "Listo."
}

uninstall_plugin() {
  rm -f "$panel/BTPanel/static/img/soft_ico/ico-mictlan.png"
  [ -e "$owned" ] || { echo "Mictlan ya estaba instalado antes del plugin: se queda."; return; }
  systemctl disable --now "$service" >/dev/null 2>&1
  api drop 2>/dev/null
  rm -f "$unit" "$bin"
  # Lo que quede de tezca-link si una actualización no pudo terminar.
  systemctl disable --now tezca-link-agent >/dev/null 2>&1
  rm -f "$old_unit" /usr/local/bin/tezca-link
  rm -rf /var/lib/tezca-link
  systemctl daemon-reload >/dev/null 2>&1
  systemctl reset-failed "$service" >/dev/null 2>&1
  rm -rf "$state"
  echo "Listo."
}

case ${1:-} in
  install|update) install_plugin ;;
  retarget)
    rm -f "$errors"
    need_systemd
    [ -e "$unit" ] || fail "Mictlan no está instalado."
    set_target "$(panel_url)"
    restart_service ;;
  uninstall) uninstall_plugin ;;
  *) echo "uso: install.sh install|retarget|uninstall" >&2; exit 2 ;;
esac
