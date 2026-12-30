import 'package:material_ui/material_ui.dart';

import '../panels/alerts.dart';
import 'theme.dart';
import 'widgets.dart';

/// Regla propuesta dentro de su alerta: qué bloquea, a cuántas peticiones afecta y
/// los botones para aplicarla, descartarla o deshacerla.
class RuleDetails extends StatelessWidget {
  const RuleDetails(this.rule, this.client, this.reload, {super.key});
  final RuleProposal rule;
  final AlertsClient client;
  final Future<void> Function() reload;

  String get _impact => rule.matched == null
      ? 'No se pudo calcular a cuántas peticiones afecta.'
      : 'Habría parado unas ${rule.matched} de ${rule.total} '
            'peticiones ${rule.days == 1 ? 'en 24 horas' : 'en ${rule.days} días'}.';

  Future<void> _run(BuildContext context, String action, String done) async {
    await runAction(context, () => client.rule(rule.id, action), done: done);
    // También tras un fallo: la propuesta pudo cambiar desde otro teléfono.
    await reload();
  }

  Future<void> _apply(BuildContext context) async {
    final ok = await confirm(
      context,
      title: '¿Aplicar en ${rule.zone}?',
      body: [
        'Cloudflare bloqueará ${rule.blocks.join(', ')} en ${rule.zone} y '
            'todos sus subdominios.',
        _impact,
        ...rule.warnings,
        'Puedes deshacerlo aquí mismo.',
      ].join('\n\n'),
      action: 'Aplicar',
    );
    if (ok && context.mounted) {
      await _run(context, 'apply', 'Regla activa en ${rule.zone}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = StatusColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(rule.text),
        const SizedBox(height: 8),
        Text(
          'Bloquea ${rule.blocks.join(', ')}',
          style: theme.textTheme.titleSmall,
        ),
        Text(_impact),
        for (final w in rule.warnings)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(w, style: TextStyle(color: colors.warn)),
          ),
        const SizedBox(height: 8),
        if (rule.status != RuleStatus.pending)
          StatusLabel(
            ok: rule.status == RuleStatus.applied,
            text: switch (rule.status) {
              RuleStatus.applied => 'Aplicada',
              RuleStatus.undone => 'Deshecha',
              _ => 'Descartada',
            },
          ),
        Wrap(
          spacing: 8,
          children: [
            if (rule.status == RuleStatus.applied)
              FilledButton.tonal(
                onPressed: () =>
                    _run(context, 'undo', 'La regla ya no está activa.'),
                child: const Text('Deshacer'),
              )
            else
              FilledButton(
                onPressed: () => _apply(context),
                child: const Text('Aplicar'),
              ),
            if (rule.status == RuleStatus.pending)
              TextButton(
                onPressed: () =>
                    _run(context, 'dismiss', 'Propuesta descartada.'),
                child: const Text('Descartar'),
              ),
          ],
        ),
      ],
    );
  }
}

/// Las dos claves que necesita el servidor para proponer reglas.
class RulesPage extends StatefulWidget {
  const RulesPage({super.key, required this.client, required this.rules});
  final AlertsClient client;
  final AlertRules rules;

  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  late final _claude = TextEditingController(text: widget.rules.claude);
  late final _cloudflare = TextEditingController(text: widget.rules.cloudflare);

  @override
  void dispose() {
    _claude.dispose();
    _cloudflare.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final navigator = Navigator.of(context);
    AlertState? saved;
    final ok = await runAction(
      context,
      () async => saved = await widget.client.saveRuleKeys(
        claude: _claude.text.trim(),
        cloudflare: _cloudflare.text.trim(),
      ),
      done: 'Claves guardadas en el servidor.',
    );
    if (ok && mounted) navigator.pop(saved);
  }

  Widget _field(TextEditingController c, String label, String help) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: TextField(
      controller: c,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: label,
        helperText: help,
        helperMaxLines: 6,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final rules = widget.rules;
    final small = Theme.of(context).textTheme.bodySmall;
    return Scaffold(
      appBar: AppBar(title: const Text('Reglas con Claude')),
      body: ListView(
        padding: listPadding,
        children: [
          const Text(
            'Cuando un bot escanee un sitio, Claude te explicará qué buscaba y '
            'propondrá qué bloquear en Cloudflare. Nada se aplica sin tu '
            'permiso.',
          ),
          if (rules.problem.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                rules.problem,
                style: TextStyle(color: StatusColors.of(context).bad),
              ),
            ),
          if (rules.on)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Dominios: ${rules.zones.join(', ')}. Consultas de hoy: '
                '${rules.used} de ${rules.limit}.',
              ),
            ),
          _field(
            _claude,
            'Clave de API de Claude',
            'Se crea en platform.claude.com, API keys. Se paga por uso: cada '
                'consulta cuesta unos centavos de dólar.',
          ),
          _field(
            _cloudflare,
            'Token de Cloudflare',
            'En Mi perfil, Tokens de API, Crear token personalizado. Permisos '
                'de Zona: Zone Read, Zone WAF Edit y Analytics Read. Limítalo '
                'a los dominios que quieras proteger.',
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _save,
            child: const Text('Guardar y comprobar'),
          ),
          const SizedBox(height: 12),
          Text(
            'Las claves se guardan en tu servidor, no en el teléfono. A Claude '
            'se le envían el nombre del sitio y las direcciones que probó el '
            'bot, sin IP ni datos de clientes. Anthropic los conserva 30 días. '
            'Deja los campos vacíos para apagarlo.',
            style: small,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
