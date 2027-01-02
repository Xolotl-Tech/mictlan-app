# Mictlan en el servidor

Programa que corre junto al panel. Administra desde el teléfono un panel que
está en tu red local, sin IP pública, sin abrir puertos a
internet y sin VPS.

    iPhone  ──►  Cloudflare Tunnel  ──►  mictlan  ──►  panel local
       └────── TLS de extremo a extremo ─────┘
       └────── directo si están en la misma red ─┘

## Puesta en marcha

En aaPanel, lo más fácil es el [plugin Mictlan](../aapanel-plugin/README.md): no
hace falta terminal. Lo que sigue es la instalación a mano.

En el servidor del panel:

    sudo sh instalar.sh http://127.0.0.1:8080      # Tezcapanel
    sudo sh instalar.sh https://127.0.0.1:PUERTO   # aaPanel

En el túnel que ya tienes, **agrega** una ruta nueva, sin tocar las demás:

- Panel de Cloudflare: Networking > Tunnels > tu túnel > Routes > Add route >
  Published application. Hostname `panel.tudominio.com`, Service URL
  `http://127.0.0.1:7445`.
- O, si tu túnel usa `config.yml`, agrega antes de la regla final `http_status`:

      - hostname: panel.tudominio.com
        service: http://127.0.0.1:7445

  después `cloudflared tunnel route dns TU_TUNEL panel.tudominio.com` y reinicia
  cloudflared.

El nombre debe ser nuevo, no uno que ya uses. No le pongas Cloudflare Access: la
app no puede pasar por su página de entrada. Si cloudflared corre en Docker o en
otra máquina, 127.0.0.1 no es este servidor: usa `-tunnel` para escuchar en una
dirección que cloudflared alcance.

Para comprobarlo, abre `https://panel.tudominio.com`: debe decir
`404 page not found`. Es lo correcto: nadie ve tu panel desde un navegador.

Enlaza el teléfono con el código que da este comando:

    sudo mictlan pair -host panel.tudominio.com

En aaPanel, enciende la API en Settings > API interface y agrega `127.0.0.1` a IP
whitelist. La clave no hace falta en el teléfono.

Para comprobar que el túnel llega a este servidor:
`sudo mictlan check -host panel.tudominio.com`.

Teléfonos: `sudo mictlan devices` y `sudo mictlan devices -revoke ID`.
Quitar todo: `sudo systemctl disable --now mictlan` y borra la ruta.

## Alertas

Mictlan vigila el servidor y se lo cuenta a la app: servicios que se detienen,
disco, CPU y memoria, certificados por vencer, cortes de internet, contraseñas fallidas y accesos nuevos
por SSH, contraseñas fallidas en aaPanel, bloqueos de fail2ban y tráfico raro en
los sitios. No depende de que el panel funcione.

### Gráficas

Cada 20 segundos mide CPU, memoria, disco y red. Guarda un día minuto a minuto y
un mes en promedios de media hora, con el pico de CPU, en `history.json` (menos
de 200 KB). Lo escribe cada 10 minutos: un corte de luz pierde esos últimos
minutos. El historial empieza al instalar la 2.3.

### Archivos

En la app, en Más, Archivos. Solo se ven y se descargan, y solo con aaPanel, cuya
API ya permite leerlos a un teléfono enlazado. No enseña `/proc`, `/sys`, `/dev`
ni la carpeta de Mictlan.

### Terminal

Está apagada. En la app, abre Más, Terminal y toca Pedir permiso. Luego
permítelo en el plugin de aaPanel o, sin él, en el servidor:

```
mictlan devices                                  # enseña el id y el código
mictlan terminal -allow=ID -code=ABCDE-23456     # el mismo código que la app
mictlan terminal -deny=ID                        # para quitarla
```

Abre una sesión de root aparte del servicio, por medio de systemd. Se cierra a
los 5 minutos sin teclear nada, y cada vez que se abre llega un aviso.

Cada vez que se abre, el teléfono pide Face ID o huella. Si no los tiene, o no
le funcionan, la app permite pedirla con el código del teléfono: el plugin y
`mictlan devices` lo avisan antes de que la permitas.

### Copias en la nube

En la app, en Más, Copias en la nube. Cada respaldo que haga aaPanel en el disco
local se cifra y se sube a Pixqui Cloud, o a otro Nextcloud con https. Los sube
uno o dos minutos después de que aaPanel los termina, y borra las copias que
pasen de las que pediste guardar. Solo borra lo que subió Mictlan.

Se entra con el usuario y la contraseña de la cuenta. El servidor la cambia en
ese momento por una contraseña de aplicación llamada Mictlan, y solo guarda
esa; la borra al desconectar. Con verificación en dos pasos hay que crear la de
aplicación a mano y escribirla en lugar de la otra. La llave que
abre las copias se enseña una vez y el servidor no la guarda. Sin Mictlan se
abren con [age](https://age-encryption.org):

```
age -d -i llave.txt -o respaldo.sql.gz respaldo.sql.gz.XXXXXX.age
```

Traer una copia la deja en la carpeta de respaldos de aaPanel, o en
`/var/lib/mictlan/recuperados` si ya hay una con ese nombre. No restaura nada
por su cuenta.

### Respaldos, tareas, tráfico y errores

- **Respaldos de aaPanel:** cada minuto lee lo nuevo en `/www/server/cron/*.log`
  y avisa si una tarea de respaldo escribió un error. No detecta un respaldo que
  no llegó a correr.
- **Tareas programadas:** nombre, horario, última vez que corrió y registro. No
  envía el contenido del script.
- **Errores de un sitio:** las últimas 300 líneas del registro que Nginx o Apache
  tienen configurado para él.
- **Tráfico de un sitio:** solicitudes, datos enviados y las 200 IP que más
  pidieron, sumados del registro de visitas de Nginx o Apache y de sus recortes
  (`.gz` también). Se lee al pedirlo, hasta 512 MB por consulta, y no se guarda
  aparte. Solo cuenta lo que el sitio anota: aaPanel normalmente deja fuera
  imágenes, estilos y scripts. Detrás de Cloudflare el registro trae la IP de
  Cloudflare, no la de quien visita, salvo que el servidor web esté configurado
  para recuperarla.
- **Una IP:** al abrirla se ve qué pidió, qué le contestó el sitio y con qué
  programa entró. Las direcciones salen sin lo que va después del «?», que puede
  traer claves. Para saber de qué red es, el servidor pregunta por esa IP al DNS
  público y a [Team Cymru](https://team-cymru.com/ip-asn-mapping), también por
  DNS. Solo ocurre con la IP que abres, y nunca con las locales ni las de Cloudflare.

### Docker

Si el servidor tiene Docker, un teléfono enlazado puede ver sus contenedores,
iniciarlos, detenerlos, reiniciarlos y leer las últimas 300 líneas de sus
registros. El agente habla con `/var/run/docker.sock`. Crear, borrar o ejecutar
algo dentro de un contenedor no está expuesto. Los registros pueden traer datos
privados de tus programas: los ve cualquier teléfono enlazado.

### Escaneos

Muchos bots prueban direcciones como `/.env` en busca de claves. La alerta llega
cuando el escaneo se calma, a los tres minutos y medio como mucho, y dice cómo
terminó: no encontraron nada, revisa una dirección o falta comprobar.

Si el sitio le contestó «200» al bot, Mictlan pide ese archivo al servidor web
de esta misma máquina y lo compara con lo que contesta a una dirección que no
existe. Nunca repite un ataque ni pide nada que ejecute código, y no guarda ni
muestra el contenido. Hace hasta 60 comprobaciones por sitio y hora, que salen
en el registro como `mictlan-…`.

Un archivo expuesto es una alerta urgente aparte. Basta con que lo pidan una vez,
y no se puede apagar. Solo se comprueba lo que un bot pide: no es una revisión
completa del sitio.

### Certificados SSL

Cada hora lee los certificados que Nginx y Apache tienen configurados. Avisa a
los 14 días de vencer, a los 3 y al vencer; antes en proporción si el
certificado dura menos de tres meses. No cuenta los autofirmados.

Los de Let's Encrypt que administra aaPanel se renuevan desde la app cuando
faltan 30 días o menos. Mictlan se lo pide a aaPanel y comprueba que el sitio
quede con el certificado nuevo. Cada intento fallido puede aplazar dos días la
renovación automática de aaPanel 6.8. Los demás se renuevan donde se sacaron.

Si el sitio pasa por Cloudflare, los visitantes ven el certificado de Cloudflare;
el de aaPanel protege el tramo hasta tu servidor.

### Reglas de Cloudflare con Claude

Es opcional. Con una clave de API de Claude y un token de Cloudflare, después de
un escaneo la app muestra una propuesta: qué buscaban, qué conviene bloquear y a
cuántas peticiones habría afectado. La regla se crea solo al tocar Aplicar, y se
quita con Deshacer. Sin claves, las alertas funcionan igual.

Las claves se escriben en la app (Alertas, Ajustes, Reglas propuestas por Claude).
El token de Cloudflare lleva permisos de Zona: Zone Read, Zone WAF Edit y
Analytics Read (sin este último no se calcula a cuántas peticiones afecta).

- Claude solo elige de la lista fija de `cloudflare.go`. No escribe expresiones ni
  tiene acceso a Cloudflare.
- Se usa una sola regla por dominio, «Mictlan: bloquear escaneos (no editar)»,
  que se va ampliando: el plan gratuito permite cinco. Vale para el dominio y
  todos sus subdominios. Las demás reglas no se tocan, y si alguien edita esta a
  mano, Mictlan deja de cambiarla.
- Solo se consulta a Claude si el escaneo buscó algo que ninguna regla bloquea ya,
  y 10 veces al día como mucho.
- A Claude se le envían el nombre del sitio y hasta 12 direcciones pedidas, sin
  parámetros ni IP. El modelo, `claude-opus-5-6`, exige que Anthropic conserve los
  datos 30 días. Si se niega a contestar, la API lo intenta con otro modelo.
- Las claves quedan en `rules.json`, que solo lee root.

Se probó con servicios simulados, no con cuentas reales.

Lo que no puede ver:

- El servidor apagado: lo nota la app cuando deja de responder. Para un correo
  al momento, activa en Cloudflare la notificación Tunnel Health Alert.
- Los intentos de entrar a Tezcapanel: el panel no los registra.
- Los accesos correctos a aaPanel.

Además de la app puede avisar por WhatsApp, Telegram y Slack. Los datos se
escriben en la app (Alertas, Ajustes) y se guardan en el servidor, en un archivo
que solo lee root. Estos tres envíos no se han probado con cuentas reales.

WhatsApp usa la API de Meta y necesita una plantilla aprobada, categoría
Utilidad, llamada `alerta_servidor`, en `es_MX`:

    Alerta de tu servidor {{1}}: {{2}}. Hora: {{3}}. Abre Mictlan para revisar.

`{{1}}` es el servidor, `{{2}}` lo que pasó y `{{3}}` la hora.

## Seguridad

- El código lleva la huella SHA-256 del certificado del servidor. La app exige
  ese certificado exacto: ni Cloudflare puede suplantarlo ni leer el tráfico. Sí
  ve direcciones IP, horarios y volumen.
- El código sirve una vez y vence en 10 minutos. Se canjea por una credencial
  propia de cada teléfono, que se puede revocar.
- En aaPanel, un teléfono enlazado puede usar toda la API: el programa firma sus
  peticiones con la clave, que no sale del servidor. Solo firma para el aaPanel
  de la misma máquina. En Tezcapanel sigue haciendo falta la contraseña.
- TLS 1.3 y ECDSA de las bibliotecas estándar de Go y de Dart; nada propio.
- Beta: tuvo una revisión interna, no una auditoría externa.

## Sin Cloudflare

`mictlan relay` es un punto de encuentro propio para una máquina con IP
pública. Necesita `MICTLAN_RELAY_KEY` (`openssl rand -hex 32`) en las dos
máquinas; el agente y `pair` lo usan con `-relay IP_PUBLICA:7443`.
