import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../panels/panel_http.dart';
import '../panels/server_logs.dart';
import 'server_page.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';

/// Una página que solo enseña un registro.
class LogPage extends StatelessWidget {
  const LogPage({
    super.key,
    required this.title,
    required this.name,
    required this.load,
    required this.onUntrusted,
    this.empty = 'No ha escrito nada.',
  });
  final String title;

  /// De quién es el registro.
  final String name;
  final String empty;
  final Future<List<LogLine>> Function() load;
  final Future<void> Function(UntrustedCertificate) onUntrusted;

  @override
  Widget build(BuildContext context) => BigPage(
    title: title,
    body: Loader<List<LogLine>>(
      load: load,
      onUntrusted: onUntrusted,
      builder: (_, lines, reload) => LogView(
        title: name,
        lines: lines,
        problem: tr(empty),
        reload: reload,
      ),
    ),
  );
}

/// Las líneas de un registro, con botones para copiarlas y actualizarlas.
class LogView extends StatelessWidget {
  const LogView({
    super.key,
    required this.title,
    required this.lines,
    required this.reload,
    this.problem,
  });
  final String title;
  final List<LogLine> lines;

  /// Qué decir si no hay líneas.
  final String? problem;
  final Future<void> Function() reload;

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(
      ClipboardData(text: lines.map((l) => l.text).join('\n')),
    );
    messenger.showSnackBar(SnackBar(content: Text(tr('Registros copiados.'))));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleSmall),
            ),
            if (lines.isNotEmpty)
              IconButton(
                tooltip: tr('Copiar registros'),
                icon: const Icon(Ic.copy, size: 20),
                onPressed: () => _copy(context),
              ),
            IconButton(
              tooltip: tr('Actualizar'),
              icon: const Icon(Ic.refreshCw, size: 20),
              onPressed: reload,
            ),
          ],
        ),
      ),
      Expanded(
        child: lines.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(problem ?? tr('No ha escrito nada.')),
              )
            : _Lines(lines),
      ),
    ],
  );
}

/// Lo último queda abajo, y ahí empieza la vista.
class _Lines extends StatelessWidget {
  const _Lines(this.lines);
  final List<LogLine> lines;

  static String _clock(DateTime t) =>
      [t.hour, t.minute, t.second].map((v) => '$v'.padLeft(2, '0')).join(':');

  static bool _sameDay(DateTime? a, DateTime? b) =>
      a?.year == b?.year && a?.month == b?.month && a?.day == b?.day;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: ['Menlo', 'Courier'],
      fontSize: 12,
      height: 1.4,
      color: scheme.onSurface,
    );
    final soft = style.copyWith(color: scheme.onSurfaceVariant);
    return Align(
      alignment: Alignment.topCenter,
      child: ListView.builder(
        reverse: true,
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        itemCount: lines.length,
        itemBuilder: (_, n) {
          final i = lines.length - 1 - n;
          final l = lines[i];
          final t = l.time;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (t != null && (i == 0 || !_sameDay(lines[i - 1].time, t)))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(formatDate(t), style: soft),
                ),
              Text.rich(
                TextSpan(
                  children: [
                    if (t != null) TextSpan(text: '${_clock(t)} ', style: soft),
                    TextSpan(text: l.text),
                  ],
                ),
                style: style,
              ),
            ],
          );
        },
      ),
    );
  }
}
