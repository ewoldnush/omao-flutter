/// 外部测试 fixture 的稳定 Dart 导出入口。
///
/// Patrol 场景层和其他测试只应导入本文件；具体文件拆分属于协议内部实现，不能
/// 成为跨目录调用方的依赖。
library;

export 'fixture_profile.dart';
export 'fixture_scenario.dart';
export 'fixture_slot.dart';
