/// Tipos comunes a cualquier panel. La interfaz solo conoce estos.
library;

import 'link.dart';
import '../l10n.dart';

enum PanelKind {
  aapanel('aaPanel'),
  tezcapanel('Tezcapanel');

  const PanelKind(this.label);
  final String label;
}

class ServerConfig {
  const ServerConfig({
    required this.id,
    required this.name,
    required this.kind,
    required this.origin,
    this.user = '',
    required this.secret,
    this.pinnedCert,
    this.link,
  });

  final String id;
  final String name;
  final PanelKind kind;

  /// Esquema, host y puerto, sin ruta: `https://203.0.113.5:8888`.
  final Uri origin;

  /// Correo (solo Tezcapanel).
  final String user;

  /// Clave de API (aaPanel) o contraseña (Tezcapanel). Vacía si Mictlan firma
  /// las peticiones en el servidor.
  final String secret;

  /// SHA-256 del certificado autofirmado que el usuario aceptó.
  final String? pinnedCert;

  /// Si no es nulo, se llega al panel por Mictlan y no por [origin].
  final PanelLink? link;

  /// El servidor pone la clave de API; el teléfono no la tiene.
  bool get signedByServer =>
      kind == PanelKind.aapanel && link != null && secret.isEmpty;

  String get place => link == null ? origin.host : tr('Enlace remoto');

  ServerConfig withCert(String fingerprint) => _with(pinnedCert: fingerprint);

  ServerConfig withName(String name) => _with(name: name);

  ServerConfig _with({String? name, String? pinnedCert}) => ServerConfig(
    id: id,
    name: name ?? this.name,
    kind: kind,
    origin: origin,
    user: user,
    secret: secret,
    pinnedCert: pinnedCert ?? this.pinnedCert,
    link: link,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'origin': origin.toString(),
    'user': user,
    'secret': secret,
    'pinnedCert': pinnedCert,
    if (link != null) 'link': link!.toJson(),
  };

  factory ServerConfig.fromJson(Map<String, dynamic> j) => ServerConfig(
    id: j['id'] as String,
    name: j['name'] as String,
    kind: PanelKind.values.byName(j['kind'] as String),
    origin: Uri.parse(j['origin'] as String),
    user: j['user'] as String? ?? '',
    secret: j['secret'] as String,
    pinnedCert: j['pinnedCert'] as String?,
    link: j['link'] is Map
        ? PanelLink.fromJson((j['link'] as Map).cast<String, dynamic>())
        : null,
  );

  /// Acepta lo que la gente pega: con o sin `https://`, con la ruta de
  /// entrada de aaPanel al final, con espacios. Devuelve null si no hay host.
  static Uri? parseOrigin(String input, {String defaultScheme = 'https'}) {
    var text = input.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = '$defaultScheme://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'https' && uri.scheme != 'http') return null;
    if (uri.host.contains(RegExp(r'[\s%]'))) return null;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
  }
}

class Metrics {
  const Metrics({
    required this.hostname,
    required this.os,
    required this.uptime,
    required this.cpuPercent,
    required this.cpuCores,
    required this.memUsedBytes,
    required this.memTotalBytes,
    required this.disks,
    this.load,
    this.upKBps,
    this.downKBps,
  });

  final String hostname;
  final String os;
  final String uptime;
  final double cpuPercent;
  final int cpuCores;
  final double memUsedBytes;
  final double memTotalBytes;
  final List<DiskUsage> disks;

  /// Carga a 1, 5 y 15 minutos. Tezcapanel no la publica.
  final List<double>? load;
  final double? upKBps;
  final double? downKBps;

  double get memPercent =>
      memTotalBytes <= 0 ? 0 : memUsedBytes / memTotalBytes * 100;

  DiskUsage? get rootDisk {
    for (final d in disks) {
      if (d.path == '/') return d;
    }
    return disks.isEmpty ? null : disks.first;
  }
}

class DiskUsage {
  const DiskUsage({
    required this.path,
    required this.percent,
    required this.used,
    required this.total,
  });
  final String path;
  final double percent;
  final String used;
  final String total;
}

enum ServiceAction {
  start('Iniciar', 'start'),
  stop('Detener', 'stop'),
  restart('Reiniciar', 'restart');

  const ServiceAction(this._label, this.verb);
  final String _label;
  String get label => tr(_label);
  final String verb;
}

class PanelService {
  const PanelService({
    required this.id,
    required this.label,
    required this.running,
    this.version = '',
  });

  /// Nombre que entiende el panel al ejecutar una acción.
  final String id;
  final String label;
  final bool running;
  final String version;
}

/// Con qué está hecho un sitio, en el orden en que se enseñan.
enum SiteTech {
  wordpress('WordPress'),
  php('PHP'),
  node('Node.js'),
  python('Python'),
  go('Go'),
  java('Java'),
  docker('Docker'),
  proxy('Proxy inverso'),
  static('Estático');

  const SiteTech(this._label);
  final String _label;

  String get label => switch (this) {
    proxy => tr('Proxy inverso'),
    static => tr('Estático'),
    _ => _label,
  };
}

class Site {
  const Site({
    required this.id,
    required this.name,
    required this.path,
    required this.active,
    this.tech = SiteTech.php,
    this.runtime = '',
    this.detail = '',
    this.sslExpires,
    this.project = false,
    this.canToggle = true,
  });
  final String id;
  final String name;
  final String path;

  /// Cuándo vence su certificado, si el panel lo dice.
  final DateTime? sslExpires;
  final bool active;
  final SiteTech tech;

  /// La versión con la que corre, por ejemplo `PHP 8.2`.
  final String runtime;
  final String detail;

  /// Un proyecto del panel (Node, Python…): un programa que se prende y se
  /// apaga, no un sitio que se pausa.
  final bool project;

  /// Falso si el panel no sabe prenderlo, o no dijo si está corriendo.
  final bool canToggle;

  /// Lo que el servidor averiguó viendo el sitio, que el panel no sabe. De un
  /// proyecto el panel sí sabe qué es.
  Site seenAs(SiteTech? seen) {
    if (seen == null || seen == tech) return this;
    if (project && tech != SiteTech.proxy) return this;
    return Site(
      id: id,
      name: name,
      path: path,
      active: active,
      tech: seen,
      runtime: seen == SiteTech.wordpress ? runtime : '',
      detail: detail,
      sslExpires: sslExpires,
      project: project,
      canToggle: canToggle,
    );
  }
}

class PanelDatabase {
  const PanelDatabase({
    required this.id,
    required this.name,
    required this.user,
    this.detail = '',
  });
  final String id;
  final String name;
  final String user;
  final String detail;
}
