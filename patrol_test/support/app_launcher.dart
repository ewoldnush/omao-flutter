import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/app.dart';
import 'package:omao_app/core/storage/app_storage.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'patrol_extensions.dart';
import 'semantics_ids.dart';
import 'runtime/patrol_overrides.dart';

/// Patrol 测试用 `--dart-define` 键名（与 `lib/core/router/app_router.dart` 一致，仅 debug 生效）。
abstract final class PatrolDartDefines {
  static const bypassAuthKey = 'OMAO_DEBUG_BYPASS_AUTH';
  static const routeKey = 'OMAO_DEBUG_ROUTE';

  /// 编译期注入：`patrol test --dart-define=OMAO_DEBUG_BYPASS_AUTH=true`
  static const bypassAuthEnabled = bool.fromEnvironment(bypassAuthKey);

  /// 编译期注入：`patrol test --dart-define=OMAO_DEBUG_ROUTE=home`
  static const routeValue = String.fromEnvironment(routeKey);

  /// 阶段二推荐：已登录 + 直进主页。
  static const homeLoggedInCliArgs = <String>[
    '--dart-define=$bypassAuthKey=true',
    '--dart-define=$routeKey=home',
  ];

  static const loginCliArgs = <String>['--dart-define=$routeKey=login'];

  /// 阶段四 L1：注册是唯一能走到「验证码 → 设置密码」的入口。
  ///
  /// `register` 不在路由器的枚举值里，但它接受任何以 `/` 开头的原始路径。
  static const registerCliArgs = <String>['--dart-define=$routeKey=/register'];

  static String get normalizedRoute => routeValue.trim().toLowerCase();

  /// 当前构建是否以「已登录 + 主页」为入口。绝大多数阶段二用例依赖它。
  static bool get launchesHome {
    final route = normalizedRoute;
    if (route == 'login') {
      return false;
    }
    return route == 'home' ||
        route == '/' ||
        (route.isEmpty && bypassAuthEnabled);
  }

  /// 当前构建是否以登录页为入口。
  static bool get launchesLogin => normalizedRoute == 'login';

  /// 当前构建是否以注册页为入口。
  static bool get launchesRegister =>
      normalizedRoute == '/register' || normalizedRoute == 'register';
}

/// 真 App 启动与首屏等待封装。
///
/// instrumentation 执行的是 `test_bundle.dart` 的入口，而不是 App 的 `main()`，
/// 因此用例必须先调用 [pumpOmaoApp] 把 [OmaoApp] 挂到测试宿主上，
/// 再用 [waitForInitialScreen] 等首屏；否则语义树始终为空。
abstract final class PatrolAppLauncher {
  static Future<void> waitForHomeScreen(
    PatrolIntegrationTester $, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    await $.waitForSemanticsId(SemanticsIds.tabHome, timeout: timeout);
  }

  static Future<void> waitForLoginScreen(
    PatrolIntegrationTester $, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    await $.waitForSemanticsId(
      SemanticsIds.authLoginSendCode,
      timeout: timeout,
    );
  }

  /// 按编译期 dart-define 等待首屏。
  static Future<void> waitForInitialScreen(PatrolIntegrationTester $) async {
    final route = PatrolDartDefines.routeValue.trim().toLowerCase();

    if (route == 'login') {
      await waitForLoginScreen($);
      return;
    }

    if (PatrolDartDefines.bypassAuthEnabled &&
        (route.isEmpty || route == 'home' || route == '/')) {
      await waitForHomeScreen($);
      return;
    }

    if (route == 'home' || route == '/') {
      await waitForHomeScreen($);
      return;
    }

    await _waitForHomeOrLogin($);
  }

  static Future<void> _waitForHomeOrLogin(PatrolIntegrationTester $) async {
    final home = find.bySemanticsIdentifier(SemanticsIds.tabHome);
    final login = find.bySemanticsIdentifier(SemanticsIds.authLoginSendCode);
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(deadline)) {
      await $.tester.pump(const Duration(milliseconds: 200));
      if (home.evaluate().isNotEmpty || login.evaluate().isNotEmpty) {
        return;
      }
    }
    throw TestFailure(
      'Timed out waiting for ${SemanticsIds.tabHome} or '
      '${SemanticsIds.authLoginSendCode}',
    );
  }

  /// 启动 App 并停在主页，阶段二绝大多数用例的第一行。
  ///
  /// 需要构建时带 `OMAO_DEBUG_BYPASS_AUTH=true` + `OMAO_DEBUG_ROUTE=home`，
  /// 用例应配合 `skip: !PatrolDartDefines.launchesHome` 声明依赖。
  ///
  /// 返回值是 App 实际使用的容器，用例可用它读写 provider（例如预置本地数据）。
  static Future<ProviderContainer> launchHome(
    PatrolIntegrationTester $, {
    List<Override> overrides = const [],
    bool activateTestUser = false,
    bool suppressFirstRunDialogs = true,
    bool registerTeardown = true,
  }) async {
    final container = await pumpOmaoApp(
      $,
      overrides: overrides,
      activateTestUser: activateTestUser,
      suppressFirstRunDialogs: suppressFirstRunDialogs,
      registerTeardown: registerTeardown,
    );
    await waitForHomeScreen($);
    return container;
  }

  /// 启动 App 并停在登录页，需构建时带 `OMAO_DEBUG_ROUTE=login`。
  static Future<ProviderContainer> launchLogin(
    PatrolIntegrationTester $, {
    List<Override> overrides = const [],
    bool suppressFirstRunDialogs = true,
    bool registerTeardown = true,
  }) async {
    final container = await pumpOmaoApp(
      $,
      overrides: overrides,
      suppressFirstRunDialogs: suppressFirstRunDialogs,
      registerTeardown: registerTeardown,
    );
    await waitForLoginScreen($);
    return container;
  }

  /// 启动 App 并停在注册页，需配置 `PATROL_ROUTE=register`。
  ///
  /// 注册是唯一真正串起「验证码 → 设置密码」的链路：登录流在验证码页成功后
  /// 直接 `goNamed(home)`，不会走到设置密码。
  static Future<ProviderContainer> launchRegister(
    PatrolIntegrationTester $, {
    List<Override> overrides = const [],
    bool suppressFirstRunDialogs = true,
    bool registerTeardown = true,
  }) async {
    final container = await pumpOmaoApp(
      $,
      overrides: overrides,
      suppressFirstRunDialogs: suppressFirstRunDialogs,
      registerTeardown: registerTeardown,
    );
    await $.waitForSemanticsId(SemanticsIds.authRegisterSendCode);
    return container;
  }

  /// 在测试宿主内 pump 真 [OmaoApp]（非 instrumentation 默认启动链）。
  ///
  /// 用 [UncontrolledProviderScope] 而不是 [ProviderScope]，是为了把容器交给用例：
  /// 预置本地数据、屏蔽后台同步都需要在 App 之外持有同一个容器。
  static Future<ProviderContainer> pumpOmaoApp(
    PatrolIntegrationTester $, {
    List<Override> overrides = const [],
    bool activateTestUser = false,
    bool suppressFirstRunDialogs = true,
    bool registerTeardown = true,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    await AppStorage.init();
    if (suppressFirstRunDialogs) {
      await _markFirstRunDialogsSeen();
    }
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

    // 主页 bypass 不会写入 token。显式替换认证仓库，避免测试设备残留的
    // 凭据在 OmaoApp 挂载后触发真实认证恢复，并终止刚预置的 Patrol 会话。
    final effectiveOverrides = <Override>[
      if (activateTestUser) ...PatrolOverrides.homeOffline(),
      ...overrides,
    ];
    final container = ProviderContainer(overrides: effectiveOverrides);
    if (registerTeardown) {
      addTearDown(container.dispose);
    }

    if (activateTestUser) {
      await _prepareTestUserStorage(container);
    }

    await $.pumpWidgetAndSettle(
      UncontrolledProviderScope(container: container, child: const OmaoApp()),
    );

    if (activateTestUser) {
      // 认证初始化已经在真 App 的挂载阶段完成；现在再打开会话门控，避免
      // 初始化异步任务覆盖测试的已连接 BLE 状态。
      _activateTestSession(container);
      await $.tester.pump();
    }

    return container;
  }

  /// 让 `userStorageNotifierProvider` 落到 `AsyncData`。
  ///
  /// `OMAO_DEBUG_BYPASS_AUTH` 只关掉路由守卫，不写 token。而该 provider 的
  /// `build()` 返回 `AsyncLoading`，只有从 TokenStorage 恢复到 userId 才会切到
  /// `AsyncData`；全新安装没有 token，于是它永远 loading。
  ///
  /// 后果是所有按用户分目录的东西都不可用——`appDatabaseProvider` 与
  /// `apiClientProvider` 都会在 `requireValue` 上抛 `Bad state`。provider 内部抛出
  /// 时会被收敛成 `AsyncError`（首屏因此仍能渲染），但测试直接 `container.read`
  /// 就会炸穿。
  ///
  /// [switchUser] 是纯本地操作（建目录 + 打开 Drift 库），不依赖网络与真实登录。
  static Future<void> _prepareTestUserStorage(
    ProviderContainer container,
  ) async {
    await container
        .read(userStorageNotifierProvider.notifier)
        .switchUser(testUserId);
  }

  static void _activateTestSession(ProviderContainer container) {
    // 正常登录会在用户目录切换完成后打开会话门控（见 AuthNotifier）。
    // Patrol 的 bypass 登录不经过该路径；不补上它，依赖会话租约的控制器连接
    // 流会刻意把即使已连接的测试 BLE 管理器也当作未连接。
    container.read(sessionLifecycleProvider).beginSession(testUserId);
    // 同样打开登录后才启用的信号输出门控，使强度和正在播放的波形断言
    // 使用与真实认证完成相同的状态。
    container.read(signalModeNotifierProvider.notifier).activateSessionOutput();
    // 与 AuthNotifier 的真实登录完成路径保持一致。否则 PlaylistService 虽能
    // 收到「加入当前播放列表」，PlayerStateNotifier 会因没有有效会话租约而忽略
    // 该流，mini player 仍显示「无播放」，播放列表入口也不会打开。
    container
        .read(playerStateNotifierProvider.notifier)
        .activateSessionPlayback();
  }

  /// 把「首次引导类」标记预置成已看过，让用例跑在老用户状态上。
  ///
  /// 开发机上 `flutter run` 的安装早就点过这些弹窗，标记留在 SharedPreferences 里，
  /// 所以平时看不到；而完整跑一轮 Patrol 会先 `adb uninstall`，prefs 一并清空，
  /// 每一轮对这些标记而言都是全新安装的第一次，弹窗必现。
  ///
  /// 弹窗本身行为正确，问题是它会盖住页面拦截后续点击。默认绕开，用例要验首次
  /// 引导时传 `suppressFirstRunDialogs: false` 即可。
  static Future<void> _markFirstRunDialogsSeen() async {
    // 暗色模式切换后的「外观已变更」提示，见 profile_screen._toggleDarkMode。
    await AppStorage.saveFirstDark(true);
  }

  /// 固定的测试用户目录名，保证多次运行落在同一个本地库上。
  static const testUserId = 'patrol_test_user';
}
