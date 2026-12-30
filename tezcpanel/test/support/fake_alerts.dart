import 'package:tezcpanel/panels/alerts.dart';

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

  @override
  void close() {}
}
