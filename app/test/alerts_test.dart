import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mictlan/data/alert_watch.dart';
import 'package:mictlan/data/server_store.dart';
import 'package:mictlan/panels/alerts.dart';
import 'package:mictlan/panels/docker.dart';
import 'package:mictlan/panels/history.dart';
import 'package:mictlan/panels/link.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/panels/server_logs.dart';
import 'package:mictlan/panels/panel_http.dart';
import 'package:mictlan/ui/alerts_page.dart';
import 'package:mictlan/ui/line_chart.dart';
import 'package:mictlan/ui/server_page.dart';
import 'package:mictlan/ui/theme.dart';

import 'support/fake_alerts.dart';
import 'support/fake_client.dart';
import 'support/fonts.dart';

final server = ServerConfig(
  id: '1',
  name: 'Casa',
  kind: PanelKind.aapanel,
  origin: PanelLink.origin,
  secret: 'k',
  link: PanelLink(relay: 'wss://panel.ejemplo.com', id: 'A' * 43, token: 't'),
);
const down = ServerDown('Apagado');
const offline = PanelException('El teléfono no tiene internet.');

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('notificaciones', () {
    late List<String> shown;
    setUp(() => shown = []);

    AlertWatch watch(FakeAlerts client) => AlertWatch(
      ({
        required server,
        required id,
        required title,
        required body,
        required urgent,
      }) async => shown.add(title),
      connect: (_) => client,
      pause: (_) async {},
    );
    Future<void> check(List<Object> replies) =>
        watch(FakeAlerts(replies)).checkOnce([server]);

    test('avisa solo de lo nuevo, y una sola vez', () async {
      await check([
        alertState([alert(4)]),
      ]);
      expect(shown, isEmpty, reason: 'el historial previo no es noticia');
      final later = alertState([alert(6), alert(5), alert(4)]);
      await check([later]);
      expect(shown, ['Casa: Alerta 5', 'Casa: Alerta 6']);
      await check([later]);
      expect(shown, hasLength(2));
    });

    test('la primera alerta de un servidor sin historial', () async {
      await check([alertState([])]);
      await check([
        alertState([alert(1)]),
      ]);
      expect(shown, ['Casa: Alerta 1']);
    });

    test('muchas a la vez se resumen en la más grave', () async {
      await check([alertState([])]);
      await check([
        alertState([
          alert(4),
          alert(3, level: AlertLevel.critical, title: 'Se cayó Nginx'),
          alert(2, level: AlertLevel.info),
          alert(1),
        ]),
      ]);
      expect(shown, ['Casa: 4 alertas nuevas']);
    });

    test('servidor reinstalado: vuelve a contar desde cero', () async {
      await check([
        alertState([alert(50)]),
      ]);
      await check([
        alertState([alert(1)]),
      ]);
      expect(shown, isEmpty);
      await check([
        alertState([alert(2), alert(1)]),
      ]);
      expect(shown, ['Casa: Alerta 2']);
    });

    test('caída y regreso, sin repetir', () async {
      await check([alertState([])]);
      await check([down]);
      await check([down]);
      expect(shown, ['Casa no responde']);
      await check([alertState([])]);
      expect(shown.last, 'Casa: ya responde');
      expect(shown, hasLength(2));
    });

    test('un fallo suelto, o el teléfono sin internet, no es caída', () async {
      await check([down, alertState([])]);
      await check([offline]);
      expect(shown, isEmpty);
    });

    test('seguir: espera novedades y avisa tras tres fallos', () async {
      final stop = Completer<void>();
      final client = FakeAlerts(
        [
          alertState([alert(1)]),
          alertState([alert(2), alert(1)]),
          down,
          offline,
          down,
          down,
          down,
          alertState([alert(3), alert(2), alert(1)]),
          offline,
        ],
        onEnd: () {
          if (!stop.isCompleted) stop.complete();
        },
      );
      await watch(client).follow(server, stop.future);
      expect(shown, [
        'Casa: Alerta 2',
        'Casa no responde',
        'Casa: ya responde',
        'Casa: Alerta 3',
      ]);
      expect(client.fetches.first, (0, Duration.zero));
      expect(client.fetches[1], (1, const Duration(seconds: 50)));
    });
  });

  test('fechas', () {
    final now = DateTime(2026, 3, 1, 0, 5);
    expect(formatWhen(DateTime(2026, 3, 1, 0, 1), now), 'Hoy, 00:01');
    expect(formatWhen(DateTime(2026, 2, 28, 23, 59), now), 'Ayer, 23:59');
    expect(formatWhen(DateTime(2026, 2, 27, 9), now), '27/02/2026, 09:00');
  });

  group('interfaz', () {
    late FakeClient panel;
    late FakeAlerts alerts;

    Future<void> open(WidgetTester t, AlertState state) async {
      t.view
        ..physicalSize = const Size(1170, 2532)
        ..devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final store = ServerStore();
      await store.save(server);
      alerts = FakeAlerts([state]);
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(shotLook),
          debugShowCheckedModeBanner: false,
          onGenerateRoute: (_) => null,
          onGenerateInitialRoutes: above(
            ServerPage(
              store: store,
              server: server,
              createClient: (c) => panel = FakeClient(c),
              connectAlerts: (_) => alerts,
              showAlerts: true,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> tap(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    testWidgets('bloquear una IP pide confirmación', (t) async {
      await open(t, alertState([alert(1, ip: '203.0.113.9')]));
      await tap(t, find.text('Bloquear 203.0.113.9'));
      expect(find.textContaining('tu propia conexión'), findsOneWidget);
      await tap(t, find.text('Cancelar'));
      expect(panel.calls, isEmpty);
      await tap(t, find.text('Bloquear 203.0.113.9'));
      await tap(t, find.widgetWithText(FilledButton, 'Bloquear'));
      expect(panel.calls, ['block 203.0.113.9']);
    });

    testWidgets('iniciar el servicio que se detuvo', (t) async {
      await open(
        t,
        alertState([
          alert(3, service: 'redis'),
          alert(2, service: 'php'),
          alert(1, service: 'docker'),
        ]),
      );
      Future<void> start(int i) async {
        await tap(t, find.text('Iniciar servicio').at(i));
        await tap(t, find.widgetWithText(FilledButton, 'Iniciar'));
      }

      await start(0);
      expect(panel.calls, ['start redis']);
      await start(1);
      expect(panel.calls.last, 'restart php-fpm-82');
      await start(2);
      expect(panel.calls, hasLength(2));
      expect(find.textContaining('no controla ese servicio'), findsOneWidget);
    });

    testWidgets('ajustes: apagar un tipo y preparar WhatsApp', (t) async {
      await open(t, alertState([]));
      expect(find.textContaining('Todo en orden'), findsOneWidget);
      await tap(t, find.byTooltip('Ajustes de alertas'));
      await tap(t, find.text('Ataques'));
      expect(alerts.state.settings.muted, {'attack'});

      await t.scrollUntilVisible(
        find.text('WhatsApp'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tap(t, find.text('WhatsApp'));
      await tap(t, find.text('Avisar por WhatsApp'));
      final fields = find.byType(TextField);
      await t.enterText(fields.at(0), ' 123 ');
      await t.enterText(fields.at(1), 'secreto');
      await t.enterText(fields.at(2), '+525512345678');
      await tap(t, find.text('Guardar y probar'));
      expect(alerts.calls.last, 'test whatsapp');
      expect(alerts.state.channels['whatsapp'], {
        'on': true,
        'phoneId': '123',
        'token': 'secreto',
        'to': '+525512345678',
        'template': 'alerta_servidor',
        'language': 'es_MX',
      });
      expect(find.text('Activo'), findsOneWidget);
    });

    const pending = RuleProposal(
      id: 7,
      site: 'app.ejemplo.mx',
      zone: 'ejemplo.mx',
      blocks: ['/.env', '/xmlrpc.php'],
      text:
          'Un bot buscó archivos con claves y probó contraseñas de WordPress. '
          'Tus visitantes no usan esas direcciones.',
      status: RuleStatus.pending,
      warnings: ['No la apliques si usas Jetpack.'],
      matched: 1240,
      total: 98000,
      days: 29,
    );
    final applied = RuleProposal.fromJson(const {
      'id': 6,
      'site': 'ejemplo.mx',
      'zone': 'ejemplo.mx',
      'blocks': ['/.git'],
      'text': 'Buscaban el código del sitio.',
      'status': 'applied',
      'warnings': <String>[],
      'matched': null,
      'total': null,
      'days': null,
    });
    AlertState withRules() => alertState(
      [
        alert(2, rule: 7, title: 'Claude propone una regla para ejemplo.mx'),
        alert(1, rule: 6, title: 'Claude propone una regla para ejemplo.mx'),
      ],
      rules: AlertRules(
        claude: '••••',
        cloudflare: '••••',
        zones: const ['ejemplo.mx'],
        used: 1,
        limit: 10,
        proposals: [applied, pending],
      ),
    );

    testWidgets('regla propuesta: nada se aplica sin confirmar', (t) async {
      await open(t, withRules());
      expect(find.textContaining('1240 de 98000'), findsOneWidget);
      expect(find.textContaining('Jetpack'), findsOneWidget);
      expect(find.textContaining('No se pudo calcular'), findsOneWidget);
      await tap(t, find.text('Aplicar'));
      await tap(t, find.text('Cancelar'));
      expect(alerts.calls, isEmpty);
      await tap(t, find.text('Aplicar'));
      final before = alerts.fetches.length;
      await tap(t, find.text('Aplicar').last);
      expect(alerts.calls, ['apply 7']);
      expect(alerts.fetches.length, before + 1);
      await tap(t, find.text('Descartar'));
      // El aviso de abajo tapa el botón unos segundos.
      await t.pump(const Duration(seconds: 5));
      await tap(t, find.text('Deshacer'));
      expect(alerts.calls, ['apply 7', 'dismiss 7', 'undo 6']);
    });

    testWidgets('claves de Claude y Cloudflare', (t) async {
      await open(t, withRules());
      await tap(t, find.byTooltip('Ajustes de alertas'));
      await t.scrollUntilVisible(
        find.text('Reglas propuestas por Claude'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tap(t, find.text('Reglas propuestas por Claude'));
      expect(find.textContaining('1 de 10'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, ' sk-ant-x ');
      await tap(t, find.text('Guardar y comprobar'));
      expect(alerts.calls, ['keys sk-ant-x ••••']);
    });

    testWidgets('un servidor anterior no ofrece reglas', (t) async {
      await open(t, alertState([alert(1, rule: 7, body: 'Texto de siempre')]));
      expect(find.text('Texto de siempre'), findsOneWidget);
      await tap(t, find.byTooltip('Ajustes de alertas'));
      expect(find.text('Responder a ataques'), findsNothing);
    });

    final shots = Platform.environment['SHOTS'];
    SiteCertificate ssl(
      String site,
      int days, {
      CertificateProblem? problem,
      bool busy = false,
      String error = '',
    }) => SiteCertificate(
      site: site,
      domains: [site],
      expires: DateTime.now().add(Duration(days: days, hours: 1)),
      problem: problem,
      busy: busy,
      error: error,
    );

    History history(HistoryRange r, {int count = 200}) {
      final end = DateTime(2027, 1, 2, 18);
      const step = Duration(minutes: 5);
      return History(
        start: end.subtract(const Duration(days: 1)),
        end: end,
        step: step,
        points: [
          for (var i = 0; i < count; i++)
            // Dos horas apagado.
            if (i < 100 || i > 124)
              HistoryPoint(
                time: end.subtract(step * (count - i)),
                cpu: 22 + 14 * math.sin(i / 14) + (i % 7),
                peak: 60,
                memory: 61 + i / 40,
                disk: 72,
                up: 90e3 + 60e3 * math.sin(i / 20),
                down: 900e3 + 700e3 * math.sin(i / 11),
              ),
        ],
      );
    }

    testWidgets('gráficas: rangos, y tocar un momento', (t) async {
      await loadFonts(t);
      await open(t, alertState([]));
      alerts.onHistory = history;
      await tap(t, find.text('Más'));
      expect(find.text('Bases de datos'), findsOneWidget);
      if (shots != null) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/13-mas.png'),
        );
      }
      await tap(t, find.text('Gráficas'));
      expect(alerts.calls, ['history day']);
      expect(
        find.text('Promedio de las últimas 24 horas'),
        findsAtLeastNWidgets(2),
      );
      if (shots != null) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/14-graficas.png'),
        );
      }
      await t.tapAt(t.getCenter(find.byType(LineChart).first));
      await t.pumpAndSettle();
      expect(find.textContaining('pico 60 %'), findsOneWidget);
      expect(find.textContaining('Promedio de'), findsNothing);

      if (shots != null) {
        await t.drag(find.byType(ListView), const Offset(0, -900));
        await t.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/15-graficas-red.png'),
        );
        await t.drag(find.byType(ListView), const Offset(0, 900));
        await t.pumpAndSettle();
      }
      await tap(t, find.text('7 d'));
      expect(alerts.calls.last, 'history week');
      expect(find.text('Promedio de los últimos 7 días'), findsWidgets);
    });

    testWidgets('gráficas: sin historial y servidor anterior', (t) async {
      await open(t, alertState([]));
      alerts.onHistory = (r) => history(r, count: 1);
      await tap(t, find.text('Resumen'));
      await tap(t, find.text('Ver gráficas'));
      expect(find.textContaining('Todavía no hay historial'), findsOneWidget);
      alerts.onHistory = (_) => const PanelException('Actualiza Mictlan.');
      await tap(t, find.text('30 d'));
      expect(find.text('Actualiza Mictlan.'), findsOneWidget);
      alerts.onHistory = history;
      await tap(t, find.text('Reintentar'));
      expect(find.byType(LineChart), findsWidgets);
    });

    testWidgets('las bases siguen en Más', (t) async {
      await open(t, alertState([]));
      await tap(t, find.text('Más'));
      await tap(t, find.text('Bases de datos'));
      await tap(t, find.text('Respaldar'));
      expect(panel.calls, ['backup 1']);
    });

    testWidgets('contenedores: ver, reiniciar y leer registros', (t) async {
      await loadFonts(t);
      await open(t, alertState([]));
      await tap(t, find.text('Más'));
      await tap(t, find.text('Docker'));
      expect(find.text('Este servidor no tiene Docker.'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      final now = DateTime.now();
      alerts.containers = DockerState(
        containers: [
          DockerContainer(
            id: 'a',
            name: 'respaldo',
            image: 'alpine:3',
            state: 'exited',
            since: now.subtract(const Duration(hours: 5)),
          ),
          DockerContainer(
            id: 'd',
            name: 'tunel',
            image: 'cloudflare/cloudflared:latest',
            state: 'running',
            since: now.subtract(const Duration(days: 12)),
          ),
          DockerContainer(
            id: 'b',
            name: 'tienda-web-1',
            image: 'nginx:1.29@sha256:abc',
            state: 'running',
            health: 'healthy',
            project: 'tienda',
            since: now.subtract(const Duration(hours: 3, minutes: 5)),
            ports: const [
              DockerPort(8080, 80),
              DockerPort(9000, 9000, local: true),
            ],
          ),
          const DockerContainer(
            id: 'c',
            name: 'tienda-worker-1',
            image: 'tienda/worker:2.4',
            state: 'restarting',
            project: 'tienda',
          ),
        ],
      );
      alerts.logs = [
        for (var i = 0; i < 60; i++)
          LogLine(
            i % 9 == 4
                ? '[warn] upstream tardó 2.31 s en contestar'
                : '172.18.0.1 "GET /producto/${100 + i} HTTP/1.1" 200 5316',
            time: DateTime(2026, 1, 2, 17, 58, i),
          ),
      ];
      await tap(t, find.text('Docker'));
      expect(find.text('Corriendo desde hace 3 h'), findsOneWidget);
      expect(find.text('Detenido hace 5 h'), findsOneWidget);
      expect(find.text('Se cae y vuelve a arrancar'), findsOneWidget);
      expect(find.text('nginx:1.29'), findsOneWidget);
      expect(find.text('Puertos 8080:80, 9000 (solo local)'), findsOneWidget);
      if (shots != null) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/17-docker.png'),
        );
      }
      await tap(t, find.text('tienda-web-1'));
      expect(find.textContaining('/producto/159'), findsOneWidget);
      expect(find.text('Iniciar'), findsNothing);
      if (shots != null) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/18-contenedor.png'),
        );
      }
      await tap(t, find.text('Reiniciar'));
      expect(alerts.calls, isEmpty);
      await tap(t, find.widgetWithText(FilledButton, 'Reiniciar').last);
      expect(alerts.calls, ['docker restart b']);
      await t.pageBack();
      await t.pumpAndSettle();

      // Un túnel en Docker avisa de que la app se queda fuera.
      alerts.logs = const PanelException('Docker no los puede leer.');
      await tap(t, find.text('tunel'));
      expect(find.text('Docker no los puede leer.'), findsOneWidget);
      await tap(t, find.text('Detener'));
      expect(find.textContaining('túnel de Cloudflare'), findsOneWidget);
      await tap(t, find.text('Cancelar'));
      expect(alerts.calls, hasLength(1));
    });

    testWidgets('tareas programadas y errores de un sitio', (t) async {
      await loadFonts(t);
      await open(t, alertState([]));
      alerts
        ..taskList = [
          PanelTask(
            id: 'x1',
            name: 'Base tienda a Pixqui',
            kind: 'database',
            when: 'Todos los días a las 02:30',
            last: DateTime(2026, 1, 2, 2, 30),
          ),
          const PanelTask(
            id: 'x2',
            name: 'Algo nuevo',
            kind: '?',
            active: false,
          ),
        ]
        ..logs = const [LogLine('|-Backup completed')];
      await tap(t, find.text('Más'));
      await tap(t, find.text('Tareas programadas'));
      expect(find.textContaining('Respaldo de bases de datos'), findsOneWidget);
      expect(find.text('Todos los días a las 02:30'), findsOneWidget);
      expect(find.text('Apagada'), findsOneWidget);
      if (shots != null) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/19-tareas.png'),
        );
      }
      await tap(t, find.text('Base tienda a Pixqui'));
      expect(find.textContaining('Backup completed'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();

      alerts.logs = const <LogLine>[];
      await tap(t, find.text('Sitios'));
      if (shots != null) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/20-sitios.png'),
        );
      }
      await tap(t, find.text('Ver errores').first);
      expect(find.text('tienda.ejemplo.com'), findsOneWidget);
      expect(find.textContaining('Sin errores'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();

      alerts.onTraffic = (_) => const PanelException('Sin registro.');
      await tap(t, find.text('Ver tráfico').first);
      expect(alerts.calls.last, 'traffic tienda.ejemplo.com day');
      expect(find.text('Sin registro.'), findsOneWidget);
    });

    test('ejes redondos', () {
      expect(niceTop(0), 1024);
      expect(niceTop(1600 * 1024), 2 * 1024 * 1024);
      expect(niceTop(90 * 1024), 100 * 1024);
    });

    testWidgets('sitios separados por tecnología', (t) async {
      await open(t, alertState([]));
      alerts.techs = {'blog.ejemplo.com': SiteTech.python};
      await tap(t, find.text('Sitios'));
      for (final s in ['Todos 3', 'PHP 1', 'Node.js 1', 'Python 1']) {
        expect(find.text(s), findsOneWidget);
      }
      // Un proyecto de Node se apaga, no se pausa.
      expect(find.byType(Switch), findsNWidgets(3));
      await tap(t, find.text('Node.js 1'));
      await tap(t, find.byType(Switch));
      expect(find.text('¿Apagar api?'), findsOneWidget);
      await tap(t, find.text('Cancelar'));
      await tap(t, find.text('Python 1'));
      expect(find.text('blog.ejemplo.com'), findsOneWidget);
      expect(find.text('tienda.ejemplo.com'), findsNothing);
      await tap(t, find.text('Todos 3'));
      expect(find.text('tienda.ejemplo.com'), findsOneWidget);
    });

    testWidgets('renovar un SSL desde Sitios', (t) async {
      await loadFonts(t);
      await open(t, alertState([]));
      const site = 'tienda.ejemplo.com';
      alerts.ssl = [
        [ssl(site, 9), ssl('blog.ejemplo.com', 5, problem: .issuer)],
        [ssl(site, 9, busy: true)],
        const PanelException('sin red'),
        [ssl(site, 9, busy: true)],
        [ssl(site, 89, problem: .early)],
      ];
      await tap(t, find.text('Sitios'));
      expect(find.text('El certificado vence en 9 días'), findsOneWidget);
      expect(find.textContaining('donde lo sacaste'), findsOneWidget);
      if (shots != null) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('$shots/12-ssl.png'),
        );
      }
      await tap(t, find.text('Renovar SSL'));
      expect(alerts.calls, isEmpty);
      await t.tap(find.text('Renovar'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(alerts.calls, ['renew $site']);
      expect(find.textContaining('Renovando.'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await t.pump(const Duration(seconds: 4));
      }
      await t.pumpAndSettle();
      expect(find.text('Se renovó el SSL de $site.'), findsOneWidget);
      expect(find.text('El certificado vence en 89 días'), findsOneWidget);
      expect(find.text('Renovar SSL'), findsNothing);
    });

    testWidgets('renovar desde la alerta, y por qué falló', (t) async {
      await open(t, alertState([alert(1, kind: .ssl, cert: 'a.com')]));
      alerts.ssl = [
        [ssl('a.com', 9, error: 'No se pudo entrar al sitio.')],
      ];
      await tap(t, find.text('Renovar SSL'));
      await tap(t, find.text('Renovar'));
      expect(find.text('No se pudo entrar al sitio.'), findsOneWidget);
      expect(find.text('Renovar SSL'), findsOneWidget);
    });

    testWidgets('un servidor anterior enseña los sitios igual', (t) async {
      await open(t, alertState([]));
      alerts.ssl = [const PanelException('viejo')];
      await tap(t, find.text('Sitios'));
      expect(find.text('tienda.ejemplo.com'), findsOneWidget);
      expect(find.text('Renovar SSL'), findsNothing);
    });

    testWidgets('capturas', (t) async {
      await loadFonts(t);
      debugDisableShadows = false;
      final now = DateTime.now();
      await open(
        t,
        alertState([
          alert(
            4,
            time: now,
            level: AlertLevel.critical,
            kind: AlertKind.service,
            title: 'Se detuvo MySQL',
            body: 'El servicio estaba en marcha y ya no lo está.',
            service: 'mysql',
          ),
          alert(
            3,
            time: now.subtract(const Duration(days: 1)),
            level: AlertLevel.critical,
            title: 'Intentan entrar por SSH',
            body: '34 contraseñas incorrectas en 10 minutos.',
            ip: '203.0.113.9',
          ),
          alert(
            2,
            time: now.subtract(const Duration(days: 1)),
            kind: AlertKind.disk,
            title: 'El disco / está al 91 %',
            body: 'Libera espacio antes de que se llene.',
          ),
          alert(
            1,
            time: now.subtract(const Duration(days: 2)),
            level: AlertLevel.info,
            kind: AlertKind.outage,
            title: 'Volvió internet',
            body: 'El servidor estuvo 4 minutos sin conexión.',
          ),
        ]),
      );
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('$shots/$name.png'),
      );
      await shot('7-alertas');
      await tap(t, find.byTooltip('Ajustes de alertas'));
      await shot('8-ajustes');
      await t.scrollUntilVisible(
        find.text('WhatsApp'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tap(t, find.text('WhatsApp'));
      await shot('9-whatsapp');
      debugDisableShadows = true;
    }, skip: shots == null);

    testWidgets('capturas de reglas', (t) async {
      await loadFonts(t);
      debugDisableShadows = false;
      await open(t, withRules());
      Future<void> shot(String name) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('$shots/$name.png'),
      );
      await shot('10-regla');
      await tap(t, find.byTooltip('Ajustes de alertas'));
      await t.scrollUntilVisible(
        find.text('Reglas propuestas por Claude'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tap(t, find.text('Reglas propuestas por Claude'));
      await shot('11-claves');
      debugDisableShadows = true;
    }, skip: shots == null);
  });
}
