import '../panels/alerts.dart';
import '../panels/docker.dart';
import '../panels/history.dart';
import '../panels/models.dart';
import '../panels/panel_client.dart';
import '../panels/server_logs.dart';
import '../panels/traffic.dart';

/// Comprueba quién pide un cambio, o lanza si no es el dueño del teléfono.
typedef Verify = Future<T> Function<T>(Future<T> Function() change);

/// Panel que pide Face ID o huella antes de cada cambio. Consultar no lo pide.
class GuardedPanel implements PanelClient {
  GuardedPanel(this._panel, this._verify);
  final PanelClient _panel;
  final Verify _verify;

  @override
  bool get canToggleSites => _panel.canToggleSites;
  @override
  bool get canReboot => _panel.canReboot;
  @override
  String get blockEffect => _panel.blockEffect;
  @override
  Future<Metrics> metrics() => _panel.metrics();
  @override
  Future<List<PanelService>> services() => _panel.services();
  @override
  Future<List<Site>> sites() => _panel.sites();
  @override
  Future<List<PanelDatabase>> databases() => _panel.databases();
  @override
  void close() => _panel.close();

  @override
  Future<void> controlService(PanelService service, ServiceAction action) =>
      _verify(() => _panel.controlService(service, action));
  @override
  Future<void> setSiteActive(Site site, bool active) =>
      _verify(() => _panel.setSiteActive(site, active));
  @override
  Future<void> backupDatabase(PanelDatabase db) =>
      _verify(() => _panel.backupDatabase(db));
  @override
  Future<void> reboot() => _verify(_panel.reboot);
  @override
  Future<void> blockIp(String ip) => _verify(() => _panel.blockIp(ip));
}

/// Lo mismo para lo que atiende Mictlan en el servidor.
class GuardedAlerts implements AlertsClient {
  GuardedAlerts(this._alerts, this._verify);
  final AlertsClient _alerts;
  final Verify _verify;

  @override
  Future<AlertState> fetch({int after = 0, Duration wait = Duration.zero}) =>
      _alerts.fetch(after: after, wait: wait);
  @override
  Future<History> history(HistoryRange range) => _alerts.history(range);
  @override
  Future<DockerState> docker() => _alerts.docker();
  @override
  Future<List<LogLine>> dockerLogs(String id) => _alerts.dockerLogs(id);
  @override
  Future<List<PanelTask>> tasks() => _alerts.tasks();
  @override
  Future<List<LogLine>> taskLog(String id) => _alerts.taskLog(id);
  @override
  Future<List<LogLine>> siteErrors(String site) => _alerts.siteErrors(site);
  @override
  Future<Map<String, SiteTech>> siteTechs() => _alerts.siteTechs();
  @override
  Future<SiteTraffic> siteTraffic(String site, HistoryRange range) =>
      _alerts.siteTraffic(site, range);
  @override
  Future<SiteTraffic> visitorTraffic(
    String site,
    String ip,
    HistoryRange range,
  ) => _alerts.visitorTraffic(site, ip, range);
  @override
  Future<List<SiteCertificate>> certificates() => _alerts.certificates();

  /// No cambia nada: manda un aviso de prueba a los canales ya guardados.
  @override
  Future<AlertState> test(String channel) => _alerts.test(channel);
  @override
  void close() => _alerts.close();

  @override
  Future<AlertState> saveSettings(AlertSettings s) =>
      _verify(() => _alerts.saveSettings(s));
  @override
  Future<AlertState> saveChannels(AlertChannels c) =>
      _verify(() => _alerts.saveChannels(c));
  @override
  Future<AlertState> saveRuleKeys({
    required String claude,
    required String cloudflare,
  }) => _verify(
    () => _alerts.saveRuleKeys(claude: claude, cloudflare: cloudflare),
  );
  @override
  Future<AlertState> rule(int id, String action) =>
      _verify(() => _alerts.rule(id, action));
  @override
  Future<DockerState> dockerControl(String id, DockerAction action) =>
      _verify(() => _alerts.dockerControl(id, action));
  @override
  Future<List<SiteCertificate>> renewCertificate(String site) =>
      _verify(() => _alerts.renewCertificate(site));
}
