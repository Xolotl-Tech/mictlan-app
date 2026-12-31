// Cada texto en español y su traducción.
const english = <String, String>{
  '{0}: ya responde': '{0}: back online',
  'Tu servidor volvió a estar en línea.': 'Your server is online again.',
  '{0}: {1} alertas nuevas': '{0}: {1} new alerts',
  'La más importante: {0}.': 'Most important: {0}.',
  '{0} no responde': '{0} is not responding',
  'Puede estar apagado o sin internet.': 'It may be off or without internet.',
  'No se pudo leer el almacén seguro del teléfono.':
      'Could not read the phone\'s secure storage.',
  'Desbloquea para ver tus servidores': 'Unlock to see your servers',
  'Confirma el cambio en tu servidor': 'Confirm the change on your server',
  'No se cambió nada. {0}': 'Nothing was changed. {0}',
  'Falta confirmar que eres tú.': 'You still need to confirm it\'s you.',
  'Activa el bloqueo de Mictlan': 'Turn on the Mictlan lock',
  'Quita el bloqueo de Mictlan': 'Turn off the Mictlan lock',
  'Confirma que eres tú': 'Confirm it\'s you',
  'Cancelar': 'Cancel',
  'Demasiados intentos. Espera un momento y vuelve a probar.':
      'Too many attempts. Wait a moment and try again.',
  'El teléfono no pudo comprobar que eres tú.':
      'The phone could not check that it\'s you.',
  'Vigilancia': 'Monitoring',
  'Mantiene la conexión con tus servidores.':
      'Keeps the connection to your servers.',
  'Vigilando tus servidores': 'Watching your servers',
  'Alertas': 'Alerts',
  'Novedades': 'News',
  'La terminal necesita Face ID o huella, y este teléfono no los tiene configurados.': 'The terminal needs Face ID or a fingerprint, and this phone has neither set up.',
  'Demasiados intentos. Bloquea el teléfono, desbloquéalo con tu código y vuelve a probar.': 'Too many attempts. Lock the phone, unlock it with your passcode and try again.',
  'No se abrió la terminal: falta confirmar que eres tú.':
      'The terminal was not opened: you still need to confirm it\'s you.',
  'El teléfono no pudo usar su llave de seguridad.':
      'The phone could not use its security key.',
  'Este teléfono no puede abrir la terminal.':
      'This phone cannot open the terminal.',
  'aaPanel devolvió un error interno ({0}).':
      'aaPanel returned an internal error ({0}).',
  'Error desconocido': 'Unknown error',
  'aaPanel no deja entrar a Mictlan. En tu panel abre el plugin Mictlan y toca Permitir a Mictlan, o agrega 127.0.0.1 en Settings, API interface, IP whitelist.': 'aaPanel is not letting Mictlan in. In your panel, open the Mictlan plugin and tap Allow Mictlan, or add 127.0.0.1 in Settings, API interface, IP whitelist.',
  'aaPanel bloqueó la IP de este teléfono ({0}). Agrégala en aaPanel, Settings, API interface, IP whitelist.': 'aaPanel blocked this phone\'s IP ({0}). Add it in aaPanel, Settings, API interface, IP whitelist.',
  'La clave de API no es correcta.': 'The API key is not correct.',
  'aaPanel bloqueó este teléfono durante 1 hora por demasiados intentos fallidos.':
      'aaPanel blocked this phone for 1 hour after too many failed attempts.',
  'El firewall del servidor está apagado. Actívalo en aaPanel, Security.':
      'The server\'s firewall is off. Turn it on in aaPanel, Security.',
  'Esa dirección ya estaba bloqueada.': 'That address was already blocked.',
  'El servidor no pudo entrar a aaPanel sin la clave. Actualiza el plugin Mictlan en tu panel.': 'The server could not sign in to aaPanel without the key. Update the Mictlan plugin in your panel.',
  'aaPanel no respondió como API. Actívala en Settings, API interface, y revisa la dirección y el puerto.': 'aaPanel did not answer as an API. Turn it on in Settings, API interface, and check the address and port.',
  'aaPanel devolvió una respuesta inesperada.':
      'aaPanel returned an unexpected answer.',
  'días': 'days',
  'Sin SSL': 'No SSL',
  'Sin copias': 'No backups',
  '1 copia': '1 backup',
  '{0} copias': '{0} backups',
  'aaPanel la bloqueará en el firewall del servidor. Puedes quitarla en aaPanel, Security.': 'aaPanel will block it in the server\'s firewall. You can remove it in aaPanel, Security.',
  'Este servidor todavía no guarda historial. Actualiza Mictlan en él.':
      'This server does not keep history yet. Update Mictlan on it.',
  'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para ver esto.': 'Your server has an older version of Mictlan. Update the plugin to see this.',
  'Este servidor todavía no revisa los certificados. Actualiza Mictlan en él.':
      'This server does not check certificates yet. Update Mictlan on it.',
  'Este servidor todavía no vigila alertas. Actualiza Mictlan con el instalador más reciente.': 'This server does not watch for alerts yet. Update Mictlan with the latest installer.',
  'Sitio': 'Site',
  'Base de datos': 'Database',
  'Carpeta': 'Folder',
  'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para guardar copias en la nube.': 'Your server has an older version of Mictlan. Update the plugin to keep copies in the cloud.',
  '{0} desde hace {1}': '{0} for {1}',
  '{0} hace {1}': '{0} {1} ago',
  'Corriendo, pero falla su revisión': 'Running, but its health check fails',
  'Arrancando': 'Starting',
  'Corriendo': 'Running',
  'Se cae y vuelve a arrancar': 'Keeps crashing and restarting',
  'En pausa': 'Paused',
  'Sin iniciar': 'Not started',
  'Detenido con código {0}': 'Stopped with code {0}',
  'Detenido': 'Stopped',
  'un momento': 'a moment',
  '{0} días': '{0} days',
  'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para ver los archivos.': 'Your server has an older version of Mictlan. Update the plugin to see its files.',
  'El código ya se usó o venció. Genera otro en el servidor.': 'The code was already used or has expired. Create another one on the server.',
  'El servidor tardó demasiado en responder.':
      'The server took too long to answer.',
  'Se cortó la conexión al enlazar.': 'The connection was lost while linking.',
  'El certificado de la dirección del túnel no es válido. La app cortó la conexión.': 'The certificate of the tunnel\'s address is not valid. The app closed the connection.',
  'No se pudo llegar al túnel. Revisa tu internet.':
      'Could not reach the tunnel. Check your internet.',
  'El túnel tardó demasiado en responder.':
      'The tunnel took too long to answer.',
  'Tu servidor no está en línea. Comprueba que esté encendido, y que cloudflared y Mictlan estén funcionando.': 'Your server is not online. Check that it is on, and that cloudflared and Mictlan are running.',
  'Cloudflare bloqueó la conexión. La dirección del túnel no debe tener Access ni verificación de bots.': 'Cloudflare blocked the connection. The tunnel\'s address must not have Access or bot checks.',
  'La dirección del túnel no apunta a Mictlan. Revisa la ruta en Cloudflare.': 'The tunnel\'s address does not point to Mictlan. Check the route in Cloudflare.',
  'El túnel respondió algo inesperado ({0}).':
      'The tunnel gave an unexpected answer ({0}).',
  'sin código': 'no code',
  'No se pudo llegar al punto de encuentro. Revisa tu internet.':
      'Could not reach the meeting point. Check your internet.',
  'Hay demasiadas conexiones abiertas con tu servidor.':
      'There are too many open connections to your server.',
  'Tu servidor no está en línea. Comprueba que esté encendido, con internet, y que Mictlan esté funcionando.': 'Your server is not online. Check that it is on and connected to the internet, and that Mictlan is running.',
  'Quien respondió no es tu servidor. La app cortó la conexión.':
      'What answered is not your server. The app closed the connection.',
  'Este teléfono ya no tiene acceso. Enlázalo de nuevo con un código.':
      'This phone no longer has access. Link it again with a code.',
  'Tu servidor está en línea, pero el panel no responde.':
      'Your server is online, but the panel is not responding.',
  'La API de aaPanel está apagada. Enciéndela en tu panel, en el plugin Mictlan, y vuelve a intentar.': 'aaPanel\'s API is off. Turn it on in your panel, in the Mictlan plugin, and try again.',
  'Mictlan no está usando el aaPanel de ese servidor. Ábrelo en tu panel, en el plugin Mictlan, para corregirlo.': 'Mictlan is not using that server\'s aaPanel. Open the Mictlan plugin in your panel to fix it.',
  'El enlace con tu servidor falló ({0}).':
      'The link with your server failed ({0}).',
  'Enlace remoto': 'Remote link',
  'El certificado del servidor cambió.': 'The server\'s certificate changed.',
  'El certificado del servidor no está verificado.':
      'The server\'s certificate is not verified.',
  'No se pudo abrir una conexión segura. Si el panel no usa HTTPS, escribe la dirección con http://': 'Could not open a secure connection. If the panel does not use HTTPS, type the address with http://',
  'No se pudo conectar. Revisa la dirección, el puerto y que el firewall del servidor permita la conexión.': 'Could not connect. Check the address, the port, and that the server\'s firewall allows the connection.',
  'El servidor cortó la conexión. Comprueba si la dirección lleva http:// o https://': 'The server closed the connection. Check whether the address uses http:// or https://',
  'El servidor no pudo mandar el archivo.':
      'The server could not send the file.',
  'Descarga cancelada.': 'Download canceled.',
  'No cabe en el teléfono.': 'It does not fit on the phone.',
  'Se cortó la descarga.': 'The download was cut off.',
  'Respaldo de sitios': 'Site backup',
  'Respaldo de bases de datos': 'Database backup',
  'Respaldo de una carpeta': 'Folder backup',
  'Recorte de registros': 'Log trimming',
  'Visita a una dirección': 'Visits an address',
  'Liberar memoria': 'Free memory',
  'Búsqueda de código malicioso': 'Malware scan',
  'Ajuste de la hora': 'Time sync',
  'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para usar la terminal.': 'Your server has an older version of Mictlan. Update the plugin to use the terminal.',
  'Este teléfono ya no tiene permiso para la terminal. Pídelo de nuevo.':
      'This phone no longer has permission for the terminal. Ask for it again.',
  'Hay demasiadas terminales abiertas en este servidor.':
      'There are too many open terminals on this server.',
  'El servidor no abrió la terminal.': 'The server did not open the terminal.',
  'Se cortó la conexión con el servidor.':
      'The connection to the server was lost.',
  'La sesión terminó.': 'The session ended.',
  'Se cerró sola porque nadie la estaba usando.':
      'It closed by itself because nobody was using it.',
  'En el servidor le quitaron la terminal a este teléfono.':
      'The terminal was taken away from this phone on the server.',
  'El servidor no reconoció la llave de este teléfono. Pide permiso de nuevo.': 'The server did not recognize this phone\'s key. Ask for permission again.',
  'Se acabó el tiempo para confirmar que eres tú.':
      'Time ran out to confirm it\'s you.',
  'El servidor no pudo abrir la terminal.':
      'The server could not open the terminal.',
  'Esta dirección no responde como Tezcapanel. Revisa el puerto (por defecto 8080).': 'This address does not answer as Tezcapanel. Check the port (8080 by default).',
  'Correo o contraseña incorrectos. Tras 5 intentos, Tezcapanel bloquea el acceso durante 15 minutos.': 'Wrong email or password. After 5 attempts, Tezcapanel blocks access for 15 minutes.',
  'Esta cuenta no es administradora de Tezcapanel.':
      'This account is not a Tezcapanel administrator.',
  'El agente de Tezcapanel no responde. En el servidor, revisa el servicio tezcaagent.': 'Tezcapanel\'s agent is not responding. On the server, check the tezcaagent service.',
  'Tezcapanel devolvió un error ({0}).': 'Tezcapanel returned an error ({0}).',
  'Tezcapanel devolvió una respuesta inesperada.':
      'Tezcapanel returned an unexpected answer.',
  '{0} {1} (app móvil)': '{0} {1} (mobile app)',
  'El agente no respondió.': 'The agent did not answer.',
  'No se pudo completar la acción.': 'The action could not be completed.',
  'Tezcapanel no lo admite': 'Tezcapanel does not support it',
  'fail2ban le impedirá entrar por SSH durante un tiempo. Los sitios seguirán disponibles para ella.': 'fail2ban will keep it from signing in by SSH for a while. The sites will still be available to it.',
  'Para bloquear, activa fail2ban con la protección de SSH en Tezcapanel, Seguridad.':
      'To block, turn on fail2ban with SSH protection in Tezcapanel, Security.',
  'día': 'day',
  'Este teléfono no te avisa': 'This phone does not notify you',
  'Las alertas se guardan aquí, pero sin notificación.':
      'Alerts are kept here, but without a notification.',
  'Activar': 'Turn on',
  'Todo en orden. Si pasa algo en el servidor, aparecerá aquí.':
      'All good. If something happens on the server, it will show up here.',
  'Falta el permiso. Actívalo en los ajustes del teléfono, Notificaciones, Mictlan.': 'Permission is missing. Turn it on in the phone\'s settings, Notifications, Mictlan.',
  '¿Iniciar el servicio?': 'Start the service?',
  'Se iniciará si está detenido, o se reiniciará si ya está en marcha.':
      'It will start if it is stopped, or restart if it is already running.',
  'Iniciar': 'Start',
  'Este panel no controla ese servicio. Hay que iniciarlo en el servidor.': 'This panel does not control that service. It has to be started on the server.',
  'Servicio iniciado.': 'Service started.',
  '¿Bloquear {0}?': 'Block {0}?',
  '{0}\n\nComprueba que no sea tu propia conexión: te quedarías fuera.': '{0}\n\nMake sure it is not your own connection: you would be locked out.',
  'Bloquear': 'Block',
  '{0} quedó bloqueada.': '{0} is now blocked.',
  'Iniciar servicio': 'Start service',
  'Bloquear {0}': 'Block {0}',
  'Hoy, {0}': 'Today, {0}',
  'Ayer, {0}': 'Yesterday, {0}',
  'Ajustes de alertas': 'Alert settings',
  'Reintentar': 'Try again',
  'Este teléfono': 'This phone',
  'Notificaciones de Mictlan': 'Mictlan notifications',
  'Al momento con la app abierta. Cerrada, cuando iOS lo permite: puede tardar horas.': 'Right away with the app open. When closed, whenever iOS allows it: it can take hours.',
  'Al momento, también con la app cerrada.':
      'Right away, also with the app closed.',
  'Enviar una prueba': 'Send a test',
  'Prueba enviada.': 'Test sent.',
  'Qué avisar': 'What to alert about',
  'A partir de cuánto': 'From how much',
  'Disco': 'Disk',
  'Memoria': 'Memory',
  'Responder a ataques': 'Respond to attacks',
  'Reglas propuestas por Claude': 'Rules proposed by Claude',
  'Activo': 'On',
  'Apagado': 'Off',
  'Avisar también por': 'Also alert through',
  'Prueba enviada. Revisa {0}.': 'Test sent. Check {0}.',
  '{0} guardado.': '{0} saved.',
  'Avisar por {0}': 'Alert through {0}',
  'Guardar y probar': 'Save and test',
  'Guardar': 'Save',
  'Estos datos se guardan en tu servidor, no en el teléfono.':
      'These details are kept on your server, not on the phone.',
  'El certificado ya venció': 'The certificate has expired',
  'El certificado vence en menos de un día':
      'The certificate expires in less than a day',
  'El certificado vence en 1 día': 'The certificate expires in 1 day',
  'El certificado vence en {0} días': 'The certificate expires in {0} days',
  '¿Renovar el SSL de {0}?': 'Renew the SSL of {0}?',
  'aaPanel pedirá uno nuevo a Let’s Encrypt y lo instalará. Puede tardar unos minutos; el sitio sigue funcionando y puedes cerrar la app.': 'aaPanel will ask Let\'s Encrypt for a new one and install it. It can take a few minutes; the site keeps working and you can close the app.',
  'Renovar': 'Renew',
  'El servidor ya no encuentra ese certificado.':
      'The server can no longer find that certificate.',
  'Se renovó el SSL de {0}.': 'The SSL of {0} was renewed.',
  'Renovando. Puede tardar unos minutos.':
      'Renewing. It can take a few minutes.',
  'Renovar SSL': 'Renew SSL',
  'Copias en la nube': 'Cloud copies',
  'Listo. Tus respaldos se están subiendo.':
      'Done. Your backups are uploading.',
  'Escribe tu usuario y la contraseña.': 'Type your username and password.',
  'Cada respaldo que haga aaPanel se cifra en tu servidor y se guarda también en tu Pixqui Cloud. Ni nosotros podemos leerlos.': 'Every backup aaPanel makes is encrypted on your server and also kept in your Pixqui Cloud. Not even we can read them.',
  'Usuario o correo': 'Username or email',
  'Contraseña de aplicación': 'App password',
  'No es la de tu cuenta. En Pixqui Cloud entra a Configuración, Seguridad, y al final crea una contraseña de aplicación que se llame Mictlan.': 'It is not your account\'s password. In Pixqui Cloud go to Settings, Security, and at the bottom create an app password named Mictlan.',
  'Dirección': 'Address',
  'Comprobando…': 'Checking…',
  'Conectar': 'Connect',
  'Guarda esta llave': 'Save this key',
  'Es lo único que abre tus copias. Si la pierdes no hay forma de recuperarlas, ni nosotros podemos. Este teléfono ya la tiene; guárdala también en un gestor de contraseñas o impresa, y no en este servidor.': 'It is the only thing that opens your copies. If you lose it there is no way to recover them, not even for us. This phone already has it; also keep it in a password manager or on paper, and not on this server.',
  'Ya la guardé en otro lugar': 'I already saved it somewhere else',
  'Empezar a subir': 'Start uploading',
  'Copiar': 'Copy',
  'Guardado.': 'Saved.',
  'Llave de tus copias': 'Your copies\' key',
  'Este teléfono no la tiene. Está donde la guardaste al conectar la cuenta.': 'This phone does not have it. It is where you saved it when you connected the account.',
  'Cerrar': 'Close',
  '¿Traer esta copia?': 'Bring back this copy?',
  'Se baja y se descifra en la carpeta de respaldos de tu servidor. No cambia tu sitio ni tu base: eso lo haces después en aaPanel, con ese archivo.\n\n{0}': 'It is downloaded and decrypted into your server\'s backup folder. It does not change your site or database: you do that afterwards in aaPanel, with that file.\n\n{0}',
  'Traer': 'Bring back',
  'Trayendo la copia.': 'Bringing back the copy.',
  'Llave de esta copia': 'This copy\'s key',
  'Empieza con AGE-SECRET-KEY': 'Starts with AGE-SECRET-KEY',
  'Seguir': 'Continue',
  'Más opciones': 'More options',
  'Buscando respaldos nuevos.': 'Looking for new backups.',
  'Subir ahora': 'Upload now',
  'Ver la llave': 'See the key',
  'Cambiar la cuenta': 'Change the account',
  'Cerrar sesión': 'Sign out',
  'Espacio': 'Space',
  '{0} usados': '{0} used',
  'Subiendo {0}, {1} %': 'Uploading {0}, {1} %',
  'Al día': 'Up to date',
  'Trayendo una copia…': 'Bringing back a copy…',
  'La copia ya está en tu servidor': 'The copy is now on your server',
  'No se pudo traer la copia': 'The copy could not be brought back',
  'Qué se sube': 'What gets uploaded',
  'aaPanel todavía no tiene respaldos en este servidor. Créalos en su sección Cron, con destino en el disco local, y aquí se suben solos.': 'aaPanel has no backups on this server yet. Create them in its Cron section, saved to the local disk, and they upload from here on their own.',
  'Copias de cada cosa': 'Copies of each thing',
  'Al subir una nueva se borra la vieja':
      'Uploading a new one deletes the oldest',
  'En la nube': 'In the cloud',
  'Todavía no hay copias.': 'There are no copies yet.',
  '¿Cerrar sesión?': 'Sign out?',
  'Los respaldos nuevos ya no irán a la nube, y tu servidor olvida la cuenta. Las copias que ya están allá se quedan, y se abren con tu llave.': 'New backups will no longer go to the cloud, and your server forgets the account. The copies already there stay, and open with your key.',
  'Sesión cerrada. Ya no se suben respaldos.':
      'Signed out. Backups are no longer uploaded.',
  'No hay contenedores en este servidor.':
      'There are no containers on this server.',
  'Este servidor no tiene Docker.': 'This server does not have Docker.',
  'Sueltos': 'Standalone',
  'Proyecto {0}': 'Project {0}',
  '¿{0} {1}?': '{0} {1}?',
  'Parece el túnel de Cloudflare. Si entras por él, la app se queda sin conexión y tendrás que iniciarlo desde el servidor.': 'It looks like the Cloudflare tunnel. If you connect through it, the app loses its connection and you will have to start it from the server.',
  'Parece el túnel de Cloudflare. Si entras por él, la app se desconecta mientras vuelve a arrancar.': 'It looks like the Cloudflare tunnel. If you connect through it, the app disconnects while it starts again.',
  'Lo que dependa de él dejará de funcionar hasta que lo inicies de nuevo.':
      'Whatever depends on it will stop working until you start it again.',
  'Habrá un corte breve mientras arranca.':
      'There will be a short outage while it starts.',
  '{0} iniciado.': '{0} started.',
  '{0} detenido.': '{0} stopped.',
  '{0} reiniciado.': '{0} restarted.',
  'Ese contenedor ya no existe.': 'That container no longer exists.',
  'Registros': 'Logs',
  'Archivos': 'Files',
  'Esconder los ocultos': 'Hide hidden files',
  'Ver los ocultos': 'Show hidden files',
  'Carpeta de arriba': 'Parent folder',
  'Esta carpeta está vacía.': 'This folder is empty.',
  'Hay 1 archivo oculto.': 'There is 1 hidden file.',
  'Hay {0} ocultos.': 'There are {0} hidden files.',
  'Hay más de los que caben en esta lista.':
      'There are more than fit in this list.',
  'No es texto. Descárgalo para abrirlo.':
      'It is not text. Download it to open it.',
  'Es largo: aquí solo está el principio. Descárgalo para verlo completo.':
      'It is long: this is only the beginning. Download it to see all of it.',
  'Está vacío.': 'It is empty.',
  'Descargar, {0}': 'Download, {0}',
  'Descargando': 'Downloading',
  'Última medición': 'Last measurement',
  'Promedio de {0}': 'Average over {0}',
  '{0}promedio {1}, máximo {2}': '{0}average {1}, maximum {2}',
  'Gráficas': 'Charts',
  'Todavía no hay historial. Mictlan empezó a guardarlo hace un momento: vuelve en unos minutos.': 'There is no history yet. Mictlan started keeping it a moment ago: come back in a few minutes.',
  'Actualizar': 'Refresh',
  'Red': 'Network',
  'Bajada': 'Download',
  'Subida': 'Upload',
  'Toca una gráfica para ver ese momento en todas.':
      'Tap a chart to see that moment on all of them.',
  'Servidores': 'Servers',
  'Ajustes': 'Settings',
  'Agregar': 'Add',
  'Agrega tu servidor con aaPanel o Tezcapanel para verlo y administrarlo desde aquí.': 'Add your server with aaPanel or Tezcapanel to see and manage it from here.',
  'Agregar servidor': 'Add server',
  'En línea': 'Online',
  'Por verificar': 'To be verified',
  'Sin conexión': 'No connection',
  'La app está bloqueada.': 'The app is locked.',
  'Desbloquear': 'Unlock',
  'Registros copiados.': 'Logs copied.',
  'Copiar registros': 'Copy logs',
  'No ha escrito nada.': 'It has not written anything.',
  'No se pudo calcular a cuántas peticiones afecta.':
      'Could not work out how many requests it affects.',
  'Habría parado unas {0} de {1} peticiones {2}.':
      'It would have stopped about {0} of {1} requests {2}.',
  'en 24 horas': 'in 24 hours',
  'en {0} días': 'in {0} days',
  '¿Aplicar en {0}?': 'Apply on {0}?',
  'Cloudflare bloqueará {0} en {1} y todos sus subdominios.':
      'Cloudflare will block {0} on {1} and all its subdomains.',
  'Puedes deshacerlo aquí mismo.': 'You can undo it right here.',
  'Aplicar': 'Apply',
  'Regla activa en {0}.': 'Rule active on {0}.',
  'Bloquea {0}': 'Blocks {0}',
  'Aplicada': 'Applied',
  'Deshecha': 'Undone',
  'Descartada': 'Dismissed',
  'La regla ya no está activa.': 'The rule is no longer active.',
  'Deshacer': 'Undo',
  'Propuesta descartada.': 'Proposal dismissed.',
  'Descartar': 'Dismiss',
  'Claves guardadas en el servidor.': 'Keys saved on the server.',
  'Reglas con Claude': 'Rules with Claude',
  'Cuando un bot escanee un sitio, Claude te explicará qué buscaba y propondrá qué bloquear en Cloudflare. Nada se aplica sin tu permiso.': 'When a bot scans a site, Claude will explain what it was looking for and propose what to block in Cloudflare. Nothing is applied without your permission.',
  'Dominios: {0}. Consultas de hoy: {1} de {2}.':
      'Domains: {0}. Queries today: {1} of {2}.',
  'Clave de API de Claude': 'Claude API key',
  'Se crea en platform.claude.com, API keys. Se paga por uso: cada consulta cuesta unos centavos de dólar.': 'Created at platform.claude.com, API keys. It is pay per use: each query costs a few US cents.',
  'Token de Cloudflare': 'Cloudflare token',
  'En Mi perfil, Tokens de API, Crear token personalizado. Permisos de Zona: Zone Read, Zone WAF Edit y Analytics Read. Limítalo a los dominios que quieras proteger.': 'In My Profile, API Tokens, Create Custom Token. Zone permissions: Zone Read, Zone WAF Edit and Analytics Read. Limit it to the domains you want to protect.',
  'Guardar y comprobar': 'Save and check',
  'Las claves se guardan en tu servidor, no en el teléfono. A Claude se le envían el nombre del sitio y las direcciones que probó el bot, sin IP ni datos de clientes. Anthropic los conserva 30 días. Deja los campos vacíos para apagarlo.': 'The keys are kept on your server, not on the phone. Claude is sent the site\'s name and the addresses the bot tried, without IPs or customer data. Anthropic keeps them for 30 days. Leave the fields empty to turn it off.',
  'Escanear QR': 'Scan QR',
  'Ese QR no es de Mictlan. Usa el que muestra el plugin en tu panel.': 'That QR is not from Mictlan. Use the one the plugin shows in your panel.',
  'Apunta al QR que muestra el plugin Mictlan en tu panel.':
      'Point at the QR the Mictlan plugin shows in your panel.',
  'Mictlan no tiene permiso para usar la cámara. Actívalo en los ajustes del teléfono, o vuelve y pega el código.': 'Mictlan does not have permission to use the camera. Turn it on in the phone\'s settings, or go back and paste the code.',
  'No se pudo abrir la cámara. Vuelve y pega el código.':
      'Could not open the camera. Go back and paste the code.',
  'El teléfono ya quedó enlazado, pero este servidor no puede poner la clave de API por ti. Pégala aquí abajo.': 'The phone is linked, but this server cannot supply the API key for you. Paste it below.',
  'No se pudo guardar en el almacén seguro del teléfono.':
      'Could not save to the phone\'s secure storage.',
  'Editar servidor': 'Edit server',
  'Nombre (opcional)': 'Name (optional)',
  'Producción': 'Production',
  'Acceso remoto': 'Remote access',
  'Para un servidor sin IP pública, con Mictlan instalado en él.':
      'For a server without a public IP, with Mictlan installed on it.',
  'Conectando…': 'Connecting…',
  'Este teléfono ya está enlazado. Escanea otro código solo para enlazarlo de nuevo.':
      'This phone is already linked. Scan another code only to link it again.',
  'Lo muestra el plugin Mictlan en tu panel, en Teléfonos.':
      'The Mictlan plugin shows it in your panel, under Phones.',
  'No puedo escanear': 'I can\'t scan',
  'Código de enlace': 'Link code',
  'El plugin lo muestra en "No puedo escanearlo". Sin plugin: mictlan pair': 'The plugin shows it under "I can\'t scan it". Without the plugin: mictlan pair',
  'Escanea el QR o pega el código de enlace.':
      'Scan the QR or paste the link code.',
  'El código no está completo. Cópialo entero.':
      'The code is incomplete. Copy all of it.',
  'Dirección del panel': 'Panel address',
  'Sin HTTPS, los datos viajan sin cifrar.':
      'Without HTTPS, data travels unencrypted.',
  'Sin HTTPS, tu contraseña viaja sin cifrar. Úsalo solo en tu red o por VPN.': 'Without HTTPS, your password travels unencrypted. Use it only on your own network or over a VPN.',
  'Escribe la dirección y el puerto del panel.':
      'Type the panel\'s address and port.',
  'Correo': 'Email',
  'Escribe tu correo.': 'Type your email.',
  'Contraseña': 'Password',
  'Clave de API (opcional)': 'API key (optional)',
  'Clave de API': 'API key',
  'Déjala vacía. Si hace falta, la app te la pide.':
      'Leave it empty. If it is needed, the app asks you for it.',
  'En aaPanel: Settings, API interface. Actívala, agrega {0} a IP whitelist y copia la clave.': 'In aaPanel: Settings, API interface. Turn it on, add {0} to IP whitelist and copy the key.',
  'la IP de este teléfono': 'this phone\'s IP',
  'Ocultar': 'Hide',
  'Mostrar': 'Show',
  'Pega la clave de API.': 'Paste the API key.',
  'Escribe tu contraseña.': 'Type your password.',
  'Conectar y guardar': 'Connect and save',
  '¿Quitar {0}?': 'Remove {0}?',
  'Se borran la dirección y la clave guardadas en este teléfono. El servidor no cambia.': 'The address and key saved on this phone are deleted. The server does not change.',
  'Quitar': 'Remove',
  '¿Reiniciar {0}?': 'Restart {0}?',
  'Todos los sitios y servicios quedarán fuera de línea hasta que el servidor vuelva a arrancar.':
      'All sites and services will be offline until the server starts again.',
  'Reiniciar servidor': 'Restart server',
  'El servidor se está reiniciando.': 'The server is restarting.',
  '{0} Mictlan en el servidor. Instálalo y activa Acceso remoto en esta conexión.': '{0} Mictlan on the server. Install it and turn on Remote access in this connection.',
  'Editar conexión': 'Edit connection',
  'Las gráficas necesitan': 'Charts need',
  'Para ver Docker hace falta': 'To see Docker you need',
  'Tareas programadas': 'Scheduled tasks',
  'Para ver las tareas hace falta': 'To see the tasks you need',
  'Para ver los archivos hace falta': 'To see the files you need',
  'Para guardar copias en la nube hace falta':
      'To keep copies in the cloud you need',
  'Terminal': 'Terminal',
  'Para usar la terminal hace falta': 'To use the terminal you need',
  'Errores': 'Errors',
  'Sin errores en el registro de este sitio.':
      'There are no errors in this site\'s log.',
  'Bases de datos': 'Databases',
  'Quitar de la app': 'Remove from the app',
  'Resumen': 'Overview',
  'Servicios': 'Services',
  'Sitios': 'Sites',
  'Más': 'More',
  'Las alertas necesitan Mictlan en el servidor. Instálalo y activa Acceso remoto en esta conexión.': 'Alerts need Mictlan on the server. Install it and turn on Remote access in this connection.',
  'Revisar certificado': 'Check certificate',
  'Datos anteriores. {0}': 'Older data. {0}',
  'Equipo': 'Machine',
  'Sistema': 'System',
  'Encendido': 'Up for',
  'Carga 1, 5, 15 min': 'Load 1, 5, 15 min',
  'núcleo': 'core',
  'núcleos': 'cores',
  'Disco {0}': 'Disk {0}',
  'Ver gráficas': 'See charts',
  'Lo que dependa de {0} dejará de funcionar hasta que lo inicies de nuevo.':
      'Whatever depends on {0} will stop working until you start it again.',
  'El panel no informa de ningún servicio.':
      'The panel does not report any service.',
  'Acciones de {0}': 'Actions for {0}',
  '¿Pausar {0}?': 'Pause {0}?',
  'Los visitantes verán una página de sitio detenido.':
      'Visitors will see a stopped-site page.',
  'Pausar': 'Pause',
  '{0} activo.': '{0} is active.',
  '{0} en pausa.': '{0} is paused.',
  'No hay sitios en este panel.': 'There are no sites on this panel.',
  'Solo lectura: Tezcapanel aún no aplica en Nginx la pausa de sitios.':
      'Read only: Tezcapanel does not apply site pauses in Nginx yet.',
  'Ver errores': 'See errors',
  'CPU, memoria, disco y red': 'CPU, memory, disk and network',
  'Contenedores y sus registros': 'Containers and their logs',
  'Cuándo corren y su registro': 'When they run and their log',
  'Tus respaldos, cifrados, en Pixqui Cloud':
      'Your backups, encrypted, in Pixqui Cloud',
  'Verlos y descargarlos': 'View and download them',
  'Verlas y respaldarlas': 'See them and back them up',
  'No hay bases de datos en este panel.':
      'There are no databases on this panel.',
  'Usuario {0}': 'User {0}',
  'Copia de {0} creada en el servidor.': 'Backup of {0} created on the server.',
  'Respaldar': 'Back up',
  'Proteger la app': 'Protect the app',
  'Pide {0} al abrirla, al volver tras más de un minuto y antes de cada cambio en un servidor. Los avisos siguen llegando.': 'Asks for {0} when you open it, when you return after more than a minute and before every change on a server. Alerts keep arriving.',
  'Primero ponle un código de bloqueo a tu teléfono.':
      'First set a lock passcode on your phone.',
  'Tema': 'Theme',
  'El del teléfono': 'Same as the phone',
  'Claro': 'Light',
  'Oscuro': 'Dark',
  'Idioma': 'Language',
  'Licencias': 'Licenses',
  'No hay tareas programadas en este panel.':
      'There are no scheduled tasks on this panel.',
  'Corrió: {0}': 'Ran: {0}',
  'Activa': 'Active',
  'Apagada': 'Off',
  'Registro': 'Log',
  'Todavía no hay registro de esta tarea.':
      'There is no log for this task yet.',
  'En el servidor rechazaron la petición.':
      'The request was rejected on the server.',
  'Abre la terminal de {0}': 'Open the terminal of {0}',
  '¿Cerrar la terminal?': 'Close the terminal?',
  'Lo que esté corriendo en esta sesión se detiene.':
      'Whatever is running in this session stops.',
  'Terminal de {0}': 'Terminal of {0}',
  'Falta permitirla en tu servidor. Ábrelo en un navegador, entra al plugin Mictlan de tu panel y, en Teléfonos, toca Permitir si ves este mismo código:': 'It still has to be allowed on your server. Open it in a browser, go to the Mictlan plugin in your panel and, under Phones, tap Allow if you see this same code:',
  'Desde la terminal se puede hacer cualquier cosa en tu servidor, así que está apagada hasta que tú la permitas en él.': 'From the terminal anything can be done on your server, so it is off until you allow it there.',
  'Sin aaPanel, en la terminal del servidor: mictlan devices, y luego mictlan terminal -allow=ID -code={0}': 'Without aaPanel, in the server\'s terminal: mictlan devices, and then mictlan terminal -allow=ID -code={0}',
  'Abrir': 'Open',
  'Abrir de nuevo': 'Open again',
  'Pedir permiso': 'Ask for permission',
  'Pedir permiso de nuevo': 'Ask for permission again',
  'Nadie la está usando. Se cierra en {0} segundos.':
      'Nobody is using it. It closes in {0} seconds.',
  'Seguir aquí': 'Stay here',
  'Subir': 'Up',
  'Bajar': 'Down',
  'Izquierda': 'Left',
  'Derecha': 'Right',
  'Pegar': 'Paste',
  'Letra más chica': 'Smaller text',
  'Letra más grande': 'Larger text',
  'El panel devolvió datos que la app no entiende.':
      'The panel returned data the app does not understand.',
  'El certificado cambió': 'The certificate changed',
  'Certificado sin verificar': 'Unverified certificate',
  'No es el que aceptaste antes. Si no renovaste el certificado del panel, no continúes: alguien podría estar interceptando la conexión.\n\nHuella SHA-256:\n{0}': 'It is not the one you accepted before. If you did not renew the panel\'s certificate, do not continue: someone could be intercepting the connection.\n\nSHA-256 fingerprint:\n{0}',
  'Es normal en un panel que usa un certificado propio. Si aceptas, la app solo confiará en este certificado y te avisará si cambia.\n\nHuella SHA-256:\n{0}': 'This is normal in a panel that uses its own certificate. If you accept, the app will trust only this certificate and tell you if it changes.\n\nSHA-256 fingerprint:\n{0}',
  'Confiar': 'Trust',
  '{0} de {1}': '{0} of {1}',
  'pico {0}': 'peak {0}',
  'solo local': 'local only',
  'Puerto {0}': 'Port {0}',
  'Puertos {0}': 'Ports {0}',
  'el código del teléfono': 'the phone\'s passcode',
  'huella o rostro': 'fingerprint or face',
  'Caídas': 'Outages',
  'Servidor apagado o sin internet': 'Server off or without internet',
  'Ataques': 'Attacks',
  'Contraseñas, sitios y tráfico fuera de lo normal':
      'Passwords, sites and unusual traffic',
  'Accesos': 'Sign-ins',
  'Alguien entra por SSH desde un lugar nuevo':
      'Someone signs in by SSH from a new place',
  'Se detiene Nginx, MySQL, PHP u otro':
      'Nginx, MySQL, PHP or another one stops',
  'Se está llenando': 'It is filling up',
  'CPU': 'CPU',
  'Pasa varios minutos muy alta': 'Very high for several minutes',
  'Pasa varios minutos casi llena': 'Almost full for several minutes',
  'SSL': 'SSL',
  'El certificado de un sitio está por vencer':
      'A site\'s certificate is about to expire',
  'Respaldos': 'Backups',
  'Falla uno programado en aaPanel': 'One scheduled in aaPanel fails',
  'Otras': 'Other',
  'No es de Let’s Encrypt: se renueva donde lo sacaste.':
      'It is not from Let\'s Encrypt: renew it where you got it.',
  'Lo renueva certbot en el servidor, no la app.':
      'certbot renews it on the server, not the app.',
  'Detener': 'Stop',
  'Reiniciar': 'Restart',
  'la última hora': 'the last hour',
  'las últimas 24 horas': 'the last 24 hours',
  'los últimos 7 días': 'the last 7 days',
  'los últimos 30 días': 'the last 30 days',
  'Usa tu API de WhatsApp Business de Meta y una plantilla aprobada.':
      'Uses your WhatsApp Business API from Meta and an approved template.',
  'Identificador del número': 'Phone number ID',
  'En Meta for Developers, WhatsApp, Configuración de la API. No es el número de teléfono.': 'In Meta for Developers, WhatsApp, API Setup. It is not the phone number.',
  'Token de acceso': 'Access token',
  'Usa uno permanente: el temporal vence en un día.':
      'Use a permanent one: the temporary one expires in a day.',
  'Tu WhatsApp': 'Your WhatsApp',
  'Con código de país: +525512345678': 'With country code: +525512345678',
  'Plantilla': 'Template',
  'Idioma de la plantilla': 'Template language',
  'Crea un bot con @BotFather y escríbele un primer mensaje.':
      'Create a bot with @BotFather and send it a first message.',
  'Token del bot': 'Bot token',
  'Te lo da @BotFather.': '@BotFather gives it to you.',
  'Tu ID de chat': 'Your chat ID',
  'Te lo da @userinfobot.': '@userinfobot gives it to you.',
  'Crea un Incoming Webhook en tu espacio de Slack.':
      'Create an Incoming Webhook in your Slack workspace.',
  'Dirección del webhook': 'Webhook address',
  'Empieza con https://hooks.slack.com/services/':
      'Starts with https://hooks.slack.com/services/',
  'Por ahora los archivos solo se ven en servidores con aaPanel.':
      'For now, files can only be seen on servers with aaPanel.',
  'Ataque desde muchos orígenes': 'Attack from many sources',
  'Hay más intentos de los que caben aquí. Durante la próxima hora no se avisará de cada uno.': 'There are more attempts than fit here. For the next hour you will not be alerted about each one.',
  'Datos no válidos.': 'Invalid data.',
  'Ajustes no válidos.': 'Invalid settings.',
  'Revisa los datos: falta alguno o no tiene la forma correcta.':
      'Check the details: one is missing or not in the right format.',
  'El servidor no pudo guardar los datos.':
      'The server could not save the data.',
  'Prueba de alertas': 'Alert test',
  'Si lees esto en una notificación, los avisos de la app funcionan.':
      'If you read this in a notification, the app\'s alerts work.',
  'el sitio {0}': 'the site {0}',
  'la base {0}': 'the database {0}',
  'la carpeta {0}': 'the folder {0}',
  'No se subió {0}.': '{0} was not uploaded.',
  'No se subió el respaldo de {0}': 'The backup of {0} was not uploaded',
  'Míralo en Más, Copias en la nube.': 'See it in More, Cloud copies.',
  'No cabe en el espacio que te queda. Guarda menos copias, quita algo de la lista o amplía tu plan.': 'It does not fit in the space you have left. Keep fewer copies, remove something from the list or upgrade your plan.',
  'La nube respondió con el error {0}.': 'The cloud answered with error {0}.',
  'El archivo cambió mientras se subía.':
      'The file changed while it was uploading.',
  'No se pudo hablar con la nube. Se vuelve a intentar en una hora.':
      'Could not talk to the cloud. It will try again in an hour.',
  'Tu nube está casi llena': 'Your cloud is almost full',
  'Lleva {0} % usado. Cuando se llene, los respaldos nuevos dejarán de subirse.':
      'It is {0} % used. When it fills up, new backups will stop uploading.',
  'No se pudo entrar a {0}. Revisa la dirección: tiene que ser la de Pixqui Cloud u otro Nextcloud.': 'Could not sign in to {0}. Check the address: it has to be Pixqui Cloud\'s or another Nextcloud\'s.',
  'El servidor no pudo crear la llave.': 'The server could not create the key.',
  'Cambió a dónde van tus respaldos': 'Where your backups go has changed',
  'Ahora se copian, cifrados, en {0}, en la cuenta {1}. Si no fuiste tú, revisa qué teléfonos están enlazados.': 'They are now copied, encrypted, to {0}, in the account {1}. If it wasn\'t you, check which phones are linked.',
  'La llave cambió. Vuelve a conectar la cuenta.':
      'The key changed. Connect the account again.',
  'Se pueden guardar de 1 a 30 copias de cada cosa.':
      'You can keep from 1 to 30 copies of each thing.',
  'Esa copia ya no está en la lista.': 'That copy is no longer in the list.',
  'Esa no es la llave de esta copia.': 'That is not this copy\'s key.',
  'Ya se está recuperando otra copia.':
      'Another copy is already being recovered.',
  'Esa copia ya no está en la nube.': 'That copy is no longer in the cloud.',
  'No hay espacio suficiente en el disco del servidor.':
      'There is not enough space on the server\'s disk.',
  'No se pudo traer la copia. Vuelve a intentar.':
      'The copy could not be brought back. Try again.',
  'archivos .env con claves': '.env files with keys',
  'repositorios git expuestos': 'exposed git repositories',
  'credenciales de AWS': 'AWS credentials',
  'llaves de SSH': 'SSH keys',
  'copias de la configuración de WordPress':
      'copies of the WordPress configuration',
  'volcados de bases de datos': 'database dumps',
  'Si ofreces archivos .sql para descargar, dejarán de abrir.':
      'If you offer .sql files for download, they will stop opening.',
  'volcados comprimidos de bases de datos': 'compressed database dumps',
  'Si ofreces archivos .sql.gz para descargar, dejarán de abrir.':
      'If you offer .sql.gz files for download, they will stop opening.',
  'copias de seguridad de archivos': 'backup copies of files',
  'ejecución de código por phpunit': 'code execution through phpunit',
  'ataques de contraseñas a WordPress por xmlrpc':
      'WordPress password attacks through xmlrpc',
  'No la apliques si usas Jetpack o la app móvil de WordPress.':
      'Do not apply it if you use Jetpack or the WordPress mobile app.',
  'Cloudflare no dio permiso. Revisa que el token incluya ese dominio y los permisos que pide la app.': 'Cloudflare did not give permission. Check that the token includes that domain and the permissions the app asks for.',
  'Cloudflare pidió esperar. Vuelve a intentar en unos minutos.':
      'Cloudflare asked to wait. Try again in a few minutes.',
  'Cloudflare no aceptó el cambio: {0}':
      'Cloudflare did not accept the change: {0}',
  'No se pudo conectar con Cloudflare desde el servidor.':
      'Could not connect to Cloudflare from the server.',
  'Se cortó la conexión con Cloudflare.':
      'The connection to Cloudflare was lost.',
  'Alguien cambió la regla de Mictlan en Cloudflare. No la toco: bórrala o déjala como estaba y vuelve a intentar.': 'Someone changed Mictlan\'s rule in Cloudflare. I am leaving it alone: delete it or put it back as it was and try again.',
  'tus sitios': 'your sites',
  'Arrancó y se detuvo enseguida, con código {0}. Mira sus registros.':
      'It started and stopped right away, with code {0}. Look at its logs.',
  'Docker no contesta. Revisa que esté corriendo en el servidor.':
      'Docker is not answering. Check that it is running on the server.',
  'El puerto {0} ya está ocupado en el servidor.':
      'Port {0} is already in use on the server.',
  'Este contenedor manda sus registros a otro lado y Docker no los puede leer.': 'This container sends its logs somewhere else and Docker cannot read them.',
  'Docker contestó: {0}': 'Docker answered: {0}',
  'Está tardando. Docker sigue en ello; actualiza en un momento para ver cómo quedó.': 'It is taking a while. Docker is still working on it; refresh in a moment to see how it went.',
  'Archivo expuesto en {0}': 'Exposed file on {0}',
  'Cualquiera puede descargar {0}, y un bot ya lo pidió. Bórralo de la carpeta pública o bloquéalo ahora, y cambia las contraseñas y claves que contenga.': 'Anyone can download {0}, and a bot already asked for it. Delete it from the public folder or block it now, and change any passwords and keys it contains.',
  '{0} y {1} más': '{0} and {1} more',
  'Alguien, a través de Cloudflare, probó direcciones y accesos típicos de un ataque.': 'Someone, through Cloudflare, tried addresses and sign-ins typical of an attack.',
  '{0} probó direcciones y accesos típicos de un ataque.':
      '{0} tried addresses and sign-ins typical of an attack.',
  'Un bot encontró algo en {0}': 'A bot found something on {0}',
  'Buscan fallos en {0}: revisa WordPress':
      'Someone is probing {0}: check WordPress',
  'Buscan fallos en {0}: revisa una dirección':
      'Someone is probing {0}: check an address',
  'Buscan fallos en {0}: falta comprobar':
      'Someone is probing {0}: still to be checked',
  'Buscaron fallos en {0} y no encontraron nada':
      'Someone probed {0} and found nothing',
  'El sitio lo rechazó o contestó con su página normal. No tienes que hacer nada.': 'The site rejected it or answered with its normal page. You don\'t have to do anything.',
  'Descargable: {0}. Quítalo ya y cambia sus claves.':
      'Downloadable: {0}. Remove it now and change its keys.',
  'Hubo un acceso a WordPress que parece correcto. Si no fuiste tú, cambia la contraseña.': 'There was a WordPress sign-in that looks successful. If it wasn\'t you, change the password.',
  'Abre {0}: contesta algo que no es tu página normal.':
      'Open {0}: it answers something that is not your normal page.',
  'No se pudo saber qué obtuvo en {0} de sus intentos.':
      'Could not tell what it got in {0} of its attempts.',
  'Usó xmlrpc.php, y el registro no dice si acertó una contraseña.': 'It used xmlrpc.php, and the log does not say whether it guessed a password.',
  'Eso ya no existe en el servidor.': 'That no longer exists on the server.',
  'Eso no se puede abrir desde la app.': 'That cannot be opened from the app.',
  'El servidor no pudo leerlo.': 'The server could not read it.',
  'El servidor estuvo caído': 'The server was down',
  'Dejó de responder durante {0} y volvió a arrancar.':
      'It stopped responding for {0} and started again.',
  'Las alertas estuvieron apagadas': 'Alerts were off',
  'Mictlan no vigiló el servidor durante {0}.':
      'Mictlan did not watch the server for {0}.',
  '{0} minuto': '{0} minute',
  '{0} minutos': '{0} minutes',
  '{0} hora': '{0} hour',
  '{0} horas': '{0} hours',
  '{0} día': '{0} day',
  'CPU muy alta': 'Very high CPU',
  'Lleva 5 minutos por encima del {0} %.':
      'It has been above {0} % for 5 minutes.',
  'Memoria casi llena': 'Memory almost full',
  'Lleva 3 minutos por encima del {0} %.':
      'It has been above {0} % for 3 minutes.',
  'Disco casi lleno': 'Disk almost full',
  'Disco {0} casi lleno': 'Disk {0} almost full',
  'Pasó del {0} %. Si se llena, los sitios y las bases de datos pueden fallar.':
      'It went over {0} %. If it fills up, sites and databases may fail.',
  '{0} se detuvo': '{0} stopped',
  'Lo que dependa de {0} no está funcionando.':
      'Whatever depends on {0} is not working.',
  '{0} volvió': '{0} is back',
  'Está en marcha otra vez.': 'It is running again.',
  'El servidor estuvo sin internet': 'The server was without internet',
  'Duró {0}. En ese tiempo nadie pudo entrar desde afuera.':
      'It lasted {0}. During that time nobody could get in from outside.',
  'Intentan entrar por {0}': 'Someone is trying to get in through {0}',
  '{0} falló la contraseña {1} veces en 10 minutos.':
      '{0} got the password wrong {1} times in 10 minutes.',
  'Ataque de contraseñas por {0}': 'Password attack through {0}',
  'Van {0} intentos fallidos en 10 minutos, sumando todos los orígenes.':
      '{0} failed attempts in 10 minutes, counting all sources.',
  'Entraron por {0} tras fallar varias veces':
      'Someone got in through {0} after failing several times',
  '{0} entró como {1} después de {2} intentos fallidos. Si no fuiste tú, cambia la contraseña ya.': '{0} signed in as {1} after {2} failed attempts. If it wasn\'t you, change the password now.',
  'Acceso nuevo por {0}': 'New sign-in through {0}',
  'Entró {0} desde {1}, que no se había visto antes.':
      '{0} signed in from {1}, which had not been seen before.',
  'Tráfico fuera de lo normal': 'Unusual traffic',
  '{0} recibió {1} peticiones en un minuto. Puede ser un ataque para saturarlo.': '{0} received {1} requests in one minute. It may be an attack to overload it.',
  'fail2ban bloqueó un ataque': 'fail2ban blocked an attack',
  'Bloqueó {0} ({1}). Bloqueos en la última hora: {2}.':
      'It blocked {0} ({1}). Blocks in the last hour: {2}.',
  'Si lees esto, las alertas llegarán por aquí.':
      'If you read this, alerts will arrive here.',
  'Ese canal está apagado.': 'That channel is off.',
  'dirección no válida': 'invalid address',
  'sin respuesta: {0}': 'no answer: {0}',
  'El servicio lo rechazó ({0}): {1}': 'The service rejected it ({0}): {1}',
  'Claude propone una regla para {0}': 'Claude proposes a rule for {0}',
  'Bloquearía {0}. Ábrela en Mictlan para aplicarla o descartarla.':
      'It would block {0}. Open it in Mictlan to apply or dismiss it.',
  'Claude no completó la propuesta ({0}).':
      'Claude did not finish the proposal ({0}).',
  'Claude contestó algo que no se entiende.':
      'Claude answered something that could not be understood.',
  'No se pudo conectar con Claude desde el servidor.':
      'Could not connect to Claude from the server.',
  'Claude no aceptó la clave de API.': 'Claude did not accept the API key.',
  'Tu cuenta de Claude no tiene acceso al modelo {0}':
      'Your Claude account does not have access to the model {0}',
  'Claude está saturado o llegaste a tu límite de uso.':
      'Claude is overloaded or you reached your usage limit.',
  'Claude rechazó la petición ({0}). Revisa que tu cuenta tenga saldo.':
      'Claude rejected the request ({0}). Check that your account has credit.',
  'Esa propuesta ya cambió. Actualiza la pantalla.':
      'That proposal has changed. Refresh the screen.',
  'Falta el token de Cloudflare.': 'The Cloudflare token is missing.',
  'La clave de Claude empieza con sk-ant-.':
      'The Claude key starts with sk-ant-.',
  'El token de Cloudflare no tiene la forma correcta.':
      'The Cloudflare token is not in the right format.',
  'Ese token no ve ningún dominio. Dale permiso Zone, Read.':
      'That token does not see any domain. Give it the Zone, Read permission.',
  'No encontré la configuración de este sitio en Nginx ni en Apache.':
      'This site\'s configuration was not found in Nginx or Apache.',
  'No se pudo leer el registro de errores.': 'The error log could not be read.',
  'Venció el SSL de {0}': 'The SSL of {0} expired',
  'Los visitantes ven un aviso de sitio no seguro, o no pueden entrar.':
      'Visitors see an unsafe-site warning, or cannot get in.',
  'El SSL de {0} vence en menos de una hora':
      'The SSL of {0} expires in less than an hour',
  'El SSL de {0} vence en {1}': 'The SSL of {0} expires in {1}',
  'Al vencer, los visitantes verán un aviso de sitio no seguro.':
      'Once it expires, visitors will see an unsafe-site warning.',
  'aaPanel ya debió renovarlo solo; puedes intentarlo desde la app.': 'aaPanel should have renewed it on its own by now; you can try it from the app.',
  'Es de {0}: se renueva donde lo sacaste.':
      'It is from {0}: renew it where you got it.',
  'Revisa certbot en el servidor.': 'Check certbot on the server.',
  'Este certificado no se puede renovar desde la app.':
      'This certificate cannot be renewed from the app.',
  'Ya se está renovando el de {0}. Espera a que termine.':
      'The one for {0} is already being renewed. Wait for it to finish.',
  'Se renovó el SSL de {0}': 'The SSL of {0} was renewed',
  'Quedó instalado en el sitio.': 'It is now installed on the site.',
  'No se pudo renovar el SSL de {0}': 'The SSL of {0} could not be renewed',
  'aaPanel no pudo renovarlo.': 'aaPanel could not renew it.',
  'aaPanel sacó el certificado nuevo, pero no pudo instalarlo en el sitio. Hazlo desde el panel, en el sitio, SSL.': 'aaPanel got the new certificate but could not install it on the site. Do it from the panel, in the site, SSL.',
  'aaPanel no tiene los datos para renovar este certificado. Sácalo de nuevo desde el panel, en el sitio, SSL, Let\'s Encrypt.': 'aaPanel does not have the data to renew this certificate. Get it again from the panel, in the site, SSL, Let\'s Encrypt.',
  'Falta 127.0.0.1 en las direcciones permitidas de la API de aaPanel. Pulsa «Permitir a Mictlan» en el plugin.': '127.0.0.1 is missing from the allowed addresses of aaPanel\'s API. Press "Allow Mictlan" in the plugin.',
  'La API de aaPanel está apagada. Enciéndela con el botón del plugin.':
      'aaPanel\'s API is off. Turn it on with the button in the plugin.',
  'No contestó a tiempo; revisa en unos minutos si ya cambió la fecha.': 'It did not answer in time; check in a few minutes whether the date changed.',
  'Let\'s Encrypt no da más certificados a este dominio por ahora. Prueba mañana.': 'Let\'s Encrypt is not giving this domain more certificates for now. Try tomorrow.',
  'El dominio no apunta a ningún servidor; revisa su DNS.':
      'The domain does not point to any server; check its DNS.',
  'Let\'s Encrypt no pudo entrar al sitio para comprobar que es tuyo. Revisa que el dominio llegue a este servidor por http.': 'Let\'s Encrypt could not reach the site to check that it is yours. Check that the domain reaches this server over http.',
  'Mira el motivo en aaPanel, en el registro de Let\'s Encrypt.':
      'See the reason in aaPanel, in the Let\'s Encrypt log.',
  'Una sola vez': 'Only once',
  'Cada {0} segundos': 'Every {0} seconds',
  'Cada minuto': 'Every minute',
  'Cada {0} minutos': 'Every {0} minutes',
  'Cada hora, en el minuto {0}': 'Every hour, at minute {0}',
  'Cada {0} horas, en el minuto {1}': 'Every {0} hours, at minute {1}',
  'Todos los días a las {0}': 'Every day at {0}',
  'Todos los días a la {0}': 'Every day at {0}',
  'Cada día a las {0}': 'Every day at {0}',
  'Cada día a la {0}': 'Every day at {0}',
  'Cada {0} días a las {1}': 'Every {0} days at {1}',
  'Cada {0} días a la {1}': 'Every {0} days at {1}',
  'Los {0} a las {1}': '{0} at {1}',
  'Los {0} a la {1}': '{0} at {1}',
  'lunes': 'Mondays',
  'martes': 'Tuesdays',
  'miércoles': 'Wednesdays',
  'jueves': 'Thursdays',
  'viernes': 'Fridays',
  'sábados': 'Saturdays',
  'domingos': 'Sundays',
  'El día {0} de cada mes a las {1}': 'Day {0} of every month at {1}',
  'El día {0} de cada mes a la {1}': 'Day {0} of every month at {1}',
  'Por ahora las tareas programadas solo se ven en servidores con aaPanel.':
      'For now, scheduled tasks can only be seen on servers with aaPanel.',
  'No se pudieron leer las tareas de aaPanel.':
      'aaPanel\'s tasks could not be read.',
  'No se pudo leer el registro de la tarea.':
      'The task\'s log could not be read.',
  'El programa de aaPanel se detuvo a la mitad. Pasa cuando ya no existe lo que había que respaldar.': 'aaPanel\'s program stopped halfway. It happens when what had to be backed up no longer exists.',
  'Falló un respaldo de tus sitios': 'A backup of your sites failed',
  'Falló un respaldo de tus bases de datos':
      'A backup of your databases failed',
  'Falló el respaldo del sitio {0}': 'The backup of the site {0} failed',
  'Falló el respaldo de la base {0}': 'The backup of the database {0} failed',
  'Falló el respaldo de {0}': 'The backup of {0} failed',
  'No hay espacio suficiente en el disco.': 'There is not enough disk space.',
  'El disco ya no admite más archivos.': 'The disk cannot hold more files.',
  'No se pudo subir la copia a la nube.':
      'The copy could not be uploaded to the cloud.',
  'No se pudo exportar la base de datos.':
      'The database could not be exported.',
  'No se pudieron comprimir los archivos.':
      'The files could not be compressed.',
  'La base de datos está vacía.': 'The database is empty.',
  'Ya no existe lo que había que respaldar.':
      'What had to be backed up no longer exists.',
  'aaPanel dice: {0}': 'aaPanel says: {0}',
  'Hay otro error en el registro.': 'There is another error in the log.',
  'Hay otros {0} errores en el registro.':
      'There are {0} more errors in the log.',
  'Míralo en Más, Tareas programadas.': 'See it in More, Scheduled tasks.',
  'La llave del teléfono no es válida.': 'The phone\'s key is not valid.',
  'El servidor no pudo guardar la petición.':
      'The server could not save the request.',
  'La terminal no está permitida para este teléfono.':
      'The terminal is not allowed for this phone.',
  'Se abrió la terminal': 'The terminal was opened',
  'Desde {0}. Si no fuiste tú, quita ese teléfono en el plugin Mictlan de tu panel.': 'From {0}. If it wasn\'t you, remove that phone in your panel\'s Mictlan plugin.',
  'un teléfono enlazado': 'a linked phone',
  'Rechacé una terminal': 'A terminal was rejected',
  'Con el acceso de {0} quisieron abrir la terminal sin la llave de ese teléfono. Quítalo en el plugin Mictlan de tu panel y vuelve a enlazarlo.': 'Someone used the access of {0} to try to open the terminal without that phone\'s key. Remove it in your panel\'s Mictlan plugin and link it again.',
  'Cada vez que la abras te pedirá Face ID o huella.':
      'Every time you open it you will be asked for Face ID or a fingerprint.',
  'Este teléfono no tiene Face ID ni huella que funcionen, así que cada vez que la abras te pedirá su código.': 'This phone has no working Face ID or fingerprint, so every time you open it you will be asked for its passcode.',
  'Se cierra sola a los 5 minutos sin usarla, y te llega un aviso cada vez que se abre.': 'It closes by itself after 5 minutes without use, and you get an alert every time it opens.',
  'Usar el código del teléfono': 'Use the phone\'s passcode',
  '¿Usar el código del teléfono?': 'Use the phone\'s passcode?',
  'Quien tenga este teléfono y sepa su código podrá hacer cualquier cosa en tu servidor. Face ID o la huella protegen más.': 'Anyone who has this phone and knows its passcode will be able to do anything on your server. Face ID or a fingerprint protects you better.',
  'Este teléfono no puede abrir la terminal con su código.':
      'This phone cannot open the terminal with its passcode.',
  'Con Face ID, huella o código': 'With Face ID, fingerprint or passcode',
  'Cambiaron el rostro, las huellas o el código de este teléfono, así que la llave de la terminal dejó de servir. Pide permiso de nuevo.': 'The face, fingerprints or passcode of this phone changed, so the terminal\'s key no longer works. Ask for permission again.',
  'Tu servidor la cambia por una que solo sirve para Mictlan, y no guarda la tuya.': 'Your server swaps it for one that only works for Mictlan, and does not keep yours.',
  'La de tu propio Nextcloud, con https://':
      'Your own Nextcloud\'s, with https://',
  'Usar Pixqui Cloud': 'Use Pixqui Cloud',
  'Usar otro Nextcloud': 'Use another Nextcloud',
  'La nube no aceptó el usuario o la contraseña.':
      'The cloud did not accept the username or password.',
  'Si usas verificación en dos pasos, crea una contraseña de aplicación en la nube y escríbela aquí.': 'If you use two-step verification, create an app password in the cloud and type it here.',
  'Esa nube no dejó crear una contraseña de aplicación.':
      'That cloud did not allow creating an app password.',
  'Créala tú en Configuración, Seguridad, y escríbela aquí en lugar de la de tu cuenta.': 'Create it yourself in Settings, Security, and type it here instead of your account\'s.',
  'Revisa los datos: la dirección debe empezar con https://, y hacen falta el usuario y la contraseña.': 'Check the details: the address must start with https://, and the username and password are needed.',
};
