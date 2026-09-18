import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/text_translation_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/translation');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('core.platform.translation.empty-input.skips-channel', () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          calls++;
          return const <String>[];
        });

    expect(
      await TextTranslationBridge().translateBatch(
        texts: const [],
        sourceLanguage: 'zh',
        targetLanguage: 'en',
      ),
      isEmpty,
    );
    expect(calls, 0);
  });

  test('core.platform.translation.serializes-and-maps-response', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          received = call;
          return ['hello', 42, null];
        });

    expect(
      await TextTranslationBridge().translateBatch(
        texts: const ['你好', '答案', ''],
        sourceLanguage: 'zh',
        targetLanguage: 'en',
      ),
      ['hello', '42', ''],
    );
    expect(received?.method, 'translateBatch');
    expect(received?.arguments, {
      'texts': ['你好', '答案', ''],
      'sourceLanguage': 'zh',
      'targetLanguage': 'en',
    });
  });

  test(
    'core.platform.translation.null-platform-error-and-missing-plugin-map',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bridge = TextTranslationBridge();
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      await expectLater(
        bridge.translateBatch(
          texts: const ['你好'],
          sourceLanguage: 'zh',
          targetLanguage: 'en',
        ),
        throwsA(isA<FormatException>()),
      );

      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'translation-failed', message: '服务不可用');
      });
      await expectLater(
        bridge.translateBatch(
          texts: const ['你好'],
          sourceLanguage: 'zh',
          targetLanguage: 'en',
        ),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('服务不可用'),
          ),
        ),
      );

      messenger.setMockMethodCallHandler(channel, (_) async {
        throw MissingPluginException('translation unavailable');
      });
      await expectLater(
        bridge.translateBatch(
          texts: const ['你好'],
          sourceLanguage: 'zh',
          targetLanguage: 'en',
        ),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('当前平台暂不支持字幕翻译'),
          ),
        ),
      );
    },
  );
}
