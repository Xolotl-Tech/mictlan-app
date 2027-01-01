import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mictlan/data/server_store.dart';
import 'package:mictlan/main.dart';
import 'package:mictlan/panels/link.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/ui/home_page.dart';

import 'support/fake_client.dart';
import 'support/fonts.dart';

ServerConfig server(
  String id,
  String name, [
  PanelKind kind = PanelKind.aapanel,
]) => ServerConfig(
  id: id,
  name: name,
  kind: kind,
  origin: Uri.parse('https://203.0.113.$id:8888'),
  secret: 'clave-$id',
);

final tienda = server('10', 'Tienda');
final pedidos = server('11', 'Pedidos', PanelKind.tezcapanel);
final citas = server('12', 'Citas', PanelKind.tezcapanel);
final pruebas = server('13', 'Pruebas', PanelKind.tezcapanel);

/// Lo que dejó guardado la 2.5.1, que no sabía de grupos.
Map<String, String> saved(List<ServerConfig> servers) => {
  'servers_v1': jsonEncode([for (final s in servers) s.toJson()]),
};

void main() {
  Future<ServerStore> stored(Map<String, String> values) async {
    FlutterSecureStorage.setMockInitialValues(values);
    final store = ServerStore();
    await store.load();
    return store;
  }

  List<(String, Set<String>)> groups(ServerStore s) => [
    for (final g in s.groups.value) (g.name, g.servers),
  ];

  group('guardado', () {
    test('al actualizar siguen los servidores, sin ningún grupo', () async {
      final before = saved([tienda, citas]);
      final store = await stored(before);
      await store.migrate();
      expect(store.servers.map((s) => s.secret), ['clave-10', 'clave-12']);
      expect(store.groups.value, isEmpty);

      await store.saveGroup(
        const ServerGroup(id: 'a', name: 'Café', servers: {'10'}),
      );
      const disk = FlutterSecureStorage();
      // Los grupos no tocan lo de los servidores: la 2.5.1 lo lee igual.
      expect(await disk.read(key: 'servers_v1'), before['servers_v1']);
      final again = ServerStore();
      await again.load();
      expect(groups(again).single.$1, 'Café');
      expect(groups(again).single.$2, {'10'});
    });

    test('unos grupos dañados no esconden los servidores', () async {
      final store = await stored({
        ...saved([tienda]),
        'groups_v1': '{mal',
      });
      expect(store.servers.single.name, 'Tienda');
      expect(store.groups.value, isEmpty);
    });

    test('un servidor está en un solo grupo', () async {
      final store = await stored(saved([tienda, citas]));
      await store.saveGroup(
        const ServerGroup(id: 'a', name: 'A', servers: {'10', '12'}),
      );
      await store.saveGroup(
        const ServerGroup(id: 'b', name: 'B', servers: {'12'}),
      );
      expect(groups(store).map((g) => g.$2), [
        {'10'},
        {'12'},
      ]);
      await store.assign('10', 'b');
      expect(groups(store).map((g) => g.$2), [
        <String>{},
        {'12', '10'},
      ]);
      await store.assign('10', null);
      expect(store.groupOf('10'), isNull);
      await store.moveGroup('b', up: true);
      expect(groups(store).map((g) => g.$1), ['B', 'A']);
      await store.moveGroup('b', up: true);
      expect(groups(store).map((g) => g.$1), ['B', 'A']);
      await store.remove('12');
      expect(groups(store).first.$2, isEmpty);
      await store.removeGroup('b');
      expect(groups(store).single.$1, 'A');
      expect(store.servers.single.name, 'Tienda');
    });

    test('actualizar mientras se guarda no borra nada', () async {
      final store = await stored(saved([tienda]));
      await Future.wait([
        store.save(citas),
        store.load(),
        store.save(pruebas),
        store.load(),
      ]);
      await store.save(pedidos);
      expect(store.servers.map((s) => s.id), ['10', '12', '13', '11']);
    });
  });

  Future<ServerStore> open(
    WidgetTester t, {
    List<ServerConfig> servers = const [],
    List<ServerGroup> groups = const [],
    void Function(ServerConfig)? onMetrics,
  }) async {
    FlutterSecureStorage.setMockInitialValues(
      servers.isEmpty ? {} : saved(servers),
    );
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final store = ServerStore();
    for (final g in groups) {
      await store.saveGroup(g);
    }
    await t.pumpWidget(
      MictlanApp(
        store: store,
        createClient: (c) => FakeClient(c, onMetrics: onMetrics),
      ),
    );
    await t.pumpAndSettle();
    return store;
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('crear un grupo, llenarlo, cambiarlo y borrarlo', (t) async {
    final store = await open(t, servers: [tienda, citas]);
    expect(find.text('Sin grupo'), findsNothing);

    await tap(t, find.byTooltip('Agregar'));
    await tap(t, find.text('Grupo'));
    await tap(t, find.text('Crear grupo'));
    expect(find.text('Escribe un nombre.'), findsOneWidget);
    await t.enterText(find.byType(TextFormField), ' Café Aurora ');
    await tap(t, find.text('Tienda'));
    await tap(t, find.text('Crear grupo'));
    expect(store.groups.value.single.name, 'Café Aurora');
    expect(find.text('Café Aurora'), findsOneWidget);
    final y = [
      for (final s in ['Café Aurora', 'Tienda', 'Sin grupo', 'Citas'])
        t.getTopLeft(find.text(s)).dy,
    ];
    expect(y, [...y]..sort());

    await tap(t, find.byTooltip('Agregar'));
    await tap(t, find.text('Grupo'));
    await t.enterText(find.byType(TextFormField), 'café aurora');
    await tap(t, find.text('Crear grupo'));
    expect(find.text('Ya tienes un grupo con ese nombre.'), findsOneWidget);
    expect(find.text('Ahora está en Café Aurora'), findsOneWidget);
    await t.enterText(find.byType(TextFormField), 'Clínica');
    await tap(t, find.text('Crear grupo'));
    expect(find.text('Todavía no tiene servidores'), findsOneWidget);

    await tap(t, find.byTooltip('Acciones de Clínica'));
    await tap(t, find.text('Mover arriba'));
    expect(store.groups.value.first.name, 'Clínica');

    await tap(t, find.byTooltip('Acciones de Café Aurora'));
    await tap(t, find.text('Borrar grupo'));
    await tap(t, find.widgetWithText(FilledButton, 'Borrar grupo'));
    expect(store.groups.value.single.name, 'Clínica');
    expect(store.servers.length, 2);
    expect(find.text('Tienda'), findsOneWidget);
  });

  testWidgets('mover un servidor desde su pantalla', (t) async {
    final store = await open(t, servers: [tienda]);
    await tap(t, find.text('Tienda'));
    await tap(t, find.byTooltip('Más opciones'));
    await tap(t, find.text('Mover a un grupo'));
    // Sin grupos todavía, va directo a crear el primero, con él ya marcado.
    await t.enterText(find.byType(TextFormField), 'Café');
    await tap(t, find.text('Crear grupo'));
    expect(store.groupOf('10')?.name, 'Café');
    expect(find.text('Café'), findsOneWidget);

    await tap(t, find.byTooltip('Más opciones'));
    await tap(t, find.text('Mover a un grupo'));
    await tap(t, find.text('Sin grupo'));
    expect(store.groupOf('10'), isNull);
  });

  testWidgets('cambiar el nombre de un servidor', (t) async {
    final linked = ServerConfig(
      id: '10',
      name: 'Enlace',
      kind: PanelKind.aapanel,
      origin: Uri.parse('https://panel.mictlan'),
      secret: '',
      pinnedCert: 'ab12',
      link: PanelLink(relay: 'r.mx', id: 'A' * 43, token: 't'),
    );
    final store = await open(
      t,
      servers: [linked, citas],
      groups: const [
        ServerGroup(id: 'a', name: 'Café', servers: {'10'}),
      ],
    );
    final before = store.servers.first.toJson();
    var told = 0;
    store.addListener(() => told++);

    await tap(t, find.byTooltip('Acciones de Enlace'));
    await tap(t, find.text('Cambiar nombre'));
    await t.enterText(find.byType(TextFormField), '  ');
    await tap(t, find.text('Guardar'));
    expect(find.text('Escribe un nombre.'), findsOneWidget);
    await t.enterText(find.byType(TextFormField), ' Producción ');
    await tap(t, find.text('Guardar'));
    expect(find.text('Producción'), findsOneWidget);
    expect(find.text('Enlace'), findsNothing);
    // Así se enteran los avisos del teléfono.
    expect(told, 1);
    expect(store.groupOf('10')?.name, 'Café');

    await tap(t, find.text('Producción'));
    await tap(t, find.byTooltip('Más opciones'));
    await tap(t, find.text('Cambiar nombre'));
    await t.enterText(find.byType(TextFormField), 'Tienda');
    await tap(t, find.text('Guardar'));
    expect(find.text('Tienda'), findsOneWidget);

    // Nada más cambió, y quedó guardado.
    final again = ServerStore();
    await again.load();
    expect(again.servers.first.toJson(), {...before, 'name': 'Tienda'});
    expect(again.servers.last.name, 'Citas');
  });

  testWidgets('agregar un servidor dentro de un grupo', (t) async {
    final store = await open(
      t,
      groups: const [ServerGroup(id: 'a', name: 'Café')],
    );
    await tap(t, find.text('Todavía no tiene servidores'));
    expect(find.text('Café'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await t.enterText(fields.at(1), '203.0.113.10:8888');
    await t.enterText(fields.at(2), 'clave');
    await tap(t, find.text('Conectar y guardar'));
    expect(store.groupOf(store.servers.single.id)?.name, 'Café');
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('el botón de actualizar vuelve a leer todo', (t) async {
    final asked = <String>[];
    await open(t, servers: [tienda], onMetrics: (c) => asked.add(c.id));
    expect(asked, ['10']);
    // Guardado sin que esta pantalla se entere.
    final other = ServerStore();
    await other.load();
    await other.save(citas);
    await other.saveGroup(
      const ServerGroup(id: 'a', name: 'Clínica', servers: {'12'}),
    );
    await t.pumpAndSettle();
    expect(find.text('Citas'), findsNothing);
    asked.clear();
    await tap(t, find.byTooltip('Actualizar'));
    expect(find.text('Citas'), findsOneWidget);
    expect(find.text('Clínica'), findsOneWidget);
    expect(asked.toSet(), {'10', '12'});
  });

  testWidgets('cabe en un teléfono chico con letra grande', (t) async {
    // Con la letra de verdad: la de las pruebas es mucho más ancha.
    await loadFonts(t);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    await open(
      t,
      servers: [tienda],
      groups: [
        ServerGroup(id: 'a', name: 'M' * 40, servers: const {'10'}),
      ],
    );
    t.view.physicalSize = const Size(960, 1700);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  // Capturas: SHOTS=carpeta flutter test --update-goldens test/groups_test.dart
  final shots = Platform.environment['SHOTS'];
  testWidgets('capturas', (t) async {
    await loadFonts(t);
    Future<void> shot(String name) => expectLater(
      find.byType(MictlanApp),
      matchesGoldenFile('$shots/$name.png'),
    );
    debugDisableShadows = false;
    await open(
      t,
      servers: [tienda, pedidos, citas, pruebas],
      groups: const [
        ServerGroup(id: 'a', name: 'Café Aurora', servers: {'10', '11'}),
        ServerGroup(id: 'b', name: 'Clínica Roble', servers: {'12'}),
      ],
    );
    await shot('1-grupos');
    await tap(t, find.byTooltip('Agregar'));
    await shot('2-menu-agregar');
    await tap(t, find.text('Grupo'));
    await t.enterText(find.byType(TextFormField), 'Estudio Lima');
    await tap(t, find.text('Pruebas'));
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pumpAndSettle();
    await shot('3-nuevo-grupo');
    await tap(t, find.byType(BackButton));
    await tap(t, find.byTooltip('Acciones de Café Aurora'));
    await shot('4-menu-grupo');
    await t.tapAt(const Offset(20, 800));
    await t.pumpAndSettle();
    await tap(t, find.byTooltip('Acciones de Tienda'));
    await shot('6-menu-servidor');
    await tap(t, find.text('Cambiar nombre'));
    await shot('7-cambiar-nombre');
    await tap(t, find.text('Cancelar'));
    await t.pumpAndSettle();
    await tap(t, find.text('Citas'));
    await tap(t, find.byTooltip('Más opciones'));
    await tap(t, find.text('Mover a un grupo'));
    await shot('5-mover');
    debugDisableShadows = true;
  }, skip: shots == null);
}
