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

    test('non-list-returns-empty', () async {
      final nonList =
          await _repository(
            RecordingHttpAdapter(
              (_) => _jsonResponse({
                'code': 0,
                'data': {'id': 1},
              }),
            ),
          ).fetchMyDevices();
      expect(nonList, isEmpty);

      final mixed =
          await _repository(
            RecordingHttpAdapter(
              (_) => _jsonResponse({
                'code': 200,
                'data': [
                  null,
                  'invalid',
                  {'id': 2, 'deviceSn': 'SN-2'},
                ],
              }),
            ),
          ).fetchMyDevices();
      expect(mixed.map((record) => record.deviceSn), ['SN-2']);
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
    test('serializes-contract', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));

      await _repository(adapter).recordConnection(
        deviceSn: ' SN-9 ',
        deviceModel: ' M2 ',
        brand: ' OMAO ',
      );

      final request = adapter.requests.single;
      final body = request.data as Map<String, dynamic>;
      expect(request.method, 'POST');
      expect(request.path, '/userDevices');
      expect(body['deviceSn'], 'SN-9');
      expect(body['deviceModel'], 'M2');
      expect(body['brand'], 'OMAO');
      expect(body['connectionCount'], 1);
      expect(
        body['firstConnectionAt'],
        matches(RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$')),
      );
      expect(body['lastConnectionAt'], body['firstConnectionAt']);
      expect(request.extra[clientRiskMetadataExtraKey], isNot(true));
    });

    test('empty-serial.skips-request', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));

      await _repository(adapter).recordConnection(deviceSn: '   ');

      expect(adapter.requests, isEmpty);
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
