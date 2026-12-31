import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import '../l10n.dart';
import 'server_store.dart';

/// Tema e idioma de la app. Sin elegir, los del teléfono.
class Look extends ChangeNotifier {
  Look([this._storage = secureStorage]);
  static const _themeKey = 'theme';
  static const _languageKey = 'language';
  final FlutterSecureStorage _storage;

  ThemeMode _theme = ThemeMode.system;
  ThemeMode get theme => _theme;

  /// El idioma elegido, o nulo si es el del teléfono.
  String? _chosen;
  String? get chosen => _chosen;

  /// Pone el idioma del teléfono, para no arrancar en español mientras se lee
  /// el elegido.
  void start() => language = _phone;

  Future<void> load() async {
    try {
      _theme =
          ThemeMode.values.asNameMap()[await _storage.read(key: _themeKey)] ??
          ThemeMode.system;
      _chosen = await _storage.read(key: _languageKey);
    } catch (_) {
      // Sin el dato se queda lo del teléfono.
    }
    language = _chosen ?? _phone;
    notifyListeners();
  }

  Future<void> chooseTheme(ThemeMode mode) async {
    _theme = mode;
    notifyListeners();
    await _storage.write(key: _themeKey, value: mode.name);
  }

  Future<void> chooseLanguage(String? code) async {
    _chosen = code;
    language = code ?? _phone;
    notifyListeners();
    code == null
        ? await _storage.delete(key: _languageKey)
        : await _storage.write(key: _languageKey, value: code);
  }

  static String get _phone => PlatformDispatcher.instance.locale.languageCode;
}
