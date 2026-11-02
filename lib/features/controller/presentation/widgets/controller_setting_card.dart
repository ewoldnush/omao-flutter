import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../controller_assets.dart';
import 'controller_strength_slider.dart';

class ControllerWaveformItemData {
  const ControllerWaveformItemData({required this.name, this.isEmpty = false});

  final String name;
  final bool isEmpty;
}

enum ControllerMotorWaveformCardVisualState {
  loading,
  ready,
  disabled,
  unavailable,
}

/// Product-neutral UI for one motor's waveform and strength controls.
///
/// It owns only card-local visual paging. Product pages provide all display
/// data and decide what each callback means.
class ControllerMotorWaveformCard extends ConsumerStatefulWidget {
  const ControllerMotorWaveformCard({
    required this.cardId,
    required this.title,
    required this.headerIconAsset,
    required this.waveformIconAsset,
    this.waveformSelectedAnimationAsset,
    this.description,
    this.semanticLabel,
    this.visualState = ControllerMotorWaveformCardVisualState.ready,
    this.unavailableMessage,
    this.waveformPages = const [],
    this.selectedPageIndex = 0,
    this.selectedItemIndex = 0,
    this.strengthIndex,
    this.onWaveformSelected,
    this.onStrengthChanged,
    this.onSettingsTap,
    this.showStrength = true,
    this.showSettings = true,
    this.isSettingsEnabled = true,
    this.isStrengthEnabled = true,
    this.onStrengthDisabledInteraction,
    this.strengthSemanticHint,
    this.strengthSemanticLabel,
    this.strengthSemanticsIdentifier,
    super.key,
  });

  final String cardId;
  final String title;
  final String headerIconAsset;
  final String waveformIconAsset;
  final String? waveformSelectedAnimationAsset;
  final String? description;
  final String? semanticLabel;
  final ControllerMotorWaveformCardVisualState visualState;
  final String? unavailableMessage;
  final List<List<ControllerWaveformItemData>> waveformPages;
  final int selectedPageIndex;
  final int selectedItemIndex;
  final int? strengthIndex;
  final void Function(int pageIndex, int itemIndex)? onWaveformSelected;
  final ValueChanged<int>? onStrengthChanged;
  final VoidCallback? onSettingsTap;
  final bool showStrength;
  final bool showSettings;
  final bool isSettingsEnabled;
  final bool isStrengthEnabled;
  final VoidCallback? onStrengthDisabledInteraction;
  final String? strengthSemanticHint;
  final String? strengthSemanticLabel;
  final String? strengthSemanticsIdentifier;

  @override
  ConsumerState<ControllerMotorWaveformCard> createState() =>
      _ControllerMotorWaveformCardState();
}

class _ControllerMotorWaveformCardState
    extends ConsumerState<ControllerMotorWaveformCard> {
  late final PageController _pageController;
  late int _currentPageIndex;

  @override
  void initState() {
    super.initState();
    _currentPageIndex = widget.selectedPageIndex;
    _pageController = PageController(initialPage: widget.selectedPageIndex);
  }

  @override
  void didUpdateWidget(covariant ControllerMotorWaveformCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedPageIndex != widget.selectedPageIndex) {
      _currentPageIndex = widget.selectedPageIndex;
      _pageController.jumpToPage(widget.selectedPageIndex);
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  bool get _isReady =>
      widget.visualState == ControllerMotorWaveformCardVisualState.ready;

  bool get _canUseSettings =>
      _isReady && widget.isSettingsEnabled && widget.onSettingsTap != null;

  bool get _canChangeStrength =>
      _isReady &&
      widget.isStrengthEnabled &&
      widget.strengthIndex != null &&
      widget.onStrengthChanged != null;

  String get _strengthSemanticLabel => widget.strengthSemanticLabel ?? '强度';

  String get _strengthSemanticsIdentifier =>
      widget.strengthSemanticsIdentifier ??
      'controller.motor-card.${widget.cardId}.strength';

  String get _waveformSemanticsPrefix => 'controller.waveform.${widget.cardId}';

  @override
  Widget build(BuildContext context) {
    final tokens = AppearanceTokenCatalog.controller(
      ref.watch(appAppearanceProvider),
    );

    return Semantics(
      container: true,
      label: widget.semanticLabel ?? widget.title,
      identifier: 'controller.motor-card.${widget.cardId}',
      child: Container(
        decoration: BoxDecoration(
          image: DecorationImage(
            image: AssetImage(tokens.settingCardBackgroundAsset),
            fit: BoxFit.fill,
            opacity: 0.74,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
          child: Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: 26, height: 10),
                  const Spacer(),
                  Image.asset(
                    widget.headerIconAsset,
                    width: 22,
                    height: 22,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  if (widget.showSettings)
                    Semantics(
                      button: true,
                      enabled: _canUseSettings,
                      label: '${widget.title}常用波形配置',
                      identifier:
                          'controller.motor-card.${widget.cardId}.settings',
                      onTap: _canUseSettings ? widget.onSettingsTap : null,
                      child: ExcludeSemantics(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _canUseSettings ? widget.onSettingsTap : null,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Opacity(
                              opacity: _canUseSettings ? 1 : 0.45,
                              child: Image.asset(
                                ControllerAssets.cardSetting,
                                width: 18,
                                height: 18,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Image.asset(
                ControllerAssets.settingLineTop,
                height: 1,
                width: double.infinity,
                fit: BoxFit.fill,
              ),
              if (_isReady) ...[
                const SizedBox(height: 10),
                const Text(
                  '波形',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 112,
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: widget.waveformPages.length,
                    onPageChanged: (index) {
                      setState(() {
                        _currentPageIndex = index;
                      });
                    },
                    itemBuilder: (context, pageIndex) {
                      final items = widget.waveformPages[pageIndex];
                      if (items.isEmpty) {
                        return const Center(
                          child: Text(
                            '暂无波形',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        );
                      }

                      return LayoutBuilder(
                        builder: (context, constraints) {
                          // 大屏时限制波形模块区宽度并居中，避免两列被横向拉得过宽。
                          final contentWidth =
                              constraints.maxWidth > 320
                                  ? 320.0
                                  : constraints.maxWidth;
                          final itemWidth = (contentWidth - 12) / 2;

                          return Align(
                            alignment: Alignment.topCenter,
                            child: SizedBox(
                              width: contentWidth,
                              child: Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                children: List.generate(items.length, (
                                  itemIndex,
                                ) {
                                  final item = items[itemIndex];
                                  final isSelected =
                                      !item.isEmpty &&
                                      widget.selectedPageIndex == pageIndex &&
                                      widget.selectedItemIndex == itemIndex;
                                  final onTap =
                                      item.isEmpty ||
                                              widget.onWaveformSelected == null
                                          ? null
                                          : () => widget.onWaveformSelected!
                                              .call(pageIndex, itemIndex);

                                  return Semantics(
                                    button: true,
                                    label: item.isEmpty ? '空波形槽位' : item.name,
                                    identifier:
                                        '$_waveformSemanticsPrefix.item.$pageIndex.$itemIndex',
                                    selected: isSelected,
                                    enabled: onTap != null,
                                    onTap: onTap,
                                    child: ExcludeSemantics(
                                      child: GestureDetector(
                                        onTap: onTap,
                                        child: AnimatedScale(
                                          duration: const Duration(
                                            milliseconds: 220,
                                          ),
                                          curve: Curves.easeOutBack,
                                          scale: isSelected ? 1.0 : 1.0,
                                          child: Container(
                                            width: itemWidth,
                                            height: 44,
                                            //item 背景
                                            decoration: BoxDecoration(
                                              image: DecorationImage(
                                                image: AssetImage(
                                                  isSelected
                                                      ? ControllerAssets
                                                          .settingItemSelected
                                                      : ControllerAssets
                                                          .settingItem,
                                                ),
                                                fit: BoxFit.fill,
                                              ),
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                            ),
                                            child:
                                                item.isEmpty
                                                    ? const SizedBox.expand()
                                                    // item 布局 图片+文案
                                                    : Row(
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        _WaveformItemIcon(
                                                          isSelected:
                                                              isSelected,
                                                          staticIconAsset:
                                                              widget
                                                                  .waveformIconAsset,
                                                          animationAsset:
                                                              widget
                                                                  .waveformSelectedAnimationAsset,
                                                        ),
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                        Flexible(
                                                          child: Text(
                                                            item.name,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style:
                                                                const TextStyle(
                                                                  color:
                                                                      Colors
                                                                          .white,
                                                                  fontSize: 14,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w500,
                                                                ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                if (widget.waveformPages.isNotEmpty)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(widget.waveformPages.length, (
                      index,
                    ) {
                      final isActive = index == _currentPageIndex;
                      return Semantics(
                        button: true,
                        label: '${widget.title}第${index + 1}页',
                        identifier: '$_waveformSemanticsPrefix.page.$index',
                        selected: isActive,
                        onTap:
                            () => _pageController.animateToPage(
                              index,
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOut,
                            ),
                        child: ExcludeSemantics(
                          child: GestureDetector(
                            onTap:
                                () => _pageController.animateToPage(
                                  index,
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeOut,
                                ),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              width: isActive ? 18 : 7,
                              height: 4,
                              decoration: BoxDecoration(
                                color:
                                    isActive
                                        ? ControllerAssets.accent
                                        : ControllerAssets.indicatorInactive,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
              ] else ...[
                const SizedBox(height: 24),
                Semantics(
                  label: widget.unavailableMessage ?? '该电机控制暂不可用',
                  enabled: false,
                  child: Text(
                    widget.unavailableMessage ?? '该电机控制暂不可用',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
              ],
              const SizedBox(height: 14),
              Image.asset(
                ControllerAssets.settingLineBottom,
                height: 1,
                width: double.infinity,
                fit: BoxFit.fill,
              ),
              if (widget.showStrength && widget.strengthIndex != null) ...[
                const SizedBox(height: 10),
                const ExcludeSemantics(
                  child: Text(
                    '强度',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                ControllerStrengthSlider(
                  selectedIndex: widget.strengthIndex!,
                  labels: const ['关', '弱', '中', '强'],
                  onChanged: widget.onStrengthChanged ?? (_) {},
                  enabled: _canChangeStrength,
                  onDisabledInteraction: widget.onStrengthDisabledInteraction,
                  semanticLabel: _strengthSemanticLabel,
                  semanticHint: widget.strengthSemanticHint,
                  semanticsIdentifier: _strengthSemanticsIdentifier,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Legacy ONE-channel adapter.
///
/// Existing ONE screens keep their public API while all visual rendering is
/// owned by [ControllerMotorWaveformCard]. New product pages must instantiate
/// the generic card directly with an explicit product-scoped [cardId].
class ControllerSettingCard extends StatelessWidget {
  const ControllerSettingCard({
    required this.title,
    required this.headerIconAsset,
    required this.waveformIconAsset,
    this.waveformSelectedAnimationAsset,
    required this.waveformPages,
    required this.selectedPageIndex,
    required this.selectedItemIndex,
    required this.strengthIndex,
    required this.onWaveformSelected,
    required this.onStrengthChanged,
    required this.onSettingsTap,
    this.isStrengthEnabled = true,
    this.onStrengthDisabledInteraction,
    this.strengthSemanticHint,
    super.key,
  });

  final String title;
  final String headerIconAsset;
  final String waveformIconAsset;
  final String? waveformSelectedAnimationAsset;
  final List<List<ControllerWaveformItemData>> waveformPages;
  final int selectedPageIndex;
  final int selectedItemIndex;
  final int strengthIndex;
  final void Function(int pageIndex, int itemIndex) onWaveformSelected;
  final ValueChanged<int> onStrengthChanged;
  final VoidCallback onSettingsTap;
  final bool isStrengthEnabled;
  final VoidCallback? onStrengthDisabledInteraction;
  final String? strengthSemanticHint;

  String get _legacyCardId => title.contains('震动') ? 'vibration' : 'swing';

  @override
  Widget build(BuildContext context) {
    final isVibration = _legacyCardId == 'vibration';
    return ControllerMotorWaveformCard(
      cardId: _legacyCardId,
      title: title,
      headerIconAsset: headerIconAsset,
      waveformIconAsset: waveformIconAsset,
      waveformSelectedAnimationAsset: waveformSelectedAnimationAsset,
      waveformPages: waveformPages,
      selectedPageIndex: selectedPageIndex,
      selectedItemIndex: selectedItemIndex,
      strengthIndex: strengthIndex,
      isStrengthEnabled: isStrengthEnabled,
      onStrengthDisabledInteraction: onStrengthDisabledInteraction,
      strengthSemanticHint: strengthSemanticHint,
      strengthSemanticLabel: isVibration ? '震动强度' : '摇摆强度',
      strengthSemanticsIdentifier:
          isVibration
              ? 'controller.vibration.strength'
              : 'controller.swing.strength',
      onWaveformSelected: onWaveformSelected,
      onStrengthChanged: onStrengthChanged,
      onSettingsTap: onSettingsTap,
    );
  }
}

/// 波形 item 图标：选中时播放 WebP 动画，未选中显示静态 PNG。
class _WaveformItemIcon extends StatelessWidget {
  const _WaveformItemIcon({
    required this.isSelected,
    required this.staticIconAsset,
    this.animationAsset,
  });

  final bool isSelected;
  final String staticIconAsset;
  final String? animationAsset;

  @override
  Widget build(BuildContext context) {
    final showAnimation =
        isSelected && animationAsset != null && animationAsset!.isNotEmpty;

    return SizedBox(
      width: 20,
      height: 20,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child:
            showAnimation
                ? Image.asset(
                  animationAsset!,
                  key: const ValueKey('waveform-item-animation'),
                  width: 20,
                  height: 20,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                )
                : Image.asset(
                  staticIconAsset,
                  key: const ValueKey('waveform-item-static'),
                  width: 20,
                  height: 20,
                  fit: BoxFit.contain,
                ),
      ),
    );
  }
}
