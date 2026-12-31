import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../panels/alerts.dart';
import 'theme.dart';
import 'widgets.dart';
import '../l10n.dart';

String expiryText(DateTime expires, DateTime now) {
  final left = expires.difference(now);
  if (left.isNegative) return tr('El certificado ya venció');
  // 9 días y 23 horas son 10 días.
  final days = left.inHours < 48 ? left.inDays : (left.inHours + 12) ~/ 24;
  return switch (days) {
    0 => tr('El certificado vence en menos de un día'),
    1 => tr('El certificado vence en 1 día'),
    final d => tr('El certificado vence en {0} días', [d]),
  };
}

class ExpiryLabel extends StatelessWidget {
  const ExpiryLabel(this.expires, {super.key});
  final DateTime expires;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final days = expires.difference(now).inDays;
    final colors = StatusColors.of(context);
    return Text(
      expiryText(expires, now),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: days < 3
            ? colors.bad
            : days < 14
            ? colors.warn
            : null,
      ),
    );
  }
}

/// Vencimiento de un sitio, y el botón para renovarlo cuando toca.
class CertificateStatus extends StatelessWidget {
  const CertificateStatus(
    this.certificate, {
    super.key,
    required this.client,
    required this.reload,
  });
  final SiteCertificate certificate;
  final AlertsClient client;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final c = certificate;
    final small = Theme.of(context).textTheme.bodySmall;
    final soon = c.expires.difference(DateTime.now()).inDays < 30;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExpiryLabel(c.expires),
        if (c.problem case final p? when soon && p.text.isNotEmpty)
          Text(p.text, style: small),
        if (c.error.isNotEmpty && !c.busy) Text(c.error, style: small),
        if (c.problem == null || c.busy)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: RenewCertificate(
              key: ValueKey(c.site),
              client: client,
              site: c.site,
              busy: c.busy,
              onDone: reload,
            ),
          ),
      ],
    );
  }
}

/// Pide la renovación y sigue cómo va mientras esté a la vista. El servidor
/// la termina igual, y al acabar manda una alerta.
class RenewCertificate extends StatefulWidget {
  const RenewCertificate({
    super.key,
    required this.client,
    required this.site,
    required this.onDone,
    this.busy = false,
  });
  final AlertsClient client;
  final String site;
  final bool busy;
  final Future<void> Function() onDone;

  @override
  State<RenewCertificate> createState() => _RenewCertificateState();
}

class _RenewCertificateState extends State<RenewCertificate> {
  static const _every = Duration(seconds: 4);
  late bool _busy = widget.busy;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (_busy) _timer = Timer(_every, _follow);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    final ok = await confirm(
      context,
      title: tr('¿Renovar el SSL de {0}?', [widget.site]),
      body: tr(
        'aaPanel pedirá uno nuevo a Let’s Encrypt y lo instalará. Puede tardar unos minutos; el sitio sigue funcionando y puedes cerrar la app.',
      ),
      action: tr('Renovar'),
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      _seen(await widget.client.renewCertificate(widget.site));
    } catch (e) {
      _finish(describeError(e));
    }
  }

  Future<void> _follow() async {
    try {
      _seen(await widget.client.certificates());
    } catch (_) {
      // Un corte de red no dice nada de la renovación.
      if (mounted) _timer = Timer(_every, _follow);
    }
  }

  void _seen(List<SiteCertificate> list) {
    if (!mounted) return;
    final c = list.where((c) => c.site == widget.site).firstOrNull;
    if (c != null && c.busy) {
      _timer = Timer(_every, _follow);
    } else {
      _finish(
        c == null
            ? tr('El servidor ya no encuentra ese certificado.')
            : c.error.isEmpty
            ? tr('Se renovó el SSL de {0}.', [widget.site])
            : c.error,
      );
    }
  }

  void _finish(String text) {
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 8)),
      );
    unawaited(widget.onDone());
  }

  @override
  Widget build(BuildContext context) => _busy
      ? Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Flexible(child: Text(tr('Renovando. Puede tardar unos minutos.'))),
          ],
        )
      : FilledButton.tonal(onPressed: _start, child: Text(tr('Renovar SSL')));
}
