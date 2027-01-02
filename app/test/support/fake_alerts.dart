import 'package:mictlan/panels/alerts.dart';
import 'package:mictlan/panels/docker.dart';
import 'package:mictlan/panels/history.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/panels/server_logs.dart';
import 'package:mictlan/panels/traffic.dart';

AlertState alertState(
  List<ServerAlert> alerts, {
  AlertSettings settings = const AlertSettings(),
  AlertChannels channels = const {},
  AlertRules? rules,
}) => AlertState(
  alerts: alerts,
  settings: settings,
  channels: channels,
  rules: rules,
);

ServerAlert alert(
  int id, {
  AlertLevel level = AlertLevel.warning,
  AlertKind kind = AlertKind.attack,
  String? title,
  String body = 'Detalle',
  DateTime? time,
  String? ip,
  String? service,
  int? rule,
  String? cert,
}) => ServerAlert(
  id: id,
  time: time ?? DateTime(2026, 1, 2, 3, 4),
  kind: kind,
  level: level,
  title: title ?? 'Alerta $id',
  body: body,
  ip: ip,
  service: service,
  rule: rule,
  cert: cert,
);

/// Devuelve [replies] en orden (un AlertState, o algo que lanzar) y repite el
/// último. Guarda lo que se le manda en [calls].
class FakeAlerts implements AlertsClient {
  FakeAlerts(this.replies, {this.onEnd});
  final List<Object> replies;

  /// Se llama al entregar la última respuesta.
  final void Function()? onEnd;
  final calls = <Object>[];
  final fetches = <(int, Duration)>[];
  late AlertState state = replies.whereType<AlertState>().last;

  @override
  Future<AlertState> fetch({
    int after = 0,
    Duration wait = Duration.zero,
  }) async {
    fetches.add((after, wait));
    if (replies.length == 1) onEnd?.call();
    final r = replies.length == 1 ? replies.first : replies.removeAt(0);
    if (r is AlertState) return r;
    throw r;
  }

  @override
  Future<AlertState> saveSettings(AlertSettings s) async {
    calls.add(s.toJson());
    return state = alertState(
      state.alerts,
      settings: s,
      channels: state.channels,
    );
  }

  @override
  Future<AlertState> saveChannels(AlertChannels c) async {
    calls.add(c);
    return state = alertState(
      state.alerts,
      settings: state.settings,
      channels: c,
    );
  }

  @override
  Future<AlertState> test(String channel) async {
    calls.add('test $channel');
    return state;
  }

  @override
  Future<AlertState> saveRuleKeys({
    required String claude,
    required String cloudflare,
  }) async {
    calls.add('keys $claude $cloudflare');
    return state;
  }

  @override
  Future<AlertState> rule(int id, String action) async {
    calls.add('$action $id');
    return state;
  }

  /// Un History, o algo que lanzar.
  Object Function(HistoryRange)? onHistory;

  @override
  Future<History> history(HistoryRange range) async {
    calls.add('history ${range.name}');
    final r = onHistory!(range);
    if (r is History) return r;
    throw r;
  }

  DockerState containers = const DockerState(installed: false);

  /// Una lista de líneas, o algo que lanzar.
  Object logs = const <LogLine>[];

  @override
  Future<DockerState> docker() async => containers;

  @override
  Future<List<LogLine>> dockerLogs(String id) async {
    if (logs case final List<LogLine> l) return l;
    throw logs;
  }

  Map<String, SiteTech> techs = const {};

  @override
  Future<Map<String, SiteTech>> siteTechs() async => techs;

  List<PanelTask> taskList = const [];

  @override
  Future<List<PanelTask>> tasks() async => taskList;
  @override
  Future<List<LogLine>> taskLog(String id) => dockerLogs(id);
  @override
  Future<List<LogLine>> siteErrors(String site) => dockerLogs(site);

  /// Un SiteTraffic, o algo que lanzar.
  Object Function(HistoryRange)? onTraffic;

  @override
  Future<SiteTraffic> siteTraffic(String site, HistoryRange range) async {
    calls.add('traffic $site ${range.name}');
    final r = onTraffic!(range);
    if (r is SiteTraffic) return r;
    throw r;
  }

  Object Function(String ip)? onVisitor;

  @override
  Future<SiteTraffic> visitorTraffic(
    String site,
    String ip,
    HistoryRange range,
  ) async {
    calls.add('visitor $site $ip ${range.name}');
    final r = onVisitor!(ip);
    if (r is SiteTraffic) return r;
    throw r;
  }

  @override
  Future<DockerState> dockerControl(String id, DockerAction action) async {
    calls.add('docker ${action.name} $id');
    return containers;
  }

  /// Lo que contesta sobre los certificados; se repite el último.
  List<Object> ssl = [const <SiteCertificate>[]];

  @override
  Future<List<SiteCertificate>> certificates() async {
    final r = ssl.length == 1 ? ssl.first : ssl.removeAt(0);
    if (r is List<SiteCertificate>) return r;
    throw r;
  }

  @override
  Future<List<SiteCertificate>> renewCertificate(String site) {
    calls.add('renew $site');
    return certificates();
  }

  @override
  void close() {}
}
