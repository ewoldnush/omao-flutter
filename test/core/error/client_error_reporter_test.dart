import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/error/client_error_reporter.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../support/recording_http_adapter.dart';

void main() {
  test('core.diagnostics.error-log.sends-sanitized-context', () async {
    final adapter = RecordingHttpAdapter(
      (_) async => ResponseBody.fromString('', 204),
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    dio.httpClientAdapter = adapter;
    final reporter = ClientErrorReporter(
      dio: dio,
      packageInfo:
          () async => PackageInfo(
            appName: 'OMAO',
            packageName: 'com.omao.test',
            version: '1.2.3',
            buildNumber: '123',
          ),
      deviceMetadata:
          () async => const ErrorDeviceMetadata(
            os: 'android',
            osVersion: '15',
            brand: 'Xiaomi',
            model: '25113PN0EC',
            screenWidth: 1440,
            screenHeight: 3088,
            density: 3,
            logicalResolution: '480x1029',
          ),
      sessionToken: () async => 'test-session-token',
    );

    await reporter.report(
      error: const FormatException('token=secret password:abc'),
      stackTrace: StackTrace.fromString(
        '#0 Test.run (package:omao_app/test.dart:1:2)\n'
        'mobile=13800000000 at test.dart:1',
      ),
      eventType: 'flutter_exception',
    );

    expect(adapter.requests, hasLength(1));
    final request = adapter.requests.single;
    expect(request.path, '/clientErrorLogs');
    final body = request.data as Map<String, dynamic>;
    expect(body['v'], 1);
    expect(body['message'], 'Unhandled FormatException');
    expect(body['stackTrace'], '#0 Test.run (package:omao_app/test.dart:1:2)');
    expect(body['message'], isNot(contains('secret')));
    expect(body['stackTrace'], isNot(contains('13800000000')));
    expect(body['app'], {'version': '1.2.3', 'build': '123'});
    expect((body['device'] as Map<String, dynamic>)['screen'], {
      'width': 1440,
      'height': 3088,
      'density': 3,
      'logicalResolution': '480x1029',
    });
  });

  test('core.diagnostics.error-log.deduplicates-repeated-failure', () async {
    final adapter = RecordingHttpAdapter(
      (_) async => ResponseBody.fromString('', 204),
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
    dio.httpClientAdapter = adapter;
    final reporter = ClientErrorReporter(
      dio: dio,
      packageInfo:
          () async => PackageInfo(
            appName: 'OMAO',
            packageName: 'com.omao.test',
            version: '1.0.0',
            buildNumber: '1',
          ),
      deviceMetadata:
          () async => const ErrorDeviceMetadata(
            os: 'ios',
            osVersion: '18',
            brand: 'Apple',
            model: 'iPhone',
          ),
      sessionToken: () async => 'test-session-token',
    );
    final stack = StackTrace.fromString('test.dart:1');

    await reporter.report(
      error: StateError('same failure'),
      stackTrace: stack,
      eventType: 'uncaught_error',
    );
    await reporter.report(
      error: StateError('same failure'),
      stackTrace: stack,
      eventType: 'uncaught_error',
    );

    expect(adapter.requests, hasLength(1));
  });

  test('core.diagnostics.error-log.never-inspects-error-to-string', () async {
    final adapter = RecordingHttpAdapter(
      (_) async => ResponseBody.fromString('', 204),
    );
    final reporter = _newReporter(adapter);
    final error = _ThrowingToStringError();

    await reporter.report(
      error: error,
      stackTrace: StackTrace.empty,
      eventType: 'uncaught_error',
    );

    expect(error.toStringCalls, 0);
    expect(adapter.requests, hasLength(1));
    expect(
      (adapter.requests.single.data as Map<String, dynamic>)['errorCode'],
      '_ThrowingToStringError',
    );
  });

  test(
    'core.diagnostics.error-log.skips-anonymous-or-invalid-session',
    () async {
      final adapter = RecordingHttpAdapter(
        (_) async => ResponseBody.fromString('', 204),
      );

      for (final token in <String?>[null, '', 'valid\r\nmalicious']) {
        await _newReporter(adapter, sessionToken: () async => token).report(
          error: StateError('anonymous failure $token'),
          stackTrace: StackTrace.empty,
          eventType: 'uncaught_error',
        );
      }

      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'core.diagnostics.error-log.attaches-current-session-credentials',
    () async {
      final adapter = RecordingHttpAdapter(
        (_) async => ResponseBody.fromString('', 204),
      );
      final reporter = _newReporter(
        adapter,
        sessionToken: () async => 'current-session-token',
      );

      await reporter.report(
        error: StateError('authenticated failure'),
        stackTrace: StackTrace.empty,
        eventType: 'uncaught_error',
      );

      final headers = adapter.requests.single.headers;
      expect(headers['satoken'], 'current-session-token');
      expect(headers['Cookie'], 'satoken=current-session-token');
    },
  );

  test('core.diagnostics.error-log.network-failure-is-contained', () async {
    final adapters = <RecordingHttpAdapter>[
      RecordingHttpAdapter(
        (request) =>
            throw DioException.connectionError(
              requestOptions: request,
              reason: 'offline',
            ),
      ),
      RecordingHttpAdapter((_) async => ResponseBody.fromString('', 500)),
      RecordingHttpAdapter(
        (request) =>
            throw DioException.receiveTimeout(
              timeout: const Duration(seconds: 5),
              requestOptions: request,
            ),
      ),
    ];

    for (final adapter in adapters) {
      await _newReporter(adapter).report(
        error: StateError('network failure'),
        stackTrace: StackTrace.empty,
        eventType: 'uncaught_error',
      );
      expect(adapter.requests, hasLength(1));
    }
  });

  test('core.diagnostics.error-log.caps-reports-per-launch', () async {
    final adapter = RecordingHttpAdapter(
      (_) async => ResponseBody.fromString('', 204),
    );
    final reporter = _newReporter(adapter);

    final errors = <Object>[
      StateError('first'),
      const FormatException('second'),
      ArgumentError('third'),
      UnsupportedError('fourth'),
      UnimplementedError('fifth'),
      AssertionError('sixth'),
    ];
    for (final error in errors) {
      await reporter.report(
        error: error,
        stackTrace: StackTrace.empty,
        eventType: 'uncaught_error',
      );
    }

    expect(adapter.requests, hasLength(5));
  });

  test('core.diagnostics.error-log.omits-untrusted-error-content', () async {
    final adapter = RecordingHttpAdapter(
      (_) async => ResponseBody.fromString('', 204),
    );
    final reporter = _newReporter(adapter);
    final message =
        '{"authorization":"Bearer json-secret","cookie":"cookie-secret"} '
        'https://example.test/path?token=url-secret '
        'arbitrary user content /tmp/omao/private.txt '
        r'C:\\Users\\tester\\private.txt Bearer standalone-secret '
        '${'x' * 600}';
    final stackTrace = StackTrace.fromString(
      '#0 Test.run (package:omao_app/test.dart:1:2)\n'
      'Cookie=session-secret residentIdCard=110101199001011234 '
      '${'s' * 7000}',
    );

    await reporter.report(
      error: StateError(message),
      stackTrace: stackTrace,
      eventType: 'flutter_exception',
    );

    final body = adapter.requests.single.data as Map<String, dynamic>;
    final sanitizedMessage = body['message'] as String;
    final sanitizedStack = body['stackTrace'] as String;
    expect(sanitizedMessage, 'Unhandled StateError');
    expect(sanitizedStack, '#0 Test.run (package:omao_app/test.dart:1:2)');
    for (final value in [
      'json-secret',
      'cookie-secret',
      'url-secret',
      'standalone-secret',
      'arbitrary user content',
      '/tmp/omao/private.txt',
      r'C:\Users\tester\private.txt',
      'session-secret',
      '110101199001011234',
    ]) {
      expect(sanitizedMessage, isNot(contains(value)));
      expect(sanitizedStack, isNot(contains(value)));
    }
  });

  test(
    'core.diagnostics.error-log.disabled-does-not-install-reporting',
    () async {
      addTearDown(ClientErrorReporter.uninstallForTesting);
      ClientErrorReporter.uninstallForTesting();
      final previousFlutterErrorHandler = FlutterError.onError;
      final adapter = RecordingHttpAdapter(
        (_) async => ResponseBody.fromString('', 204),
      );

      ClientErrorReporter.install(
        enabledOverride: false,
        reporter: _newReporter(adapter),
      );
      ClientErrorReporter.reportUncaught(
        StateError('not installed'),
        StackTrace.empty,
      );
      await Future<void>.delayed(Duration.zero);

      expect(ClientErrorReporter.isInstalled, isFalse);
      expect(FlutterError.onError, same(previousFlutterErrorHandler));
      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'core.diagnostics.error-log.uncaught-errors-report-without-blocking-ui',
    () async {
      ClientErrorReporter.uninstallForTesting();
      final reportsStarted = Completer<void>();
      late final RecordingHttpAdapter adapter;
      adapter = RecordingHttpAdapter((_) async {
        if (adapter.requests.length == 3 && !reportsStarted.isCompleted) {
          reportsStarted.complete();
        }
        return ResponseBody.fromString('', 204);
      });
      final previousFlutterErrorHandler = FlutterError.onError;
      addTearDown(() {
        ClientErrorReporter.uninstallForTesting();
        FlutterError.onError = previousFlutterErrorHandler;
      });
      FlutterError.onError = (_) {};
      ClientErrorReporter.install(
        enabledOverride: true,
        reporter: _newReporter(adapter),
      );

      FlutterError.onError!(
        FlutterErrorDetails(exception: StateError('flutter failure')),
      );
      final platformHandled = PlatformDispatcher.instance.onError!(
        StateError('platform failure'),
        StackTrace.empty,
      );
      ClientErrorReporter.reportUncaught(
        StateError('zone failure'),
        StackTrace.empty,
      );
      await reportsStarted.future.timeout(const Duration(seconds: 1));

      final eventTypes =
          adapter.requests
              .map(
                (request) =>
                    (request.data as Map<String, dynamic>)['eventType'],
              )
              .toSet();
      expect(platformHandled, isTrue);
      expect(eventTypes, {
        'flutter_exception',
        'platform_error',
        'uncaught_error',
      });
    },
  );
}

class _ThrowingToStringError implements Exception {
  var toStringCalls = 0;

  @override
  String toString() {
    toStringCalls++;
    throw StateError('toString must not be called');
  }
}

ClientErrorReporter _newReporter(
  RecordingHttpAdapter adapter, {
  Future<String?> Function()? sessionToken,
}) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = adapter;
  return ClientErrorReporter(
    dio: dio,
    packageInfo:
        () async => PackageInfo(
          appName: 'OMAO',
          packageName: 'com.omao.test',
          version: '1.0.0',
          buildNumber: '1',
        ),
    deviceMetadata:
        () async => const ErrorDeviceMetadata(
          os: 'android',
          osVersion: '15',
          brand: 'Xiaomi',
          model: '25113PN0EC',
        ),
    sessionToken: sessionToken ?? () async => 'test-session-token',
  );
}
