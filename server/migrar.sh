# Pasa a Mictlan una instalación de tezca-link, su nombre hasta la 1.5, sin perder
# la identidad, los teléfonos ni los ajustes. Lo usan instalar.sh y el plugin.
# Trabaja sobre una copia: lo anterior se borra cuando lo nuevo ya funciona.
old_unit=/etc/systemd/system/tezca-link-agent.service
new_unit=/etc/systemd/system/mictlan.service
migrating=

migrate_start() {
  [ -e "$old_unit" ] && [ ! -e "$new_unit" ] || return 0
  migrating=1
  # Cualquier salida antes de migrate_done deja funcionando lo anterior.
  trap migrate_undo EXIT
  trap 'exit 1' HUP INT TERM
  systemctl stop tezca-link-agent
  mkdir -p /var/lib/mictlan && chmod 700 /var/lib/mictlan &&
    cp -a /var/lib/tezca-link/. /var/lib/mictlan/ &&
    sed -e 's#/usr/local/bin/tezca-link #/usr/local/bin/mictlan #' \
      -e 's#/var/lib/tezca-link#/var/lib/mictlan#g' \
      -e 's#^StateDirectory=tezca-link$#StateDirectory=mictlan#' \
      -e 's#^Description=.*#Description=mictlan, agente#' "$old_unit" > "$new_unit" && return 0
  migrate_undo
  return 1
}

migrate_undo() {
  [ -n "$migrating" ] || return 0
  migrating=
  systemctl disable --now mictlan >/dev/null 2>&1
  rm -f "$new_unit"
  systemctl daemon-reload
  systemctl start tezca-link-agent
}

migrate_done() {
  [ -n "$migrating" ] || return 0
  migrating=
  systemctl disable tezca-link-agent >/dev/null 2>&1
  rm -f "$old_unit" /usr/local/bin/tezca-link
  rm -rf /var/lib/tezca-link
  systemctl daemon-reload
}
