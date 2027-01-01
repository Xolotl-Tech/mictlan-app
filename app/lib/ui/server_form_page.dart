import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../data/server_store.dart';
import '../main.dart';
import '../panels/link.dart';
import '../panels/models.dart';
import '../panels/panel_http.dart';
import 'scan_page.dart';
import 'widgets.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';

class ServerFormPage extends StatefulWidget {
  const ServerFormPage({
    super.key,
    required this.store,
    required this.createClient,
    this.pair = _pair,
    this.scan = scanLink,
    this.forget = _forget,
    this.server,
    this.group,
  });
  final ServerStore store;
  final ClientFactory createClient;

  /// Canjea un código de enlace. Las pruebas lo sustituyen.
  final Future<PanelLink> Function(PanelLink link, String code) pair;

  /// Lee el código con la cámara. Las pruebas lo sustituyen.
  final Future<String?> Function(BuildContext context) scan;

  /// Quita el enlace anterior de este teléfono. Las pruebas lo sustituyen.
  final Future<void> Function(PanelLink link, PanelLink previous) forget;

  static Future<void> _forget(PanelLink link, PanelLink previous) =>
      link.forget(previous);

  static Future<PanelLink> _pair(PanelLink link, String code) => link.pair(
    code,
    defaultTargetPlatform == TargetPlatform.iOS ? 'iPhone' : 'Android',
  );

  /// Null al agregar uno nuevo.
  final ServerConfig? server;

  /// Grupo en que se agrega uno nuevo; se puede cambiar aquí mismo.
  final String? group;

  @override
  State<ServerFormPage> createState() => _ServerFormPageState();
}

class _ServerFormPageState extends State<ServerFormPage> {
  final _form = GlobalKey<FormState>();
  late PanelKind _kind = widget.server?.kind ?? PanelKind.aapanel;
  late final _name = TextEditingController(text: widget.server?.name);
  late final _url = TextEditingController(
    text: widget.server?.link == null ? widget.server?.origin.toString() : null,
  );
  final _code = TextEditingController();
  late bool _remote = widget.server?.link != null;

  /// Enlace ya canjeado: el código sirve una vez, y reintentar tras escribir
  /// mal la contraseña no debe pedir otro.
  late PanelLink? _link = widget.server?.link;

  /// El último código canjeado: escanearlo otra vez no es un error.
  String? _redeemed;
  late final _id =
      widget.server?.id ?? DateTime.now().microsecondsSinceEpoch.toString();
  late final _user = TextEditingController(text: widget.server?.user);
  late final _secret = TextEditingController(text: widget.server?.secret);
  late String? _group = widget.group;
  bool _showSecret = false;

  /// Abierto "No puedo escanear": código y clave a mano.
  bool _manual = false;

  /// Enlazado, pero ese servidor no pone la clave.
  bool _needsKey = false;
  bool _busy = false;
  String? _error;

  bool get _isAa => _kind == PanelKind.aapanel;

  /// Escanear basta: ni la clave ni el botón de guardar hacen falta.
  bool get _onlyScan => _remote && _isAa && !_manual;

  Uri? get _origin => ServerConfig.parseOrigin(
    _url.text,
    // El instalador de Tezcapanel publica HTTP; aaPanel, HTTPS.
    defaultScheme: _isAa ? 'https' : 'http',
  );

  @override
  void dispose() {
    for (final c in [_name, _url, _code, _user, _secret]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _scan() async {
    final code = await widget.scan(context);
    if (code == null || !mounted) return;
    setState(() {
      _code.text = code;
      _error = null;
    });
    if (_isAa) await _submit();
  }

  Future<void> _save(ServerConfig config) async {
    await widget.store.save(config);
    // Los que ya existen cambian de grupo sin pasar por aquí.
    if (widget.server == null && _group != null) {
      await widget.store.assign(config.id, _group);
    }
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final origin = _remote ? PanelLink.origin : _origin!;
    final old = widget.server;
    final name = _name.text.trim();
    ServerConfig build(PanelLink? link, [String host = '']) => ServerConfig(
      id: _id,
      name: name.isNotEmpty
          ? name
          : link == null
          ? origin.host
          : host.isNotEmpty
          ? host
          : _kind.label,
      kind: _kind,
      origin: origin,
      user: _isAa ? '' : _user.text.trim(),
      secret: _isAa ? _secret.text.trim() : _secret.text,
      // La confianza es para una dirección concreta, no para el servidor.
      pinnedCert: old?.origin == origin ? old?.pinnedCert : null,
      link: link,
    );
    late ServerConfig config;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      if (_remote && _code.text.trim().isNotEmpty) {
        final (link, code) = PanelLink.parse(_code.text)!;
        final previous = _link;
        final again = code == _redeemed;
        if (!again) {
          _link = await widget.pair(link, code);
          _redeemed = code;
        }
        _code.clear();
        if (_link!.signs) {
          _kind = PanelKind.aapanel;
          _secret.clear();
        }
        // El código ya se gastó y el servidor ya muestra este teléfono: se
        // guarda aunque el panel falle ahora, para no tener que repetirlo.
        if (!again && (old != null || _link!.signs)) {
          await _save(build(_link));
          if (previous != null && previous.id == link.id) {
            await widget.forget(_link!, previous);
          }
        }
        _needsKey = _isAa && !_link!.signs && _secret.text.trim().isEmpty;
        if (_needsKey) {
          _manual = true;
          throw PanelException(
            tr(
              'El teléfono ya quedó enlazado, pero este servidor no puede poner la clave de API por ti. Pégala aquí abajo.',
            ),
          );
        }
      }
      config = build(_remote ? _link : null);
      try {
        final metrics = await _test(config);
        config = build(config.link, metrics.hostname);
      } on UntrustedCertificate catch (e) {
        if (!mounted || !await confirmCertificate(context, e)) return;
        config = config.withCert(e.fingerprint);
        await _test(config);
      }
    } catch (e) {
      error = describeError(e);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
    if (error != null || !mounted) return;
    try {
      await _save(config);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = tr(
            'No se pudo guardar en el almacén seguro del teléfono.',
          ),
        );
      }
    }
  }

  Future<Metrics> _test(ServerConfig config) async {
    final client = widget.createClient(config);
    try {
      return await client.metrics();
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = [
      if (_error != null) ...[
        const SizedBox(height: 16),
        Text(
          _error!,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
      ],
    ];
    return BigPage(
      title: widget.server == null
          ? tr('Agregar servidor')
          : tr('Editar servidor'),
      body: Form(
        key: _form,
        // Todos los campos a la vez: los que no existen no se revisan.
        child: SingleChildScrollView(
          padding: listPadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<PanelKind>(
                showSelectedIcon: false,
                segments: [
                  for (final k in PanelKind.values)
                    ButtonSegment(value: k, label: Text(k.label)),
                ],
                selected: {_kind},
                onSelectionChanged: _busy
                    ? null
                    : (s) => setState(() {
                        _kind = s.first;
                        _secret.clear();
                        _error = null;
                      }),
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _name,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: tr('Nombre (opcional)'),
                  hintText: tr('Producción'),
                ),
              ),
              if (widget.server == null &&
                  widget.store.groups.value.isNotEmpty) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  initialValue: _group,
                  isExpanded: true,
                  icon: const Icon(Ic.chevronDown, size: 18),
                  decoration: InputDecoration(labelText: tr('Grupo')),
                  items: [
                    DropdownMenuItem(child: Text(tr('Sin grupo'))),
                    for (final g in widget.store.groups.value)
                      DropdownMenuItem(
                        value: g.id,
                        child: Text(g.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: _busy ? null : (v) => setState(() => _group = v),
                ),
              ],
              const SizedBox(height: 16),
              Group(
                children: [
                  SwitchListTile(
                    title: Text(tr('Acceso remoto')),
                    subtitle: Text(
                      tr(
                        'Para un servidor sin IP pública, con Mictlan instalado en él.',
                      ),
                    ),
                    value: _remote,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() {
                            _remote = v;
                            _error = null;
                          }),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_remote) ...[
                FilledButton.icon(
                  onPressed: _busy ? null : _scan,
                  icon: const Icon(Ic.qrCode),
                  label: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _busy && _onlyScan
                          ? tr('Conectando…')
                          : tr('Escanear QR'),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _link != null
                      ? tr(
                          'Este teléfono ya está enlazado. Escanea otro código solo para enlazarlo de nuevo.',
                        )
                      : tr(
                          'Lo muestra el plugin Mictlan en tu panel, en Teléfonos.',
                        ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
                // Junto al botón: más abajo no se vería sin deslizar.
                ...error,
                if (!_manual)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _manual = true),
                    child: Text(tr('No puedo escanear')),
                  )
                else if (!_needsKey) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _code,
                    autocorrect: false,
                    enableSuggestions: false,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      labelText: tr('Código de enlace'),
                      hintText: 'mictlan://link?…',
                      helperText: tr(
                        'El plugin lo muestra en "No puedo escanearlo". Sin plugin: mictlan pair',
                      ),
                    ),
                    validator: (v) => (v ?? '').trim().isEmpty
                        ? _link == null
                              ? tr('Escanea el QR o pega el código de enlace.')
                              : null
                        : PanelLink.parse(v!) == null
                        ? tr('El código no está completo. Cópialo entero.')
                        : null,
                  ),
                ],
              ] else
                TextFormField(
                  controller: _url,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.next,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: tr('Dirección del panel'),
                    hintText: _isAa
                        ? 'https://203.0.113.10:8888'
                        : 'https://panel.midominio.com',
                    helperText: _origin?.scheme == 'http'
                        ? _isAa
                              ? tr('Sin HTTPS, los datos viajan sin cifrar.')
                              : tr(
                                  'Sin HTTPS, tu contraseña viaja sin cifrar. Úsalo solo en tu red o por VPN.',
                                )
                        : null,
                  ),
                  validator: (_) => _origin == null
                      ? tr('Escribe la dirección y el puerto del panel.')
                      : null,
                ),
              const SizedBox(height: 16),
              if (!_isAa) ...[
                TextFormField(
                  controller: _user,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(labelText: tr('Correo')),
                  validator: (v) => (v ?? '').trim().isEmpty
                      ? tr('Escribe tu correo.')
                      : null,
                ),
                const SizedBox(height: 16),
              ],
              if (!_onlyScan)
                TextFormField(
                  controller: _secret,
                  obscureText: !_showSecret,
                  autocorrect: false,
                  enableSuggestions: false,
                  onFieldSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: !_isAa
                        ? tr('Contraseña')
                        : _remote && !_needsKey
                        ? tr('Clave de API (opcional)')
                        : tr('Clave de API'),
                    helperText: _isAa && _remote && !_needsKey
                        ? tr('Déjala vacía. Si hace falta, la app te la pide.')
                        : _isAa
                        ? tr(
                            'En aaPanel: Settings, API interface. Actívala, agrega {0} a IP whitelist y copia la clave.',
                            [
                              _remote
                                  ? '127.0.0.1'
                                  : tr('la IP de este teléfono'),
                            ],
                          )
                        : null,
                    suffixIcon: IconButton(
                      tooltip: _showSecret ? tr('Ocultar') : tr('Mostrar'),
                      icon: Icon(_showSecret ? Ic.eyeOff : Ic.eye, size: 20),
                      onPressed: () =>
                          setState(() => _showSecret = !_showSecret),
                    ),
                  ),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty &&
                          !(_isAa && _remote && !_needsKey)
                      ? _isAa
                            ? tr('Pega la clave de API.')
                            : tr('Escribe tu contraseña.')
                      : null,
                ),
              if (!_remote) ...error,
              if (!_onlyScan || _link != null || _code.text.isNotEmpty) ...[
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _busy ? tr('Conectando…') : tr('Conectar y guardar'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
