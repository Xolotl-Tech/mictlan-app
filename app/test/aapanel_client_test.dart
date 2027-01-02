import 'package:flutter_test/flutter_test.dart';
import 'package:mictlan/panels/aapanel_client.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/panels/panel_http.dart';

import 'support/fake_aapanel.dart';

ServerConfig config(
  FakeAaPanel p, {
  String key = FakeAaPanel.key,
  String scheme = 'http',
  String? cert,
}) => ServerConfig(
  id: '1',
  name: 't',
  kind: PanelKind.aapanel,
  origin: Uri.parse('$scheme://127.0.0.1:${p.port}'),
  secret: key,
  pinnedCert: cert,
);

Matcher fails(String text) => throwsA(
  isA<PanelException>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  late FakeAaPanel panel;
  late AaPanelClient client;

  Future<void> start({bool legacy = false}) async {
    panel = await FakeAaPanel.start(legacy: legacy);
    client = AaPanelClient(config(panel));
    addTearDown(panel.stop);
    addTearDown(client.close);
  }

  for (final legacy in [false, true]) {
    test('métricas (${legacy ? 'API antigua' : 'v2'})', () async {
      await start(legacy: legacy);
      final m = await client.metrics();
      expect(m.hostname, 'web-01');
      expect(m.uptime, '12 días');
      expect(m.cpuPercent, 23.5);
      expect(m.cpuCores, 4);
      expect(m.memPercent, 50);
      expect(m.rootDisk!.percent, 66);
      expect(m.rootDisk!.used, '61.4 GB');
      expect(m.load, [0.5, 0.25, 0.1]);
    });
  }

  test('servicios: solo los instalados y conocidos', () async {
    await start();
    final s = await client.services();
    expect(s.map((e) => (e.id, e.running)), [
      ('nginx', true),
      ('mysql', true),
      ('php-fpm-82', false),
    ]);
    await client.controlService(s.last, ServiceAction.start);
    expect(panel.actions.single['name'], 'php-fpm-82');
    expect(panel.actions.single['type'], 'start');
  });

  test('bloquear una IP', () async {
    await start();
    await client.blockIp('203.0.113.9');
    expect(panel.actions.single['port'], '203.0.113.9');
  });

  test('pausar y activar un sitio cambia su estado', () async {
    await start();
    var sites = await client.sites();
    expect((sites.first.runtime, sites.first.detail), ('PHP 8.2', 'SSL'));
    expect(sites.map((s) => s.tech), [SiteTech.php, SiteTech.static]);
    expect(sites.last.detail, 'Sin SSL');
    await client.setSiteActive(sites.first, false);
    expect(panel.actions.single['name'], 'sitio1.com');
    sites = await client.sites();
    expect(sites.first.active, isFalse);
    await client.setSiteActive(sites.first, true);
    expect((await client.sites()).first.active, isTrue);
  });

  test('trae también los proyectos, y dice si corren', () async {
    await start();
    panel.projects.addAll({
      'Node': [
        {
          'id': 7,
          'name': 'api',
          'run': [41],
          'project_config': {'nodejs_version': 'v22.11.0'},
        },
        {'id': 8, 'name': 'cola', 'run': false},
      ],
      // Este panel no dice si los de Python corren: vale lo que guarda.
      'Python': [
        {'id': 9, 'name': 'bot'},
      ],
      'proxy': [
        {'id': 10, 'name': 'a.mx'},
      ],
    });
    final sites = (await client.sites()).where((s) => s.project);
    // Solo los que el panel dijo si corren.
    expect(sites.map((s) => s.canToggle), [true, true, false, false]);
    expect(sites.map((s) => (s.name, s.tech, s.active, s.runtime)), [
      ('api', SiteTech.node, true, 'Node v22.11.0'),
      ('cola', SiteTech.node, false, ''),
      ('bot', SiteTech.python, true, ''),
      ('a.mx', SiteTech.proxy, true, ''),
    ]);
  });

  group('prender y apagar un proyecto de Node', () {
    late Site api;
    String last(String s) => s.split('/').last;
    List<String> done() => [
      for (final a in panel.actions)
        [last(a['path']!), ?a['is_power_on']].join(' '),
    ];
    Future<void> prepare({Object powerOn = 1}) async {
      await start();
      panel.projects['Node'] = [
        {
          'id': 7,
          'name': 'api',
          'ps': 'nota',
          'path': '/www/wwwroot/api',
          'run': [41],
          'project_config': {
            'project_cwd': '/www/wwwroot/api',
            'is_power_on': powerOn,
          },
        },
      ];
      api = (await client.sites()).last;
    }

    test(
      'apagado no vuelve solo; prendido, sí arranca con el servidor',
      () async {
        await prepare();
        expect(api.canToggle, isTrue);
        await client.setSiteActive(api, false);
        expect(done(), ['modify_project 0', 'stop_project']);
        expect(panel.actions.first['project_ps'], 'nota');
        expect((await client.sites()).last.active, isFalse);
        panel.actions.clear();
        await client.setSiteActive(api, true);
        expect(done(), ['start_project', 'modify_project 1']);
        expect((await client.sites()).last.active, isTrue);
      },
    );

    test('ya prendido, no lo reinicia', () async {
      await prepare();
      await client.setSiteActive(api, true);
      expect(done(), isEmpty);
    });

    test('si no se apaga, queda como estaba', () async {
      await prepare();
      panel.stuck = true;
      await expectLater(
        client.setSiteActive(api, false),
        throwsA(
          isA<PanelException>().having(
            (e) => e.message,
            'texto',
            'Project did not start',
          ),
        ),
      );
      expect(done(), ['modify_project 0', 'stop_project', 'modify_project 1']);
    });
  });

  test('la API antigua solo da sus sitios, sin repetirlos', () async {
    await start(legacy: true);
    expect(await client.sites(), hasLength(2));
  });

  test('lo que ve el servidor corrige al panel, salvo en proyectos', () {
    Site site(SiteTech tech, {bool project = false}) => Site(
      id: '1',
      name: 'a',
      path: '',
      active: true,
      tech: tech,
      runtime: 'PHP 8.2',
      project: project,
    );
    final node = site(SiteTech.php).seenAs(SiteTech.node);
    expect((node.tech, node.runtime), (SiteTech.node, ''));
    final wp = site(SiteTech.php).seenAs(SiteTech.wordpress);
    expect((wp.tech, wp.runtime), (SiteTech.wordpress, 'PHP 8.2'));
    final project = site(SiteTech.node, project: true);
    expect(project.seenAs(SiteTech.proxy).tech, SiteTech.node);
    final proxy = site(SiteTech.proxy, project: true);
    expect(proxy.seenAs(SiteTech.python).tech, SiteTech.python);
  });

  for (final n in [0, 100, 250]) {
    test('lista completa con $n sitios', () async {
      await start();
      panel.siteCount = n;
      expect((await client.sites()).map((s) => s.id).toSet(), hasLength(n));
      expect(await client.sites(), hasLength(n));
    });
  }

  test('respaldo de base de datos', () async {
    await start();
    final dbs = await client.databases();
    expect(dbs.map((d) => d.detail), ['Sin copias', '1 copia']);
    await client.backupDatabase(dbs.first);
    expect(panel.actions.single['action'], 'ToBackup');
  });

  test('errores claros', () async {
    await start();
    panel.ipAllowed = false;
    await expectLater(client.metrics(), fails('198.51.100.7'));
    panel.ipAllowed = true;
    final wrong = AaPanelClient(config(panel, key: 'otra'));
    addTearDown(wrong.close);
    await expectLater(wrong.metrics(), fails('clave de API no es correcta'));
    panel.apiEnabled = false;
    await expectLater(client.metrics(), fails('Actívala'));
    panel.apiEnabled = true;
    panel.nextError = "Nginx error: <br><a style='x'>línea 3</a>";
    await expectLater(client.metrics(), fails('Nginx error: \nlínea 3'));
  });

  test('certificado autofirmado: se rechaza hasta aceptar su huella', () async {
    final tls = await FakeAaPanel.start(tls: true);
    addTearDown(tls.stop);
    Future<Metrics> connect(String? cert) {
      final c = AaPanelClient(config(tls, scheme: 'https', cert: cert));
      return c.metrics().whenComplete(c.close);
    }

    late UntrustedCertificate error;
    try {
      await connect(null);
      fail('debió rechazar el certificado');
    } on UntrustedCertificate catch (e) {
      error = e;
    }
    expect(error.changed, isFalse);
    expect((await connect(error.fingerprint)).hostname, 'web-01');
    await expectLater(
      connect('00' * 32),
      throwsA(isA<UntrustedCertificate>().having((e) => e.changed, 'c', true)),
    );
  });

  test('servidor apagado', () async {
    await start();
    await panel.stop();
    await expectLater(client.metrics(), fails('No se pudo conectar'));
  });

  test('direcciones que la gente pega', () {
    String? p(String s) => ServerConfig.parseOrigin(s)?.toString();
    expect(p(' 1.2.3.4:8888 '), 'https://1.2.3.4:8888');
    expect(p('http://1.2.3.4:7800/entrada?x=1'), 'http://1.2.3.4:7800');
    expect(p('https://user:pw@panel.com/login'), 'https://panel.com');
    expect(p(''), isNull);
    expect(p('ftp://x.com'), isNull);
    expect(p('hola mundo'), isNull);
  });
}
