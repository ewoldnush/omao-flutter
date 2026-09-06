import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/profile/data/profile_repository_impl.dart';
import 'package:omao_app/features/profile/domain/models/profile_exception.dart';
import 'package:omao_app/features/profile/domain/models/update_check_failure.dart';
import 'package:omao_app/features/profile/domain/models/update_check_result.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../support/recording_http_adapter.dart';

void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'OMAO',
      packageName: 'com.omao.test',
      version: '1.2.3',
      buildNumber: '45',
      buildSignature: '',
    );
  });

  group('profile.repository.feedback', () {
    test('rejects-blank-feedback-without-request', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final repository = _repository(adapter);

      expect(
        () => repository.submitFeedback('  '),
        throwsA(
          isA<ProfileException>().having(
            (error) => error.code,
            'code',
            ProfileErrorCode.emptyFeedback,
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
    });

    test('submits-trimmed-feedback-with-device-and-app-metadata', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final repository = _repository(adapter);

      await repository.submitFeedback('  希望增加夜间模式  ');

      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/userFeedbacks');
      final data = request.data as Map<String, dynamic>;
      expect(data['content'], '希望增加夜间模式');
      expect(data['deviceOs'], isNotEmpty);
      expect(data['deviceType'], isNotEmpty);
      expect(data['deviceInfo'], isNotEmpty);
      expect(data['appInfo'], contains('1.2.3'));
    });
  });

  group('profile.repository.resource-info', () {
    test('maps-only-nonblank-resource-values-from-batch-response', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {
            'infoICP': {'resourceValue': ' 沪ICP备123号 '},
            'infoCopyright': {'resourceValue': '   '},
          },
        }),
      );
      final repository = _repository(adapter);

      final result = await repository.getResourceInfoBatch([
        'infoICP',
        'infoCopyright',
        'missing',
      ]);

      expect(result, {
        'infoICP': '沪ICP备123号',
        'infoCopyright': null,
        'missing': null,
      });
      expect(adapter.requests.single.path, '/resourceInfos/listByResourceKeys');
      expect(adapter.requests.single.data, {
        'resourceKeys': ['infoICP', 'infoCopyright', 'missing'],
      });
    });
  });

  group('profile.repository.check-for-update', () {
    test(
      'uses-installed-version-and-recognizes-newer-semantic-version',
      () async {
        final adapter = RecordingHttpAdapter(
          (_) => _jsonResponse({
            'code': 200,
            'data': {
              'latestVersion': '1.2.4',
              'apkUrl': 'https://example.test/omao.apk',
              'changelog': '修复问题',
            },
          }),
        );

        final result = await _repository(adapter).checkForUpdate();

        expect(result, isA<UpdateCheckSuccess>());
        final version = (result as UpdateCheckSuccess).version;
        expect(version.version, '1.2.3');
        expect(version.buildNumber, '45');
        expect(version.hasUpdate, isTrue);
        expect(version.latestVersion, '1.2.4');
        expect(version.downloadUrl, 'https://example.test/omao.apk');
        expect(version.changelog, '修复问题');
        final request = adapter.requests.single;
        expect(request.path, '/app/check-update');
        expect(request.queryParameters['version'], '1.2.3');
        expect(request.queryParameters['platform'], isNotEmpty);
      },
    );

    test('does-not-treat-an-older-or-equal-version-as-an-update', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {'version': '1.2.3.0'},
        }),
      );

      final result = await _repository(adapter).checkForUpdate();

      expect(result, isA<UpdateCheckSuccess>());
      expect((result as UpdateCheckSuccess).version.hasUpdate, isFalse);
    });

    test('maps-a-non-success-response-to-server-failure', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({'code': 500, 'message': '服务异常'}),
      );

      final result = await _repository(adapter).checkForUpdate();

      expect(result, isA<UpdateCheckFailure>());
      expect(
        (result as UpdateCheckFailure).reason,
        UpdateCheckFailureReason.server,
      );
      expect(result.message, '服务异常');
      expect(result.installedVersion?.version, '1.2.3');
    });
  });
}

ProfileRepositoryImpl _repository(RecordingHttpAdapter adapter) {
  return ProfileRepositoryImpl(
    _client(adapter),
    avatarDirectory: '/tmp/omao-test-avatar',
  );
}

ApiClient _client(RecordingHttpAdapter adapter) {
  final dio = Dio(BaseOptions(responseType: ResponseType.json))
    ..httpClientAdapter = adapter;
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
