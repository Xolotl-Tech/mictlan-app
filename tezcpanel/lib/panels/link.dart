import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'panel_http.dart';

/// Acceso a un panel sin IP pública, por medio de `tezca-link`.
///
/// El agente que corre junto al panel mantiene una conexión de salida con un
/// punto de encuentro. La app llega a él por ahí, o directo si está en la
/// misma red, y habla TLS con el agente: el punto de encuentro solo ve bytes
/// cifrados.
class PanelLink {
  const PanelLink({
    required this.relay,
    required this.id,
    this.lan = const [],
    this.token = '',
  });

  /// `host:puerto` del punto de encuentro.
  final String relay;

  /// SHA-256 (base64url) del certificado del agente. Es a la vez su
  /// identificador y lo que prueba que hablamos con él y no con un impostor.
  final String id;

  /// Direcciones del agente en su red local.
  final List<String> lan;

  /// Credencial de este teléfono, obtenida al enlazar.
  final String token;

  static final origin = Uri.parse('http://tezca-link');
  static const tokenHeader = 'X-Tezca-Device';
  static const errorHeader = 'X-Tezca-Link';

  Map<String, dynamic> toJson() => {
    'relay': relay,
    'id': id,
    'lan': lan,
    'token': token,
  };

  factory PanelLink.fromJson(Map<String, dynamic> j) => PanelLink(
    relay: j['relay'] as String,
    id: j['id'] as String,
    lan: (j['lan'] as List).cast<String>(),
    token: j['token'] as String,
  );

  /// Lee `tezca://link?relay=…&id=…&code=…&lan=…`. Null si no lo es.
  static (PanelLink, String code)? parse(String text) {
    // Al copiar de una terminal pueden colarse saltos de línea.
    final uri = Uri.tryParse(text.replaceAll(RegExp(r'\s'), ''));
    if (uri == null || uri.scheme != 'tezca' || uri.host != 'link') return null;
    final q = uri.queryParametersAll;
    final relay = q['relay']?.first ?? '';
    final id = q['id']?.first ?? '';
    final code = q['code']?.first ?? '';
    if (_address(relay) == null || id.length != 43 || code.isEmpty) return null;
    return (
      PanelLink(
        relay: relay,
        id: id,
        lan: [
          for (final a in q['lan'] ?? const <String>[])
            if (_address(a) != null) a,
        ],
      ),
      code,
    );
  }

  static (String, int)? _address(String s) {
    final u = Uri.tryParse('tcp://$s');
    if (u == null || u.host.isEmpty || !u.hasPort || u.port == 0) return null;
    return (u.host, u.port);
  }

  /// Canjea el código de un solo uso por una credencial permanente.
  Future<PanelLink> pair(String code, String deviceName) async {
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = connectionFactory;
    try {
      return await () async {
        final req = await client.postUrl(origin.replace(path: '/_tezca/pair'));
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({'code': code, 'name': deviceName}));
        final res = await req.close();
        final body = await utf8.decodeStream(res);
        if (res.statusCode != 200) {
          throw const PanelException(
            'El código ya se usó o venció. Genera otro en el servidor.',
          );
        }
        return PanelLink(
          relay: relay,
          id: id,
          lan: lan,
          token: (jsonDecode(body) as Map)['token'] as String,
        );
      }().timeout(const Duration(seconds: 25));
    } on TimeoutException {
      throw const PanelException('El servidor tardó demasiado en responder.');
    } on IOException {
      throw const PanelException('Se cortó la conexión al enlazar.');
    } finally {
      client.close(force: true);
    }
  }

  Future<ConnectionTask<Socket>> connectionFactory(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async => ConnectionTask.fromSocket(connect(), () {});

  /// La red local tiene ventaja: el punto de encuentro solo entra si ninguna
  /// dirección local contesta enseguida.
  Future<Socket> connect() {
    final result = Completer<Socket>();
    var pending = lan.length + 1;
    Object? relayError;

    void attempt(Future<Socket> Function() open, {bool viaRelay = false}) {
      open().then(
        (s) => result.isCompleted ? s.destroy() : result.complete(s),
        onError: (Object e) {
          if (viaRelay) relayError = e;
          if (--pending == 0 && !result.isCompleted) {
            result.completeError(relayError!);
          }
        },
      );
    }

    for (final address in lan) {
      attempt(() => _direct(address));
    }
    attempt(() async {
      if (lan.isNotEmpty) {
        await Future.any([
          result.future.then((_) {}, onError: (_) {}),
          Future<void>.delayed(const Duration(milliseconds: 400)),
        ]);
        if (result.isCompleted) throw const _Unneeded();
      }
      return _viaRelay();
    }, viaRelay: true);
    return result.future;
  }

  Future<Socket> _direct(String address) async {
    final (host, port) = _address(address)!;
    return _secure(
      await Socket.connect(host, port, timeout: const Duration(seconds: 3)),
    );
  }

  Future<Socket> _viaRelay() async {
    final (host, port) = _address(relay)!;
    final Socket socket;
    try {
      socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 10),
      );
    } on SocketException {
      throw const PanelException(
        'No se pudo llegar al punto de encuentro. Revisa tu internet.',
      );
    }
    try {
      socket.write('DIAL $id\n');
      final line = await _firstLine(socket);
      if (line != 'OK') {
        throw PanelException(
          line == 'ERR busy'
              ? 'Hay demasiadas conexiones abiertas con tu servidor.'
              : 'Tu servidor no está en línea. Comprueba que esté encendido, '
                    'con internet, y que tezca-link esté funcionando.',
        );
      }
      return await _secure(socket);
    } catch (_) {
      socket.destroy();
      rethrow;
    }
  }

  // Tras el OK, el agente calla hasta que la app inicia TLS, así que en este
  // primer bloque no puede venir nada más.
  static Future<String> _firstLine(Socket socket) {
    final line = Completer<String>();
    final bytes = <int>[];
    late final StreamSubscription<List<int>> sub;
    sub = socket.listen(
      (chunk) {
        bytes.addAll(chunk);
        if (!line.isCompleted && bytes.contains(10)) {
          // En pausa, no cancelada: SecureSocket.secure toma el relevo.
          sub.pause();
          line.complete(ascii.decode(bytes, allowInvalid: true).trim());
        }
      },
      onError: (Object e) {
        if (!line.isCompleted) line.complete('ERR');
      },
      onDone: () {
        if (!line.isCompleted) line.complete('ERR');
      },
    );
    return line.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => 'ERR',
    );
  }

  Future<Socket> _secure(Socket socket) async {
    try {
      final secure = await SecureSocket.secure(
        socket,
        host: 'tezca-link',
        // Sin autoridades de confianza: solo vale la huella exacta.
        context: SecurityContext(withTrustedRoots: false),
        onBadCertificate: _isAgent,
      ).timeout(const Duration(seconds: 10));
      final cert = secure.peerCertificate;
      if (cert == null || !_isAgent(cert)) {
        secure.destroy();
        throw const HandshakeException('huella distinta');
      }
      return secure;
    } on HandshakeException {
      throw const PanelException(
        'Quien respondió no es tu servidor. La app cortó la conexión.',
      );
    } catch (_) {
      socket.destroy();
      rethrow;
    }
  }

  bool _isAgent(X509Certificate cert) =>
      base64Url.encode(sha256.convert(cert.der).bytes).replaceAll('=', '') ==
      id;

  static String? explain(String? reason) => switch (reason) {
    'unpaired' =>
      'Este teléfono ya no tiene acceso. Enlázalo de nuevo con un código.',
    'panel-offline' => 'Tu servidor está en línea, pero el panel no responde.',
    null => null,
    _ => 'El enlace con tu servidor falló ($reason).',
  };
}

class _Unneeded implements Exception {
  const _Unneeded();
}
