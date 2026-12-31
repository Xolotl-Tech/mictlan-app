import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../panels/panel_http.dart';
import 'theme.dart';
import '../l10n.dart';

String describeError(Object e) => e is PanelException
    ? e.message
    : tr('El panel devolvió datos que la app no entiende.');

class UsageBar extends StatelessWidget {
  const UsageBar({
    super.key,
    required this.label,
    required this.percent,
    this.detail,
  });
  final String label;
  final double percent;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = StatusColors.of(context).forPercent(percent);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '${percent.round()} %',
              style: theme.textTheme.titleSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (percent / 100).clamp(0, 1).toDouble(),
            minHeight: 8,
            color: color,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
            semanticsLabel: label,
          ),
        ),
        if (detail != null) ...[
          const SizedBox(height: 4),
          Text(
            detail!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// Punto de color con texto: el estado nunca depende solo del color.
class StatusLabel extends StatelessWidget {
  const StatusLabel({super.key, required this.ok, required this.text});

  /// Nulo: ni bien ni mal, por ejemplo algo que ya terminó.
  final bool? ok;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = StatusColors.of(context);
    final color = switch (ok) {
      true => colors.ok,
      false => colors.bad,
      null => Theme.of(context).colorScheme.onSurfaceVariant,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          ok == true ? Icons.circle : Icons.circle_outlined,
          size: 10,
          color: color,
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
        ),
      ],
    );
  }
}

class MessageView extends StatelessWidget {
  const MessageView({
    super.key,
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });
  final IconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 20),
              FilledButton.tonal(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  bool destructive = false,
}) async {
  final scheme = Theme.of(context).colorScheme;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: scheme.error,
                      foregroundColor: scheme.onError,
                    )
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

/// Pregunta si se confía en un certificado autofirmado concreto.
Future<bool> confirmCertificate(BuildContext context, UntrustedCertificate e) {
  final f = e.fingerprint.toUpperCase();
  final groups = [for (var i = 0; i < f.length; i += 4) f.substring(i, i + 4)]
      .join(' ');
  return confirm(
    context,
    title: e.changed
        ? tr('El certificado cambió')
        : tr('Certificado sin verificar'),
    body: e.changed
        ? tr(
            'No es el que aceptaste antes. Si no renovaste el certificado del panel, no continúes: alguien podría estar interceptando la conexión.\n\nHuella SHA-256:\n{0}',
            [groups],
          )
        : tr(
            'Es normal en un panel que usa un certificado propio. Si aceptas, la app solo confiará en este certificado y te avisará si cambia.\n\nHuella SHA-256:\n{0}',
            [groups],
          ),
    action: tr('Confiar'),
    destructive: e.changed,
  );
}

const listPadding = EdgeInsets.fromLTRB(16, 8, 16, 24);

/// Ejecuta una acción con aviso de progreso y de resultado.
Future<bool> runAction(
  BuildContext context,
  Future<void> Function() action, {
  required String done,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final barrier = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(child: CircularProgressIndicator()),
    ),
  );
  unawaited(navigator.push(barrier));
  String text;
  var ok = false;
  try {
    await action();
    text = done;
    ok = true;
  } catch (e) {
    text = describeError(e);
  }
  if (barrier.isActive) navigator.removeRoute(barrier);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: Duration(seconds: ok ? 4 : 8),
      ),
    );
  return ok;
}
