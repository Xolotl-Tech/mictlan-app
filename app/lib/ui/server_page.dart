import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/app_lock.dart';
import '../data/guarded.dart';
import '../data/phone_alerts.dart';
import '../data/server_store.dart';
import '../main.dart';
import '../panels/alerts.dart';
import '../panels/backups.dart';
import '../panels/files.dart';
import '../panels/models.dart';
import '../panels/panel_client.dart';
import '../panels/panel_http.dart';
import '../panels/terminal.dart';
import 'alerts_page.dart';
import 'certificates.dart';
import 'cloud_page.dart';
import 'docker_page.dart';
import 'files_page.dart';
import 'history_page.dart';
import 'log_view.dart';
import 'server_form_page.dart';
import 'tasks_page.dart';
import 'terminal_page.dart';
import 'widgets.dart';
import '../l10n.dart';

class ServerPage extends StatefulWidget {
  const ServerPage({
    super.key,
    required this.store,
    required this.server,
    required this.createClient,
    this.connectAlerts = AlertsClient.new,
    this.phone,
    this.lock,
    this.showAlerts = false,
  });
  final ServerStore store;
  final ServerConfig server;
  final ClientFactory createClient;
  final AlertsClient Function(ServerConfig) connectAlerts;
  final PhoneAlerts? phone;
  final AppLock? lock;

  /// Abre directo en las alertas, por ejemplo desde una notificación.
  final bool showAlerts;

  @override
  State<ServerPage> createState() => _ServerPageState();
}

class _ServerPageState extends State<ServerPage> {
  late ServerConfig _server = widget.server;
  late PanelClient _client = _connect(_server);
  late AlertsClient? _alerts = _connectAlerts();
  late int _tab = widget.showAlerts ? 3 : 0;

  PanelClient _connect(ServerConfig s) {
    final client = widget.createClient(s);
    return switch (widget.lock) {
      final lock? => GuardedPanel(client, lock.verify),
      null => client,
    };
  }

  AlertsClient? _connectAlerts() {
    if (_server.link == null) return null;
    final alerts = widget.connectAlerts(_server);
    return switch (widget.lock) {
      final lock? => GuardedAlerts(alerts, lock.verify),
      null => alerts,
    };
  }

  @override
  void dispose() {
    _client.close();
    _alerts?.close();
    super.dispose();
  }

  void _use(ServerConfig server) {
    _client.close();
    _alerts?.close();
    setState(() {
      _server = server;
      _client = _connect(server);
      _alerts = _connectAlerts();
    });
  }

  Future<void> _edit() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServerFormPage(
          store: widget.store,
          createClient: widget.createClient,
          server: _server,
        ),
      ),
    );
    if (!mounted) return;
    for (final s in widget.store.servers) {
      if (s.id == _server.id && !identical(s, _server)) _use(s);
    }
  }

  Future<void> _remove() async {
    final ok = await confirm(
      context,
      title: tr('¿Quitar {0}?', [_server.name]),
      body: tr(
        'Se borran la dirección y la clave guardadas en este teléfono. El servidor no cambia.',
      ),
      action: tr('Quitar'),
      destructive: true,
    );
    if (!ok) return;
    await widget.store.remove(_server.id);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _reboot() async {
    final ok = await confirm(
      context,
      title: tr('¿Reiniciar {0}?', [_server.name]),
      body: tr(
        'Todos los sitios y servicios quedarán fuera de línea hasta que el servidor vuelva a arrancar.',
      ),
      action: tr('Reiniciar servidor'),
      destructive: true,
    );
    if (ok && mounted) {
      await runAction(
        context,
        () => _client.reboot(),
        done: tr('El servidor se está reiniciando.'),
      );
    }
  }

  Future<void> _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  /// [page] vive en Mictlan: sin él en el servidor, explica qué falta.
  void _openExtra(
    String title,
    String need,
    Widget Function(AlertsClient) page,
  ) => _push(
    _alerts == null
        ? Scaffold(
            appBar: AppBar(title: Text(title)),
            body: MessageView(
              icon: Icons.dns_outlined,
              text: tr(
                '{0} Mictlan en el servidor. Instálalo y activa Acceso remoto en esta conexión.',
                [need],
              ),
              actionLabel: tr('Editar conexión'),
              onAction: () {
                Navigator.of(context).pop();
                _edit();
              },
            ),
          )
        : page(_alerts!),
  );

  void _openHistory() => _openExtra(
    tr('Gráficas'),
    tr('Las gráficas necesitan'),
    (client) => HistoryPage(client: client),
  );

  void _openDocker() => _openExtra(
    'Docker',
    tr('Para ver Docker hace falta'),
    (client) => DockerPage(client: client, onUntrusted: _trustAndLeave),
  );

  void _openTasks() => _openExtra(
    tr('Tareas programadas'),
    tr('Para ver las tareas hace falta'),
    (client) => TasksPage(client: client, onUntrusted: _trustAndLeave),
  );

  void _openFiles() => _openExtra(
    tr('Archivos'),
    tr('Para ver los archivos hace falta'),
    (_) => FilesPage(
      client: FilesClient(_server),
      ownClient: true,
      onUntrusted: _trustAndLeave,
    ),
  );

  void _openCloud() => _openExtra(
    tr('Copias en la nube'),
    tr('Para guardar copias en la nube hace falta'),
    (_) => CloudPage(
      client: BackupsClient(_server),
      verify: widget.lock?.verify,
      onUntrusted: _trustAndLeave,
    ),
  );

  void _openTerminal() => _openExtra(
    tr('Terminal'),
    tr('Para usar la terminal hace falta'),
    (_) => TerminalPage(
      client: TerminalClient(_server),
      name: _server.name,
      lock: widget.lock,
    ),
  );

  void _openErrors(Site s) => _push(
    LogPage(
      title: tr('Errores'),
      name: s.name,
      load: () => _alerts!.siteErrors(s.name),
      onUntrusted: _trustAndLeave,
      empty: tr('Sin errores en el registro de este sitio.'),
    ),
  );

  Future<void> _trustAndLeave(UntrustedCertificate e) async {
    Navigator.of(context).popUntil((r) => r == ModalRoute.of(context));
    await _trust(e);
  }

  void _openDatabases() => _push(
    Scaffold(
      appBar: AppBar(title: Text(tr('Bases de datos'))),
      body: Loader<List<PanelDatabase>>(
        load: () => _client.databases(),
        onUntrusted: _trustAndLeave,
        builder: (_, list, reload) => _Databases(_client, list, reload),
      ),
    ),
  );

  /// Los certificados son un extra: sin ellos, los sitios se ven igual.
  Future<(List<Site>, List<SiteCertificate>)> _sites() async {
    final certificates = _alerts?.certificates().catchError(
      (_) => const <SiteCertificate>[],
    );
    return (await _client.sites(), await certificates ?? const []);
  }

  Future<void> _trust(UntrustedCertificate e) async {
    if (!await confirmCertificate(context, e)) return;
    final next = _server.withCert(e.fingerprint);
    await widget.store.save(next);
    if (mounted) _use(next);
  }

  @override
  Widget build(BuildContext context) {
    final key = ValueKey((_server, _tab));
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_server.name, overflow: TextOverflow.ellipsis),
            Text(
              _server.kind.label,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          if (_tab == 3 && _alerts != null)
            IconButton(
              tooltip: tr('Ajustes de alertas'),
              icon: const Icon(Icons.tune),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      AlertSettingsPage(client: _alerts!, phone: widget.phone),
                ),
              ),
            ),
          PopupMenuButton<VoidCallback>(
            tooltip: tr('Más opciones'),
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              PopupMenuItem(value: _edit, child: Text(tr('Editar conexión'))),
              if (_client.canReboot)
                PopupMenuItem(
                  value: _reboot,
                  child: Text(tr('Reiniciar servidor')),
                ),
              PopupMenuItem(
                value: _remove,
                child: Text(tr('Quitar de la app')),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(icon: Icon(Icons.speed), label: tr('Resumen')),
          NavigationDestination(
            icon: Icon(Icons.settings_applications_outlined),
            label: tr('Servicios'),
          ),
          NavigationDestination(
            icon: Icon(Icons.language),
            label: tr('Sitios'),
          ),
          NavigationDestination(
            icon: Icon(Icons.notifications_outlined),
            label: tr('Alertas'),
          ),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: tr('Más')),
        ],
      ),
      body: switch (_tab) {
        0 => Loader<Metrics>(
          key: key,
          load: () => _client.metrics(),
          every: const Duration(seconds: 5),
          onUntrusted: _trust,
          builder: (_, m, _) =>
              _Overview(m, history: _alerts == null ? null : _openHistory),
        ),
        1 => Loader<List<PanelService>>(
          key: key,
          load: () => _client.services(),
          onUntrusted: _trust,
          builder: (_, list, reload) => _Services(_client, list, reload),
        ),
        2 => Loader<(List<Site>, List<SiteCertificate>)>(
          key: key,
          load: _sites,
          onUntrusted: _trust,
          builder: (_, data, reload) =>
              _Sites(_client, data.$1, data.$2, _alerts, reload, _openErrors),
        ),
        3 when _alerts == null => MessageView(
          icon: Icons.notifications_off_outlined,
          text: tr(
            'Las alertas necesitan Mictlan en el servidor. Instálalo y activa Acceso remoto en esta conexión.',
          ),
          actionLabel: tr('Editar conexión'),
          onAction: _edit,
        ),
        3 => Loader<AlertState>(
          key: key,
          load: () => _alerts!.fetch(),
          every: const Duration(seconds: 20),
          onUntrusted: _trust,
          builder: (_, state, reload) => AlertsList(
            state: state,
            client: _client,
            phone: widget.phone,
            alerts: _alerts!,
            reload: reload,
          ),
        ),
        _ => _More(
          history: _openHistory,
          docker: _openDocker,
          tasks: _openTasks,
          terminal: _openTerminal,
          cloud: _openCloud,
          files: _openFiles,
          databases: _openDatabases,
        ),
      },
    );
  }
}

/// Pide datos, los refresca al deslizar y, si [every] no es nulo, cada cierto
/// tiempo mientras la app está en primer plano.
class Loader<T> extends StatefulWidget {
  const Loader({
    super.key,
    required this.load,
    required this.builder,
    required this.onUntrusted,
    this.every,
  });
  final Future<T> Function() load;
  final Widget Function(
    BuildContext context,
    T data,
    Future<void> Function() reload,
  )
  builder;
  final Future<void> Function(UntrustedCertificate) onUntrusted;
  final Duration? every;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> with WidgetsBindingObserver {
  T? _data;
  Object? _error;
  Timer? _timer;
  bool _visible = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = state == AppLifecycleState.resumed;
    if (visible == _visible) return;
    _visible = visible;
    _timer?.cancel();
    if (visible) _load();
  }

  Future<void> _load() async {
    _timer?.cancel();
    final request = ++_request;
    T? data;
    Object? error;
    try {
      data = await widget.load();
    } catch (e) {
      error = e;
    }
    // Descartar respuestas viejas: solo cuenta la última petición.
    if (!mounted || request != _request) return;
    setState(() {
      if (error == null) _data = data;
      _error = error;
    });
    // Tras un error no se insiste solo: los paneles bloquean la IP si
    // acumulan intentos fallidos. El usuario decide cuándo reintentar.
    final every = widget.every;
    if (every != null && _visible && error == null) {
      _timer = Timer(every, _load);
    }
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final error = _error;
    if (data == null) {
      return switch (error) {
        null => const Center(child: CircularProgressIndicator()),
        final UntrustedCertificate e => MessageView(
          icon: Icons.gpp_maybe_outlined,
          text: e.message,
          actionLabel: tr('Revisar certificado'),
          onAction: () => widget.onUntrusted(e),
        ),
        _ => MessageView(
          icon: Icons.cloud_off,
          text: describeError(error),
          actionLabel: tr('Reintentar'),
          onAction: _retry,
        ),
      };
    }
    return Column(
      children: [
        if (error != null)
          MaterialBanner(
            content: Text(tr('Datos anteriores. {0}', [describeError(error)])),
            actions: [
              TextButton(onPressed: _retry, child: Text(tr('Reintentar'))),
            ],
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: widget.builder(context, data, _load),
          ),
        ),
      ],
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview(this.m, {this.history});

  /// Abre las gráficas; nulo si este servidor no guarda historial.
  final VoidCallback? history;
  final Metrics m;

  static String _speed(double kbps) => kbps >= 1024
      ? '${(kbps / 1024).toStringAsFixed(1)} MB/s'
      : '${kbps.toStringAsFixed(0)} KB/s';

  @override
  Widget build(BuildContext context) {
    const gb = 1024 * 1024 * 1024;
    final facts = [
      (tr('Equipo'), m.hostname),
      (tr('Sistema'), m.os),
      (tr('Encendido'), m.uptime),
      if (m.load case final l?)
        (
          tr('Carga 1, 5, 15 min'),
          l.map((v) => v.toStringAsFixed(2)).join('  '),
        ),
      if (m.upKBps != null) (tr('Subida'), _speed(m.upKBps!)),
      if (m.downKBps != null) (tr('Bajada'), _speed(m.downKBps!)),
    ];
    final theme = Theme.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: listPadding,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                UsageBar(
                  label: 'CPU',
                  percent: m.cpuPercent,
                  detail: m.cpuCores > 0
                      ? '${m.cpuCores} ${m.cpuCores == 1 ? tr('núcleo') : tr('núcleos')}'
                      : null,
                ),
                const SizedBox(height: 20),
                UsageBar(
                  label: tr('Memoria'),
                  percent: m.memPercent,
                  detail: tr('{0} de {1}', [
                    (m.memUsedBytes / gb).toStringAsFixed(1),
                    '${(m.memTotalBytes / gb).toStringAsFixed(1)} GB',
                  ]),
                ),
                for (final d in m.disks) ...[
                  const SizedBox(height: 20),
                  UsageBar(
                    label: d.path == '/'
                        ? tr('Disco')
                        : tr('Disco {0}', [d.path]),
                    percent: d.percent,
                    detail: tr('{0} de {1}', [d.used, d.total]),
                  ),
                ],
                if (history != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: history,
                      child: Text(tr('Ver gráficas')),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              children: [
                for (final (label, value) in facts)
                  if (value.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Text(value, textAlign: TextAlign.end),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Lista con el mismo aspecto en servicios, sitios y bases de datos.
class _Rows extends StatelessWidget {
  const _Rows({required this.empty, required this.children, this.note});
  final String empty;
  final String? note;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: listPadding,
    children: [
      if (children.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 80),
          child: MessageView(icon: Icons.inbox_outlined, text: empty),
        )
      else ...[
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text(note!, style: Theme.of(context).textTheme.bodySmall),
          ),
        for (final c in children)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(clipBehavior: Clip.antiAlias, child: c),
          ),
      ],
    ],
  );
}

class _Services extends StatelessWidget {
  const _Services(this.client, this.list, this.reload);
  final PanelClient client;
  final List<PanelService> list;
  final Future<void> Function() reload;

  Future<void> _run(
    BuildContext context,
    PanelService s,
    ServiceAction a,
  ) async {
    if (a != ServiceAction.start) {
      final ok = await confirm(
        context,
        title: tr('¿{0} {1}?', [a.label, s.label]),
        body: a == ServiceAction.stop
            ? tr(
                'Lo que dependa de {0} dejará de funcionar hasta que lo inicies de nuevo.',
                [s.label],
              )
            : tr('Habrá un corte breve mientras arranca.'),
        action: a.label,
        destructive: a == ServiceAction.stop,
      );
      if (!ok || !context.mounted) return;
    }
    await runAction(
      context,
      () => client.controlService(s, a),
      done: switch (a) {
        ServiceAction.start => tr('{0} iniciado.', [s.label]),
        ServiceAction.stop => tr('{0} detenido.', [s.label]),
        ServiceAction.restart => tr('{0} reiniciado.', [s.label]),
      },
    );
    // También tras un fallo: el estado pudo cambiar a medias.
    await reload();
  }

  @override
  Widget build(BuildContext context) => _Rows(
    empty: tr('El panel no informa de ningún servicio.'),
    children: [
      for (final s in list)
        ListTile(
          title: Text(s.version.isEmpty ? s.label : '${s.label} ${s.version}'),
          subtitle: Align(
            alignment: Alignment.centerLeft,
            child: StatusLabel(
              ok: s.running,
              text: s.running ? tr('Activo') : tr('Detenido'),
            ),
          ),
          trailing: PopupMenuButton<ServiceAction>(
            tooltip: tr('Acciones de {0}', [s.label]),
            onSelected: (a) => _run(context, s, a),
            itemBuilder: (_) => [
              for (final a in ServiceAction.values)
                if (s.running != (a == ServiceAction.start))
                  PopupMenuItem(value: a, child: Text(a.label)),
            ],
          ),
        ),
    ],
  );
}

class _Sites extends StatelessWidget {
  const _Sites(
    this.client,
    this.list,
    this.certificates,
    this.alerts,
    this.reload,
    this.openErrors,
  );
  final PanelClient client;
  final List<Site> list;
  final List<SiteCertificate> certificates;
  final AlertsClient? alerts;
  final Future<void> Function() reload;
  final void Function(Site) openErrors;

  SiteCertificate? _certificate(Site s) {
    for (final c in certificates) {
      if (c.site == s.name) return c;
    }
    for (final c in certificates) {
      if (c.domains.contains(s.name)) return c;
    }
    return null;
  }

  Future<void> _toggle(BuildContext context, Site s, bool active) async {
    if (!active) {
      final ok = await confirm(
        context,
        title: tr('¿Pausar {0}?', [s.name]),
        body: tr('Los visitantes verán una página de sitio detenido.'),
        action: tr('Pausar'),
        destructive: true,
      );
      if (!ok || !context.mounted) return;
    }
    await runAction(
      context,
      () => client.setSiteActive(s, active),
      done: active
          ? tr('{0} activo.', [s.name])
          : tr('{0} en pausa.', [s.name]),
    );
    await reload();
  }

  @override
  Widget build(BuildContext context) => _Rows(
    empty: tr('No hay sitios en este panel.'),
    note: client.canToggleSites
        ? null
        : tr(
            'Solo lectura: Tezcapanel aún no aplica en Nginx la pausa de sitios.',
          ),
    children: [
      for (final s in list)
        ListTile(
          title: Text(s.name),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.detail),
              Text(s.path, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              StatusLabel(
                ok: s.active,
                text: s.active ? tr('Activo') : tr('En pausa'),
              ),
              if (_certificate(s) case final c?)
                CertificateStatus(c, client: alerts!, reload: reload)
              else if (s.sslExpires case final date?)
                ExpiryLabel(date),
              if (alerts != null)
                TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: () => openErrors(s),
                  child: Text(tr('Ver errores')),
                ),
            ],
          ),
          trailing: client.canToggleSites
              ? Switch(
                  value: s.active,
                  onChanged: (v) => _toggle(context, s, v),
                )
              : null,
        ),
    ],
  );
}

/// Lo que no cabe en la barra de abajo.
class _More extends StatelessWidget {
  const _More({
    required this.history,
    required this.docker,
    required this.tasks,
    required this.terminal,
    required this.cloud,
    required this.files,
    required this.databases,
  });
  final VoidCallback history;
  final VoidCallback docker;
  final VoidCallback tasks;
  final VoidCallback terminal;
  final VoidCallback cloud;
  final VoidCallback files;
  final VoidCallback databases;

  @override
  Widget build(BuildContext context) => ListView(
    padding: listPadding,
    children: [
      for (final (icon, title, detail, open) in [
        (
          Icons.show_chart,
          tr('Gráficas'),
          tr('CPU, memoria, disco y red'),
          history,
        ),
        (
          Icons.widgets_outlined,
          'Docker',
          tr('Contenedores y sus registros'),
          docker,
        ),
        (
          Icons.schedule,
          tr('Tareas programadas'),
          tr('Cuándo corren y su registro'),
          tasks,
        ),
        (
          Icons.cloud_outlined,
          tr('Copias en la nube'),
          tr('Tus respaldos, cifrados, en Pixqui Cloud'),
          cloud,
        ),
        (
          Icons.folder_outlined,
          tr('Archivos'),
          tr('Verlos y descargarlos'),
          files,
        ),
        (
          Icons.terminal,
          tr('Terminal'),
          tr('Con Face ID, huella o código'),
          terminal,
        ),
        (
          Icons.storage,
          tr('Bases de datos'),
          tr('Verlas y respaldarlas'),
          databases,
        ),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(detail),
              trailing: const Icon(Icons.chevron_right),
              onTap: open,
            ),
          ),
        ),
    ],
  );
}

class _Databases extends StatelessWidget {
  const _Databases(this.client, this.list, this.reload);
  final PanelClient client;
  final List<PanelDatabase> list;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) => _Rows(
    empty: tr('No hay bases de datos en este panel.'),
    children: [
      for (final d in list)
        ListTile(
          title: Text(d.name),
          subtitle: Text(
            [
              if (d.user.isNotEmpty) tr('Usuario {0}', [d.user]),
              if (d.detail.isNotEmpty) d.detail,
            ].join(' · '),
          ),
          trailing: TextButton(
            onPressed: () async {
              await runAction(
                context,
                () => client.backupDatabase(d),
                done: tr('Copia de {0} creada en el servidor.', [d.name]),
              );
              await reload();
            },
            child: Text(tr('Respaldar')),
          ),
        ),
    ],
  );
}
