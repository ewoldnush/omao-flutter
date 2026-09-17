import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/error/omao_exception.dart';

void main() {
  final requestOptions = RequestOptions(path: '/test');

  group('core.error', () {
    test('network.connection-timeout.maps-display-message', () {
      final exception = NetworkException.fromDio(
        DioException(
          requestOptions: requestOptions,
          type: DioExceptionType.connectionTimeout,
        ),
      );

      expect(exception.code, NetworkErrorCode.connectionTimeout);
      expect(exception.displayMessage, '网络连接失败，请检查网络后重试');
    });

    test('network.receive-timeout.maps-display-message', () {
      final exception = NetworkException.fromDio(
        DioException(
          requestOptions: requestOptions,
          type: DioExceptionType.receiveTimeout,
        ),
      );

      expect(exception.code, NetworkErrorCode.connectionTimeout);
      expect(exception.displayMessage, '网络连接失败，请检查网络后重试');
    });

    test('network.connection-error.maps-display-message', () {
      final exception = NetworkException.fromDio(
        DioException(
          requestOptions: requestOptions,
          type: DioExceptionType.connectionError,
        ),
      );

      expect(exception.code, NetworkErrorCode.connectionTimeout);
      expect(exception.displayMessage, '网络连接失败，请检查网络后重试');
    });

    test('network.server-error.uses-response-message', () {
      final exception = NetworkException.fromDio(
        DioException(
          requestOptions: requestOptions,
          response: Response<Map<String, dynamic>>(
            requestOptions: requestOptions,
            data: {'msg': '验证码错误'},
            statusCode: 400,
          ),
          type: DioExceptionType.badResponse,
        ),
      );

      expect(exception.code, NetworkErrorCode.serverError);
      expect(exception.displayMessage, '验证码错误');
    });

    test('api-response.success.recognizes-contract', () {
      expect(isApiSuccess({'code': 200}), isTrue);
      expect(isApiSuccess({'code': '0'}), isTrue);
      expect(isApiSuccess({'success': true}), isTrue);
      expect(isApiSuccess({'code': 400}), isFalse);
    });

    test('api-response.failure.uses-server-message-or-fallback', () {
      expect(
        () => ensureApiSuccess({
          'code': 403,
          'message': '没有权限',
        }, fallbackMessage: '请求失败'),
        throwsA(
          isA<NetworkException>()
              .having(
                (error) => error.code,
                'code',
                NetworkErrorCode.serverError,
              )
              .having((error) => error.message, 'message', '没有权限'),
        ),
      );

      expect(
        () => ensureApiSuccess({'code': 500}, fallbackMessage: '保存失败'),
        throwsA(
          isA<NetworkException>().having(
            (error) => error.message,
            'message',
            '保存失败',
          ),
        ),
      );
    });

    test('display.uses-user-message', () {
      expect(const OmaoException(message: '保存失败').errorDisplayMessage, '保存失败');
      expect(_EmptyError().errorDisplayMessage, '操作失败，请稍后重试');
    });
  });
}

class _EmptyError {
  @override
  String toString() => '';
}
