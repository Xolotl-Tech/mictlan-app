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
import 'group_page.dart';
import 'rename_server.dart';
import 'server_form_page.dart';
import 'tasks_page.dart';
import 'terminal_page.dart';
import 'theme.dart';
import 'traffic_page.dart';
import 'widgets.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';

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

  Future<void> _rename() async {
    await renameServer(context, widget.store, _server);
    if (!mounted) return;
    for (final s in widget.store.servers) {
      // La conexión es la misma: no hay que abrir otra.
      if (s.id == _server.id) setState(() => _server = s);
    }
  }

  Future<void> _move() async {
    await chooseGroup(context, widget.store, _server);
    if (mounted) setState(() {});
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
        ? BigPage(
            title: title,
            over: _server.name,
            body: MessageView(
              icon: Ic.server,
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

  void _openTraffic(Site s) =>
      _push(TrafficPage(client: _alerts!, site: s.name));

  Future<void> _trustAndLeave(UntrustedCertificate e) async {
    Navigator.of(context).popUntil((r) => r == ModalRoute.of(context));
    await _trust(e);
  }

  void _openDatabases() => _push(
    BigPage(
      title: tr('Bases de datos'),
      over: _server.name,
      body: Loader<List<PanelDatabase>>(
        load: () => _client.databases(),
        onUntrusted: _trustAndLeave,
        builder: (_, list, reload) => _Databases(_client, list, reload),
      ),
    ),
  );

  /// Los certificados y lo que averigua el servidor son un extra: sin ellos,
  /// los sitios se ven igual.
  Future<(List<Site>, List<SiteCertificate>)> _sites() async {
    final certificates = _alerts?.certificates().catchError(
      (_) => const <SiteCertificate>[],
    );
    final techs = _alerts?.siteTechs().catchError(
      (_) => const <String, SiteTech>{},
    );
    final sites = await _client.sites();
    final seen = await techs ?? const {};
    return (
      [for (final s in sites) s.seenAs(seen[s.name])],
      await certificates ?? const [],
    );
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
    final tabs = [
      BarItem(Ic.activity, tr('Resumen')),
      BarItem(Ic.layers, tr('Servicios')),
      BarItem(Ic.globe, tr('Sitios')),
      BarItem(Ic.bell, tr('Alertas')),
      BarItem(Ic.ellipsis, tr('Más')),
    ];
    return BigPage(
      title: _tab == 0 ? _server.name : tabs[_tab].label,
      over: _tab == 0 ? widget.store.groupOf(_server.id)?.name : _server.name,
      actions: [
        if (_tab == 3 && _alerts != null)
          RoundButton(
            icon: Ic.settings2,
            tooltip: tr('Ajustes de alertas'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    AlertSettingsPage(client: _alerts!, phone: widget.phone),
              ),
            ),
          ),
        RoundButton.of(
          PopupMenuButton<VoidCallback>(
            tooltip: tr('Más opciones'),
            icon: const Icon(Ic.ellipsis, size: 20),
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              PopupMenuItem(value: _rename, child: Text(tr('Cambiar nombre'))),
              PopupMenuItem(value: _edit, child: Text(tr('Editar conexión'))),
              PopupMenuItem(value: _move, child: Text(tr('Mover a un grupo'))),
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
        ),
      ],
      bottomBar: FloatingBar(
        items: tabs,
        selected: _tab,
        onSelect: (i) => setState(() => _tab = i),
      ),
      body: switch (_tab) {
        0 => Loader<Metrics>(
          key: key,
          load: () => _client.metrics(),
          every: const Duration(seconds: 5),
          onUntrusted: _trust,
          builder: (_, m, _) => _Overview(
            m,
            _server,
            history: _alerts == null ? null : _openHistory,
          ),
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
          builder: (_, data, reload) => _Sites(
            _client,
            data.$1,
            data.$2,
            _alerts,
            reload,
            _openErrors,
            _openTraffic,
          ),
        ),
        3 when _alerts == null => MessageView(
          icon: Ic.bellOff,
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
          icon: Ic.shieldAlert,
          text: e.message,
          actionLabel: tr('Revisar certificado'),
          onAction: () => widget.onUntrusted(e),
        ),
        _ => MessageView(
          icon: Ic.cloudOff,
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
            child: _Stale(
              error != null,
              child: Builder(
                builder: (context) => widget.builder(context, data, _load),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Si lo que se ve es de antes, porque la última petición falló.
class _Stale extends InheritedWidget {
  const _Stale(this.value, {required super.child});
  final bool value;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Stale>()?.value ?? false;

  @override
  bool updateShouldNotify(_Stale old) => old.value != value;
}

class _Overview extends StatelessWidget {
  const _Overview(this.m, this.server, {this.history});
  final Metrics m;
  final ServerConfig server;

  /// Abre las gráficas; nulo si este servidor no guarda historial.
  final VoidCallback? history;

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
    Widget use(String label, double percent, String? detail) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
      child: UsageBar(label: label, percent: percent, detail: detail),
    );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: listPadding(context),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!_Stale.of(context))
                Pill(
                  tr('En línea'),
                  color: StatusColors.of(context).ok,
                  icon: Ic.circleCheck,
                ),
              Pill(server.kind.label),
              Pill(server.place),
            ],
          ),
        ),
        Section(tr('Uso')),
        Group(
          children: [
            use(
              'CPU',
              m.cpuPercent,
              m.cpuCores > 0
                  ? '${m.cpuCores} ${m.cpuCores == 1 ? tr('núcleo') : tr('núcleos')}'
                  : null,
            ),
            use(
              tr('Memoria'),
              m.memPercent,
              tr('{0} de {1}', [
                (m.memUsedBytes / gb).toStringAsFixed(1),
                '${(m.memTotalBytes / gb).toStringAsFixed(1)} GB',
              ]),
            ),
            for (final d in m.disks)
              use(
                d.path == '/' ? tr('Disco') : tr('Disco {0}', [d.path]),
                d.percent,
                tr('{0} de {1}', [d.used, d.total]),
              ),
            if (history != null)
              LinkRow(title: tr('Ver gráficas'), onTap: history),
          ],
        ),
        Section(tr('Servidor')),
        Group(
          children: [
            for (final (label, value) in facts)
              if (value.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.sizeOf(context).width * .45,
                        ),
                        child: Text(label, style: theme.textTheme.bodyLarge),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          value,
                          textAlign: TextAlign.end,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ],
    );
  }
}

/// Lista con el mismo aspecto en servicios, sitios y bases de datos.
class _Rows extends StatelessWidget {
  const _Rows({
    required this.empty,
    required this.children,
    this.inset = stateInset,
  });
  final double inset;
  final String empty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: listPadding(context),
    children: [
      if (children.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 80),
          child: MessageView(icon: Ic.inbox, text: empty),
        )
      else
        Group(inset: inset, children: children),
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
        StateRow(
          icon: StateIcon.of(context, s.running, ''),
          over: s.running ? tr('Activo') : tr('Detenido'),
          title: s.version.isEmpty ? s.label : '${s.label} ${s.version}',
          trailing: PopupMenuButton<ServiceAction>(
            tooltip: tr('Acciones de {0}', [s.label]),
            icon: const Icon(Ic.ellipsis, size: 20),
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

class _Sites extends StatefulWidget {
  const _Sites(
    this.client,
    this.list,
    this.certificates,
    this.alerts,
    this.reload,
    this.openErrors,
    this.openTraffic,
  );
  final PanelClient client;
  final List<Site> list;
  final List<SiteCertificate> certificates;
  final AlertsClient? alerts;
  final Future<void> Function() reload;
  final void Function(Site) openErrors;
  final void Function(Site) openTraffic;

  @override
  State<_Sites> createState() => _SitesState();
}

class _SitesState extends State<_Sites> {
  PanelClient get client => widget.client;
  AlertsClient? get alerts => widget.alerts;
  Future<void> Function() get reload => widget.reload;

  /// La única tecnología a la vista; todas si es null.
  SiteTech? _only;

  SiteCertificate? _certificate(Site s) {
    for (final c in widget.certificates) {
      if (c.site == s.name) return c;
    }
    for (final c in widget.certificates) {
      if (c.domains.contains(s.name)) return c;
    }
    return null;
  }

  Future<void> _toggle(BuildContext context, Site s, bool active) async {
    if (!active) {
      final ok = await confirm(
        context,
        title: s.project
            ? tr('¿Apagar {0}?', [s.name])
            : tr('¿Pausar {0}?', [s.name]),
        body: s.project
            ? tr(
                'El programa se detiene y lo que dependa de él deja de funcionar hasta que lo vuelvas a prender.',
              )
            : tr('Los visitantes verán una página de sitio detenido.'),
        action: s.project ? tr('Apagar') : tr('Pausar'),
        destructive: true,
      );
      if (!ok || !context.mounted) return;
    }
    await runAction(
      context,
      () => client.setSiteActive(s, active),
      done: active
          ? tr('{0} activo.', [s.name])
          : s.project
          ? tr('{0} apagado.', [s.name])
          : tr('{0} en pausa.', [s.name]),
    );
    await reload();
  }

  @override
  Widget build(BuildContext context) {
    final groups = {
      for (final tech in SiteTech.values)
        if (widget.list.where((s) => s.tech == tech).toList() case final sites
            when sites.isNotEmpty)
          tech: sites,
    };
    final only = groups.containsKey(_only) ? _only : null;
    final shown = [
      for (final e in groups.entries)
        if (only == null || e.key == only) e,
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: listPadding(context),
      children: [
        if (groups.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 80),
            child: MessageView(
              icon: Ic.inbox,
              text: tr('No hay sitios en este panel.'),
            ),
          )
        else if (!client.canToggleSites)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text(
              tr(
                'Solo lectura: Tezcapanel aún no aplica en Nginx la pausa de sitios.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (groups.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Wrap(
              spacing: 8,
              children: [
                for (final (tech, label, count) in [
                  (null, tr('Todos'), widget.list.length),
                  for (final e in groups.entries)
                    (e.key, e.key.label, e.value.length),
                ])
                  ChoiceChip(
                    label: Text('$label $count'),
                    selected: tech == only,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _only = tech),
                  ),
              ],
            ),
          ),
        for (final (i, e) in shown.indexed) ...[
          Section(e.key.label, first: i == 0),
          Group(
            inset: stateInset,
            children: [for (final s in e.value) _row(context, s)],
          ),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, Site s) => StateRow(
    icon: s.active
        ? StateIcon.of(context, true, '')
        : StateIcon(Ic.circleMinus, StatusColors.of(context).warn, ''),
    over: [
      s.active
          ? tr('Activo')
          : s.project
          ? tr('Detenido')
          : tr('En pausa'),
      if (s.runtime.isNotEmpty) s.runtime,
      if (s.detail.isNotEmpty) s.detail,
    ].join(' · '),
    title: s.name,
    trailing: client.canToggleSites && s.canToggle
        ? Switch(value: s.active, onChanged: (v) => _toggle(context, s, v))
        : null,
    children: [
      const SizedBox(height: 2),
      Text(
        s.path,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      if (_certificate(s) case final c?)
        CertificateStatus(c, client: alerts!, reload: reload)
      else if (s.sslExpires case final date?)
        ExpiryLabel(date),
      if (alerts != null)
        Wrap(
          spacing: 20,
          children: [
            for (final (label, open) in [
              (tr('Ver tráfico'), widget.openTraffic),
              (tr('Ver errores'), widget.openErrors),
            ])
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 40),
                  alignment: Alignment.centerLeft,
                ),
                onPressed: () => open(s),
                child: Text(label),
              ),
          ],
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
    padding: listPadding(context),
    children: [
      for (final (i, (section, rows)) in [
        (
          tr('Actividad'),
          [
            (Ic.chartLine, Tint.blue, tr('Gráficas'), history),
            (Ic.container, Tint.teal, 'Docker', docker),
            (Ic.clock, Tint.orange, tr('Tareas programadas'), tasks),
          ],
        ),
        (
          tr('Datos'),
          [
            (Ic.database, Tint.green, tr('Bases de datos'), databases),
            (Ic.folder, Tint.violet, tr('Archivos'), files),
            (Ic.cloudUpload, Tint.red, tr('Copias en la nube'), cloud),
          ],
        ),
        (tr('Acceso'), [(Ic.terminal, Tint.slate, tr('Terminal'), terminal)]),
      ].indexed) ...[
        Section(section, first: i == 0),
        Group(
          inset: tileInset,
          children: [
            for (final (icon, color, title, open) in rows)
              LinkRow(
                leading: IconTile(icon, color),
                title: title,
                onTap: open,
              ),
          ],
        ),
      ],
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
    inset: 16,
    children: [
      for (final d in list)
        ListTile(
          contentPadding: const EdgeInsets.only(left: 16, right: 8),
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
