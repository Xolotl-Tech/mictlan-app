import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// aaPanel de mentira. Valida la firma y responde con las formas que produce
/// el código fuente oficial (class/common.py, class_v2/system_v2.py, etc.).
class FakeAaPanel {
  FakeAaPanel._(this._server, this.legacy);
  final HttpServer _server;
  final bool legacy;

  static const key = 'clave-de-prueba';
  bool ipAllowed = true;
  bool apiEnabled = true;
  int siteCount = 2;

  /// El panel no logra apagar un proyecto.
  bool stuck = false;
  static const _failed = {'error_msg': 'Project did not start'};

  /// Proyectos por tipo; el panel solo los da si se le pide ese tipo.
  final projects = <String, List<Map<String, Object?>>>{};
  final siteStatus = <String, String>{};
  final actions = <Map<String, String>>[];
  String? nextError;

  int get port => _server.port;

  static Future<FakeAaPanel> start({
    bool tls = false,
    bool legacy = false,
  }) async {
    final server = tls
        ? await HttpServer.bindSecure(
            '127.0.0.1',
            0,
            SecurityContext()
              ..useCertificateChain('test/fixtures/cert.pem')
              ..usePrivateKey('test/fixtures/key.pem'),
          )
        : await HttpServer.bind('127.0.0.1', 0);
    final fake = FakeAaPanel._(server, legacy);
    server.listen(fake._handle);
    return fake;
  }

  Future<void> stop() => _server.close(force: true);

  static String _md5(String s) => md5.convert(utf8.encode(s)).toString();

  Future<void> _handle(HttpRequest req) async {
    final form = Uri.splitQueryString(await utf8.decodeStream(req));
    final res = req.response;
    void html404() {
      res
        ..statusCode = 404
        ..write('<html>404</html>');
    }

    void json(Object v) => res.write(jsonEncode(v));

    final v2 = req.uri.path.startsWith('/v2/');
    if (!apiEnabled || (legacy && v2)) {
      html404();
    } else if (!ipAllowed) {
      json({
        'status': false,
        'msg': 'IP validation failed, your access IP is[198.51.100.7]',
      });
    } else if (form['request_token'] !=
        _md5('${form['request_time']}${_md5(key)}')) {
      json({'status': false, 'msg': 'Secret key verification failed'});
    } else {
      final path = req.uri.path.replaceFirst('/v2', '');
      final action = req.uri.queryParameters['action']!;
      final error = nextError;
      if (error != null && action != 'GetSystemTotal') {
        json({
          'status': -1,
          'timestamp': 0,
          'message': {'result': error},
        });
      } else {
        final data = _data(path, action, form);
        json(
          legacy
              ? data
              : {
                  'status': data == _failed ? -1 : 0,
                  'timestamp': 0,
                  'message': data,
                },
        );
      }
    }
    await res.close();
  }

  Object _data(String path, String action, Map<String, String> form) {
    const mem = {
      'memTotal': 8000,
      'memFree': 1000,
      'memBuffers': 500,
      'memCached': 2500,
      'memRealUsed': 4000,
    };
    switch ('$path $action') {
      case '/system GetSystemTotal':
        return {...mem, 'cpuNum': 4, 'version': '7.0.0'};
      case '/system GetNetWork':
        return {
          'hostname': 'web-01',
          'system': 'Ubuntu 24.04 x86_64',
          'time': '12 Day(s)',
          'cpu': [
            23.5,
            4,
            [20, 27],
            'Xeon * 1',
            4,
            1,
          ],
          'mem': mem,
          'load': {'one': 0.5, 'five': 0.25, 'fifteen': 0.1, 'max': 8},
          'up': 12.5,
          'down': 2048.0,
          'disk': [
            {
              'path': '/',
              'size': ['98.3G', '61.42G', '32.0G', '66%', '4.88G'],
            },
          ],
        };
      case '/plugin get_soft_list':
        return {
          'list': {
            'page': '',
            'data': [
              for (final (n, on) in [
                ('nginx', true),
                ('mysql', true),
                ('php-8.2', false),
                ('un_plugin', true),
              ])
                {'name': n, 'setup': true, 'status': on, 'version': '1.0'},
              {'name': 'redis', 'setup': false, 'status': false},
            ],
          },
        };
      case '/project/nodejs/get_project_list model':
        return {'page': '', 'data': projects['Node'] ?? const []};
      case '/data getData':
        if (form['project_type'] case final type? when !legacy) {
          return {
            'page': '',
            'data': [
              for (final p in projects[type] ?? const <Map<String, Object?>>[])
                {
                  'id': p['id'],
                  'name': p['name'],
                  'path': '/www/wwwroot/${p['name']}',
                  'status': '1',
                  'php_version': 'Static',
                  'ssl': -1,
                  'project_type': type,
                },
            ],
          };
        }
        final limit = int.parse(form['limit']!);
        // Como page.Page: una página pasada del final repite la última.
        final last = siteCount == 0 ? 1 : (siteCount / limit).ceil();
        final page = int.parse(form['p']!).clamp(1, last);
        final first = (page - 1) * limit;
        final ids = [
          for (var i = first; i < siteCount && i < first + limit; i++) i + 1,
        ];
        return {
          'page': '',
          'data': [
            for (final id in ids)
              if (form['table'] == 'sites')
                {
                  'id': id,
                  'name': 'sitio$id.com',
                  'path': '/www/wwwroot/sitio$id.com',
                  'status': siteStatus['$id'] ?? '1',
                  'project_type': 'PHP',
                  'php_version': id == 1 ? '8.2' : 'Static',
                  'ssl': id == 1 ? {'endtime': 60} : -1,
                }
              else
                {
                  'id': id,
                  'name': 'db$id',
                  'username': 'u$id',
                  'password': 'x',
                  'backup_count': id - 1,
                },
          ],
        };
      default:
        actions.add({'path': path, 'action': action, ...form});
        final project = (projects['Node'] ?? const [])
            .where((p) => p['name'] == form['project_name'])
            .firstOrNull;
        if (path.endsWith('/stop_project') && stuck) return _failed;
        if (path.endsWith('/stop_project')) project!['run'] = false;
        if (path.endsWith('/start_project')) project!['run'] = [99];
        if (path.endsWith('/modify_project')) {
          (project!['project_config']! as Map)['is_power_on'] =
              form['is_power_on'];
        }
        if (action == 'SiteStop') siteStatus[form['id']!] = '0';
        if (action == 'SiteStart') siteStatus[form['id']!] = '1';
        return {'result': 'Executed successfully!'};
    }
  }
}
