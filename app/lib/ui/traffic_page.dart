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
import 'theme.dart';
import 'widgets.dart';

/// Armazón de las dos pantallas de tráfico: la de un sitio y la de una IP.
class _TrafficView extends StatefulWidget {
  const _TrafficView({
    required this.title,
    required this.load,
    required this.empty,
    required this.content,
    this.over,
    this.actions = const [],
    this.range = HistoryRange.day,
    this.bytes = true,
  });
  final String title;
  final String? over;
  final List<Widget> actions;
  final HistoryRange range;
  final Future<SiteTraffic> Function(HistoryRange) load;

  /// Qué decir si no hubo solicitudes.
  final String Function(HistoryRange) empty;

  /// Lo que va arriba y abajo de las gráficas.
  final (List<Widget>, List<Widget>) Function(SiteTraffic, HistoryRange)
  content;

  /// Si lleva también la gráfica de datos enviados.
  final bool bytes;

  @override
  State<_TrafficView> createState() => _TrafficViewState();
}

class _TrafficViewState extends State<_TrafficView> {
  late HistoryRange _range = widget.range;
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
      final data = await widget.load(range);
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

  List<Widget> _content(SiteTraffic d) {
    final (above, below) = widget.content(d, _shown!);
    return [
      ...above,
      _chart(
        d,
        tr('Solicitudes'),
        d.requests,
        (p) => p.requests,
        ChartColors.first(context),
        format: formatCount,
        top: niceCount,
      ),
      if (widget.bytes) ...[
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
      ],
      ...below,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return BigPage(
      title: widget.title,
      over: widget.over,
      actions: widget.actions,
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
                            text: widget.empty(_shown!),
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

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

String _moment(DateTime t) => '${formatDay(t)}, ${_clock(t)}';

/// Cuántas solicitudes recibe un sitio y desde qué direcciones.
class TrafficPage extends StatelessWidget {
  const TrafficPage({super.key, required this.client, required this.site});
  final AlertsClient client;
  final String site;

  /// Las que caben sin esconder lo de abajo.
  static const _few = 10;

  @override
  Widget build(BuildContext context) => _TrafficView(
    title: tr('Tráfico'),
    over: site,
    load: (range) => client.siteTraffic(site, range),
    empty: (range) => tr('Nadie visitó este sitio en {0}.', [range.detail]),
    content: (d, range) => (const [], _below(context, d, range)),
  );

  List<Widget> _below(BuildContext context, SiteTraffic d, HistoryRange range) {
    void push(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));
    void open(Visitor v) =>
        push(VisitorPage(client: client, site: site, ip: v.ip, range: range));
    Widget row(Visitor v) => _VisitorRow(v, d, range, () => open(v));
    final hidden = (d.hidden * 100 / d.requests).round();
    final hint = d.distinct > d.ips.length
        ? tr(
            'Las {0} que más solicitudes hicieron. Toca una para ver qué hizo.',
            [d.ips.length],
          )
        : tr('Toca una para ver qué hizo.');
    void all() => d.ips.length == 1
        ? open(d.ips.single)
        : push(
            BigPage(
              title: tr('IPs distintas'),
              over: site,
              body: ListView.builder(
                padding: listPadding(context),
                itemCount: d.ips.length + 1,
                itemBuilder: (_, i) => i == 0
                    ? _Note(hint)
                    : GroupItem(
                        first: i == 1,
                        last: i == d.ips.length,
                        child: row(d.ips[i - 1]),
                      ),
              ),
            ),
          );
    return [
      Section(tr('De dónde vienen')),
      if (hidden >= 10)
        _Note(
          tr(
            '{0} % de las solicitudes llegaron por Cloudflare u otro intermediario, y el registro guarda su IP, no la de quien visita.',
            [hidden],
          ),
        ),
      Group(
        children: [
          ListTile(
            minTileHeight: 52,
            contentPadding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
            title: Text(tr('IPs distintas')),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${formatCount(d.distinct)}'
                  '${d.distinct >= SiteTraffic.maxDistinct ? '+' : ''}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(width: 6),
                const Chevron(),
              ],
            ),
            onTap: all,
          ),
          for (final v in d.ips.take(_few)) row(v),
          if (d.ips.length > _few) LinkRow(title: tr('Ver más'), onTap: all),
        ],
      ),
      const SizedBox(height: 14),
      _Note(
        tr(
          'Cuenta lo que el sitio anota en su registro de visitas. aaPanel normalmente no anota imágenes, estilos ni scripts.',
        ),
      ),
    ];
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}

class _VisitorRow extends StatelessWidget {
  const _VisitorRow(this.visitor, this.traffic, this.range, this.onTap);
  final Visitor visitor;
  final SiteTraffic traffic;
  final HistoryRange range;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final v = visitor;
    final share = (v.requests * 100 / traffic.requests).round();
    final via = switch (v.via) {
      Via.cloudflare => tr('Cloudflare, no un visitante'),
      Via.local => tr('Este servidor o su red'),
      null => null,
    };
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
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
                        range == HistoryRange.hour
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
            const SizedBox(width: 6),
            const Chevron(),
          ],
        ),
      ),
    );
  }
}

/// Qué hizo una dirección en un sitio y de qué red viene.
class VisitorPage extends StatelessWidget {
  const VisitorPage({
    super.key,
    required this.client,
    required this.site,
    required this.ip,
    required this.range,
  });
  final AlertsClient client;
  final String site;
  final String ip;
  final HistoryRange range;

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: ip));
    messenger.showSnackBar(SnackBar(content: Text(tr('{0} copiada.', [ip]))));
  }

  @override
  Widget build(BuildContext context) => _TrafficView(
    title: ip,
    over: site,
    range: range,
    bytes: false,
    actions: [
      RoundButton(
        icon: Ic.copy,
        tooltip: tr('Copiar IP'),
        onPressed: () => _copy(context),
      ),
    ],
    load: (range) => client.visitorTraffic(site, ip, range),
    empty: (range) => tr('Esta IP no entró en {0}.', [range.detail]),
    content: (d, _) => _content(context, d, d.detail!),
  );

  (List<Widget>, List<Widget>) _content(
    BuildContext context,
    SiteTraffic d,
    VisitorDetail v,
  ) {
    final colors = StatusColors.of(context);
    final soft = Theme.of(context).textTheme.bodySmall;
    final owner = [
      if (v.net.isNotEmpty) _Fact(tr('Red'), v.net),
      if (v.country.isNotEmpty) _Fact(tr('País de la red'), v.country),
      if (v.host.isNotEmpty) _Fact(tr('Nombre'), v.host),
    ];
    return (
      [
        Section(tr('De quién es'), first: true),
        if (owner.isNotEmpty) ...[
          Group(children: owner),
          const SizedBox(height: 10),
        ],
        if (v.via == Via.cloudflare)
          _Note(
            tr(
              'Es una IP de Cloudflare: detrás puede haber muchas personas, y el registro no dice cuáles.',
            ),
          )
        else if (v.via == Via.local)
          _Note(
            tr(
              'Es este servidor o un equipo de su red: por ejemplo, un túnel o una tarea que visita el sitio.',
            ),
          )
        else if (v.country.isNotEmpty)
          _Note(
            tr(
              'El país es donde está registrada la red, no donde está quien visita.',
            ),
          )
        else if (owner.isEmpty)
          _Note(tr('El DNS público no dice de quién es esta IP.')),
        Section(tr('En este tiempo')),
      ],
      [
        const SizedBox(height: 12),
        Group(
          children: [
            _Fact(tr('Primera vez'), _moment(v.first)),
            _Fact(tr('Última vez'), _moment(v.last)),
            _Fact(tr('Datos enviados'), formatBytes(d.bytes.toDouble())),
          ],
        ),
        Section(tr('Respuestas')),
        Group(
          children: [
            for (final (i, label) in [
              tr('Correctas (2xx)'),
              tr('Redirecciones (3xx)'),
              tr('Negadas o no encontradas (4xx)'),
              tr('Fallas del servidor (5xx)'),
            ].indexed)
              if (v.status[i] > 0) _Fact(label, formatCount(v.status[i])),
          ],
        ),
        Section(tr('Lo que más pidió')),
        Group(
          children: [
            for (final (path, n) in v.pages)
              _Counted(
                path.isEmpty ? tr('Petición que no es web') : path,
                formatCount(n),
              ),
          ],
        ),
        if (v.agents.isNotEmpty) ...[
          Section(tr('Con qué entró')),
          _Note(tr('Lo dice quien visita, así que puede ser falso.')),
          Group(
            children: [
              for (final (agent, n) in v.agents)
                _Counted(agent, formatCount(n), style: soft),
            ],
          ),
        ],
        Section(tr('Últimas solicitudes')),
        Group(
          children: [
            for (final r in v.recent)
              _Counted(
                r.path.isEmpty
                    ? tr('Petición que no es web')
                    : '${r.method} ${r.path}',
                '${r.status}',
                color: r.status >= 500
                    ? colors.bad
                    : r.status >= 400
                    ? colors.warn
                    : null,
                over: _moment(r.time),
              ),
          ],
        ),
      ],
    );
  }
}

/// Un dato con su nombre a la izquierda.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * .6,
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
    );
  }
}

/// Un texto que puede ser largo, con un número a la derecha.
class _Counted extends StatelessWidget {
  const _Counted(this.label, this.value, {this.style, this.over, this.color});
  final String label;
  final String value;
  final String? over;
  final TextStyle? style;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (over != null) Text(over!, style: text.bodySmall),
                Text(
                  label,
                  style: style ?? text.bodyMedium,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Text(
            value,
            style: text.titleSmall?.copyWith(
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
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
