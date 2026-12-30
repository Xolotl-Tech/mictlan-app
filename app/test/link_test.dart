import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mictlan/panels/alerts.dart';
import 'package:mictlan/panels/link.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/panels/panel_client.dart';
import 'package:mictlan/panels/panel_http.dart';

/// De la app al panel pasando por un punto de encuentro y un agente reales.
/// MICTLAN_BIN apunta al binario; para el panel, las variables de
/// tezcapanel_live_test.dart. Sin ellas se omite.
void main() {
  final env = Platform.environment;
  final bin = env['MICTLAN_BIN'], panel = env['TEZCA_URL'];

  test('leer el código', () {
    final id = 'A' * 43;
    final (link, code) = PanelLink.parse(
      ' mictlan://link?code=abc&id=$id&lan=10.0.0.2%3A7444\n&lan=mal'
      '&relay=ejemplo.com%3A7443 ',
    )!;
    expect((link.relay, link.id, code), ('ejemplo.com:7443', id, 'abc'));
    expect(link.lan, ['10.0.0.2:7444']);
    final (tunnel, _) = PanelLink.parse(
      'mictlan://link?code=abc&id=$id&relay=wss%3A%2F%2Fpanel.ejemplo.com',
    )!;
    expect(tunnel.relay, 'wss://panel.ejemplo.com');
    for (final bad in [
      '',
      'https://ejemplo.com',
      'mictlan://link?id=$id&code=a',
      'mictlan://link?id=corto&code=a&relay=x:1',
      'mictlan://link?id=$id&relay=x:1',
      'mictlan://link?id=$id&code=a&relay=wss%3A%2F%2F',
    ]) {
      expect(PanelLink.parse(bad), isNull, reason: bad);
    }
  });

  group(
    'extremo a extremo',
    () {
      late Directory dir;
      late Process relay, agent;
      final vars = {'MICTLAN_RELAY_KEY': 'k' * 40};
      const relayAddress = '127.0.0.1:17443', lanAddress = '127.0.0.1:17444';
      const tunnelAddress = '127.0.0.1:17445';

      Future<Process> run(List<String> args) async {
        final p = await Process.start(bin!, args, environment: vars);
        p.stdout.drain<void>();
        p.stderr.drain<void>();
        return p;
      }

      Future<Process> startAgent() => run([
        'agent',
        '-state=${dir.path}',
        '-relay=$relayAddress',
        '-target=$panel',
        '-lan=$lanAddress',
        '-tunnel=$tunnelAddress',
      ]);

      Future<(PanelLink, String)> newCode() async {
        final r = await Process.run(bin!, [
          'pair',
          '-state=${dir.path}',
          '-relay=$relayAddress',
        ]);
        final (l, code) = PanelLink.parse(
          (r.stdout as String).split('\n').firstWhere((l) => l.contains('://')),
        )!;
        return (PanelLink(relay: l.relay, id: l.id), code);
      }

      setUp(() async {
        dir = await Directory.systemTemp.createTemp('link');
        relay = await run(['relay', '-listen=$relayAddress']);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        agent = await startAgent();
        await Future<void>.delayed(const Duration(milliseconds: 600));
      });
      tearDown(() async {
        agent.kill();
        relay.kill();
        await (agent.exitCode, relay.exitCode).wait;
        await dir.delete(recursive: true);
      });

      ServerConfig config(PanelLink link) => ServerConfig(
        id: '1',
        name: 't',
        kind: PanelKind.tezcapanel,
        origin: PanelLink.origin,
        user: env['TEZCA_USER']!,
        secret: env['TEZCA_PASSWORD']!,
        link: link,
      );
      Future<Metrics> metrics(PanelLink link) {
        final c = PanelClient.create(config(link));
        return c.metrics().whenComplete(c.close);
      }

      Matcher fails(String text) => throwsA(
        isA<PanelException>().having((e) => e.message, 'm', contains(text)),
      );

      test('enlazar y usar un Tezcapanel real', () async {
        final (link, code) = await newCode();
        await expectLater(metrics(link), fails('ya no tiene acceso'));
        final paired = await link.pair(code, 'iPhone');
        await expectLater(link.pair(code, 'otro'), fails('ya se usó'));

        // Guardar y volver a leer no pierde el enlace.
        final saved = ServerConfig.fromJson(
          (jsonDecode(jsonEncode(config(paired).toJson())) as Map).cast(),
        );
        final client = PanelClient.create(saved);
        addTearDown(client.close);
        final (m, s, sites) = await (
          client.metrics(),
          client.services(),
          client.sites(),
        ).wait;
        expect(m.memTotalBytes, greaterThan(0));
        expect(s, isNotEmpty);
        expect(sites, isA<List<Site>>());

        // En la misma red funciona aunque el punto de encuentro esté caído.
        final local = PanelLink(
          relay: relayAddress,
          id: paired.id,
          token: paired.token,
          lan: const [lanAddress],
        );
        relay.kill();
        await relay.exitCode;
        expect((await metrics(local)).hostname, m.hostname);
        await expectLater(metrics(paired), fails('punto de encuentro'));
      });

      test('por el túnel, sin punto de encuentro', () async {
        relay.kill();
        final (l, code) = await newCode();
        PanelLink via(String host, [String token = '']) =>
            PanelLink(relay: 'ws://$host', id: l.id, token: token);
        await expectLater(
          metrics(via(tunnelAddress)),
          fails('ya no tiene acceso'),
        );
        final paired = await via(tunnelAddress).pair(code, 'iPhone');
        final client = PanelClient.create(config(paired));
        addTearDown(client.close);
        final (m, s, _) = await (
          client.metrics(),
          client.services(),
          client.sites(),
        ).wait;
        expect(m.memTotalBytes, greaterThan(0));
        expect(s, isNotEmpty);
        for (var i = 0; i < 20; i++) {
          expect((await client.metrics()).hostname, m.hostname);
        }

        // Alertas: la espera termina en cuanto hay una nueva.
        final alerts = AlertsClient(config(paired));
        addTearDown(alerts.close);
        final before = (await alerts.fetch()).newest;
        final waiting = alerts.fetch(
          after: before,
          wait: const Duration(seconds: 30),
        );
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final clock = Stopwatch()..start();
        await alerts.test('app');
        final got = await waiting;
        expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
        expect(got.alerts.first.title, 'Prueba de alertas');
        expect(got.newest, greaterThan(before));

        final muted = await alerts.saveSettings(
          got.settings.copyWith(muted: {AlertKind.cpu.name}, disk: 80),
        );
        expect(muted.settings.muted, {'cpu'});
        expect(muted.settings.disk, 80);
        final saved = await alerts.saveChannels({
          ...muted.channels,
          'telegram': {
            'on': false,
            'token': '123456:${'A' * 35}',
            'chat': '1234567',
          },
        });
        expect(saved.channels['telegram']!['token'], isNot(contains('AAA')));
        await expectLater(
          AlertsClient(config(via(tunnelAddress))).fetch(),
          fails('ya no tiene acceso'),
        );

        // Quien controle el túnel no puede hacerse pasar por el servidor.
        final other = PanelLink(
          relay: paired.relay,
          id: 'A' * 43,
          token: paired.token,
        );
        await expectLater(metrics(other), fails('no es tu servidor'));

        // Lo que Cloudflare contesta cuando algo falta.
        var status = 530;
        final edge = await HttpServer.bind('127.0.0.1', 0);
        addTearDown(edge.close);
        edge.listen((r) {
          r.response.statusCode = status;
          if (status == 302 && r.uri.path == '/login') {
            r.response.statusCode = 200;
          }
          if (status == 302) r.response.headers.set('location', '/login');
          r.response.close();
        });
        final blocked = via('127.0.0.1:${edge.port}', paired.token);
        await expectLater(metrics(blocked), fails('no está en línea'));
        status = 403;
        await expectLater(metrics(blocked), fails('Cloudflare bloqueó'));
        status = 302;
        await expectLater(metrics(blocked), fails('Cloudflare bloqueó'));
        status = 404;
        await expectLater(metrics(blocked), fails('no apunta a Mictlan'));

        agent.kill();
        await agent.exitCode;
        await expectLater(metrics(paired), fails('No se pudo llegar'));
      });

      test('servidor apagado e impostor', () async {
        final (link, code) = await newCode();
        final paired = await link.pair(code, 'iPhone');
        // Alguien responde en la dirección local, pero no es el agente: se
        // ignora y se llega por el punto de encuentro.
        final impostor = await SecureServerSocket.bind(
          '127.0.0.1',
          0,
          SecurityContext()
            ..useCertificateChain('test/fixtures/cert.pem')
            ..usePrivateKey('test/fixtures/key.pem'),
        );
        impostor.listen((s) => s.destroy(), onError: (_) {});
        addTearDown(impostor.close);
        final fake = '127.0.0.1:${impostor.port}';
        final moved = PanelLink(
          relay: relayAddress,
          id: paired.id,
          token: paired.token,
          lan: [fake],
        );
        expect((await metrics(moved)).memTotalBytes, greaterThan(0));

        agent.kill();
        await agent.exitCode;
        await expectLater(metrics(paired), fails('no está en línea'));
        agent = await startAgent();
        await Future<void>.delayed(const Duration(seconds: 1));
        expect((await metrics(paired)).memTotalBytes, greaterThan(0));
      });
    },
    skip: bin == null || panel == null
        ? 'Define MICTLAN_BIN y TEZCA_URL'
        : false,
  );
}
