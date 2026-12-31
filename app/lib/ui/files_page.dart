import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../panels/files.dart';
import '../panels/panel_http.dart';
import '../panels/tezcapanel_client.dart' show formatBytes;
import 'alerts_page.dart' show formatWhen;
import 'server_page.dart';
import 'widgets.dart';
import '../l10n.dart';

/// Entrega un archivo ya descargado; las pruebas lo sustituyen.
typedef ShareFile = Future<void> Function(File file, Rect origin);

Future<void> _share(File file, Rect origin) async {
  await SharePlus.instance.share(
    ShareParams(files: [XFile(file.path)], sharePositionOrigin: origin),
  );
}

/// Una carpeta del servidor. Cada subcarpeta es otra página encima.
class FilesPage extends StatefulWidget {
  const FilesPage({
    super.key,
    required this.client,
    required this.onUntrusted,
    this.path = '/www/wwwroot',
    this.ownClient = false,
    this.share = _share,
  });
  final FilesClient client;
  final Future<void> Function(UntrustedCertificate) onUntrusted;
  final String path;

  /// La primera página cierra la conexión al salir; las demás la usan.
  final bool ownClient;
  final ShareFile share;

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  bool _hidden = false;

  @override
  void dispose() {
    if (widget.ownClient) widget.client.close();
    super.dispose();
  }

  void _open(String path) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => FilesPage(
        client: widget.client,
        onUntrusted: widget.onUntrusted,
        path: path,
        share: widget.share,
      ),
    ),
  );

  void _openFile(String path, FileEntry e) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => FilePage(
        client: widget.client,
        onUntrusted: widget.onUntrusted,
        path: path,
        entry: e,
        share: widget.share,
      ),
    ),
  );

  /// Si los sitios están en otra carpeta, se empieza en la raíz.
  Future<Folder> _load() async {
    try {
      return await widget.client.list(widget.path);
    } on PanelException {
      if (!widget.ownClient) rethrow;
      return widget.client.list('/');
    }
  }

  static String _join(String dir, String name) =>
      dir == '/' ? '/$name' : '$dir/$name';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Archivos')),
        actions: [
          IconButton(
            tooltip: _hidden
                ? tr('Esconder los ocultos')
                : tr('Ver los ocultos'),
            icon: Icon(
              _hidden
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
            onPressed: () => setState(() => _hidden = !_hidden),
          ),
        ],
      ),
      body: Loader<Folder>(
        load: _load,
        onUntrusted: widget.onUntrusted,
        builder: (context, folder, _) {
          final list = [
            for (final e in folder.entries)
              if (_hidden || !e.name.startsWith('.')) e,
          ];
          final slash = folder.path.lastIndexOf('/');
          return ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: list.length + 2,
            itemBuilder: (context, i) {
              if (i == 0) {
                return ListTile(
                  title: Text(folder.path, style: theme.textTheme.titleSmall),
                  trailing: folder.path == '/'
                      ? null
                      : IconButton(
                          tooltip: tr('Carpeta de arriba'),
                          icon: const Icon(Icons.arrow_upward),
                          onPressed: () => _open(
                            slash <= 0 ? '/' : folder.path.substring(0, slash),
                          ),
                        ),
                );
              }
              if (i == list.length + 1) {
                final hidden = folder.entries.length - list.length;
                final notes = [
                  if (list.isEmpty) tr('Esta carpeta está vacía.'),
                  if (hidden > 0)
                    hidden == 1
                        ? tr('Hay 1 archivo oculto.')
                        : tr('Hay {0} ocultos.', [hidden]),
                  if (folder.more)
                    tr('Hay más de los que caben en esta lista.'),
                ];
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    notes.join(' '),
                    style: theme.textTheme.bodySmall,
                  ),
                );
              }
              final e = list[i - 1];
              final path = _join(folder.path, e.name);
              return ListTile(
                leading: Icon(
                  e.dir ? Icons.folder : Icons.insert_drive_file_outlined,
                  color: e.dir ? theme.colorScheme.primary : null,
                ),
                title: Text(e.name),
                subtitle: Text(
                  [
                    if (!e.dir) formatBytes(e.size.toDouble()),
                    formatWhen(e.time, now),
                  ].join(', '),
                ),
                onTap: () => e.dir ? _open(path) : _openFile(path, e),
              );
            },
          );
        },
      ),
    );
  }
}

/// Un archivo: su texto, si lo tiene, y el botón para bajarlo.
class FilePage extends StatefulWidget {
  const FilePage({
    super.key,
    required this.client,
    required this.onUntrusted,
    required this.path,
    required this.entry,
    required this.share,
  });
  final FilesClient client;
  final Future<void> Function(UntrustedCertificate) onUntrusted;
  final String path;
  final FileEntry entry;
  final ShareFile share;

  @override
  State<FilePage> createState() => _FilePageState();
}

class _FilePageState extends State<FilePage> {
  final _button = GlobalKey();
  int? _got;
  bool _canceled = false;

  @override
  void dispose() {
    _canceled = true;
    super.dispose();
  }

  Future<void> _download() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _got = 0;
      _canceled = false;
    });
    Directory? dir;
    try {
      dir = await Directory.systemTemp.createTemp('mictlan');
      final file = File('${dir.path}/${widget.entry.name}');
      await widget.client.download(
        widget.path,
        file,
        canceled: () => _canceled,
        progress: (n) {
          // Un aviso por cada uno por ciento basta.
          final step = widget.entry.size ~/ 100;
          if (mounted && (n - (_got ?? 0) > step)) setState(() => _got = n);
        },
      );
      if (!mounted) return;
      final box = _button.currentContext?.findRenderObject() as RenderBox?;
      await widget.share(
        file,
        box == null
            ? const Rect.fromLTWH(0, 0, 1, 1)
            : box.localToGlobal(Offset.zero) & box.size,
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(describeError(e))));
      }
    } finally {
      // Al compartir se hace una copia: esta ya no hace falta.
      unawaited(dir?.delete(recursive: true).catchError((_) => dir!));
      if (mounted) setState(() => _got = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = widget.entry.size;
    return Scaffold(
      appBar: AppBar(title: Text(widget.entry.name)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Loader<FileText>(
              load: () => widget.client.view(widget.path),
              onUntrusted: widget.onUntrusted,
              builder: (context, file, _) => file.binary
                  ? MessageView(
                      icon: Icons.insert_drive_file_outlined,
                      text: tr('No es texto. Descárgalo para abrirlo.'),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      children: [
                        if (file.cut)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              tr(
                                'Es largo: aquí solo está el principio. Descárgalo para verlo completo.',
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        SelectableText(
                          file.text.isEmpty ? tr('Está vacío.') : file.text,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontFamilyFallback: ['Menlo', 'Courier'],
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: _got == null
                  ? FilledButton.icon(
                      key: _button,
                      onPressed: _download,
                      icon: const Icon(Icons.download),
                      label: Text(
                        tr('Descargar, {0}', [formatBytes(size.toDouble())]),
                      ),
                    )
                  : Row(
                      key: _button,
                      children: [
                        Expanded(
                          child: LinearProgressIndicator(
                            value: size == 0 ? null : _got! / size,
                            semanticsLabel: tr('Descargando'),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _canceled = true,
                          child: Text(tr('Cancelar')),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
