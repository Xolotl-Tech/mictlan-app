import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mictlan/data/phone_key.dart';
import 'package:mictlan/panels/panel_http.dart';
import 'package:mictlan/panels/terminal.dart';
import 'package:mictlan/ui/terminal_page.dart';
import 'package:mictlan/ui/theme.dart';

import 'support/fonts.dart';

class FakeKey implements PhoneKey {
  String? key;
  Object? failure;
  int created = 0;
  String? reason;

  @override
  Future<String?> read() async => key;
  ({bool biometrics, bool passcode}) can = (biometrics: true, passcode: true);
  bool passcode = false;

  @override
  Future<({bool biometrics, bool passcode})> options() async => can;
  @override
  Future<String> create({bool passcode = false}) async {
    this.passcode = passcode;
    return key = 'llave ${++created}';
  }

  @override
  Future<Uint8List> sign(Uint8List message, String reason) async {
    this.reason = reason;
    if (failure case final f?) throw f;
    return Uint8List(8);
  }
}

class FakeSession implements TerminalSession {
  final out = StreamController<String>();
  final typed = StringBuffer();
  bool closed = false;
  @override
  String ended = 'Se cerró sola porque nadie la estaba usando.';
  @override
  final closing = ValueNotifier<int?>(null);
  @override
  Stream<String> get output => out.stream;
  @override
  void write(String text) => typed.write(text);
  @override
  void resize(int cols, int rows) {}
  @override
  void stay() => closing.value = null;
  @override
  void close() => closed = true;
}

class FakeTerminal implements TerminalClient {
  TerminalAccess access = TerminalAccess.off;
  FakeSession? session;
  bool old = false;
  bool? passcode;

  @override
  Future<void> requirePasscode() async {
    if (old) throw const PanelException('Actualiza el plugin.');
  }

  @override
  Future<(TerminalAccess, String)> status(String key) async =>
      (access, 'ABCDE-23456');
  @override
  Future<(TerminalAccess, String)> ask(
    String key, {
    bool passcode = false,
  }) async {
    this.passcode = passcode;
    return (access = TerminalAccess.asks, 'ABCDE-23456');
  }

  @override
  Future<TerminalSession> open({
    required Future<Uint8List> Function(Uint8List message) sign,
    required int cols,
    required int rows,
  }) async {
    await sign(Uint8List(1));
    return session = FakeSession();
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final shots = Platform.environment['SHOTS'];
  late FakeKey key;
  late FakeTerminal server;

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
          TerminalPage(client: server, name: 'Producción', phoneKey: key),
        ),
      ),
    );
    await t.pump();
    await t.pump();
  }

  Future<void> shot(String name) async {
    if (shots == null) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('$shots/$name.png'),
    );
  }

  setUp(() {
    key = FakeKey();
    server = FakeTerminal();
  });

  testWidgets('pedir permiso, esperar al servidor y abrir', (t) async {
    await open(t);
    expect(server.session, isNull);
    await shot('21-terminal-pedir');
    await t.tap(find.text('Pedir permiso'));
    await t.pump();
    await t.pump();
    expect(server.passcode, isFalse);
    expect(find.text('ABCDE-23456'), findsOneWidget);
    await shot('22-terminal-codigo');

    server.access = TerminalAccess.on;
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    // Al permitirla no se abre sola: la abre la persona.
    expect(server.session, isNull);
    await t.tap(find.text('Abrir'));
    await t.pump();
    await t.pump();
    expect(key.reason, 'Abre la terminal de Producción');

    final session = server.session!;
    session.out.add(
      'root@web-01:~# df -h /\r\n/dev/sda1  80G  58G  \x1b[33m73%\x1b[0m /\r\n\x1b[32mroot@web-01\x1b[0m:~# ',
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Ctrl'));
    await t.pump();
    await shot('23-terminal');
    t.testTextInput.enterText('c');
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Tab'));
    await t.tap(find.text('/'));
    await t.pump(const Duration(milliseconds: 100));
    expect(session.typed.toString(), contains('\x03'));
    expect(session.typed.toString(), endsWith('\t/'));

    session.closing.value = 60;
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Seguir aquí'));
    await t.pump(const Duration(seconds: 1));
    expect(session.closing.value, isNull);

    unawaited(session.out.close());
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Se cerró sola'), findsOneWidget);
    expect(find.text('Abrir de nuevo'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('sin rostro ni huella se pide con el código', (t) async {
    key.can = (biometrics: false, passcode: true);
    await open(t);
    expect(find.text('Pedir permiso'), findsNothing);
    await shot('24-terminal-pin');
    Future<void> ask() async {
      await t.tap(find.text('Usar el código del teléfono'));
      await t.pumpAndSettle();
      await shot('25-terminal-pin-confirmar');
      await t.tap(find.text('Pedir permiso'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    }

    // Un servidor que no lo avisaría: ni se crea la llave.
    server.old = true;
    await ask();
    expect(find.text('Actualiza el plugin.'), findsOneWidget);
    expect(key.created, 0);

    server.old = false;
    await ask();
    expect(key.passcode && server.passcode!, isTrue);
    expect(find.text('ABCDE-23456'), findsOneWidget);
  });

  testWidgets('con rostro, el código es la segunda opción', (t) async {
    await open(t);
    expect(find.text('Pedir permiso'), findsOneWidget);
    expect(find.text('Usar el código del teléfono'), findsOneWidget);
    key.can = (biometrics: true, passcode: false);
    await t.pumpWidget(const SizedBox());
    await open(t);
    expect(find.text('Usar el código del teléfono'), findsNothing);
  });

  testWidgets('sin pasar el rostro no se abre; si cambió, se pide', (t) async {
    key
      ..key = 'llave'
      ..failure = const PanelException('Falta confirmar que eres tú.');
    server.access = TerminalAccess.on;
    await open(t);
    expect(server.session, isNull);
    expect(find.text('Falta confirmar que eres tú.'), findsOneWidget);
    key.failure = PhoneKeyGone();
    await t.tap(find.text('Abrir de nuevo'));
    await t.pump();
    await t.pump();
    expect(find.text('Pedir permiso'), findsOneWidget);
  });
}
