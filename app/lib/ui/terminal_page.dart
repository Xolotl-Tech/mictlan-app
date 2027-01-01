import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm_plus/xterm_plus.dart';

import '../data/app_lock.dart';
import '../data/phone_key.dart';
import '../panels/panel_http.dart';
import '../panels/terminal.dart';
import 'widgets.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';
import 'theme.dart';

/// Terminal del servidor: pide permiso la primera vez, y Face ID, huella o el
/// código del teléfono cada vez que se abre.
class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.client,
    required this.name,
    this.lock,
    this.phoneKey = const PhoneKey(),
  });
  final TerminalClient client;
  final String name;
  final AppLock? lock;
  final PhoneKey phoneKey;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  TerminalAccess? _access;
  String _code = '';
  ({bool biometrics, bool passcode}) _can = (biometrics: true, passcode: false);
  String? _problem;
  bool _busy = true;
  TerminalSession? _session;
  Terminal? _terminal;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _run(_check);
  }

  @override
  void dispose() {
    _poll?.cancel();
    _session?.close();
    widget.client.close();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await action();
    } catch (e) {
      if (e is PhoneKeyGone) _access = TerminalAccess.off;
      _problem = describeError(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _check() async {
    _can = await widget.phoneKey.options();
    final key = await widget.phoneKey.read();
    if (key == null) {
      _access = TerminalAccess.off;
      return;
    }
    _set(await widget.client.status(key));
    if (_access == TerminalAccess.on && mounted) await _open();
  }

  /// Siempre con una llave nueva: la anterior pudo quedar inservible.
  Future<void> _ask({bool passcode = false}) async {
    if (passcode) await widget.client.requirePasscode();
    final key = await widget.phoneKey.create(passcode: passcode);
    _set(await widget.client.ask(key, passcode: passcode));
  }

  Future<void> _askWithPasscode() async {
    final ok = await confirm(
      context,
      title: tr('¿Usar el código del teléfono?'),
      body: tr(
        'Quien tenga este teléfono y sepa su código podrá hacer cualquier cosa en tu servidor. Face ID o la huella protegen más.',
      ),
      action: tr('Pedir permiso'),
    );
    if (ok && mounted) await _run(() => _ask(passcode: true));
  }

  void _set((TerminalAccess, String) state) {
    _access = state.$1;
    _code = state.$2;
    _poll?.cancel();
    if (_access != TerminalAccess.asks || !mounted) return;
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _wait());
  }

  /// Mira si ya se permitió en el servidor.
  Future<void> _wait() async {
    if (_busy) return;
    try {
      final key = await widget.phoneKey.read();
      if (key == null) return;
      final state = await widget.client.status(key);
      if (!mounted || _busy || state.$1 == TerminalAccess.asks) return;
      setState(() {
        _set(state);
        if (_access == TerminalAccess.off) {
          _problem = tr('En el servidor rechazaron la petición.');
        }
      });
    } on PanelException {
      // Se vuelve a intentar en tres segundos.
    }
  }

  Future<void> _open() async {
    final terminal = Terminal(maxLines: 5000);
    final session = await widget.client.open(
      cols: terminal.viewWidth,
      rows: terminal.viewHeight,
      sign: (message) {
        Future<Uint8List> sign() => widget.phoneKey.sign(
          message,
          tr('Abre la terminal de {0}', [widget.name]),
        );
        return switch (widget.lock) {
          final lock? => lock.whileAsking(sign),
          null => sign(),
        };
      },
    );
    if (!mounted) return session.close();
    terminal.onResize = (cols, rows, _, _) => session.resize(cols, rows);
    session.output.listen(
      terminal.write,
      onDone: () {
        if (!mounted || _session != session) return;
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() {
          _session = _terminal = null;
          _problem = session.ended;
        });
      },
    );
    _session = session;
    _terminal = terminal;
  }

  Future<bool> _leave() => confirm(
    context,
    title: tr('¿Cerrar la terminal?'),
    body: tr('Lo que esté corriendo en esta sesión se detiene.'),
    action: tr('Cerrar'),
  );

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return PopScope(
      canPop: session == null,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        final navigator = Navigator.of(context);
        if (await _leave() && mounted) {
          _session?.close();
          setState(() => _session = _terminal = null);
          navigator.pop();
        }
      },
      child: BigPage(
        title: tr('Terminal'),
        over: widget.name,
        compact: session != null,
        body: session != null
            ? _Session(session: session, terminal: _terminal!)
            : _busy
            ? const Center(child: CircularProgressIndicator())
            : _message(context),
      ),
    );
  }

  Widget _message(BuildContext context) {
    final theme = Theme.of(context);
    final text = switch (_access) {
      TerminalAccess.asks => [
        tr(
          'Falta permitirla en tu servidor. Ábrelo en un navegador, entra al plugin Mictlan de tu panel y, en Teléfonos, toca Permitir si ves este mismo código:',
        ),
      ],
      TerminalAccess.on => const <String>[],
      _ => [
        tr(
          'Desde la terminal se puede hacer cualquier cosa en tu servidor, así que está apagada hasta que tú la permitas en él.',
        ),
        _can.biometrics || !_can.passcode
            ? tr('Cada vez que la abras te pedirá Face ID o huella.')
            : tr(
                'Este teléfono no tiene Face ID ni huella que funcionen, así que cada vez que la abras te pedirá su código.',
              ),
        tr(
          'Se cierra sola a los 5 minutos sin usarla, y te llega un aviso cada vez que se abre.',
        ),
      ],
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
      children: [
        Icon(Ic.terminal, size: 44, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(height: 16),
        if (_problem != null) ...[
          Text(
            _problem!,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 16),
        ],
        for (final t in text) ...[
          Text(t, textAlign: TextAlign.center),
          const SizedBox(height: 12),
        ],
        if (_access == TerminalAccess.asks) ...[
          Text(
            _code,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontFamily: 'monospace',
              fontFamilyFallback: ['Menlo'],
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            tr(
              'Sin aaPanel, en la terminal del servidor: mictlan devices, y luego mictlan terminal -allow=ID -code={0}',
              [_code],
            ),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        Center(
          child: switch (_access) {
            TerminalAccess.on => FilledButton(
              onPressed: () => _run(_open),
              child: Text(
                _problem == null ? tr('Abrir') : tr('Abrir de nuevo'),
              ),
            ),
            TerminalAccess.off when _can.biometrics || !_can.passcode =>
              FilledButton(
                onPressed: () => _run(_ask),
                child: Text(tr('Pedir permiso')),
              ),
            TerminalAccess.off => FilledButton(
              onPressed: _askWithPasscode,
              child: Text(tr('Usar el código del teléfono')),
            ),
            TerminalAccess.asks => const SizedBox.shrink(),
            null => FilledButton(
              onPressed: () => _run(_check),
              child: Text(tr('Reintentar')),
            ),
          },
        ),
        if (_access == TerminalAccess.off && _can.biometrics && _can.passcode)
          Center(
            child: TextButton(
              onPressed: _askWithPasscode,
              child: Text(tr('Usar el código del teléfono')),
            ),
          ),
        if (_access == TerminalAccess.on && _problem != null)
          Center(
            child: TextButton(
              // Enseña las formas de pedirla; el permiso que hay sigue valiendo.
              onPressed: () => setState(() {
                _access = TerminalAccess.off;
                _problem = null;
              }),
              child: Text(tr('Pedir permiso de nuevo')),
            ),
          ),
      ],
    );
  }
}

class _Session extends StatefulWidget {
  const _Session({required this.session, required this.terminal});
  final TerminalSession session;
  final Terminal terminal;

  @override
  State<_Session> createState() => _SessionState();
}

class _SessionState extends State<_Session> {
  final _focus = FocusNode();
  bool _ctrl = false;
  double _size = 13;

  Terminal get _terminal => widget.terminal;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (data) {
      if (_ctrl && data.length == 1) {
        final c = data.toUpperCase().codeUnitAt(0);
        // Ctrl con una letra manda su número: C es 3.
        if (c >= 0x40 && c < 0x60) data = String.fromCharCode(c & 0x1f);
        setState(() => _ctrl = false);
      }
      widget.session.write(data);
    };
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text != null && text.isNotEmpty) _terminal.paste(text);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ValueListenableBuilder(
        valueListenable: widget.session.closing,
        builder: (context, seconds, _) => seconds == null
            ? const SizedBox.shrink()
            : MaterialBanner(
                content: Text(
                  tr('Nadie la está usando. Se cierra en {0} segundos.', [
                    seconds,
                  ]),
                ),
                actions: [
                  TextButton(
                    onPressed: widget.session.stay,
                    child: Text(tr('Seguir aquí')),
                  ),
                ],
              ),
      ),
      Expanded(
        child: TerminalView(
          _terminal,
          focusNode: _focus,
          autofocus: true,
          // El teclado no debe aprender lo que se escribe aquí.
          enableSuggestions: false,
          deleteDetection: true,
          keyboardType: TextInputType.visiblePassword,
          padding: const EdgeInsets.all(10),
          theme: _dark,
          textStyle: TerminalStyle(fontSize: _size),
        ),
      ),
      Material(
        color: StatusColors.of(context).raised,
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              children: [
                _Key('Esc', () => _terminal.keyInput(TerminalKey.escape)),
                _Key('Tab', () => _terminal.keyInput(TerminalKey.tab)),
                _Key('Ctrl', () => setState(() => _ctrl = !_ctrl), on: _ctrl),
                _Key(
                  tr('Subir'),
                  () => _terminal.keyInput(TerminalKey.arrowUp),
                  icon: Ic.chevronUp,
                ),
                _Key(
                  tr('Bajar'),
                  () => _terminal.keyInput(TerminalKey.arrowDown),
                  icon: Ic.chevronDown,
                ),
                _Key(
                  tr('Izquierda'),
                  () => _terminal.keyInput(TerminalKey.arrowLeft),
                  icon: Ic.chevronLeft,
                ),
                _Key(
                  tr('Derecha'),
                  () => _terminal.keyInput(TerminalKey.arrowRight),
                  icon: Ic.chevronRight,
                ),
                for (final c in const ['/', '-', '|', '~'])
                  _Key(c, () => _terminal.textInput(c)),
                _Key(tr('Pegar'), _paste, icon: Ic.clipboardPaste),
                _Key(
                  tr('Letra más chica'),
                  () => setState(() => _size = (_size - 1).clamp(8, 24)),
                  icon: Ic.aArrowDown,
                ),
                _Key(
                  tr('Letra más grande'),
                  () => setState(() => _size = (_size + 1).clamp(8, 24)),
                  icon: Ic.aArrowUp,
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

const _dark = TerminalTheme(
  cursor: amber,
  selectionCursor: amber,
  selection: Color(0x66F5B62E),
  foreground: Color(0xFFE6E8EB),
  background: obsidian,
  black: Color(0xFF2C3037),
  red: Color(0xFFFF7B72),
  green: Color(0xFF46C07A),
  yellow: Color(0xFFF5B62E),
  blue: Color(0xFF6E9BFF),
  magenta: Color(0xFFB79AF2),
  cyan: Color(0xFF4FC3CF),
  white: Color(0xFFD5D9DE),
  brightBlack: Color(0xFF7B828D),
  brightRed: Color(0xFFFFA198),
  brightGreen: Color(0xFF7FE0A6),
  brightYellow: Color(0xFFFFD067),
  brightBlue: Color(0xFFA2C0FF),
  brightMagenta: Color(0xFFD3C0FA),
  brightCyan: Color(0xFF8FE0E8),
  brightWhite: Colors.white,
  searchHitBackground: Color(0xFFF5B62E),
  searchHitBackgroundCurrent: Color(0xFFFFD067),
  searchHitForeground: Color(0xFF14161A),
);

/// Tecla que el teclado del teléfono no tiene. No le quita el foco.
class _Key extends StatelessWidget {
  const _Key(this.label, this.onTap, {this.icon, this.on = false});
  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = on ? colors.onPrimary : colors.onSurface;
    return Semantics(
      button: true,
      toggled: label == 'Ctrl' ? on : null,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        canRequestFocus: false,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 44),
          margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? colors.primary : colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: icon != null
              ? Icon(icon, size: 20, color: color)
              : Text(label, style: TextStyle(color: color)),
        ),
      ),
    );
  }
}
