import 'package:material_ui/material_ui.dart';

import '../data/app_lock.dart';

/// Ajustes de la app, no de un servidor.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.lock});
  final AppLock? lock;

  Future<void> _toggle(BuildContext context, AppLock lock, bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await lock.setEnabled(on) && lock.problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(lock.problem!)));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ajustes')),
    body: ListView(
      children: [
        if (lock case final lock?)
          ListenableBuilder(
            listenable: lock,
            builder: (context, _) => SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: const Text('Proteger la app'),
              subtitle: Text(
                lock.supported
                    ? 'Pide ${lock.method} al abrirla, al volver tras más de un '
                          'minuto y antes de cada cambio en un servidor. Los '
                          'avisos siguen llegando.'
                    : 'Primero ponle un código de bloqueo a tu teléfono.',
              ),
              value: lock.enabled,
              onChanged: lock.supported && !lock.busy
                  ? (on) => _toggle(context, lock, on)
                  : null,
            ),
          ),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('Licencias'),
          onTap: () =>
              showLicensePage(context: context, applicationName: 'Mictlan'),
        ),
      ],
    ),
  );
}
