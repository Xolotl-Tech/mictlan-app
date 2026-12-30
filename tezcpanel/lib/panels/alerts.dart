import 'models.dart';
import 'panel_http.dart';

/// Alertas que detecta tezca-link junto al panel.
enum AlertKind {
  outage('Caídas', 'Servidor apagado o sin internet'),
  attack('Ataques', 'Contraseñas, sitios y tráfico fuera de lo normal'),
  login('Accesos', 'Alguien entra por SSH desde un lugar nuevo'),
  service('Servicios', 'Se detiene Nginx, MySQL, PHP u otro'),
  disk('Disco', 'Se está llenando'),
  cpu('CPU', 'Pasa varios minutos muy alta'),
  memory('Memoria', 'Pasa varios minutos casi llena'),

  /// Pruebas, y tipos que un servidor más nuevo conozca y esta app no.
  other('Otras', '');

  const AlertKind(this.label, this.detail);
  final String label;
  final String detail;

  static AlertKind parse(Object? v) => values.asNameMap()[v] ?? AlertKind.other;
}

enum AlertLevel {
  critical,
  warning,
  info;

  static AlertLevel parse(Object? v) => values.asNameMap()[v] ?? warning;
}

class ServerAlert {
  const ServerAlert({
    required this.id,
    required this.time,
    required this.kind,
    required this.level,
    required this.title,
    required this.body,
    this.ip,
    this.service,
  });

  final int id;
  final DateTime time;
  final AlertKind kind;
  final AlertLevel level;
  final String title;
  final String body;

  /// Con qué se puede responder, si se puede.
  final String? ip;
  final String? service;

  factory ServerAlert.fromJson(Map<String, dynamic> j) => ServerAlert(
    id: j['id'] as int,
    time: DateTime.parse(j['time'] as String).toLocal(),
    kind: AlertKind.parse(j['kind']),
    level: AlertLevel.parse(j['level']),
    title: j['title'] as String,
    body: j['body'] as String,
    ip: j['ip'] as String?,
    service: j['service'] as String?,
  );
}

class AlertSettings {
  const AlertSettings({
    this.muted = const {},
    this.disk = 90,
    this.cpu = 90,
    this.memory = 90,
  });

  /// Nombres de [AlertKind] apagados.
  final Set<String> muted;
  final int disk;
  final int cpu;
  final int memory;

  AlertSettings copyWith({
    Set<String>? muted,
    int? disk,
    int? cpu,
    int? memory,
  }) => AlertSettings(
    muted: muted ?? this.muted,
    disk: disk ?? this.disk,
    cpu: cpu ?? this.cpu,
    memory: memory ?? this.memory,
  );

  Map<String, dynamic> toJson() => {
    'muted': muted.toList(),
    'disk': disk,
    'cpu': cpu,
    'memory': memory,
  };

  factory AlertSettings.fromJson(Map<String, dynamic> j) => AlertSettings(
    muted: (j['muted'] as List).cast<String>().toSet(),
    disk: j['disk'] as int,
    cpu: j['cpu'] as int,
    memory: j['memory'] as int,
  );
}

/// Datos de cada canal, tal como los guarda el servidor. Los secretos llegan
/// tapados, y devolverlos tapados significa «sin cambios».
typedef AlertChannels = Map<String, Map<String, dynamic>>;

class AlertState {
  const AlertState({
    required this.alerts,
    required this.settings,
    required this.channels,
  });

  /// De la más nueva a la más vieja.
  final List<ServerAlert> alerts;
  final AlertSettings settings;
  final AlertChannels channels;

  int get newest => alerts.isEmpty ? 0 : alerts.first.id;

  factory AlertState.fromJson(Map<String, dynamic> j) => AlertState(
    alerts: [
      for (final a in j['alerts'] as List)
        ServerAlert.fromJson((a as Map).cast()),
    ],
    settings: AlertSettings.fromJson((j['settings'] as Map).cast()),
    channels: {
      for (final e in (j['channels'] as Map).entries)
        e.key as String: (e.value as Map).cast<String, dynamic>(),
    },
  );
}

class AlertsClient {
  AlertsClient(ServerConfig config)
    : assert(config.link != null),
      _http = PanelHttp(config);

  final PanelHttp _http;
  static const _base = '/_tezca/alerts/';

  void close() => _http.close();

  /// Con [wait], el servidor contesta en cuanto haya algo posterior a
  /// [after], o al agotarse la espera.
  Future<AlertState> fetch({int after = 0, Duration wait = Duration.zero}) =>
      _call(
        'GET',
        '',
        query: {
          if (wait > Duration.zero) ...{
            'after': '$after',
            'wait': '${wait.inSeconds}',
          },
        },
        timeout: const Duration(seconds: 20) + wait,
      );

  Future<AlertState> saveSettings(AlertSettings s) =>
      _call('PUT', 'settings', json: s.toJson());

  Future<AlertState> saveChannels(AlertChannels c) =>
      _call('PUT', 'channels', json: c);

  /// [channel] es `app`, `telegram`, `whatsapp` o `slack`.
  Future<AlertState> test(String channel) =>
      _call('POST', 'test/$channel', timeout: const Duration(seconds: 40));

  Future<AlertState> _call(
    String method,
    String path, {
    Map<String, String>? query,
    Object? json,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final res = await _http.send(
      method,
      '$_base$path',
      query: query == null || query.isEmpty ? null : query,
      json: json,
      timeout: timeout,
    );
    final body = res.json;
    if (body is Map) {
      if (body['alerts'] is List && body['settings'] is Map) {
        return AlertState.fromJson(body.cast());
      }
      if (body['error'] case final String error) throw PanelException(error);
    }
    // Un tezca-link anterior a las alertas le pasa la petición al panel.
    throw const PanelException(
      'Este servidor todavía no vigila alertas. Actualiza tezca-link con el '
      'instalador más reciente.',
    );
  }
}
