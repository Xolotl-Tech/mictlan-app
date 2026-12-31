import 'models.dart';
import 'panel_http.dart';
import '../l10n.dart';

/// Un sitio, base o carpeta que aaPanel respalda, con su respaldo más nuevo.
class BackupItem {
  const BackupItem({
    required this.id,
    required this.kind,
    required this.name,
    required this.size,
    required this.time,
    this.skip = false,
  });
  final String id;
  final String kind;
  final String name;
  final int size;
  final DateTime time;

  /// No se sube a la nube.
  final bool skip;

  String get kindLabel => switch (kind) {
    'site' => tr('Sitio'),
    'database' => tr('Base de datos'),
    _ => tr('Carpeta'),
  };
}

/// Una copia cifrada que ya está en la nube.
class CloudCopy {
  const CloudCopy({
    required this.id,
    required this.item,
    required this.file,
    required this.size,
    required this.time,
    required this.recipient,
  });
  final String id;
  final String item;
  final String file;
  final int size;
  final DateTime time;

  /// Con qué llave se cifró: su parte pública.
  final String recipient;

  /// Sin el tipo que lleva delante.
  String get name => item.substring(item.indexOf('/') + 1);
}

/// La última vez que se trajo una copia de vuelta.
class CloudRestore {
  const CloudRestore({
    required this.copy,
    required this.busy,
    this.path = '',
    this.error = '',
  });
  final String copy;
  final bool busy;
  final String path;
  final String error;
}

class CloudBackups {
  const CloudBackups({
    this.on = false,
    this.url = '',
    this.login = '',
    this.recipient = '',
    this.keep = 3,
    this.used = 0,
    this.total = 0,
    this.error = '',
    this.busy = '',
    this.done = 0,
    this.items = const [],
    this.copies = const [],
    this.restore,
    this.key,
    this.exchange = false,
  });

  final bool on;
  final String url;
  final String login;
  final String recipient;
  final int keep;

  /// Espacio de la cuenta, en bytes. [total] es 0 si no tiene límite.
  final int used;
  final int total;
  final String error;

  /// Qué se está subiendo, y cuánto lleva en porcentaje.
  final String busy;
  final int done;
  final List<BackupItem> items;
  final List<CloudCopy> copies;
  final CloudRestore? restore;

  /// La llave para abrir las copias. Solo llega al crearla: el servidor no la
  /// guarda.
  final String? key;

  /// El servidor cambia la contraseña de la cuenta por una de aplicación. Uno
  /// anterior la guardaría tal cual: a ese no se le debe dar.
  final bool exchange;

  static DateTime _time(Object? v) =>
      DateTime.fromMillisecondsSinceEpoch((v! as int) * 1000);

  factory CloudBackups.fromJson(Map<String, dynamic> j) => CloudBackups(
    on: j['on'] as bool,
    url: j['url'] as String,
    login: j['login'] as String,
    recipient: j['recipient'] as String,
    keep: j['keep'] as int,
    used: j['used'] as int,
    total: j['total'] as int,
    error: trServer(j['error'] as String),
    busy: j['busy'] as String,
    done: j['done'] as int,
    items: [
      for (final i in (j['items'] as List).cast<Map>())
        BackupItem(
          id: i['id'] as String,
          kind: i['kind'] as String,
          name: i['name'] as String,
          size: i['size'] as int,
          time: _time(i['time']),
          skip: i['skip'] as bool,
        ),
    ],
    copies: [
      for (final c in (j['copies'] as List).cast<Map>())
        CloudCopy(
          id: c['id'] as String,
          item: c['item'] as String,
          file: c['file'] as String,
          size: c['size'] as int,
          time: _time(c['time']),
          recipient: c['recipient'] as String,
        ),
    ]..sort((a, b) => b.time.compareTo(a.time)),
    restore: switch (j['restore']) {
      final Map r => CloudRestore(
        copy: r['copy'] as String,
        busy: r['busy'] as bool,
        path: r['path'] as String? ?? '',
        error: trServer(r['error'] as String? ?? ''),
      ),
      _ => null,
    },
    key: j['key'] as String?,
    exchange: j['exchange'] == true,
  );
}

/// Copias de los respaldos en Pixqui Cloud u otro Nextcloud. Las cifra y las
/// sube Mictlan en el servidor.
class BackupsClient {
  BackupsClient(ServerConfig config)
    : assert(config.link != null),
      _http = PanelHttp(config),
      _base = config.link!.path('backups/');

  final PanelHttp _http;
  final String _base;

  void close() => _http.close();

  Future<CloudBackups> fetch() => _call('GET', '');

  /// Comprueba la cuenta y, si hace falta, crea la llave. No sube nada hasta
  /// [start]. [password] puede ser la de la cuenta solo si
  /// [CloudBackups.exchange]; si no, una de aplicación.
  Future<CloudBackups> connect({
    required String url,
    required String login,
    required String password,
  }) => _call(
    'PUT',
    'account',
    json: {'url': url, 'login': login, 'password': password},
    timeout: const Duration(seconds: 45),
  );

  Future<CloudBackups> start(String recipient) =>
      _call('POST', 'start', json: {'recipient': recipient});

  Future<CloudBackups> settings({
    required int keep,
    required List<String> skip,
  }) => _call('PUT', 'settings', json: {'keep': keep, 'skip': skip});

  Future<CloudBackups> runNow() => _call('POST', 'run');

  /// Deja de subir y olvida la cuenta. Lo que está en la nube se queda.
  Future<CloudBackups> stop() => _call('POST', 'stop');

  Future<CloudBackups> restore(String id, String key) =>
      _call('POST', 'restore', json: {'id': id, 'key': key});

  Future<CloudBackups> _call(
    String method,
    String path, {
    Object? json,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final body = (await _http.send(
      method,
      '$_base$path',
      json: json,
      timeout: timeout,
    )).json;
    if (body is Map) {
      if (body['copies'] is List) return CloudBackups.fromJson(body.cast());
      if (body['error'] case final String error) {
        throw PanelException(trServer(error));
      }
    }
    throw PanelException(
      tr(
        'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para guardar copias en la nube.',
      ),
    );
  }
}
