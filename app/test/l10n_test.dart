import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mictlan/l10n.dart';
import 'package:mictlan/panels/alerts.dart';
import 'package:mictlan/panels/docker.dart';
import 'package:mictlan/panels/history.dart';
import 'package:mictlan/panels/models.dart';
import 'package:mictlan/ui/alerts_page.dart';

void main() {
  tearDown(() => language = 'es');

  test('todo lo que dice la app está en cada idioma', () {
    final call = RegExp(r"\btr\(\s*'((?:[^'\\]|\\.)*)'");
    final texts = <String>{
      ...serverTexts,
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart'))
          for (final m in call.allMatches(f.readAsStringSync()))
            m[1]!.replaceAll(r"\'", "'").replaceAll(r'\n', '\n'),
      // Los que se traducen al leerlos; aquí todavía en español.
      for (final k in AlertKind.values) ...[k.label, k.detail],
      for (final p in CertificateProblem.values) p.text,
      for (final a in DockerAction.values) a.label,
      for (final a in ServiceAction.values) a.label,
      for (final r in HistoryRange.values) r.detail,
      for (final c in channelSpecs) ...[
        c.intro,
        for (final f in c.fields) ...[f.label, ?f.help],
      ],
    }..remove('');
    expect(texts.length, greaterThan(600));
    final hole = RegExp(r'\{\d\}');
    List<String> holes(String s) =>
        [for (final m in hole.allMatches(s)) m[0]!]..sort();
    for (final MapEntry(key: code, value: catalog) in catalogs.entries) {
      for (final t in texts) {
        expect(catalog, contains(t), reason: code);
        expect(holes(catalog[t]!), holes(t), reason: '$code: $t');
      }
    }
  });

  test('entiende lo que escribe el servidor', () {
    language = 'en';
    for (final (es, en) in [
      (
        'Duró 5 minutos. En ese tiempo nadie pudo entrar desde afuera.',
        'It lasted 5 minutes. During that time nobody could get in from outside.',
      ),
      (
        'No se subió el sitio tienda.com. La nube respondió con el error 500.',
        'the site tienda.com was not uploaded. The cloud answered with error 500.',
      ),
      (
        'aaPanel dice: ERROR: Database x. Hay otros 2 errores en el registro. Míralo en Más, Tareas programadas.',
        'aaPanel says: ERROR: Database x. There are 2 more errors in the log. See it in More, Scheduled tasks.',
      ),
      (
        'Bloquearía archivos .env con claves, llaves de SSH y credenciales de AWS. Ábrela en Mictlan para aplicarla o descartarla.',
        'It would block .env files with keys, SSH keys, AWS credentials. Open it in Mictlan to apply or dismiss it.',
      ),
      ('Los domingos a la 01:30', 'Sundays at 01:30'),
      ('El SSL de a.mx vence en 9 días', 'The SSL of a.mx expires in 9 days'),
      (
        '1.2.3.4 entró como root después de 7 intentos fallidos. Si no fuiste tú, cambia la contraseña ya.',
        "1.2.3.4 signed in as root after 7 failed attempts. If it wasn't you, change the password now.",
      ),
      (
        '1.2.3.4 probó direcciones y accesos típicos de un ataque. Descargable: /.env, /a.sql, /b.sql y 2 más. Quítalo ya y cambia sus claves. No se pudo saber qué obtuvo en 3 de sus intentos.',
        '1.2.3.4 tried addresses and sign-ins typical of an attack. Downloadable: /.env, /a.sql, /b.sql and 2 more. Remove it now and change its keys. Could not tell what it got in 3 of its attempts.',
      ),
      ('Algo nuevo que no conoce.', 'Algo nuevo que no conoce.'),
    ]) {
      expect(trServer(es), en);
    }
    language = 'zh';
    expect(trServer('Nginx se detuvo'), 'Nginx 已停止');
    language = 'es';
    expect(trServer('Nginx se detuvo'), 'Nginx se detuvo');
  });

  test('un idioma que no tiene se lee en inglés', () {
    language = 'fr';
    expect(tr('Ajustes'), 'Settings');
  });
}
