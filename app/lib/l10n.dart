/// Los textos están en español en el código; [tr] los da en el idioma elegido.
///
/// Sin traducción se queda el español. `test/l10n_test.dart` revisa que no
/// falte ninguna.
library;

import 'l10n_en.dart';
import 'l10n_zh.dart';

/// Idiomas de la app, con el nombre que cada uno se da.
const languages = {'es': 'Español', 'en': 'English', 'zh': '简体中文'};

const Map<String, Map<String, String>> catalogs = {
  'en': english,
  'zh': chinese,
};

/// El idioma en uso. Lo cambia `Look`.
String get language => _language;
String _language = 'es';
Map<String, String> _texts = const {};

set language(String code) {
  _language = languages.containsKey(code) ? code : 'en';
  _texts = catalogs[_language] ?? const {};
}

String _two(int n) => '$n'.padLeft(2, '0');

/// 29/12/2026 en español; en los demás, 2026-12-29, que no se confunde.
String formatDate(DateTime t) => _language == 'es'
    ? '${_two(t.day)}/${_two(t.month)}/${t.year}'
    : '${t.year}-${_two(t.month)}-${_two(t.day)}';

/// 29/12 en español, 12/29 en los demás.
String formatDay(DateTime t) =>
    _language == 'es' ? '${t.day}/${t.month}' : '${t.month}/${t.day}';

final _hole = RegExp(r'\{(\d)\}');

/// [es] en el idioma elegido, con `{0}`, `{1}`… cambiados por [args].
String tr(String es, [List<Object?> args = const []]) {
  final text = _texts[es] ?? es;
  if (args.isEmpty) return text;
  return text.replaceAllMapped(_hole, (m) => '${args[int.parse(m[1]!)]}');
}

/// Lo mismo para un texto que escribió el servidor, que habla español y ya
/// trae puestos los nombres y las cifras. Puede juntar varias frases: las que
/// no conozca, como un error de aaPanel, se quedan igual.
String trServer(String es) {
  if (_texts.isEmpty || es.isEmpty) return es;
  if (_match(es) case final text?) return text;
  final ends = [for (final m in _sentenceEnd.allMatches(es)) m.start + 1];
  if (ends.isEmpty) return es;
  String join(String first, int end) =>
      '$first${_language == 'zh' ? '' : ' '}'
      '${trServer(es.substring(end + 1))}';
  for (final end in ends.reversed) {
    if (_match(es.substring(0, end)) case final text?) return join(text, end);
  }
  return join(es.substring(0, ends.first), ends.first);
}

final _sentenceEnd = RegExp(r'\. (?=\S)');

String? _match(String es) {
  if (_texts[es] case final text?) return text;
  for (final (pattern, key, order) in _patterns) {
    final m = pattern.firstMatch(es);
    if (m == null) continue;
    final args = List<Object?>.filled(10, '');
    var one = true;
    for (var i = 0; i < order.length; i++) {
      final got = m[i + 1]!;
      one = one && got.isNotEmpty && !got.contains(_sentenceEnd);
      args[order[i]] = _match(got) ?? _list(got) ?? got;
    }
    if (one) return tr(key, args);
  }
  return null;
}

/// «a, b y c», si se conocen todas.
String? _list(String es) {
  final parts = es.split(RegExp(', | y '));
  if (parts.length < 2 || !parts.every(_texts.containsKey)) return null;
  return parts.map((p) => _texts[p]!).join(_language == 'zh' ? '、' : ', ');
}

/// Un patrón por cada texto con huecos que manda el servidor. Van primero los
/// que tienen más letras fijas, para que gane el más parecido.
final List<(RegExp, String, List<int>)> _patterns = [
  for (final key in _holed)
    (
      RegExp(
        '^${key.splitMapJoin(_hole, onMatch: (_) => '(.*?)', onNonMatch: RegExp.escape)}\$',
      ),
      key,
      [for (final m in _hole.allMatches(key)) int.parse(m[1]!)],
    ),
];

List<String> get _holed {
  int fixed(String s) => s.replaceAll(_hole, '').length;
  return serverTexts.where((t) => t.contains(_hole)).toList()
    ..sort((a, b) => fixed(b).compareTo(fixed(a)));
}

/// Textos que escribe el servidor. Uno nuevo en `server/` va también aquí.
const serverTexts = <String>[
  'Por ahora los archivos solo se ven en servidores con aaPanel.',
  'Ataque desde muchos orígenes',
  'Hay más intentos de los que caben aquí. Durante la próxima hora no se avisará de cada uno.',
  'Datos no válidos.',
  'Ajustes no válidos.',
  'Revisa los datos: falta alguno o no tiene la forma correcta.',
  'El servidor no pudo guardar los datos.',
  'Prueba de alertas',
  'Si lees esto en una notificación, los avisos de la app funcionan.',
  'el sitio {0}',
  'la base {0}',
  'la carpeta {0}',
  'No se subió {0}.',
  'No se subió el respaldo de {0}',
  'Míralo en Más, Copias en la nube.',
  'La nube no aceptó el usuario o la contraseña.',
  'Si usas verificación en dos pasos, crea una contraseña de aplicación en la nube y escríbela aquí.',
  'Esa nube no dejó crear una contraseña de aplicación.',
  'Créala tú en Configuración, Seguridad, y escríbela aquí en lugar de la de tu cuenta.',
  'No cabe en el espacio que te queda. Guarda menos copias, quita algo de la lista o amplía tu plan.',
  'La nube respondió con el error {0}.',
  'El archivo cambió mientras se subía.',
  'No se pudo hablar con la nube. Se vuelve a intentar en una hora.',
  'Tu nube está casi llena',
  'Lleva {0} % usado. Cuando se llene, los respaldos nuevos dejarán de subirse.',
  'Revisa los datos: la dirección debe empezar con https://, y hacen falta el usuario y la contraseña.',
  'No se pudo entrar a {0}. Revisa la dirección: tiene que ser la de Pixqui Cloud u otro Nextcloud.',
  'El servidor no pudo crear la llave.',
  'Cambió a dónde van tus respaldos',
  'Ahora se copian, cifrados, en {0}, en la cuenta {1}. Si no fuiste tú, revisa qué teléfonos están enlazados.',
  'La llave cambió. Vuelve a conectar la cuenta.',
  'Se pueden guardar de 1 a 30 copias de cada cosa.',
  'Esa copia ya no está en la lista.',
  'Esa no es la llave de esta copia.',
  'Ya se está recuperando otra copia.',
  'Esa copia ya no está en la nube.',
  'No hay espacio suficiente en el disco del servidor.',
  'No se pudo traer la copia. Vuelve a intentar.',
  'archivos .env con claves',
  'repositorios git expuestos',
  'credenciales de AWS',
  'llaves de SSH',
  'copias de la configuración de WordPress',
  'volcados de bases de datos',
  'Si ofreces archivos .sql para descargar, dejarán de abrir.',
  'volcados comprimidos de bases de datos',
  'Si ofreces archivos .sql.gz para descargar, dejarán de abrir.',
  'copias de seguridad de archivos',
  'ejecución de código por phpunit',
  'ataques de contraseñas a WordPress por xmlrpc',
  'No la apliques si usas Jetpack o la app móvil de WordPress.',
  'Cloudflare no dio permiso. Revisa que el token incluya ese dominio y los permisos que pide la app.',
  'Cloudflare pidió esperar. Vuelve a intentar en unos minutos.',
  'Cloudflare no aceptó el cambio: {0}',
  'No se pudo conectar con Cloudflare desde el servidor.',
  'Se cortó la conexión con Cloudflare.',
  'Alguien cambió la regla de Mictlan en Cloudflare. No la toco: bórrala o déjala como estaba y vuelve a intentar.',
  'tus sitios',
  'Arrancó y se detuvo enseguida, con código {0}. Mira sus registros.',
  'Docker no contesta. Revisa que esté corriendo en el servidor.',
  'Ese contenedor ya no existe.',
  'El puerto {0} ya está ocupado en el servidor.',
  'Este contenedor manda sus registros a otro lado y Docker no los puede leer.',
  'Docker contestó: {0}',
  'Está tardando. Docker sigue en ello; actualiza en un momento para ver cómo quedó.',
  'Archivo expuesto en {0}',
  'Cualquiera puede descargar {0}, y un bot ya lo pidió. Bórralo de la carpeta pública o bloquéalo ahora, y cambia las contraseñas y claves que contenga.',
  '{0} y {1} más',
  'Alguien, a través de Cloudflare, probó direcciones y accesos típicos de un ataque.',
  '{0} probó direcciones y accesos típicos de un ataque.',
  'Un bot encontró algo en {0}',
  'Buscan fallos en {0}: revisa WordPress',
  'Buscan fallos en {0}: revisa una dirección',
  'Buscan fallos en {0}: falta comprobar',
  'Buscaron fallos en {0} y no encontraron nada',
  'El sitio lo rechazó o contestó con su página normal. No tienes que hacer nada.',
  'Descargable: {0}. Quítalo ya y cambia sus claves.',
  'Hubo un acceso a WordPress que parece correcto. Si no fuiste tú, cambia la contraseña.',
  'Abre {0}: contesta algo que no es tu página normal.',
  'No se pudo saber qué obtuvo en {0} de sus intentos.',
  'Usó xmlrpc.php, y el registro no dice si acertó una contraseña.',
  'Eso ya no existe en el servidor.',
  'Eso no se puede abrir desde la app.',
  'El servidor no pudo leerlo.',
  'El servidor estuvo caído',
  'Dejó de responder durante {0} y volvió a arrancar.',
  'Las alertas estuvieron apagadas',
  'Mictlan no vigiló el servidor durante {0}.',
  '{0} minuto',
  '{0} minutos',
  '{0} hora',
  '{0} horas',
  '{0} día',
  '{0} días',
  'CPU muy alta',
  'Lleva 5 minutos por encima del {0} %.',
  'Memoria casi llena',
  'Lleva 3 minutos por encima del {0} %.',
  'Disco casi lleno',
  'Disco {0} casi lleno',
  'Pasó del {0} %. Si se llena, los sitios y las bases de datos pueden fallar.',
  '{0} se detuvo',
  'Lo que dependa de {0} no está funcionando.',
  '{0} volvió',
  'Está en marcha otra vez.',
  'El servidor estuvo sin internet',
  'Duró {0}. En ese tiempo nadie pudo entrar desde afuera.',
  'Intentan entrar por {0}',
  '{0} falló la contraseña {1} veces en 10 minutos.',
  'Ataque de contraseñas por {0}',
  'Van {0} intentos fallidos en 10 minutos, sumando todos los orígenes.',
  'Entraron por {0} tras fallar varias veces',
  '{0} entró como {1} después de {2} intentos fallidos. Si no fuiste tú, cambia la contraseña ya.',
  'Acceso nuevo por {0}',
  'Entró {0} desde {1}, que no se había visto antes.',
  'Tráfico fuera de lo normal',
  '{0} recibió {1} peticiones en un minuto. Puede ser un ataque para saturarlo.',
  'fail2ban bloqueó un ataque',
  'Bloqueó {0} ({1}). Bloqueos en la última hora: {2}.',
  'Si lees esto, las alertas llegarán por aquí.',
  'Ese canal está apagado.',
  'dirección no válida',
  'sin respuesta: {0}',
  'El servicio lo rechazó ({0}): {1}',
  'Claude propone una regla para {0}',
  'Bloquearía {0}. Ábrela en Mictlan para aplicarla o descartarla.',
  'Claude no completó la propuesta ({0}).',
  'Claude contestó algo que no se entiende.',
  'No se pudo conectar con Claude desde el servidor.',
  'Claude no aceptó la clave de API.',
  'Tu cuenta de Claude no tiene acceso al modelo {0}',
  'Claude está saturado o llegaste a tu límite de uso.',
  'Claude rechazó la petición ({0}). Revisa que tu cuenta tenga saldo.',
  'Esa propuesta ya cambió. Actualiza la pantalla.',
  'Falta el token de Cloudflare.',
  'La clave de Claude empieza con sk-ant-.',
  'El token de Cloudflare no tiene la forma correcta.',
  'Ese token no ve ningún dominio. Dale permiso Zone, Read.',
  'No encontré la configuración de este sitio en Nginx ni en Apache.',
  'No se pudo leer el registro de errores.',
  'Este sitio no guarda un registro de visitas propio. Actívalo en su configuración para ver el tráfico.',
  'No se pudo leer el registro de visitas.',
  'Venció el SSL de {0}',
  'Los visitantes ven un aviso de sitio no seguro, o no pueden entrar.',
  'El SSL de {0} vence en menos de una hora',
  'El SSL de {0} vence en {1}',
  'Al vencer, los visitantes verán un aviso de sitio no seguro.',
  'aaPanel ya debió renovarlo solo; puedes intentarlo desde la app.',
  'Es de {0}: se renueva donde lo sacaste.',
  'Revisa certbot en el servidor.',
  'Este certificado no se puede renovar desde la app.',
  'Ya se está renovando el de {0}. Espera a que termine.',
  'Se renovó el SSL de {0}',
  'Quedó instalado en el sitio.',
  'No se pudo renovar el SSL de {0}',
  'aaPanel no pudo renovarlo.',
  'aaPanel sacó el certificado nuevo, pero no pudo instalarlo en el sitio. Hazlo desde el panel, en el sitio, SSL.',
  'aaPanel no tiene los datos para renovar este certificado. Sácalo de nuevo desde el panel, en el sitio, SSL, Let\'s Encrypt.',
  'Falta 127.0.0.1 en las direcciones permitidas de la API de aaPanel. Pulsa «Permitir a Mictlan» en el plugin.',
  'La API de aaPanel está apagada. Enciéndela con el botón del plugin.',
  'No contestó a tiempo; revisa en unos minutos si ya cambió la fecha.',
  'Let\'s Encrypt no da más certificados a este dominio por ahora. Prueba mañana.',
  'El dominio no apunta a ningún servidor; revisa su DNS.',
  'Let\'s Encrypt no pudo entrar al sitio para comprobar que es tuyo. Revisa que el dominio llegue a este servidor por http.',
  'Mira el motivo en aaPanel, en el registro de Let\'s Encrypt.',
  'Una sola vez',
  'Cada {0} segundos',
  'Cada minuto',
  'Cada {0} minutos',
  'Cada hora, en el minuto {0}',
  'Cada {0} horas, en el minuto {1}',
  'Todos los días a las {0}',
  'Todos los días a la {0}',
  'Cada día a las {0}',
  'Cada día a la {0}',
  'Cada {0} días a las {1}',
  'Cada {0} días a la {1}',
  'Los {0} a las {1}',
  'Los {0} a la {1}',
  'lunes',
  'martes',
  'miércoles',
  'jueves',
  'viernes',
  'sábados',
  'domingos',
  'El día {0} de cada mes a las {1}',
  'El día {0} de cada mes a la {1}',
  'Por ahora las tareas programadas solo se ven en servidores con aaPanel.',
  'No se pudieron leer las tareas de aaPanel.',
  'No se pudo leer el registro de la tarea.',
  'El programa de aaPanel se detuvo a la mitad. Pasa cuando ya no existe lo que había que respaldar.',
  'Falló un respaldo de tus sitios',
  'Falló un respaldo de tus bases de datos',
  'Falló el respaldo del sitio {0}',
  'Falló el respaldo de la base {0}',
  'Falló el respaldo de {0}',
  'No hay espacio suficiente en el disco.',
  'El disco ya no admite más archivos.',
  'No se pudo subir la copia a la nube.',
  'No se pudo exportar la base de datos.',
  'No se pudieron comprimir los archivos.',
  'La base de datos está vacía.',
  'Ya no existe lo que había que respaldar.',
  'aaPanel dice: {0}',
  'Hay otro error en el registro.',
  'Hay otros {0} errores en el registro.',
  'Míralo en Más, Tareas programadas.',
  'La llave del teléfono no es válida.',
  'El servidor no pudo guardar la petición.',
  'La terminal no está permitida para este teléfono.',
  'Hay demasiadas terminales abiertas en este servidor.',
  'Se abrió la terminal',
  'Desde {0}. Si no fuiste tú, quita ese teléfono en el plugin Mictlan de tu panel.',
  'un teléfono enlazado',
  'Rechacé una terminal',
  'Con el acceso de {0} quisieron abrir la terminal sin la llave de ese teléfono. Quítalo en el plugin Mictlan de tu panel y vuelve a enlazarlo.',
];
