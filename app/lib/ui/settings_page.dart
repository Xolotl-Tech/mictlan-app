import 'package:material_ui/material_ui.dart';

import '../data/app_lock.dart';
import '../data/look.dart';
import '../l10n.dart';

/// Ajustes de la app, no de un servidor.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.lock, this.look});
  final AppLock? lock;
  final Look? look;

  Future<void> _toggle(BuildContext context, AppLock lock, bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await lock.setEnabled(on) && lock.problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(lock.problem!)));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Ajustes'))),
    body: ListView(
      children: [
        if (lock case final lock?)
          ListenableBuilder(
            listenable: lock,
            builder: (context, _) => SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: Text(tr('Proteger la app')),
              subtitle: Text(
                lock.supported
                    ? tr(
                        'Pide {0} al abrirla, al volver tras más de un minuto y antes de cada cambio en un servidor. Los avisos siguen llegando.',
                        [lock.method],
                      )
                    : tr('Primero ponle un código de bloqueo a tu teléfono.'),
              ),
              value: lock.enabled,
              onChanged: lock.supported && !lock.busy
                  ? (on) => _toggle(context, lock, on)
                  : null,
            ),
          ),
        if (look case final look?)
          ListenableBuilder(
            listenable: look,
            builder: (context, _) => Column(
              children: [
                _Choice(
                  icon: Icons.contrast,
                  title: tr('Tema'),
                  value: look.theme,
                  options: {
                    ThemeMode.system: tr('El del teléfono'),
                    ThemeMode.light: tr('Claro'),
                    ThemeMode.dark: tr('Oscuro'),
                  },
                  onChanged: look.chooseTheme,
                ),
                _Choice<String?>(
                  icon: Icons.language,
                  title: tr('Idioma'),
                  value: look.chosen,
                  options: {null: tr('El del teléfono'), ...languages},
                  onChanged: look.chooseLanguage,
                ),
              ],
            ),
          ),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: Text(tr('Licencias')),
          onTap: () =>
              showLicensePage(context: context, applicationName: 'Mictlan'),
        ),
      ],
    ),
  );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final IconData icon;
  final String title;
  final T value;
  final Map<T, String> options;
  final void Function(T) onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    trailing: DropdownButton<T>(
      value: value,
      underline: const SizedBox.shrink(),
      onChanged: (v) => onChanged(v as T),
      items: [
        for (final e in options.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value)),
      ],
    ),
  );
}
