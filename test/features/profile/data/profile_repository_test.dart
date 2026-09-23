import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/client_risk_metadata.dart';
import 'package:omao_app/core/session/account_security_operation_scope.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/token_storage.dart';
import 'package:omao_app/features/profile/data/profile_repository_impl.dart';
import 'package:omao_app/features/profile/domain/models/profile_exception.dart';
import 'package:omao_app/features/profile/domain/models/update_check_failure.dart';
import 'package:omao_app/features/profile/domain/models/update_check_result.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/recording_http_adapter.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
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

  group('account.profile-and-password', () {
    test('maps-profile-fields-and-masks-phone', () async {
      final resources = TestResources();
      final directory = await resources.temporaryDirectory('omao-profile-');
      addTearDown(resources.dispose);
      final repository = _repository(
        RecordingHttpAdapter(
          (_) => _jsonResponse({
            'code': 200,
            'data': {
              'userId': 7,
              'userName': ' 小猫 ',
              'mobile': '13812345678',
              'residentStatus': 1,
              'avatar': 'https://example.test/avatar.png',
            },
          }),
        ),
        avatarDirectory: directory.path,
      );

      final profile = await repository.getProfile();

      expect(profile.userId, '7');
      expect(profile.nickname, '小猫');
      expect(profile.phone, '138****5678');
      expect(profile.isVerified, isTrue);
      expect(profile.avatarUrl, 'https://example.test/avatar.png');
    });

    test(
      'falls-back-to-cached-user-id-and-local-avatar-on-read-failure',
      () async {
        SharedPreferences.setMockInitialValues({
          'current_user_id': 'cached-user',
        });
        final resources = TestResources();
        final directory = await resources.temporaryDirectory('omao-profile-');
        addTearDown(resources.dispose);
        final avatar = File('${directory.path}/avatar_cached.png');
        await avatar.writeAsBytes([1]);

        final profile =
            await _repository(
              RecordingHttpAdapter((_) => _jsonResponse({'code': 500})),
              avatarDirectory: directory.path,
            ).getProfile();

        expect(profile.userId, 'cached-user');
        expect(profile.avatarUrl, avatar.path);
      },
    );

    test('trims-nickname-before-sending-update-request', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));

      await _repository(adapter).updateNickname('  新昵称  ');

      final request = adapter.requests.single;
      expect(request.method, 'PUT');
      expect(request.path, '/userAccounts/updateUserName');
      expect(request.queryParameters, {'userName': '新昵称'});
    });

    test('copies-avatar-and-removes-previous-local-avatar', () async {
      final resources = TestResources();
      final root = await resources.temporaryDirectory('omao-avatar-');
      addTearDown(resources.dispose);
      final source = File('${root.path}/source.png');
      final avatars = Directory('${root.path}/avatars');
      await source.writeAsBytes([1, 2, 3]);
      await avatars.create();
      await File('${avatars.path}/avatar_old.png').writeAsBytes([9]);

      await _repository(
        RecordingHttpAdapter((_) => _jsonResponse({'code': 200})),
        avatarDirectory: avatars.path,
      ).updateAvatar(source.path);

      final files =
          await avatars
              .list()
              .where((entity) => entity is File)
              .cast<File>()
              .toList();
      expect(files, hasLength(1));
      expect(files.single.path, contains('avatar_'));
      expect(await files.single.readAsBytes(), [1, 2, 3]);
    });

    test(
      'account.password.original.repository-sends-payload-and-accepts-401',
      () async {
        final adapter = RecordingHttpAdapter(
          (_) => _jsonResponse({'message': 'token invalid'}, statusCode: 401),
        );

        await _repository(adapter).changePassword(
          oldPassword: ' old-password ',
          newPassword: ' new-password ',
          request: _capturedRequest(),
        );

        final request = adapter.requests.single;
        expect(request.path, '/auth/updatePwd');
        expect(request.data, {
          'oldPwd': 'old-password',
          'newPwd': 'new-password',
          'confirmPassword': 'new-password',
        });
        expect(request.extra[clientRiskMetadataExtraKey], isTrue);
      },
    );

    test('account.password.code.repository-sends-trimmed-payload', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));

      await _repository(adapter).changePasswordByCode(
        phone: ' 13812345678 ',
        code: ' 123456 ',
        newPassword: ' new-password ',
        request: _capturedRequest(),
      );

      expect(adapter.requests.single.path, '/auth/v2/forgotPwd');
      expect(adapter.requests.single.data, {
        'mobile': '13812345678',
        'code': '123456',
        'newPwd': 'new-password',
      });
      expect(adapter.requests.single.extra[clientRiskMetadataExtraKey], isTrue);
    });

    test('account.deactivate.repository-sends-session-and-code', () async {
      final adapter = RecordingHttpAdapter((_) => _jsonResponse({'code': 200}));
      final repository = _repository(adapter);

      final session = await repository.sendDeactivateCode(' 13812345678 ');
      await repository.deactivateAccount(
        session: session,
        code: ' 654321 ',
        request: _capturedRequest(),
      );

      expect(adapter.requests[0].path, '/auth/sendCancelCode');
      expect(adapter.requests[1].path, '/auth/cancel');
      expect(
        (adapter.requests[1].data as Map<String, dynamic>)['verificationCode'],
        '654321',
      );
      expect(
        adapter.requests.map(
          (request) => request.extra[clientRiskMetadataExtraKey],
        ),
        [true, true],
      );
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
              'hasUpdate': true,
              'forceUpdate': true,
              'minSupportedVersion': '1.2.0',
            },
          }),
        );

        final result = await _repository(adapter).checkForUpdate();

        expect(result, isA<UpdateCheckSuccess>());
        final version = (result as UpdateCheckSuccess).version;
        expect(version.version, '1.2.3');
        expect(version.buildNumber, '45');
        expect(version.hasUpdate, isTrue);
        expect(version.isForceUpdate, isTrue);
        expect(version.latestVersion, '1.2.4');
        expect(version.minSupportedVersion, '1.2.0');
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

    test('uses-server-update-decision-and-strict-force-update-flag', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {
            'latestVersion': '1.2.4',
            'hasUpdate': false,
            'forceUpdate': 'true',
          },
        }),
      );

      final result = await _repository(adapter).checkForUpdate();

      expect(result, isA<UpdateCheckSuccess>());
      final version = (result as UpdateCheckSuccess).version;
      expect(version.hasUpdate, isFalse);
      expect(version.isForceUpdate, isFalse);
      expect(version.minSupportedVersion, isNull);
    });

    test('maps-explicit-required-update-revoke-fields', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {
            'latestVersion': '1.2.4',
            'hasUpdate': false,
            'forceUpdate': false,
            'revokeRequiredUpdate': true,
            'revokedRequiredVersion': '1.2.3',
          },
        }),
      );

      final result = await _repository(adapter).checkForUpdate();

      expect(result, isA<UpdateCheckSuccess>());
      final version = (result as UpdateCheckSuccess).version;
      expect(version.forceUpdateDirective, isFalse);
      expect(version.revokeRequiredUpdate, isTrue);
      expect(version.revokedRequiredVersion, '1.2.3');
    });

    test('ignores-invalid-explicit-required-update-revoke-fields', () async {
      final adapter = RecordingHttpAdapter(
        (_) => _jsonResponse({
          'code': 200,
          'data': {
            'latestVersion': '1.2.4',
            'hasUpdate': false,
            'revokeRequiredUpdate': 'true',
            'revokedRequiredVersion': 123,
          },
        }),
      );

      final result = await _repository(adapter).checkForUpdate();

      expect(result, isA<UpdateCheckSuccess>());
      final version = (result as UpdateCheckSuccess).version;
      expect(version.revokeRequiredUpdate, isFalse);
      expect(version.revokedRequiredVersion, isNull);
    });

    test(
      'falls-back-to-local-version-comparison-when-has-update-is-missing',
      () async {
        final adapter = RecordingHttpAdapter(
          (_) => _jsonResponse({
            'code': 200,
            'data': {'latestVersion': '1.2.4', 'forceUpdate': false},
          }),
        );

        final result = await _repository(adapter).checkForUpdate();

        expect(result, isA<UpdateCheckSuccess>());
        final version = (result as UpdateCheckSuccess).version;
        expect(version.hasUpdate, isTrue);
        expect(version.isForceUpdate, isFalse);
      },
    );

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

ProfileRepositoryImpl _repository(
  RecordingHttpAdapter adapter, {
  String avatarDirectory = '/tmp/omao-test-avatar',
}) {
  return ProfileRepositoryImpl(
    _client(adapter),
    avatarDirectory: avatarDirectory,
  );
}

ApiClient _client(RecordingHttpAdapter adapter) {
  final dio = Dio(BaseOptions(responseType: ResponseType.json))
    ..httpClientAdapter = adapter;
  return ApiClient(dio);
}

CapturedAuthRequest _capturedRequest() {
  final lifecycle = SessionLifecycle()..beginSession('test-user');
  return AccountSecurityOperationScope(
    type: AccountSecurityOperationType.passwordChange,
    lease: lifecycle.requireActiveLease(),
    credentials: const TokenClearTarget(
      userId: 'test-user',
      token: 'token-test',
    ),
  ).capturedRequest();
}

ResponseBody _jsonResponse(Map<String, dynamic> body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}
