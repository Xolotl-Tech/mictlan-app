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
- The aaPanel API key stays on the server, which signs the requests of paired
  phones. Removing a phone in the plugin cuts its access within seconds. If you
  typed the key on a phone, as versions before 2.1 required, change the key too.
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
quítalo en el plugin y pierde el acceso en segundos. Si en él escribiste la clave
de API, como pedían las versiones anteriores a la 2.1, cámbiala también.
