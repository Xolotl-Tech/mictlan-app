import 'package:material_ui/material_ui.dart';

import 'data/server_store.dart';
import 'panels/panel_client.dart';
import 'panels/models.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(TezcpanelApp(store: ServerStore()));
}

/// Crea el cliente de un servidor. Las pruebas lo sustituyen.
typedef ClientFactory = PanelClient Function(ServerConfig);

class TezcpanelApp extends StatelessWidget {
  const TezcpanelApp({
    super.key,
    required this.store,
    this.createClient = PanelClient.create,
  });

  final ServerStore store;
  final ClientFactory createClient;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Tezcpanel',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(Brightness.light),
    darkTheme: buildTheme(Brightness.dark),
    home: HomePage(store: store, createClient: createClient),
  );
}
