import 'package:material_ui/material_ui.dart';

import '../panels/alerts.dart';
import '../panels/docker.dart';
import '../panels/panel_http.dart';
import '../panels/server_logs.dart';
import 'log_view.dart';
import 'server_page.dart';
import 'widgets.dart';
import '../l10n.dart';

/// Contenedores del servidor. Crearlos y borrarlos no se hace desde aquí.
class DockerPage extends StatelessWidget {
  const DockerPage({
    super.key,
    required this.client,
    required this.onUntrusted,
  });
  final AlertsClient client;
  final Future<void> Function(UntrustedCertificate) onUntrusted;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Docker')),
    body: Loader<DockerState>(
      load: client.docker,
      every: const Duration(seconds: 10),
      onUntrusted: onUntrusted,
      builder: (context, state, reload) => state.containers.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 80),
              children: [
                MessageView(
                  icon: Icons.inbox_outlined,
                  text: state.installed
                      ? tr('No hay contenedores en este servidor.')
                      : tr('Este servidor no tiene Docker.'),
                ),
              ],
            )
          : _list(context, state.containers, reload),
    ),
  );

  Widget _list(
    BuildContext context,
    List<DockerContainer> all,
    Future<void> Function() reload,
  ) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final grouped = all.any((c) => c.project.isNotEmpty);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: listPadding,
      children: [
        for (final (i, c) in all.indexed) ...[
          if (grouped && (i == 0 || all[i - 1].project != c.project))
            Padding(
              padding: EdgeInsets.fromLTRB(4, i == 0 ? 0 : 12, 4, 8),
              child: Text(
                c.project.isEmpty
                    ? tr('Sueltos')
                    : tr('Proyecto {0}', [c.project]),
                style: theme.textTheme.titleSmall,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                title: Text(c.name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.shortImage, overflow: TextOverflow.ellipsis),
                    if (c.ports.isNotEmpty)
                      Text(
                        tr(c.ports.length == 1 ? 'Puerto {0}' : 'Puertos {0}', [
                          c.ports.map((p) => p.label).join(', '),
                        ]),
                      ),
                    const SizedBox(height: 4),
                    _Status(c, now),
                  ],
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ContainerPage(
                        client: client,
                        container: c,
                        onUntrusted: onUntrusted,
                      ),
                    ),
                  );
                  if (context.mounted) await reload();
                },
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Status extends StatelessWidget {
  const _Status(this.container, this.now);
  final DockerContainer container;
  final DateTime now;

  @override
  Widget build(BuildContext context) =>
      StatusLabel(ok: container.healthy, text: container.status(now));
}

/// Un contenedor: iniciarlo, detenerlo, reiniciarlo y leer sus registros.
class ContainerPage extends StatelessWidget {
  const ContainerPage({
    super.key,
    required this.client,
    required this.container,
    required this.onUntrusted,
  });
  final AlertsClient client;
  final DockerContainer container;
  final Future<void> Function(UntrustedCertificate) onUntrusted;

  /// El contenedor, o nulo si ya no está; y sus registros, o por qué no hay.
  Future<(DockerContainer?, List<LogLine>, String?)> _load() async {
    final now = (await client.docker()).containers
        .where((c) => c.id == container.id)
        .firstOrNull;
    if (now == null) return (null, const <LogLine>[], null);
    try {
      return (now, await client.dockerLogs(container.id), null);
    } on PanelException catch (e) {
      return (now, const <LogLine>[], e.message);
    }
  }

  Future<void> _run(
    BuildContext context,
    DockerContainer c,
    DockerAction a,
    Future<void> Function() reload,
  ) async {
    if (a != DockerAction.start) {
      final ok = await confirm(
        context,
        title: tr('¿{0} {1}?', [a.label, c.name]),
        body: c.isTunnel
            ? a == DockerAction.stop
                  ? tr(
                      'Parece el túnel de Cloudflare. Si entras por él, la app se queda sin conexión y tendrás que iniciarlo desde el servidor.',
                    )
                  : tr(
                      'Parece el túnel de Cloudflare. Si entras por él, la app se desconecta mientras vuelve a arrancar.',
                    )
            : a == DockerAction.stop
            ? tr(
                'Lo que dependa de él dejará de funcionar hasta que lo inicies de nuevo.',
              )
            : tr('Habrá un corte breve mientras arranca.'),
        action: a.label,
        destructive: a == DockerAction.stop,
      );
      if (!ok || !context.mounted) return;
    }
    await runAction(
      context,
      () => client.dockerControl(c.id, a),
      done: switch (a) {
        DockerAction.start => tr('{0} iniciado.', [c.name]),
        DockerAction.stop => tr('{0} detenido.', [c.name]),
        DockerAction.restart => tr('{0} reiniciado.', [c.name]),
      },
    );
    // También tras un fallo: el estado pudo cambiar a medias.
    if (context.mounted) await reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(container.name)),
    body: Loader<(DockerContainer?, List<LogLine>, String?)>(
      load: _load,
      onUntrusted: onUntrusted,
      builder: (context, data, reload) {
        final (c, lines, problem) = data;
        if (c == null) {
          return MessageView(
            icon: Icons.inbox_outlined,
            text: tr('Ese contenedor ya no existe.'),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _header(context, c, reload),
            ),
            Expanded(
              child: LogView(
                title: tr('Registros'),
                lines: lines,
                problem: problem,
                reload: reload,
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _header(
    BuildContext context,
    DockerContainer c,
    Future<void> Function() reload,
  ) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Status(c, DateTime.now()),
          const SizedBox(height: 8),
          Text(c.shortImage, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final a in DockerAction.values)
                if (c.active != (a == DockerAction.start))
                  a == DockerAction.stop
                      ? OutlinedButton(
                          onPressed: () => _run(context, c, a, reload),
                          child: Text(a.label),
                        )
                      : FilledButton.tonal(
                          onPressed: () => _run(context, c, a, reload),
                          child: Text(a.label),
                        ),
            ],
          ),
        ],
      ),
    ),
  );
}
