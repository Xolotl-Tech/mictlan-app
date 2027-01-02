/// Solicitudes que recibió un sitio en un intervalo que empieza en [time].
class TrafficPoint {
  const TrafficPoint(this.time, this.requests, this.bytes);
  final DateTime time;
  final int requests;
  final int bytes;
}

/// Por quién pasó una solicitud que no trae la dirección de quien visita.
enum Via { cloudflare, local }

/// Una dirección que visitó el sitio.
class Visitor {
  const Visitor({
    required this.ip,
    required this.requests,
    required this.bytes,
    required this.last,
    this.via,
  });
  final String ip;
  final int requests;
  final int bytes;
  final DateTime last;
  final Via? via;
}

/// El tráfico de un sitio, sacado de su registro de visitas.
class SiteTraffic {
  const SiteTraffic({
    required this.start,
    required this.end,
    required this.step,
    required this.points,
    required this.ips,
    this.from,
    this.requests = 0,
    this.bytes = 0,
    this.distinct = 0,
    this.hidden = 0,
  });
  final DateTime start;
  final DateTime end;
  final Duration step;

  /// Desde cuándo hay registro; nulo si no hay nada en ese tiempo.
  final DateTime? from;
  final List<TrafficPoint> points;

  /// Las que más pidieron, de más a menos.
  final List<Visitor> ips;
  final int requests;
  final int bytes;

  /// Cuántas direcciones distintas; el servidor deja de contar en
  /// [maxDistinct].
  final int distinct;
  static const maxDistinct = 200000;

  /// Cuántas solicitudes llegaron sin la dirección de quien visita.
  final int hidden;

  /// El registro empieza a la mitad de lo pedido.
  bool get partial => from != null && from!.difference(start) > step;

  factory SiteTraffic.fromJson(Map<String, Object?> j) {
    DateTime at(Object? seconds) =>
        DateTime.fromMillisecondsSinceEpoch((seconds! as int) * 1000);
    final now = j['now']! as int;
    return SiteTraffic(
      start: at(now - (j['span']! as int)),
      end: at(now),
      step: Duration(seconds: j['step']! as int),
      from: j['from'] == 0 ? null : at(j['from']),
      requests: j['requests']! as int,
      bytes: j['bytes']! as int,
      distinct: j['distinct']! as int,
      hidden: j['hidden']! as int,
      points: [
        for (final p in j['points']! as List)
          if (p case [final int t, final int requests, final int bytes])
            TrafficPoint(at(t), requests, bytes),
      ],
      ips: [
        for (final v in (j['ips']! as List).cast<Map<String, Object?>>())
          Visitor(
            ip: v['ip']! as String,
            requests: v['requests']! as int,
            bytes: v['bytes']! as int,
            last: at(v['last']),
            via: Via.values.asNameMap()[v['via']],
          ),
      ],
    );
  }
}
