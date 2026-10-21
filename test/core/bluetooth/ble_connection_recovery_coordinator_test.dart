import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_recovery_coordinator.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/ble_signal_frame_encoder.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';

void main() {
  group('core.bluetooth.connection-recovery-coordinator', () {
    test(
      'core.bluetooth.connection-recovery.none-policy-never-starts-recovery',
      () async {
        var calls = 0;
        final coordinator = BleConnectionRecoveryCoordinator(
          attemptRecovery: (_) async {
            calls++;
            return true;
          },
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(),
        );

        expect(await coordinator.ensureReady(isReady: false), isFalse);
        expect(calls, 0);
      },
    );

    test(
      'core.bluetooth.connection-recovery.no-active-request-never-starts-recovery',
      () async {
        var calls = 0;
        final coordinator = BleConnectionRecoveryCoordinator(
          attemptRecovery: (_) async {
            calls++;
            return true;
          },
        );

        expect(await coordinator.ensureReady(isReady: false), isFalse);
        expect(calls, 0);
      },
    );

    test(
      'core.bluetooth.connection-recovery.while-active-recovers-retained-device',
      () async {
        BleDiscoveredDevice? recoveredDevice;
        final device = _device('one');
        final coordinator = BleConnectionRecoveryCoordinator(
          attemptRecovery: (candidate) async {
            recoveredDevice = candidate;
            return true;
          },
        )..activate(
          device: device,
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        expect(await coordinator.ensureReady(isReady: false), isTrue);
        expect(recoveredDevice, same(device));
        expect(coordinator.hasActiveRequest, isTrue);
      },
    );

    test(
      'core.bluetooth.connection-recovery.ready-session-skips-recovery',
      () async {
        var calls = 0;
        final coordinator = BleConnectionRecoveryCoordinator(
          attemptRecovery: (_) async {
            calls++;
            return true;
          },
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        expect(await coordinator.ensureReady(isReady: true), isTrue);
        expect(calls, 0);
      },
    );

    test(
      'core.bluetooth.connection-recovery.retries-failed-attempts-with-configured-delay',
      () async {
        final delays = <Duration>[];
        var calls = 0;
        final coordinator = BleConnectionRecoveryCoordinator(
          retryDelays: const <Duration>[
            Duration(milliseconds: 10),
            Duration(milliseconds: 20),
          ],
          wait: (delay, _) async => delays.add(delay),
          attemptRecovery: (_) async => ++calls == 3,
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        expect(await coordinator.ensureReady(isReady: false), isTrue);
        expect(calls, 3);
        expect(delays, const <Duration>[
          Duration(milliseconds: 10),
          Duration(milliseconds: 20),
        ]);
      },
    );

    test(
      'core.bluetooth.connection-recovery.retries-thrown-attempt-and-reports-exhaustion',
      () async {
        var calls = 0;
        final coordinator = BleConnectionRecoveryCoordinator(
          retryDelays: const <Duration>[Duration.zero],
          wait: (_, __) async {},
          attemptRecovery: (_) async {
            calls++;
            throw StateError('native connect failed');
          },
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        expect(await coordinator.ensureReady(isReady: false), isFalse);
        expect(calls, 2);
      },
    );

    test(
      'core.bluetooth.connection-recovery.exhausted-recovery-allows-a-fresh-attempt',
      () async {
        var calls = 0;
        final coordinator = BleConnectionRecoveryCoordinator(
          retryDelays: const <Duration>[],
          attemptRecovery: (_) async => ++calls == 2,
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        expect(await coordinator.ensureReady(isReady: false), isFalse);
        expect(await coordinator.ensureReady(isReady: false), isTrue);
        expect(calls, 2);
      },
    );

    test(
      'core.bluetooth.connection-recovery.concurrent-ensure-shares-one-recovery',
      () async {
        final gate = Completer<bool>();
        var calls = 0;
        final coordinator = BleConnectionRecoveryCoordinator(
          attemptRecovery: (_) {
            calls++;
            return gate.future;
          },
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        final first = coordinator.ensureReady(isReady: false);
        final second = coordinator.ensureReady(isReady: false);
        expect(calls, 1);

        gate.complete(true);
        expect(await first, isTrue);
        expect(await second, isTrue);
      },
    );

    test(
      'core.bluetooth.connection-recovery.revoke-during-backoff-prevents-next-attempt',
      () async {
        final delayGate = Completer<void>();
        var calls = 0;
        final coordinator = BleConnectionRecoveryCoordinator(
          retryDelays: const <Duration>[Duration.zero],
          wait: (_, __) => delayGate.future,
          attemptRecovery: (_) async {
            calls++;
            return false;
          },
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        final recovery = coordinator.ensureReady(isReady: false);
        await Future<void>.delayed(Duration.zero);
        expect(calls, 1);

        coordinator.revokeRequest();
        delayGate.complete();
        expect(await recovery, isFalse);
        expect(calls, 1);
      },
    );

    test(
      'core.bluetooth.connection-recovery.revoke-during-attempt-rejects-late-result',
      () async {
        final gate = Completer<bool>();
        final coordinator = BleConnectionRecoveryCoordinator(
          attemptRecovery: (_) => gate.future,
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        final recovery = coordinator.ensureReady(isReady: false);
        coordinator.revokeRequest();
        gate.complete(true);

        expect(await recovery, isFalse);
        expect(coordinator.hasActiveRequest, isFalse);
      },
    );

    test(
      'core.bluetooth.connection-recovery.replaced-request-rejects-late-result',
      () async {
        final firstGate = Completer<bool>();
        final attempts = <String>[];
        final coordinator = BleConnectionRecoveryCoordinator(
          attemptRecovery: (device) {
            attempts.add(device.device.id);
            return device.device.id == 'one'
                ? firstGate.future
                : Future<bool>.value(true);
          },
        )..activate(
          device: _device('one'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );

        final staleRecovery = coordinator.ensureReady(isReady: false);
        coordinator.activate(
          device: _device('two'),
          request: const BleConnectionRequest(
            reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
          ),
        );
        firstGate.complete(true);

        expect(await staleRecovery, isFalse);
        expect(await coordinator.ensureReady(isReady: false), isTrue);
        expect(attempts, <String>['one', 'two']);
      },
    );
  });
}

BleDiscoveredDevice _device(String id) {
  const profile = _RecoveryProfile();
  return BleDiscoveredDevice(
    device: BleDevice(id: id, name: 'TEST-$id', rssi: -40),
    advertisement: BleScanAdvertisement(
      deviceId: id,
      name: 'TEST-$id',
      rssi: -40,
    ),
    candidateProfiles: const <BleDeviceProfile>[profile],
  );
}

class _RecoveryProfile implements BleDeviceProfile {
  const _RecoveryProfile();

  @override
  BleDeviceProfileConfig get configuration => throw UnimplementedError();

  @override
  String get id => 'test.recovery';

  @override
  BleSignalFrameEncoder get signalFrameEncoder => throw UnimplementedError();

  @override
  BleSignalEndpoints get signalEndpoints => throw UnimplementedError();
}
