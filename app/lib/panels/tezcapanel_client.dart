import 'models.dart';
import 'panel_client.dart';
import 'panel_http.dart';
import '../l10n.dart';

/// Cliente de Tezcapanel (Xolotl-Tech/tezcapanel).
///
/// Entra con el mismo inicio de sesión de la web (NextAuth, correo y
/// contraseña) y usa las rutas `/api/*` con la cookie de sesión.
class TezcapanelClient implements PanelClient {
  TezcapanelClient(this._config) : _http = PanelHttp(_config);

  final ServerConfig _config;
  final PanelHttp _http;
  Future<void>? _login;

  // En Tezcapanel 1.0.11, PATCH /api/web/sites/:id solo cambia el registro
  // del panel, no Nginx. Ofrecer el interruptor sería engañoso.
  @override
  bool get canToggleSites => false;

  // El agente no tiene un comando permitido para reiniciar la máquina.
  @override
  bool get canReboot => false;

  @override
  void close() => _http.close();

  Future<void> _signIn() async {
    _http.clearCookies();
    final csrf = (await _http.send('GET', '/api/auth/csrf')).json;
    final token = csrf is Map ? csrf['csrfToken'] : null;
    if (token is! String) {
      throw PanelException(
        tr(
          'Esta dirección no responde como Tezcapanel. Revisa el puerto (por defecto 8080).',
        ),
      );
    }
    await _http.send(
      'POST',
      '/api/auth/callback/credentials',
      form: {
        'csrfToken': token,
        'email': _config.user.trim(),
        'password': _config.secret,
        'callbackUrl': '${_config.origin}/',
      },
      headers: {'X-Auth-Return-Redirect': '1', 'Origin': '${_config.origin}'},
    );
    if (!_http.hasCookie('authjs.session-token') &&
        !_http.hasCookie('authjs.session-token.0')) {
      throw PanelException(
        tr(
          'Correo o contraseña incorrectos. Tras 5 intentos, Tezcapanel bloquea el acceso durante 15 minutos.',
        ),
      );
    }
  }

  /// Un solo inicio de sesión aunque varias pantallas pidan datos a la vez.
  Future<void> _ensureSession() {
    if (_http.hasCookie('authjs.session-token') ||
        _http.hasCookie('authjs.session-token.0')) {
      return Future.value();
    }
    return _login ??= _signIn().whenComplete(() => _login = null);
  }

  Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    Object? json,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    await _ensureSession();
    var res = await _http.send(method, path, json: json, timeout: timeout);
    if (res.status == 401) {
      // Sesión caducada: entrar una vez más y repetir. Un 401 nunca llegó a
      // ejecutar la acción, así que repetir es seguro.
      _http.clearCookies();
      await _ensureSession();
      res = await _http.send(method, path, json: json, timeout: timeout);
      if (res.status == 401) {
        throw PanelException(
          tr('Esta cuenta no es administradora de Tezcapanel.'),
        );
      }
    }
    final body = res.json;
    if (body is Map && res.status < 400) return body.cast<String, dynamic>();
    final error = body is Map ? body['error'] : null;
    throw PanelException(switch (error) {
      'agent_unavailable' || 'Agent unavailable' => tr(
        'El agente de Tezcapanel no responde. En el servidor, revisa el servicio tezcaagent.',
      ),
      final String e => _withDetails(e, body as Map),
      _ => tr('Tezcapanel devolvió un error ({0}).', [res.status]),
    });
  }

  static String _withDetails(String error, Map body) {
    final details = body['details'];
    if (details is! List) return error;
    final reason = _firstFailure(details);
    return reason.isEmpty ? error : '$error: $reason';
  }

  static String _firstFailure(List results) {
    for (final r in results) {
      if (r is Map && r['success'] != true) {
        final text = '${r['stderr'] ?? ''}'.trim();
        return text.isNotEmpty ? text : '${r['error'] ?? ''}'.trim();
      }
    }
    return '';
  }

  @override
  Future<Metrics> metrics() async {
    final d = await _call('GET', '/api/metrics');
    final m = _map(d['metrics']);
    final cpu = _map(m['cpu']), mem = _map(m['memory']), disk = _map(m['disk']);
    final total = asDouble(disk['total']), used = asDouble(disk['used']);
    return Metrics(
      hostname: '${m['hostname'] ?? ''}',
      os: '${m['os'] ?? ''}',
      uptime: formatUptime(asDouble(m['uptime']).toInt()),
      cpuPercent: asDouble(cpu['usage']),
      cpuCores: asDouble(cpu['cores']).toInt(),
      memUsedBytes: asDouble(mem['used']),
      memTotalBytes: asDouble(mem['total']),
      disks: [
        if (total > 0)
          DiskUsage(
            path: '/',
            percent: used / total * 100,
            used: formatBytes(used),
            total: formatBytes(total),
          ),
      ],
    );
  }

  static Map<String, dynamic> _map(Object? v) {
    if (v is Map) return v.cast<String, dynamic>();
    throw PanelException(tr('Tezcapanel devolvió una respuesta inesperada.'));
  }

  static List<Map<String, dynamic>> _list(Object? v) {
    if (v is List) return [for (final e in v) _map(e)];
    throw PanelException(tr('Tezcapanel devolvió una respuesta inesperada.'));
  }

  static const _labels = {
    'nginx': 'Nginx',
    'apache': 'Apache',
    'mysql': 'MySQL / MariaDB',
    'postfix': 'Postfix',
    'dovecot': 'Dovecot',
    'named': 'DNS (BIND)',
  };

  /// El panel usa un nombre genérico; la unidad de systemd cambia por distro.
  static const _units = {
    'apache': ['apache2', 'httpd'],
    'mysql': ['mysql', 'mariadb', 'mysqld'],
    'named': ['named', 'bind9'],
  };

  @override
  Future<List<PanelService>> services() async {
    final d = await _call('GET', '/api/metrics');
    return [
      for (final s in _list(d['services']))
        PanelService(
          id: '${s['name']}',
          label: _labels[s['name']] ?? '${s['name']}',
          running: s['status'] == 'running',
        ),
    ];
  }

  @override
  Future<void> controlService(
    PanelService service,
    ServiceAction action,
  ) async {
    var reason = '';
    for (final unit in _units[service.id] ?? [service.id]) {
      final d = await _call(
        'POST',
        '/api/agent/execute',
        json: {
          'commands': ['systemctl ${action.verb} $unit'],
          'actionLabels': [
            tr('{0} {1} (app móvil)', [action.label, service.label]),
          ],
        },
        timeout: const Duration(seconds: 60),
      );
      final results = d['results'];
      if (results is! List || results.isEmpty) {
        throw PanelException('${d['error'] ?? tr('El agente no respondió.')}');
      }
      if (results.every((r) => r is Map && r['success'] == true)) return;
      reason = _firstFailure(results);
      // Solo probar el siguiente nombre si esta unidad no existe.
      if (!RegExp(r'not found|not loaded').hasMatch(reason)) break;
    }
    throw PanelException(
      reason.isEmpty ? tr('No se pudo completar la acción.') : reason,
    );
  }

  @override
  Future<List<Site>> sites() async => [
    for (final s in _list((await _call('GET', '/api/web/sites'))['sites']))
      Site(
        id: '${s['id']}',
        name: '${s['domain']}',
        path: '${s['rootPath'] ?? ''}',
        active: s['active'] == true,
        tech: '${s['phpVersion'] ?? ''}'.isEmpty
            ? SiteTech.static
            : SiteTech.php,
        runtime: '${s['phpVersion'] ?? ''}'.isEmpty
            ? ''
            : 'PHP ${s['phpVersion']}',
        detail: s['ssl'] == true ? 'SSL' : tr('Sin SSL'),
      ),
  ];

  @override
  Future<void> setSiteActive(Site site, bool active) =>
      throw UnsupportedError(tr('Tezcapanel no lo admite'));

  @override
  Future<List<PanelDatabase>> databases() async => [
    for (final d in _list((await _call('GET', '/api/databases'))['databases']))
      PanelDatabase(
        id: '${d['id']}',
        name: '${d['name']}',
        user: '${d['user'] ?? ''}',
      ),
  ];

  @override
  Future<void> backupDatabase(PanelDatabase db) => _call(
    'POST',
    '/api/databases/${Uri.encodeComponent(db.id)}/backup',
    timeout: const Duration(seconds: 90),
  );

  @override
  Future<void> reboot() =>
      throw UnsupportedError(tr('Tezcapanel no lo admite'));

  @override
  String get blockEffect => tr(
    'fail2ban le impedirá entrar por SSH durante un tiempo. Los sitios seguirán disponibles para ella.',
  );

  // Las reglas de firewall de Tezcapanel se agregan al final, después de las
  // que permiten los puertos, y no bloquearían nada. fail2ban sí.
  @override
  Future<void> blockIp(String ip) async {
    final d = await _call('GET', '/api/security/brute-force');
    final jails = [
      if (d['jails'] case final List list)
        for (final j in list) '${j is Map ? j['name'] : j}',
    ];
    if (d['running'] != true || !jails.contains('sshd')) {
      throw PanelException(
        tr(
          'Para bloquear, activa fail2ban con la protección de SSH en Tezcapanel, Seguridad.',
        ),
      );
    }
    await _call(
      'POST',
      '/api/security/brute-force/ban',
      json: {'jail': 'sshd', 'ip': ip},
      timeout: const Duration(seconds: 40),
    );
  }
}

String formatBytes(double bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var i = 0;
  while (bytes >= 1024 && i < units.length - 1) {
    bytes /= 1024;
    i++;
  }
  return '${bytes.toStringAsFixed(bytes >= 100 || i == 0 ? 0 : 1)} ${units[i]}';
}

String formatUptime(int seconds) {
  final d = seconds ~/ 86400, h = seconds % 86400 ~/ 3600;
  if (d > 0) return '$d ${d == 1 ? tr('día') : tr('días')}';
  if (h > 0) return '$h h';
  return '${seconds ~/ 60} min';
}
