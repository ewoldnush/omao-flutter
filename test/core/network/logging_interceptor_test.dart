import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/interceptors/logging_interceptor.dart';

import '../../support/recording_http_adapter.dart';

void main() {
  test('core.network.logging.redacts-request-metadata-and-payload', () async {
    final captured = <Object?>[];
    final adapter = RecordingHttpAdapter(
      (_) async => ResponseBody.fromString(
        '{"accessToken":"response-secret","phone":"13800000000"}',
        200,
        headers: {
          'content-type': ['application/json'],
        },
      ),
    );
    final dio =
        Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
          ..httpClientAdapter = adapter
          ..interceptors.add(LoggingInterceptor(debugLog: captured.add));

    await dio.post<void>(
      '/auth/login?phone=13800000000',
      queryParameters: {'token': 'query-secret'},
      data: {'password': 'request-secret', 'realName': 'private user content'},
      options: Options(
        headers: {
          'Authorization': 'Bearer header-secret',
          'Cookie': 'session=cookie-secret',
          'X-Client-Ext': 'secret-base64url',
          'X-Device-Brand': 'Xiaomi',
        },
      ),
    );

    final output = captured.join('\n');
    expect(output, contains('Authorization: <redacted>'));
    expect(output, contains('Cookie: <redacted>'));
    expect(output, contains('X-Client-Ext: <redacted>'));
    expect(output, contains('X-Device-Brand: <present>'));
    expect(output, contains('body: map(entries=2)'));
    expect(output, contains('query: map(entries=1)'));
    expect(output, contains('https://test.omao.invalid/auth/login'));
    expect(output, isNot(contains('header-secret')));
    expect(output, isNot(contains('cookie-secret')));
    expect(output, isNot(contains('secret-base64url')));
    expect(output, isNot(contains('request-secret')));
    expect(output, isNot(contains('private user content')));
    expect(output, isNot(contains('query-secret')));
    expect(output, isNot(contains('response-secret')));
    expect(output, isNot(contains('13800000000')));
  });

  test('core.network.logging.redacts-form-data-and-error-response', () async {
    final captured = <Object?>[];
    final adapter = RecordingHttpAdapter(
      (_) async => ResponseBody.fromString(
        '{"message":"verificationCode=654321","token":"error-secret"}',
        500,
        headers: {
          'content-type': ['application/json'],
        },
      ),
    );
    final dio =
        Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
          ..httpClientAdapter = adapter
          ..interceptors.add(LoggingInterceptor(debugLog: captured.add));

    await expectLater(
      dio.post<void>(
        '/auth/verify?verificationCode=123456',
        data: FormData.fromMap({
          'password': 'form-secret',
          'verificationCode': '123456',
        }),
        options: Options(headers: {'X-Api-Key': 'api-key-secret'}),
      ),
      throwsA(isA<DioException>()),
    );

    final output = captured.join('\n');
    expect(output, contains('X-Api-Key: <redacted>'));
    expect(output, contains('body: form-data(fields=2, files=0)'));
    expect(output, contains('status=500'));
    expect(output, contains('response=map(entries=2)'));
    expect(output, isNot(contains('form-secret')));
    expect(output, isNot(contains('123456')));
    expect(output, isNot(contains('654321')));
    expect(output, isNot(contains('error-secret')));
    expect(output, isNot(contains('api-key-secret')));
  });

  test('core.network.logging.redacts-transport-error-details', () async {
    final captured = <Object?>[];
    final adapter = RecordingHttpAdapter(
      (request) => throw DioException(
        requestOptions: request,
        message: 'password=exception-secret',
        error: StateError('token=underlying-secret'),
      ),
    );
    final dio =
        Dio()
          ..httpClientAdapter = adapter
          ..interceptors.add(LoggingInterceptor(debugLog: captured.add));
    addTearDown(dio.close);

    await expectLater(
      dio.post<void>(
        'https://test.omao.invalid/auth/login?token=query-secret',
        data: {'password': 'request-secret'},
      ),
      throwsA(
        isA<DioException>().having(
          (error) => error.message,
          'message',
          'password=exception-secret',
        ),
      ),
    );

    expect(captured.join('\n'), contains('type=DioExceptionType.unknown'));
    expect(captured.join('\n'), isNot(contains('query-secret')));
    expect(captured.join('\n'), isNot(contains('request-secret')));
    expect(captured.join('\n'), isNot(contains('exception-secret')));
    expect(captured.join('\n'), isNot(contains('underlying-secret')));
  });
}
