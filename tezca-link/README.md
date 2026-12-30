# tezca-link

Acceso remoto propio para Tezcpanel: administra desde el teléfono un panel que
está detrás de un router, sin darle IP pública, dominio ni puertos abiertos.

    iPhone  ──►  punto de encuentro (relay)  ◄──  agente  ──►  panel local
       └──────────── TLS de extremo a extremo ──────┘
       └───────── directo si están en la misma red ─┘

- **agente**: corre junto al panel. Solo hace conexiones de salida.
- **relay**: corre en una máquina con IP pública (un VPS pequeño basta). Une las
  dos conexiones y transporta bytes que no puede leer ni alterar.

El relay es imprescindible: dos equipos detrás de routers distintos necesitan un
sitio público donde encontrarse. Hoy, fuera de casa todo el tráfico pasa por él;
la conexión directa entre redes (UDP hole punching) no está hecha.

## Seguridad

- El código de enlace lleva la huella SHA-256 del certificado del agente. La app
  exige ese certificado exacto, así que ni un relay malicioso puede suplantarlo.
- El código sirve una vez y vence en 10 minutos. Se canjea por una credencial
  propia de cada teléfono, que se puede revocar.
- Aun enlazado, hace falta la contraseña o la clave de API del panel.
- Solo agentes con `TEZCA_RELAY_KEY` pueden usar tu relay.
- El relay sí ve metadatos: direcciones IP, horarios y volumen de tráfico.
- TLS 1.3, ECDSA y HMAC de la biblioteca estándar de Go y de Dart; nada propio.
- Prototipo: probado en laboratorio, sin auditoría externa.

## Puesta en marcha

Crea una clave con `openssl rand -hex 32` y ponla en `/etc/tezca-link.env`
(permisos 600) en las dos máquinas: `TEZCA_RELAY_KEY=...`

En la máquina con IP pública, con el puerto TCP 7443 abierto:

    install -m755 dist/tezca-link-linux-amd64 /usr/local/bin/tezca-link
    cp systemd/tezca-link-relay.service /etc/systemd/system/
    systemctl enable --now tezca-link-relay

En el servidor del panel, tras poner tu relay y tu panel en el archivo .service:

    install -m755 dist/tezca-link-linux-amd64 /usr/local/bin/tezca-link
    cp systemd/tezca-link-agent.service /etc/systemd/system/
    systemctl enable --now tezca-link-agent
    tezca-link pair -relay IP_PUBLICA:7443

Teléfonos: `tezca-link devices` y `tezca-link devices -revoke ID`.
