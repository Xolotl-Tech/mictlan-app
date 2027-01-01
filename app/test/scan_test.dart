import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mictlan/data/server_store.dart';
import 'package:mictlan/panels/link.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/panels/panel_http.dart';
import 'package:mictlan/ui/scan_page.dart';
import 'package:mictlan/ui/server_form_page.dart';
import 'package:mictlan/ui/theme.dart';

import 'support/fake_client.dart';
import 'support/fonts.dart';

/// Cámara de mentira: las pruebas deciden qué "ve".
class FakeCamera extends MobileScannerPlatform {
  final seen = StreamController<BarcodeCapture?>.broadcast();

  void see(String text) =>
      seen.add(BarcodeCapture(barcodes: [Barcode(rawValue: text)]));

  @override
  Stream<BarcodeCapture?> get barcodesStream => seen.stream;
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Widget buildCameraView() => const SizedBox.expand();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions o) async =>
      const MobileScannerViewAttributes(
        cameraDirection: CameraFacing.back,
        currentTorchMode: TorchState.unavailable,
        size: Size(1080, 1920),
      );
  @override
  Future<void> stop() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> updateScanWindow(Rect? window) async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  final link =
      'mictlan://link?relay=wss%3A%2F%2Fpanel.ejemplo.com&id=${'A' * 43}'
      '&code=abc';

  late ServerStore store;
  final camera = FakeCamera();
  late String? paired;
  final forgotten = <String>[];

  Future<void> open(
    WidgetTester t, {
    required bool signs,
    ServerConfig? server,
    void Function(ServerConfig)? onMetrics,
  }) async {
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    MobileScannerController.resetPlatformSessionOwner();
    MobileScannerPlatform.instance = camera;
    FlutterSecureStorage.setMockInitialValues({});
    store = ServerStore();
    paired = null;
    forgotten.clear();
    if (server != null) await store.save(server);
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(shotLook),
        debugShowCheckedModeBanner: false,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => ServerFormPage(
                  store: store,
                  server: server,
                  forget: (link, previous) async =>
                      forgotten.add('${link.token} ${previous.token}'),
                  pair: (l, code) async {
                    paired = '${l.relay} $code';
                    return PanelLink(
                      relay: l.relay,
                      id: l.id,
                      token: 'tk',
                      signs: signs,
                    );
                  },
                  createClient: (c) => FakeClient(c, onMetrics: onMetrics),
                ),
              ),
            ),
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    if (server == null) {
      expect(find.text('Dirección del panel'), findsOneWidget);
      expect(find.text('Clave de API'), findsOneWidget);
      await t.tap(find.text('Acceso remoto'));
      await t.pumpAndSettle();
    }
    // Solo el nombre y el QR.
    expect(find.byType(TextFormField), findsOneWidget);
    expect(
      find.text('Conectar y guardar'),
      server == null ? findsNothing : findsOneWidget,
    );
    await t.tap(find.text('Escanear QR'));
    await t.pumpAndSettle();
  }

  testWidgets('escanear el QR basta: ni código ni clave', (t) async {
    var apiOn = false;
    await open(
      t,
      signs: true,
      onMetrics: (c) {
        expect(c.signedByServer, isTrue);
        if (!apiOn) throw PanelException(PanelLink.explain('api-off')!);
      },
    );
    camera.see('https://ejemplo.com');
    await t.pumpAndSettle();
    expect(find.textContaining('no es de Mictlan'), findsOneWidget);
    camera
      ..see(link)
      ..see(link); // repetido: no debe cerrar dos pantallas
    await t.pumpAndSettle();
    expect(find.byType(ScanPage), findsNothing);
    expect(paired, 'wss://panel.ejemplo.com abc');
    expect(find.textContaining('API de aaPanel está apagada'), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);

    apiOn = true;
    await t.ensureVisible(find.text('Conectar y guardar'));
    await t.pumpAndSettle();
    await t.tap(find.text('Conectar y guardar'));
    await t.pumpAndSettle();
    expect(find.text('abrir'), findsOneWidget);
    final saved = store.servers.single;
    expect((saved.link!.token, saved.secret, saved.name), ('tk', '', 'web-01'));
    expect(ServerConfig.fromJson(saved.toJson()).signedByServer, isTrue);
  });

  testWidgets('enlazar de nuevo un servidor ya enlazado', (t) async {
    var works = false;
    await open(
      t,
      signs: true,
      server: ServerConfig(
        id: '7',
        name: 'casa',
        kind: PanelKind.aapanel,
        origin: PanelLink.origin,
        secret: 'clave',
        link: PanelLink(
          relay: 'wss://panel.ejemplo.com',
          id: 'A' * 43,
          token: 'viejo',
          old: true,
        ),
      ),
      onMetrics: (_) {
        if (!works) throw const PanelException('Tardó demasiado.');
      },
    );
    camera.see(link);
    await t.pumpAndSettle();
    // El panel falló, pero el enlace nuevo no se pierde.
    expect(find.text('Tardó demasiado.'), findsOneWidget);
    var saved = store.servers.single;
    expect((saved.id, saved.name, saved.secret), ('7', 'casa', ''));
    expect((saved.link!.token, saved.link!.old), ('tk', false));
    expect(forgotten, ['tk viejo']);

    // Escanear otra vez el mismo código no lo gasta de nuevo.
    works = true;
    paired = null;
    MobileScannerController.resetPlatformSessionOwner();
    await t.tap(find.text('Escanear QR'));
    await t.pumpAndSettle();
    camera.see(link);
    await t.pumpAndSettle();
    expect(find.text('abrir'), findsOneWidget);
    expect(paired, isNull);
    saved = store.servers.single;
    expect((saved.id, saved.link!.token), ('7', 'tk'));
  });

  testWidgets('si el servidor no pone la clave, la pide', (t) async {
    await open(t, signs: false);
    camera.see(link);
    await t.pumpAndSettle();
    expect(find.textContaining('Pégala aquí abajo'), findsOneWidget);
    await t.ensureVisible(find.text('Conectar y guardar'));
    await t.pumpAndSettle();
    await t.tap(find.text('Conectar y guardar'));
    await t.pumpAndSettle();
    expect(find.text('Pega la clave de API.'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).last, 'clave');
    await t.ensureVisible(find.text('Conectar y guardar'));
    await t.pumpAndSettle();
    await t.tap(find.text('Conectar y guardar'));
    await t.pumpAndSettle();
    expect(store.servers.single.secret, 'clave');
  });

  final shots = Platform.environment['SHOTS'];
  testWidgets('capturas', (t) async {
    await loadFonts(t);
    Future<void> shot(String name) => expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('$shots/$name.png'),
    );
    await open(t, signs: false);
    Navigator.of(t.element(find.byType(ScanPage))).pop();
    await t.pumpAndSettle();
    await shot('enlazar-1-qr');
    await t.tap(find.text('No puedo escanear'));
    await t.pumpAndSettle();
    await shot('enlazar-2-a-mano');
    MobileScannerController.resetPlatformSessionOwner();
    await t.tap(find.text('Escanear QR'));
    await t.pumpAndSettle();
    camera.see(link);
    await t.pumpAndSettle();
    await shot('enlazar-3-pide-clave');
  }, skip: shots == null);

  testWidgets('sin permiso de cámara explica qué hacer', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: ScanError(MobileScannerErrorCode.permissionDenied),
      ),
    );
    expect(find.textContaining('permiso para usar la cámara'), findsOneWidget);
  });
}
