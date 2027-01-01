import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../panels/link.dart';
import '../l10n.dart';
import 'parts.dart';

/// Lee con la cámara el código de enlace y lo devuelve al cerrarse, o null.
Future<String?> scanLink(BuildContext context) =>
    Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const ScanPage()));

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _done = false;
  bool _wrong = false;

  void _onDetect(BarcodeCapture capture) {
    // La cámara puede entregar el mismo código varias veces antes de cerrar.
    if (_done || !mounted) return;
    final texts = capture.barcodes.map((b) => b.rawValue).nonNulls;
    for (final text in texts) {
      if (PanelLink.parse(text) != null) {
        _done = true;
        Navigator.of(context).pop(text);
        return;
      }
    }
    if (texts.isNotEmpty && !_wrong) setState(() => _wrong = true);
  }

  @override
  Widget build(BuildContext context) => BigPage(
    title: tr('Escanear QR'),
    compact: true,
    body: Column(
      children: [
        Expanded(
          child: MobileScanner(
            onDetect: _onDetect,
            errorBuilder: (_, error) => ScanError(error.errorCode),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _wrong
                  ? tr(
                      'Ese QR no es de Mictlan. Usa el que muestra el plugin en tu panel.',
                    )
                  : tr(
                      'Apunta al QR que muestra el plugin Mictlan en tu panel.',
                    ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    ),
  );
}

class ScanError extends StatelessWidget {
  const ScanError(this.code, {super.key});
  final MobileScannerErrorCode code;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        code == MobileScannerErrorCode.permissionDenied
            ? tr(
                'Mictlan no tiene permiso para usar la cámara. Actívalo en los ajustes del teléfono, o vuelve y pega el código.',
              )
            : tr('No se pudo abrir la cámara. Vuelve y pega el código.'),
        textAlign: TextAlign.center,
      ),
    ),
  );
}
