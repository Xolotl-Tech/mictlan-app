import '../l10n.dart';

/// Cuánto tiempo abarca una gráfica. El nombre es el que entiende el servidor.
enum HistoryRange {
  hour('1 h', 'la última hora'),
  day('24 h', 'las últimas 24 horas'),
  week('7 d', 'los últimos 7 días'),
  month('30 d', 'los últimos 30 días');

  const HistoryRange(this.label, this._detail);
  final String label;
  final String _detail;
  String get detail => tr(_detail);
}

/// Lo que usó el servidor en un intervalo que empieza en [time].
class HistoryPoint {
  const HistoryPoint({
    required this.time,
    required this.cpu,
    required this.peak,
    required this.memory,
    required this.disk,
    required this.up,
    required this.down,
  });

  final DateTime time;

  /// Promedios, en porcentaje. [peak] es el momento de más CPU.
  final double cpu;
  final double peak;
  final double memory;
  final double disk;

  /// Bytes por segundo.
  final double up;
  final double down;
}

class History {
  const History({
    required this.start,
    required this.end,
    required this.step,
    required this.points,
  });
  final DateTime start;
  final DateTime end;
  final Duration step;

  /// Del más viejo al más nuevo. Faltan los ratos con el servidor apagado.
  final List<HistoryPoint> points;

  factory History.fromJson(Map<String, dynamic> j) {
    DateTime at(num seconds) =>
        DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000);
    final now = j['now'] as int;
    return History(
      start: at(now - (j['span'] as int)),
      end: at(now),
      step: Duration(seconds: j['step'] as int),
      points: [
        for (final p in j['points'] as List)
          if ((p as List).cast<num>() case [
            final t,
            final cpu,
            final peak,
            final memory,
            final disk,
            final up,
            final down,
          ])
            HistoryPoint(
              time: at(t),
              cpu: cpu.toDouble(),
              peak: peak.toDouble(),
              memory: memory.toDouble(),
              disk: disk.toDouble(),
              up: up.toDouble(),
              down: down.toDouble(),
            ),
      ],
    );
  }
}
