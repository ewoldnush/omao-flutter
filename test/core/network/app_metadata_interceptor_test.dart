import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/interceptors/app_metadata_interceptor.dart';
import 'package:omao_app/core/network/client_risk_metadata.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../support/recording_http_adapter.dart';

void main() {
  group('core.network.request-metadata', () {
    test('enriches-basic-and-risk-headers', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio =
          Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
            ..httpClientAdapter = adapter
            ..interceptors.add(
              AppMetadataInterceptor(
                packageInfo:
                    () async => PackageInfo(
                      appName: 'OMAO',
                      packageName: 'com.omao.test',
                      version: '1.2.3',
                      buildNumber: '45',
                      buildSignature: '',
                    ),
                platform: () => 'ios',
                deviceMetadata:
                    () async => const AppDeviceMetadata(
                      brand: 'Apple',
                      model: 'iPhone17,1',
                      os: 'ios',
                      type: 'mobile',
                    ),
                clientRiskMetadata:
                    () async => const ClientRiskMetadata(
                      manufacturerOs: 'HyperOS',
                      manufacturerOsVersion: '1.0.5.0.UNCCNXM',
                    ),
                requestId: () => 'request-test-id',
              ),
            );

      await dio.get<void>('/public');
      await dio.post<void>(
        '/auth/login',
        options: Options(extra: {clientRiskMetadataExtraKey: true}),
      );

      expect(adapter.requests, hasLength(2));
      for (final request in adapter.requests) {
        expect(request.headers['X-App-Version'], '1.2.3');
        expect(request.headers['X-App-Build'], '45');
        expect(request.headers['X-Platform'], 'ios');
        expect(request.headers['X-Device-Brand'], 'Apple');
        expect(request.headers['X-Device-Model'], 'iPhone17,1');
        expect(request.headers['X-Device-Os'], 'ios');
        expect(request.headers['X-Device-Type'], 'mobile');
        expect(request.headers['X-Request-Id'], 'request-test-id');
      }
      expect(adapter.requests.first.headers['X-Client-Ext'], isNull);
      final riskHeader =
          adapter.requests.last.headers['X-Client-Ext'] as String;
      expect(riskHeader.contains('='), isFalse);
      expect(
        jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(riskHeader))),
        ),
        <String, dynamic>{
          'v': 1,
          'mfr_os': 'HyperOS',
          'mfr_os_version': '1.0.5.0.UNCCNXM',
        },
      );
    });

    test('normalizes-contract-values', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio =
          Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
            ..httpClientAdapter = adapter
            ..interceptors.add(
              AppMetadataInterceptor(
                packageInfo:
                    () async => PackageInfo(
                      appName: 'OMAO',
                      packageName: 'com.omao.test',
                      version: ' \n${'v' * 70}\r ',
                      buildNumber: '',
                      buildSignature: '',
                    ),
                deviceMetadata:
                    () async => AppDeviceMetadata(
                      brand: ' \n${'b' * 70}\r ',
                      model: '${'m' * 130}\n',
                      os: 'Android',
                      type: 'phone',
                    ),
                requestId: () => 'request-test-id',
              ),
            );

      await dio.get<void>('/public');

      final headers = adapter.requests.single.headers;
      expect(headers['X-Device-Brand'], 'b' * 64);
      expect(headers['X-Device-Model'], 'm' * 128);
      expect(headers['X-Device-Os'], 'android');
      expect(headers['X-Device-Type'], 'unknown');
      expect(headers['X-App-Version'], 'v' * 64);
      expect(headers['X-App-Build'], 'unknown');
      expect(headers['X-Request-Id'], 'request-test-id');
    });

    test('preserves-caller-request-id', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio =
          Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
            ..httpClientAdapter = adapter
            ..interceptors.add(
              AppMetadataInterceptor(
                packageInfo: _packageInfo,
                platform: () => 'ios',
                deviceMetadata: _deviceMetadata,
                requestId: () => 'generated-id',
              ),
            );

      await dio.get<void>(
        '/caller-id',
        options: Options(headers: {'X-Request-Id': 'gateway-id'}),
      );
      await dio.get<void>('/generated-id');

      expect(adapter.requests[0].headers['X-Request-Id'], 'gateway-id');
      expect(adapter.requests[1].headers['X-Request-Id'], 'generated-id');
    });

    test('collection-failure-degrades', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio =
          Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
            ..httpClientAdapter = adapter
            ..interceptors.add(
              AppMetadataInterceptor(
                packageInfo:
                    () async => throw StateError('package unavailable'),
                platform: () => 'ios',
                deviceMetadata:
                    () async => throw StateError('device unavailable'),
                clientRiskMetadata:
                    () async => throw StateError('rom unavailable'),
                requestId: () => 'request-test-id',
              ),
            );

      await dio.post<void>(
        '/auth/login',
        options: Options(extra: {clientRiskMetadataExtraKey: true}),
      );

      final headers = adapter.requests.single.headers;
      expect(headers['X-App-Version'], 'unknown');
      expect(headers['X-App-Build'], 'unknown');
      expect(headers['X-Device-Brand'], 'unknown');
      expect(headers['X-Device-Model'], 'unknown');
      expect(headers['X-Client-Ext'], isNull);
    });

    test('collection-timeout-degrades-without-blocking-requests', () async {
      final pendingPackageInfo = Completer<PackageInfo>();
      final pendingDeviceMetadata = Completer<AppDeviceMetadata>();
      var packageCalls = 0;
      var deviceCalls = 0;
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio =
          Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
            ..httpClientAdapter = adapter
            ..interceptors.add(
              AppMetadataInterceptor(
                packageInfo: () {
                  packageCalls++;
                  return pendingPackageInfo.future;
                },
                platform: () => 'ios',
                deviceMetadata: () {
                  deviceCalls++;
                  return pendingDeviceMetadata.future;
                },
                requestId: () => 'request-test-id',
                collectionTimeout: const Duration(milliseconds: 10),
              ),
            );

      final stopwatch = Stopwatch()..start();
      await dio.get<void>('/first');
      await dio.get<void>('/second');
      stopwatch.stop();

      expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 200)));
      expect(packageCalls, 1);
      expect(deviceCalls, 1);
      expect(adapter.requests, hasLength(2));
      for (final request in adapter.requests) {
        expect(request.headers['X-App-Version'], 'unknown');
        expect(request.headers['X-App-Build'], 'unknown');
        expect(request.headers['X-Device-Brand'], 'unknown');
        expect(request.headers['X-Device-Model'], 'unknown');
      }
    });

    test(
      'risk-collection-timeout-omits-header-without-blocking-request',
      () async {
        final pendingRiskMetadata = Completer<ClientRiskMetadata>();
        final adapter = RecordingHttpAdapter(
          (_) => _jsonResponse({'code': 200}),
        );
        final dio =
            Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
              ..httpClientAdapter = adapter
              ..interceptors.add(
                AppMetadataInterceptor(
                  packageInfo: _packageInfo,
                  platform: () => 'ios',
                  deviceMetadata: _deviceMetadata,
                  clientRiskMetadata: () => pendingRiskMetadata.future,
                  requestId: () => 'request-test-id',
                  collectionTimeout: const Duration(milliseconds: 10),
                ),
              );

        final stopwatch = Stopwatch()..start();
        await dio.post<void>(
          '/auth/login',
          options: Options(extra: {clientRiskMetadataExtraKey: true}),
        );
        stopwatch.stop();

        expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 200)));
        expect(adapter.requests.single.headers['X-Client-Ext'], isNull);
      },
    );

    test('caches-process-stable-values', () async {
      var packageCalls = 0;
      var deviceCalls = 0;
      var riskCalls = 0;
      var requestId = 0;
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final dio =
          Dio(BaseOptions(baseUrl: 'https://test.omao.invalid'))
            ..httpClientAdapter = adapter
            ..interceptors.add(
              AppMetadataInterceptor(
                packageInfo: () async {
                  packageCalls++;
                  return _packageInfo();
                },
                platform: () => 'ios',
                deviceMetadata: () async {
                  deviceCalls++;
                  return _deviceMetadata();
                },
                clientRiskMetadata: () async {
                  riskCalls++;
                  return const ClientRiskMetadata(manufacturerOs: 'HyperOS');
                },
                requestId: () => 'request-${++requestId}',
              ),
            );

      await dio.post<void>(
        '/auth/login',
        options: Options(extra: {clientRiskMetadataExtraKey: true}),
      );
      await dio.post<void>(
        '/auth/register',
        options: Options(extra: {clientRiskMetadataExtraKey: true}),
      );

      expect(packageCalls, 1);
      expect(deviceCalls, 1);
      expect(riskCalls, 1);
      expect(
        adapter.requests.map((request) => request.headers['X-Request-Id']),
        ['request-1', 'request-2'],
      );
    });
  });
}

Future<PackageInfo> _packageInfo() async => PackageInfo(
  appName: 'OMAO',
  packageName: 'com.omao.test',
  version: '1.0.0',
  buildNumber: '1',
  buildSignature: '',
);

Future<AppDeviceMetadata> _deviceMetadata() async => const AppDeviceMetadata(
  brand: 'Apple',
  model: 'iPhone',
  os: 'ios',
  type: 'mobile',
);

ResponseBody _jsonResponse(Map<String, dynamic> body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}
