/// Una línea de un registro del servidor.
class LogLine {
  const LogLine(this.text, {this.time});

  factory LogLine.fromJson(Map<String, Object?> j) => LogLine(
    j['text']! as String,
    time: switch (j['t']) {
      final int t => DateTime.fromMillisecondsSinceEpoch(t * 1000),
      _ => null,
    },
  );

  final String text;
  final DateTime? time;
}

/// Tarea programada en el panel. Aquí solo se consulta.
class PanelTask {
  const PanelTask({
    required this.id,
    required this.name,
    this.kind = '',
    this.when = '',
    this.active = true,
    this.last,
  });

  factory PanelTask.fromJson(Map<String, Object?> j) => PanelTask(
    id: j['id']! as String,
    name: j['name']! as String,
    kind: j['kind'] as String? ?? '',
    when: j['when'] as String? ?? '',
    active: j['active'] == true,
    last: switch (j['last']) {
      final int t => DateTime.fromMillisecondsSinceEpoch(t * 1000),
      _ => null,
    },
  );

  final String id;
  final String name;

  /// Como lo llama aaPanel: toShell, database, site…
  final String kind;

  /// Cada cuánto corre, o vacío si el servidor no lo entendió.
  final String when;
  final bool active;
  final DateTime? last;

  String get kindLabel => switch (kind) {
    'site' => 'Respaldo de sitios',
    'database' || 'enterpriseBackup' => 'Respaldo de bases de datos',
    'path' => 'Respaldo de una carpeta',
    'logs' => 'Recorte de registros',
    'toShell' || 'toFile' || 'toPython' => 'Script',
    'toUrl' || 'to_post' => 'Visita a una dirección',
    'rememory' => 'Liberar memoria',
    'webshell' => 'Búsqueda de código malicioso',
    'syncTime' => 'Ajuste de la hora',
    _ => '',
  };
}
