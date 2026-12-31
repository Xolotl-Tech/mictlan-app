import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../panels/alerts.dart';
import '../panels/history.dart';
import 'line_chart.dart';
import 'widgets.dart';

/// Gráficas de lo que ha usado el servidor. Las guarda Mictlan en él.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, required this.client});
  final AlertsClient client;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  HistoryRange _range = HistoryRange.day;
  History? _data;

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
      final data = await widget.client.history(range);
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
    _ => '${t.day}/${t.month}',
  };

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  static String _percent(double v) => '${v.round()} %';

  static String speed(double bytes) {
    var v = bytes / 1024;
    var unit = 'KB/s';
    if (v >= 1000) (v, unit) = (v / 1024, 'MB/s');
    if (v >= 1000) (v, unit) = (v / 1024, 'GB/s');
    return '${v < 10 && v != v.roundToDouble() ? v.toStringAsFixed(1) : v.round()} $unit';
  }

  Widget _chart(
    String title,
    History h,
    List<(String, double Function(HistoryPoint))> values, {
    String Function(double) format = _percent,
    double? top,
    bool latest = false,
    String? Function(HistoryPoint)? extra,
  }) {
    final colors = [ChartColors.first(context), ChartColors.second(context)];
    final series = [
      for (final (i, (name, of)) in values.indexed)
        ChartSeries(name, [for (final p in h.points) of(p)], colors[i]),
    ];
    final i = _selected;
    final p = i == null ? null : h.points[i];
    double average(List<double> v) =>
        v.reduce((a, b) => a + b) / math.max(v.length, 1);
    final averages = [for (final s in series) average(s.values)];
    final theme = Theme.of(context);
    final when = p == null
        ? latest
              ? 'Última medición'
              : 'Promedio de ${_shown!.detail}'
        : '${p.time.day}/${p.time.month}, ${_clock(p.time)}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Wrap(
              spacing: 20,
              children: [
                for (final (n, s) in series.indexed)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (series.length > 1) ...[
                        Container(width: 12, height: 2, color: s.color),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        format(
                          i != null
                              ? s.values[i]
                              : latest
                              ? s.values.last
                              : averages[n],
                        ),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (series.length > 1) ...[
                        const SizedBox(width: 6),
                        Text(s.name, style: theme.textTheme.bodySmall),
                      ],
                    ],
                  ),
              ],
            ),
            Text(
              [when, if (p != null) ?extra?.call(p)].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            LineChart(
              times: [for (final p in h.points) p.time],
              series: series,
              start: h.start,
              end: h.end,
              step: h.step,
              top:
                  top ??
                  niceTop(
                    [for (final s in series) s.values.reduce(math.max)]
                        .reduce(math.max),
                  ),
              formatY: format,
              formatTime: _axisTime,
              selected: i,
              onSelect: (i) => setState(() => _selected = i),
              semanticLabel: [
                '$title, ${_shown!.detail}',
                for (final (n, s) in series.indexed)
                  '${series.length > 1 ? '${s.name}: ' : ''}promedio '
                      '${format(averages[n])}, máximo '
                      '${format(s.values.reduce(math.max))}',
              ].join('. '),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('Gráficas')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<HistoryRange>(
                showSelectedIcon: false,
                segments: [
                  for (final r in HistoryRange.values)
                    ButtonSegment(value: r, label: Text(r.label)),
                ],
                selected: {_range},
                onSelectionChanged: (s) => _pick(s.first),
              ),
            ),
          ),
          Expanded(
            child: h == null || _error != null
                ? _error == null
                      ? const Center(child: CircularProgressIndicator())
                      : MessageView(
                          icon: Icons.show_chart,
                          text: describeError(_error!),
                          actionLabel: 'Reintentar',
                          onAction: _load,
                        )
                : h.points.length < 2
                ? MessageView(
                    icon: Icons.show_chart,
                    text:
                        'Todavía no hay historial. Mictlan empezó a guardarlo '
                        'hace un momento: vuelve en unos minutos.',
                    actionLabel: 'Actualizar',
                    onAction: _load,
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: AnimatedOpacity(
                      opacity: _shown == _range ? 1 : .5,
                      duration: const Duration(milliseconds: 150),
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: listPadding,
                        children: [
                          _chart(
                            'CPU',
                            h,
                            [('CPU', (p) => p.cpu)],
                            top: 100,
                            extra: (p) => 'pico ${_percent(p.peak)}',
                          ),
                          const SizedBox(height: 12),
                          _chart('Memoria', h, [
                            ('Memoria', (p) => p.memory),
                          ], top: 100),
                          const SizedBox(height: 12),
                          _chart(
                            'Disco',
                            h,
                            [('Disco', (p) => p.disk)],
                            top: 100,
                            latest: true,
                          ),
                          const SizedBox(height: 12),
                          _chart('Red', h, [
                            ('Bajada', (p) => p.down),
                            ('Subida', (p) => p.up),
                          ], format: speed),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              'Toca una gráfica para ver ese momento en todas.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
