import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../panels/models.dart';

/// Legible con el teléfono bloqueado, una vez desbloqueado tras encenderlo:
/// sin eso, iOS no dejaría revisar las alertas en segundo plano. No sale del
/// teléfono en las copias de seguridad.
const secureStorage = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
);

/// Servidores guardados. Todo, incluidas las claves, vive en el llavero de
/// iOS o cifrado con Android Keystore; nada sale del teléfono.
class ServerStore extends ChangeNotifier {
  ServerStore([this._storage = secureStorage]);

  static const _key = 'servers_v1';
  final FlutterSecureStorage _storage;
  List<ServerConfig> _servers = const [];

  List<ServerConfig> get servers => _servers;

  Future<void> load() async {
    final raw = await _storage.read(key: _key);
    if (raw != null) {
      _servers = [
        for (final j in jsonDecode(raw) as List)
          ServerConfig.fromJson((j as Map).cast<String, dynamic>()),
      ];
    }
    notifyListeners();
  }

  /// Vuelve a escribir la lista para que lo guardado por versiones anteriores
  /// se pueda leer con el teléfono bloqueado.
  Future<void> migrate() async {
    if (_servers.isNotEmpty) await _write(_servers);
  }

  /// Agrega el servidor, o reemplaza el que tenga el mismo id.
  Future<void> save(ServerConfig s) {
    final exists = _servers.any((e) => e.id == s.id);
    return _write(
      exists
          ? [for (final e in _servers) e.id == s.id ? s : e]
          : [..._servers, s],
    );
  }

  Future<void> remove(String id) => _write([
    for (final e in _servers)
      if (e.id != id) e,
  ]);

  // Primero a disco: si falla, la lista en pantalla no miente.
  Future<void> _write(List<ServerConfig> next) async {
    await _storage.write(
      key: _key,
      value: jsonEncode([for (final s in next) s.toJson()]),
    );
    _servers = next;
    notifyListeners();
  }
}
