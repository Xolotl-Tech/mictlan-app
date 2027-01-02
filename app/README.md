# Mictlan móvil

App para iOS y Android (Flutter) que administra servidores con aaPanel y
Tezcapanel. Se conecta directo del teléfono al panel, sin servidor intermedio.
Las claves se guardan en el llavero de iOS o cifradas con Android Keystore.

| | aaPanel | Tezcapanel |
|---|---|---|
| CPU, memoria, disco | Sí | Sí |
| Gráficas de hasta 30 días (con Mictlan en el servidor) | Sí | Sí |
| Docker: ver contenedores, iniciarlos, detenerlos y leer registros (con Mictlan en el servidor) | Sí | Sí |
| Errores de cada sitio (con Mictlan en el servidor) | Sí | Sí |
| Tareas programadas y su registro, solo consulta | Sí | No |
| Copias de los respaldos en Pixqui Cloud | Sí | No |
| Archivos: verlos y descargarlos | Sí, con Mictlan | No |
| Terminal, con Face ID, huella o código | Sí, con Mictlan | Sí, con Mictlan |
| Iniciar, detener y reiniciar servicios | Sí | Sí |
| Ver sitios, separados por tecnología (PHP, Node.js, Python…) | Sí | Sí |
| Pausar y activar sitios; prender y apagar proyectos de Node, Python y Go | Sí | No (el panel no lo aplica en Nginx) |
| Ver y respaldar bases de datos | Sí (MySQL) | Sí |
| Reiniciar el servidor | Sí | No (el agente no lo permite) |
| Alertas (con Mictlan en el servidor) | Sí | Sí |
| Reglas de Cloudflare propuestas por Claude (con Mictlan en el servidor) | Sí | Sí |
| Ver cuándo vence cada SSL (con Mictlan en el servidor) | Sí | Sí |
| Renovar un SSL de Let's Encrypt (con Mictlan en el servidor) | Sí | No (lo hace certbot) |
| Bloquear una IP | Sí | Sí, en SSH (con fail2ban activo) |

## Conectar aaPanel

1. En aaPanel abre Settings, API interface, y actívala.
2. Agrega la IP pública del teléfono a IP whitelist. Los datos móviles cambian
   de IP: lo más seguro es salir por una VPN con IP fija. Poner `*` admite
   cualquier IP y deja la clave como única protección.
3. En la app escribe `https://IP:puerto` y pega la clave.

Si el panel usa un certificado autofirmado, la app muestra su huella SHA-256 y,
si la aceptas, solo confía en ese certificado.

## Conectar Tezcapanel

Usa la misma dirección, correo y contraseña de la web. El instalador publica
HTTP en el puerto 8080: pon HTTPS delante o conéctate por VPN, porque de lo
contrario la contraseña viaja sin cifrar.

## Acceso remoto sin IP pública

Con [Mictlan en el servidor](../server/README.md), activa "Acceso remoto" al agregar el
servidor y escanea el QR del [plugin Mictlan](../aapanel-plugin/README.md), o pega
el código que da `mictlan pair`. Con aaPanel no hace falta la clave de API: la
pone el servidor.

## Grupos

Con varios clientes o proyectos, los servidores se pueden juntar en grupos: el
botón de agregar crea uno con el nombre que quieras. Son opcionales, y borrar un
grupo no borra sus servidores. Un servidor está en un solo grupo; se mueve desde
su menú, en "Mover a un grupo". Se guardan en el teléfono, como los servidores.

## Protección

La app pide Face ID, huella, rostro o el código del teléfono al abrirla, al
volver tras más de un minuto y antes de cada cambio en un servidor. Consultar no
lo pide otra vez, y los avisos llegan igual. Se apaga en Ajustes, en la pantalla
de servidores. En el selector de apps no se ve el contenido; en Android 12 y
anteriores puede verse la última pantalla.

## Alertas

Las detecta Mictlan en el servidor. Cada teléfono decide si notifica, en
Alertas, Ajustes.

- Android: en segundos, también con la app cerrada, si se permiten las
  notificaciones y el uso de batería sin restricción. Mantiene una notificación
  fija, que es lo que Android exige para no cortar la conexión. «Forzar
  detención» apaga los avisos hasta volver a abrir la app.
- iPhone: al momento con la app abierta. Cerrada, solo cuando iOS concede una
  revisión en segundo plano, que puede tardar horas; si se cierra a la fuerza,
  no revisa. Avisar siempre al momento requiere push de Apple, que necesita la
  cuenta de desarrollador de pago.

## Desarrollo

    flutter pub get
    flutter test
    flutter run

Las pruebas de `test/tezcapanel_live_test.dart` necesitan un Tezcapanel de
pruebas (`TEZCA_URL`, `TEZCA_USER`, `TEZCA_PASSWORD`); sin él se omiten.

- Android: `flutter build apk --release`. Sin `android/key.properties`
  sale con la clave de depuración, que no sirve para actualizar encima del APK de
  Releases. Para usar tu propia firma, crea ese archivo con `storeFile`,
  `storePassword`, `keyAlias` y `keyPassword`. Git lo ignora.
- iOS: necesita una Mac con Xcode. Abre `ios/Runner.xcworkspace`, elige tu
  equipo en Signing & Capabilities y ejecuta en el iPhone.

Para admitir otro panel, implementa `PanelClient` (`lib/panels/`).
