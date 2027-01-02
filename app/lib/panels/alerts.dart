import 'docker.dart';
import 'history.dart';
import 'link.dart';
import 'models.dart';
import 'panel_http.dart';
import 'server_logs.dart';
import 'traffic.dart';
import '../l10n.dart';

/// Alertas que detecta Mictlan junto al panel.
enum AlertKind {
  outage('Caídas', 'Servidor apagado o sin internet'),
  attack('Ataques', 'Contraseñas, sitios y tráfico fuera de lo normal'),
  login('Accesos', 'Alguien entra por SSH desde un lugar nuevo'),
  service('Servicios', 'Se detiene Nginx, MySQL, PHP u otro'),
  disk('Disco', 'Se está llenando'),
  cpu('CPU', 'Pasa varios minutos muy alta'),
  memory('Memoria', 'Pasa varios minutos casi llena'),
  ssl('SSL', 'El certificado de un sitio está por vencer'),
  backup('Respaldos', 'Falla uno programado en aaPanel'),

  /// Pruebas, y tipos que un servidor más nuevo conozca y esta app no.
  other('Otras', '');

  const AlertKind(this._label, this._detail);
  final String _label;
  String get label => tr(_label);
  final String _detail;
  String get detail => tr(_detail);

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
    this.rule,
    this.cert,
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

  /// Id de la [RuleProposal] de la que habla.
  final int? rule;

  /// Sitio cuyo certificado se puede renovar.
  final String? cert;

  factory ServerAlert.fromJson(Map<String, dynamic> j) => ServerAlert(
    id: j['id'] as int,
    time: DateTime.parse(j['time'] as String).toLocal(),
    kind: AlertKind.parse(j['kind']),
    level: AlertLevel.parse(j['level']),
    title: trServer(j['title'] as String),
    body: trServer(j['body'] as String),
    ip: j['ip'] as String?,
    service: j['service'] as String?,
    rule: j['rule'] as int?,
    cert: j['cert'] as String?,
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

/// Por qué un certificado no se renueva desde la app.
enum CertificateProblem {
  issuer('No es de Let’s Encrypt: se renueva donde lo sacaste.'),
  panel('Lo renueva certbot en el servidor, no la app.'),
  early('');

  const CertificateProblem(this._text);
  final String _text;
  String get text => tr(_text);

  static CertificateProblem? parse(Object? v) =>
      v == null ? null : values.asNameMap()[v] ?? issuer;
}

/// Certificado SSL que sirve un sitio.
class SiteCertificate {
  const SiteCertificate({
    required this.site,
    required this.domains,
    required this.expires,
    this.problem,
    this.busy = false,
    this.error = '',
  });

  final String site;
  final List<String> domains;
  final DateTime expires;

  /// Nulo si se puede renovar.
  final CertificateProblem? problem;
  final bool busy;

  /// Por qué falló la última renovación.
  final String error;

  factory SiteCertificate.fromJson(Map<String, dynamic> j) => SiteCertificate(
    site: j['site'] as String,
    domains: (j['domains'] as List).cast(),
    expires: DateTime.parse(j['notAfter'] as String),
    problem: CertificateProblem.parse(j['problem']),
    busy: j['busy'] == true,
    error: trServer(j['error'] as String? ?? ''),
  );
}

enum RuleStatus {
  pending,
  applied,
  undone,
  dismissed;

  static RuleStatus parse(Object? v) => values.asNameMap()[v] ?? dismissed;
}

/// Regla de Cloudflare que propone Claude. El servidor la arma con piezas
/// fijas; de Claude solo es [text].
class RuleProposal {
  const RuleProposal({
    required this.id,
    required this.site,
    required this.zone,
    required this.blocks,
    required this.text,
    required this.status,
    this.warnings = const [],
    this.matched,
    this.total,
    this.days,
  });

  final int id;
  final String site;

  /// Dominio de Cloudflare: la regla vale también para sus subdominios.
  final String zone;
  final List<String> blocks;
  final String text;
  final RuleStatus status;
  final List<String> warnings;

  /// Visitas que habría parado, de cuántas y en cuántos días. Nulos si el
  /// token no puede ver el tráfico.
  final int? matched;
  final int? total;
  final int? days;

  factory RuleProposal.fromJson(Map<String, dynamic> j) => RuleProposal(
    id: j['id'] as int,
    site: j['site'] as String,
    zone: j['zone'] as String,
    blocks: [for (final b in j['blocks'] as List) trServer(b as String)],
    text: j['text'] as String,
    status: RuleStatus.parse(j['status']),
    warnings: [for (final w in j['warnings'] as List) trServer(w as String)],
    matched: j['matched'] as int?,
    total: j['total'] as int?,
    days: j['days'] as int?,
  );
}

class AlertRules {
  const AlertRules({
    this.claude = '',
    this.cloudflare = '',
    this.zones = const [],
    this.used = 0,
    this.limit = 0,
    this.problem = '',
    this.proposals = const [],
  });

  /// Claves tapadas, o vacías si faltan.
  final String claude;
  final String cloudflare;
  final List<String> zones;

  /// Consultas a Claude de hoy, y cuántas se permiten.
  final int used;
  final int limit;
  final String problem;
  final List<RuleProposal> proposals;

  bool get on => claude.isNotEmpty && cloudflare.isNotEmpty;

  factory AlertRules.fromJson(Map<String, dynamic> j) => AlertRules(
    claude: j['claude'] as String,
    cloudflare: j['cloudflare'] as String,
    zones: (j['zones'] as List).cast(),
    used: j['used'] as int,
    limit: j['limit'] as int,
    problem: trServer(j['problem'] as String),
    proposals: [
      for (final p in j['proposals'] as List)
        RuleProposal.fromJson((p as Map).cast()),
    ],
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
    this.rules,
  });

  /// De la más nueva a la más vieja.
  final List<ServerAlert> alerts;
  final AlertSettings settings;
  final AlertChannels channels;

  /// Nulo si el servidor es anterior a las reglas.
  final AlertRules? rules;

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
    rules: j['rules'] is Map
        ? AlertRules.fromJson((j['rules'] as Map).cast())
        : null,
  );
}

class AlertsClient {
  AlertsClient(ServerConfig config)
    : assert(config.link != null),
      _http = PanelHttp(config),
      _base = config.link!.path('alerts/'),
      _sslBase = config.link!.path('ssl/'),
      _historyPath = config.link!.path('metrics/'),
      _link = config.link!;

  final PanelHttp _http;
  final String _base;
  final String _sslBase;
  final String _historyPath;
  final PanelLink _link;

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

  /// Vacías, apagan las propuestas. El servidor las comprueba al guardar.
  Future<AlertState> saveRuleKeys({
    required String claude,
    required String cloudflare,
  }) => _call(
    'PUT',
    'rules/keys',
    json: {'claude': claude, 'cloudflare': cloudflare},
    timeout: const Duration(seconds: 90),
  );

  /// [action] es `apply`, `undo` o `dismiss`.
  Future<AlertState> rule(int id, String action) =>
      _call('POST', 'rules/$id/$action', timeout: const Duration(seconds: 70));

  Future<History> history(HistoryRange range) async {
    final body = (await _http.send(
      'GET',
      _historyPath,
      query: {'range': range.name},
    )).json;
    if (body is Map && body['points'] is List) {
      return History.fromJson(body.cast());
    }
    throw PanelException(
      tr('Este servidor todavía no guarda historial. Actualiza Mictlan en él.'),
    );
  }

  Future<DockerState> docker() async =>
      DockerState.fromJson(await _extra('GET', 'docker/', 'containers'));

  /// Detener puede tardar: Docker le da tiempo al programa para cerrar.
  Future<DockerState> dockerControl(String id, DockerAction action) async =>
      DockerState.fromJson(
        await _extra(
          'POST',
          'docker/$id/${action.name}',
          'containers',
          timeout: const Duration(seconds: 70),
        ),
      );

  Future<List<LogLine>> dockerLogs(String id) => _lines('docker/$id/logs');

  Future<List<PanelTask>> tasks() async => [
    for (final t in (await _extra('GET', 'tasks/', 'tasks'))['tasks']! as List)
      PanelTask.fromJson((t as Map).cast()),
  ];

  Future<List<LogLine>> taskLog(String id) =>
      _lines('tasks/${Uri.encodeComponent(id)}/log');

  /// Lo último que Nginx o Apache anotaron como error de un sitio.
  Future<List<LogLine>> siteErrors(String site) =>
      _lines('errors/', query: {'site': site});

  /// Con qué está hecho cada sitio, por su nombre. Solo trae los que el
  /// servidor pudo averiguar.
  Future<Map<String, SiteTech>> siteTechs() async {
    final sites = (await _extra('GET', 'tech/', 'sites'))['sites']! as List;
    final techs = SiteTech.values.asNameMap();
    return {
      for (final s in sites)
        if (s case {'name': final String name, 'tech': final String tech})
          name: ?techs[tech],
    };
  }

  /// Un registro de visitas grande puede tardar en leerse.
  Future<SiteTraffic> siteTraffic(String site, HistoryRange range) async =>
      SiteTraffic.fromJson(
        await _extra(
          'GET',
          'traffic/',
          'points',
          query: {'site': site, 'range': range.name},
          timeout: const Duration(seconds: 60),
        ),
      );

  /// Lo mismo, pero solo de una dirección y con su detalle.
  Future<SiteTraffic> visitorTraffic(
    String site,
    String ip,
    HistoryRange range,
  ) async {
    final body = await _extra(
      'GET',
      'traffic/',
      'points',
      query: {'site': site, 'range': range.name, 'ip': ip},
      timeout: const Duration(seconds: 60),
    );
    // La 2.7.0 no conoce «ip» y contesta con todo el sitio.
    if (body['detail'] is! Map) {
      throw PanelException(
        tr(
          'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para ver esto.',
        ),
      );
    }
    return SiteTraffic.fromJson(body);
  }

  Future<List<LogLine>> _lines(
    String path, {
    Map<String, String>? query,
  }) async => [
    for (final l
        in (await _extra('GET', path, 'lines', query: query))['lines']! as List)
      LogLine.fromJson((l as Map).cast()),
  ];

  /// Lo que atiende Mictlan además de las alertas. [field] es la lista que
  /// debe traer: un servidor anterior le pasa la petición al panel.
  Future<Map<String, Object?>> _extra(
    String method,
    String path,
    String field, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final body = (await _http.send(
      method,
      _link.path(path),
      query: query,
      timeout: timeout,
    )).json;
    if (body is Map) {
      if (body[field] is List) return body.cast();
      if (body['error'] case final String error) {
        throw PanelException(trServer(error));
      }
    }
    throw PanelException(
      tr(
        'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para ver esto.',
      ),
    );
  }

  Future<List<SiteCertificate>> certificates() => _ssl('GET', '');

  /// Solo la empieza: tarda minutos y sigue aunque se cierre la app. Cómo va
  /// se ve en [certificates].
  Future<List<SiteCertificate>> renewCertificate(String site) =>
      _ssl('POST', 'renew', json: {'site': site});

  Future<List<SiteCertificate>> _ssl(
    String method,
    String path, {
    Object? json,
  }) async {
    final body = (await _http.send(method, '$_sslBase$path', json: json)).json;
    if (body is Map) {
      if (body['certificates'] case final List list) {
        return [
          for (final c in list) SiteCertificate.fromJson((c as Map).cast()),
        ];
      }
      if (body['error'] case final String error) {
        throw PanelException(trServer(error));
      }
    }
    throw PanelException(
      tr(
        'Este servidor todavía no revisa los certificados. Actualiza Mictlan en él.',
      ),
    );
  }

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
      if (body['error'] case final String error) {
        throw PanelException(trServer(error));
      }
    }
    // Un servidor anterior a las alertas le pasa la petición al panel.
    throw PanelException(
      tr(
        'Este servidor todavía no vigila alertas. Actualiza Mictlan con el instalador más reciente.',
      ),
    );
  }
}
