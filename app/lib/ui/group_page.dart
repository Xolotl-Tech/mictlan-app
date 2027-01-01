import 'package:material_ui/material_ui.dart';

import '../data/server_store.dart';
import '../l10n.dart';
import '../panels/models.dart';
import 'icons.dart';
import 'parts.dart';
import 'theme.dart';
import 'widgets.dart';

/// Crea un grupo o cambia su nombre y sus servidores.
class GroupPage extends StatefulWidget {
  const GroupPage({
    super.key,
    required this.store,
    this.group,
    this.selected = const {},
  });
  final ServerStore store;

  /// Null al crear uno nuevo.
  final ServerGroup? group;

  /// Servidores ya marcados en uno nuevo.
  final Set<String> selected;

  @override
  State<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<GroupPage> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.group?.name);
  late final _servers = {...widget.group?.servers ?? widget.selected};
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _check(String? text) {
    final name = (text ?? '').trim();
    if (name.isEmpty) return tr('Escribe un nombre.');
    final taken = widget.store.groups.value.any(
      (g) =>
          g.id != widget.group?.id &&
          g.name.toLowerCase() == name.toLowerCase(),
    );
    return taken ? tr('Ya tienes un grupo con ese nombre.') : null;
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.saveGroup(
        ServerGroup(
          id:
              widget.group?.id ??
              DateTime.now().microsecondsSinceEpoch.toString(),
          name: _name.text.trim(),
          servers: _servers,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = tr('No se pudo guardar en el almacén seguro del teléfono.');
        });
      }
    }
  }

  String? _elsewhere(ServerConfig s) {
    final g = widget.store.groupOf(s.id);
    return g == null || g.id == widget.group?.id
        ? null
        : tr('Ahora está en {0}', [g.name]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final servers = widget.store.servers;
    return BigPage(
      title: widget.group == null ? tr('Nuevo grupo') : tr('Editar grupo'),
      body: Form(
        key: _form,
        child: SingleChildScrollView(
          padding: listPadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _name,
                autofocus: widget.group == null,
                maxLength: 40,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: tr('Nombre del grupo'),
                  hintText: tr('Cliente, empresa o proyecto'),
                  counterText: '',
                ),
                validator: _check,
              ),
              if (servers.isNotEmpty) ...[
                Section(tr('Servidores')),
                Group(
                  children: [
                    for (final s in servers)
                      CheckboxListTile(
                        title: Text(s.name),
                        subtitle: Text(_elsewhere(s) ?? s.place),
                        value: _servers.contains(s.id),
                        onChanged: _busy
                            ? null
                            : (on) => setState(
                                () => on!
                                    ? _servers.add(s.id)
                                    : _servers.remove(s.id),
                              ),
                      ),
                  ],
                ),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: 16),
                Text(
                  error,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    widget.group == null ? tr('Crear grupo') : tr('Guardar'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> confirmRemoveGroup(
  BuildContext context,
  ServerStore store,
  ServerGroup group,
) async {
  final ok = await confirm(
    context,
    title: tr('¿Borrar {0}?', [group.name]),
    body: tr('Solo se borra el grupo. Sus servidores se quedan en la app.'),
    action: tr('Borrar grupo'),
    destructive: true,
  );
  if (ok) await store.removeGroup(group.id);
}

/// Pregunta a qué grupo va el servidor, y lo mueve.
Future<void> chooseGroup(
  BuildContext context,
  ServerStore store,
  ServerConfig server,
) async {
  final navigator = Navigator.of(context);
  final groups = store.groups.value;
  Future<void> create() => navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => GroupPage(store: store, selected: {server.id}),
    ),
  );
  if (groups.isEmpty) return create();
  final current = store.groupOf(server.id)?.id;
  final chosen = await showDialog<Future<void> Function()>(
    context: context,
    builder: (context) {
      Widget option(String text, Future<void> Function() go, {bool? on}) =>
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            title: Text(text),
            selected: on ?? false,
            selectedColor: StatusColors.of(context).accent,
            trailing: on ?? false ? const Icon(Ic.circleCheck, size: 20) : null,
            onTap: () => Navigator.pop(context, go),
          );
      return SimpleDialog(
        title: Text(tr('Mover a un grupo')),
        children: [
          for (final g in groups)
            option(
              g.name,
              () => store.assign(server.id, g.id),
              on: g.id == current,
            ),
          option(
            tr('Sin grupo'),
            () => store.assign(server.id, null),
            on: current == null,
          ),
          option(tr('Nuevo grupo'), create),
        ],
      );
    },
  );
  await chosen?.call();
}
