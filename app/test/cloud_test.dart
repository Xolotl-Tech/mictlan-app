import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mictlan/panels/backups.dart';
import 'package:mictlan/panels/panel_http.dart';
import 'package:mictlan/ui/cloud_page.dart';
import 'package:mictlan/ui/theme.dart';

import 'support/fonts.dart';

class FakeBackups implements BackupsClient {
  FakeBackups(this.state);
  Map<String, dynamic> state;
  final calls = <Object>[];

  Future<CloudBackups> _do(Object call, [Map<String, dynamic>? next]) async {
    calls.add(call);
    state = {...state, ...?next};
    return CloudBackups.fromJson(state);
  }

  @override
  Future<CloudBackups> fetch() async => CloudBackups.fromJson(state);
  @override
  Future<CloudBackups> connect({
    required String url,
    required String login,
    required String password,
  }) async {
    if (password == 'mala') throw const PanelException('No aceptó la clave.');
    final next = {'url': url, 'login': login, 'recipient': 'age1nueva'};
    await _do((url, login, password), next);
    return CloudBackups.fromJson({...state, 'key': 'AGE-SECRET-KEY-1NUEVA'});
  }

  @override
  Future<CloudBackups> start(String recipient) =>
      _do('start $recipient', {'on': true});
  @override
  Future<CloudBackups> settings({
    required int keep,
    required List<String> skip,
  }) => _do((keep, skip.join(',')));
  @override
  Future<CloudBackups> runNow() => _do('run');
  @override
  Future<CloudBackups> stop() => _do('stop', {'on': false, 'login': ''});
  @override
  Future<CloudBackups> restore(String id, String key) =>
      _do('restore $id $key', {
        'restore': {
          'copy': id,
          'busy': false,
          'path': '/www/backup/database/db_tienda_20260102_023000.sql.gz',
        },
      });
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final shots = Platform.environment['SHOTS'];
  final at =
      DateTime.now()
          .subtract(const Duration(hours: 9))
          .millisecondsSinceEpoch ~/
      1000;
  Map<String, dynamic> item(String id, int size, {bool skip = false}) => {
    'id': id,
    'kind': id.split('/').first,
    'name': id.split('/').last,
    'size': size,
    'time': at,
    'skip': skip,
  };
  Map<String, dynamic> copy(String id, String item, int days) => {
    'id': id,
    'item': item,
    'file': 'db_tienda_20260102_023000.sql.gz',
    'size': 48 << 20,
    'time': at - days * 86400,
    'recipient': 'age1nueva',
  };
  Map<String, dynamic> state() => {
    'on': false,
    'url': '',
    'login': '',
    'recipient': '',
    'keep': 3,
    'used': 3400 << 20,
    'total': 5 << 30,
    'error': '',
    'busy': '',
    'done': 0,
    'items': [
      item('database/tienda', 48 << 20),
      item('site/tienda.ejemplo.com', 610 << 20),
      item('site/blog.ejemplo.com', 1900 << 20, skip: true),
    ],
    'copies': <Object>[],
    'exchange': true,
  };

  late FakeBackups server;
  Future<void> open(WidgetTester t) async {
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await loadFonts(t);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(shotLook),
        debugShowCheckedModeBanner: false,
        onGenerateRoute: (_) => null,
        onGenerateInitialRoutes: above(
          CloudPage(client: server, onUntrusted: (_) async {}),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> shot(String name) async {
    if (shots == null) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('$shots/$name.png'),
    );
  }

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('conectar, guardar la llave y empezar', (t) async {
    server = FakeBackups(state());
    await open(t);
    expect(find.byType(TextField), findsNWidgets(2));
    await shot('24-nube-cuenta');
    await t.tap(find.text('Usar otro Nextcloud'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(3));
    await t.tap(find.text('Usar Pixqui Cloud'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).at(0), 'chris');
    await t.enterText(find.byType(TextField).at(1), 'mala');
    await t.tap(find.text('Conectar'));
    await t.pumpAndSettle();
    expect(find.text('No aceptó la clave.'), findsOneWidget);
    await t.enterText(find.byType(TextField).at(1), 'buena');
    await t.tap(find.text('Conectar'));
    await t.pumpAndSettle();
    expect(server.calls, [('https://app.pixqui.cloud', 'chris', 'buena')]);
    expect(find.text('AGE-SECRET-KEY-1NUEVA'), findsOneWidget);
    await shot('25-nube-llave');
    // Sin confirmar que se guardó, no empieza.
    await t.tap(find.text('Empezar a subir'));
    await t.pumpAndSettle();
    expect(server.calls, hasLength(1));
    await t.tap(find.byType(Checkbox));
    await t.pump();
    await t.tap(find.text('Empezar a subir'));
    await t.pumpAndSettle();
    expect(server.calls.last, 'start age1nueva');
    expect(find.text('Todavía no hay copias.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a un servidor anterior no se le da la de la cuenta', (t) async {
    server = FakeBackups({...state(), 'exchange': false});
    await open(t);
    expect(find.text('Contraseña de aplicación'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('elegir qué se sube y traer una copia', (t) async {
    FlutterSecureStorage.setMockInitialValues({
      'backup_keys': '{"age1nueva":"AGE-SECRET-KEY-1NUEVA"}',
    });
    server = FakeBackups({
      ...state(),
      'on': true,
      'url': 'https://app.pixqui.cloud',
      'login': 'chris',
      'recipient': 'age1nueva',
      'copies': [
        copy('a', 'database/tienda', 1),
        copy('b', 'database/tienda', 0),
      ],
    });
    await open(t);
    await shot('26-nube');
    await t.tap(find.byType(Switch).first);
    await t.pumpAndSettle();
    expect(server.calls.last, (3, 'database/tienda,site/blog.ejemplo.com'));
    await t.scrollUntilVisible(find.text('Traer').first, 200);
    await t.ensureVisible(find.text('Traer').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Traer').first);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Traer'));
    await t.pumpAndSettle();
    expect(server.calls.last, 'restore b AGE-SECRET-KEY-1NUEVA');
    await t.drag(find.byType(ListView), const Offset(0, 900));
    await t.pumpAndSettle();
    expect(find.text('La copia ya está en tu servidor'), findsOneWidget);
    await t.tap(find.byTooltip('Más opciones'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cerrar sesión'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Cerrar sesión'));
    await t.pumpAndSettle();
    expect(server.calls.last, 'stop');
    expect(find.text('Conectar'), findsOneWidget);
    // Al volver a entrar tampoco se pide la dirección.
    expect(find.byType(TextField), findsNWidgets(2));
    await t.pumpWidget(const SizedBox());
  });
}
