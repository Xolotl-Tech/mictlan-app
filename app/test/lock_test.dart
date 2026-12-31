import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mictlan/data/app_lock.dart';
import 'package:mictlan/data/guarded.dart';
import 'package:mictlan/data/server_store.dart';
import 'package:mictlan/main.dart';
import 'package:mictlan/panels/alerts.dart';
import 'package:mictlan/panels/docker.dart';
import 'package:mictlan/panels/models.dart';

import 'package:mictlan/ui/parts.dart';

import 'support/fake_alerts.dart';
import 'support/fake_client.dart';
import 'support/fonts.dart';

class FakeAuth extends Fake implements LocalAuthentication {
  bool supported = true;
  int asked = 0;

  /// true entra, false no reconoce, un código falla.
  Object answer = true;

  /// Lo que tarda el teléfono en contestar al arrancar.
  Future<void>? slow;

  @override
  Future<bool> isDeviceSupported() async {
    await slow;
    return supported;
  }

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async => [
    BiometricType.face,
  ];
  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<Object> authMessages = const [],
    bool biometricOnly = false,
    bool sensitiveTransaction = true,
    bool persistAcrossBackgrounding = false,
  }) async {
    asked++;
    expectSync(biometricOnly, isFalse, reason: 'sin salida si Face ID falla');
    if (answer case final LocalAuthExceptionCode code) {
      throw LocalAuthException(code: code);
    }
    return answer as bool;
  }
}

final server = ServerConfig(
  id: '1',
  name: 'Producción',
  kind: PanelKind.aapanel,
  origin: Uri.parse('https://203.0.113.10:8888'),
  secret: 'k',
);

void main() {
  late ServerStore store;
  late FakeAuth auth;
  late DateTime clock;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    store = ServerStore();
    auth = FakeAuth();
    clock = DateTime(2027);
  });

  /// El bloqueo contesta entre dos cuadros: un solo asentar no lo ve.
  Future<void> settle(WidgetTester t) async {
    await t.pumpAndSettle();
    await t.pumpAndSettle();
  }

  Future<AppLock> open(WidgetTester t, {bool empty = false}) async {
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    if (!empty) await store.save(server);
    final lock = AppLock(store, auth: auth, now: () => clock)..attach();
    addTearDown(lock.dispose);
    await t.pumpWidget(
      MictlanApp(store: store, createClient: FakeClient.new, lock: lock),
    );
    await settle(t);
    return lock;
  }

  Future<void> leave(WidgetTester t, Duration away) async {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    clock = clock.add(away);
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(t);
  }

  final name = find.text('Producción');
  final button = find.text('Desbloquear');

  testWidgets('la pirámide sale mientras no se sabe si hay bloqueo', (t) async {
    await loadFonts(t);
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    final ready = Completer<void>();
    auth.slow = ready.future;
    final lock = AppLock(store, auth: auth, now: () => clock)..attach();
    addTearDown(lock.dispose);
    await t.pumpWidget(
      MictlanApp(store: store, createClient: FakeClient.new, lock: lock),
    );
    expect(find.byType(Splash), findsOneWidget);
    if (Platform.environment['SHOTS'] case final dir?) {
      await expectLater(
        find.byType(MictlanApp),
        matchesGoldenFile('$dir/0-arranque.png'),
      );
    }
    ready.complete();
    await settle(t);
    expect(find.byType(Splash), findsNothing);
  });

  testWidgets('arranca bloqueada y se abre con Face ID', (t) async {
    await loadFonts(t);
    auth.answer = LocalAuthExceptionCode.userCanceled;
    await open(t);
    expect(auth.asked, 1);
    expect(name, findsNothing);
    if (Platform.environment['SHOTS'] case final dir?) {
      await expectLater(
        find.byType(MictlanApp),
        matchesGoldenFile('$dir/bloqueo.png'),
      );
    }
    auth.answer = true;
    await t.tap(button);
    await settle(t);
    expect(name, findsOneWidget);
    expect(button, findsNothing);
  });

  testWidgets('no reconocer deja fuera, y no insiste sola', (t) async {
    auth.answer = false;
    await open(t);
    expect(auth.asked, 1);
    expect(button, findsOneWidget);
    expect(name, findsNothing);
  });

  testWidgets('demasiados intentos lo explica', (t) async {
    auth.answer = LocalAuthExceptionCode.temporaryLockout;
    await open(t);
    expect(find.textContaining('Demasiados intentos'), findsOneWidget);
    expect(name, findsNothing);
  });

  testWidgets('volver rápido no bloquea; tardar, sí, y sigue donde estaba', (
    t,
  ) async {
    await open(t);
    await t.tap(name);
    await settle(t);
    expect(find.text('Resumen'), findsOneWidget);
    await leave(t, const Duration(seconds: 50));
    expect(auth.asked, 1);
    expect(find.text('Resumen'), findsOneWidget);

    auth.answer = false;
    await leave(t, const Duration(minutes: 2));
    expect(auth.asked, 2);
    expect(find.text('Resumen'), findsNothing);
    auth.answer = true;
    await t.tap(button);
    await settle(t);
    expect(find.text('Resumen'), findsOneWidget);
  });

  testWidgets('atrasar el reloj no evita el bloqueo', (t) async {
    await open(t);
    auth.answer = false;
    await leave(t, const Duration(hours: -3));
    expect(button, findsOneWidget);
  });

  testWidgets('tapa la app en cuanto deja de estar al frente', (t) async {
    await open(t);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(name, findsNothing);
    expect(button, findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(name, findsOneWidget);
    expect(auth.asked, 1);
  });

  testWidgets('bloqueada, atrás no toca la pantalla de debajo', (t) async {
    await open(t);
    await t.tap(name);
    await settle(t);
    auth.answer = false;
    await leave(t, const Duration(minutes: 2));
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (c) async {
        calls.add(c.method);
        return null;
      },
    );
    await t.binding.handlePopRoute();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    expect(calls, contains('SystemNavigator.pop'));
    auth.answer = true;
    await t.tap(button);
    await settle(t);
    expect(find.text('Resumen'), findsOneWidget);
  });

  testWidgets('apagar el bloqueo pide Face ID y se recuerda', (t) async {
    final lock = await open(t);
    await t.tap(find.byTooltip('Ajustes'));
    await settle(t);
    auth.answer = false;
    await t.tap(find.text('Proteger la app'));
    await settle(t);
    expect(lock.enabled, isTrue);
    auth.answer = true;
    await t.tap(find.text('Proteger la app'));
    await settle(t);
    expect(lock.enabled, isFalse);

    final asked = auth.asked;
    final next = AppLock(store, auth: auth)..attach();
    addTearDown(next.dispose);
    await settle(t);
    expect(next.locked, isFalse);
    expect(auth.asked, asked);
  });

  testWidgets('cada cambio pide Face ID; consultar, no', (t) async {
    late FakeClient panel;
    await store.save(server);
    final lock = AppLock(store, auth: auth, now: () => clock)..attach();
    addTearDown(lock.dispose);
    await t.pumpWidget(
      MictlanApp(
        store: store,
        createClient: (c) => panel = FakeClient(c),
        lock: lock,
      ),
    );
    await settle(t);
    await t.tap(name);
    await settle(t);
    await t.tap(find.text('Servicios'));
    await settle(t);
    expect(auth.asked, 1);

    Future<void> restart() async {
      await t.tap(find.byTooltip('Acciones de Nginx'));
      await settle(t);
      await t.tap(find.text('Reiniciar'));
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, 'Reiniciar'));
      await settle(t);
    }

    auth.answer = LocalAuthExceptionCode.userCanceled;
    await restart();
    expect(auth.asked, 2);
    expect(panel.calls, isEmpty);
    expect(find.textContaining('No se cambió nada'), findsOneWidget);

    auth.answer = true;
    await restart();
    expect(auth.asked, 3);
    expect(panel.calls, ['restart nginx']);
    clock = clock.add(const Duration(seconds: 5));
    await restart();
    expect(auth.asked, 4);
  });

  test('lo que cambia el servidor pasa por la comprobación', () async {
    var asked = 0;
    Future<T> verify<T>(Future<T> Function() change) {
      asked++;
      return change();
    }

    final panel = GuardedPanel(FakeClient(server), verify);
    final alerts = GuardedAlerts(FakeAlerts([alertState([])]), verify);
    await panel.metrics();
    final service = (await panel.services()).first;
    final site = (await panel.sites()).first;
    final db = (await panel.databases()).first;
    await alerts.fetch();
    await alerts.certificates();
    await alerts.test('app');
    await alerts.docker();
    await alerts.dockerLogs('x');
    await alerts.tasks();
    await alerts.taskLog('x');
    await alerts.siteErrors('x');
    expect(asked, 0);
    for (final change in [
      () => panel.controlService(service, ServiceAction.stop),
      () => panel.setSiteActive(site, false),
      () => panel.backupDatabase(db),
      panel.reboot,
      () => panel.blockIp('203.0.113.9'),
      () => alerts.saveSettings(const AlertSettings()),
      () => alerts.saveChannels(const {}),
      () => alerts.saveRuleKeys(claude: '', cloudflare: ''),
      () => alerts.rule(1, 'apply'),
      () => alerts.renewCertificate('x'),
      () => alerts.dockerControl('x', DockerAction.stop),
    ]) {
      final before = asked;
      await change();
      expect(asked, before + 1);
    }
  });

  testWidgets('sin servidores o sin código en el teléfono no estorba', (
    t,
  ) async {
    final lock = await open(t, empty: true);
    expect(lock.enabled, isTrue);
    expect(auth.asked, 0);
    expect(find.text('Agregar servidor'), findsOneWidget);

    await store.save(server);
    auth.supported = false;
    final other = AppLock(store, auth: auth)..attach();
    addTearDown(other.dispose);
    await settle(t);
    expect(other.locked, isFalse);
  });
}
