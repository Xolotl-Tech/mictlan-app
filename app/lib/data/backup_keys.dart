import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'server_store.dart';

/// Llaves para abrir las copias de la nube, en el llavero del teléfono. Se
/// busca cada una por su parte pública.
///
/// Es una comodidad, no el resguardo: si se pierde el teléfono se pierden, por
/// eso la app pide guardarlas también en otro lado.
class BackupKeys {
  const BackupKeys([this._storage = secureStorage]);
  static const _key = 'backup_keys';
  final FlutterSecureStorage _storage;

  Future<Map<String, String>> _all() async {
    final raw = await _storage.read(key: _key);
    return raw == null ? {} : (jsonDecode(raw) as Map).cast();
  }

  Future<String?> read(String recipient) async => (await _all())[recipient];

  Future<void> save(String recipient, String key) async => _storage.write(
    key: _key,
    value: jsonEncode({...await _all(), recipient: key}),
  );
}
