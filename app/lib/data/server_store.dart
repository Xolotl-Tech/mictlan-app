import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../panels/models.dart';

/// Legible con el teléfono bloqueado, una vez desbloqueado tras encenderlo:
/// sin eso, iOS no dejaría revisar las alertas en segundo plano. No sale del
/// teléfono en las copias de seguridad.
const secureStorage = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
);

/// Un grupo de servidores con el nombre que le puso el usuario: un cliente,
/// una empresa, un proyecto. La app no trae ninguno.
class ServerGroup {
  const ServerGroup({
    required this.id,
    required this.name,
    this.servers = const {},
  });
  final String id;
  final String name;

  /// Los id de sus servidores. Cada servidor está en un grupo o en ninguno.
  final Set<String> servers;

  ServerGroup withServers(Set<String> servers) =>
      ServerGroup(id: id, name: name, servers: servers);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'servers': [...servers],
  };

  factory ServerGroup.fromJson(Map<String, dynamic> j) => ServerGroup(
    id: j['id'] as String,
    name: j['name'] as String,
    servers: {...(j['servers'] as List).cast<String>()},
  );
}

/// Servidores guardados. Todo, incluidas las claves, vive en el llavero de
/// iOS o cifrado con Android Keystore; nada sale del teléfono.
class ServerStore extends ChangeNotifier {
  ServerStore([this._storage = secureStorage]);

  static const _key = 'servers_v1';

  /// Aparte de los servidores: nada que pase con los grupos los toca, y una
  /// versión anterior de la app los sigue leyendo igual.
  static const _groupsKey = 'groups_v1';
  final FlutterSecureStorage _storage;
  List<ServerConfig> _servers = const [];

  List<ServerConfig> get servers => _servers;

  /// Los grupos, en el orden que eligió el usuario. Avisan por su cuenta: al
  /// cambiar uno no hay que volver a conectar las alertas.
  final groups = ValueNotifier<List<ServerGroup>>(const []);

  Future<void>? _last;

  /// Uno a la vez: leer a mitad de una escritura dejaría en pantalla la lista
  /// de antes, y lo siguiente que se guarde borraría lo nuevo.
  Future<void> _queue(Future<void> Function() job) {
    final next = switch (_last) {
      final last? => last.then((_) => job(), onError: (_) => job()),
      null => job(),
    };
    _last = next;
    return next.whenComplete(() {
      if (identical(_last, next)) _last = null;
    });
  }

  Future<void> load() => _queue(() async {
    final raw = await _storage.read(key: _key);
    final rawGroups = await _storage.read(key: _groupsKey);
    if (raw != null) {
      _servers = [
        for (final j in jsonDecode(raw) as List)
          ServerConfig.fromJson((j as Map).cast<String, dynamic>()),
      ];
    }
    if (rawGroups != null) {
      try {
        groups.value = [
          for (final j in jsonDecode(rawGroups) as List)
            ServerGroup.fromJson((j as Map).cast<String, dynamic>()),
        ];
      } catch (_) {
        // Sin los grupos, los servidores se ven igual.
      }
    }
    notifyListeners();
  });

  /// Vuelve a escribir la lista para que lo guardado por versiones anteriores
  /// se pueda leer con el teléfono bloqueado.
  Future<void> migrate() => _queue(() async {
    if (_servers.isNotEmpty) await _write(_servers);
  });

  /// Agrega el servidor, o reemplaza el que tenga el mismo id.
  Future<void> save(ServerConfig s) => _queue(() {
    final exists = _servers.any((e) => e.id == s.id);
    return _write(
      exists
          ? [for (final e in _servers) e.id == s.id ? s : e]
          : [..._servers, s],
    );
  });

  /// Cambia solo cómo lo llama la app. Todo lo demás queda como estaba.
  Future<void> rename(String id, String name) => _queue(
    () => _write([for (final e in _servers) e.id == id ? e.withName(name) : e]),
  );

  Future<void> remove(String id) => _queue(() async {
    await _write([
      for (final e in _servers)
        if (e.id != id) e,
    ]);
    if (groupOf(id) != null) await _writeGroups(_without({id}));
  });

  ServerGroup? groupOf(String server) {
    for (final g in groups.value) {
      if (g.servers.contains(server)) return g;
    }
    return null;
  }

  /// Agrega el grupo, o reemplaza el que tenga el mismo id. Sus servidores
  /// salen del grupo en que estaban.
  Future<void> saveGroup(ServerGroup group) => _queue(() {
    final others = _without(group.servers);
    return _writeGroups(
      others.any((g) => g.id == group.id)
          ? [for (final g in others) g.id == group.id ? group : g]
          : [...others, group],
    );
  });

  /// Borra el grupo; sus servidores se quedan, sin grupo.
  Future<void> removeGroup(String id) => _queue(
    () => _writeGroups([
      for (final g in groups.value)
        if (g.id != id) g,
    ]),
  );

  /// Pone el servidor en ese grupo, o en ninguno si es nulo.
  Future<void> assign(String server, String? group) => _queue(
    () => _writeGroups([
      for (final g in _without({server}))
        g.id == group ? g.withServers({...g.servers, server}) : g,
    ]),
  );

  /// Sube el grupo un lugar, o lo baja.
  Future<void> moveGroup(String id, {required bool up}) => _queue(() async {
    final next = [...groups.value];
    final from = next.indexWhere((g) => g.id == id);
    final to = up ? from - 1 : from + 1;
    if (from < 0 || to < 0 || to >= next.length) return;
    next.insert(to, next.removeAt(from));
    await _writeGroups(next);
  });

  List<ServerGroup> _without(Set<String> servers) => [
    for (final g in groups.value) g.withServers(g.servers.difference(servers)),
  ];

  Future<void> _writeGroups(List<ServerGroup> next) async {
    await _storage.write(
      key: _groupsKey,
      value: jsonEncode([for (final g in next) g.toJson()]),
    );
    groups.value = next;
  }

  // Primero a disco: si falla, la lista en pantalla no miente.
  Future<void> _write(List<ServerConfig> next) async {
    await _storage.write(
      key: _key,
      value: jsonEncode([for (final s in next) s.toJson()]),
    );
    _servers = next;
    notifyListeners();
  }
}
