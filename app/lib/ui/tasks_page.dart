import 'package:material_ui/material_ui.dart';

import '../panels/alerts.dart';
import '../panels/panel_http.dart';
import '../panels/server_logs.dart';
import 'alerts_page.dart';
import 'log_view.dart';
import 'server_page.dart';
import 'widgets.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';

/// Tareas programadas del panel, con el registro de cada una. No se cambian.
class TasksPage extends StatelessWidget {
  const TasksPage({super.key, required this.client, required this.onUntrusted});
  final AlertsClient client;
  final Future<void> Function(UntrustedCertificate) onUntrusted;

  @override
  Widget build(BuildContext context) => BigPage(
    title: tr('Tareas programadas'),
    body: Loader<List<PanelTask>>(
      load: client.tasks,
      onUntrusted: onUntrusted,
      builder: (context, tasks, _) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: listPadding(context),
        children: [
          if (tasks.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: 80),
              child: MessageView(
                icon: Ic.inbox,
                text: tr('No hay tareas programadas en este panel.'),
              ),
            ),
          if (tasks.isNotEmpty)
            Group(
              inset: stateInset,
              children: [
                for (final t in tasks)
                  StateRow(
                    icon: StateIcon.of(context, t.active ? true : null, ''),
                    over: [
                      t.active ? tr('Activa') : tr('Apagada'),
                      if (t.kindLabel.isNotEmpty) t.kindLabel,
                    ].join(' · '),
                    title: t.name,
                    trailing: const Chevron(),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => LogPage(
                          title: tr('Registro'),
                          name: t.name,
                          load: () => client.taskLog(t.id),
                          onUntrusted: onUntrusted,
                          empty: tr('Todavía no hay registro de esta tarea.'),
                        ),
                      ),
                    ),
                    children: [
                      const SizedBox(height: 2),
                      if (t.when.isNotEmpty)
                        Text(
                          t.when,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      if (t.last case final last?)
                        Text(
                          tr('Corrió: {0}', [formatWhen(last, DateTime.now())]),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    ),
  );
}
