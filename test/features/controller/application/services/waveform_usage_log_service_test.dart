import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/controller/application/services/waveform_usage_log_service.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/connection/device_usage_context.dart';
import 'package:omao_app/features/device/data/device_binding_repository_impl.dart';
import 'package:omao_app/features/device/domain/models/device_binding.dart';

import '../../../../support/recording_http_adapter.dart';
import '../../../../support/test_database.dart';
import '../../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'controller.usage-log.device-binding.serializes-fallback-identity',
    () async {
      final resources = TestResources();
      addTearDown(resources.dispose);
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      final bindings = DeviceBindingRepositoryImpl(database.db.userDao);
      await bindings.saveResolved(
        DeviceBinding(
          deviceId: 'platform-one',
          logicalDeviceId: 'one',
          serialNumber: 'SN-ONE',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          capabilityVersion: 1,
          deviceName: 'OMAO ONE',
          boundAt: DateTime.utc(2026, 1, 1),
          identityStatus: DeviceBindingIdentityStatus.resolved,
        ),
      );
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));
      final dio = Dio(BaseOptions(responseType: ResponseType.json))
        ..httpClientAdapter = adapter;
      addTearDown(dio.close);
      final service = WaveformUsageLogService(
        repository: ControllerRepositoryImpl(
          database.controllerDaoFor(),
          database.db.userDao,
        ),
        deviceBindingRepository: bindings,
        apiClient: ApiClient(dio),
        deviceUsageContext:
            () => const DeviceUsageContext(
              availability: DeviceUsageAvailability.available,
              logicalDeviceId: 'one',
            ),
      );
      const waveform = Waveform(
        id: 9,
        name: 'vibration',
        channel: WaveformChannel.vibration,
      );

      await service.syncState(
        swingWaveform: null,
        swingIntensity: 0,
        vibrationWaveform: waveform,
        vibrationIntensity: 50,
      );
      await Future<void>.delayed(const Duration(milliseconds: 1));
      await service.syncState(
        swingWaveform: null,
        swingIntensity: 0,
        vibrationWaveform: null,
        vibrationIntensity: 0,
      );

      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.data, {
        'operationTimestamp': isA<String>(),
        'durationSeconds': greaterThanOrEqualTo(1),
        'vibrationMode': '震动模式',
        'waveformId': 'vibration',
        'gearLevel': 2,
        'deviceModel': 'OMAO ONE',
        'deviceSn': 'platform-one',
      });
    },
  );
}

ResponseBody _jsonResponse(Map<String, dynamic> body) =>
    ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
