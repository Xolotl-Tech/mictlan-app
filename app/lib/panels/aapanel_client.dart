import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'models.dart';
import 'panel_client.dart';
import 'panel_http.dart';
import '../l10n.dart';

/// Cliente de la API de aaPanel.
///
/// Cada petición va firmada con `md5(request_time + md5(clave))`; el panel
/// además exige que la IP del teléfono esté en su lista blanca.
/// Referencia: `class/common.py` (get_sk) y `class_v2/` en aaPanel/aaPanel.
class AaPanelClient implements PanelClient {
  AaPanelClient(ServerConfig config, {DateTime Function()? now})
    : _http = PanelHttp(config),
      _keyHash = config.signedByServer ? null : _md5(config.secret.trim()),
      _now = now ?? DateTime.now;

  final PanelHttp _http;

  /// Null si firma el servidor.
  final String? _keyHash;
  final DateTime Function() _now;

  /// `/v2` en versiones actuales; vacío en las antiguas. Se detecta una vez.
  String? _prefix;

  static String _md5(String s) => md5.convert(utf8.encode(s)).toString();

  @override
  bool get canToggleSites => true;
  @override
  bool get canReboot => true;
  @override
  void close() => _http.close();

  Future<Object?> _raw(
    String prefix,
    String path,
    String action,
    Map<String, String> params,
    Duration timeout,
  ) async {
    final time = '${_now().millisecondsSinceEpoch}';
    final res = await _http.send(
      'POST',
      '$prefix$path',
      query: {'action': action},
      form: {
        ...params,
        if (_keyHash != null) ...{
          'request_time': time,
          'request_token': _md5('$time$_keyHash'),
        },
      },
      headers: {if (_keyHash == null) 'X-Mictlan-Sign': '1'},
      timeout: timeout,
    );
    if (res.status >= 500) {
      throw PanelException(
        tr('aaPanel devolvió un error interno ({0}).', [res.status]),
      );
    }
    final body = res.json;
    if (body == null) {
      // Con la API apagada, aaPanel contesta con su página 404 o de acceso.
      throw const _NotApi();
    }
    return _unwrap(body);
  }

  /// v2 envuelve en `{status: 0|-1, message}`; las versiones antiguas
  /// devuelven el dato directo, o `{status: false, msg}` si algo falla.
  static Object? _unwrap(Object body) {
    if (body is! Map) return body;
    final status = body['status'];
    final failed = status == false || status == -1;
    if (failed) {
      final message = body['message'];
      final text = message is Map
          ? message['result'] ?? message['msg'] ?? message['error_msg']
          : message ?? body['msg'];
      throw PanelException(_explain('${text ?? tr('Error desconocido')}'));
    }
    if (status == 0 && body.containsKey('message')) return body['message'];
    return body;
  }

  static String _explain(String raw) {
    final text = plainText(raw);
    // Con el enlace, quien llega al panel es el propio servidor. En la 8.x el
    // texto es otro, pero también termina con la dirección.
    if (RegExp(r'\[127(\.\d+){3}\]$').hasMatch(text)) {
      return tr(
        'aaPanel no deja entrar a Mictlan. En tu panel abre el plugin Mictlan y toca Permitir a Mictlan, o agrega 127.0.0.1 en Settings, API interface, IP whitelist.',
      );
    }
    final ip = RegExp(r'IP validation failed.*?\[([^\]]+)\]').firstMatch(text);
    if (ip != null) {
      return tr(
        'aaPanel bloqueó la IP de este teléfono ({0}). Agrégala en aaPanel, Settings, API interface, IP whitelist.',
        [ip[1]],
      );
    }
    if (text.contains('Secret key verification failed')) {
      return tr('La clave de API no es correcta.');
    }
    if (text.contains('consecutive verification failures')) {
      return tr(
        'aaPanel bloqueó este teléfono durante 1 hora por demasiados intentos fallidos.',
      );
    }
    if (text.contains('system firewall is not open')) {
      return tr(
        'El firewall del servidor está apagado. Actívalo en aaPanel, Security.',
      );
    }
    if (text.contains('exists in block list')) {
      return tr('Esa dirección ya estaba bloqueada.');
    }
    return text;
  }

  Future<Object?> _call(
    String path,
    String action, {
    Map<String, String> params = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    try {
      final prefix = _prefix ??= await _detectPrefix();
      return await _raw(prefix, path, action, params, timeout);
    } on _NotApi {
      if (_keyHash == null) {
        throw PanelException(
          tr(
            'El servidor no pudo entrar a aaPanel sin la clave. Actualiza el plugin Mictlan en tu panel.',
          ),
        );
      }
      throw PanelException(
        tr(
          'aaPanel no respondió como API. Actívala en Settings, API interface, y revisa la dirección y el puerto.',
        ),
      );
    }
  }

  Future<String> _detectPrefix() async {
    for (final prefix in const ['/v2', '']) {
      try {
        final r = await _raw(
          prefix,
          '/system',
          'GetSystemTotal',
          const {},
          const Duration(seconds: 20),
        );
        if (r is Map && r.containsKey('memTotal')) return prefix;
      } on _NotApi {
        continue;
      }
    }
    throw const _NotApi();
  }

  static Map<String, dynamic> _map(Object? v) {
    if (v is Map) return v.cast<String, dynamic>();
    throw PanelException(tr('aaPanel devolvió una respuesta inesperada.'));
  }

  static List<Map<String, dynamic>> _rows(Object? v) {
    final list = v is Map ? v['data'] : v;
    if (list is! List) {
      throw PanelException(tr('aaPanel devolvió una respuesta inesperada.'));
    }
    return [for (final r in list) _map(r)];
  }

  @override
  Future<Metrics> metrics() async {
    final d = _map(await _call('/system', 'GetNetWork'));
    final cpu = d['cpu'] as List? ?? const [0, 0];
    final mem = _map(d['mem']);
    final load = d['load'] is Map ? _map(d['load']) : null;
    const mb = 1024 * 1024;
    return Metrics(
      hostname: '${d['hostname'] ?? d['title'] ?? ''}',
      os: '${d['system'] ?? ''}',
      uptime: '${d['time'] ?? ''}'.replaceFirst('Day(s)', tr('días')),
      cpuPercent: asDouble(cpu[0]),
      cpuCores: cpu.length > 1 ? asDouble(cpu[1]).toInt() : 0,
      memUsedBytes: asDouble(mem['memRealUsed']) * mb,
      memTotalBytes: asDouble(mem['memTotal']) * mb,
      disks: [
        for (final disk in d['disk'] as List? ?? const [])
          if (disk['size'] case final List size when size.length >= 4)
            DiskUsage(
              path: '${disk['path']}',
              total: _gb(size[0]),
              used: _gb(size[1]),
              percent: asDouble('${size[3]}'.replaceAll('%', '')),
            ),
      ],
      load: load == null
          ? null
          : [
              for (final k in const ['one', 'five', 'fifteen'])
                asDouble(load[k]),
            ],
      upKBps: asDouble(d['up']),
      downKBps: asDouble(d['down']),
    );
  }

  static String _gb(Object? v) =>
      '$v'.replaceFirstMapped(RegExp(r'^([\d.]+)([GMT])$'), (m) {
        final n = double.parse(m[1]!);
        return '${n.toStringAsFixed(n >= 100 ? 0 : 1)} ${m[2]}B';
      });

  static const _labels = {
    'nginx': 'Nginx',
    'apache': 'Apache',
    'openlitespeed': 'OpenLiteSpeed',
    'mysql': 'MySQL',
    'redis': 'Redis',
    'memcached': 'Memcached',
    'mongodb': 'MongoDB',
    'pgsql': 'PostgreSQL',
    'pure-ftpd': 'Pure-FTPd',
  };

  @override
  Future<List<PanelService>> services() async {
    final d = _map(
      await _call(
        '/plugin',
        'get_soft_list',
        params: const {'type': '-1', 'p': '1', 'row': '200'},
        timeout: const Duration(seconds: 40),
      ),
    );
    final result = <PanelService>[];
    for (final s in _rows(d['list'])) {
      final name = '${s['name']}';
      final php = RegExp(r'^php-(\d)\.(\d+)$').firstMatch(name);
      final label = php != null ? 'PHP ${php[1]}.${php[2]}' : _labels[name];
      if (label == null || s['setup'] != true) continue;
      result.add(
        PanelService(
          // Nombre del script en /etc/init.d que usa ServiceAdmin.
          id: php != null ? 'php-fpm-${php[1]}${php[2]}' : name,
          label: label,
          running: s['status'] == true,
          version: php != null ? '' : '${s['version'] ?? ''}',
        ),
      );
    }
    return result;
  }

  @override
  Future<void> controlService(PanelService service, ServiceAction action) =>
      _call(
        '/system',
        'ServiceAdmin',
        params: {'name': service.id, 'type': action.verb},
        timeout: const Duration(seconds: 60),
      );

  static const _pageSize = 100;

  Future<List<Map<String, dynamic>>> _table(
    String table, [
    Map<String, String> filter = const {},
  ]) async {
    final all = <Map<String, dynamic>>[];
    for (var page = 1; ; page++) {
      final rows = _rows(
        await _call(
          '/data',
          'getData',
          params: {
            'table': table,
            'p': '$page',
            'limit': '$_pageSize',
            ...filter,
          },
          timeout: const Duration(seconds: 40),
        ),
      );
      // Pasada la última página, aaPanel repite la última en vez de dar vacío.
      if (rows.isNotEmpty && all.any((r) => r['id'] == rows.first['id'])) {
        return all;
      }
      all.addAll(rows);
      if (rows.length < _pageSize) return all;
    }
  }

  @override
  Future<List<Site>> sites() async {
    // Sin decir el tipo, aaPanel solo da los sitios PHP y WordPress.
    final sites = [for (final s in await _table('sites')) _site(s)];
    if (_prefix != '/v2') return sites;
    final more = await Future.wait([
      for (final MapEntry(key: type, value: tech) in _projects.entries)
        _projectSites(type, tech),
    ]);
    return [...sites, for (final list in more) ...list];
  }

  static const _projects = {
    'WP2': SiteTech.wordpress,
    'Node': SiteTech.node,
    'Python': SiteTech.python,
    'Go': SiteTech.go,
    'Java': SiteTech.java,
    'proxy': SiteTech.proxy,
  };

  /// Los que el panel sabe prender y apagar: su módulo, y cómo llama a la
  /// lista, a prender y a apagar.
  static const _modules = {
    SiteTech.node: (
      '/project/nodejs/',
      'get_project_list',
      'start_project',
      'stop_project',
    ),
    SiteTech.python: (
      '/project/python/',
      'GetProjectList',
      'StartProject',
      'StopProject',
    ),
    SiteTech.go: (
      '/project/go/',
      'get_project_list',
      'start_project',
      'stop_project',
    ),
  };

  /// Trae si cada proyecto corre y cómo está configurado.
  Future<List<Map<String, dynamic>>> _liveProjects(SiteTech tech) async {
    final (module, list, _, _) = _modules[tech]!;
    return _rows(
      await _call(
        '$module$list',
        'model',
        params: const {'p': '1', 'limit': '1000'},
        timeout: const Duration(seconds: 40),
      ),
    );
  }

  static bool? _isRunning(Map<String, dynamic>? live) => switch (live?['run']) {
    null => null,
    final bool run => run,
    final List pids => pids.isNotEmpty,
    _ => true,
  };

  Future<List<Site>> _projectSites(String type, SiteTech tech) async {
    final List<Map<String, dynamic>> rows;
    try {
      rows = [
        for (final r in await _table('sites', {'project_type': type}))
          // Una versión que no conoce el filtro repite los sitios PHP.
          if (r['project_type'] == type) r,
      ];
    } on ServerDown {
      rethrow;
    } on PanelException {
      // No todas las versiones tienen todos los tipos.
      return const [];
    }
    final live = <String, Map<String, dynamic>>{};
    if (rows.isNotEmpty && _modules.containsKey(tech)) {
      try {
        for (final p in await _liveProjects(tech)) {
          live['${p['id']}'] = p;
        }
      } on ServerDown {
        rethrow;
      } on PanelException {
        // Sin esto se queda el estado que guarda el panel.
      }
    }
    return [
      for (final r in rows)
        _site(
          r,
          tech: tech,
          // El panel trata a WP2 como a cualquier sitio.
          project: type != 'WP2',
          live: live['${r['id']}'],
        ),
    ];
  }

  static Site _site(
    Map<String, dynamic> s, {
    SiteTech? tech,
    bool project = false,
    Map<String, dynamic>? live,
  }) {
    final php = RegExp(r'^\d').hasMatch('${s['php_version'] ?? ''}');
    final ssl = s['ssl'] is Map ? s['ssl'] : live?['ssl'];
    return Site(
      id: '${s['id']}',
      name: plainText('${s['name']}'),
      path: plainText('${s['path'] ?? ''}'),
      active: _isRunning(live) ?? '${s['status']}' == '1',
      project: project,
      canToggle: !project || _isRunning(live) != null,
      tech:
          tech ??
          (s['project_type'] == 'WP'
              ? SiteTech.wordpress
              // "Other" es un PHP que no instaló el panel.
              : php || s['php_version'] == 'Other'
              ? SiteTech.php
              : SiteTech.static),
      runtime: switch (live?['project_config']) {
        {'nodejs_version': final String v} when v.isNotEmpty => 'Node $v',
        _ when php => 'PHP ${s['php_version']}',
        _ => '',
      },
      detail: ssl is Map ? 'SSL' : tr('Sin SSL'),
      sslExpires: switch (ssl) {
        {'notAfter': final String date} => DateTime.tryParse(date),
        _ => null,
      },
    );
  }

  @override
  Future<void> setSiteActive(Site site, bool active) => site.project
      ? _setProjectActive(site, active)
      : _call(
          '/site',
          active ? 'SiteStart' : 'SiteStop',
          params: {'id': site.id, 'name': site.name},
          timeout: const Duration(seconds: 40),
        );

  Future<void> _setProjectActive(Site site, bool active) async {
    final (module, _, start, stop) = _modules[site.tech]!;
    final live = (await _liveProjects(site.tech))
        .where((p) => '${p['id']}' == site.id)
        .firstOrNull;
    if (live == null) {
      throw PanelException(tr('aaPanel ya no tiene este proyecto.'));
    }
    final name = '${live['name']}';
    // Si otro ya lo hizo, repetirlo daría error o lo reiniciaría.
    final done = _isRunning(live) == active;
    Future<void> run() => _call(
      '$module${active ? start : stop}',
      'model',
      params: {'project_name': name},
      timeout: const Duration(seconds: 90),
    );

    // aaPanel vuelve a prender solo un proyecto de Node que se cae o se apaga,
    // mientras tenga marcado el arranque automático. Python y Go no lo
    // necesitan: el panel recuerda que los apagó una persona.
    final config = live['project_config'];
    if (site.tech != SiteTech.node ||
        config is! Map ||
        const {'1', 'true', 'True'}.contains('${config['is_power_on']}') ==
            active) {
      if (!done) await run();
      return;
    }
    Future<void> autostart(bool on) => _call(
      '${module}modify_project',
      'model',
      params: {
        'project_name': name,
        'project_cwd': '${config['project_cwd'] ?? live['path']}',
        'project_ps': '${live['ps'] ?? ''}',
        'is_power_on': on ? '1' : '0',
      },
      timeout: const Duration(seconds: 40),
    );
    if (active) {
      if (!done) await run();
      await autostart(true);
      return;
    }
    await autostart(false);
    try {
      if (!done) await run();
    } catch (_) {
      // No se apagó: que siga como estaba.
      await autostart(true).catchError((_) {});
      rethrow;
    }
  }

  @override
  Future<List<PanelDatabase>> databases() async => [
    for (final d in await _table('databases'))
      PanelDatabase(
        id: '${d['id']}',
        name: plainText('${d['name']}'),
        user: plainText('${d['username'] ?? ''}'),
        detail: switch (asDouble(d['backup_count']).toInt()) {
          0 => tr('Sin copias'),
          1 => tr('1 copia'),
          final n => tr('{0} copias', [n]),
        },
      ),
  ];

  @override
  Future<void> backupDatabase(PanelDatabase db) => _call(
    '/database',
    'ToBackup',
    params: {'id': db.id},
    timeout: const Duration(minutes: 5),
  );

  @override
  Future<void> reboot() => _call('/system', 'RestartServer');

  @override
  String get blockEffect => tr(
    'aaPanel la bloqueará en el firewall del servidor. Puedes quitarla en aaPanel, Security.',
  );

  @override
  Future<void> blockIp(String ip) => _call(
    '/firewall',
    'AddDropAddress',
    params: {'port': ip, 'ps': 'Mictlan'},
    timeout: const Duration(seconds: 40),
  );
}

class _NotApi implements Exception {
  const _NotApi();
}
