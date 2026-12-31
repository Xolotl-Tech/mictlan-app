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
import 'widgets.dart';
import '../l10n.dart';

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
      return Scaffold(
        appBar: AppBar(
          title: Text(tr('Servidores')),
          actions: [
            IconButton(
              tooltip: tr('Ajustes'),
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      SettingsPage(lock: widget.lock, look: widget.look),
                ),
              ),
            ),
          ],
        ),
        floatingActionButton: _loading || _failed || servers.isEmpty
            ? null
            : FloatingActionButton.extended(
                onPressed: _edit,
                icon: const Icon(Icons.add),
                label: Text(tr('Agregar')),
              ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _failed
            ? MessageView(
                icon: Icons.lock_outline,
                text: tr('No se pudo leer el almacén seguro del teléfono.'),
                actionLabel: tr('Reintentar'),
                onAction: _load,
              )
            : servers.isEmpty
            ? MessageView(
                icon: Icons.dns_outlined,
                text: tr(
                  'Agrega tu servidor con aaPanel o Tezcapanel para verlo y administrarlo desde aquí.',
                ),
                actionLabel: tr('Agregar servidor'),
                onAction: _edit,
              )
            : RefreshIndicator(
                onRefresh: () async => setState(() => _refresh++),
                child: ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  itemCount: servers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => _ServerCard(
                    key: ValueKey((servers[i], _refresh)),
                    server: servers[i],
                    createClient: widget.createClient,
                    onTap: () => _open(servers[i]),
                  ),
                ),
              ),
      );
    },
  );
}

class _ServerCard extends StatefulWidget {
  const _ServerCard({
    super.key,
    required this.server,
    required this.createClient,
    required this.onTap,
  });
  final ServerConfig server;
  final ClientFactory createClient;
  final VoidCallback onTap;

  @override
  State<_ServerCard> createState() => _ServerCardState();
}

class _ServerCardState extends State<_ServerCard> {
  late final PanelClient _client = widget.createClient(widget.server);
  late final Future<Metrics> _metrics = _client.metrics();

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FutureBuilder<Metrics>(
            future: _metrics,
            builder: (context, snap) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.server.name,
                        style: theme.textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (snap.hasData)
                      StatusLabel(ok: true, text: tr('En línea')),
                    if (snap.hasError)
                      StatusLabel(
                        ok: false,
                        text: snap.error is UntrustedCertificate
                            ? tr('Por verificar')
                            : tr('Sin conexión'),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${widget.server.kind.label} · ${widget.server.place}',
                  style: muted,
                ),
                const SizedBox(height: 16),
                if (snap.hasError)
                  Text(describeError(snap.error!))
                else if (snap.data case final m?)
                  Row(
                    children: [
                      Expanded(
                        child: UsageBar(label: 'CPU', percent: m.cpuPercent),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: UsageBar(label: 'RAM', percent: m.memPercent),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: UsageBar(
                          label: tr('Disco'),
                          percent: m.rootDisk?.percent ?? 0,
                        ),
                      ),
                    ],
                  )
                else
                  const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
