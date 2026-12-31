import 'package:flutter/services.dart';

import '../panels/panel_http.dart';

/// La huella o el rostro cambiaron, y con eso el teléfono borró la llave.
class PhoneKeyGone extends PanelException {
  const PhoneKeyGone()
    : super(
        'Cambiaron las huellas o el rostro de este teléfono, así que la llave '
        'de la terminal dejó de servir. Pide permiso de nuevo.',
      );
}

/// Llave que vive en el chip de seguridad del teléfono (Secure Enclave o
/// Android Keystore). No se puede sacar de ahí, y solo firma después de pasar
/// el rostro o la huella: el código del teléfono no basta.
class PhoneKey {
  const PhoneKey();
  static const _channel = MethodChannel('mictlan/phone_key');

  /// La parte pública, en DER y base64, o nulo si todavía no hay llave.
  Future<String?> read() => _call<String?>('read');

  /// Crea una nueva; la anterior deja de existir.
  Future<String> create() async => (await _call<String>('create'))!;

  Future<Uint8List> sign(Uint8List message, String reason) async =>
      (await _call<Uint8List>('sign', {'message': message, 'reason': reason}))!;

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'gone' => const PhoneKeyGone(),
        'none' => const PanelException(
          'La terminal necesita Face ID o huella, y este teléfono no los '
          'tiene configurados.',
        ),
        'locked' => const PanelException(
          'Demasiados intentos. Bloquea el teléfono, desbloquéalo con tu '
          'código y vuelve a probar.',
        ),
        'canceled' => const PanelException(
          'No se abrió la terminal: falta confirmar que eres tú.',
        ),
        _ => const PanelException(
          'El teléfono no pudo usar su llave de seguridad.',
        ),
      };
    } on MissingPluginException {
      throw const PanelException('Este teléfono no puede abrir la terminal.');
    }
  }
}
