import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tezcpanel/data/server_store.dart';
import 'package:tezcpanel/main.dart';
import 'package:tezcpanel/panels/link.dart';
import 'package:tezcpanel/panels/models.dart';
import 'package:tezcpanel/panels/panel_http.dart';
import 'package:tezcpanel/ui/server_form_page.dart';
import 'package:tezcpanel/ui/theme.dart';

import 'support/fake_client.dart';

final prod = ServerConfig(
  id: '1',
  name: 'Producción',
  kind: PanelKind.aapanel,
  origin: Uri.parse('https://203.0.113.10:8888'),
  secret: 'k',
);
final tezca = ServerConfig(
  id: '2',
  name: 'Pruebas',
  kind: PanelKind.tezcapanel,
  origin: Uri.parse('https://panel.ejemplo.com'),
  user: 'yo@ejemplo.com',
  secret: 'p',
);

void main() {
  late ServerStore store;
  late List<FakeClient> clients;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    store = ServerStore();
    clients = [];
  });

  Future<void> open(
    WidgetTester t, {
    List<ServerConfig> servers = const [],
    void Function(ServerConfig)? onMetrics,
  }) async {
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    for (final s in servers) {
      await store.save(s);
    }
    await t.pumpWidget(
      TezcpanelApp(
        store: store,
        createClient: (c) {
          final client = FakeClient(c, onMetrics: onMetrics);
          clients.add(client);
          return client;
        },
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('agregar un servidor con certificado autofirmado', (t) async {
    await open(
      t,
      onMetrics: (c) {
        if (c.pinnedCert != 'ab12') {
          throw const UntrustedCertificate('ab12', changed: false);
        }
      },
    );
    await tap(t, find.text('Agregar servidor'));
    await tap(t, find.text('Conectar y guardar'));
    expect(find.text('Pega la clave de API.'), findsOneWidget);

    final fields = find.byType(TextFormField);
    await t.enterText(fields.at(1), '203.0.113.10:8888/entrada');
    await t.enterText(fields.at(2), 'clave');
    await tap(t, find.text('Conectar y guardar'));
    expect(find.textContaining('AB12'), findsOneWidget);
    await tap(t, find.text('Cancelar'));
    expect(store.servers, isEmpty);

    await tap(t, find.text('Conectar y guardar'));
    await tap(t, find.text('Confiar'));
    expect(store.servers.single.pinnedCert, 'ab12');
    expect('${store.servers.single.origin}', 'https://203.0.113.10:8888');
    expect(find.text('En línea'), findsOneWidget);

    final reloaded = ServerStore();
    await reloaded.load();
    expect(reloaded.servers.single.secret, 'clave');
  });

  testWidgets('no se guarda si la conexión falla', (t) async {
    await open(
      t,
      onMetrics: (_) => throw const PanelException('La clave no es correcta.'),
    );
    await tap(t, find.text('Agregar servidor'));
    await tap(t, find.text('Tezcapanel'));
    final fields = find.byType(TextFormField);
    await t.enterText(fields.at(1), '10.0.0.4:8080');
    await t.pump();
    expect(find.textContaining('sin cifrar'), findsOneWidget);
    await t.enterText(fields.at(2), 'yo@ejemplo.com');
    await t.enterText(fields.at(3), 'x');
    await tap(t, find.text('Conectar y guardar'));
    expect(find.text('La clave no es correcta.'), findsOneWidget);
    expect(store.servers, isEmpty);
  });

  testWidgets('detener un servicio pide confirmación', (t) async {
    await open(t, servers: [prod]);
    await tap(t, find.text('Producción'));
    await tap(t, find.text('Servicios'));
    await tap(t, find.byTooltip('Acciones de Nginx'));
    await tap(t, find.text('Detener'));
    await tap(t, find.text('Cancelar'));
    expect(clients.last.calls, isEmpty);

    await tap(t, find.byTooltip('Acciones de Nginx'));
    await tap(t, find.text('Detener'));
    await tap(t, find.widgetWithText(FilledButton, 'Detener'));
    expect(clients.last.calls, ['stop nginx']);
    expect(find.text('Nginx detenido.'), findsOneWidget);
    expect(find.text('Detenido'), findsNWidgets(2));
  });

  testWidgets('Tezcapanel no ofrece lo que no puede hacer', (t) async {
    await open(t, servers: [tezca]);
    await tap(t, find.text('Pruebas'));
    await tap(t, find.text('Sitios'));
    expect(find.byType(Switch), findsNothing);
    expect(find.textContaining('Solo lectura'), findsOneWidget);
    await tap(t, find.byTooltip('Más opciones'));
    expect(find.text('Reiniciar servidor'), findsNothing);
  });

  testWidgets('el resumen se refresca y se detiene al fallar', (t) async {
    var calls = 0;
    var broken = false;
    await open(
      t,
      servers: [prod],
      onMetrics: (_) {
        calls++;
        if (broken) throw const PanelException('Sin red.');
      },
    );
    await tap(t, find.text('Producción'));
    final start = calls;
    await t.pump(const Duration(seconds: 5));
    await t.pump();
    expect(calls, start + 1);
    broken = true;
    await t.pump(const Duration(seconds: 5));
    await t.pump();
    expect(find.textContaining('Datos anteriores'), findsOneWidget);
    await t.pump(const Duration(minutes: 1));
    expect(calls, start + 2);
  });

  testWidgets('quitar un servidor', (t) async {
    await open(t, servers: [prod]);
    await tap(t, find.text('Producción'));
    await tap(t, find.byTooltip('Más opciones'));
    await tap(t, find.text('Quitar de la app'));
    await tap(t, find.text('Quitar'));
    expect(store.servers, isEmpty);
    expect(find.text('Agregar servidor'), findsOneWidget);
  });

  testWidgets('enlace remoto: el código se canjea una sola vez', (t) async {
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    var pairs = 0;
    var wrongPassword = true;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ServerFormPage(
          store: store,
          pair: (link, code) async {
            pairs++;
            expect(code, 'abc');
            return PanelLink(relay: link.relay, id: link.id, token: 'tk');
          },
          createClient: (c) => FakeClient(
            c,
            onMetrics: (_) {
              if (wrongPassword) throw const PanelException('Mal.');
            },
          ),
        ),
      ),
    );
    await tap(t, find.text('Acceso remoto'));
    final fields = find.byType(TextFormField);
    await t.enterText(fields.at(1), 'tezca://link?relay=x');
    await t.enterText(fields.at(2), 'clave');
    await tap(t, find.text('Conectar y guardar'));
    expect(find.textContaining('no está completo'), findsOneWidget);
    await t.enterText(
      fields.at(1),
      'tezca://link?relay=ejemplo.com%3A7443&id=${'A' * 43}&code=abc',
    );
    await tap(t, find.text('Conectar y guardar'));
    expect(find.text('Mal.'), findsOneWidget);
    wrongPassword = false;
    await tap(t, find.text('Conectar y guardar'));
    expect(pairs, 1);
    expect(store.servers.single.link!.token, 'tk');
  });

  // Capturas: SHOTS=carpeta flutter test --update-goldens test/app_test.dart
  final shots = Platform.environment['SHOTS'];
  testWidgets('capturas', (t) async {
    final fonts =
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
        'material_fonts';
    for (final (family, files) in [
      (
        'Roboto',
        ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf'],
      ),
      ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    ]) {
      await t.runAsync(() {
        final loader = FontLoader(family);
        for (final f in files) {
          final bytes = File('$fonts/$f').readAsBytesSync();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        return loader.load();
      });
    }
    Future<void> shot(String name) => expectLater(
      find.byType(TezcpanelApp),
      matchesGoldenFile('$shots/$name.png'),
    );
    debugDisableShadows = false;
    await open(t, servers: [prod, tezca]);
    await shot('1-servidores');
    await tap(t, find.text('Agregar'));
    await shot('2-agregar');
    await tap(t, find.text('Acceso remoto'));
    await shot('6-remoto');
    await tap(t, find.byType(BackButton));
    await tap(t, find.text('Producción'));
    await shot('3-resumen');
    await tap(t, find.text('Servicios'));
    await shot('4-servicios');
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await tap(t, find.text('Sitios'));
    await shot('5-sitios-oscuro');
    debugDisableShadows = true;
  }, skip: shots == null);
}
