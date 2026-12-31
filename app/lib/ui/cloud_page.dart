import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/backup_keys.dart';
import '../data/guarded.dart';
import '../panels/backups.dart';
import '../panels/panel_http.dart';
import '../panels/tezcapanel_client.dart' show formatBytes;
import 'alerts_page.dart' show formatWhen;
import 'server_page.dart';
import 'widgets.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';

/// Copias de los respaldos en Pixqui Cloud: conectar la cuenta, guardar la
/// llave, elegir qué se sube y traer una copia de vuelta.
class CloudPage extends StatefulWidget {
  const CloudPage({
    super.key,
    required this.client,
    required this.onUntrusted,
    this.verify,
    this.keys = const BackupKeys(),
  });
  final BackupsClient client;
  final Future<void> Function(UntrustedCertificate) onUntrusted;

  /// Pide Face ID o huella antes de un cambio, o de enseñar la llave.
  final Verify? verify;
  final BackupKeys keys;

  @override
  State<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends State<CloudPage> {
  /// Conectar otra cuenta aunque ya haya una.
  bool _changing = false;

  @override
  void dispose() {
    widget.client.close();
    super.dispose();
  }

  Future<T> _guard<T>(Future<T> Function() f) =>
      widget.verify == null ? f() : widget.verify!(f);

  Future<(CloudBackups, String?)> _load() async {
    final state = await widget.client.fetch();
    final key = state.recipient.isEmpty
        ? null
        : await widget.keys.read(state.recipient);
    return (state, key);
  }

  @override
  Widget build(BuildContext context) => BigPage(
    title: tr('Copias en la nube'),
    body: Loader<(CloudBackups, String?)>(
      load: _load,
      every: const Duration(seconds: 5),
      onUntrusted: widget.onUntrusted,
      builder: (context, data, reload) {
        final (state, key) = data;
        if (_changing || state.login.isEmpty || !state.on && key == null) {
          return _Account(
            state: state,
            connect: (url, login, password) async {
              final next = await _guard(
                () => widget.client.connect(
                  url: url,
                  login: login,
                  password: password,
                ),
              );
              if (next.key case final key?) {
                await widget.keys.save(next.recipient, key);
              }
              _changing = false;
              await reload();
            },
          );
        }
        if (!state.on) {
          return _SaveKey(
            keyText: key!,
            done: () async {
              final ok = await runAction(
                context,
                () => _guard(() => widget.client.start(state.recipient)),
                done: tr('Listo. Tus respaldos se están subiendo.'),
              );
              if (ok) await reload();
            },
          );
        }
        return _Copies(
          state: state,
          client: widget.client,
          guard: _guard,
          keys: widget.keys,
          reload: reload,
          change: () => setState(() => _changing = true),
        );
      },
    ),
  );
}

class _Account extends StatefulWidget {
  const _Account({required this.state, required this.connect});
  final CloudBackups state;
  final Future<void> Function(String url, String login, String password)
  connect;

  @override
  State<_Account> createState() => _AccountState();
}

class _AccountState extends State<_Account> {
  static const _pixqui = 'https://app.pixqui.cloud';
  late final _url = TextEditingController(
    text: const ['', 'https://pixqui.cloud'].contains(widget.state.url)
        ? _pixqui
        : widget.state.url,
  );
  late bool _other = _url.text != _pixqui;
  late final _login = TextEditingController(text: widget.state.login);
  final _password = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _url.dispose();
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_login.text.trim().isEmpty || _password.text.trim().isEmpty) {
      setState(() => _problem = tr('Escribe tu usuario y la contraseña.'));
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await widget.connect(_url.text, _login.text, _password.text);
    } catch (e) {
      _problem = describeError(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: listPadding(context) + const EdgeInsets.symmetric(horizontal: 4),
      children: [
        Text(
          tr(
            'Cada respaldo que haga aaPanel se cifra en tu servidor y se guarda también en tu Pixqui Cloud. Ni nosotros podemos leerlos.',
          ),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _login,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: tr('Usuario o correo')),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _password,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _connect(),
          decoration: InputDecoration(
            labelText: widget.state.exchange
                ? tr('Contraseña')
                : tr('Contraseña de aplicación'),
            helperMaxLines: 6,
            helperText: widget.state.exchange
                ? tr(
                    'Tu servidor la cambia por una que solo sirve para Mictlan, y no guarda la tuya.',
                  )
                : tr(
                    'No es la de tu cuenta. En Pixqui Cloud entra a Configuración, Seguridad, y al final crea una contraseña de aplicación que se llame Mictlan.',
                  ),
          ),
        ),
        if (_other) ...[
          const SizedBox(height: 16),
          TextField(
            controller: _url,
            autocorrect: false,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: tr('Dirección'),
              helperText: tr('La de tu propio Nextcloud, con https://'),
            ),
          ),
        ],
        const SizedBox(height: 20),
        if (_problem != null) ...[
          Text(_problem!, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: _busy ? null : _connect,
          child: Text(_busy ? tr('Comprobando…') : tr('Conectar')),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() {
                  _other = !_other;
                  _url.text = _other ? '' : _pixqui;
                }),
          child: Text(
            _other ? tr('Usar Pixqui Cloud') : tr('Usar otro Nextcloud'),
          ),
        ),
      ],
    );
  }
}

/// Antes de subir nada: que la llave quede guardada fuera del servidor.
class _SaveKey extends StatefulWidget {
  const _SaveKey({required this.keyText, required this.done});
  final String keyText;
  final Future<void> Function() done;

  @override
  State<_SaveKey> createState() => _SaveKeyState();
}

class _SaveKeyState extends State<_SaveKey> {
  bool _saved = false;

  @override
  Widget build(BuildContext context) => ListView(
    padding: listPadding(context) + const EdgeInsets.symmetric(horizontal: 4),
    children: [
      Text(
        tr('Guarda esta llave'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      Text(
        tr(
          'Es lo único que abre tus copias. Si la pierdes no hay forma de recuperarlas, ni nosotros podemos. Este teléfono ya la tiene; guárdala también en un gestor de contraseñas o impresa, y no en este servidor.',
        ),
      ),
      const SizedBox(height: 16),
      _KeyText(widget.keyText),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _saved,
        onChanged: (v) => setState(() => _saved = v!),
        title: Text(tr('Ya la guardé en otro lugar')),
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: _saved ? widget.done : null,
        child: Text(tr('Empezar a subir')),
      ),
    ],
  );
}

class _KeyText extends StatelessWidget {
  const _KeyText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SelectableText(
        text,
        style: TextStyle(
          fontFamily: 'monospace',
          fontFamilyFallback: ['Menlo'],
        ),
      ),
      TextButton.icon(
        onPressed: () => Clipboard.setData(ClipboardData(text: text)),
        icon: const Icon(Ic.copy, size: 18),
        label: Text(tr('Copiar')),
      ),
    ],
  );
}

class _Copies extends StatelessWidget {
  const _Copies({
    required this.state,
    required this.client,
    required this.guard,
    required this.keys,
    required this.reload,
    required this.change,
  });
  final CloudBackups state;
  final BackupsClient client;
  final Future<T> Function<T>(Future<T> Function()) guard;
  final BackupKeys keys;
  final Future<void> Function() reload;
  final VoidCallback change;

  Future<void> _do(
    BuildContext context,
    Future<void> Function() action,
    String done,
  ) async {
    await runAction(context, () => guard(action), done: done);
    await reload();
  }

  Future<void> _save(BuildContext context, {int? keep, BackupItem? toggle}) =>
      _do(
        context,
        () => client.settings(
          keep: keep ?? state.keep,
          skip: [
            for (final i in state.items)
              if (i.skip != (i.id == toggle?.id)) i.id,
          ],
        ),
        tr('Guardado.'),
      );

  Future<void> _showKey(BuildContext context) async {
    String? key;
    try {
      key = await guard(() => keys.read(state.recipient));
    } on PanelException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Llave de tus copias')),
        content: key == null
            ? Text(
                tr(
                  'Este teléfono no la tiene. Está donde la guardaste al conectar la cuenta.',
                ),
              )
            : _KeyText(key),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cerrar')),
          ),
        ],
      ),
    );
  }

  Future<void> _restore(BuildContext context, CloudCopy copy) async {
    final key =
        await keys.read(copy.recipient) ??
        (context.mounted ? await _askKey(context) : null);
    if (key == null || !context.mounted) return;
    final ok = await confirm(
      context,
      title: tr('¿Traer esta copia?'),
      body: tr(
        'Se baja y se descifra en la carpeta de respaldos de tu servidor. No cambia tu sitio ni tu base: eso lo haces después en aaPanel, con ese archivo.\n\n{0}',
        [copy.file],
      ),
      action: tr('Traer'),
    );
    if (!ok || !context.mounted) return;
    await _do(
      context,
      () async => client.restore(copy.id, key),
      tr('Trayendo la copia.'),
    );
  }

  Future<String?> _askKey(BuildContext context) async {
    final field = TextEditingController();
    final key = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Llave de esta copia')),
        content: TextField(
          controller: field,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            helperText: tr('Empieza con AGE-SECRET-KEY'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, field.text.trim()),
            child: Text(tr('Seguir')),
          ),
        ],
      ),
    );
    return key == null || key.isEmpty ? null : key;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final restore = state.restore;
    final host = Uri.parse(state.url).host;
    Widget card(Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Group(children: [child]),
    );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: listPadding(context),
      children: [
        card(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(host, style: theme.textTheme.titleMedium),
                    ),
                    PopupMenuButton<Future<void> Function()>(
                      tooltip: tr('Más opciones'),
                      icon: const Icon(Ic.ellipsis, size: 20),
                      onSelected: (f) => f(),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: () => _do(
                            context,
                            client.runNow,
                            tr('Buscando respaldos nuevos.'),
                          ),
                          child: Text(tr('Subir ahora')),
                        ),
                        PopupMenuItem(
                          value: () => _showKey(context),
                          child: Text(tr('Ver la llave')),
                        ),
                        PopupMenuItem(
                          value: () async => change(),
                          child: Text(tr('Cambiar la cuenta')),
                        ),
                        PopupMenuItem(
                          value: () => _stop(context),
                          child: Text(tr('Cerrar sesión')),
                        ),
                      ],
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(state.login, style: theme.textTheme.bodySmall),
                      const SizedBox(height: 12),
                      if (state.total > 0)
                        UsageBar(
                          label: tr('Espacio'),
                          percent: state.used * 100 / state.total,
                          detail: tr('{0} de {1}', [
                            formatBytes(state.used.toDouble()),
                            formatBytes(state.total.toDouble()),
                          ]),
                        )
                      else
                        Text(
                          tr('{0} usados', [
                            formatBytes(state.used.toDouble()),
                          ]),
                          style: theme.textTheme.bodySmall,
                        ),
                      const SizedBox(height: 12),
                      if (state.busy.isNotEmpty)
                        Text(
                          tr('Subiendo {0}, {1} %', [
                            state.busy.split('/').last,
                            state.done,
                          ]),
                        )
                      else if (state.error.isNotEmpty)
                        Text(
                          state.error,
                          style: TextStyle(color: theme.colorScheme.error),
                        )
                      else
                        StatusLabel(ok: true, text: tr('Al día')),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (restore != null)
          card(
            ListTile(
              title: Text(
                restore.busy
                    ? tr('Trayendo una copia…')
                    : restore.error.isEmpty
                    ? tr('La copia ya está en tu servidor')
                    : tr('No se pudo traer la copia'),
              ),
              subtitle: restore.busy
                  ? const LinearProgressIndicator()
                  : SelectableText(
                      restore.error.isEmpty ? restore.path : restore.error,
                    ),
            ),
          ),
        Section(tr('Qué se sube')),
        if (state.items.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              tr(
                'aaPanel todavía no tiene respaldos en este servidor. Créalos en su sección Cron, con destino en el disco local, y aquí se suben solos.',
              ),
            ),
          )
        else
          Group(
            children: [
              for (final i in state.items)
                SwitchListTile(
                  value: !i.skip,
                  onChanged: (_) => _save(context, toggle: i),
                  title: Text(i.name),
                  subtitle: Text(
                    '${i.kindLabel}, ${formatBytes(i.size.toDouble())}, '
                    '${formatWhen(i.time, now)}',
                  ),
                ),
              ListTile(
                title: Text(tr('Copias de cada cosa')),
                subtitle: Text(tr('Al subir una nueva se borra la vieja')),
                trailing: DropdownButton<int>(
                  style: theme.textTheme.bodyMedium,
                  icon: const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: Icon(Ic.chevronDown, size: 16),
                  ),
                  value: state.keep,
                  underline: const SizedBox.shrink(),
                  onChanged: (v) => _save(context, keep: v),
                  items: [
                    for (final n in {1, 2, 3, 5, 7, 14, 30, state.keep})
                      DropdownMenuItem(value: n, child: Text('$n')),
                  ],
                ),
              ),
            ],
          ),
        Section(tr('En la nube')),
        if (state.copies.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text(tr('Todavía no hay copias.')),
          ),
        if (state.copies.isNotEmpty)
          Group(
            children: [
              for (final c in state.copies)
                ListTile(
                  contentPadding: const EdgeInsets.only(left: 16, right: 8),
                  title: Text(c.name),
                  subtitle: Text(
                    '${formatWhen(c.time, now)}, ${formatBytes(c.size.toDouble())}',
                  ),
                  trailing: TextButton(
                    onPressed: restore?.busy ?? false
                        ? null
                        : () => _restore(context, c),
                    child: Text(tr('Traer')),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _stop(BuildContext context) async {
    final ok = await confirm(
      context,
      title: tr('¿Cerrar sesión?'),
      body: tr(
        'Los respaldos nuevos ya no irán a la nube, y tu servidor olvida la cuenta. Las copias que ya están allá se quedan, y se abren con tu llave.',
      ),
      action: tr('Cerrar sesión'),
      destructive: true,
    );
    if (ok && context.mounted) {
      await _do(
        context,
        client.stop,
        tr('Sesión cerrada. Ya no se suben respaldos.'),
      );
    }
  }
}
