import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Capturas en oscuro: DARK=1.
final shotLook = Platform.environment['DARK'] == null
    ? Brightness.light
    : Brightness.dark;

/// Letras e iconos reales para las capturas.
const _mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';

Future<void> loadFonts(WidgetTester t) async {
  // Lo que ocupan la hora y la barra de inicio de un teléfono.
  const edges = FakeViewPadding(top: 141, bottom: 72);
  t.view
    ..padding = edges
    ..viewPadding = edges;
  addTearDown(t.view.reset);
  t.platformDispatcher.platformBrightnessTestValue = shotLook;
  addTearDown(t.platformDispatcher.clearAllTestValues);
  final fonts =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
      'material_fonts';
  for (final (family, files) in [
    ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']),
    ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    ('Lucide', ['./assets/fonts/Lucide.ttf']),
    if (File(_mono).existsSync()) ('monospace', [_mono]),
  ]) {
    await t.runAsync(() {
      final loader = FontLoader(family);
      for (final f in files) {
        final bytes = File(f.startsWith(RegExp('[./]')) ? f : '$fonts/$f')
            .readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      return loader.load();
    });
  }
}

/// Pone [page] encima de otra, para que salga su botón de volver.
InitialRouteListFactory above(Widget page) =>
    (_) => [
      MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      MaterialPageRoute<void>(builder: (_) => page),
    ];
