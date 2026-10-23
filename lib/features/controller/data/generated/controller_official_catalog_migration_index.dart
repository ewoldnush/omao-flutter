// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source: assets/config/controller/official_waveform_catalog.v1.json

class ControllerOfficialCatalogMigrationIndex {
  const ControllerOfficialCatalogMigrationIndex._();

  static const catalogRevision = 2;
  static const catalogHash = '4b9cabd41de35ac1c436af422318f7633c5eb5a835ebd5521ae333feb91dc584';

  static const keyByChannelAndLegacyName = <String, String>{
    'swing\u0000羽毛轻扫': 'official.swing.1',
    'swing\u0000深海呼吸': 'official.swing.2',
    'swing\u0000午后清风': 'official.swing.3',
    'swing\u0000晨露微光': 'official.swing.4',
    'swing\u0000溪流潺潺': 'official.swing.5',
    'swing\u0000丝绸摩挲': 'official.swing.6',
    'swing\u0000深海潜流': 'official.swing.7',
    'swing\u0000耳鬓斯磨': 'official.swing.8',
    'swing\u0000钟摆催眠': 'official.swing.9',
    'swing\u0000琴弦共鸣': 'official.swing.10',
    'swing\u0000惊涛骇浪': 'official.swing.11',
    'swing\u0000陨石坠落': 'official.swing.12',
    'vibration\u0000星夜呢喃': 'official.vibration.1',
    'vibration\u0000绵绵细雨': 'official.vibration.2',
    'vibration\u0000潮汐呼吸': 'official.vibration.3',
    'vibration\u0000麦浪起伏': 'official.vibration.4',
    'vibration\u0000心跳同频': 'official.vibration.5',
    'vibration\u0000指尖魔法': 'official.vibration.6',
    'vibration\u0000极光爆发': 'official.vibration.7',
    'vibration\u0000荒原疾驰': 'official.vibration.8',
    'vibration\u0000骤雨拍打': 'official.vibration.9',
    'vibration\u0000暗潮低鸣': 'official.vibration.10',
    'vibration\u0000萤火微光': 'official.vibration.11',
    'vibration\u0000蜻蜓点水': 'official.vibration.12',
  };

  static const channelByOfficialKey = <String, String>{
    'official.swing.1': 'swing',
    'official.swing.2': 'swing',
    'official.swing.3': 'swing',
    'official.swing.4': 'swing',
    'official.swing.5': 'swing',
    'official.swing.6': 'swing',
    'official.swing.7': 'swing',
    'official.swing.8': 'swing',
    'official.swing.9': 'swing',
    'official.swing.10': 'swing',
    'official.swing.11': 'swing',
    'official.swing.12': 'swing',
    'official.vibration.1': 'vibration',
    'official.vibration.2': 'vibration',
    'official.vibration.3': 'vibration',
    'official.vibration.4': 'vibration',
    'official.vibration.5': 'vibration',
    'official.vibration.6': 'vibration',
    'official.vibration.7': 'vibration',
    'official.vibration.8': 'vibration',
    'official.vibration.9': 'vibration',
    'official.vibration.10': 'vibration',
    'official.vibration.11': 'vibration',
    'official.vibration.12': 'vibration',
  };

  static String? keyForLegacyName(String channel, String name) =>
      keyByChannelAndLegacyName['$channel\u0000$name'];
}
