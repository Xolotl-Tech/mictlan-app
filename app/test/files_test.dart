import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mictlan/data/look.dart';
import 'package:mictlan/panels/files.dart';
import 'package:mictlan/ui/files_page.dart';
import 'package:mictlan/data/server_store.dart';
import 'package:mictlan/l10n.dart';
import 'package:mictlan/main.dart';
import 'package:mictlan/ui/theme.dart';

import 'support/fonts.dart';

class FakeFiles implements FilesClient {
  final asked = <String>[];
  @override
  Future<Folder> list(String path) async {
    asked.add(path);
    FileEntry e(String name, {bool dir = false, int size = 0}) => FileEntry(
      name: name,
      dir: dir,
      size: size,
      time: DateTime(2026, 12, 29, 18, 5),
    );
    return Folder(path, [
      e('tienda.ejemplo.com', dir: true),
      e('.env', size: 310),
      e('index.php', size: 2048),
      e('logo.png', size: 88 << 10),
    ]);
  }

  @override
  Future<FileText> view(String path) async => path.endsWith('.png')
      ? const FileText('', binary: true)
      : const FileText('<?php\necho "hola";\n');
  @override
  Future<void> download(
    String path,
    File to, {
    required void Function(int bytes) progress,
    bool Function()? canceled,
  }) async {
    progress(2048);
    to.writeAsStringSync('contenido');
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final shots = Platform.environment['SHOTS'];
  testWidgets('recorrer, ver y descargar', (t) async {
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await loadFonts(t);
    final client = FakeFiles();
    String? shared;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(shotLook),
        debugShowCheckedModeBanner: false,
        onGenerateRoute: (_) => null,
        onGenerateInitialRoutes: above(
          FilesPage(
            client: client,
            ownClient: true,
            onUntrusted: (_) async {},
            share: (f, _) async =>
                shared = '${f.uri.pathSegments.last}: ${f.readAsStringSync()}',
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('.env'), findsNothing);
    expect(find.text('Hay 1 archivo oculto.'), findsOneWidget);
    if (shots != null) {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('$shots/27-archivos.png'),
      );
    }
    await t.tap(find.byTooltip('Ver los ocultos'));
    await t.pumpAndSettle();
    expect(find.text('.env'), findsOneWidget);
    await t.tap(find.text('tienda.ejemplo.com'));
    await t.pumpAndSettle();
    expect(client.asked.last, '/www/wwwroot/tienda.ejemplo.com');
    await t.tap(find.text('logo.png'));
    await t.pumpAndSettle();
    expect(find.textContaining('No es texto'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.text('index.php'));
    await t.pumpAndSettle();
    expect(find.textContaining('echo "hola"'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.textContaining('Descargar'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pumpAndSettle();
    expect(shared, 'index.php: contenido');
  });

  testWidgets('elegir tema e idioma se recuerda', (t) async {
    FlutterSecureStorage.setMockInitialValues({'language': 'es'});
    addTearDown(() => language = 'es');
    await loadFonts(t);
    t.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    final look = Look();
    await look.load();
    await t.pumpWidget(MictlanApp(store: ServerStore(), look: look));
    await t.pumpAndSettle();
    Future<void> settings() async {
      await t.tap(find.byTooltip(RegExp('Ajustes|Settings')));
      await t.pumpAndSettle();
    }

    await settings();
    if (Platform.environment['SHOTS'] case final dir?) {
      await expectLater(
        find.byType(MictlanApp),
        matchesGoldenFile('$dir/28-ajustes-app.png'),
      );
    }
    await t.tap(find.text('El del teléfono').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Oscuro').last);
    await t.pumpAndSettle();
    expect(look.theme, ThemeMode.dark);
    await t.tap(find.text('Español'));
    await t.pumpAndSettle();
    await t.tap(find.text('English').last);
    await t.pumpAndSettle();
    await settings();
    expect(find.text('Theme'), findsOneWidget);
    final again = Look();
    await again.load();
    expect((again.theme, again.chosen), (ThemeMode.dark, 'en'));
  });
}
