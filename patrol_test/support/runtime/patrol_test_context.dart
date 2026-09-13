import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import '../app_launcher.dart';

/// 一个 Patrol 用例独占的运行时资源。
///
/// 新 flow 应通过 [startHome]、[startLogin] 或 [startRegister] 获取 context，而不是直接持有裸
/// [ProviderContainer]。这样测试用户会话、Provider 容器以及后续注册的清理动作
/// 都在同一个生命周期内完成。
class PatrolTestContext {
  PatrolTestContext._({required this.caseId, required this.container});

  static final Expando<PatrolTestContext> _byContainer =
      Expando<PatrolTestContext>('PatrolTestContext');

  /// 用例清单中的稳定 case ID；用于后续失败快照与运行元数据归档。
  final String caseId;

  /// 与真 App 共用的 Provider 容器。场景层可在此预置/回读真实本地数据。
  final ProviderContainer container;

  final List<FutureOr<void> Function()> _cleanupActions = [];
  bool _disposed = false;

  /// 启动已登录主页，并建立与真实登录完成后相同的测试用户会话。
  ///
  /// [PatrolAppLauncher] 仍是底层启动实现；此处关闭其自动 teardown，由 context
  /// 先执行文件/数据库等清理动作，再统一销毁容器。
  static Future<PatrolTestContext> startHome(
    PatrolIntegrationTester $, {
    required String caseId,
    List<Override> overrides = const [],
    @Deprecated('PatrolTestContext 始终建立测试用户会话') bool activateTestUser = true,
    bool suppressFirstRunDialogs = true,
  }) async {
    final container = await PatrolAppLauncher.launchHome(
      $,
      overrides: overrides,
      activateTestUser: true,
      suppressFirstRunDialogs: suppressFirstRunDialogs,
      registerTeardown: false,
    );
    final context = PatrolTestContext._(caseId: caseId, container: container);
    _byContainer[container] = context;
    addTearDown(context.dispose);
    return context;
  }

  /// 供仍以 [ProviderContainer] 作为场景数据句柄的存量 flow 过渡使用。
  ///
  /// 资源所有权仍属于 [PatrolTestContext]：它会激活测试用户会话并注册统一
  /// teardown。新场景若还需要注册文件等额外清理动作，应直接使用 [startHome]。
  static Future<ProviderContainer> startHomeContainer(
    PatrolIntegrationTester $, {
    required String caseId,
    List<Override> overrides = const [],
    bool suppressFirstRunDialogs = true,
  }) async {
    return (await startHome(
      $,
      caseId: caseId,
      overrides: overrides,
      suppressFirstRunDialogs: suppressFirstRunDialogs,
    )).container;
  }

  /// 启动登录页。
  ///
  /// 登录页必须保持未认证状态，因此不会建立测试用户目录或活动会话；但 Provider
  /// 容器和后续注册的清理动作仍由 context 统一拥有。
  static Future<PatrolTestContext> startLogin(
    PatrolIntegrationTester $, {
    required String caseId,
    List<Override> overrides = const [],
    bool suppressFirstRunDialogs = true,
  }) async {
    final container = await PatrolAppLauncher.launchLogin(
      $,
      overrides: overrides,
      suppressFirstRunDialogs: suppressFirstRunDialogs,
      registerTeardown: false,
    );
    return _register(caseId: caseId, container: container);
  }

  /// 启动注册页。
  ///
  /// 注册完成前同样保持未认证状态；认证成功后由真实认证链路建立会话，context 仅
  /// 负责该用例的容器与资源回收。
  static Future<PatrolTestContext> startRegister(
    PatrolIntegrationTester $, {
    required String caseId,
    List<Override> overrides = const [],
    bool suppressFirstRunDialogs = true,
  }) async {
    final container = await PatrolAppLauncher.launchRegister(
      $,
      overrides: overrides,
      suppressFirstRunDialogs: suppressFirstRunDialogs,
      registerTeardown: false,
    );
    return _register(caseId: caseId, container: container);
  }

  static PatrolTestContext _register({
    required String caseId,
    required ProviderContainer container,
  }) {
    final context = PatrolTestContext._(caseId: caseId, container: container);
    _byContainer[container] = context;
    addTearDown(context.dispose);
    return context;
  }

  /// 从存量 flow 持有的容器取回它所属的 context。
  ///
  /// 这让逐步迁移中的 page action 也能使用稳定 caseId 与公共失败快照；未由
  /// context 创建的容器不能用于会话保护的 Patrol action。
  static PatrolTestContext requireFor(ProviderContainer container) {
    final context = _byContainer[container];
    if (context == null) {
      throw StateError('ProviderContainer 未关联 PatrolTestContext。');
    }
    return context;
  }

  /// 注册用例独占资源的清理动作。动作按注册的反向顺序执行。
  void addCleanup(FutureOr<void> Function() action) {
    if (_disposed) {
      throw StateError('PatrolTestContext "$caseId" 已销毁，不能再注册清理动作。');
    }
    _cleanupActions.add(action);
  }

  /// 先清理场景资源，再销毁 ProviderContainer。重复调用安全。
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    Object? firstError;
    StackTrace? firstStackTrace;
    for (final action in _cleanupActions.reversed) {
      try {
        await action();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }
    container.dispose();
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }
}
