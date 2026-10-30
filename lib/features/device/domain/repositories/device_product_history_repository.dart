import '../../../../core/devices/models/omao_product_id.dart';
import '../models/device_product_history.dart';

/// Local, account-scoped history of successfully connected device products.
///
/// This differs from [DeviceHistoryRepository], which is the best-effort
/// backend `/userDevices` history used by the story gate.
abstract class DeviceProductHistoryRepository {
  Future<List<DeviceProductHistory>> getConnectedProductHistories();

  Future<void> recordProductConnected({
    required OmaoProductId product,
    required DateTime connectedAt,
    String? deviceId,
    String? deviceName,
  });
}
