import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../panels/alerts.dart';
import '../panels/docker.dart';
import '../panels/panel_http.dart';
import 'server_page.dart';
import 'widgets.dart';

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
    appBar: AppBar(title: const Text('Docker')),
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
                      ? 'No hay contenedores en este servidor.'
                      : 'Este servidor no tiene Docker.',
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
                c.project.isEmpty ? 'Sueltos' : 'Proyecto ${c.project}',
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
                        '${c.ports.length == 1 ? 'Puerto' : 'Puertos'} '
                        '${c.ports.map((p) => p.label).join(', ')}',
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
  Future<(DockerContainer?, List<DockerLogLine>, String?)> _load() async {
    final now = (await client.docker()).containers
        .where((c) => c.id == container.id)
        .firstOrNull;
    if (now == null) return (null, const <DockerLogLine>[], null);
    try {
      return (now, await client.dockerLogs(container.id), null);
    } on PanelException catch (e) {
      return (now, const <DockerLogLine>[], e.message);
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
        title: '¿${a.label} ${c.name}?',
        body: c.isTunnel
            ? a == DockerAction.stop
                  ? 'Parece el túnel de Cloudflare. Si entras por él, la app '
                        'se queda sin conexión y tendrás que iniciarlo desde '
                        'el servidor.'
                  : 'Parece el túnel de Cloudflare. Si entras por él, la app '
                        'se desconecta mientras vuelve a arrancar.'
            : a == DockerAction.stop
            ? 'Lo que dependa de él dejará de funcionar hasta que lo inicies '
                  'de nuevo.'
            : 'Habrá un corte breve mientras arranca.',
        action: a.label,
        destructive: a == DockerAction.stop,
      );
      if (!ok || !context.mounted) return;
    }
    await runAction(
      context,
      () => client.dockerControl(c.id, a),
      done: switch (a) {
        DockerAction.start => '${c.name} iniciado.',
        DockerAction.stop => '${c.name} detenido.',
        DockerAction.restart => '${c.name} reiniciado.',
      },
    );
    // También tras un fallo: el estado pudo cambiar a medias.
    if (context.mounted) await reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(container.name)),
    body: Loader<(DockerContainer?, List<DockerLogLine>, String?)>(
      load: _load,
      onUntrusted: onUntrusted,
      builder: (context, data, reload) {
        final (c, lines, problem) = data;
        if (c == null) {
          return const MessageView(
            icon: Icons.inbox_outlined,
            text: 'Ese contenedor ya no existe.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _header(context, c, reload),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Registros',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  if (lines.isNotEmpty)
                    IconButton(
                      tooltip: 'Copiar registros',
                      icon: const Icon(Icons.copy_outlined),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await Clipboard.setData(
                          ClipboardData(
                            text: lines.map((l) => l.text).join('\n'),
                          ),
                        );
                        messenger.showSnackBar(
                          const SnackBar(content: Text('Registros copiados.')),
                        );
                      },
                    ),
                  IconButton(
                    tooltip: 'Actualizar',
                    icon: const Icon(Icons.refresh),
                    onPressed: reload,
                  ),
                ],
              ),
            ),
            Expanded(
              child: lines.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(problem ?? 'No ha escrito nada.'),
                    )
                  : _Logs(lines),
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

/// Lo último queda abajo, y ahí empieza la vista.
class _Logs extends StatelessWidget {
  const _Logs(this.lines);
  final List<DockerLogLine> lines;

  static String _clock(DateTime t) =>
      [t.hour, t.minute, t.second].map((v) => '$v'.padLeft(2, '0')).join(':');

  static bool _sameDay(DateTime? a, DateTime? b) =>
      a?.year == b?.year && a?.month == b?.month && a?.day == b?.day;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['Menlo', 'Courier'],
      fontSize: 12,
      height: 1.4,
      color: scheme.onSurface,
    );
    final soft = style.copyWith(color: scheme.onSurfaceVariant);
    return Align(
      alignment: Alignment.topCenter,
      child: ListView.builder(
        reverse: true,
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        itemCount: lines.length,
        itemBuilder: (_, n) {
          final i = lines.length - 1 - n;
          final l = lines[i];
          final t = l.time;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (t != null && (i == 0 || !_sameDay(lines[i - 1].time, t)))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('${t.day}/${t.month}/${t.year}', style: soft),
                ),
              Text.rich(
                TextSpan(
                  children: [
                    if (t != null) TextSpan(text: '${_clock(t)} ', style: soft),
                    TextSpan(text: l.text),
                  ],
                ),
                style: style,
              ),
            ],
          );
        },
      ),
    );
  }
}
