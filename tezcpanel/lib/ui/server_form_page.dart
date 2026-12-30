import 'package:material_ui/material_ui.dart';

import '../data/server_store.dart';
import '../main.dart';
import '../panels/models.dart';
import '../panels/panel_http.dart';
import 'widgets.dart';

class ServerFormPage extends StatefulWidget {
  const ServerFormPage({
    super.key,
    required this.store,
    required this.createClient,
    this.server,
  });
  final ServerStore store;
  final ClientFactory createClient;

  /// Null al agregar uno nuevo.
  final ServerConfig? server;

  @override
  State<ServerFormPage> createState() => _ServerFormPageState();
}

class _ServerFormPageState extends State<ServerFormPage> {
  final _form = GlobalKey<FormState>();
  late PanelKind _kind = widget.server?.kind ?? PanelKind.aapanel;
  late final _name = TextEditingController(text: widget.server?.name);
  late final _url = TextEditingController(
    text: widget.server?.origin.toString(),
  );
  late final _user = TextEditingController(text: widget.server?.user);
  late final _secret = TextEditingController(text: widget.server?.secret);
  bool _showSecret = false;
  bool _busy = false;
  String? _error;

  bool get _isAa => _kind == PanelKind.aapanel;

  Uri? get _origin => ServerConfig.parseOrigin(
    _url.text,
    // El instalador de Tezcapanel publica HTTP; aaPanel, HTTPS.
    defaultScheme: _isAa ? 'https' : 'http',
  );

  @override
  void dispose() {
    for (final c in [_name, _url, _user, _secret]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final origin = _origin!;
    final old = widget.server;
    var config = ServerConfig(
      id: old?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: _name.text.trim().isEmpty ? origin.host : _name.text.trim(),
      kind: _kind,
      origin: origin,
      user: _isAa ? '' : _user.text.trim(),
      secret: _isAa ? _secret.text.trim() : _secret.text,
      // La confianza es para una dirección concreta, no para el servidor.
      pinnedCert: old?.origin == origin ? old?.pinnedCert : null,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      try {
        await _test(config);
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
      await widget.store.save(config);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'No se pudo guardar en el almacén seguro del teléfono.',
        );
      }
    }
  }

  Future<void> _test(ServerConfig config) async {
    final client = widget.createClient(config);
    try {
      await client.metrics();
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.server == null ? 'Agregar servidor' : 'Editar servidor',
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            SegmentedButton<PanelKind>(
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
              decoration: const InputDecoration(
                labelText: 'Nombre (opcional)',
                hintText: 'Producción',
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Dirección del panel',
                hintText: _isAa
                    ? 'https://203.0.113.10:8888'
                    : 'https://panel.midominio.com',
                helperText: _origin?.scheme == 'http'
                    ? _isAa
                          ? 'Sin HTTPS, los datos viajan sin cifrar.'
                          : 'Sin HTTPS, tu contraseña viaja sin cifrar. Úsalo '
                                'solo en tu red o por VPN.'
                    : null,
              ),
              validator: (_) => _origin == null
                  ? 'Escribe la dirección y el puerto del panel.'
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
                decoration: const InputDecoration(labelText: 'Correo'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Escribe tu correo.' : null,
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              controller: _secret,
              obscureText: !_showSecret,
              autocorrect: false,
              enableSuggestions: false,
              onFieldSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: _isAa ? 'Clave de API' : 'Contraseña',
                helperText: _isAa
                    ? 'En aaPanel: Settings, API interface. Actívala, agrega '
                          'la IP de este teléfono a IP whitelist y copia la '
                          'clave.'
                    : null,
                suffixIcon: IconButton(
                  tooltip: _showSecret ? 'Ocultar' : 'Mostrar',
                  icon: Icon(
                    _showSecret ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () => setState(() => _showSecret = !_showSecret),
                ),
              ),
              validator: (v) => (v ?? '').trim().isEmpty
                  ? _isAa
                        ? 'Pega la clave de API.'
                        : 'Escribe tu contraseña.'
                  : null,
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_busy ? 'Conectando…' : 'Conectar y guardar'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
