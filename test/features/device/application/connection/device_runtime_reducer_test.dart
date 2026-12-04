import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_reducer.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  const reducer = DeviceRuntimeReducer();

  DeviceRuntimeState reduce(
    DeviceRuntimeState current,
    DeviceRuntimeEvent event, [
    Duration now = Duration.zero,
  ]) => reducer.reduce(current: current, event: event, now: now);

  test(
    'device.connection.invalid-session.rejects-before-runtime-publication',
    () {
      final current = DeviceRuntimeState.empty();
      for (final (logicalDeviceId, connectionSessionId) in [
        (' ', 1),
        ('one', 0),
        ('one', -1),
      ]) {
        final invalid = reduce(
          current,
          RuntimeConnectionConfirmed(
            logicalDeviceId: logicalDeviceId,
            connectionSessionId: connectionSessionId,
            displayName: 'invalid',
            isOutputAvailable: true,
            product: OmaoProductId.omaoOne,
            admissionProductIntent: null,
            telemetrySupport: _support,
            profileFacts: _facts,
          ),
        );

        expect(invalid, same(current));
      }
    },
  );

  test('device.runtime.confirmed.same-session-never-refreshes-facts', () {
    final current = reduce(DeviceRuntimeState.empty(), _confirmed(5));
    final duplicate = reduce(
      current,
      _confirmed(5, displayName: 'mutated', intent: OmaoProductId.omaoMio),
    );
    final differentSupport = reduce(
      current,
      _confirmed(
        5,
        support: const DeviceProfileTelemetrySupport(
          batteryLevel: true,
          remainingTime: false,
        ),
      ),
    );

    expect(duplicate, same(current));
    expect(differentSupport, same(current));
    expect(current.devicesByLogicalDeviceId['one']!.displayName, 'One');
    expect(current.admissionProductIntentOf('one'), isNull);
    expect(
      current.entriesByLogicalDeviceId['one']!.telemetrySupport,
      same(_support),
    );
  });

  test('device.runtime.confirmed.replaces-newer-session', () {
    final disconnected = reduce(
      reduce(DeviceRuntimeState.empty(), _confirmed(4)),
      const RuntimeConnectionDisconnected(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        reason: DeviceConnectionUnavailableReason.userDisconnected,
      ),
      const Duration(seconds: 1),
    );
    final stale = reduce(
      disconnected,
      _confirmed(3),
      const Duration(seconds: 2),
    );
    final replacement = reduce(
      disconnected,
      _confirmed(5),
      const Duration(seconds: 2),
    );

    expect(stale, same(disconnected));
    expect(replacement.devicesByLogicalDeviceId['one']!.connectionSessionId, 5);
    expect(replacement.lastUnavailableByLogicalDeviceId, isEmpty);
  });

  test('device.runtime.confirmed.requires-new-registry-session', () {
    final disconnected = reduce(
      reduce(DeviceRuntimeState.empty(), _confirmed(1)),
      const RuntimeConnectionDisconnected(
        logicalDeviceId: 'one',
        connectionSessionId: 1,
        reason: DeviceConnectionUnavailableReason.userDisconnected,
      ),
      const Duration(seconds: 1),
    );

    final duplicate = reduce(
      disconnected,
      _confirmed(1),
      const Duration(seconds: 2),
    );

    expect(duplicate, same(disconnected));
    expect(
      duplicate.lastUnavailableByLogicalDeviceId['one']?.connectionSessionId,
      1,
    );

    final reconnected = reduce(
      disconnected,
      _confirmed(2),
      const Duration(seconds: 2),
    );

    expect(reconnected.devicesByLogicalDeviceId['one']?.connectionSessionId, 2);
    expect(reconnected.lastUnavailableByLogicalDeviceId, isEmpty);
  });

  test('device.runtime.disconnected.ignores-stale-session', () {
    final reconnecting = reduce(
      reduce(DeviceRuntimeState.empty(), _confirmed(4)),
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        connectionState: DeviceConnectionState.reconnecting,
        displayName: 'One',
        isOutputAvailable: false,
      ),
    );
    final replacement = reduce(reconnecting, _confirmed(5));
    final result = reduce(
      replacement,
      const RuntimeConnectionDisconnected(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
      ),
    );

    expect(result, same(replacement));
    expect(result.devicesByLogicalDeviceId['one']!.connectionSessionId, 5);
  });

  test('device.runtime.confirmed.newer-session-requires-reconnecting', () {
    final ready = reduce(DeviceRuntimeState.empty(), _confirmed(4));
    final disconnecting = reduce(
      ready,
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        connectionState: DeviceConnectionState.disconnecting,
        displayName: 'One',
        isOutputAvailable: false,
      ),
    );

    expect(reduce(ready, _confirmed(5)), same(ready));
    expect(reduce(disconnecting, _confirmed(5)), same(disconnecting));
  });

  test('device.runtime.terminal.retains-until-ttl-expiry', () {
    final disconnected = reduce(
      reduce(DeviceRuntimeState.empty(), _confirmed(4)),
      const RuntimeConnectionDisconnected(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        reason: DeviceConnectionUnavailableReason.recoveryExhausted,
      ),
      const Duration(seconds: 1),
    );
    final retained = reduce(
      disconnected,
      const RuntimeTerminalExpiryChecked(),
      const Duration(minutes: 4, seconds: 59),
    );
    final expiresAtBoundary = reduce(
      disconnected,
      const RuntimeTerminalExpiryChecked(),
      const Duration(minutes: 5, seconds: 1),
    );

    expect(
      retained.lastUnavailableByLogicalDeviceId['one']!.reason,
      DeviceConnectionUnavailableReason.recoveryExhausted,
    );
    expect(expiresAtBoundary.lastUnavailableByLogicalDeviceId, isEmpty);
  });

  test('device.runtime.catalog-never-stores-offline-or-connecting', () {
    final current = reduce(DeviceRuntimeState.empty(), _confirmed(4));
    final offline = reduce(
      current,
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        connectionState: DeviceConnectionState.offline,
        displayName: 'offline',
        isOutputAvailable: false,
      ),
    );
    final connecting = reduce(
      current,
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        connectionState: DeviceConnectionState.connecting,
        displayName: 'connecting',
        isOutputAvailable: false,
      ),
    );

    expect(offline, same(current));
    expect(connecting, same(current));
  });

  test('device.runtime.updated.requires-exact-session', () {
    final current = reduce(DeviceRuntimeState.empty(), _confirmed(4));
    final stale = reduce(
      current,
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 3,
        connectionState: DeviceConnectionState.reconnecting,
        displayName: 'stale',
        isOutputAvailable: false,
      ),
    );
    final updated = reduce(
      current,
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        connectionState: DeviceConnectionState.reconnecting,
        displayName: 'Reconnecting One',
        isOutputAvailable: false,
      ),
    );

    expect(stale, same(current));
    expect(
      updated.devicesByLogicalDeviceId['one']!.connectionState,
      DeviceConnectionState.reconnecting,
    );
    expect(
      updated.devicesByLogicalDeviceId['one']!.displayName,
      'Reconnecting One',
    );
  });

  test('device.runtime.updated.ignores-unchanged-connection-facts', () {
    final current = reduce(DeviceRuntimeState.empty(), _confirmed(4));

    final duplicate = reduce(
      current,
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        connectionState: DeviceConnectionState.ready,
        displayName: 'One',
        isOutputAvailable: true,
      ),
    );

    expect(duplicate, same(current));
  });

  test('device.runtime.entry-keeps-snapshot-and-frozen-facts-together', () {
    final confirmed = reduce(
      DeviceRuntimeState.empty(),
      _confirmed(4, intent: OmaoProductId.omaoMio),
    );
    final originalEntry = confirmed.entriesByLogicalDeviceId['one']!;
    final updated = reduce(
      confirmed,
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
        connectionState: DeviceConnectionState.reconnecting,
        displayName: 'Reconnecting One',
        isOutputAvailable: false,
      ),
    );

    final entry = updated.entriesByLogicalDeviceId['one']!;
    expect(entry, isNot(same(originalEntry)));
    expect(entry.snapshot.connectionState, DeviceConnectionState.reconnecting);
    expect(entry.snapshot.displayName, 'Reconnecting One');
    expect(entry.telemetrySupport, same(_support));
    expect(entry.admissionProductIntent, OmaoProductId.omaoMio);
    expect(updated.devicesByLogicalDeviceId['one'], same(entry.snapshot));
    expect(
      updated.telemetrySupportByLogicalDeviceId['one'],
      same(entry.telemetrySupport),
    );
    expect(
      updated.admissionProductIntentByLogicalDeviceId['one'],
      OmaoProductId.omaoMio,
    );
  });

  test('device.runtime.terminal.cap-evicts-oldest-entry', () {
    var current = DeviceRuntimeState.empty();
    for (var sessionId = 1; sessionId <= 65; sessionId++) {
      final logicalDeviceId = 'device-$sessionId';
      current = reduce(
        current,
        _confirmedFor(logicalDeviceId, sessionId),
        Duration(seconds: sessionId),
      );
      current = reduce(
        current,
        RuntimeConnectionDisconnected(
          logicalDeviceId: logicalDeviceId,
          connectionSessionId: sessionId,
        ),
        Duration(seconds: sessionId),
      );
    }

    expect(current.lastUnavailableByLogicalDeviceId, hasLength(64));
    expect(
      current.lastUnavailableByLogicalDeviceId,
      isNot(contains('device-1')),
    );
    expect(current.lastUnavailableByLogicalDeviceId, contains('device-65'));
  });
}

const _support = DeviceProfileTelemetrySupport(
  batteryLevel: true,
  remainingTime: true,
);

final _facts =
    const DeviceProfileFactCatalog().resolveConfirmed(
      'omao.dual-motor.legacy-v1',
    )!;

RuntimeConnectionConfirmed _confirmed(
  int sessionId, {
  String displayName = 'One',
  OmaoProductId? intent,
  DeviceProfileTelemetrySupport support = _support,
}) => RuntimeConnectionConfirmed(
  logicalDeviceId: 'one',
  connectionSessionId: sessionId,
  displayName: displayName,
  isOutputAvailable: true,
  product: OmaoProductId.omaoOne,
  admissionProductIntent: intent,
  telemetrySupport: support,
  profileFacts: _factsForSupport(support),
);

RuntimeConnectionConfirmed _confirmedFor(
  String logicalDeviceId,
  int sessionId,
) => RuntimeConnectionConfirmed(
  logicalDeviceId: logicalDeviceId,
  connectionSessionId: sessionId,
  displayName: logicalDeviceId,
  isOutputAvailable: true,
  product: OmaoProductId.omaoOne,
  admissionProductIntent: null,
  telemetrySupport: _support,
  profileFacts: _facts,
);

DeviceProfileFacts _factsForSupport(DeviceProfileTelemetrySupport support) =>
    DeviceProfileFacts(
      profileId: _facts.profileId,
      product: _facts.product,
      capability: _facts.capability,
      telemetrySupport: support,
    );
