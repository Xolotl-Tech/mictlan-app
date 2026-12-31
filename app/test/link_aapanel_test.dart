import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mictlan/panels/aapanel_client.dart';
import 'package:mictlan/panels/alerts.dart';
import 'package:mictlan/panels/docker.dart';
import 'package:mictlan/panels/history.dart';
import 'package:mictlan/panels/link.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/panels/panel_http.dart';

import 'support/fake_aapanel.dart';

/// aaPanel simulado, con HTTPS autofirmado, a través de mictlan real.
/// Necesita MICTLAN_BIN con la ruta del binario.
void main() {
  final bin = Platform.environment['MICTLAN_BIN'];
  test('aaPanel por el punto de encuentro', () async {
    final panel = await FakeAaPanel.start(tls: true);
    final dir = await Directory.systemTemp.createTemp('link');
    final vars = {'MICTLAN_RELAY_KEY': 'k' * 40};
    const relay = '127.0.0.1:18443';
    final procs = <Process>[];
    Future<void> run(List<String> args) async {
      final p = await Process.start(bin!, args, environment: vars);
      p.stdout.drain<void>();
      p.stderr.drain<void>();
      procs.add(p);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    addTearDown(() async {
      for (final p in procs) {
        p.kill();
        await p.exitCode;
      }
      await panel.stop();
      await dir.delete(recursive: true);
    });
    await run(['relay', '-listen=$relay']);
    await run([
      'agent',
      '-state=${dir.path}',
      '-relay=$relay',
      '-target=https://127.0.0.1:${panel.port}',
      '-lan=',
    ]);
    final out = await Process.run(bin!, [
      'pair',
      '-state=${dir.path}',
      '-relay=$relay',
    ]);
    final (parsed, code) = PanelLink.parse(
      (out.stdout as String).split('\n').firstWhere((l) => l.contains('://')),
    )!;
    final link = await PanelLink(
      relay: parsed.relay,
      id: parsed.id,
    ).pair(code, 'iPhone');
    final client = AaPanelClient(
      ServerConfig(
        id: '1',
        name: 't',
        kind: PanelKind.aapanel,
        origin: PanelLink.origin,
        secret: FakeAaPanel.key,
        link: link,
      ),
    );
    addTearDown(client.close);
    expect((await client.metrics()).hostname, 'web-01');
    final site = (await client.sites()).first;
    await client.setSiteActive(site, false);
    expect((await client.sites()).first.active, isFalse);
  }, skip: bin == null ? 'Define MICTLAN_BIN' : false);

  // Escribe en /www/server/panel: solo en una máquina sin aaPanel.
  final sign = Platform.environment['MICTLAN_SIGN'] != null;
  test('sin la clave en el teléfono, firma el servidor', () async {
    final panel = await FakeAaPanel.start(tls: true);
    final dir = await Directory.systemTemp.createTemp('link');
    const home = '/www/server/panel';
    expect(File('$home/data/port.pl').existsSync(), isFalse);
    await Directory('$home/data').create(recursive: true);
    await Directory('$home/config').create(recursive: true);
    await File('$home/data/port.pl').writeAsString('${panel.port}');
    final api = File('$home/config/api.json');
    Future<void> open(bool on) => api.writeAsString(
      jsonEncode({
        'open': on,
        'limit_addr': ['127.0.0.1'],
        'token': '${md5.convert(utf8.encode(FakeAaPanel.key))}',
      }),
    );
    await open(true);
    const address = '127.0.0.1:17446';
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await File('${dir.path}/history.json').writeAsString(
      jsonEncode({
        'fine': [
          for (var i = 30; i > 0; i--)
            [now - i * 60, 12.5, 80, 40, 70, 1000, 2000],
        ],
        'coarse': <Object>[],
      }),
    );
    final server = await Process.start(bin!, [
      'agent',
      '-state=${dir.path}',
      '-target=https://127.0.0.1:${panel.port}',
      '-lan=',
      '-tunnel=$address',
    ]);
    server.stdout.drain<void>();
    server.stderr.drain<void>();
    addTearDown(() async {
      server.kill();
      await server.exitCode;
      await panel.stop();
      await dir.delete(recursive: true);
      await Directory(home).delete(recursive: true);
    });
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final out = await Process.run(bin, [
      'pair',
      '-state=${dir.path}',
      '-host=panel.ejemplo.com',
    ]);
    final (parsed, code) = PanelLink.parse(
      (out.stdout as String).split('\n').firstWhere((l) => l.contains('://')),
    )!;
    final link = await PanelLink(
      relay: 'ws://$address',
      id: parsed.id,
    ).pair(code, 'iPhone');
    expect(link.signs, isTrue);
    final config = ServerConfig(
      id: '1',
      name: 't',
      kind: PanelKind.aapanel,
      origin: PanelLink.origin,
      secret: '',
      link: link,
    );
    final client = AaPanelClient(config);
    addTearDown(client.close);
    expect((await client.metrics()).hostname, 'web-01');
    final site = (await client.sites()).first;
    await client.setSiteActive(site, false);
    expect((await client.sites()).first.active, isFalse);
    final agent = AlertsClient(config);
    addTearDown(agent.close);
    final history = await agent.history(HistoryRange.hour);
    expect(history.points.length, inInclusiveRange(29, 31));
    expect(history.points.first.peak, 80);
    expect(history.points.first.down, 2000);
    expect((await agent.history(HistoryRange.month)).points, isEmpty);
    expect(await agent.certificates(), isEmpty);
    // Con MICTLAN_DOCKER, el nombre de un contenedor que corre y se puede parar.
    if (Platform.environment['MICTLAN_DOCKER'] case final name?) {
      DockerContainer find(DockerState s) =>
          s.containers.firstWhere((c) => c.name == name);
      final c = find(await agent.docker());
      expect(c.state, 'running');
      expect(await agent.dockerLogs(c.id), isNotEmpty);
      final stopped = await agent.dockerControl(c.id, DockerAction.stop);
      expect(find(stopped).active, isFalse);
      final started = await agent.dockerControl(c.id, DockerAction.start);
      expect(find(started).healthy, isTrue);
      await expectLater(
        agent.dockerLogs('0' * 64),
        throwsA(
          isA<PanelException>().having(
            (e) => e.message,
            'message',
            'Ese contenedor ya no existe.',
          ),
        ),
      );
    }
    // Enlazar otra vez deja sin acceso solo al enlace anterior.
    final code2 = await Process.run(bin, [
      'pair',
      '-state=${dir.path}',
      '-host=panel.ejemplo.com',
    ]);
    final (_, second) = PanelLink.parse(
      (code2.stdout as String).split('\n').firstWhere((l) => l.contains('://')),
    )!;
    final again = await link.pair(second, 'iPhone');
    await link.forget(again);
    final devices = await Process.run(bin, [
      'devices',
      '-state=${dir.path}',
      '-json',
    ]);
    expect(jsonDecode(devices.stdout as String), hasLength(1));
    expect((await client.metrics()).hostname, 'web-01');
    await open(false);
    await expectLater(
      client.metrics(),
      throwsA(
        isA<PanelException>().having(
          (e) => e.message,
          'message',
          contains('API de aaPanel está apagada'),
        ),
      ),
    );
  }, skip: bin == null || !sign ? 'Define MICTLAN_SIGN' : false);

  final oldBin = Platform.environment['TEZCA_LINK_1X'];
  test(
    'un teléfono enlazado con tezca-link 1.x sigue tras actualizar',
    () async {
      final panel = await FakeAaPanel.start(tls: true);
      final dir = await Directory.systemTemp.createTemp('link');
      addTearDown(() async {
        await panel.stop();
        await dir.delete(recursive: true);
      });
      const address = '127.0.0.1:17445';
      Future<Process> agent(String program) async {
        final p = await Process.start(program, [
          'agent',
          '-state=${dir.path}',
          '-target=https://127.0.0.1:${panel.port}',
          '-lan=',
          '-tunnel=$address',
        ]);
        p.stdout.drain<void>();
        p.stderr.drain<void>();
        await Future<void>.delayed(const Duration(milliseconds: 700));
        return p;
      }

      Future<void> works(ServerConfig config) async {
        final client = AaPanelClient(config);
        final alerts = AlertsClient(config);
        expect((await client.metrics()).hostname, 'web-01');
        expect((await alerts.fetch()).settings.disk, 90);
        client.close();
        alerts.close();
      }

      var server = await agent(oldBin!);
      final out = await Process.run(oldBin, [
        'pair',
        '-state=${dir.path}',
        '-host=panel.ejemplo.com',
      ]);
      final (parsed, code) = PanelLink.parse(
        (out.stdout as String).split('\n').firstWhere((l) => l.contains('://')),
      )!;
      expect(parsed.old, isTrue);
      final link = await PanelLink(
        relay: 'ws://$address',
        id: parsed.id,
        old: parsed.old,
      ).pair(code, 'iPhone');

      // Tal como lo guardaba la 1.3.0.
      final saved = ServerConfig.fromJson({
        'id': '1',
        'name': 'anthon',
        'kind': 'aapanel',
        'origin': 'http://tezca-link',
        'user': '',
        'secret': FakeAaPanel.key,
        'pinnedCert': null,
        'link': {
          'relay': link.relay,
          'id': link.id,
          'lan': <String>[],
          'token': link.token,
        },
      });
      await works(saved);
      server.kill();
      await server.exitCode;
      server = await agent(bin!);
      addTearDown(() async {
        server.kill();
        await server.exitCode;
      });
      await works(saved);
      await works(
        ServerConfig.fromJson(
          (jsonDecode(jsonEncode(saved.toJson())) as Map).cast(),
        ),
      );
    },
    skip: bin == null || oldBin == null ? 'Define TEZCA_LINK_1X' : false,
  );
}
