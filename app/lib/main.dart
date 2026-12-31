import 'package:material_ui/material_ui.dart';

import 'data/app_lock.dart';
import 'data/look.dart';
import 'data/phone_alerts.dart';
import 'data/server_store.dart';
import 'panels/panel_client.dart';
import 'panels/models.dart';
import 'ui/home_page.dart';
import 'ui/lock_view.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final store = ServerStore();
  final lock = AppLock(store)..attach();
  final look = Look()..load();
  runApp(
    MictlanApp(store: store, phone: PhoneAlerts(store), lock: lock, look: look),
  );
}

/// Crea el cliente de un servidor. Las pruebas lo sustituyen.
typedef ClientFactory = PanelClient Function(ServerConfig);

class MictlanApp extends StatelessWidget {
  const MictlanApp({
    super.key,
    required this.store,
    this.createClient = PanelClient.create,
    this.phone,
    this.lock,
    this.look,
  });

  final ServerStore store;
  final ClientFactory createClient;
  final PhoneAlerts? phone;
  final AppLock? lock;
  final Look? look;

  @override
  Widget build(BuildContext context) => switch (look) {
    final look? => ValueListenableBuilder(
      valueListenable: look,
      builder: (_, mode, _) => _app(mode),
    ),
    null => _app(ThemeMode.system),
  };

  Widget _app(ThemeMode mode) => MaterialApp(
    title: 'Mictlan',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    themeMode: mode,
    builder: (_, child) => switch (lock) {
      final lock? => LockGate(lock: lock, child: child!),
      null => child!,
    },
    home: HomePage(
      store: store,
      createClient: createClient,
      phone: phone,
      lock: lock,
      look: look,
    ),
  );
}
