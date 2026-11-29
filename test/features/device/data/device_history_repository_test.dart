import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/client_risk_metadata.dart';
import 'package:omao_app/features/device/data/device_history_repository_impl.dart';

import '../../../support/recording_http_adapter.dart';

void main() {
  group('device.history.fetch', () {
    test('maps-success-response', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': '200',
          'data': [
            {
              'id': '7',
              'device_sn': ' SN-7 ',
              'logical_device_id': ' omao.one:SN-7 ',
              'platform_device_id': ' AA:BB ',
              'device_model': ' M1 ',
              'brand': ' OMAO ',
              'first_connection_at': '2026-09-01 10:20:30',
              'connection_count': '2',
            },
          ],
        }),
      );

      final records = await _repository(adapter).fetchMyDevices();

      expect(adapter.requests.single.method, 'GET');
      expect(adapter.requests.single.path, '/userDevices/me');
      expect(records, hasLength(1));
      expect(records.single.id, 7);
      expect(records.single.deviceSn, 'SN-7');
      expect(records.single.logicalDeviceId, 'omao.one:SN-7');
      expect(records.single.platformDeviceId, 'AA:BB');
      expect(records.single.deviceModel, 'M1');
      expect(records.single.brand, 'OMAO');
      expect(
        records.single.firstConnectionAt,
        DateTime(2026, 9, 1, 10, 20, 30),
      );
      expect(records.single.connectionCount, 2);
    });

    test('reports-server-failure', () async {
      final rejected = _repository(
        RecordingHttpAdapter(
          (_) => _jsonResponse({'code': 403, 'msg': '无访问权限'}),
        ),
      );
      expect(
        () => rejected.fetchMyDevices(),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('无访问权限'),
          ),
        ),
      );

      final networkFailure = _repository(
        RecordingHttpAdapter(
          (_) =>
              throw DioException(
                requestOptions: RequestOptions(path: '/userDevices/me'),
                type: DioExceptionType.connectionError,
              ),
        ),
      );
      expect(
        () => networkFailure.fetchMyDevices(),
        throwsA(isA<DioException>()),
      );
    });

    test('read.accepts-empty-list-only-as-empty-history', () async {
      final empty =
          await _repository(
            RecordingHttpAdapter((_) => _jsonResponse({'code': 0, 'data': []})),
          ).fetchMyDevices();
      expect(empty, isEmpty);

      await expectLater(
        _repository(
          RecordingHttpAdapter(
            (_) => _jsonResponse({
              'code': 0,
              'data': {'id': 1},
            }),
          ),
        ).fetchMyDevices(),
        throwsA(isA<DeviceHistoryProtocolException>()),
      );
    });

    test('read.rejects-malformed-items-without-filtering', () async {
      await expectLater(
        _repository(
          RecordingHttpAdapter(
            (_) => _jsonResponse({
              'code': 200,
              'data': [
                {'id': 2, 'deviceSn': 'SN-2'},
                {'id': 0, 'deviceSn': 'bad'},
              ],
            }),
          ),
        ).fetchMyDevices(),
        throwsA(isA<DeviceHistoryProtocolException>()),
      );
    });
  });

  group('device.history', () {
    test('has-ever-connected.returns-any-connected-record', () async {
      final empty =
          await _repository(
            RecordingHttpAdapter((_) => _jsonResponse({'code': 0, 'data': []})),
          ).hasEverConnected();
      final connected =
          await _repository(
            RecordingHttpAdapter(
              (_) => _jsonResponse({
                'code': 200,
                'data': [
                  {'id': 1, 'deviceSn': 'never', 'connectionCount': 0},
                  {
                    'id': 2,
                    'deviceSn': 'connected',
                    'lastConnectionAt': '2026-09-01 00:00:00',
                  },
                ],
              }),
            ),
          ).hasEverConnected();

      expect(empty, isFalse);
      expect(connected, isTrue);
    });
  });

  group('device.history.connection', () {
    test('write.reuses-idempotency-key-for-compatible-retry', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));

      await _repository(adapter).recordConnection(
        deviceSn: ' SN-9 ',
        logicalDeviceId: ' omao.one:SN-9 ',
        platformDeviceId: ' AA:BB:CC:DD:EE:FF ',
        deviceModel: ' M2 ',
        brand: ' OMAO ',
      );

      final request = adapter.requests.single;
      final body = request.data as Map<String, dynamic>;
      expect(request.method, 'POST');
      expect(request.path, '/userDevices');
      expect(body['deviceSn'], 'SN-9');
      expect(body['logicalDeviceId'], 'omao.one:SN-9');
      expect(body['platformDeviceId'], 'AA:BB:CC:DD:EE:FF');
      expect(body['deviceModel'], 'M2');
      expect(body['brand'], 'OMAO');
      expect(body, isNot(contains('connectionCount')));
      expect(body, isNot(contains('firstConnectionAt')));
      expect(body, isNot(contains('lastConnectionAt')));
      expect(request.headers['Idempotency-Key'], isNotEmpty);
      expect(request.extra[clientRiskMetadataExtraKey], isNot(true));
    });

    test('empty-serial.skips-request', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));

      await _repository(adapter).recordConnection(deviceSn: '   ');

      expect(adapter.requests, isEmpty);
    });

    test('legacy-contract-omits-new-identity-fields', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));

      await _repository(adapter).recordConnection(deviceSn: 'legacy-device');

      final body = adapter.requests.single.data as Map<String, dynamic>;
      expect(body['deviceSn'], 'legacy-device');
      expect(body, isNot(contains('logicalDeviceId')));
      expect(body, isNot(contains('platformDeviceId')));
    });

    test(
      'write.falls-back-only-on-explicit-unapplied-field-rejection',
      () async {
        var requests = 0;
        final adapter = RecordingHttpAdapter((_) {
          requests++;
          return _jsonResponse(
            requests == 1
                ? {
                  'code': 'unsupported_request_fields',
                  'unsupportedFields': ['logicalDeviceId', 'platformDeviceId'],
                  'requestApplied': false,
                }
                : {'code': 0},
          );
        });

        await _repository(adapter).recordConnection(
          deviceSn: 'SN-9',
          logicalDeviceId: 'omao.one:SN-9',
          platformDeviceId: 'AA:BB',
        );

        expect(adapter.requests, hasLength(2));
        expect(
          adapter.requests.first.data as Map<String, dynamic>,
          containsPair('logicalDeviceId', 'omao.one:SN-9'),
        );
        final fallback = adapter.requests.last.data as Map<String, dynamic>;
        expect(fallback['deviceSn'], 'SN-9');
        expect(fallback, isNot(contains('logicalDeviceId')));
        expect(fallback, isNot(contains('platformDeviceId')));
        expect(
          adapter.requests.first.headers['Idempotency-Key'],
          adapter.requests.last.headers['Idempotency-Key'],
        );
      },
    );

    test('write.never-falls-back-on-generic-failure', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({'code': 409, 'message': 'conflict'}),
      );

      await _repository(adapter).recordConnection(
        deviceSn: 'SN-9',
        logicalDeviceId: 'ldid:v1:platform:abc',
        platformDeviceId: 'AA:BB',
      );

      expect(adapter.requests, hasLength(1));
    });

    test('failure-is-contained', () async {
      final networkAdapter = RecordingHttpAdapter(
        (_) =>
            throw DioException(
              requestOptions: RequestOptions(path: '/userDevices'),
              type: DioExceptionType.connectionError,
            ),
      );
      await _repository(networkAdapter).recordConnection(deviceSn: 'SN-1');
      expect(networkAdapter.requests, hasLength(1));

      final businessAdapter = RecordingHttpAdapter(
        (_) => _jsonResponse({'code': 500, 'message': '保存失败'}),
      );
      await _repository(businessAdapter).recordConnection(deviceSn: 'SN-2');
      expect(businessAdapter.requests, hasLength(1));
    });
  });
}

DeviceHistoryRepositoryImpl _repository(RecordingHttpAdapter adapter) {
  final dio = Dio(BaseOptions(responseType: ResponseType.json))
    ..httpClientAdapter = adapter;
  return DeviceHistoryRepositoryImpl(ApiClient(dio));
}

ResponseBody _jsonResponse(Map<String, dynamic> body) =>
    ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
