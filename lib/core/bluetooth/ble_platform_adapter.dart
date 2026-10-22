import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Narrow boundary around the plugin APIs used by [BleConnectionManager].
///
/// Scan-result types remain plugin-owned in this slice. The connection path
/// below is represented by app-owned interfaces so it can be faked in tests.
abstract interface class BlePlatformAdapter {
  Future<bool> get isSupported;

  Stream<BluetoothAdapterState> get adapterState;

  Stream<List<ScanResult>> get scanResults;

  Stream<bool> get isScanning;

  bool get isScanningNow;

  Future<void> startScan({
    required Duration timeout,
    required bool androidUsesFineLocation,
  });

  Future<void> stopScan();

  BlePlatformDevice deviceFromId(String id);
}

abstract interface class BlePlatformDevice {
  bool get isConnected;

  /// `true` means the platform reports a connected link; `false` is a link
  /// loss/disconnect event.
  Stream<bool> get connectionState;

  Future<void> connect({required bool autoConnect, required Duration timeout});

  Future<void> disconnect();

  Future<List<BlePlatformService>> discoverServices();
}

abstract interface class BlePlatformService {
  String get uuid;

  List<BlePlatformCharacteristic> get characteristics;
}

abstract interface class BlePlatformCharacteristic {
  String get uuid;

  BlePlatformCharacteristicProperties get properties;

  Stream<List<int>> get lastValueStream;

  Future<void> write(List<int> value, {required bool withoutResponse});

  Future<void> setNotifyValue(bool enabled);

  Future<List<int>> read();
}

class BlePlatformCharacteristicProperties {
  const BlePlatformCharacteristicProperties({
    required this.writeWithoutResponse,
    required this.read,
    required this.notify,
    this.write = false,
  });

  /// Whether the characteristic supports a write with response.
  final bool write;
  final bool writeWithoutResponse;
  final bool read;
  final bool notify;
}

/// Converts the plugin stream into the connection events understood by the
/// app. The plugin documents `connecting` and `disconnecting` as deprecated
/// stream values; filtering them preserves the previous behaviour of only
/// reacting to an explicit disconnect.
Stream<bool> mapPlatformConnectionState(
  Stream<BluetoothConnectionState> source,
) {
  return source
      .where(
        (state) =>
            state == BluetoothConnectionState.connected ||
            state == BluetoothConnectionState.disconnected,
      )
      .map((state) => state == BluetoothConnectionState.connected);
}

/// Production implementation. It deliberately forwards plugin calls without
/// changing their arguments, streams or exception behaviour.
class FlutterBluePlusPlatformAdapter implements BlePlatformAdapter {
  const FlutterBluePlusPlatformAdapter();

  @override
  Future<bool> get isSupported => FlutterBluePlus.isSupported;

  @override
  Stream<BluetoothAdapterState> get adapterState =>
      FlutterBluePlus.adapterState;

  @override
  Stream<List<ScanResult>> get scanResults => FlutterBluePlus.onScanResults;

  @override
  Stream<bool> get isScanning => FlutterBluePlus.isScanning;

  @override
  bool get isScanningNow => FlutterBluePlus.isScanningNow;

  @override
  Future<void> startScan({
    required Duration timeout,
    required bool androidUsesFineLocation,
  }) {
    return FlutterBluePlus.startScan(
      timeout: timeout,
      androidUsesFineLocation: androidUsesFineLocation,
    );
  }

  @override
  Future<void> stopScan() => FlutterBluePlus.stopScan();

  @override
  BlePlatformDevice deviceFromId(String id) =>
      _FlutterBluePlusPlatformDevice(BluetoothDevice.fromId(id));
}

class _FlutterBluePlusPlatformDevice implements BlePlatformDevice {
  const _FlutterBluePlusPlatformDevice(this._device);

  final BluetoothDevice _device;

  @override
  bool get isConnected => _device.isConnected;

  @override
  Stream<bool> get connectionState =>
      mapPlatformConnectionState(_device.connectionState);

  @override
  Future<void> connect({
    required bool autoConnect,
    required Duration timeout,
  }) => _device.connect(autoConnect: autoConnect, timeout: timeout);

  @override
  Future<void> disconnect() => _device.disconnect();

  @override
  Future<List<BlePlatformService>> discoverServices() async {
    final services = await _device.discoverServices();
    return services.map(_FlutterBluePlusPlatformService.new).toList();
  }
}

class _FlutterBluePlusPlatformService implements BlePlatformService {
  const _FlutterBluePlusPlatformService(this._service);

  final BluetoothService _service;

  @override
  String get uuid => _service.uuid.str128;

  @override
  List<BlePlatformCharacteristic> get characteristics =>
      _service.characteristics
          .map(_FlutterBluePlusPlatformCharacteristic.new)
          .toList();
}

class _FlutterBluePlusPlatformCharacteristic
    implements BlePlatformCharacteristic {
  const _FlutterBluePlusPlatformCharacteristic(this._characteristic);

  final BluetoothCharacteristic _characteristic;

  @override
  String get uuid => _characteristic.uuid.str128;

  @override
  BlePlatformCharacteristicProperties get properties {
    final properties = _characteristic.properties;
    return BlePlatformCharacteristicProperties(
      write: properties.write,
      writeWithoutResponse: properties.writeWithoutResponse,
      read: properties.read,
      notify: properties.notify,
    );
  }

  @override
  Stream<List<int>> get lastValueStream => _characteristic.lastValueStream;

  @override
  Future<void> write(List<int> value, {required bool withoutResponse}) =>
      _characteristic.write(value, withoutResponse: withoutResponse);

  @override
  Future<void> setNotifyValue(bool enabled) =>
      _characteristic.setNotifyValue(enabled);

  @override
  Future<List<int>> read() => _characteristic.read();
}
