import 'package:material_ui/material_ui.dart';

import '../data/phone_alerts.dart';
import '../panels/alerts.dart';
import '../panels/models.dart';
import '../panels/panel_client.dart';
import '../panels/panel_http.dart';
import 'certificates.dart';
import 'rules_page.dart';
import 'theme.dart';
import 'widgets.dart';
import '../l10n.dart';
import 'icons.dart';
import 'parts.dart';

/// Historial de alertas de un servidor, con lo que se puede hacer en cada una.
class AlertsList extends StatelessWidget {
  const AlertsList({
    super.key,
    required this.state,
    required this.client,
    required this.phone,
    required this.alerts,
    required this.reload,
  });
  final AlertState state;
  final PanelClient client;
  final AlertsClient alerts;
  final Future<void> Function() reload;
  final PhoneAlerts? phone;

  RuleProposal? _proposal(int? id) {
    if (id == null) return null;
    for (final p in state.rules?.proposals ?? const <RuleProposal>[]) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Ya vienen de la más nueva a la más vieja.
  List<(String, List<ServerAlert>)> _days() {
    final now = DateTime.now();
    final days = <(String, List<ServerAlert>)>[];
    for (final a in state.alerts) {
      final day = formatWhenDay(a.time, now);
      if (days.isEmpty || days.last.$1 != day) days.add((day, []));
      days.last.$2.add(a);
    }
    return days;
  }

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: listPadding(context),
    children: [
      if (phone case final phone?)
        ListenableBuilder(
          listenable: phone,
          builder: (context, _) => phone.enabled
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Group(
                    children: [
                      ListTile(
                        contentPadding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
                        leading: const IconTile(Ic.bellOff, Tint.red),
                        horizontalTitleGap: 16,
                        minLeadingWidth: 30,
                        title: Text(tr('Este teléfono no te avisa')),
                        subtitle: Text(
                          tr(
                            'Las alertas se guardan aquí, pero sin notificación.',
                          ),
                        ),
                        trailing: TextButton(
                          onPressed: () => enablePhoneAlerts(context, phone),
                          child: Text(tr('Activar')),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      if (state.alerts.isEmpty)
        Padding(
          padding: EdgeInsets.only(top: 80),
          child: MessageView(
            icon: Ic.shieldCheck,
            text: tr(
              'Todo en orden. Si pasa algo en el servidor, aparecerá aquí.',
            ),
          ),
        ),
      for (final (i, (day, list)) in _days().indexed) ...[
        Section(day, first: i == 0),
        Group(
          inset: stateInset,
          children: [
            for (final a in list)
              _AlertRow(
                a,
                client,
                alerts: alerts,
                reload: reload,
                extra: switch (_proposal(a.rule)) {
                  final p? => RuleDetails(p, alerts, reload),
                  null => null,
                },
              ),
          ],
        ),
      ],
    ],
  );
}

Future<void> enablePhoneAlerts(BuildContext context, PhoneAlerts phone) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!await phone.setEnabled(true)) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tr(
            'Falta el permiso. Actívalo en los ajustes del teléfono, Notificaciones, Mictlan.',
          ),
        ),
      ),
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow(
    this.alert,
    this.client, {
    required this.alerts,
    required this.reload,
    this.extra,
  });
  final ServerAlert alert;
  final AlertsClient alerts;
  final Future<void> Function() reload;
  final PanelClient client;

  /// Sustituye al texto de la alerta.
  final Widget? extra;

  Future<void> _restart(BuildContext context) async {
    final name = alert.service!;
    final ok = await confirm(
      context,
      title: tr('¿Iniciar el servicio?'),
      body: tr(
        'Se iniciará si está detenido, o se reiniciará si ya está en marcha.',
      ),
      action: tr('Iniciar'),
    );
    if (!ok || !context.mounted) return;
    await runAction(context, () async {
      final found = [
        for (final s in await client.services())
          if (s.id == name || name == 'php' && s.id.startsWith('php-fpm')) s,
      ];
      if (found.isEmpty) {
        throw PanelException(
          tr(
            'Este panel no controla ese servicio. Hay que iniciarlo en el servidor.',
          ),
        );
      }
      // Con varias versiones de PHP, tocar solo las que están detenidas.
      final stopped = found.where((s) => !s.running).toList();
      for (final s in stopped.isEmpty ? found : stopped) {
        await client.controlService(
          s,
          s.running ? ServiceAction.restart : ServiceAction.start,
        );
      }
    }, done: tr('Servicio iniciado.'));
  }

  Future<void> _block(BuildContext context) async {
    final ip = alert.ip!;
    final ok = await confirm(
      context,
      title: tr('¿Bloquear {0}?', [ip]),
      body: tr(
        '{0}\n\nComprueba que no sea tu propia conexión: te quedarías fuera.',
        [client.blockEffect],
      ),
      action: tr('Bloquear'),
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await runAction(
      context,
      () => client.blockIp(ip),
      done: tr('{0} quedó bloqueada.', [ip]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = StatusColors.of(context);
    final buttons = [
      if (alert.service != null)
        OutlinedButton(
          onPressed: () => _restart(context),
          child: Text(tr('Iniciar servicio')),
        ),
      if (alert.ip != null)
        OutlinedButton(
          onPressed: () => _block(context),
          child: Text(tr('Bloquear {0}', [alert.ip])),
        ),
    ];
    return StateRow(
      icon: switch (alert.level) {
        AlertLevel.critical => StateIcon(Ic.circleX, colors.bad, tr('Grave')),
        AlertLevel.warning => StateIcon(
          Ic.triangleAlert,
          colors.warn,
          tr('Aviso'),
        ),
        AlertLevel.info => StateIcon(
          Ic.info,
          theme.colorScheme.onSurfaceVariant,
          tr('Información'),
        ),
      },
      over: alert.kind.label,
      overEnd: _clock(alert.time),
      title: alert.title,
      children: [
        const SizedBox(height: 2),
        extra ??
            Text(
              alert.body,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        if (alert.cert case final site?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: RenewCertificate(client: alerts, site: site, onDone: reload),
          ),
        if (buttons.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
          ),
      ],
    );
  }
}

String _clock(DateTime t) =>
    '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';

int _daysAgo(DateTime t, DateTime now) => DateTime.utc(
  now.year,
  now.month,
  now.day,
).difference(DateTime.utc(t.year, t.month, t.day)).inDays;

String formatWhenDay(DateTime t, DateTime now) => switch (_daysAgo(t, now)) {
  0 => tr('Hoy'),
  1 => tr('Ayer'),
  _ => formatDate(t),
};

String formatWhen(DateTime t, DateTime now) => switch (_daysAgo(t, now)) {
  0 => tr('Hoy, {0}', [_clock(t)]),
  1 => tr('Ayer, {0}', [_clock(t)]),
  _ => '${formatDate(t)}, ${_clock(t)}',
};

/// Qué avisa, desde cuánto y por dónde.
class AlertSettingsPage extends StatefulWidget {
  const AlertSettingsPage({
    super.key,
    required this.client,
    required this.phone,
  });
  final AlertsClient client;
  final PhoneAlerts? phone;

  @override
  State<AlertSettingsPage> createState() => _AlertSettingsPageState();
}

class _AlertSettingsPageState extends State<AlertSettingsPage> {
  AlertState? _state;
  Object? _error;

  /// Lo que se ve mientras el servidor confirma.
  late AlertSettings _settings;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _use(AlertState s) => setState(() {
    _state = s;
    _settings = s.settings;
  });

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final s = await widget.client.fetch();
      if (mounted) _use(s);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save(AlertSettings next) async {
    setState(() => _settings = next);
    try {
      final s = await widget.client.saveSettings(next);
      if (mounted && identical(_settings, next)) _use(s);
    } catch (e) {
      if (!mounted) return;
      setState(() => _settings = _state!.settings);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(describeError(e))));
    }
  }

  Future<void> _rules(AlertRules rules) async {
    final s = await Navigator.of(context).push(
      MaterialPageRoute<AlertState>(
        builder: (_) => RulesPage(client: widget.client, rules: rules),
      ),
    );
    if (s != null && mounted) _use(s);
  }

  Future<void> _channel(ChannelSpec spec) async {
    final s = await Navigator.of(context).push(
      MaterialPageRoute<AlertState>(
        builder: (_) => ChannelPage(
          spec: spec,
          client: widget.client,
          channels: _state!.channels,
        ),
      ),
    );
    if (s != null && mounted) _use(s);
  }

  @override
  Widget build(BuildContext context) => BigPage(
    title: tr('Ajustes de alertas'),
    body: _error != null
        ? MessageView(
            icon: Ic.cloudOff,
            text: describeError(_error!),
            actionLabel: tr('Reintentar'),
            onAction: _load,
          )
        : _state == null
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: listPadding(context),
            children: [
              if (widget.phone case final phone?) ...[
                Section(tr('Este teléfono'), first: true),
                ListenableBuilder(
                  listenable: phone,
                  builder: (context, _) => Group(
                    children: [
                      SwitchListTile(
                        title: Text(tr('Notificaciones de Mictlan')),
                        subtitle: Text(
                          Theme.of(context).platform == TargetPlatform.iOS
                              ? tr(
                                  'Al momento con la app abierta. Cerrada, cuando iOS lo permite: puede tardar horas.',
                                )
                              : tr('Al momento, también con la app cerrada.'),
                        ),
                        value: phone.enabled,
                        onChanged: (on) => on
                            ? enablePhoneAlerts(context, phone)
                            : phone.setEnabled(false),
                      ),
                      if (phone.enabled)
                        ListTile(
                          title: Text(tr('Enviar una prueba')),
                          trailing: const Icon(Ic.send, size: 18),
                          onTap: () => runAction(
                            context,
                            () => widget.client.test('app'),
                            done: tr('Prueba enviada.'),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              Section(tr('Qué avisar'), first: widget.phone == null),
              Group(
                children: [
                  for (final k in AlertKind.values)
                    if (k != AlertKind.other)
                      SwitchListTile(
                        title: Text(k.label),
                        subtitle: Text(k.detail),
                        value: !_settings.muted.contains(k.name),
                        onChanged: (on) => _save(
                          _settings.copyWith(
                            muted: on
                                ? ({..._settings.muted}..remove(k.name))
                                : {..._settings.muted, k.name},
                          ),
                        ),
                      ),
                ],
              ),
              Section(tr('A partir de cuánto')),
              Group(
                children: [
                  _Limit(
                    tr('Disco'),
                    _settings.disk,
                    (v) => _save(_settings.copyWith(disk: v)),
                  ),
                  _Limit(
                    'CPU',
                    _settings.cpu,
                    (v) => _save(_settings.copyWith(cpu: v)),
                  ),
                  _Limit(
                    tr('Memoria'),
                    _settings.memory,
                    (v) => _save(_settings.copyWith(memory: v)),
                  ),
                ],
              ),
              if (_state!.rules case final rules?) ...[
                Section(tr('Responder a ataques')),
                Group(
                  children: [
                    LinkRow(
                      leading: const IconTile(Ic.bot, Tint.violet),
                      title: tr('Reglas propuestas por Claude'),
                      detail: rules.problem.isNotEmpty
                          ? rules.problem
                          : rules.on
                          ? tr('Activo')
                          : tr('Apagado'),
                      onTap: () => _rules(rules),
                    ),
                  ],
                ),
              ],
              Section(tr('Avisar también por')),
              Group(
                inset: tileInset,
                children: [
                  for (final spec in channelSpecs)
                    LinkRow(
                      leading: switch (spec.id) {
                        'whatsapp' => const IconTile(
                          Ic.messageCircle,
                          Tint.green,
                        ),
                        'telegram' => const IconTile(Ic.send, Tint.blue),
                        _ => const IconTile(Ic.hash, Tint.red),
                      },
                      title: spec.label,
                      detail: _state!.channels[spec.id]?['on'] == true
                          ? tr('Activo')
                          : tr('Apagado'),
                      onTap: () => _channel(spec),
                    ),
                ],
              ),
            ],
          ),
  );
}

class _Limit extends StatefulWidget {
  const _Limit(this.label, this.value, this.onSave);
  final String label;
  final int value;
  final ValueChanged<int> onSave;

  @override
  State<_Limit> createState() => _LimitState();
}

class _LimitState extends State<_Limit> {
  /// Solo mientras se arrastra.
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final value = _dragging ?? widget.value.toDouble();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              Text(
                '${value.round()} %',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ],
          ),
          Slider(
            min: 50,
            max: 95,
            divisions: 9,
            value: value.clamp(50, 95),
            label: '${value.round()} %',
            semanticFormatterCallback: (v) => '${widget.label} ${v.round()} %',
            onChanged: (v) => setState(() => _dragging = v),
            onChangeEnd: (v) {
              setState(() => _dragging = null);
              widget.onSave(v.round());
            },
          ),
        ],
      ),
    );
  }
}

class ChannelField {
  const ChannelField(
    this.key,
    this.label, {
    this.help,
    this.secret = false,
    this.initial = '',
  });
  final String key;
  final String label;
  final String? help;
  final bool secret;
  final String initial;
}

class ChannelSpec {
  const ChannelSpec(this.id, this.label, this.intro, this.fields);
  final String id;
  final String label;
  final String intro;
  final List<ChannelField> fields;
}

const channelSpecs = [
  ChannelSpec(
    'whatsapp',
    'WhatsApp',
    'Usa tu API de WhatsApp Business de Meta y una plantilla aprobada.',
    [
      ChannelField(
        'phoneId',
        'Identificador del número',
        help:
            'En Meta for Developers, WhatsApp, Configuración de la API. No es '
            'el número de teléfono.',
      ),
      ChannelField(
        'token',
        'Token de acceso',
        help: 'Usa uno permanente: el temporal vence en un día.',
        secret: true,
      ),
      ChannelField(
        'to',
        'Tu WhatsApp',
        help: 'Con código de país: +525512345678',
      ),
      ChannelField('template', 'Plantilla', initial: 'alerta_servidor'),
      ChannelField('language', 'Idioma de la plantilla', initial: 'es_MX'),
    ],
  ),
  ChannelSpec(
    'telegram',
    'Telegram',
    'Crea un bot con @BotFather y escríbele un primer mensaje.',
    [
      ChannelField(
        'token',
        'Token del bot',
        help: 'Te lo da @BotFather.',
        secret: true,
      ),
      ChannelField('chat', 'Tu ID de chat', help: 'Te lo da @userinfobot.'),
    ],
  ),
  ChannelSpec(
    'slack',
    'Slack',
    'Crea un Incoming Webhook en tu espacio de Slack.',
    [
      ChannelField(
        'url',
        'Dirección del webhook',
        help: 'Empieza con https://hooks.slack.com/services/',
        secret: true,
      ),
    ],
  ),
];

class ChannelPage extends StatefulWidget {
  const ChannelPage({
    super.key,
    required this.spec,
    required this.client,
    required this.channels,
  });
  final ChannelSpec spec;
  final AlertsClient client;
  final AlertChannels channels;

  @override
  State<ChannelPage> createState() => _ChannelPageState();
}

class _ChannelPageState extends State<ChannelPage> {
  late final Map<String, dynamic> _saved =
      widget.channels[widget.spec.id] ?? const {};
  late bool _on = _saved['on'] == true;
  late final _fields = {
    for (final f in widget.spec.fields)
      f.key: TextEditingController(
        text: '${_saved[f.key] ?? ''}'.isEmpty ? f.initial : '${_saved[f.key]}',
      ),
  };

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save({required bool test}) async {
    final navigator = Navigator.of(context);
    AlertState? saved;
    final ok = await runAction(
      context,
      () async {
        saved = await widget.client.saveChannels({
          ...widget.channels,
          widget.spec.id: {
            'on': _on,
            for (final e in _fields.entries) e.key: e.value.text.trim(),
          },
        });
        if (test) await widget.client.test(widget.spec.id);
      },
      done: test
          ? tr('Prueba enviada. Revisa {0}.', [widget.spec.label])
          : tr('{0} guardado.', [widget.spec.label]),
    );
    if (ok && mounted) navigator.pop(saved);
  }

  @override
  Widget build(BuildContext context) => BigPage(
    title: widget.spec.label,
    over: tr('Avisar también por'),
    body: ListView(
      padding: listPadding(context),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
          child: Text(tr(widget.spec.intro)),
        ),
        Group(
          children: [
            SwitchListTile(
              title: Text(tr('Avisar por {0}', [widget.spec.label])),
              value: _on,
              onChanged: (v) => setState(() => _on = v),
            ),
          ],
        ),
        for (final f in widget.spec.fields)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: TextField(
              controller: _fields[f.key],
              obscureText: f.secret,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: tr(f.label),
                helperText: f.help == null ? null : tr(f.help!),
              ),
            ),
          ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => _save(test: _on),
          child: Text(_on ? tr('Guardar y probar') : tr('Guardar')),
        ),
        const SizedBox(height: 12),
        Text(
          tr('Estos datos se guardan en tu servidor, no en el teléfono.'),
          style: Theme.of(context).textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}
