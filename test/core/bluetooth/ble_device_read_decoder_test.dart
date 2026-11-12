import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_device_read_decoder.dart';

void main() {
  const decoder = BleDeviceReadDecoder();

  test('core.bluetooth.telemetry.decoder.decodes-registered-values', () {
    expect(
      decoder.decode(BleCharacteristicRole.serialNumber, 'SN-42'.codeUnits),
      isA<BleTelemetryValue>().having((value) => value.value, 'value', 'SN-42'),
    );
    expect(
      decoder.decode(BleCharacteristicRole.batteryLevel, const [85]),
      isA<BleTelemetryValue>().having((value) => value.value, 'value', 85),
    );
  });

  test('core.bluetooth.telemetry.decoder.ignores-unregistered-role', () {
    expect(
      decoder.decode(BleCharacteristicRole.factoryCode, const [1]),
      isNull,
    );
  });

  test('core.bluetooth.telemetry.control-source.remains-unregistered', () {
    const decoder = BleDeviceReadDecoder();

    expect(
      decoder.decode(BleCharacteristicRole.controlSource, const <int>[1]),
      isNull,
    );
  });

  test('core.bluetooth.telemetry.decoder.rejects-invalid-length-and-range', () {
    expect(
      decoder.decode(BleCharacteristicRole.batteryLevel, const []),
      isA<BleTelemetryDecodeFailure>().having(
        (failure) => failure.reason,
        'reason',
        BleTelemetryDecodeFailureReason.invalidLength,
      ),
    );
    expect(
      decoder.decode(BleCharacteristicRole.batteryLevel, const [101]),
      isA<BleTelemetryDecodeFailure>().having(
        (failure) => failure.reason,
        'reason',
        BleTelemetryDecodeFailureReason.invalidValue,
      ),
    );
    expect(
      decoder.decode(BleCharacteristicRole.remainingTime, const [61]),
      isA<BleTelemetryDecodeFailure>().having(
        (failure) => failure.reason,
        'reason',
        BleTelemetryDecodeFailureReason.invalidValue,
      ),
    );
  });

  test('core.bluetooth.telemetry.decoder.rejects-invalid-utf8', () {
    expect(
      decoder.decode(BleCharacteristicRole.deviceName, const [0xC3, 0x28]),
      isA<BleTelemetryDecodeFailure>().having(
        (failure) => failure.reason,
        'reason',
        BleTelemetryDecodeFailureReason.invalidEncoding,
      ),
    );
  });
}
