import 'package:material_ui/material_ui.dart';

import '../data/app_lock.dart';
import '../data/look.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';
import 'theme.dart';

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
  Widget build(BuildContext context) => BigPage(
    title: tr('Ajustes'),
    body: ListView(
      padding: listPadding(context),
      children: [
        if (lock case final lock?) ...[
          Section(tr('Seguridad'), first: true),
          ListenableBuilder(
            listenable: lock,
            builder: (context, _) => Group(
              children: [
                SwitchListTile(
                  contentPadding: const EdgeInsets.fromLTRB(14, 4, 12, 4),
                  secondary: const IconTile(Ic.lock, Tint.green),
                  title: Text(tr('Proteger la app')),
                  subtitle: Text(
                    lock.supported
                        ? tr(
                            'Pide {0} al abrirla, al volver tras más de un minuto y antes de cada cambio en un servidor. Los avisos siguen llegando.',
                            [lock.method],
                          )
                        : tr(
                            'Primero ponle un código de bloqueo a tu teléfono.',
                          ),
                  ),
                  value: lock.enabled,
                  onChanged: lock.supported && !lock.busy
                      ? (on) => _toggle(context, lock, on)
                      : null,
                ),
              ],
            ),
          ),
        ],
        if (look case final look?) ...[
          Section(tr('Apariencia'), first: lock == null),
          ListenableBuilder(
            listenable: look,
            builder: (context, _) => Group(
              inset: tileInset,
              children: [
                _Choice(
                  icon: const IconTile(Ic.contrast, Tint.slate),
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
                  icon: const IconTile(Ic.languages, Tint.blue),
                  title: tr('Idioma'),
                  value: look.chosen,
                  options: {null: tr('El del teléfono'), ...languages},
                  onChanged: look.chooseLanguage,
                ),
              ],
            ),
          ),
        ],
        Section(tr('Acerca de')),
        Group(
          children: [
            LinkRow(
              leading: const IconTile(Ic.fileText, Tint.teal),
              title: tr('Licencias'),
              onTap: () =>
                  showLicensePage(context: context, applicationName: 'Mictlan'),
            ),
          ],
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
  final Widget icon;
  final String title;
  final T value;
  final Map<T, String> options;
  final void Function(T) onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.only(left: 14, right: 12),
    minTileHeight: 52,
    minLeadingWidth: 30,
    horizontalTitleGap: 16,
    leading: icon,
    title: Text(title),
    trailing: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: DropdownButton<T>(
        icon: const Padding(
          padding: EdgeInsets.only(left: 6),
          child: Icon(Ic.chevronDown, size: 16),
        ),
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        value: value,
        underline: const SizedBox.shrink(),
        onChanged: (v) => onChanged(v as T),
        items: [
          for (final e in options.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
      ),
    ),
  );
}
