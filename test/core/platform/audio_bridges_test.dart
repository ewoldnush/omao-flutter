import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/audio_analysis_bridge.dart';
import 'package:omao_app/core/platform/audio_artwork_bridge.dart';
import 'package:omao_app/core/platform/audio_metadata_bridge.dart';
import 'package:omao_app/core/platform/media_extraction_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> clear(String name) async =>
      messenger.setMockMethodCallHandler(MethodChannel(name), null);

  test(
    'core.platform.audio-analysis.serializes-success-empty-and-platform-error',
    () async {
      const channel = MethodChannel('com.omao/audio_analysis');
      addTearDown(() => clear(channel.name));
      MethodCall? call;
      messenger.setMockMethodCallHandler(channel, (value) async {
        call = value;
        return '{"frames":[]}';
      });
      final bridge = AudioAnalysisBridge(isMobile: () => true);
      expect(
        await bridge.analyzeAudio(audioFilePath: '/a.mp3'),
        '{"frames":[]}',
      );
      expect(call?.method, 'analyzeAudio');
      expect(call?.arguments, {'audioFilePath': '/a.mp3'});
      messenger.setMockMethodCallHandler(channel, (_) async => '');
      await expectLater(
        bridge.analyzeAudio(audioFilePath: '/a.mp3'),
        throwsA(isA<Exception>()),
      );
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'x', message: '失败'),
      );
      await expectLater(
        bridge.analyzeAudio(audioFilePath: '/a.mp3'),
        throwsA(
          isA<Exception>().having((e) => '$e', 'message', contains('失败')),
        ),
      );
    },
  );

  test(
    'core.platform.audio-artwork.serializes-success-empty-and-platform-error',
    () async {
      const channel = MethodChannel('com.omao/audio_artwork');
      addTearDown(() => clear(channel.name));
      messenger.setMockMethodCallHandler(channel, (_) async => '/cover.png');
      final bridge = AudioArtworkBridge(isMobile: () => true);
      expect(
        await bridge.extractEmbeddedArtwork(
          inputPath: '/a.mp3',
          outputPath: '/o.png',
        ),
        '/cover.png',
      );
      messenger.setMockMethodCallHandler(channel, (_) async => '');
      expect(
        await bridge.extractEmbeddedArtwork(
          inputPath: '/a.mp3',
          outputPath: '/o.png',
        ),
        isNull,
      );
    },
  );

  test(
    'core.platform.audio-metadata.serializes-and-normalizes-response',
    () async {
      const channel = MethodChannel('com.omao/audio_metadata');
      addTearDown(() => clear(channel.name));
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'title': ' Song ', 'artist': ' ', 'album': ' Album '},
      );
      final result = await AudioMetadataBridge(
        isMobile: () => true,
      ).extractEmbeddedMetadata(inputPath: '/a.mp3');
      expect(result?.title, 'Song');
      expect(result?.artist, isNull);
      expect(result?.album, 'Album');
    },
  );

  test(
    'core.platform.media-extraction.serializes-success-empty-and-platform-error',
    () async {
      const channel = MethodChannel('com.omao/media_extraction');
      addTearDown(() => clear(channel.name));
      messenger.setMockMethodCallHandler(channel, (_) async => '/out.m4a');
      final bridge = MediaExtractionBridge(isMobile: () => true);
      expect(
        await bridge.extractAudio(inputPath: '/in.mp4', outputPath: '/out.m4a'),
        '/out.m4a',
      );
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      await expectLater(
        bridge.extractAudio(inputPath: '/in.mp4', outputPath: '/out.m4a'),
        throwsA(isA<Exception>()),
      );
    },
  );

  test('core.platform.audio-analysis.missing-plugin-degrades', () async {
    const channel = MethodChannel('com.omao/audio_analysis');
    addTearDown(() => clear(channel.name));
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    await expectLater(
      AudioAnalysisBridge(
        isMobile: () => true,
      ).analyzeAudio(audioFilePath: '/a.mp3'),
      throwsA(
        isA<Exception>().having(
          (error) => '$error',
          'message',
          contains('当前平台暂不支持音频分析'),
        ),
      ),
    );
  });

  test('core.platform.audio-artwork.missing-plugin-degrades', () async {
    const channel = MethodChannel('com.omao/audio_artwork');
    addTearDown(() => clear(channel.name));
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    await expectLater(
      AudioArtworkBridge(
        isMobile: () => true,
      ).extractEmbeddedArtwork(inputPath: '/a.mp3', outputPath: '/a.png'),
      throwsA(
        isA<Exception>().having(
          (error) => '$error',
          'message',
          contains('当前平台暂不支持音频封面提取'),
        ),
      ),
    );
  });

  test(
    'core.platform.audio-metadata.platform-error-and-missing-plugin-degrade',
    () async {
      const channel = MethodChannel('com.omao/audio_metadata');
      addTearDown(() => clear(channel.name));
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw MissingPluginException(),
      );
      await expectLater(
        AudioMetadataBridge(
          isMobile: () => true,
        ).extractEmbeddedMetadata(inputPath: '/a.mp3'),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('当前平台暂不支持音频元信息读取'),
          ),
        ),
      );
    },
  );

  test('core.platform.media-extraction.missing-plugin-degrades', () async {
    const channel = MethodChannel('com.omao/media_extraction');
    addTearDown(() => clear(channel.name));
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    await expectLater(
      MediaExtractionBridge(
        isMobile: () => true,
      ).extractAudio(inputPath: '/a.mp4', outputPath: '/a.m4a'),
      throwsA(
        isA<Exception>().having(
          (error) => '$error',
          'message',
          contains('当前平台暂不支持视频音频抽取'),
        ),
      ),
    );
  });
}
