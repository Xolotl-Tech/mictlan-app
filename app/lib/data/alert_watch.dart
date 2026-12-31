import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../panels/alerts.dart';
import '../panels/models.dart';
import '../panels/panel_http.dart';
import 'server_store.dart';
import '../l10n.dart';

/// Enseña una notificación. [server] es el id del servidor.
typedef ShowNotification = Future<void> Function({
  required String server,
  required int id,
  required String title,
  required String body,
  required bool urgent,
});

/// Convierte lo que cuenta cada servidor en notificaciones, sin repetir. Sirve
/// igual con la app abierta, en el servicio de Android y en las revisiones que
/// iOS concede en segundo plano.
class AlertWatch {
  AlertWatch(
    this.show, {
    this.storage = secureStorage,
    this.connect = AlertsClient.new,
    this.pause = Future<void>.delayed,
  });

  final ShowNotification show;
  final FlutterSecureStorage storage;
  final AlertsClient Function(ServerConfig) connect;
  final Future<void> Function(Duration) pause;

  static const _wait = Duration(seconds: 50);

  /// Fallos seguidos antes de decir que el servidor no responde.
  static const _patience = 3;

  /// Más que esto de una vez se resume en una sola notificación.
  static const _burst = 3;

  /// Una sola revisión, rápida: iOS concede unos 30 segundos.
  Future<void> checkOnce(Iterable<ServerConfig> servers) => Future.wait([
    for (final s in servers)
      if (s.link != null) _checkOnce(s),
  ]);

  Future<void> _checkOnce(ServerConfig s) async {
    final client = connect(s);
    final state = await _Seen.load(storage, s.id);
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          await _news(s, state, await client.fetch());
          return;
        } on ServerDown {
          if (attempt == 2) return await _down(s, state);
          await pause(const Duration(seconds: 6));
        } on PanelException {
          return; // Sin internet en el teléfono, o algo que se ve en la app.
        }
      }
    } finally {
      client.close();
    }
  }

  /// Vigila hasta que [stopped] termine, enterándose al momento.
  Future<void> follow(ServerConfig s, Future<void> stopped) async {
    var stop = false;
    final client = connect(s);
    unawaited(
      stopped.whenComplete(() {
        stop = true;
        client.close();
      }),
    );
    final state = await _Seen.load(storage, s.id);
    var failures = 0;
    while (!stop) {
      try {
        final first = state.last == null || failures > 0;
        final got = await client.fetch(
          after: state.last ?? 0,
          wait: first ? Duration.zero : _wait,
        );
        if (stop) return;
        failures = 0;
        await _news(s, state, got);
        continue;
      } on ServerDown {
        if (stop) return;
        if (++failures == _patience) await _down(s, state);
      } catch (_) {
        // No se sabe si el servidor está mal: no acusar.
        if (stop) return;
      }
      await Future.any([pause(const Duration(minutes: 1)), stopped]);
    }
  }

  Future<void> _news(ServerConfig s, _Seen state, AlertState got) async {
    final last = state.last;
    if (state.down) {
      state.down = false;
      await show(
        server: s.id,
        id: _id(s, 0),
        title: tr('{0}: ya responde', [s.name]),
        body: tr('Tu servidor volvió a estar en línea.'),
        urgent: false,
      );
    }
    // La primera vez, lo que ya estaba en el historial no es noticia. Un
    // número menor al visto significa que el servidor empezó de cero.
    final since = last == null || last > got.newest ? got.newest : last;
    final fresh = got.alerts.where((a) => a.id > since).toList();
    state.last = got.newest;
    await state.save(storage);
    if (fresh.length > _burst) {
      final worst = fresh.reduce(
        (a, b) => b.level.index < a.level.index ? b : a,
      );
      await show(
        server: s.id,
        id: _id(s, worst.id),
        title: tr('{0}: {1} alertas nuevas', [s.name, fresh.length]),
        body: tr('La más importante: {0}.', [worst.title]),
        urgent: worst.level != AlertLevel.info,
      );
      return;
    }
    for (final a in fresh.reversed) {
      await show(
        server: s.id,
        id: _id(s, a.id),
        title: '${s.name}: ${a.title}',
        body: a.body,
        urgent: a.level != AlertLevel.info,
      );
    }
  }

  Future<void> _down(ServerConfig s, _Seen state) async {
    if (state.down) return;
    state.down = true;
    await state.save(storage);
    await show(
      server: s.id,
      id: _id(s, 0),
      title: tr('{0} no responde', [s.name]),
      body: tr('Puede estar apagado o sin internet.'),
      urgent: true,
    );
  }

  // Android pide un entero de 32 bits, distinto para cada notificación.
  static int _id(ServerConfig s, int alert) =>
      Object.hash(s.id, alert) & 0x3fffffff;
}

class _Seen {
  _Seen(this._key);
  final String _key;

  /// Última alerta notificada; null si este servidor nunca se revisó.
  int? last;
  bool down = false;

  static Future<_Seen> load(FlutterSecureStorage storage, String id) async {
    final seen = _Seen('alerts_$id');
    final raw = await storage.read(key: seen._key);
    if (raw != null) {
      final j = jsonDecode(raw) as Map;
      seen
        ..last = j['last'] as int?
        ..down = j['down'] == true;
    }
    return seen;
  }

  Future<void> save(FlutterSecureStorage storage) =>
      storage.write(key: _key, value: jsonEncode({'last': last, 'down': down}));
}
