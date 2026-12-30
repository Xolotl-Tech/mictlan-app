@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tezcpanel/panels/models.dart';
import 'package:tezcpanel/panels/panel_http.dart';
import 'package:tezcpanel/panels/tezcapanel_client.dart';

/// Contra un Tezcapanel de verdad. Se omite si no se indica cuál:
///   TEZCA_URL, TEZCA_USER y TEZCA_PASSWORD.
/// Usa solo un panel de pruebas: reinicia Nginx y crea un sitio y una base.
void main() {
  final env = Platform.environment;
  final url = env['TEZCA_URL'];
  ServerConfig config({String? password, String? origin}) => ServerConfig(
    id: '1',
    name: 't',
    kind: PanelKind.tezcapanel,
    origin: Uri.parse(origin ?? url!),
    user: env['TEZCA_USER'] ?? '',
    secret: password ?? env['TEZCA_PASSWORD'] ?? '',
  );
  Matcher fails(String text) => throwsA(
    isA<PanelException>().having((e) => e.message, 'message', contains(text)),
  );

  group('Tezcapanel', () {
    late TezcapanelClient client;
    setUp(() => client = TezcapanelClient(config()));
    tearDown(() => client.close());

    test('métricas y servicios con peticiones simultáneas', () async {
      final (m, s) = await (client.metrics(), client.services()).wait;
      expect(m.memTotalBytes, greaterThan(0));
      expect(m.rootDisk!.percent, inInclusiveRange(0, 100));
      expect(m.hostname, isNotEmpty);
      expect(s.map((e) => e.id), containsAll(['nginx', 'mysql', 'postfix']));
    });

    test('contraseña incorrecta', () async {
      final c = TezcapanelClient(config(password: 'incorrecta'));
      addTearDown(c.close);
      await expectLater(c.metrics(), fails('Correo o contraseña incorrectos'));
    });

    test('acciones de servicio', () async {
      final byId = {for (final s in await client.services()) s.id: s};
      await client.controlService(byId['nginx']!, ServiceAction.restart);
      // La unidad "mysql" no existe en el servidor de prueba; "mariadb" sí.
      await client.controlService(byId['mysql']!, ServiceAction.restart);
      await expectLater(
        client.controlService(byId['postfix']!, ServiceAction.start),
        fails('Job for postfix.service failed'),
      );
    });

    test('sitios y bases de datos, con respaldo', () async {
      final http = PanelHttp(config());
      addTearDown(http.close);
      final csrf = jsonDecode((await http.send('GET', '/api/auth/csrf')).body);
      await http.send(
        'POST',
        '/api/auth/callback/credentials',
        form: {
          'csrfToken': csrf['csrfToken'] as String,
          'email': env['TEZCA_USER']!,
          'password': env['TEZCA_PASSWORD']!,
        },
      );
      final n = DateTime.now().millisecondsSinceEpoch;
      await http.send(
        'POST',
        '/api/web/sites',
        json: {'domain': 'p$n.com', 'rootPath': '/var/www/p$n'},
      );
      await http.send(
        'POST',
        '/api/databases',
        json: {'name': 'db$n', 'user': 'u$n', 'password': 'x'},
      );

      final site = (await client.sites()).firstWhere(
        (s) => s.name == 'p$n.com',
      );
      expect(site.active, isTrue);
      expect(site.path, '/var/www/p$n');
      final db = (await client.databases()).firstWhere((d) => d.name == 'db$n');
      await client.backupDatabase(db);
    });

    test('dirección que no es un Tezcapanel', () async {
      final other = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => other.close(force: true));
      other.listen(
        (r) => r.response
          ..write('<html>')
          ..close(),
      );
      final c = TezcapanelClient(
        config(origin: 'http://127.0.0.1:${other.port}'),
      );
      addTearDown(c.close);
      await expectLater(c.metrics(), fails('no responde como Tezcapanel'));
    });
  }, skip: url == null ? 'Define TEZCA_URL para ejecutarlas' : false);
}
