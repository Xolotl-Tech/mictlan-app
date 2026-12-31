import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'link.dart';
import 'models.dart';
import 'panel_http.dart';
import '../l10n.dart';

enum TerminalAccess {
  /// Nadie la ha pedido, o en el servidor se quitó.
  off,

  /// Falta permitirla en el servidor.
  asks,
  on;

  static TerminalAccess parse(Object? v) => values.asNameMap()[v] ?? off;
}

/// Terminal del servidor. La sirve Mictlan, no el panel.
///
/// Se permite en el servidor, nunca desde aquí, y queda ligada a una llave del
/// teléfono que solo firma tras pasar el rostro, la huella o, si así se pidió,
/// el código del teléfono.
class TerminalClient {
  TerminalClient(this.config)
    : assert(config.link != null),
      _http = PanelHttp(config);

  final ServerConfig config;
  final PanelHttp _http;
  PanelLink get _link => config.link!;

  void close() => _http.close();

  Future<(TerminalAccess, String code)> status(String key) async =>
      _access(await _http.send('GET', _path, query: {'key': key}));

  /// Pide permiso. Devuelve el código que debe verse igual en el servidor.
  /// Con [passcode], el servidor avisa que este teléfono la abre con su código.
  Future<(TerminalAccess, String code)> ask(
    String key, {
    bool passcode = false,
  }) async => _access(
    await _http.send('POST', _path, json: {'key': key, 'passcode': passcode}),
  );

  /// Un servidor anterior la permitiría sin avisar que se abre con el código.
  Future<void> requirePasscode() async {
    final res = await _http.send('GET', _path);
    _access(res);
    if ((res.json as Map)['passcode'] is! bool) throw _old();
  }

  String get _path => _link.path('terminal/');

  static (TerminalAccess, String) _access(PanelResponse res) {
    final body = res.json;
    if (body is Map) {
      if (body['terminal'] is String && body['code'] is String) {
        return (TerminalAccess.parse(body['terminal']), body['code'] as String);
      }
      if (body['error'] case final String error) {
        throw PanelException(trServer(error));
      }
    }
    throw _old();
  }

  static PanelException _old() => PanelException(
    tr(
      'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para usar la terminal.',
    ),
  );

  /// Abre una sesión. [sign] firma lo que pide el servidor, tras comprobar
  /// quién tiene el teléfono.
  Future<TerminalSession> open({
    required Future<Uint8List> Function(Uint8List message) sign,
    required int cols,
    required int rows,
  }) async {
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = _link.connectionFactory;
    final WebSocket ws;
    try {
      ws = await WebSocket.connect(
        PanelLink.origin.replace(scheme: 'ws', path: '${_path}open').toString(),
        headers: {_link.tokenHeader: _link.token},
        compression: CompressionOptions.compressionOff,
        customClient: client,
      ).timeout(const Duration(seconds: 25));
    } on WebSocketException catch (e) {
      throw PanelException(switch (e.httpStatusCode) {
        403 => tr(
          'Este teléfono ya no tiene permiso para la terminal. Pídelo de nuevo.',
        ),
        503 => tr('Hay demasiadas terminales abiertas en este servidor.'),
        _ => tr('El servidor no abrió la terminal.'),
      });
    } on TimeoutException {
      throw PanelException(tr('El servidor tardó demasiado en responder.'));
    } on IOException {
      throw PanelException(tr('Se cortó la conexión con el servidor.'));
    } finally {
      client.close();
    }
    final session = TerminalSession._(ws);
    try {
      final nonce = await session._nonce.future.timeout(
        const Duration(seconds: 15),
      );
      // Lleva la identidad del servidor: la firma no sirve en otro.
      final signature = await sign(
        utf8.encode('mictlan/1 terminal\n${_link.id}\n$nonce'),
      );
      session._sendJson({
        'sig': base64.encode(signature),
        'cols': cols,
        'rows': rows,
      });
      return session;
    } on TimeoutException {
      session.close();
      throw PanelException(tr('El servidor tardó demasiado en responder.'));
    } catch (_) {
      session.close();
      rethrow;
    }
  }
}

/// Una terminal abierta. Escuchar [output] una sola vez.
class TerminalSession {
  TerminalSession._(this._ws) {
    // Contesta también a los avisos de que sigue ahí.
    _ws.listen(
      (data) => data is String ? _notice(data) : _output.add(data as List<int>),
      onError: (_) {},
      onDone: () {
        if (!_nonce.isCompleted) {
          _nonce.completeError(PanelException(ended));
        }
        closing.value = null;
        _output.close();
      },
    );
    // Si nadie la espera, que un corte no se vuelva un error sin atender.
    _nonce.future.ignore();
  }

  final WebSocket _ws;
  final _nonce = Completer<String>();
  final _output = StreamController<List<int>>();

  Stream<String> get output =>
      _output.stream.transform(const Utf8Decoder(allowMalformed: true));

  /// Segundos que faltaban para cerrarse por falta de uso cuando avisó el
  /// servidor, o nulo.
  final closing = ValueNotifier<int?>(null);

  void _notice(String text) {
    final j = jsonDecode(text);
    if (j is! Map) return;
    if (j['nonce'] case final String nonce when !_nonce.isCompleted) {
      _nonce.complete(nonce);
    }
    if (j['closing'] case final int seconds) {
      closing.value = seconds > 0 ? seconds : null;
    }
  }

  void write(String text) => _add(utf8.encode(text));

  void resize(int cols, int rows) => _sendJson({'cols': cols, 'rows': rows});

  /// Cuenta como uso, sin teclear nada.
  void stay() => _sendJson(const {'stay': true});

  void _sendJson(Map<String, Object?> v) => _add(jsonEncode(v));

  void _add(Object data) {
    if (_ws.readyState == WebSocket.open) _ws.add(data);
  }

  void close() => unawaited(_ws.close());

  /// Por qué terminó.
  String get ended => switch (_ws.closeReason) {
    'exit' => tr('La sesión terminó.'),
    'idle' => tr('Se cerró sola porque nadie la estaba usando.'),
    'revoked' => tr('En el servidor le quitaron la terminal a este teléfono.'),
    'denied' => tr(
      'El servidor no reconoció la llave de este teléfono. Pide permiso de nuevo.',
    ),
    'timeout' => tr('Se acabó el tiempo para confirmar que eres tú.'),
    'failed' => tr('El servidor no pudo abrir la terminal.'),
    _ => tr('Se cortó la conexión con el servidor.'),
  };
}
