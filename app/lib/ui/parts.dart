import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import 'icons.dart';
import 'theme.dart';

/// Pantalla con los botones arriba y el título en grande debajo. Al deslizar,
/// el título pasa a la barra.
class BigPage extends StatefulWidget {
  const BigPage({
    super.key,
    required this.title,
    required this.body,
    this.over,
    this.actions = const [],
    this.leading,
    this.bottomBar,
    this.compact = false,
  });
  final String title;

  /// Línea pequeña sobre el título: de qué servidor se habla.
  final String? over;
  final Widget body;
  final List<Widget> actions;

  /// En lugar del botón de volver.
  final Widget? leading;
  final Widget? bottomBar;

  /// El título siempre en la barra, donde el contenido necesita la pantalla.
  final bool compact;

  @override
  State<BigPage> createState() => _BigPageState();
}

class _BigPageState extends State<BigPage> {
  bool _small = false;

  bool _onScroll(ScrollNotification n) {
    final m = n.metrics;
    // Los registros empiezan por abajo, y los campos de texto también ruedan.
    if (m.axisDirection != AxisDirection.down) {
      return false;
    }
    // Si apenas se pasa de la pantalla, quitar el título ya la haría caber.
    final small = m.maxScrollExtent > 120 && m.pixels > (_small ? 0 : 24);
    if (small != _small && m.viewportDimension > 200) {
      setState(() => _small = small);
    }
    return false;
  }

  @override
  void didUpdateWidget(BigPage old) {
    super.didUpdateWidget(old);
    // Otra pestaña empieza desde arriba.
    if (old.title != widget.title) _small = false;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final small = _small || widget.compact;
    return Scaffold(
      extendBody: true,
      bottomNavigationBar: widget.bottomBar,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    if (widget.leading case final leading?)
                      leading
                    else if (canPop)
                      const RoundButton.back(),
                    const SizedBox(width: 12),
                    Expanded(
                      child: small && widget.leading == null
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.title,
                                  style: text.titleMedium,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (widget.over case final over?)
                                  Text(
                                    over,
                                    style: text.bodySmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            )
                          : const SizedBox.shrink(),
                    ),
                    for (final a in widget.actions)
                      Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: a,
                      ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topLeft,
              child: small
                  ? const SizedBox(height: 10, width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (widget.over case final over?)
                            Text(
                              over,
                              style: text.bodySmall?.copyWith(fontSize: 14),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          Semantics(
                            header: true,
                            child: Text(
                              widget.title,
                              style: text.headlineLarge,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: widget.body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<BoxShadow> _lift(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const [
        BoxShadow(color: Color(0x0FFFFFFF), spreadRadius: 1),
        BoxShadow(
          color: Color(0x66000000),
          blurRadius: 24,
          offset: Offset(0, 8),
        ),
      ]
    : const [
        BoxShadow(color: Color(0x0A14161A), spreadRadius: 1),
        BoxShadow(
          color: Color(0x1A14161A),
          blurRadius: 20,
          offset: Offset(0, 6),
        ),
      ];

/// Botón redondo de la barra de arriba.
class RoundButton extends StatelessWidget {
  const RoundButton({
    super.key,
    required IconData this.icon,
    required String this.tooltip,
    required this.onPressed,
  }) : child = null;

  const RoundButton.back({super.key})
    : icon = null,
      tooltip = null,
      onPressed = null,
      child = const BackButton();

  /// Para un menú, que trae su propio botón.
  const RoundButton.of(Widget this.child, {super.key})
    : icon = null,
      tooltip = null,
      onPressed = null;

  final IconData? icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final Widget? child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: StatusColors.of(context).raised,
      boxShadow: _lift(context),
    ),
    child: Material(
      type: MaterialType.transparency,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: SizedBox.square(
        dimension: 44,
        child:
            child ??
            IconButton(
              tooltip: tooltip,
              icon: Icon(icon, size: 20),
              onPressed: onPressed,
            ),
      ),
    ),
  );
}

class BarItem {
  const BarItem(this.icon, this.label);
  final IconData icon;
  final String label;
}

/// Las secciones de un servidor, en una barra que flota sobre la lista.
class FloatingBar extends StatelessWidget {
  const FloatingBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
  });
  final List<BarItem> items;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = StatusColors.of(context);
    const radius = BorderRadius.all(Radius.circular(32));
    final back = theme.scaffoldBackgroundColor;
    final bar = SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: _lift(context),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Material(
                color: colors.raised.withValues(alpha: .9),
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.2,
                    child: Row(
                      children: [
                        for (final (i, item) in items.indexed)
                          Expanded(
                            child: Semantics(
                              selected: i == selected,
                              button: true,
                              child: InkWell(
                                borderRadius: radius,
                                onTap: () => onSelect(i),
                                child: Container(
                                  constraints: const BoxConstraints(
                                    minHeight: 54,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: radius,
                                    color: i == selected
                                        ? scheme.secondaryContainer
                                        : null,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        item.icon,
                                        size: 21,
                                        color: i == selected
                                            ? colors.accent
                                            : scheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        item.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              fontWeight: i == selected
                                                  ? FontWeight.w700
                                                  : null,
                                              color: i == selected
                                                  ? scheme.onSurface
                                                  : scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // La lista se desvanece al llegar a la barra, en vez de asomarse cortada.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          top: -28,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, .6],
                  colors: [back.withValues(alpha: 0), back],
                ),
              ),
            ),
          ),
        ),
        bar,
      ],
    );
  }
}

/// Orillas de una lista: deja libre abajo lo que tapa la barra.
EdgeInsets listPadding(BuildContext context) =>
    EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom);

/// Título de un grupo dentro de una lista.
class Section extends StatelessWidget {
  const Section(this.text, {super.key, this.first = false, this.trailing});
  final String text;
  final bool first;

  /// Un botón a la derecha, que ya trae su propio margen.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final title = Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
    final trailing = this.trailing;
    if (trailing == null) {
      return Padding(
        padding: EdgeInsets.fromLTRB(4, first ? 4 : 22, 4, 8),
        child: title,
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(4, first ? 0 : 12, 0, 0),
      child: Row(
        children: [
          Expanded(child: title),
          trailing,
        ],
      ),
    );
  }
}

/// Filas juntas en una sola tarjeta, separadas por una línea que empieza donde
/// empieza el texto.
class Group extends StatelessWidget {
  const Group({super.key, required this.children, this.inset = 16});
  final List<Widget> children;
  final double inset;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in children.indexed) ...[
          if (i > 0) Divider(indent: inset),
          c,
        ],
      ],
    ),
  );
}

/// Una fila de un [Group] demasiado largo para armarlo entero.
class GroupItem extends StatelessWidget {
  const GroupItem({
    super.key,
    required this.first,
    required this.last,
    required this.child,
    this.inset = 16,
  });
  final bool first, last;
  final double inset;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).cardTheme.color,
    clipBehavior: Clip.antiAlias,
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(first ? 14 : 0),
      bottom: Radius.circular(last ? 14 : 0),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!first) Divider(indent: inset),
        child,
      ],
    ),
  );
}

/// Ícono pequeño sobre un cuadro de color.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, this.color, {super.key});
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Icon(icon, size: 17, color: Colors.white),
  );
}

class Chevron extends StatelessWidget {
  const Chevron({super.key});

  @override
  Widget build(BuildContext context) => Icon(
    Ic.chevronRight,
    size: 17,
    color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: .7),
  );
}

/// Dónde empieza el texto en una fila con [IconTile] o con [StateIcon].
const tileInset = 60.0, stateInset = 48.0;

/// Fila que abre otra pantalla.
class LinkRow extends StatelessWidget {
  const LinkRow({
    super.key,
    required this.title,
    required this.onTap,
    this.leading,
    this.detail,
    this.trailing = const Chevron(),
  });
  final Widget? leading;
  final String title;
  final String? detail;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    minTileHeight: 52,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
    leading: leading,
    minLeadingWidth: 30,
    horizontalTitleGap: 16,
    title: Text(title),
    subtitle: detail == null ? null : Text(detail!),
    trailing: trailing,
    onTap: onTap,
  );
}

/// Fila con el estado a la izquierda, un dato arriba y el nombre debajo.
class StateRow extends StatelessWidget {
  const StateRow({
    super.key,
    required this.icon,
    required this.title,
    this.over,
    this.overEnd,
    this.children = const [],
    this.trailing,
    this.onTap,
  });
  final Widget icon;
  final String? over;
  final String? overEnd;
  final String title;
  final List<Widget> children;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 13, 14, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: over == null ? 1 : 9),
              child: SizedBox.square(dimension: 20, child: icon),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (over != null)
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      over!,
                                      style: text.bodySmall,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (overEnd != null)
                                    Text(overEnd!, style: text.bodySmall),
                                ],
                              ),
                            Text(title, style: text.titleSmall),
                          ],
                        ),
                      ),
                      if (trailing != null) ...[
                        const SizedBox(width: 8),
                        trailing!,
                      ],
                    ],
                  ),
                  ...children,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// El estado en un ícono; lo dice también a quien no ve la pantalla.
class StateIcon extends StatelessWidget {
  const StateIcon(this.icon, this.color, this.label, {super.key});

  /// [label] vacío si la fila ya lo dice con letras.
  /// [ok] nulo: ni bien ni mal, por ejemplo algo que ya terminó.
  factory StateIcon.of(BuildContext context, bool? ok, String label) {
    final c = StatusColors.of(context);
    return switch (ok) {
      true => StateIcon(Ic.circleCheck, c.ok, label),
      false => StateIcon(Ic.circleX, c.bad, label),
      null => StateIcon(
        Ic.circleMinus,
        Theme.of(context).colorScheme.onSurfaceVariant,
        label,
      ),
    };
  }
  final IconData icon;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Icon(
    icon,
    size: 20,
    color: color,
    semanticLabel: label.isEmpty ? null : label,
  );
}

/// Etiqueta redonda. Sin [color], neutra.
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color, this.icon});
  final String text;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = color ?? theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color:
            color?.withValues(alpha: .13) ??
            theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: ink),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: ink,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Barra fina de un porcentaje: gris, y de color solo si hay que atenderlo.
class Meter extends StatelessWidget {
  const Meter(this.percent, {super.key, required this.label, this.height = 4});
  final double percent;
  final String label;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: LinearProgressIndicator(
      value: (percent / 100).clamp(0, 1).toDouble(),
      minHeight: height,
      borderRadius: BorderRadius.circular(height / 2),
      color:
          StatusColors.of(context).levelOf(percent) ??
          Theme.of(context).colorScheme.onSurfaceVariant,
      semanticsLabel: label,
    ),
  );
}

/// El logo: tres servidores en pirámide. Solo sale al arrancar.
class Pyramid extends StatelessWidget {
  const Pyramid({super.key, this.width = 128});
  final double width;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Mictlan',
    image: true,
    child: CustomPaint(
      size: Size(width, width * 490 / 680),
      painter: const _PyramidPainter(),
    ),
  );
}

class _PyramidPainter extends CustomPainter {
  const _PyramidPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 680);
    final white = Paint()..color = Colors.white;
    final hole = Paint()..color = obsidian;
    for (final (i, (x, width)) in const [
      (200.0, 280.0),
      (100.0, 480.0),
      (0.0, 680.0),
    ].indexed) {
      final y = i * 172.0;
      RRect box(double x, double y, double w, double h, double r) =>
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          );
      canvas
        ..drawRRect(box(x, y, width, 146, 34), white)
        ..drawCircle(
          Offset(x + 66, y + 73),
          24,
          i == 0 ? (Paint()..color = amber) : hole,
        )
        ..drawRRect(box(x + width - 142, y + 62, 86, 22, 11), hole);
    }
  }

  @override
  bool shouldRepaint(_PyramidPainter old) => false;
}

/// Igual que la pantalla con la que el teléfono abre la app, para que no se
/// note el cambio.
class Splash extends StatelessWidget {
  const Splash({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: obsidian,
    child: Center(child: Pyramid()),
  );
}
