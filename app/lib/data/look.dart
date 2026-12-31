import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'server_store.dart';

/// Tema de la app: claro, oscuro o el del teléfono.
class Look extends ValueNotifier<ThemeMode> {
  Look([this._storage = secureStorage]) : super(ThemeMode.system);
  static const _key = 'theme';
  final FlutterSecureStorage _storage;

  Future<void> load() async {
    try {
      value =
          ThemeMode.values.asNameMap()[await _storage.read(key: _key)] ??
          ThemeMode.system;
    } catch (_) {
      // Sin el dato se queda el del teléfono.
    }
  }

  Future<void> choose(ThemeMode mode) async {
    value = mode;
    await _storage.write(key: _key, value: mode.name);
  }
}
