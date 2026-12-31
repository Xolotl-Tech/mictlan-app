import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Una serie: valores en el mismo orden que [LineChart.times].
class ChartSeries {
  const ChartSeries(this.name, this.values, this.color);
  final String name;
  final List<double> values;
  final Color color;
}

/// Azul y naranja: se distinguen también con daltonismo, en claro y oscuro.
class ChartColors {
  static Color first(BuildContext c) =>
      _dark(c) ? const Color(0xFF338CED) : const Color(0xFF257DE0);
  static Color second(BuildContext c) =>
      _dark(c) ? const Color(0xFFE76624) : const Color(0xFFF47230);
  static bool _dark(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark;
}

/// Líneas en el tiempo. Donde faltan datos la línea se corta. Al tocar o
/// deslizar avisa del punto más cercano con [onSelect].
class LineChart extends StatelessWidget {
  const LineChart({
    super.key,
    required this.times,
    required this.series,
    required this.start,
    required this.end,
    required this.step,
    required this.top,
    required this.formatY,
    required this.formatTime,
    required this.selected,
    required this.onSelect,
    required this.semanticLabel,
  });

  final List<DateTime> times;
  final List<ChartSeries> series;
  final DateTime start;
  final DateTime end;
  final Duration step;
  final double top;
  final String Function(double) formatY;
  final String Function(DateTime) formatTime;
  final int? selected;
  final ValueChanged<int?> onSelect;
  final String semanticLabel;

  void _touch(double x, double width) {
    if (times.isEmpty) return;
    final at = start.add(end.difference(start) * (x / width).clamp(0, 1));
    var best = 0;
    for (var i = 1; i < times.length; i++) {
      if (times[i].difference(at).abs() < times[best].difference(at).abs()) {
        best = i;
      }
    }
    onSelect(best);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: semanticLabel,
      image: true,
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _touch(d.localPosition.dx, box.maxWidth),
          onHorizontalDragUpdate: (d) =>
              _touch(d.localPosition.dx, box.maxWidth),
          child: CustomPaint(
            size: Size(box.maxWidth, 132),
            painter: _Painter(
              this,
              ink: theme.colorScheme.onSurfaceVariant,
              grid: theme.colorScheme.outlineVariant,
              surface: theme.colorScheme.surfaceContainerLow,
              text: theme.textTheme.labelSmall!,
              scale: MediaQuery.textScalerOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _Painter extends CustomPainter {
  _Painter(
    this.chart, {
    required this.ink,
    required this.grid,
    required this.surface,
    required this.text,
    required this.scale,
  });
  final LineChart chart;
  final Color ink;
  final Color grid;
  final Color surface;
  final TextStyle text;
  final TextScaler scale;

  @override
  void paint(Canvas canvas, Size size) {
    TextPainter label(String s) => TextPainter(
      text: TextSpan(
        text: s,
        style: text.copyWith(color: ink),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scale.clamp(maxScaleFactor: 1.4),
    )..layout();

    final sample = label('0');
    final plot = Rect.fromLTRB(
      0,
      sample.height + 2,
      size.width,
      size.height - sample.height - 6,
    );
    final span = chart.end.difference(chart.start).inSeconds;
    double x(DateTime t) =>
        plot.left +
        plot.width * (t.difference(chart.start).inSeconds / span).clamp(0, 1);
    double y(double v) =>
        plot.bottom - plot.height * (v / chart.top).clamp(0, 1);

    final hair = Paint()
      ..color = grid.withValues(alpha: .6)
      ..strokeWidth = 1;
    for (final f in [0.0, .5, 1.0]) {
      final v = chart.top * f;
      canvas.drawLine(Offset(0, y(v)), Offset(size.width, y(v)), hair);
      if (f > 0) {
        final l = label(chart.formatY(v));
        l.paint(canvas, Offset(0, y(v) - l.height - 1));
      }
    }
    final middle = chart.start.add(chart.end.difference(chart.start) ~/ 2);
    for (final (t, align) in [
      (chart.start, 0.0),
      (middle, .5),
      (chart.end, 1.0),
    ]) {
      final l = label(chart.formatTime(t));
      l.paint(canvas, Offset((size.width - l.width) * align, plot.bottom + 5));
    }

    for (final s in chart.series) {
      final line = Paint()
        ..color = s.color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      var run = <Offset>[];
      void flush() {
        if (run.length == 1) {
          canvas.drawCircle(run.first, 1.5, Paint()..color = s.color);
        } else if (run.isNotEmpty) {
          final path = Path()..addPolygon(run, false);
          if (chart.series.length == 1) {
            canvas.drawPath(
              Path.from(path)
                ..lineTo(run.last.dx, plot.bottom)
                ..lineTo(run.first.dx, plot.bottom)
                ..close(),
              Paint()..color = s.color.withValues(alpha: .1),
            );
          }
          canvas.drawPath(path, line);
        }
        run = [];
      }

      for (var i = 0; i < chart.times.length; i++) {
        if (i > 0 &&
            chart.times[i].difference(chart.times[i - 1]) > chart.step * 2.5) {
          flush();
        }
        run.add(Offset(x(chart.times[i]), y(s.values[i])));
      }
      flush();
    }

    final i = chart.selected;
    if (i == null || i >= chart.times.length) return;
    final at = x(chart.times[i]);
    canvas.drawLine(
      Offset(at, plot.top),
      Offset(at, plot.bottom),
      Paint()
        ..color = ink
        ..strokeWidth = 1,
    );
    for (final s in chart.series) {
      final o = Offset(at, y(s.values[i]));
      canvas
        ..drawCircle(o, 6, Paint()..color = surface)
        ..drawCircle(o, 4, Paint()..color = s.color);
    }
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}

/// El siguiente número redondo, para que el eje no diga 3 728 KB/s. En
/// potencias de 1024 porque se lee en KB y MB.
double niceTop(double max) {
  var unit = 1024.0;
  while (max > unit * 1000) {
    unit *= 1024;
  }
  final n = math.max(max / unit, 1);
  for (final step in [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]) {
    if (n <= step) return step * unit;
  }
  return 1000 * unit;
}
