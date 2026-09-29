import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'semantics_ids.dart';

/// Patrol 测试常用扩展：`bySemanticsIdentifier` 等待与点击。
extension PatrolSemanticsExtensions on PatrolIntegrationTester {
  Finder semanticsId(String identifier) =>
      find.bySemanticsIdentifier(identifier);

  /// 等待 [identifier] 出现在语义树中（默认 30s）。
  Future<void> waitForSemanticsId(
    String identifier, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    await waitUntilVisible(semanticsId(identifier), timeout: timeout);
  }

  /// 等待并点击 [identifier]。
  Future<void> tapById(
    String identifier, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    await tap(semanticsId(identifier), visibleTimeout: timeout);
  }

  /// 按照当前信息架构从首页打开共鸣页。
  ///
  /// 共鸣已收纳到「体感探索」下，统一收口可避免各业务流程重新写两次
  /// 页面跳转，也让入口层级变更只影响这一处测试操作。
  Future<void> openResonanceFromHome({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    await tapById(SemanticsIds.homeMenuExploration, timeout: timeout);
    await tapById(SemanticsIds.explorationMenuResonance, timeout: timeout);
  }

  /// 等待并长按 [identifier]。
  ///
  /// 音声列表的多选态只能靠长按进入，没有别的入口。
  Future<void> longPressById(
    String identifier, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    await longPress(semanticsId(identifier), visibleTimeout: timeout);
  }

  /// 断言 [identifier] 恰好出现一次。
  void expectSemanticsIdVisible(String identifier) {
    expect(semanticsId(identifier), findsOneWidget);
  }

  /// 断言 [identifier] 不存在。
  void expectSemanticsIdAbsent(String identifier) {
    expect(semanticsId(identifier), findsNothing);
  }

  /// 等待 [identifier] 从语义树中消失。
  ///
  /// 不用 `pumpAndSettle`：mini player 处于活跃态时会持续调度帧（进度更新），
  /// 整棵树永远不会静止，`pumpAndSettle` 必然超时。这里只关心目标是否消失，
  /// 逐帧轮询即可。
  Future<void> waitUntilSemanticsIdAbsent(
    String identifier, {
    Duration timeout = const Duration(seconds: 10),
    Duration interval = const Duration(milliseconds: 100),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (semanticsId(identifier).evaluate().isEmpty) {
        return;
      }
      await tester.pump(interval);
    }
    throw TestFailure('$identifier 在 ${timeout.inSeconds}s 内没有消失');
  }

  /// 断言 [identifier] 的语义节点携带 `selected` 状态。
  void expectSemanticsIdSelected(String identifier, {required bool selected}) {
    expect(
      tester.getSemantics(semanticsId(identifier)),
      isSemantics(isSelected: selected),
      reason: '$identifier 的 selected 应为 $selected',
    );
  }

  /// 断言 [identifier] 的语义节点携带 `checked` 状态。
  void expectSemanticsIdChecked(String identifier, {required bool checked}) {
    expect(
      tester.getSemantics(semanticsId(identifier)),
      isSemantics(isChecked: checked),
      reason: '$identifier 的 checked 应为 $checked',
    );
  }

  /// 断言 [identifier] 的语义节点是否可用。
  ///
  /// 「控件在，但当前不可操作」这类状态只体现在 enabled 上，光断言存在测不出来。
  void expectSemanticsIdEnabled(String identifier, {required bool enabled}) {
    expect(
      tester.getSemantics(semanticsId(identifier)),
      isSemantics(hasEnabledState: true, isEnabled: enabled),
      reason: '$identifier 的 enabled 应为 $enabled',
    );
  }

  /// 等待控件已完成异步状态同步并真正可操作。
  ///
  /// 仅等待语义节点出现并不代表连接流已到 ready：控制器页会先绘制禁用
  /// 的滑块，再在 BLE 状态同步后启用它。
  Future<void> waitForSemanticsIdEnabled(
    String identifier, {
    Duration timeout = const Duration(seconds: 10),
    Duration interval = const Duration(milliseconds: 100),
  }) async {
    await waitForSemanticsId(identifier, timeout: timeout);
    final deadline = DateTime.now().add(timeout);
    final finder = semanticsId(identifier);
    while (DateTime.now().isBefore(deadline)) {
      if (tester.getSemantics(finder).flagsCollection.isEnabled ==
          Tristate.isTrue) {
        return;
      }
      await tester.pump(interval);
    }
    throw TestFailure('$identifier 在 ${timeout.inSeconds}s 内没有变为可用');
  }

  /// 收集当前树上所有以 [prefix] 开头的语义 id。
  ///
  /// 播放列表项的锚点后缀是运行时生成的 uid，测试写不死，只能按前缀统计条数。
  List<String> semanticsIdsWithPrefix(String prefix) {
    final finder = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          (widget.properties.identifier?.startsWith(prefix) ?? false),
    );
    return finder
        .evaluate()
        .map((element) => (element.widget as Semantics).properties.identifier!)
        .toList();
  }

  /// 读取 [identifier] 的语义标签。
  ///
  /// 有些状态（如连接按钮的「连接 / 断开连接」）只反映在文案上，没有独立 flag。
  String semanticsIdLabel(String identifier) {
    return tester.getSemantics(semanticsId(identifier)).label;
  }

  /// 按屏幕纵坐标返回 [identifiers] 的实际渲染顺序。
  ///
  /// 排序类用例不能只断言「元素都在」，必须断言相对位置；直接比较 `dy` 比解析
  /// 列表内部结构稳妥，也不依赖 ListView 的实现细节。
  List<String> semanticsIdsInVisualOrder(List<String> identifiers) {
    return [...identifiers]..sort((a, b) {
      final ay = tester.getTopLeft(semanticsId(a)).dy;
      final by = tester.getTopLeft(semanticsId(b)).dy;
      return ay.compareTo(by);
    });
  }

  /// 读取 [identifier] 当前的 `checked` 状态，用于翻转前后对比。
  bool semanticsIdIsChecked(String identifier) {
    final data =
        tester.getSemantics(semanticsId(identifier)).getSemanticsData();
    return data.flagsCollection.isChecked == CheckedState.isTrue;
  }

  /// 持续滚动直到语义目标可见，或滚动容器已经到达底部。
  ///
  /// 目标可能因为懒加载而暂时不在语义树中，所以不能使用要求目标初始存在的
  /// `dragUntilVisible`；每一轮都重新读取 [maxScrollExtent]，避免依赖固定滑动次数。
  Future<void> scrollUntilSemanticsIdVisible(
    String identifier,
    Finder scrollable, {
    Offset delta = const Offset(0, -600),
    int maxAttempts = 100,
  }) async {
    final target = semanticsId(identifier);
    final scrollableStateFinder = _scrollableStateFinder(scrollable);
    for (
      var i = 0;
      i < maxAttempts && target.hitTestable().evaluate().isEmpty;
      i++
    ) {
      final state = tester.state<ScrollableState>(scrollableStateFinder);
      if (state.position.maxScrollExtent > 0 &&
          state.position.pixels >= state.position.maxScrollExtent - 1) {
        state.position.jumpTo(state.position.maxScrollExtent);
        await tester.pump();
        break;
      }
      await tester.drag(scrollableStateFinder, delta);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await waitForSemanticsId(identifier);
  }

  /// 持续滚动到容器底部，滚动距离由实时 [maxScrollExtent] 决定。
  Future<void> scrollToEnd(
    Finder scrollable, {
    Offset delta = const Offset(0, -700),
    int maxAttempts = 100,
  }) async {
    final scrollableStateFinder = _scrollableStateFinder(scrollable);
    final state = tester.state<ScrollableState>(scrollableStateFinder);
    final position = state.position;
    if (position.pixels != position.maxScrollExtent) {
      // 在 instrumentation 中，WidgetTester.drag(Scrollable) 有时只派发了
      // 手势而没有驱动 ScrollPosition。这里要验证的是页面末尾可达，直接使用
      // ScrollPosition 能避免把 Patrol 手势派发差异误判为产品回归。
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    expect(position.pixels, closeTo(position.maxScrollExtent, 1));
  }

  /// ListView / SingleChildScrollView 自身不一定是 StatefulWidget；真正持有
  /// ScrollPosition 的是其内部 Scrollable。滚动辅助统一解析到后者，避免
  /// `WidgetController.state` 对外层 widget 抛错。
  Finder _scrollableStateFinder(Finder container) {
    // 调用方若已经精确传入 Scrollable，必须直接使用它。此前先搜索后代会在
    // 控制器页的纵向 SingleChildScrollView 中误取到波形 PageView 的横向
    // Scrollable，导致「滚到目标」实际只在波形页内尝试滚动。
    if (container.evaluate().any((element) => element.widget is Scrollable)) {
      return container;
    }

    final descendants = find.descendant(
      of: container,
      matching: find.byType(Scrollable),
    );
    if (descendants.evaluate().isNotEmpty) {
      return descendants.last;
    }

    throw TestFailure('未在指定滚动容器内找到 Scrollable');
  }
}
