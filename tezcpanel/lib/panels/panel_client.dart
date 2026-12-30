import 'aapanel_client.dart';
import 'models.dart';
import 'tezcapanel_client.dart';

/// Lo que la app sabe pedirle a un panel. Para admitir otro panel basta con
/// implementar esta clase y añadirlo a [PanelKind] y a [PanelClient.create].
abstract class PanelClient {
  static PanelClient create(ServerConfig config) => switch (config.kind) {
    PanelKind.aapanel => AaPanelClient(config),
    PanelKind.tezcapanel => TezcapanelClient(config),
  };

  /// Si el panel permite pausar y reactivar sitios de verdad.
  bool get canToggleSites;

  /// Si el panel permite reiniciar el servidor completo.
  bool get canReboot;

  Future<Metrics> metrics();
  Future<List<PanelService>> services();
  Future<void> controlService(PanelService service, ServiceAction action);
  Future<List<Site>> sites();
  Future<void> setSiteActive(Site site, bool active);
  Future<List<PanelDatabase>> databases();
  Future<void> backupDatabase(PanelDatabase db);
  Future<void> reboot();

  /// Impide la entrada desde una dirección.
  Future<void> blockIp(String ip);

  /// Qué deja de poder hacer una dirección bloqueada en este panel.
  String get blockEffect;
  void close();
}
