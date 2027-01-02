<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="logo/logotipo-fondo-oscuro.svg">
    <img src="logo/logotipo-fondo-claro.svg" width="320" alt="Mictlan">
  </picture>
</h1>

**Tu servidor en el teléfono, sin abrir puertos a internet.** · [English](README.md)

Mictlan conecta una app de Android o iOS con un servidor con aaPanel que no
tiene IP pública. Vigila el servidor y te dice qué pasó: un servicio detenido,
el disco lleno, un ataque por SSH o un bot que escanea tus sitios, y si ese bot
encontró algo.

![Servidores en grupos, resumen, alertas y gráficas en la app, con datos de ejemplo](docs/capturas.png)

> **Beta.** El programa del servidor corre como root. Tuvo una revisión interna,
> no una auditoría de seguridad externa. Pruébalo en un servidor que no sea
> crítico.

## Cómo funciona

    teléfono ──► Cloudflare Tunnel ──► Mictlan ──► panel local
       └────── TLS de extremo a extremo ──┘

- Un plugin de aaPanel instala un servicio pequeño, hecho en Go, junto al panel.
- Enlazas el teléfono con un QR, que sirve una vez y vence en 10 minutos.
- El QR lleva la huella del certificado del servidor, y la app solo acepta ese
  certificado. Cloudflare transporta el tráfico, pero no puede leerlo. Sí ve
  direcciones IP, horarios y volumen.
- Las alertas siguen funcionando aunque el panel se caiga.
- La app pide Face ID, huella, rostro o el código del teléfono al abrirla y
  antes de cada cambio en el servidor.
- Varios servidores en la misma app, en grupos por cliente o proyecto si quieres.
- Gráficas de CPU, memoria, disco y red de hasta 30 días.
- Contenedores de Docker: verlos, iniciarlos, detenerlos y leer sus registros.
- Terminal del servidor, apagada hasta que la permites en el plugin. Abre como
  **root**: quien la abra puede hacer cualquier cosa en el servidor. Cada vez pide
  Face ID, huella o, si lo eliges, el código del teléfono.
- En español, inglés y chino, con tema claro u oscuro.
- Archivos del servidor con aaPanel: verlos y descargarlos, sin poder cambiarlos.
- Copias de tus respaldos en Pixqui Cloud u otro Nextcloud, cifradas antes de salir del servidor.
- Tráfico de cada sitio, de hasta 30 días, y las IP de donde viene.
- Errores de cada sitio, tareas programadas y aviso cuando falla un respaldo de aaPanel.
- Avisa antes de que venza el SSL de un sitio y, si es de Let's Encrypt en
  aaPanel, lo renueva con un botón.

## Qué necesitas

- Un servidor Linux con systemd y aaPanel. x86_64, o arm64 como experimento:
  no lo hemos probado.
- Un dominio en Cloudflare y un túnel (`cloudflared`) corriendo en el servidor.
- Android 7 o posterior. En iPhone, el archivo de Releases va sin firma: fírmalo
  con tu propia cuenta de Apple, con una herramienta como Sideloadly o AltStore, o
  compila la app con Xcode. Con una cuenta gratis hay que volver a firmarla cada 7
  días.

## Instalar

1. Descarga de **Releases** el zip del plugin y el APK. No descomprimas el
   plugin; Safari a veces lo hace solo.
2. En aaPanel abre App Store > Third-party Plug-ins > Import plugins.
3. Abre Mictlan y sigue sus cuatro pasos. Un botón enciende la API de aaPanel
   y agrega 127.0.0.1 a sus IP permitidas. La dirección del túnel la encuentra solo; si falta
   la ruta, ofrece agregarla o te dice cómo.
4. En la app agrega un servidor, activa el acceso remoto y escanea el QR. No hay
   que copiar la clave de API de aaPanel: Mictlan no la
   manda al teléfono.

En algunos Samsung, **Bloqueador automático** impide instalar el APK. Apágalo en
Ajustes, Seguridad y privacidad, instala la app y vuelve a encenderlo.

La terminal es opcional y abre como **root**. Permítela en el plugin solo a tu
propio teléfono, y solo si los dos enseñan el mismo código. Ahí mismo la puedes
quitar cuando quieras.

Para actualizar, importa el zip nuevo del plugin encima del anterior e instala el
APK nuevo encima de la app. No desinstales ninguno: tendrías que volver a enlazar.

Para instalarlo sin el plugin, consulta el [programa del servidor](server/README.md).
Para quitarlo, desinstala el plugin en aaPanel y borra la ruta en Cloudflare.
Desinstalar no borra las reglas de firewall que aplicaste desde la app. Tus
claves de Claude y Cloudflare también siguen activas: revócalas donde las creaste.

## Reglas de firewall sugeridas por Claude (opcional y experimental)

Todavía no se prueba con cuentas reales. Lee cada regla antes de aplicarla.

Después de un escaneo, Claude puede sugerir qué bloquear en Cloudflare. Usas tu
propia clave de API de Claude y tu token de Cloudflare.

- Claude elige de una lista fija. No escribe reglas ni tiene acceso a Cloudflare.
- Nada cambia hasta que tocas Aplicar, y se puede deshacer.
- Claude recibe el nombre del sitio y hasta 12 direcciones pedidas, sin
  parámetros ni IP. Se consulta 10 veces al día como mucho.

Sin claves, lo demás funciona igual. Mictlan no está afiliado a Anthropic,
aaPanel ni Cloudflare, ni cuenta con su respaldo.

## Límites conocidos

- **Alertas en iPhone:** son al momento solo con la app abierta. En segundo
  plano, iOS decide cuándo revisar y puede tardar horas.
- **Alertas en Android:** también llegan con la app cerrada, si permites las
  notificaciones y el uso de batería sin restricción. «Forzar detención» las
  apaga hasta que vuelvas a abrir la app. No se ha probado en muchos teléfonos.
- Experimental: las reglas sugeridas por Claude, los servidores ARM y las alertas
  por Telegram, Slack y WhatsApp.
- Las alertas por Telegram, Slack y WhatsApp y las sugerencias de Claude están
  solo en español.
- El plugin se probó en aaPanel 6.8, 7.65 y 8.3.
- Todos los teléfonos enlazados tienen los mismos permisos.
- Un servidor apagado no puede mandar su propia alerta.

## Desarrollo

- `app/`: app de Android y iOS (Flutter).
- `server/`: programa en Go que corre junto al panel.
- `aapanel-plugin/`: el plugin. `sh aapanel-plugin/construir.sh` arma su zip.

La app, el plugin y el programa del servidor llevan el mismo número de versión.

Las pruebas se corren con `go test ./...` en `server/` y `flutter test` en
`app/`. Las claves de `app/test/fixtures` son de un certificado inventado para
las pruebas; no protegen nada. Para ayudar, consulta
[CONTRIBUTING.md](CONTRIBUTING.md).

## Seguridad

Reporta las vulnerabilidades en privado: consulta [SECURITY.md](SECURITY.md).

## Licencia

[Apache 2.0](LICENSE). Código de terceros: [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt).
Hecho por Xolotl Tech con Claude Code.
