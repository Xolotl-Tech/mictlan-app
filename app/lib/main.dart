import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
import 'l10n.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Lucide',
    ], await rootBundle.loadString('assets/fonts/Lucide-LICENSE.txt'));
  });
  final store = ServerStore();
  final lock = AppLock(store)..attach();
  final look = Look()
    ..start()
    ..load();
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
    final look? => ListenableBuilder(
      listenable: look,
      builder: (_, _) => _app(look.theme),
    ),
    null => _app(ThemeMode.system),
  };

  Widget _app(ThemeMode mode) => MaterialApp(
    // Con otro idioma se arma todo de nuevo: los textos no se enteran solos.
    key: ValueKey(language),
    locale: language == 'zh'
        ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')
        : Locale(language),
    supportedLocales: const [
      Locale('es'),
      Locale('en'),
      Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    ],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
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
