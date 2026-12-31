import 'dart:io';

import 'models.dart';
import 'panel_http.dart';
import '../l10n.dart';

class FileEntry {
  const FileEntry({
    required this.name,
    required this.dir,
    required this.size,
    required this.time,
  });
  final String name;
  final bool dir;
  final int size;
  final DateTime time;
}

class Folder {
  const Folder(this.path, this.entries, {this.more = false});
  final String path;
  final List<FileEntry> entries;

  /// Hay más de los que manda el servidor.
  final bool more;
}

class FileText {
  const FileText(this.text, {this.binary = false, this.cut = false});
  final String text;
  final bool binary;

  /// Es solo el principio.
  final bool cut;
}

/// Archivos del servidor, solo para verlos y descargarlos. Los sirve Mictlan,
/// y solo donde hay aaPanel.
class FilesClient {
  FilesClient(ServerConfig config)
    : assert(config.link != null),
      _http = PanelHttp(config),
      _base = config.link!.path('files/');

  final PanelHttp _http;
  final String _base;

  void close() => _http.close();

  Future<Folder> list(String path) async {
    final j = await _get('', path, 'entries');
    return Folder(j['path']! as String, [
      for (final e in (j['entries']! as List).cast<Map>())
        FileEntry(
          name: e['name'] as String,
          dir: e['dir'] as bool,
          size: e['size'] as int,
          time: DateTime.fromMillisecondsSinceEpoch((e['time'] as int) * 1000),
        ),
    ], more: j['more']! as bool);
  }

  /// El principio de un archivo de texto.
  Future<FileText> view(String path) async {
    final j = await _get('view', path, 'text');
    return FileText(
      j['text']! as String,
      binary: j['binary']! as bool,
      cut: j['cut']! as bool,
    );
  }

  Future<void> download(
    String path,
    File to, {
    required void Function(int bytes) progress,
    bool Function()? canceled,
  }) => _http.download(
    '${_base}download',
    to,
    query: {'path': path},
    progress: progress,
    canceled: canceled,
  );

  Future<Map<String, Object?>> _get(
    String what,
    String path,
    String field,
  ) async {
    final body = (await _http.send(
      'GET',
      '$_base$what',
      query: {'path': path},
    )).json;
    if (body is Map) {
      if (body.containsKey(field)) return body.cast();
      if (body['error'] case final String error) {
        throw PanelException(trServer(error));
      }
    }
    throw PanelException(
      tr(
        'Tu servidor tiene una versión anterior de Mictlan. Actualiza el plugin para ver los archivos.',
      ),
    );
  }
}
