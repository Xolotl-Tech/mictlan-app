import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n.dart';
import '../panels/alerts.dart';
import '../panels/history.dart';
import '../panels/tezcapanel_client.dart' show formatBytes;
import '../panels/traffic.dart';
import 'history_page.dart';
import 'icons.dart';
import 'line_chart.dart';
import 'parts.dart';
import 'widgets.dart';

/// Cuántas solicitudes recibe un sitio y desde qué direcciones.
class TrafficPage extends StatefulWidget {
  const TrafficPage({super.key, required this.client, required this.site});
  final AlertsClient client;
  final String site;

  @override
  State<TrafficPage> createState() => _TrafficPageState();
}

class _TrafficPageState extends State<TrafficPage> {
  HistoryRange _range = HistoryRange.day;
  SiteTraffic? _data;

  /// De qué rango es [_data]: mientras llega otro se sigue viendo, atenuado.
  HistoryRange? _shown;
  Object? _error;
  int? _selected;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    final range = _range;
    setState(() => _error = null);
    try {
      final data = await widget.client.siteTraffic(widget.site, range);
      if (!mounted || request != _request) return;
      setState(() {
        _data = data;
        _shown = range;
        _selected = null;
      });
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = e);
    }
  }

  void _pick(HistoryRange range) {
    if (range == _range) return;
    _range = range;
    _load();
  }

  Future<void> _copy(String ip) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: ip));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('{0} copiada.', [ip]))));
  }

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  static String _moment(DateTime t) => '${formatDay(t)}, ${_clock(t)}';

  String _axisTime(DateTime t) => switch (_shown!) {
    HistoryRange.hour || HistoryRange.day => _clock(t),
    _ => formatDay(t),
  };

  Widget _chart(
    SiteTraffic d,
    String title,
    int total,
    int Function(TrafficPoint) of,
    Color color, {
    required String Function(num) format,
    required double Function(double) top,
  }) {
    final text = Theme.of(context).textTheme;
    final values = [for (final p in d.points) of(p).toDouble()];
    final most = values.reduce(math.max);
    final i = _selected;
    final String when;
    if (i == null) {
      when = d.partial
          ? tr('Total desde el {0}', [_moment(d.from!)])
          : tr('Total de {0}', [_shown!.detail]);
    } else {
      final t = d.points[i].time;
      final end = t.add(d.step);
      when = tr('{0} a {1}', [
        _moment(t),
        end.day == t.day ? _clock(end) : _moment(end),
      ]);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: text.titleSmall),
            const SizedBox(height: 4),
            Text(
              format(i == null ? total : values[i]),
              style: text.titleLarge?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(when, style: text.bodySmall),
            const SizedBox(height: 12),
            LineChart(
              times: [for (final p in d.points) p.time],
              series: [ChartSeries(title, values, color)],
              start: d.start,
              end: d.end,
              step: d.step,
              top: top(most),
              formatY: format,
              formatTime: _axisTime,
              selected: i,
              onSelect: (i) => setState(() => _selected = i),
              semanticLabel: tr('{0}: {1}, máximo {2}', [
                '$title, ${_shown!.detail}',
                format(total),
                format(most),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _visitor(SiteTraffic d, Visitor v) {
    final text = Theme.of(context).textTheme;
    final share = (v.requests * 100 / d.requests).round();
    final via = switch (v.via) {
      Via.cloudflare => tr('Cloudflare, no un visitante'),
      Via.local => tr('Este servidor o su red'),
      null => null,
    };
    return InkWell(
      onTap: () => _copy(v.ip),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(v.ip, style: text.titleSmall),
                  if (via != null) Text(via, style: text.bodySmall),
                  Text(
                    [
                      share < 1
                          ? tr('menos de 1 % de las solicitudes')
                          : tr('{0} % de las solicitudes', [share]),
                      tr('última: {0}', [
                        _shown == HistoryRange.hour
                            ? _clock(v.last)
                            : _moment(v.last),
                      ]),
                    ].join(' · '),
                    style: text.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              formatCount(v.requests),
              style: text.titleSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _note(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
    child: Text(s, style: Theme.of(context).textTheme.bodySmall),
  );

  List<Widget> _content(SiteTraffic d) {
    final hidden = (d.hidden * 100 / d.requests).round();
    return [
      _chart(
        d,
        tr('Solicitudes'),
        d.requests,
        (p) => p.requests,
        ChartColors.first(context),
        format: formatCount,
        top: niceCount,
      ),
      const SizedBox(height: 12),
      _chart(
        d,
        tr('Datos enviados'),
        d.bytes,
        (p) => p.bytes,
        ChartColors.second(context),
        format: (v) => formatBytes(v.toDouble()),
        top: niceTop,
      ),
      Section(tr('De dónde vienen')),
      Group(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Expanded(child: Text(tr('IPs distintas'))),
                Text(
                  '${formatCount(d.distinct)}'
                  '${d.distinct >= SiteTraffic.maxDistinct ? '+' : ''}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (hidden >= 10)
        _note(
          tr(
            '{0} % de las solicitudes llegaron por Cloudflare u otro intermediario, y el registro guarda su IP, no la de quien visita.',
            [hidden],
          ),
        ),
      _note(
        d.distinct > d.ips.length
            ? tr(
                'Las {0} que más solicitudes hicieron. Toca una para copiarla.',
                [d.ips.length],
              )
            : tr('Toca una para copiarla.'),
      ),
      Group(children: [for (final v in d.ips) _visitor(d, v)]),
      const SizedBox(height: 14),
      _note(
        tr(
          'Cuenta lo que el sitio anota en su registro de visitas. aaPanel normalmente no anota imágenes, estilos ni scripts.',
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return BigPage(
      title: tr('Tráfico'),
      over: widget.site,
      body: Column(
        children: [
          RangePicker(_range, _pick),
          Expanded(
            child: d == null || _error != null
                ? _error == null
                      ? const Center(child: CircularProgressIndicator())
                      : MessageView(
                          icon: Ic.chartLine,
                          text: describeError(_error!),
                          actionLabel: tr('Reintentar'),
                          onAction: _load,
                        )
                : AnimatedOpacity(
                    opacity: _shown == _range ? 1 : .5,
                    duration: const Duration(milliseconds: 150),
                    child: d.requests == 0
                        ? MessageView(
                            icon: Ic.chartLine,
                            text: tr('Nadie visitó este sitio en {0}.', [
                              _shown!.detail,
                            ]),
                            actionLabel: tr('Actualizar'),
                            onAction: _load,
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: listPadding(context),
                              children: _content(d),
                            ),
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 1284 como «1 284».
String formatCount(num n) => n.round().toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+$)'),
  (_) => '\u00a0',
);

/// El siguiente número redondo y par, para que la mitad del eje sea entera.
double niceCount(double max) {
  var unit = 1.0;
  while (true) {
    for (final n in [2, 4, 10]) {
      if (max <= n * unit) return n * unit;
    }
    unit *= 10;
  }
}
