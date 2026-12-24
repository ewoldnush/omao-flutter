import 'dart:io';

import 'package:flutter/services.dart';

/// Native bridge for extracting embedded artwork from local audio files.
class AudioArtworkBridge {
  AudioArtworkBridge({bool Function()? isMobile})
    : _isMobile = isMobile ?? _defaultIsMobile;

  static const _channel = MethodChannel('com.omao/audio_artwork');
  final bool Function() _isMobile;

  static bool _defaultIsMobile() => Platform.isAndroid || Platform.isIOS;

  Future<String?> extractEmbeddedArtwork({
    required String inputPath,
    required String outputPath,
  }) async {
    if (!_isMobile()) {
      return null;
    }

    final artworkPath = await _channel
        .invokeMethod<String>('extractEmbeddedArtwork', {
          'inputPath': inputPath,
          'outputPath': outputPath,
        })
        .onError<PlatformException>((error, _) {
          final message = error.message?.trim();
          throw Exception(
            message == null || message.isEmpty ? '音频封面提取失败' : message,
          );
        })
        .onError<MissingPluginException>((_, __) {
          throw Exception('当前平台暂不支持音频封面提取');
        });

    if (artworkPath == null || artworkPath.trim().isEmpty) {
      return null;
    }

    return artworkPath;
  }

  /// Reads embedded artwork without asking native code to create a file.
  Future<Uint8List?> readEmbeddedArtwork({required String inputPath}) async {
    if (!_isMobile()) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('readEmbeddedArtwork', {
        'inputPath': inputPath,
      });
    } on PlatformException catch (error) {
      throw Exception(error.message ?? '音频封面提取失败');
    } on MissingPluginException {
      throw Exception('当前平台暂不支持音频封面提取');
    }
  }
}
