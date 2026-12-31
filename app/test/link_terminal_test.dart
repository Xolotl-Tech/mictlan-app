import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mictlan/panels/files.dart';
import 'package:mictlan/panels/link.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/panels/panel_http.dart';
import 'package:mictlan/panels/terminal.dart';

void main() {
  // La app contra el programa real. La llave la hace openssl, que firma igual
  // que el teléfono.
  final bin = Platform.environment['MICTLAN_BIN'];
  test('terminal de verdad', () async {
    final dir = await Directory.systemTemp.createTemp('terminal');
    final agent = await Process.start(bin!, [
      'agent', '-state=${dir.path}/s', '-lan=', '-tunnel=127.0.0.1:18449', //
      '-target=http://127.0.0.1:9',
    ]);
    unawaited(agent.stdout.drain<void>());
    unawaited(agent.stderr.drain<void>());
    addTearDown(() async {
      agent.kill();
      await agent.exitCode;
      await dir.delete(recursive: true);
    });
    await Future<void>.delayed(const Duration(seconds: 1));
    Future<String> run(String program, List<String> args) async {
      final p = await Process.run(program, args);
      expect(p.exitCode, 0, reason: '${p.stderr}');
      return p.stdout as String;
    }

    final out = await run(bin, [
      'pair', '-state=${dir.path}/s', '-host=ejemplo.com', '-lan-port=', //
    ]);
    final (parsed, code) = PanelLink.parse(
      out.split('\n').firstWhere((l) => l.contains('://')),
    )!;
    final link = await PanelLink(
      relay: 'ws://127.0.0.1:18449',
      id: parsed.id,
    ).pair(code, 'iPhone');
    final client = TerminalClient(
      ServerConfig(
        id: '1',
        name: 't',
        kind: PanelKind.aapanel,
        origin: PanelLink.origin,
        secret: '',
        link: link,
      ),
    );
    addTearDown(client.close);

    // Archivos, por la misma conexión.
    // Sin aaPanel en la máquina no los da.
    final files = FilesClient(client.config);
    addTearDown(files.close);
    await expectLater(files.list('/etc'), throwsA(isA<PanelException>()));
    final panel = Directory('/www/server');
    if (panel.existsSync()) fail('/www/server ya existe: aquí se simula');
    addTearDown(() => panel.deleteSync(recursive: true));
    File('/www/server/panel/data/port.pl')
      ..createSync(recursive: true)
      ..writeAsStringSync('9');
    final big = File('${dir.path}/grande.bin')
      ..writeAsBytesSync(Uint8List(3000000)..[2999999] = 7);
    File('${dir.path}/nota.txt').writeAsStringSync('ñandú');
    final folder = await files.list(dir.path);
    expect(folder.entries.map((e) => e.name), contains('grande.bin'));
    expect((await files.view('${dir.path}/nota.txt')).text, 'ñandú');
    final copy = File('${dir.path}/copia.bin');
    var last = 0;
    await files.download(big.path, copy, progress: (n) => last = n);
    expect(last, 3000000);
    expect(copy.readAsBytesSync().last, 7);
    await expectLater(
      files.download('${dir.path}/s/state.json', copy, progress: (_) {}),
      throwsA(isA<PanelException>()),
    );
    expect(copy.existsSync(), isFalse);

    final pem = '${dir.path}/k.pem', der = '${dir.path}/k.der';
    await run('openssl', [
      'ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', pem, //
    ]);
    await run('openssl', [
      'ec', '-in', pem, '-pubout', '-outform', 'DER', '-out', der, //
    ]);
    final public = base64.encode(await File(der).readAsBytes());
    Future<Uint8List> sign(Uint8List message) async {
      final m = File('${dir.path}/m')..writeAsBytesSync(message);
      final s = '${dir.path}/sig';
      await run('openssl', [
        'dgst', '-sha256', '-sign', pem, '-out', s, m.path, //
      ]);
      return File(s).readAsBytes();
    }

    Future<TerminalSession> start([Future<Uint8List> Function(Uint8List)? s]) =>
        client.open(sign: s ?? sign, cols: 80, rows: 24);
    expect((await client.status(public)).$1, TerminalAccess.off);
    await client.requirePasscode();
    final (access, check) = await client.ask(public, passcode: true);
    expect(
      await run(bin, ['devices', '-state=${dir.path}/s']),
      contains('también con el código del teléfono'),
    );
    expect(access, TerminalAccess.asks);
    await expectLater(start(), throwsA(isA<PanelException>()));

    final listed = jsonDecode(
      await run(bin, ['devices', '-json', '-state=${dir.path}/s']),
    );
    final phone = (listed as List).single as Map;
    expect(phone['ask'], check);
    await run(bin, [
      'terminal', '-state=${dir.path}/s', '-allow=${phone['id']}', //
      '-code=$check',
    ]);
    expect((await client.status(public)).$1, TerminalAccess.on);

    final bad = await start((_) async => Uint8List(70));
    await bad.output.drain<void>();
    expect(bad.ended, contains('no reconoció'));

    final session = await start();
    final seen = StringBuffer();
    final done = session.output.forEach(seen.write);
    session
      ..resize(101, 40)
      ..write('stty size; echo ñandú-\$((6*7)); exit\n');
    await done.timeout(const Duration(seconds: 10));
    expect(seen.toString(), contains('40 101'));
    expect(seen.toString(), contains('ñandú-42'));
    expect(session.ended, 'La sesión terminó.');
  }, skip: bin == null ? 'Define MICTLAN_BIN' : false);
}
