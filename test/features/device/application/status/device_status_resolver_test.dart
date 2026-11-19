import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/application/facts/device_telemetry_fact_mapper.dart';
import 'package:omao_app/features/device/application/status/device_status_provider.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_status.dart';

void main() {
  const resolver = DeviceStatusResolver();
  const support = DeviceProfileTelemetrySupport(
    batteryLevel: true,
    remainingTime: false,
  );

  group('device.status.resolver', () {
    test('reports-session-unavailable', () {
      expect(
        resolver
            .resolve(runtime: null, telemetrySupport: null, telemetry: null)
            .batteryLevel,
        isA<DeviceStatusUnavailable<int>>().having(
          (value) => value.reason,
          'reason',
          DeviceStatusUnavailableReason.deviceMissing,
        ),
      );
      expect(
        resolver
            .resolve(
              runtime: _runtime(DeviceConnectionState.connecting),
              telemetrySupport: support,
              telemetry: null,
            )
            .batteryLevel,
        isA<DeviceStatusUnavailable<int>>().having(
          (value) => value.reason,
          'reason',
          DeviceStatusUnavailableReason.connectionNotReady,
        ),
      );
    });

    test('projects-supported-observations', () {
      final noObservation = resolver.resolve(
        runtime: _runtime(DeviceConnectionState.ready),
        telemetrySupport: support,
        telemetry: null,
      );
      expect(noObservation.batteryLevel, isA<DeviceStatusNotObserved<int>>());
      expect(noObservation.remainingTime, isA<DeviceStatusUnsupported<int>>());

      final available = resolver.resolve(
        runtime: _runtime(DeviceConnectionState.ready),
        telemetrySupport: support,
        telemetry: const DeviceTelemetryFacts(
          batteryLevel: DeviceTelemetryAvailable(0),
        ),
      );
      expect((available.batteryLevel as DeviceStatusAvailable<int>).value, 0);

      final failed = resolver.resolve(
        runtime: _runtime(DeviceConnectionState.ready),
        telemetrySupport: support,
        telemetry: const DeviceTelemetryFacts(
          batteryLevel: DeviceTelemetryReadFailed(
            DeviceTelemetryFailure(DeviceStatusReadFailureReason.outOfRange),
          ),
        ),
      );
      expect(
        (failed.batteryLevel as DeviceStatusReadFailed<int>).reason,
        DeviceStatusReadFailureReason.outOfRange,
      );
    });

    test('unready-session.hides-observations-for-both-fields', () {
      const facts = DeviceTelemetryFacts(
        batteryLevel: DeviceTelemetryAvailable(100),
        remainingTimeMinutes: DeviceTelemetryReadFailed(
          DeviceTelemetryFailure(
            DeviceStatusReadFailureReason.transportReadFailed,
          ),
        ),
      );
      for (final state in DeviceConnectionState.values.where(
        (state) => state != DeviceConnectionState.ready,
      )) {
        final result = resolver.resolve(
          runtime: _runtime(state),
          telemetrySupport: support,
          telemetry: facts,
        );
        for (final field in [result.batteryLevel, result.remainingTime]) {
          expect(
            field,
            isA<DeviceStatusUnavailable<int>>().having(
              (value) => value.reason,
              'reason',
              DeviceStatusUnavailableReason.connectionNotReady,
            ),
            reason: 'connection state: $state',
          );
        }
      }
      final missing = resolver.resolve(
        runtime: null,
        telemetrySupport: support,
        telemetry: facts,
      );
      for (final field in [missing.batteryLevel, missing.remainingTime]) {
        expect(
          field,
          isA<DeviceStatusUnavailable<int>>().having(
            (value) => value.reason,
            'reason',
            DeviceStatusUnavailableReason.deviceMissing,
          ),
        );
      }
    });

    test('unsupported-fields.override-existing-observations', () {
      const unsupported = DeviceProfileTelemetrySupport(
        batteryLevel: false,
        remainingTime: false,
      );
      final result = resolver.resolve(
        runtime: _runtime(DeviceConnectionState.ready),
        telemetrySupport: unsupported,
        telemetry: const DeviceTelemetryFacts(
          batteryLevel: DeviceTelemetryAvailable(50),
          remainingTimeMinutes: DeviceTelemetryReadFailed(
            DeviceTelemetryFailure(
              DeviceStatusReadFailureReason.malformedValue,
            ),
          ),
        ),
      );
      expect(result.batteryLevel, isA<DeviceStatusUnsupported<int>>());
      expect(result.remainingTime, isA<DeviceStatusUnsupported<int>>());
    });

    test('read-failures.preserve-reason-for-each-field', () {
      const bothSupported = DeviceProfileTelemetrySupport(
        batteryLevel: true,
        remainingTime: true,
      );
      for (final reason in DeviceStatusReadFailureReason.values) {
        final observation = DeviceTelemetryReadFailed<int>(
          DeviceTelemetryFailure(reason, diagnostic: 'internal diagnostic'),
        );
        final result = resolver.resolve(
          runtime: _runtime(DeviceConnectionState.ready),
          telemetrySupport: bothSupported,
          telemetry: DeviceTelemetryFacts(
            batteryLevel: observation,
            remainingTimeMinutes: observation,
          ),
        );
        for (final field in [result.batteryLevel, result.remainingTime]) {
          expect(
            field,
            isA<DeviceStatusReadFailed<int>>().having(
              (value) => value.reason,
              'reason',
              reason,
            ),
          );
        }
      }
    });

    test('partial-observation.keeps-other-field-unobserved', () {
      const bothSupported = DeviceProfileTelemetrySupport(
        batteryLevel: true,
        remainingTime: true,
      );
      final result = resolver.resolve(
        runtime: _runtime(DeviceConnectionState.ready),
        telemetrySupport: bothSupported,
        telemetry: const DeviceTelemetryFacts(
          remainingTimeMinutes: DeviceTelemetryAvailable(0),
        ),
      );
      expect(result.batteryLevel, isA<DeviceStatusNotObserved<int>>());
      expect(
        result.remainingTime,
        isA<DeviceStatusAvailable<int>>().having(
          (value) => value.value,
          'value',
          0,
        ),
      );
    });
  });
}

DeviceRuntimeSnapshot _runtime(DeviceConnectionState state) =>
    DeviceRuntimeSnapshot(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      connectionState: state,
      displayName: 'One',
      isOutputAvailable: true,
      product: OmaoProductId.omaoOne,
    );
