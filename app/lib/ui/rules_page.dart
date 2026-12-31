import 'package:material_ui/material_ui.dart';

import '../panels/alerts.dart';
import 'theme.dart';
import 'widgets.dart';
import '../l10n.dart';
import 'parts.dart';

/// Regla propuesta dentro de su alerta: qué bloquea, a cuántas peticiones afecta y
/// los botones para aplicarla, descartarla o deshacerla.
class RuleDetails extends StatelessWidget {
  const RuleDetails(this.rule, this.client, this.reload, {super.key});
  final RuleProposal rule;
  final AlertsClient client;
  final Future<void> Function() reload;

  String get _impact => rule.matched == null
      ? tr('No se pudo calcular a cuántas peticiones afecta.')
      : tr('Habría parado unas {0} de {1} peticiones {2}.', [
          rule.matched,
          rule.total,
          rule.days == 1 ? tr('en 24 horas') : tr('en {0} días', [rule.days]),
        ]);

  Future<void> _run(BuildContext context, String action, String done) async {
    await runAction(context, () => client.rule(rule.id, action), done: done);
    // También tras un fallo: la propuesta pudo cambiar desde otro teléfono.
    await reload();
  }

  Future<void> _apply(BuildContext context) async {
    final ok = await confirm(
      context,
      title: tr('¿Aplicar en {0}?', [rule.zone]),
      body: [
        tr('Cloudflare bloqueará {0} en {1} y todos sus subdominios.', [
          rule.blocks.join(', '),
          rule.zone,
        ]),
        _impact,
        ...rule.warnings,
        tr('Puedes deshacerlo aquí mismo.'),
      ].join('\n\n'),
      action: tr('Aplicar'),
    );
    if (ok && context.mounted) {
      await _run(context, 'apply', tr('Regla activa en {0}.', [rule.zone]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = StatusColors.of(context);
    final soft = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(rule.text, style: soft),
        const SizedBox(height: 8),
        Text(
          tr('Bloquea {0}', [rule.blocks.join(', ')]),
          style: theme.textTheme.titleSmall,
        ),
        Text(_impact, style: soft),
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
              RuleStatus.applied => tr('Aplicada'),
              RuleStatus.undone => tr('Deshecha'),
              _ => tr('Descartada'),
            },
          ),
        Wrap(
          spacing: 8,
          children: [
            if (rule.status == RuleStatus.applied)
              OutlinedButton(
                onPressed: () =>
                    _run(context, 'undo', tr('La regla ya no está activa.')),
                child: Text(tr('Deshacer')),
              )
            else
              FilledButton(
                onPressed: () => _apply(context),
                child: Text(tr('Aplicar')),
              ),
            if (rule.status == RuleStatus.pending)
              TextButton(
                onPressed: () =>
                    _run(context, 'dismiss', tr('Propuesta descartada.')),
                child: Text(tr('Descartar')),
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
      done: tr('Claves guardadas en el servidor.'),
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
    return BigPage(
      title: tr('Reglas con Claude'),
      body: ListView(
        padding:
            listPadding(context) + const EdgeInsets.symmetric(horizontal: 4),
        children: [
          Text(
            tr(
              'Cuando un bot escanee un sitio, Claude te explicará qué buscaba y propondrá qué bloquear en Cloudflare. Nada se aplica sin tu permiso.',
            ),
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
                tr('Dominios: {0}. Consultas de hoy: {1} de {2}.', [
                  rules.zones.join(', '),
                  rules.used,
                  rules.limit,
                ]),
              ),
            ),
          _field(
            _claude,
            tr('Clave de API de Claude'),
            tr(
              'Se crea en platform.claude.com, API keys. Se paga por uso: cada consulta cuesta unos centavos de dólar.',
            ),
          ),
          _field(
            _cloudflare,
            tr('Token de Cloudflare'),
            tr(
              'En Mi perfil, Tokens de API, Crear token personalizado. Permisos de Zona: Zone Read, Zone WAF Edit y Analytics Read. Limítalo a los dominios que quieras proteger.',
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _save,
            child: Text(tr('Guardar y comprobar')),
          ),
          const SizedBox(height: 12),
          Text(
            tr(
              'Las claves se guardan en tu servidor, no en el teléfono. A Claude se le envían el nombre del sitio y las direcciones que probó el bot, sin IP ni datos de clientes. Anthropic los conserva 30 días. Deja los campos vacíos para apagarlo.',
            ),
            style: small,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
