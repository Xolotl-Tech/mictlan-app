import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/app_lock.dart';
import '../data/look.dart';
import '../data/phone_alerts.dart';
import '../data/server_store.dart';
import '../main.dart';
import '../panels/models.dart';
import '../panels/panel_client.dart';
import '../panels/panel_http.dart';
import 'group_page.dart';
import 'rename_server.dart';
import 'server_form_page.dart';
import 'server_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.store,
    required this.createClient,
    this.phone,
    this.lock,
    this.look,
  });
  final ServerStore store;
  final ClientFactory createClient;
  final PhoneAlerts? phone;
  final AppLock? lock;
  final Look? look;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _loading = true;
  bool _failed = false;

  /// Cambia para que todas las tarjetas vuelvan a pedir sus datos.
  int _refresh = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      await widget.store.load();
      await widget.store.migrate();
      await widget.phone?.init();
      widget.phone?.opened.addListener(_openTapped);
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _loading = false);
    _openTapped();
  }

  @override
  void dispose() {
    widget.phone?.opened.removeListener(_openTapped);
    super.dispose();
  }

  /// Lleva a las alertas del servidor cuya notificación se tocó.
  void _openTapped() {
    final id = widget.phone?.opened.value;
    if (id == null || !mounted) return;
    widget.phone!.opened.value = null;
    for (final s in widget.store.servers) {
      if (s.id == id) {
        Navigator.of(context).popUntil((r) => r.isFirst);
        _open(s, showAlerts: true);
      }
    }
  }

  /// Vuelve a leer lo guardado y a preguntarle a cada servidor.
  Future<void> _reload() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.store.load();
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(tr('No se pudo leer el almacén seguro del teléfono.')),
        ),
      );
    }
    if (mounted) setState(() => _refresh++);
  }

  Future<void> _add([ServerGroup? group]) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ServerFormPage(
        store: widget.store,
        createClient: widget.createClient,
        group: group?.id,
      ),
    ),
  );

  Future<void> _editGroup([ServerGroup? group]) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => GroupPage(store: widget.store, group: group),
    ),
  );

  Widget _rows(Iterable<ServerConfig> servers) => Group(
    inset: stateInset,
    children: [
      for (final s in servers)
        _ServerRow(
          key: ValueKey((s, _refresh)),
          server: s,
          createClient: widget.createClient,
          onTap: () => _open(s),
          onRename: () => renameServer(context, widget.store, s),
          onMove: () => chooseGroup(context, widget.store, s),
        ),
    ],
  );

  Widget _groupMenu(ServerGroup g, int index, int count) =>
      PopupMenuButton<VoidCallback>(
        tooltip: tr('Acciones de {0}', [g.name]),
        icon: const Icon(Ic.ellipsis, size: 20),
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: () => _editGroup(g),
            child: Text(tr('Editar grupo')),
          ),
          PopupMenuItem(
            value: () => _add(g),
            child: Text(tr('Agregar servidor')),
          ),
          if (index > 0)
            PopupMenuItem(
              value: () => widget.store.moveGroup(g.id, up: true),
              child: Text(tr('Mover arriba')),
            ),
          if (index < count - 1)
            PopupMenuItem(
              value: () => widget.store.moveGroup(g.id, up: false),
              child: Text(tr('Mover abajo')),
            ),
          PopupMenuItem(
            value: () => confirmRemoveGroup(context, widget.store, g),
            child: Text(tr('Borrar grupo')),
          ),
        ],
      );

  /// Cada grupo con sus servidores, y al final los que no tienen. Sin grupos,
  /// la lista sola.
  List<Widget> _sections() {
    final servers = widget.store.servers;
    final groups = widget.store.groups.value;
    if (groups.isEmpty) return [_rows(servers)];
    final loose = servers.where((s) => widget.store.groupOf(s.id) == null);
    return [
      for (final (i, g) in groups.indexed) ...[
        Section(
          g.name,
          first: i == 0,
          trailing: _groupMenu(g, i, groups.length),
        ),
        if (servers.any((s) => g.servers.contains(s.id)))
          _rows(servers.where((s) => g.servers.contains(s.id)))
        else
          Group(
            children: [
              LinkRow(
                title: tr('Todavía no tiene servidores'),
                detail: servers.isEmpty
                    ? tr('Toca para agregar uno.')
                    : tr('Toca para elegirlos.'),
                onTap: () => servers.isEmpty ? _add(g) : _editGroup(g),
              ),
            ],
          ),
      ],
      if (loose.isNotEmpty) ...[Section(tr('Sin grupo')), _rows(loose)],
    ];
  }

  Future<void> _open(ServerConfig server, {bool showAlerts = false}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServerPage(
          store: widget.store,
          server: server,
          createClient: widget.createClient,
          phone: widget.phone,
          lock: widget.lock,
          showAlerts: showAlerts,
        ),
      ),
    );
    if (mounted) setState(() => _refresh++);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.store, widget.store.groups]),
    builder: (context, _) {
      final servers = widget.store.servers;
      return BigPage(
        title: tr('Servidores'),
        leading: Padding(
          padding: const EdgeInsets.only(left: 4),
          // Comparte la barra con tres botones: con letra muy grande no cabría.
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: Text(
              'Mictlan',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontSize: 20),
            ),
          ),
        ),
        actions: [
          if (!_loading && !_failed) ...[
            RoundButton(
              icon: Ic.refreshCw,
              tooltip: tr('Actualizar'),
              onPressed: _reload,
            ),
            RoundButton.of(
              PopupMenuButton<VoidCallback>(
                tooltip: tr('Agregar'),
                icon: const Icon(Ic.plus, size: 20),
                onSelected: (f) => f(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: _add, child: Text(tr('Servidor'))),
                  PopupMenuItem(value: _editGroup, child: Text(tr('Grupo'))),
                ],
              ),
            ),
          ],
          RoundButton(
            icon: Ic.settings2,
            tooltip: tr('Ajustes'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    SettingsPage(lock: widget.lock, look: widget.look),
              ),
            ),
          ),
        ],
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _failed
            ? MessageView(
                icon: Ic.lock,
                text: tr('No se pudo leer el almacén seguro del teléfono.'),
                actionLabel: tr('Reintentar'),
                onAction: _load,
              )
            : servers.isEmpty && widget.store.groups.value.isEmpty
            ? MessageView(
                icon: Ic.server,
                text: tr(
                  'Agrega tu servidor con aaPanel o Tezcapanel para verlo y administrarlo desde aquí.',
                ),
                actionLabel: tr('Agregar servidor'),
                onAction: _add,
              )
            : RefreshIndicator(
                onRefresh: _reload,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: listPadding(context),
                  children: _sections(),
                ),
              ),
      );
    },
  );
}

class _ServerRow extends StatefulWidget {
  const _ServerRow({
    super.key,
    required this.server,
    required this.createClient,
    required this.onTap,
    required this.onRename,
    required this.onMove,
  });
  final ServerConfig server;
  final ClientFactory createClient;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onMove;

  @override
  State<_ServerRow> createState() => _ServerRowState();
}

class _ServerRowState extends State<_ServerRow> {
  late final PanelClient _client = widget.createClient(widget.server);
  late final Future<Metrics> _metrics = _client.metrics();

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Widget _icon(BuildContext context, AsyncSnapshot<Metrics> snap) {
    final colors = StatusColors.of(context);
    if (snap.hasError) {
      return snap.error is UntrustedCertificate
          ? StateIcon(Ic.shieldAlert, colors.warn, tr('Por verificar'))
          : StateIcon.of(context, false, tr('Sin conexión'));
    }
    final m = snap.data;
    if (m == null) {
      return const Padding(
        padding: EdgeInsets.all(2),
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final top = [
      m.cpuPercent,
      m.memPercent,
      for (final d in m.disks) d.percent,
    ].reduce(math.max);
    return top >= 90
        ? StateIcon(Ic.triangleAlert, colors.bad, tr('En línea, casi lleno'))
        : StateIcon.of(context, true, tr('En línea'));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Metrics>(
    future: _metrics,
    builder: (context, snap) => StateRow(
      icon: _icon(context, snap),
      over: '${widget.server.kind.label} · ${widget.server.place}',
      title: widget.server.name,
      trailing: PopupMenuButton<VoidCallback>(
        tooltip: tr('Acciones de {0}', [widget.server.name]),
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: widget.onRename,
            child: Text(tr('Cambiar nombre')),
          ),
          PopupMenuItem(
            value: widget.onMove,
            child: Text(tr('Mover a un grupo')),
          ),
        ],
        // Sin el margen del botón de siempre, que haría más alta la fila.
        child: SizedBox(
          width: 44,
          height: 40,
          child: Align(
            alignment: Alignment.centerRight,
            child: Icon(
              Ic.ellipsis,
              size: 20,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
      onTap: widget.onTap,
      children: [
        if (snap.hasError)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              describeError(snap.error!),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else ...[
          const SizedBox(height: 11),
          Row(
            children: [
              _Use('CPU', snap.data?.cpuPercent),
              const SizedBox(width: 16),
              _Use('RAM', snap.data?.memPercent),
              const SizedBox(width: 16),
              _Use(
                tr('Disco'),
                snap.hasData ? snap.data!.rootDisk?.percent ?? 0 : null,
              ),
            ],
          ),
        ],
      ],
    ),
  );
}

/// Un porcentaje en pequeño; vacío mientras llega, para que nada se mueva.
class _Use extends StatelessWidget {
  const _Use(this.label, this.percent);
  final String label;
  final double? percent;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 12);
    final p = percent;
    return Expanded(
      // Tres en una fila: con letra muy grande no cabrían los nombres.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (p != null)
                  Text(
                    '${p.round()} %',
                    style: small?.copyWith(
                      fontWeight: FontWeight.w600,
                      color:
                          StatusColors.of(context).levelOf(p) ??
                          Theme.of(context).colorScheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Meter(p ?? 0, label: label, height: 3),
          ],
        ),
      ),
    );
  }
}
