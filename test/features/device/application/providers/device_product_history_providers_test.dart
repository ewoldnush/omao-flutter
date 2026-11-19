import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/providers/device_product_history_providers.dart';
import 'package:omao_app/features/device/domain/models/device_product_history.dart';
import 'package:omao_app/features/device/domain/repositories/device_product_history_repository.dart';

void main() {
  test('device.product-history.provider.reads-local-history-only', () async {
    final repository =
        _FakeDeviceProductHistoryRepository(<DeviceProductHistory>[
          DeviceProductHistory(
            product: OmaoProductId.omaoMio,
            firstConnectedAt: DateTime.utc(2026, 1, 2),
            lastConnectedAt: DateTime.utc(2026, 2, 3),
            lastDeviceId: 'mio-logical-id',
            lastDeviceName: 'OMAO-MIO',
          ),
        ]);
    final container = ProviderContainer(
      overrides: <Override>[
        deviceProductHistoryRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);

    final histories = await container.read(deviceProductHistoryProvider.future);

    expect(repository.readCalls, 1);
    expect(histories, hasLength(1));
    expect(histories.single.product, OmaoProductId.omaoMio);
    expect(histories.single.lastDeviceId, 'mio-logical-id');
  });
}

class _FakeDeviceProductHistoryRepository
    implements DeviceProductHistoryRepository {
  _FakeDeviceProductHistoryRepository(this.histories);

  final List<DeviceProductHistory> histories;
  var readCalls = 0;

  @override
  Future<List<DeviceProductHistory>> getConnectedProductHistories() async {
    readCalls += 1;
    return histories;
  }

  @override
  Future<void> recordProductConnected({
    required OmaoProductId product,
    required DateTime connectedAt,
    String? deviceId,
    String? deviceName,
  }) => throw UnimplementedError();
}
