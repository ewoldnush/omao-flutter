import 'dart:io';

import 'package:flutter/services.dart';

/// Native bridge for analyzing audio files and generating signal timelines.
class AudioAnalysisBridge {
  AudioAnalysisBridge({bool Function()? isMobile})
    : _isMobile = isMobile ?? _defaultIsMobile;

  static const _channel = MethodChannel('com.omao/audio_analysis');
  final bool Function() _isMobile;

  static bool _defaultIsMobile() => Platform.isAndroid || Platform.isIOS;

  /// Analyzes the audio file at [audioFilePath] and returns a JSON string
  /// representing a [SignalTimeline] with keyframes every ~200ms.
  Future<String> analyzeAudio({required String audioFilePath}) async {
    if (!_isMobile()) {
      throw UnsupportedError('当前平台暂不支持音频分析');
    }

    final json = await _channel
        .invokeMethod<String>('analyzeAudio', {'audioFilePath': audioFilePath})
        .onError<PlatformException>((error, _) {
          final message = error.message?.trim();
          throw Exception(
            message == null || message.isEmpty ? '音频分析失败' : message,
          );
        })
        .onError<MissingPluginException>((_, __) {
          throw Exception('当前平台暂不支持音频分析');
        });

    if (json == null || json.isEmpty) {
      throw Exception('音频分析返回空结果');
    }

    return json;
  }
}
