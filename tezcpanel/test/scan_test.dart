import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tezcpanel/data/server_store.dart';
import 'package:tezcpanel/panels/link.dart';
import 'package:tezcpanel/ui/scan_page.dart';
import 'package:tezcpanel/ui/server_form_page.dart';
import 'package:tezcpanel/ui/theme.dart';

import 'support/fake_client.dart';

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
      'tezca://link?relay=wss%3A%2F%2Fpanel.ejemplo.com&id=${'A' * 43}'
      '&code=abc';

  testWidgets('escanear el QR llena el código y enlaza', (t) async {
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final camera = FakeCamera();
    MobileScannerPlatform.instance = camera;
    FlutterSecureStorage.setMockInitialValues({});
    final store = ServerStore();
    String? paired;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: ServerFormPage(
          store: store,
          pair: (l, code) async {
            paired = '${l.relay} $code';
            return PanelLink(relay: l.relay, id: l.id, token: 'tk');
          },
          createClient: FakeClient.new,
        ),
      ),
    );
    await t.tap(find.text('Acceso remoto'));
    await t.pumpAndSettle();
    await t.tap(find.text('Escanear QR'));
    await t.pumpAndSettle();

    camera.see('https://ejemplo.com');
    await t.pumpAndSettle();
    expect(find.textContaining('no es de Mictlan'), findsOneWidget);

    camera
      ..see(link)
      ..see(link); // repetido: no debe cerrar dos pantallas
    await t.pumpAndSettle();
    expect(find.byType(ScanPage), findsNothing);
    expect(find.byType(ServerFormPage), findsOneWidget);

    await t.enterText(find.byType(TextFormField).at(2), 'clave');
    await t.tap(find.text('Conectar y guardar'));
    await t.pumpAndSettle();
    expect(paired, 'wss://panel.ejemplo.com abc');
    expect(store.servers.single.link!.token, 'tk');
  });

  testWidgets('sin permiso de cámara explica qué hacer', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: ScanError(MobileScannerErrorCode.permissionDenied),
      ),
    );
    expect(find.textContaining('permiso para usar la cámara'), findsOneWidget);
  });
}
