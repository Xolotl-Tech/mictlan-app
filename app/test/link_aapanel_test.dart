import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mictlan/panels/aapanel_client.dart';
import 'package:mictlan/panels/link.dart';
import 'package:mictlan/panels/models.dart';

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
}
