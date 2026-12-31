import 'package:material_ui/material_ui.dart';

import '../panels/alerts.dart';
import '../panels/panel_http.dart';
import '../panels/server_logs.dart';
import 'alerts_page.dart';
import 'log_view.dart';
import 'server_page.dart';
import 'widgets.dart';
import '../l10n.dart';

/// Tareas programadas del panel, con el registro de cada una. No se cambian.
class TasksPage extends StatelessWidget {
  const TasksPage({super.key, required this.client, required this.onUntrusted});
  final AlertsClient client;
  final Future<void> Function(UntrustedCertificate) onUntrusted;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Tareas programadas'))),
    body: Loader<List<PanelTask>>(
      load: client.tasks,
      onUntrusted: onUntrusted,
      builder: (context, tasks, _) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: listPadding,
        children: [
          if (tasks.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: 80),
              child: MessageView(
                icon: Icons.inbox_outlined,
                text: tr('No hay tareas programadas en este panel.'),
              ),
            ),
          for (final t in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  title: Text(t.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (t.kindLabel.isNotEmpty) Text(t.kindLabel),
                      if (t.when.isNotEmpty) Text(t.when),
                      if (t.last case final last?)
                        Text(
                          tr('Corrió: {0}', [formatWhen(last, DateTime.now())]),
                        ),
                      const SizedBox(height: 4),
                      StatusLabel(
                        ok: t.active ? true : null,
                        text: t.active ? tr('Activa') : tr('Apagada'),
                      ),
                    ],
                  ),
                  trailing: const Icon(Icons.chevron_right),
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
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
