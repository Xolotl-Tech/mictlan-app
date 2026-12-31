# Security policy

## Reporting a vulnerability

Do not open a public issue. Use **Security > Report a vulnerability** in this
repository. Include the version, the steps to reproduce it and what an attacker
could do. Do not include real keys, tokens or pairing codes.

You can write in English or Spanish. This is a small project without a bug
bounty. Only the latest version gets fixes.

## What matters most

- Reaching the panel or the alerts without a paired phone.
- Getting a pairing code without being an administrator of the panel.
- Reading or changing traffic between the app and the server.
- Making the server program run commands or leak keys.
- Creating Cloudflare rules without approval in the app.

## What to expect from the design

- The server program runs as root.
- Pairing gives full access to aaPanel through its API, with no second secret.
  Only a panel administrator, or root, can create a pairing code. It works once
  and expires in 10 minutes. Treat it like a password.
- Mictlan signs the requests of paired phones on the server and does not send
  them the aaPanel API key. Removing a phone in the plugin cuts its access
  through Mictlan within seconds. It does not undo what was done before: full
  API access is enough to read the key or change the server. If someone else may
  have used a paired phone, or you typed the key on it, change the key and
  review the server.
- The app asks for Face ID, a fingerprint or the phone's passcode when it opens
  and before every change. The phone checks this, not the server: it stops
  someone who picks up your unlocked phone, not someone who extracts the
  pairing token from it. Anyone who knows the phone's passcode gets in. It
  does not ask if the phone has no passcode, if you turned it off in Settings,
  or if you return to the app within a minute. If you lose a phone, remove it in
  the plugin.
- The terminal is a root shell. It is off until a panel administrator, or root,
  allows it for each phone, comparing a code shown on both sides. It is then
  tied to a key inside the phone's security chip (Secure Enclave or Android
  Keystore) that signs only after a face or fingerprint match and stops working
  if someone enrolls another one. A phone without either, or with a broken
  sensor, can ask to use its passcode as well. Then anyone who holds that phone
  and knows its passcode can open the shell. The plugin says so before you allow
  it, but it relies on what the app declares: the server cannot check how the
  phone unlocked the key. The server checks
  a new signature every time, so a stolen pairing token does not open it. It
  closes after 5 minutes without use, and every opening raises an alert that
  cannot be muted. This protects the terminal only: a paired phone's access to
  the aaPanel API is already enough to change the server.
- Cloud backups are encrypted on the server with age before they are uploaded.
  The server keeps only the public half of the key, so neither the cloud
  provider nor someone who later breaks into the server can read old copies.
  Your cloud password passes through the server once, over the pinned link, to be
  exchanged for an app password, and is not stored. The app password is stored,
  readable by root: with it someone could delete the copies. File names, sizes
  and dates are not hidden. Bringing a copy back sends the key to the server for that moment. If
  you lose the key, the copies cannot be opened.
- aaPanel's IP list is not a strong barrier. Versions 7.65 and 8.3 trust the
  `X-Real-Ip` header, so anyone who can reach the panel's port can pretend to be
  127.0.0.1. They still need the API key, but repeated failures block that
  address for an hour. So that this does not lock you out, Mictlan talks to the
  panel from a random local address that only root can read. This works once
  the plugin has added that address to the API's allowed IPs; if you remove it,
  the app goes back to 127.0.0.1. Do not expose the panel's port anyway.
- Unpaired connections are limited in number and time. A large distributed
  attack can still make remote access unavailable, but does not let anyone in.
- Cloudflare sees IP addresses, times and traffic volume, not content.
- The project has had an internal review, not an external audit.

---

# Política de seguridad

No abras un issue público. Usa **Security > Report a vulnerability** en este
repositorio, con la versión, los pasos para reproducir el problema y lo que
podría hacer un atacante. No incluyas claves, tokens ni códigos de enlace
reales. Puedes escribir en español. Solo la última versión recibe correcciones.

Enlazar un teléfono le da acceso completo a aaPanel, sin otra contraseña. Cuida
el código como una: sirve una vez y vence en 10 minutos. Si pierdes un teléfono,
quítalo en el plugin y pierde el acceso en segundos. Eso no deshace lo que se
haya hecho antes: si alguien más pudo usarlo, o si escribiste en él la clave de
API, cambia la clave y revisa el servidor.

La app pide Face ID, huella o el código del teléfono al abrirla y antes de cada
cambio. Lo comprueba el teléfono, no el servidor: detiene a quien tome tu
teléfono desbloqueado, no a quien saque de él la credencial. Quien sepa el
código del teléfono entra. No lo pide si el teléfono no tiene código, si lo
apagaste en Ajustes o si vuelves a la app antes de un minuto. Si pierdes el
teléfono, quítalo en el plugin.

La terminal es una sesión de root. Está apagada hasta que un administrador del
panel, o root, la permite para cada teléfono comparando un código. Queda ligada
a una llave dentro del chip del teléfono, que solo firma tras pasar el rostro o
la huella, y deja de servir si alguien registra otra. Un teléfono que no los
tiene, o los tiene averiados, puede pedir usar también su código. Entonces,
quien tenga ese teléfono y sepa su código puede abrirla. El plugin lo avisa
antes de que la permitas, pero se fía de lo que declara la app: el servidor no
puede comprobar cómo se desbloqueó la llave. El servidor comprueba una firma nueva cada vez: la credencial robada no
basta para abrirla. Se cierra a los 5 minutos sin uso, y cada apertura manda un
aviso que no se puede apagar. Esto protege solo la terminal: el acceso de un
teléfono enlazado a la API de aaPanel ya alcanza para cambiar el servidor.

Las copias en la nube se cifran con age en el servidor antes de subirse. El
servidor solo guarda la parte pública de la llave: ni la nube ni quien entre
después al servidor pueden leer las copias anteriores. La contraseña de tu
cuenta pasa una vez por el servidor, que la cambia por una de aplicación y no la
guarda. La de aplicación sí queda en el servidor, y con ella se podrían borrar.
Los nombres, tamaños y fechas no se ocultan. Al traer una copia, la llave llega al servidor
en ese momento. Si la pierdes, las copias no se pueden abrir.

La lista de IP de aaPanel no es una barrera fuerte: las versiones 7.65 y 8.3
confían en la cabecera `X-Real-Ip`. Quien alcance el puerto del panel aún
necesita la clave, pero con intentos fallidos puede bloquear 127.0.0.1 una hora.
Para que eso no te deje fuera, Mictlan le habla al panel desde una dirección
local elegida al azar que solo puede leer root. Funciona cuando el plugin ya la
agregó a las IP permitidas de la API; si la quitas, la app vuelve a usar
127.0.0.1. Aun así, no expongas ese puerto a internet.
