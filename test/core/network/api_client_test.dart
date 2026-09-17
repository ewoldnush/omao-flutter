import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';

import '../../support/recording_http_adapter.dart';

void main() {
  group('core.network', () {
    test('request.get.serializes-query', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {'id': 7},
        }),
      );
      final client = _client(adapter);

      final response = await client.get(
        '/messages',
        queryParameters: {'page': 2},
      );

      expect(response['code'], 200);
      expect(adapter.requests, hasLength(1));
      final request = adapter.requests.single;
      expect(request.method, 'GET');
      expect(request.path, '/messages');
      expect(request.queryParameters, {'page': 2});
    });

    test('request.post.serializes-payload', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));
      final client = _client(adapter);
      final payload = {'phone': '13800138000', 'code': '123456'};

      await client.post('/auth/login', data: payload);

      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/auth/login');
      expect(request.data, payload);
    });

    test('api-client.put.serializes-payload', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));
      final client = _client(adapter);

      await client.put(
        '/profile',
        data: {'nickname': 'OMAO'},
        queryParameters: {'source': 'settings'},
        options: Options(headers: {'X-Request-Source': 'test'}),
      );

      final request = adapter.requests.single;
      expect(request.method, 'PUT');
      expect(request.path, '/profile');
      expect(request.queryParameters, {'source': 'settings'});
      expect(request.data, {'nickname': 'OMAO'});
      expect(request.headers['X-Request-Source'], 'test');
    });

    test('api-client.multipart.sets-content-type', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 0}));
      final client = _client(adapter);
      final form = FormData.fromMap({
        'name': 'cover',
        'file': MultipartFile.fromString('content', filename: 'cover.txt'),
      });

      await client.post('/upload', data: form);

      final request = adapter.requests.single;
      expect(request.data, same(form));
      expect(
        request.contentType,
        startsWith(Headers.multipartFormDataContentType),
      );
    });

    test('response.empty.throws-bad-response', () async {
      final adapter = RecordingHttpAdapter(
        (_) => ResponseBody.fromString('', 204),
      );
      final client = _client(adapter);

      expect(
        () => client.get('/empty'),
        throwsA(
          isA<DioException>().having(
            (error) => error.type,
            'type',
            DioExceptionType.badResponse,
          ),
        ),
      );
    });

    test('api-client.null-data.throws-bad-response', () async {
      final adapter = RecordingHttpAdapter(
        (_) => ResponseBody.fromString('', 200),
      );
      final client = _client(adapter);

      expect(
        () => client.get('/null-data'),
        throwsA(
          isA<DioException>().having(
            (error) => error.type,
            'type',
            DioExceptionType.badResponse,
          ),
        ),
      );
    });

    test('response.invalid-json.throws-parser-error', () async {
      final adapter = RecordingHttpAdapter(
        (_) => ResponseBody.fromString('not-json', 200),
      );
      final client = _client(adapter);

      expect(() => client.get('/invalid'), throwsA(isA<DioException>()));
    });
  });
}

ApiClient _client(RecordingHttpAdapter adapter) {
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://test.omao.invalid',
      responseType: ResponseType.json,
      contentType: Headers.jsonContentType,
    ),
  )..httpClientAdapter = adapter;
  return ApiClient(dio);
}

ResponseBody _jsonResponse(Map<String, dynamic> body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}
