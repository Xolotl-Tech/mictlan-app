/// Lo que hay en el Docker del servidor. [installed] es falso si no tiene.
class DockerState {
  const DockerState({this.installed = true, this.containers = const []});

  factory DockerState.fromJson(Map<String, Object?> j) => DockerState(
    installed: j['installed'] == true,
    containers: [
      for (final c in j['containers']! as List)
        DockerContainer.fromJson((c as Map).cast()),
    ],
  );

  final bool installed;
  final List<DockerContainer> containers;
}

class DockerContainer {
  const DockerContainer({
    required this.id,
    required this.name,
    required this.image,
    required this.state,
    this.project = '',
    this.health = '',
    this.exitCode = 0,
    this.since,
    this.ports = const [],
  });

  factory DockerContainer.fromJson(Map<String, Object?> j) => DockerContainer(
    id: j['id']! as String,
    name: j['name']! as String,
    image: j['image']! as String,
    state: j['state']! as String,
    project: j['project'] as String? ?? '',
    health: j['health'] as String? ?? '',
    exitCode: j['exit'] as int? ?? 0,
    since: switch (j['since']) {
      final int s => DateTime.fromMillisecondsSinceEpoch(s * 1000),
      _ => null,
    },
    ports: [
      for (final p in j['ports'] as List? ?? const [])
        DockerPort.fromJson((p as Map).cast()),
    ],
  );

  final String id;
  final String name;
  final String image;

  /// Como lo llama Docker: running, exited, restarting, paused, created…
  final String state;

  /// Proyecto de Docker Compose, si es parte de uno.
  final String project;
  final String health;
  final int exitCode;

  /// Desde cuándo corre, o cuándo se detuvo.
  final DateTime? since;
  final List<DockerPort> ports;

  bool get active => const {'running', 'paused', 'restarting'}.contains(state);

  /// Nulo si está detenido sin que nada haya fallado.
  bool? get healthy => switch (state) {
    'running' => health != 'unhealthy',
    'paused' || 'created' => null,
    'exited' when exitCode == 0 => null,
    _ => false,
  };

  /// Detenerlo puede dejar sin conexión a la propia app.
  bool get isTunnel => '$name $image'.toLowerCase().contains('cloudflared');

  /// Sin la huella larga de la versión.
  String get shortImage => image.split('@').first;

  String status(DateTime now) {
    final ago = switch (since) {
      final s? => _ago(now.difference(s)),
      null => null,
    };
    String running(String what) => ago == null ? what : '$what desde hace $ago';
    String stopped(String what) => ago == null ? what : '$what hace $ago';
    return switch (state) {
      'running' => switch (health) {
        'unhealthy' => running('Corriendo, pero falla su revisión'),
        'starting' => 'Arrancando',
        _ => running('Corriendo'),
      },
      'restarting' => 'Se cae y vuelve a arrancar',
      'paused' => 'En pausa',
      'created' => 'Sin iniciar',
      _ when exitCode != 0 => stopped('Detenido con código $exitCode'),
      _ => stopped('Detenido'),
    };
  }

  static String _ago(Duration d) => d.inMinutes < 1
      ? 'un momento'
      : d.inHours < 1
      ? '${d.inMinutes} min'
      : d.inDays < 2
      ? '${d.inHours} h'
      : '${d.inDays} días';
}

class DockerPort {
  const DockerPort(this.public, this.private, {this.local = false});

  factory DockerPort.fromJson(Map<String, Object?> j) => DockerPort(
    j['public']! as int,
    j['private']! as int,
    local: j['local'] == true,
  );

  final int public;
  final int private;

  /// Solo se alcanza desde el mismo servidor.
  final bool local;

  String get label =>
      '${public == private ? '$public' : '$public:$private'}'
      '${local ? ' (solo local)' : ''}';
}

enum DockerAction {
  start('Iniciar'),
  stop('Detener'),
  restart('Reiniciar');

  const DockerAction(this.label);
  final String label;
}

class DockerLogLine {
  const DockerLogLine(this.text, {this.time});

  factory DockerLogLine.fromJson(Map<String, Object?> j) => DockerLogLine(
    j['text']! as String,
    time: switch (j['t']) {
      final int t => DateTime.fromMillisecondsSinceEpoch(t * 1000),
      _ => null,
    },
  );

  final String text;
  final DateTime? time;
}
