import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'panel_http.dart';
import '../l10n.dart';

/// Acceso a un panel sin IP pública, por medio de Mictlan en el servidor.
///
/// La app llega al agente que corre junto al panel por un Cloudflare Tunnel (o
/// un punto de encuentro propio), o directo si está en la misma red, y habla
/// TLS con él: quien está en medio solo ve bytes cifrados.
class PanelLink {
  const PanelLink({
    required this.relay,
    required this.id,
    this.lan = const [],
    this.token = '',
    this.old = false,
    this.signs = false,
  });

  /// `wss://host` del túnel, o `host:puerto` de un punto de encuentro propio.
  final String relay;

  /// SHA-256 (base64url) del certificado del agente. Es a la vez su
  /// identificador y lo que prueba que hablamos con él y no con un impostor.
  final String id;

  /// Direcciones del agente en su red local.
  final List<String> lan;

  /// Credencial de este teléfono, obtenida al enlazar.
  final String token;

  /// Enlazado cuando el servidor se llamaba tezca-link. Sigue usando esos
  /// nombres, que son los de su ruta en Cloudflare y valen en ambas versiones.
  final bool old;

  /// El servidor firma las peticiones a aaPanel, así que no hace falta la
  /// clave. Solo se sabe al enlazar; no se guarda.
  final bool signs;

  static final origin = Uri.parse('http://mictlan');

  String get tokenHeader => old ? 'X-Tezca-Device' : 'X-Mictlan-Device';
  String get errorHeader => old ? 'X-Tezca-Link' : 'X-Mictlan-Link';

  /// Rutas propias del enlace, aparte de las del panel.
  String path(String name) => old ? '/_tezca/$name' : '/_mictlan/$name';

  Map<String, dynamic> toJson() => {
    'relay': relay,
    'id': id,
    'lan': lan,
    'token': token,
    'old': old,
  };

  factory PanelLink.fromJson(Map<String, dynamic> j) => PanelLink(
    relay: j['relay'] as String,
    id: j['id'] as String,
    lan: (j['lan'] as List).cast<String>(),
    token: j['token'] as String,
    // Hasta la 1.5 no se guardaba.
    old: j['old'] as bool? ?? true,
  );

  /// Lee `mictlan://link?relay=…&id=…&code=…&lan=…`, o `tezca://` de un
  /// servidor sin actualizar. Null si no lo es.
  static (PanelLink, String code)? parse(String text) {
    // Al copiar de una terminal pueden colarse saltos de línea.
    final uri = Uri.tryParse(text.replaceAll(RegExp(r'\s'), ''));
    final old = uri?.scheme == 'tezca';
    if (uri == null || !old && uri.scheme != 'mictlan' || uri.host != 'link') {
      return null;
    }
    final q = uri.queryParametersAll;
    final relay = q['relay']?.first ?? '';
    final id = q['id']?.first ?? '';
    final code = q['code']?.first ?? '';
    if (!_validRelay(relay) || id.length != 43 || code.isEmpty) return null;
    return (
      PanelLink(
        relay: relay,
        id: id,
        old: old,
        lan: [
          for (final a in q['lan'] ?? const <String>[])
            if (_address(a) != null) a,
        ],
      ),
      code,
    );
  }

  static bool _isTunnel(String relay) => relay.startsWith(RegExp('wss?://'));

  static bool _validRelay(String relay) => _isTunnel(relay)
      ? Uri.tryParse(relay)?.host.isNotEmpty ?? false
      : _address(relay) != null;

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
        final req = await client.postUrl(origin.replace(path: path('pair')));
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({'code': code, 'name': deviceName}));
        final res = await req.close();
        final body = await utf8.decodeStream(res);
        if (res.statusCode != 200) {
          throw PanelException(
            tr('El código ya se usó o venció. Genera otro en el servidor.'),
          );
        }
        final answer = jsonDecode(body) as Map;
        return PanelLink(
          relay: relay,
          id: id,
          lan: lan,
          old: old,
          token: answer['token'] as String,
          signs: answer['panel'] == 'aapanel',
        );
      }().timeout(const Duration(seconds: 25));
    } on TimeoutException {
      throw PanelException(tr('El servidor tardó demasiado en responder.'));
    } on IOException {
      throw PanelException(tr('Se cortó la conexión al enlazar.'));
    } finally {
      client.close(force: true);
    }
  }

  /// Quita del servidor el enlace anterior de este mismo teléfono.
  Future<void> forget(PanelLink previous) async {
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = connectionFactory;
    try {
      await () async {
        final req = await client.postUrl(origin.replace(path: path('forget')));
        req.headers
          ..contentType = ContentType.json
          ..set(tokenHeader, token);
        req.write(jsonEncode({'token': previous.token}));
        await (await req.close()).drain<void>();
      }().timeout(const Duration(seconds: 15));
    } catch (_) {
      // Solo sobra una línea en el plugin; ahí se puede quitar.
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
      return _isTunnel(relay) ? _viaTunnel() : _viaRelay();
    }, viaRelay: true);
    return result.future;
  }

  Future<Socket> _direct(String address) async {
    final (host, port) = _address(address)!;
    return _secure(
      await Socket.connect(host, port, timeout: const Duration(seconds: 3)),
    );
  }

  Future<Socket> _viaTunnel() async {
    final WebSocket ws;
    final http = HttpClient()..userAgent = 'Mictlan';
    try {
      ws = await WebSocket.connect(
        Uri.parse(relay).replace(path: path('tunnel')).toString(),
        compression: CompressionOptions.compressionOff,
        customClient: http,
      ).timeout(const Duration(seconds: 15));
    } on WebSocketException catch (e) {
      throw _explainTunnel(e.httpStatusCode);
    } on HandshakeException {
      throw PanelException(
        tr(
          'El certificado de la dirección del túnel no es válido. La app cortó la conexión.',
        ),
      );
    } on HttpException catch (e) {
      // Si el fallo es de otra dirección, algo nos redirigió: Access.
      final redirected = e.uri?.path != path('tunnel');
      throw _explainTunnel(redirected ? 302 : 502);
    } on IOException {
      throw PanelException(
        tr('No se pudo llegar al túnel. Revisa tu internet.'),
      );
    } on TimeoutException {
      throw PanelException(tr('El túnel tardó demasiado en responder.'));
    } finally {
      http.close();
    }
    return _secure(await _asSocket(ws));
  }

  static PanelException _explainTunnel(int? status) => switch (status) {
    502 || 503 || 504 || 530 => ServerDown(
      tr(
        'Tu servidor no está en línea. Comprueba que esté encendido, y que cloudflared y Mictlan estén funcionando.',
      ),
    ),
    // Access redirige a su página de entrada, que contesta 200.
    200 || 302 || 403 => PanelException(
      tr(
        'Cloudflare bloqueó la conexión. La dirección del túnel no debe tener Access ni verificación de bots.',
      ),
    ),
    404 => PanelException(
      tr(
        'La dirección del túnel no apunta a Mictlan. Revisa la ruta en Cloudflare.',
      ),
    ),
    _ => PanelException(
      tr('El túnel respondió algo inesperado ({0}).', [
        status ?? tr('sin código'),
      ]),
    ),
  };

  /// TLS necesita un socket del sistema, no un WebSocket: se unen con una
  /// conexión interna del teléfono. Por ella solo pasan bytes ya cifrados.
  static Future<Socket> _asSocket(WebSocket ws) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final near = await Socket.connect(server.address, server.port);
      // Otra app podría adelantarse a conectar: solo vale nuestro extremo.
      final far = await server
          .firstWhere((s) {
            final ours = s.remotePort == near.port;
            if (!ours) s.destroy();
            return ours;
          })
          .timeout(const Duration(seconds: 5));
      unawaited(
        far
            .addStream(ws.where((d) => d is List<int>).cast<List<int>>())
            .then((_) => far.close())
            .catchError((_) => far.destroy()),
      );
      unawaited(
        ws.addStream(far).catchError((_) {}).whenComplete(() => ws.close()),
      );
      return near;
    } catch (_) {
      unawaited(ws.close());
      rethrow;
    } finally {
      await server.close();
    }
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
      throw PanelException(
        tr('No se pudo llegar al punto de encuentro. Revisa tu internet.'),
      );
    }
    try {
      socket.write('DIAL $id\n');
      final line = await _firstLine(socket);
      if (line != 'OK') {
        throw line == 'ERR busy'
            ? PanelException(
                tr('Hay demasiadas conexiones abiertas con tu servidor.'),
              )
            : ServerDown(
                tr(
                  'Tu servidor no está en línea. Comprueba que esté encendido, con internet, y que Mictlan esté funcionando.',
                ),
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
        host: 'mictlan',
        // Sin autoridades de confianza: solo vale la huella exacta.
        context: SecurityContext(withTrustedRoots: false),
        onBadCertificate: _isAgent,
      ).timeout(const Duration(seconds: 10));
      final cert = secure.peerCertificate;
      if (cert == null || !_isAgent(cert)) {
        secure.destroy();
        throw HandshakeException('huella distinta');
      }
      return secure;
    } on HandshakeException {
      throw PanelException(
        tr('Quien respondió no es tu servidor. La app cortó la conexión.'),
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
    'unpaired' => tr(
      'Este teléfono ya no tiene acceso. Enlázalo de nuevo con un código.',
    ),
    'panel-offline' => tr(
      'Tu servidor está en línea, pero el panel no responde.',
    ),
    'api-off' => tr(
      'La API de aaPanel está apagada. Enciéndela en tu panel, en el plugin Mictlan, y vuelve a intentar.',
    ),
    'api-ip' => tr(
      'aaPanel no deja entrar a Mictlan. En tu panel abre el plugin Mictlan y toca Permitir a Mictlan, o agrega 127.0.0.1 en Settings, API interface, IP whitelist.',
    ),
    'no-sign' => tr(
      'Mictlan no está usando el aaPanel de ese servidor. Ábrelo en tu panel, en el plugin Mictlan, para corregirlo.',
    ),
    null => null,
    _ => tr('El enlace con tu servidor falló ({0}).', [reason]),
  };
}

class _Unneeded implements Exception {
  const _Unneeded();
}
