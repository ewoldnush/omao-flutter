import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/application/facts/device_telemetry_fact_mapper.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_status.dart';

void main() {
  const catalog = DeviceProfileFactCatalog();
  const mapper = DeviceTelemetryFactMapper();
  final profile = catalog.resolveConfirmed('omao.dual-motor.legacy-v1')!;

  group('device.telemetry-facts', () {
    test('maps-valid-zero-values', () {
      final patch = mapper.mapPatch(
        profile: profile,
        deviceInfo: <String, dynamic>{'batteryLevel': 0, 'remainingTime': 0},
        sourceRevision: 7,
      );

      expect(patch.sourceRevision, 7);
      expect(patch.batteryLevel, isA<DeviceTelemetryAvailable<int>>());
      expect((patch.batteryLevel! as DeviceTelemetryAvailable<int>).value, 0);
      expect(
        (patch.remainingTimeMinutes! as DeviceTelemetryAvailable<int>).value,
        0,
      );
    });

    test('rejects-non-positive-source-revision', () {
      expect(
        () => mapper.mapPatch(
          profile: profile,
          deviceInfo: const <String, Object?>{},
          sourceRevision: 0,
        ),
        throwsArgumentError,
      );
    });

    test('limits.accept-maximum-and-reject-outside-range', () {
      final maximum = mapper.mapPatch(
        profile: profile,
        deviceInfo: <String, dynamic>{'batteryLevel': 100, 'remainingTime': 60},
        sourceRevision: 1,
      );
      expect(
        (maximum.batteryLevel! as DeviceTelemetryAvailable<int>).value,
        100,
      );
      expect(
        (maximum.remainingTimeMinutes! as DeviceTelemetryAvailable<int>).value,
        60,
      );
      for (final values in [
        <String, dynamic>{'batteryLevel': -1, 'remainingTime': -1},
        <String, dynamic>{'batteryLevel': 101, 'remainingTime': 61},
      ]) {
        final patch = mapper.mapPatch(
          profile: profile,
          deviceInfo: values,
          sourceRevision: 1,
        );
        for (final field in [patch.batteryLevel, patch.remainingTimeMinutes]) {
          expect(
            field,
            isA<DeviceTelemetryReadFailed<int>>().having(
              (value) => value.failure.kind,
              'reason',
              DeviceStatusReadFailureReason.outOfRange,
            ),
          );
        }
      }
    });

    test('null-values.report-malformed-input', () {
      final patch = mapper.mapPatch(
        profile: profile,
        deviceInfo: <String, dynamic>{
          'batteryLevel': null,
          'remainingTime': null,
        },
        sourceRevision: 1,
      );
      for (final field in [patch.batteryLevel, patch.remainingTimeMinutes]) {
        expect(
          field,
          isA<DeviceTelemetryReadFailed<int>>().having(
            (value) => value.failure.kind,
            'reason',
            DeviceStatusReadFailureReason.malformedValue,
          ),
        );
      }
    });

    test('ignores-missing-supported-fields', () {
      final patch = mapper.mapPatch(
        profile: profile,
        deviceInfo: <String, dynamic>{},
        sourceRevision: 1,
      );

      expect(patch.isEmpty, isTrue);
    });

    test('rejects-malformed-and-out-of-range-values', () {
      final patch = mapper.mapPatch(
        profile: profile,
        deviceInfo: <String, dynamic>{
          'batteryLevel': '70',
          'remainingTime': 61,
        },
        sourceRevision: 1,
      );

      expect(
        (patch.batteryLevel! as DeviceTelemetryReadFailed<int>).failure.kind,
        DeviceStatusReadFailureReason.malformedValue,
      );
      expect(
        (patch.remainingTimeMinutes! as DeviceTelemetryReadFailed<int>)
            .failure
            .kind,
        DeviceStatusReadFailureReason.outOfRange,
      );
    });

    test('rejects-non-int-numeric-values', () {
      final patch = mapper.mapPatch(
        profile: profile,
        deviceInfo: <String, dynamic>{
          'batteryLevel': 70.0,
          'remainingTime': 12.0,
        },
        sourceRevision: 1,
      );
      expect(
        (patch.batteryLevel! as DeviceTelemetryReadFailed<int>).failure.kind,
        DeviceStatusReadFailureReason.malformedValue,
      );
      expect(
        (patch.remainingTimeMinutes! as DeviceTelemetryReadFailed<int>)
            .failure
            .kind,
        DeviceStatusReadFailureReason.malformedValue,
      );
    });

    test('prioritizes-transport-failure', () {
      final patch = mapper.mapPatch(
        profile: profile,
        deviceInfo: <String, dynamic>{
          'remainingTime': 12,
          'remainingTimeFailure': 'read failed',
        },
        sourceRevision: 1,
      );

      final failure =
          (patch.remainingTimeMinutes! as DeviceTelemetryReadFailed<int>)
              .failure;
      expect(failure.kind, DeviceStatusReadFailureReason.transportReadFailed);
      expect(failure.diagnostic, 'read failed');
    });

    test('ignores-values-for-unsupported-fields', () {
      final unsupportedProfile = DeviceProfileFacts(
        profileId: 'test.unsupported',
        product: OmaoProductId.omaoOne,
        capability: DeviceCapability.create(
          supportedChannels: const <WaveformChannel>[WaveformChannel.swing],
          version: 1,
        ),
        telemetrySupport: const DeviceProfileTelemetrySupport(
          batteryLevel: false,
          remainingTime: false,
        ),
      );

      final patch = mapper.mapPatch(
        profile: unsupportedProfile,
        deviceInfo: <String, dynamic>{
          'batteryLevel': 'invalid',
          'remainingTime': -1,
          'remainingTimeFailure': 'read failed',
        },
        sourceRevision: 1,
      );

      expect(patch.isEmpty, isTrue);
    });

    test('ignores-unknown-and-invalid-failure-markers', () {
      for (final marker in <Object>['', 42]) {
        final patch = mapper.mapPatch(
          profile: profile,
          deviceInfo: <String, dynamic>{
            'remainingTimeFailure': marker,
            'unknown': 1,
          },
          sourceRevision: 1,
        );
        expect(patch.isEmpty, isTrue);
      }
    });
  });
}
