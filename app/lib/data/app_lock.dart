import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

import '../panels/panel_http.dart';
import 'server_store.dart';
import '../l10n.dart';

/// Pide Face ID, huella o el código del teléfono para ver la app.
///
/// También lo pide antes de cada cambio en un servidor.
///
/// Protege la pantalla: quien tome el teléfono ya desbloqueado no entra a los
/// servidores. No cifra nada más, y los avisos siguen llegando.
class AppLock extends ChangeNotifier with WidgetsBindingObserver {
  AppLock(
    this._store, {
    LocalAuthentication? auth,
    this._storage = secureStorage,
    this.now = DateTime.now,
  }) : _auth = auth ?? LocalAuthentication();

  /// Salir un momento, por ejemplo a copiar un código, no vuelve a bloquear.
  static const grace = Duration(minutes: 1);
  static const _key = 'app_lock';

  final ServerStore _store;
  final LocalAuthentication _auth;
  final FlutterSecureStorage _storage;
  final DateTime Function() now;

  bool _ready = false;
  bool _enabled = false;
  bool _supported = false;
  bool _locked = true;
  bool _covered = false;
  bool _busy = false;
  DateTime? _left;
  String? _problem;
  String _method = 'el código del teléfono';

  /// Falso hasta saber si hay que bloquear; mientras, no se enseña nada.
  bool get ready => _ready;
  bool get enabled => _enabled;

  /// El teléfono tiene código, huella o rostro configurado.
  bool get supported => _supported;
  bool get locked => _locked;

  /// La app no está al frente: el selector de apps no debe enseñarla.
  bool get covered => _covered;
  bool get busy => _busy;
  String? get problem => _problem;

  /// Cómo nombrarlo: «Face ID», «Touch ID», «huella o rostro»…
  String get method => tr(_method);

  /// Llamar antes de [runApp]: con la app bloqueada, el botón de atrás de
  /// Android tiene que llegar aquí antes que a la pantalla que hay debajo.
  void attach() {
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _start() async {
    if (_busy || _ready) return;
    _busy = true;
    try {
      _supported = await _auth.isDeviceSupported();
      _enabled = _supported && await _storage.read(key: _key) != '0';
      _method = await _describe();
      try {
        await _store.load();
        _locked = _enabled && _store.servers.isNotEmpty;
      } catch (_) {
        _locked = _enabled;
      }
      _ready = true;
    } catch (_) {
      // iOS puede arrancar la app antes del primer desbloqueo, sin acceso al
      // llavero. Queda bloqueada y se reintenta al volver o con el botón.
      _problem = tr('No se pudo leer el almacén seguro del teléfono.');
    }
    _busy = false;
    notifyListeners();
    if (_ready && _locked) await unlock();
  }

  Future<String> _describe() async {
    final types = await _auth.getAvailableBiometrics();
    if (types.isEmpty) return 'el código del teléfono';
    if (Platform.isAndroid) return 'huella o rostro';
    return types.contains(BiometricType.face) ? 'Face ID' : 'Touch ID';
  }

  Future<void> unlock() async {
    if (!_ready) return _start();
    if (!_locked || _busy) return;
    if (await _check(tr('Desbloquea para ver tus servidores'))) {
      _locked = false;
      _left = null;
      notifyListeners();
    }
  }

  /// Un solo cambio puede llevar varias órdenes seguidas, como iniciar cada
  /// versión de PHP: entre una y la siguiente no se vuelve a preguntar.
  static const _sameChange = Duration(seconds: 3);
  DateTime? _changed;

  /// Hace [change] solo si quien lo pide pasa Face ID, huella o código. Con el
  /// bloqueo apagado lo hace sin preguntar.
  Future<T> verify<T>(Future<T> Function() change) async {
    final since = _changed == null ? null : now().difference(_changed!);
    final same = since != null && !since.isNegative && since < _sameChange;
    if (_enabled && !same) {
      if (_busy ||
          _locked ||
          !await _check(tr('Confirma el cambio en tu servidor'))) {
        throw PanelException(
          tr('No se cambió nada. {0}', [
            _problem ?? tr('Falta confirmar que eres tú.'),
          ]),
        );
      }
    }
    try {
      return await change();
    } finally {
      _changed = now();
    }
  }

  /// Hace [ask], que enseña su propio aviso de rostro o huella, sin que la app
  /// se tape o se bloquee por eso.
  Future<T> whileAsking<T>(Future<T> Function() ask) async {
    if (_busy || _locked && _enabled) {
      throw PanelException(tr('Falta confirmar que eres tú.'));
    }
    _busy = true;
    notifyListeners();
    try {
      return await ask();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Encender o apagar pide lo mismo que entrar. Devuelve si se cambió.
  Future<bool> setEnabled(bool on) async {
    if (_busy) return false;
    final ok = await _check(
      on
          ? tr('Activa el bloqueo de Mictlan')
          : tr('Quita el bloqueo de Mictlan'),
    );
    if (ok) {
      await _storage.write(key: _key, value: on ? '1' : '0');
      _enabled = on;
    }
    notifyListeners();
    return ok;
  }

  Future<bool> _check(String reason) async {
    _busy = true;
    _problem = null;
    notifyListeners();
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        authMessages: [
          AndroidAuthMessages(
            signInTitle: 'Mictlan',
            signInHint: tr('Confirma que eres tú'),
            cancelButton: tr('Cancelar'),
          ),
        ],
        sensitiveTransaction: false,
        persistAcrossBackgrounding: true,
      );
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.noCredentialsSet:
          // Quitar el código del teléfono exige conocerlo: es su dueño, y
          // dejar cerrada la app no tendría salida.
          return true;
        case LocalAuthExceptionCode.userCanceled ||
            LocalAuthExceptionCode.systemCanceled ||
            LocalAuthExceptionCode.timeout:
          break;
        case LocalAuthExceptionCode.temporaryLockout ||
            LocalAuthExceptionCode.biometricLockout:
          _problem = tr(
            'Demasiados intentos. Espera un momento y vuelve a probar.',
          );
        default:
          _problem = tr('El teléfono no pudo comprobar que eres tú.');
      }
    } catch (_) {
      _problem = tr('El teléfono no pudo comprobar que eres tú.');
    } finally {
      _busy = false;
      notifyListeners();
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _covered = false;
      final left = _left;
      _left = null;
      if (!_ready) {
        _start();
      } else if (left != null) {
        final away = now().difference(left);
        // Negativo: cambiaron la hora del teléfono.
        if (_enabled &&
            _store.servers.isNotEmpty &&
            (away >= grace || away.isNegative)) {
          _locked = true;
          FocusManager.instance.primaryFocus?.unfocus();
        }
        if (_locked) unlock();
      }
    } else {
      // El propio aviso de Face ID deja la app inactiva: no taparla por eso.
      _covered = _enabled && !(_busy && state == AppLifecycleState.inactive);
      // La pantalla del código de Android también pausa la app; esa pausa no
      // cuenta, o cancelar la volvería a abrir sin fin.
      if (state == AppLifecycleState.paused && !_busy) _left ??= now();
    }
    notifyListeners();
  }

  @override
  Future<bool> didPopRoute() async {
    if (!_locked) return false;
    await SystemNavigator.pop();
    return true;
  }
}
