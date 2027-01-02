import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:mictlan/panels/history.dart';
import 'package:mictlan/panels/panel_http.dart';
import 'package:mictlan/panels/traffic.dart';
import 'package:mictlan/ui/line_chart.dart';
import 'package:mictlan/ui/theme.dart';
import 'package:mictlan/ui/traffic_page.dart';

import 'support/fake_alerts.dart';
import 'support/fonts.dart';

final now = DateTime(2027, 1, 1, 18);

/// Como lo manda el servidor.
SiteTraffic traffic({
  int hidden = 0,
  Duration log = const Duration(days: 9),
  List<Map<String, Object?>>? ips,
}) {
  final at = now.millisecondsSinceEpoch ~/ 1000;
  final points = [
    for (var i = 0; i < 48; i++)
      if (i >= 48 - log.inMinutes ~/ 30)
        [
          at - 86400 + i * 1800,
          (70 + 50 * math.sin(i / 7)).round(),
          ((9 + 6 * math.sin(i / 7)) * 1e6).round(),
        ],
  ];
  final total = points.fold<int>(0, (n, p) => n + p[1]);
  return SiteTraffic.fromJson({
    'now': at,
    'span': 86400,
    'step': 1800,
    'from': log.inDays > 0 ? at - 86400 : at - log.inSeconds,
    'points': points,
    'requests': total,
    'bytes': points.fold<int>(0, (n, p) => n + p[2]),
    'distinct': ips?.length ?? 214,
    'hidden': hidden * total ~/ 100,
    'ips':
        ips ??
        [
          for (final (ip, n) in [
            ('203.0.113.48', 812),
            ('2001:db8:4:1f::9a2', 391),
            ('198.51.100.7', 244),
            ('203.0.113.190', 131),
            for (var i = 0; i < 46; i++) ('192.0.2.${i * 5 + 3}', 60 - i),
          ])
            {'ip': ip, 'requests': n, 'bytes': n * 9000, 'last': at - n * 7},
        ],
  });
}

void main() {
  final shots = Platform.environment['SHOTS'];
  late FakeAlerts alerts;

  Future<void> open(
    WidgetTester t,
    Object Function(HistoryRange) reply, {
    Brightness brightness = Brightness.light,
  }) async {
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await loadFonts(t);
    alerts = FakeAlerts([alertState([])])..onTraffic = reply;
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(brightness),
        home: TrafficPage(client: alerts, site: 'tienda.ejemplo.com'),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> shot(String name) async {
    if (shots == null) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('$shots/$name.png'),
    );
  }

  testWidgets('tráfico: gráficas, rangos e IPs', (t) async {
    await open(t, (_) => traffic());
    expect(alerts.calls, ['traffic tienda.ejemplo.com day']);
    expect(find.text('Total de las últimas 24 horas'), findsNWidgets(2));
    await shot('trafico-1');
    await t.tapAt(t.getCenter(find.byType(LineChart).first));
    await t.pumpAndSettle();
    expect(find.text('1/1, 06:00 a 06:30'), findsNWidgets(2));

    await t.drag(find.byType(ListView), const Offset(0, -560));
    await t.pumpAndSettle();
    await shot('trafico-2');
    expect(find.text('214'), findsOneWidget);
    expect(find.textContaining('intermediario'), findsNothing);
    await t.tap(find.text('IPs distintas'));
    await t.pumpAndSettle();
    expect(find.textContaining('Las 50 que más'), findsOneWidget);
    await shot('trafico-todas');
    await t.pageBack();
    await t.pumpAndSettle();

    await t.tap(find.text('7 d'));
    await t.pumpAndSettle();
    expect(alerts.calls.last, 'traffic tienda.ejemplo.com week');
  });

  testWidgets('tráfico: IPs de Cloudflare y registro recién cortado', (
    t,
  ) async {
    final last = now.millisecondsSinceEpoch ~/ 1000;
    await open(
      t,
      (_) => traffic(
        hidden: 96,
        log: const Duration(hours: 9),
        ips: [
          {
            'ip': '172.70.1.9',
            'requests': 752,
            'bytes': 1,
            'last': last,
            'via': 'cloudflare',
          },
          {
            'ip': '127.0.0.1',
            'requests': 1,
            'bytes': 1,
            'last': last,
            'via': 'local',
          },
        ],
      ),
      brightness: Brightness.dark,
    );
    expect(find.text('Total desde el 1/1, 09:00'), findsNWidgets(2));
    await shot('trafico-3');
    await t.drag(find.byType(ListView), const Offset(0, -700));
    await t.pumpAndSettle();
    await shot('trafico-4');
    expect(find.textContaining('llegaron por Cloudflare'), findsOneWidget);
    expect(find.text('Cloudflare, no un visitante'), findsOneWidget);
    expect(find.text('Este servidor o su red'), findsOneWidget);
    expect(find.textContaining('menos de 1 %'), findsOneWidget);
  });

  /// Una IP, como la manda el servidor.
  SiteTraffic visitor(String ip, {String? via, Map<String, Object?>? owner}) {
    final at = now.millisecondsSinceEpoch ~/ 1000;
    return SiteTraffic.fromJson({
      'now': at,
      'span': 86400,
      'step': 1800,
      'from': at - 86400,
      'points': [
        for (var i = 0; i < 48; i++)
          [at - 86400 + i * 1800, i > 20 && i < 30 ? 80 + i % 4 * 12 : 2, 9000],
      ],
      'requests': 812,
      'bytes': 7400000,
      'distinct': 1,
      'hidden': 0,
      'ips': [
        {
          'ip': ip,
          'requests': 812,
          'bytes': 7400000,
          'last': at - 900,
          'via': ?via,
        },
      ],
      'detail': {
        'owner': owner ?? <String, Object?>{},
        'first': at - 80000,
        'status': [120, 0, 690, 2],
        'pages': [
          {'text': '/wp-login.php', 'count': 644},
          {'text': '/producto/104', 'count': 61},
          {'text': '', 'count': 2},
        ],
        'agents': [
          {
            'text': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/141.0 Safari/537.36',
            'count': 810,
          },
        ],
        'recent': [
          for (var i = 0; i < 12; i++)
            {
              't': at - 900 - i * 40,
              'method': i == 3 ? '' : 'POST',
              'path': i == 3 ? '' : '/wp-login.php',
              'status': i == 3 ? 400 : (i % 5 == 0 ? 200 : 403),
            },
        ],
      },
    });
  }

  testWidgets('tráfico: tocar una IP enseña qué hizo', (t) async {
    await open(t, (_) => traffic());
    alerts.onVisitor = (ip) => visitor(
      ip,
      owner: {
        'host': 'srv48.ejemplo.net',
        'net': 'EJEMPLO-AS - Ejemplo Hosting',
        'country': 'DE',
      },
    );
    await t.drag(find.byType(ListView), const Offset(0, -560));
    await t.pumpAndSettle();
    await shot('trafico-lista');
    await t.tap(find.text('203.0.113.48'));
    await t.pumpAndSettle();
    expect(alerts.calls.last, 'visitor tienda.ejemplo.com 203.0.113.48 day');
    expect(find.text('EJEMPLO-AS - Ejemplo Hosting'), findsOneWidget);
    await shot('ip-1');
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (c) async {
        if (c.method == 'Clipboard.setData') {
          copied = (c.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await t.tap(find.byTooltip('Copiar IP'));
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    expect(copied, '203.0.113.48');
    await t.drag(find.byType(ListView), const Offset(0, -700));
    await t.pumpAndSettle();
    await shot('ip-2');
    expect(find.text('690'), findsOneWidget);
    expect(find.text('Redirecciones (3xx)'), findsNothing);
    await t.drag(find.byType(ListView), const Offset(0, -700));
    await t.pumpAndSettle();
    await shot('ip-3');
    expect(find.text('POST /wp-login.php'), findsWidgets);
  });

  testWidgets('tráfico: con una sola IP, el total la abre', (t) async {
    final last = now.millisecondsSinceEpoch ~/ 1000;
    await open(
      t,
      (_) => traffic(
        ips: [
          {
            'ip': '127.0.0.1',
            'requests': 9,
            'bytes': 1,
            'last': last,
            'via': 'local',
          },
        ],
      ),
    );
    alerts.onVisitor = (ip) => visitor(ip, via: 'local');
    await t.drag(find.byType(ListView), const Offset(0, -560));
    await t.pumpAndSettle();
    await t.tap(find.text('IPs distintas'));
    await t.pumpAndSettle();
    expect(alerts.calls.last, 'visitor tienda.ejemplo.com 127.0.0.1 day');
    expect(find.textContaining('Es este servidor'), findsOneWidget);
    alerts.onVisitor = (_) => const PanelException('Actualiza el plugin.');
    await t.tap(find.text('1 h'));
    await t.pumpAndSettle();
    expect(find.text('Actualiza el plugin.'), findsOneWidget);
  });

  testWidgets('tráfico: sin visitas, y sin registro', (t) async {
    await open(
      t,
      (_) => SiteTraffic(
        start: now.subtract(const Duration(days: 1)),
        end: now,
        step: const Duration(minutes: 30),
        points: const [],
        ips: const [],
      ),
    );
    expect(find.textContaining('Nadie visitó'), findsOneWidget);
    alerts.onTraffic = (_) => const PanelException('No guarda visitas.');
    await t.tap(find.text('30 d'));
    await t.pumpAndSettle();
    expect(find.text('No guarda visitas.'), findsOneWidget);
  });

  test('números redondos', () {
    expect(formatCount(1234567), '1\u00a0234\u00a0567');
    expect(formatCount(999), '999');
    expect([0, 3, 11, 120, 4001].map((v) => niceCount(v.toDouble())), [
      2,
      4,
      20,
      200,
      10000,
    ]);
  });
}
