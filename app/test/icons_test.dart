import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mictlan/ui/icons.dart';
import 'package:mictlan/ui/parts.dart';
import 'package:mictlan/ui/theme.dart';

import 'support/fonts.dart';

/// Centro de lo pintado, medido desde el centro de la imagen, en puntos.
Future<Offset> _off(WidgetTester t, Key key, {double scale = 8}) async {
  final box = t.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final (image, data) = (await t.runAsync(() async {
    final image = await box.toImage(pixelRatio: scale);
    return (
      image,
      (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!,
    );
  }))!;
  var (l, r, u, d) = (image.width, -1, image.height, -1);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      if (data.getUint8((y * image.width + x) * 4 + 3) < 128) continue;
      if (x < l) l = x;
      if (x > r) r = x;
      if (y < u) u = y;
      if (y > d) d = y;
    }
  }
  expect(r, greaterThan(0), reason: 'no se pintó nada');
  return Offset(
    ((l + r + 1) / 2 - image.width / 2) / scale,
    ((u + d + 1) / 2 - image.height / 2) / scale,
  );
}

void main() {
  // Dibujos que de por sí no llenan parejo su cuadro: el avión, la carpeta…
  const uneven = {
    'send',
    'folder',
    'cloudUpload',
    'aArrowDown',
    'aArrowUp',
    'key',
  };

  testWidgets('los íconos quedan al centro de su cuadro', (t) async {
    await loadFonts(t);
    final icons = {
      for (final m in RegExp(
        r'const (\w+) = IconData\(0x(\w+)',
      ).allMatches(File('lib/ui/icons.dart').readAsStringSync()))
        m[1]!: int.parse(m[2]!, radix: 16),
    };
    expect(icons.length, greaterThan(50));
    for (final MapEntry(key: name, value: code) in icons.entries) {
      final key = ValueKey(name);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: Icon(
                // ignore: non_const_argument_for_const_parameter
                IconData(code, fontFamily: 'Lucide'),
                size: 20,
                color: const Color(0xFF000000),
              ),
            ),
          ),
        ),
      );
      final off = await _off(t, key);
      final most = uneven.contains(name) ? 1.0 : .25;
      expect(off.dx.abs(), lessThan(most), reason: '$name: $off');
      expect(off.dy.abs(), lessThan(most), reason: '$name: $off');
    }
  });

  testWidgets('los botones redondos centran su ícono', (t) async {
    await loadFonts(t);
    final buttons = {
      'atrás': const RoundButton.back(),
      'agregar': RoundButton(icon: Ic.plus, tooltip: 'a', onPressed: () {}),
      'menú': RoundButton.of(
        PopupMenuButton<int>(
          icon: const Icon(Ic.ellipsis, size: 20),
          itemBuilder: (_) => const [],
        ),
      ),
    };
    for (final MapEntry(key: name, value: button) in buttons.entries) {
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Center(child: button),
        ),
      );
      final circle = t.getRect(find.byType(RoundButton));
      expect(circle.size, const Size(44, 44), reason: name);
      final icon = t.getRect(find.byType(Icon));
      expect(
        (icon.center - circle.center).distance,
        lessThan(.1),
        reason: name,
      );
    }
  });
}
