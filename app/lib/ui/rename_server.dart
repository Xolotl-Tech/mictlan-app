import 'package:material_ui/material_ui.dart';

import '../data/server_store.dart';
import '../l10n.dart';
import '../panels/models.dart';

/// Pide otro nombre para el servidor y lo guarda. No se conecta: se puede
/// cambiar aunque el servidor esté apagado.
Future<void> renameServer(
  BuildContext context,
  ServerStore store,
  ServerConfig server,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _RenameDialog(server.name),
  );
  if (name == null || name == server.name) return;
  try {
    await store.rename(server.id, name);
  } catch (_) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tr('No se pudo guardar en el almacén seguro del teléfono.'),
        ),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog(this.name);
  final String name;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  final _field = GlobalKey<FormFieldState<String>>();
  // Marcado entero, para escribir el nuevo encima.
  late final _name = TextEditingController(
    text: widget.name,
  )..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (_field.currentState!.validate()) {
      Navigator.pop(context, _name.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(tr('Cambiar nombre')),
    content: TextFormField(
      key: _field,
      controller: _name,
      autofocus: true,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.done,
      onFieldSubmitted: (_) => _save(),
      decoration: InputDecoration(
        labelText: tr('Nombre en la app'),
        helperText: tr('El nombre del servidor real no cambia.'),
      ),
      validator: (v) =>
          (v ?? '').trim().isEmpty ? tr('Escribe un nombre.') : null,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Cancelar')),
      ),
      FilledButton(onPressed: _save, child: Text(tr('Guardar'))),
    ],
  );
}
