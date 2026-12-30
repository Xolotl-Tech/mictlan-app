import 'package:material_ui/material_ui.dart';

import 'data/phone_alerts.dart';
import 'data/server_store.dart';
import 'panels/panel_client.dart';
import 'panels/models.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final store = ServerStore();
  runApp(TezcpanelApp(store: store, phone: PhoneAlerts(store)));
}

/// Crea el cliente de un servidor. Las pruebas lo sustituyen.
typedef ClientFactory = PanelClient Function(ServerConfig);

class TezcpanelApp extends StatelessWidget {
  const TezcpanelApp({
    super.key,
    required this.store,
    this.createClient = PanelClient.create,
    this.phone,
  });

  final ServerStore store;
  final ClientFactory createClient;
  final PhoneAlerts? phone;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Tezcpanel',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    home: HomePage(store: store, createClient: createClient, phone: phone),
  );
}
