import 'package:material_ui/material_ui.dart';

import '../data/app_lock.dart';
import '../l10n.dart';
import 'parts.dart';

/// Tapa toda la app, diálogos incluidos, mientras está bloqueada o detrás de
/// otra. Lo de debajo sigue vivo: al volver se está donde se dejó.
class LockGate extends StatelessWidget {
  const LockGate({super.key, required this.lock, required this.child});
  final AppLock lock;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: lock,
    builder: (context, child) {
      final hidden = lock.locked || lock.covered;
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: hidden,
            child: ExcludeFocus(excluding: lock.locked, child: child!),
          ),
          if (hidden) _LockView(lock),
        ],
      );
    },
    child: child,
  );
}

class _LockView extends StatelessWidget {
  const _LockView(this.lock);
  final AppLock lock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Al tapar para el selector de apps, o antes de saber si hay bloqueo, no
    // hay nada que pulsar.
    final ask = lock.locked && (lock.ready || lock.problem != null);
    // Lo primero que se ve al abrir, hasta saber si hay bloqueo.
    if (lock.locked && !ask) return const Splash();
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Mictlan', style: theme.textTheme.headlineLarge),
                if (ask) ...[
                  const SizedBox(height: 8),
                  Text(
                    lock.problem ?? tr('La app está bloqueada.'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: lock.busy ? null : lock.unlock,
                    child: Text(tr('Desbloquear')),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
