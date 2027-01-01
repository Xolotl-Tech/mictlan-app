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

  Future<void> _edit([ServerConfig? server]) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ServerFormPage(
        store: widget.store,
        createClient: widget.createClient,
        server: server,
      ),
    ),
  );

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
    listenable: widget.store,
    builder: (context, _) {
      final servers = widget.store.servers;
      return BigPage(
        title: tr('Servidores'),
        leading: Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            'Mictlan',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontSize: 20),
          ),
        ),
        actions: [
          if (!_loading && !_failed && servers.isNotEmpty)
            RoundButton(
              icon: Ic.plus,
              tooltip: tr('Agregar servidor'),
              onPressed: _edit,
            ),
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
            : servers.isEmpty
            ? MessageView(
                icon: Ic.server,
                text: tr(
                  'Agrega tu servidor con aaPanel o Tezcapanel para verlo y administrarlo desde aquí.',
                ),
                actionLabel: tr('Agregar servidor'),
                onAction: _edit,
              )
            : RefreshIndicator(
                onRefresh: () async => setState(() => _refresh++),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: listPadding(context),
                  children: [
                    Group(
                      inset: stateInset,
                      children: [
                        for (final s in servers)
                          _ServerRow(
                            key: ValueKey((s, _refresh)),
                            server: s,
                            createClient: widget.createClient,
                            onTap: () => _open(s),
                          ),
                      ],
                    ),
                  ],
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
  });
  final ServerConfig server;
  final ClientFactory createClient;
  final VoidCallback onTap;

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
      trailing: const Chevron(),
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
