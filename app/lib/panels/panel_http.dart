import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'link.dart';
import 'models.dart';
import '../l10n.dart';

/// Error con un mensaje que se puede enseñar tal cual.
class PanelException implements Exception {
  const PanelException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// El servidor no contesta, aunque el teléfono sí tiene internet.
class ServerDown extends PanelException {
  const ServerDown(super.message);
}

/// El servidor usa un certificado que ninguna autoridad respalda (lo normal
/// en aaPanel por IP). El usuario decide si confía en esta huella concreta.
class UntrustedCertificate extends PanelException {
  UntrustedCertificate(this.fingerprint, {required this.changed})
    : super(
        changed
            ? tr('El certificado del servidor cambió.')
            : tr('El certificado del servidor no está verificado.'),
      );
  final String fingerprint;
  final bool changed;
}

class PanelResponse {
  const PanelResponse(this.status, this.body);
  final int status;
  final String body;

  /// JSON decodificado, o null si el cuerpo no es JSON (p. ej. un HTML).
  Object? get json {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }
}

/// HTTP hacia un solo panel: certificado fijado, cookies y tiempos límite.
class PanelHttp {
  PanelHttp(this.config) {
    _client
      ..connectionTimeout = const Duration(seconds: 10)
      ..badCertificateCallback = _checkCertificate;
    final link = config.link;
    if (link != null) {
      _client
        ..connectionTimeout = const Duration(seconds: 20)
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = link.connectionFactory;
    }
  }

  final ServerConfig config;
  final HttpClient _client = HttpClient();
  final Map<String, String> _cookies = {};
  String? _rejected;

  bool hasCookie(String suffix) => _cookies.keys.any((k) => k.endsWith(suffix));
  void clearCookies() => _cookies.clear();
  void close() => _client.close(force: true);

  // Solo se llama cuando la validación normal del sistema ya falló.
  bool _checkCertificate(X509Certificate cert, String host, int port) {
    final fingerprint = sha256.convert(cert.der).toString();
    if (fingerprint == config.pinnedCert) return true;
    _rejected = fingerprint;
    return false;
  }

  Future<PanelResponse> send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, String>? form,
    Object? json,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    _rejected = null;
    HttpClientRequest? request;
    try {
      return await () async {
        final req = request = await _client.openUrl(
          method,
          config.origin.replace(path: path, queryParameters: query),
        );
        // Nunca seguir redirecciones: reenviarían credenciales a otro destino.
        req.followRedirects = false;
        headers.forEach(req.headers.set);
        if (config.link case final link?) {
          req.headers.set(link.tokenHeader, link.token);
        }
        if (_cookies.isNotEmpty) {
          req.headers.set(
            HttpHeaders.cookieHeader,
            _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
          );
        }
        List<int>? body;
        if (form != null) {
          req.headers.contentType = ContentType(
            'application',
            'x-www-form-urlencoded',
            charset: 'utf-8',
          );
          body = utf8.encode(Uri(queryParameters: form).query);
        } else if (json != null) {
          req.headers.contentType = ContentType.json;
          body = utf8.encode(jsonEncode(json));
        }
        if (body != null) {
          req.contentLength = body.length;
          req.add(body);
        }
        final res = await req.close();
        final linkError = switch (config.link) {
          final link? => PanelLink.explain(res.headers.value(link.errorHeader)),
          null => null,
        };
        if (linkError != null) {
          await res.drain<void>();
          throw PanelException(linkError);
        }
        _storeCookies(res);
        final text = await res
            .transform(const Utf8Decoder(allowMalformed: true))
            .join();
        return PanelResponse(res.statusCode, text);
      }().timeout(timeout);
    } on HandshakeException {
      final rejected = _rejected;
      if (rejected != null) {
        throw UntrustedCertificate(
          rejected,
          changed: config.pinnedCert != null,
        );
      }
      throw PanelException(
        tr(
          'No se pudo abrir una conexión segura. Si el panel no usa HTTPS, escribe la dirección con http://',
        ),
      );
    } on TimeoutException {
      request?.abort();
      throw PanelException(tr('El servidor tardó demasiado en responder.'));
    } on SocketException {
      throw PanelException(
        tr(
          'No se pudo conectar. Revisa la dirección, el puerto y que el firewall del servidor permita la conexión.',
        ),
      );
    } on HttpException {
      throw PanelException(
        tr(
          'El servidor cortó la conexión. Comprueba si la dirección lleva http:// o https://',
        ),
      );
    }
  }

  /// Baja a [to] sin pasar por la memoria. [progress] recibe los bytes que van.
  /// Un corte a la mitad lanza y borra lo que haya llegado.
  Future<void> download(
    String path,
    File to, {
    required Map<String, String> query,
    required void Function(int bytes) progress,
    bool Function()? canceled,
  }) async {
    const quiet = Duration(seconds: 30);
    try {
      final req = await _client
          .openUrl(
            'GET',
            config.origin.replace(path: path, queryParameters: query),
          )
          .timeout(quiet);
      req.followRedirects = false;
      if (config.link case final link?) {
        req.headers.set(link.tokenHeader, link.token);
      }
      final res = await req.close().timeout(quiet);
      if (res.statusCode != 200) {
        final body = PanelResponse(
          res.statusCode,
          await utf8.decodeStream(res).timeout(quiet),
        ).json;
        throw PanelException(
          PanelLink.explain(res.headers.value(config.link!.errorHeader)) ??
              (body is Map && body['error'] is String
                  ? trServer(body['error'] as String)
                  : tr('El servidor no pudo mandar el archivo.')),
        );
      }
      final out = to.openWrite();
      var got = 0;
      try {
        await out.addStream(
          res.timeout(quiet).map((chunk) {
            if (canceled?.call() ?? false) {
              throw PanelException(tr('Descarga cancelada.'));
            }
            progress(got += chunk.length);
            return chunk;
          }),
        );
      } finally {
        await out.close();
      }
      if (res.contentLength >= 0 && got != res.contentLength) {
        throw const HttpException('incompleto');
      }
    } catch (e) {
      if (await to.exists()) await to.delete();
      if (e is PanelException) rethrow;
      if (e is FileSystemException) {
        throw PanelException(tr('No cabe en el teléfono.'));
      }
      throw PanelException(tr('Se cortó la descarga.'));
    }
  }

  void _storeCookies(HttpClientResponse res) {
    // Se parsea a mano: Cookie de dart:io rechaza valores que NextAuth emite.
    for (final line in res.headers[HttpHeaders.setCookieHeader] ?? const []) {
      final parts = line.split(';');
      final eq = parts.first.indexOf('=');
      if (eq <= 0) continue;
      final name = parts.first.substring(0, eq).trim();
      final value = parts.first.substring(eq + 1).trim();
      final expired = parts
          .skip(1)
          .any((p) => p.trim().toLowerCase() == 'max-age=0');
      if (value.isEmpty || expired) {
        _cookies.remove(name);
      } else {
        _cookies[name] = value;
      }
    }
  }
}

double asDouble(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// Los paneles meten HTML en algunos mensajes de error.
String plainText(String html) => html
    .replaceAll(RegExp(r'<br\s*/?>|</p>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'\n{2,}'), '\n')
    .trim();
