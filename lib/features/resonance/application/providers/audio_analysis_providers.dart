import 'package:riverpod/riverpod.dart';

import '../services/audio_analysis_service.dart';

/// 可替换的音频信号分析服务入口。
///
/// 默认实现保持现有行为；测试可 override 此 Provider 来验证分析失败的
/// 状态与交互合同，而无需调用真实原生通道。
final audioAnalysisServiceProvider = Provider<AudioAnalysisService>((ref) {
  return AudioAnalysisService();
});
