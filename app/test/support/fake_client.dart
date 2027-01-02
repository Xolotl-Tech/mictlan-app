import 'package:mictlan/panels/models.dart';
import 'package:mictlan/panels/panel_client.dart';

/// Panel en memoria para probar la interfaz sin red.
class FakeClient implements PanelClient {
  FakeClient(this.config, {this.onMetrics});
  final ServerConfig config;

  /// Permite contar llamadas o lanzar errores.
  final void Function(ServerConfig)? onMetrics;
  final calls = <String>[];
  bool nginxRunning = true;

  bool get _aa => config.kind == PanelKind.aapanel;
  @override
  bool get canToggleSites => _aa;
  @override
  bool get canReboot => _aa;
  @override
  void close() {}

  @override
  Future<Metrics> metrics() async {
    onMetrics?.call(config);
    const gb = 1024.0 * 1024 * 1024;
    return Metrics(
      hostname: _aa ? 'web-01' : 'tezca-01',
      os: 'Ubuntu 24.04',
      uptime: '12 días',
      cpuPercent: _aa ? 23 : 8,
      cpuCores: 4,
      memUsedBytes: (_aa ? 6.3 : 1.4) * gb,
      memTotalBytes: (_aa ? 8 : 4) * gb,
      disks: [
        DiskUsage(
          path: '/',
          percent: _aa ? 92 : 41,
          used: _aa ? '90.4 GB' : '20.5 GB',
          total: _aa ? '98.3 GB' : '50.0 GB',
        ),
      ],
      load: _aa ? const [0.52, 0.41, 0.38] : null,
      upKBps: _aa ? 84 : null,
      downKBps: _aa ? 1310 : null,
    );
  }

  @override
  Future<List<PanelService>> services() async => [
    PanelService(
      id: 'nginx',
      label: 'Nginx',
      running: nginxRunning,
      version: '1.26',
    ),
    const PanelService(id: 'mysql', label: 'MySQL', running: true),
    const PanelService(id: 'php-fpm-82', label: 'PHP 8.2', running: true),
    const PanelService(id: 'redis', label: 'Redis', running: false),
  ];

  @override
  Future<void> controlService(PanelService s, ServiceAction a) async {
    calls.add('${a.verb} ${s.id}');
    if (s.id == 'nginx') nginxRunning = a != ServiceAction.stop;
  }

  @override
  Future<List<Site>> sites() async => const [
    Site(
      id: '1',
      name: 'tienda.ejemplo.com',
      path: '/www/wwwroot/tienda.ejemplo.com',
      active: true,
      runtime: 'PHP 8.2',
      detail: 'SSL',
    ),
    Site(
      id: '2',
      name: 'blog.ejemplo.com',
      path: '/www/wwwroot/blog.ejemplo.com',
      active: false,
      tech: SiteTech.static,
      detail: 'Sin SSL',
    ),
    Site(
      id: '3',
      name: 'api',
      path: '/www/wwwroot/api',
      active: true,
      tech: SiteTech.node,
      runtime: 'Node v22.11.0',
      detail: 'Sin SSL',
      project: true,
    ),
  ];

  @override
  Future<void> setSiteActive(Site s, bool active) async =>
      calls.add('site ${s.id} $active');

  @override
  Future<List<PanelDatabase>> databases() async => const [
    PanelDatabase(
      id: '1',
      name: 'tienda',
      user: 'tienda_app',
      detail: '3 copias',
    ),
  ];

  @override
  Future<void> backupDatabase(PanelDatabase d) async =>
      calls.add('backup ${d.id}');

  @override
  Future<void> reboot() async => calls.add('reboot');

  @override
  String get blockEffect => 'Quedará bloqueada.';

  @override
  Future<void> blockIp(String ip) async => calls.add('block $ip');
}
