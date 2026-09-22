import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/interceptors/app_metadata_interceptor.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../support/recording_http_adapter.dart';

void main() {
  group('core.network.app-metadata-interceptor', () {
    test('adds-version-and-platform-to-every-request', () async {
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
              ),
            );

      await dio.get<void>('/public');
      await dio.post<void>('/auth/login');

      expect(adapter.requests, hasLength(2));
      for (final request in adapter.requests) {
        expect(request.headers['X-App-Version'], '1.2.3');
        expect(request.headers['X-Platform'], 'ios');
      }
    });
  });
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
