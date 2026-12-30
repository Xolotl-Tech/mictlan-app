import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tezcpanel/data/alert_watch.dart';
import 'package:tezcpanel/data/server_store.dart';
import 'package:tezcpanel/panels/alerts.dart';
import 'package:tezcpanel/panels/link.dart';
import 'package:tezcpanel/panels/models.dart';
import 'package:tezcpanel/panels/panel_http.dart';
import 'package:tezcpanel/ui/alerts_page.dart';
import 'package:tezcpanel/ui/server_page.dart';
import 'package:tezcpanel/ui/theme.dart';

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
          theme: buildTheme(Brightness.light),
          home: ServerPage(
            store: store,
            server: server,
            createClient: (c) => panel = FakeClient(c),
            connectAlerts: (_) => alerts,
            showAlerts: true,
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

    final shots = Platform.environment['SHOTS'];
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
            title: 'El disco / está al 91 %',
            body: 'Libera espacio antes de que se llene.',
          ),
          alert(
            1,
            time: now.subtract(const Duration(days: 2)),
            level: AlertLevel.info,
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
  });
}
