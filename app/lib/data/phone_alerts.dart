import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import 'alert_watch.dart';
import 'look.dart';
import 'server_store.dart';
import '../l10n.dart';

/// Avisos en este teléfono, sin servicios de Google ni de Apple de por medio.
///
/// - Android: un servicio en primer plano mantiene la conexión y avisa al
///   momento, también con la app cerrada.
/// - iPhone: al momento con la app abierta. Cerrada, solo cuando iOS concede
///   una revisión en segundo plano, que puede tardar horas. Para avisar al
///   momento hace falta el push de Apple, que requiere la cuenta de pago.
class PhoneAlerts extends ChangeNotifier with WidgetsBindingObserver {
  PhoneAlerts(this._store);

  static const _key = 'phone_alerts';
  final ServerStore _store;
  bool _enabled = false;
  Completer<void>? _following;

  bool get enabled => _enabled;

  /// Servidor cuya notificación se tocó; la interfaz lo abre y lo vacía.
  final opened = ValueNotifier<String?>(null);

  Future<void> init() async {
    if (Platform.isAndroid) FlutterForegroundTask.initCommunicationPort();
    await _setUp((r) => opened.value = r.payload);
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      opened.value = launch!.notificationResponse?.payload;
    }
    _enabled = await secureStorage.read(key: _key) == '1';
    WidgetsBinding.instance.addObserver(this);
    _store.addListener(_sync);
    if (_enabled) await _start();
    notifyListeners();
  }

  /// Devuelve false si el usuario no dio permiso para notificar.
  Future<bool> setEnabled(bool on) async {
    if (on && !await _askPermission()) return false;
    await secureStorage.write(key: _key, value: on ? '1' : '0');
    _enabled = on;
    notifyListeners();
    on ? await _start() : await _stop();
    return true;
  }

  Future<bool> _askPermission() async {
    if (Platform.isIOS) {
      return await _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()!
              .requestPermissions(alert: true, badge: true, sound: true) ??
          false;
    }
    final granted = await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()!
        .requestNotificationsPermission();
    if (granted == false) return false;
    // Sin esto, Android corta la red cuando el teléfono lleva rato quieto. Si
    // el usuario dice que no, los avisos llegan, pero más tarde.
    if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    }
    return true;
  }

  void _sync() {
    if (!_enabled) return;
    if (Platform.isAndroid) {
      FlutterForegroundTask.sendDataToTask('reload');
    } else {
      _unfollow();
      _follow();
    }
  }

  Future<void> _start() async {
    if (!Platform.isAndroid) {
      await Workmanager().initialize(backgroundCheck);
      await _scheduleCheck();
      _follow();
      return;
    }
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'watch',
        channelName: tr('Vigilancia'),
        channelDescription: tr('Mantiene la conexión con tus servidores.'),
        channelImportance: NotificationChannelImportance.MIN,
        priority: NotificationPriority.MIN,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
      ),
    );
    if (await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.startService(
      serviceId: 7444,
      serviceTypes: [ForegroundServiceTypes.specialUse],
      notificationTitle: 'Mictlan',
      notificationText: tr('Vigilando tus servidores'),
      callback: watchService,
    );
  }

  Future<void> _stop() async {
    if (Platform.isAndroid) {
      await FlutterForegroundTask.stopService();
    } else {
      _unfollow();
      await Workmanager().cancelByUniqueName(checkTask);
    }
  }

  // iOS: con la app a la vista se vigila de verdad.
  void _follow() {
    if (_following != null) return;
    final stop = _following = Completer<void>();
    _followAll(_store, stop.future);
  }

  void _unfollow() {
    _following?.complete();
    _following = null;
  }

  Future<void> _scheduleCheck() => Workmanager().registerPeriodicTask(
    checkTask,
    checkTask,
    initialDelay: const Duration(minutes: 15),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_enabled || Platform.isAndroid) return;
    if (state == AppLifecycleState.resumed) {
      _follow();
    } else if (state == AppLifecycleState.paused) {
      _unfollow();
      unawaited(_scheduleCheck());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_sync);
    _unfollow();
    opened.dispose();
    super.dispose();
  }
}

final _plugin = FlutterLocalNotificationsPlugin();

Future<void> _setUp([DidReceiveNotificationResponseCallback? onTap]) =>
    _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_alert'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: onTap,
    );

Future<void> _show({
  required String server,
  required int id,
  required String title,
  required String body,
  required bool urgent,
}) => _plugin.show(
  id: id,
  title: title,
  body: body,
  payload: server,
  notificationDetails: NotificationDetails(
    android: AndroidNotificationDetails(
      urgent ? 'alerts' : 'news',
      urgent ? tr('Alertas') : tr('Novedades'),
      importance: urgent ? Importance.max : Importance.defaultImportance,
      priority: urgent ? Priority.high : Priority.defaultPriority,
      styleInformation: BigTextStyleInformation(body),
    ),
    iOS: DarwinNotificationDetails(threadIdentifier: server),
  ),
);

void _followAll(ServerStore store, Future<void> stopped) {
  final watch = AlertWatch(_show);
  for (final s in store.servers) {
    if (s.link != null) unawaited(watch.follow(s, stopped));
  }
}

/// El mismo nombre va en Info.plist y en AppDelegate.swift. No cambia con el
/// nombre de la app: iOS puede tener una revisión pendiente con este.
const checkTask = 'tech.xolotl.tezcpanel.alerts';

/// Lo que ejecuta iOS cuando concede una revisión con la app cerrada.
@pragma('vm:entry-point')
void backgroundCheck() {
  Workmanager().executeTask((_, _) async {
    DartPluginRegistrant.ensureInitialized();
    await _setUp();
    await Look().load();
    final store = ServerStore();
    await store.load();
    await AlertWatch(_show)
        .checkOnce(store.servers)
        .timeout(const Duration(seconds: 25), onTimeout: () {});
    return true;
  });
}

@pragma('vm:entry-point')
void watchService() => FlutterForegroundTask.setTaskHandler(_WatchService());

class _WatchService extends TaskHandler {
  Completer<void> _stop = Completer();

  Future<void> _run() async {
    final stop = _stop;
    await Look().load();
    final store = ServerStore();
    await store.load();
    if (!stop.isCompleted) _followAll(store, stop.future);
  }

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    DartPluginRegistrant.ensureInitialized();
    await _setUp();
    await _run();
  }

  /// Cambió la lista de servidores.
  @override
  void onReceiveData(Object data) {
    _stop.complete();
    _stop = Completer();
    unawaited(_run());
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    if (!_stop.isCompleted) _stop.complete();
  }
}
