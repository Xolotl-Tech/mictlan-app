import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Letras e iconos reales para las capturas.
const _mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';

Future<void> loadFonts(WidgetTester t) async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
      'material_fonts';
  for (final (family, files) in [
    ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']),
    ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    if (File(_mono).existsSync()) ('monospace', [_mono]),
  ]) {
    await t.runAsync(() {
      final loader = FontLoader(family);
      for (final f in files) {
        final bytes = File(f.startsWith('/') ? f : '$fonts/$f')
            .readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      return loader.load();
    });
  }
}
