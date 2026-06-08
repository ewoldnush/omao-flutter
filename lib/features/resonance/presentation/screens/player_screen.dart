import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/error/omao_exception.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../../../core/bluetooth/models/ble_signal.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/router/route_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_mode.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/scaling_slider.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../controller/domain/models/waveform.dart';
import '../../application/providers/player_providers.dart';
import '../../application/providers/signal_providers.dart';
import '../../application/providers/subtitle_providers.dart';
import '../../domain/models/player_state.dart';
import '../../domain/models/subtitle.dart';
import '../widgets/play_setting_dialog.dart';
import '../widgets/player_controls.dart';
import '../widgets/script_view.dart';
import '../widgets/seek_bar.dart';
import '../widgets/subtitle_cover_import_sheet.dart';
import '../widgets/subtitle_view.dart';
import 'playlist_screen.dart';

///播放器页面，
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with TickerProviderStateMixin {
  static String get _collapsedTitleFontFamily =>
      defaultTargetPlatform == TargetPlatform.iOS
          ? 'PingFang SC'
          : 'SourceHanSansCN';

  /// 0=cover/disc, 1=subtitle, 2=script
  int _displayMode = 0;
  static const _strengthValues = [0, 33, 66, 100];

  static int _strengthIndexFromValue(int value) {
    if (value <= 0) return 0;
    if (value <= 33) return 1;
    if (value <= 66) return 2;
    return 3;
  }

  double? _devicePanelHeight;
  bool _isDraggingDevicePanel = false;
  late final AnimationController _discRotationController;
  late final AnimationController _tonearmController;
  late final ProviderSubscription<PlayerState> _playerStateSubscription;
  late final ProviderSubscription<AsyncValue<ParsedSubtitle?>>
  _translatedSubtitleSubscription;
  late final ProviderSubscription<SignalAnalysisStatus>
  _signalAnalysisSubscription;
  String? _lastTranslationErrorMessage;
  bool _analysisDialogShowing = false;

  // The exported arm asset already matches the playing posture. Rotate it a
  // little further left when paused so it visibly lifts away from the disc.
  // Tonearm angles: positive = needle swings right (onto disc)
  static const _tonearmRestAngle = -0.12;
  static const _tonearmPlayAngle = 0.22;

  @override
  void initState() {
    super.initState();
    _discRotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    );
    _tonearmController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    final initialPlayerState = ref.read(playerStateNotifierProvider);
    if (initialPlayerState.currentEntry != null &&
        initialPlayerState.isPlaying) {
      _tonearmController.value = 1.0;
      _discRotationController.repeat();
    }
    _playerStateSubscription = ref.listenManual<PlayerState>(
      playerStateNotifierProvider,
      (_, next) => _syncPlaybackAnimations(next),
    );
    _signalAnalysisSubscription = ref.listenManual<SignalAnalysisStatus>(
      signalAnalysisStatusProvider,
      (prev, next) {
        if (next == SignalAnalysisStatus.analyzing && !_analysisDialogShowing) {
          _showAnalysisDialog();
        } else if (next == SignalAnalysisStatus.idle &&
            _analysisDialogShowing) {
          _dismissAnalysisDialog();
        }
      },
    );
    _translatedSubtitleSubscription = ref
        .listenManual<AsyncValue<ParsedSubtitle?>>(translatedSubtitleProvider, (
          _,
          next,
        ) {
          final error = next.error;
          if (error == null) {
            _lastTranslationErrorMessage = null;
            return;
          }

          final message = error.errorDisplayMessage;
          if (message.isEmpty || message == _lastTranslationErrorMessage) {
            return;
          }
          _lastTranslationErrorMessage = message;

          if (!mounted) {
            return;
          }
          TopBannerToast.show(context, message: message);
        });
  }

  @override
  void dispose() {
    _signalAnalysisSubscription.close();
    _translatedSubtitleSubscription.close();
    _playerStateSubscription.close();
    _discRotationController.dispose();
    _tonearmController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentEntry = ref.watch(
      playerStateNotifierProvider.select((state) => state.currentEntry),
    );
    final playlistTitle = ref.watch(
      playerStateNotifierProvider.select((state) => state.playlistTitle),
    );
    final hasEntry = currentEntry != null;
    final signalMode = ref.watch(signalModeNotifierProvider);
    final connectionState =
        ref.watch(connectionStateProvider).valueOrNull ??
        BleConnectionState.disconnected;
    final connectedDevice =
        ref.watch(bleConnectionManagerProvider).connectedDevice;
    final isDeviceConnected =
        connectionState == BleConnectionState.connected &&
        connectedDevice != null;
    final showSubtitleStage = hasEntry && _displayMode == 1;
    final showScriptStage = hasEntry && _displayMode == 2;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final collapsedPanelHeight = _collapsedPanelHeight(bottomInset);
    final previewPanelHeight = _previewPanelHeight(bottomInset);
    final expandedPanelHeight = _expandedPanelHeight(bottomInset);
    final devicePanelHeight = _resolvedDevicePanelHeight(
      collapsedPanelHeight: collapsedPanelHeight,
      previewPanelHeight: previewPanelHeight,
      expandedPanelHeight: expandedPanelHeight,
    );
    final panelProgress = _devicePanelProgress(
      panelHeight: devicePanelHeight,
      collapsedHeight: collapsedPanelHeight,
      expandedHeight: expandedPanelHeight,
    );
    final showPanelScrim = panelProgress > 0.18;
    final contentBottomPadding = collapsedPanelHeight + 70;
    final appearanceMode = ref.watch(appAppearanceProvider);
    final playerTokens = AppearanceTokenCatalog.player(appearanceMode);

    return AppearanceScope.player(
      mode: appearanceMode,
      tokens: playerTokens,
      child: Scaffold(
      backgroundColor: playerTokens.scaffoldBackground,
      body: Stack(
        children: [
          _buildBackground(playerTokens),
          SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: contentBottomPadding),
              child: Column(
                children: [
                  // Top bar — back button + title
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                    child: SizedBox(
                      height: _displayMode != 0 ? 52 : 40,
                      child: Stack(
                        children: [
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: OmaoBackButton(),
                          ),
                          if (_displayMode != 0)
                            // Lyrics/script mode: song name + author
                            Center(
                              child: SizedBox(
                                width: 256,
                                child: ShaderMask(
                                  shaderCallback: (bounds) {
                                    return const LinearGradient(
                                      begin: Alignment(0.85, 0),
                                      end: Alignment.centerRight,
                                      colors: [
                                        Colors.white,
                                        Colors.transparent,
                                      ],
                                    ).createShader(bounds);
                                  },
                                  blendMode: BlendMode.dstIn,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        currentEntry?.title ?? '无播放',
                                        maxLines: 1,
                                        overflow: TextOverflow.clip,
                                        softWrap: false,
                                        style: const TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w500,
                                          color: Colors.black,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        (currentEntry?.artist
                                                    ?.trim()
                                                    .isNotEmpty ??
                                                false)
                                            ? currentEntry!.artist!
                                            : 'Unknown Artist',
                                        maxLines: 1,
                                        overflow: TextOverflow.clip,
                                        softWrap: false,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          color: Color(0xFF9E9E9E),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          else
                            // Cover mode: collection name
                            Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 48,
                                ),
                                child: Text(
                                  playlistTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w400,
                                    fontFamily: _collapsedTitleFontFamily,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  // Main content area — swipe left/right to switch modes
                  // Disable horizontal swipe in script mode (displayMode==2)
                  // to avoid conflicting with PDF scroll.
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragEnd:
                          hasEntry && _displayMode != 2
                              ? (details) {
                                final velocity = details.primaryVelocity ?? 0;
                                if (velocity < -300) {
                                  // Swipe left → next mode
                                  setState(
                                    () => _displayMode = (_displayMode + 1) % 3,
                                  );
                                } else if (velocity > 300) {
                                  // Swipe right → previous mode
                                  setState(
                                    () => _displayMode = (_displayMode + 2) % 3,
                                  );
                                }
                              }
                              : null,
                      child:
                          showSubtitleStage
                              ? _buildSubtitleStage()
                              : showScriptStage
                              ? const ScriptView()
                              : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 20,
                                      ),
                                      child: _buildDiscStage(
                                        playerTokens: playerTokens,
                                        coverPath: currentEntry?.coverPath,
                                        onTap: null,
                                      ),
                                    ),
                                  ),
                                  // Song name + artist below cover
                                  _buildSongMeta(
                                    title: currentEntry?.title ?? '无播放',
                                    artist:
                                        (currentEntry?.artist
                                                    ?.trim()
                                                    .isNotEmpty ??
                                                false)
                                            ? currentEntry!.artist!
                                            : 'Unknown Artist',
                                  ),
                                  const SizedBox(height: 4),
                                ],
                              ),
                    ),
                  ),
                  // More + Translate buttons (below lyrics)
                  if (hasEntry)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(35, 4, 35, 8),
                      child: Consumer(
                        builder: (context, cRef, _) {
                          final translationEnabled = cRef.watch(
                            subtitleTranslationEnabledProvider,
                          );
                          return Row(
                            children: [
                              _SmallIconButton(
                                icon: Icons.more_horiz,
                                onTap: _showSubtitleOptions,
                              ),
                              const SizedBox(width: 12),
                              GestureDetector(
                                onTap:
                                    () => _setSubtitleTranslationEnabled(
                                      cRef,
                                      !translationEnabled,
                                    ),
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color:
                                          translationEnabled
                                              ? const Color(0xFF6A53A7)
                                              : const Color(
                                                0xFF797979,
                                              ).withValues(alpha: 0.7),
                                      width: 1.5,
                                    ),
                                    borderRadius: BorderRadius.circular(6),
                                    color:
                                        translationEnabled
                                            ? const Color(
                                              0xFF6A53A7,
                                            ).withValues(alpha: 0.1)
                                            : null,
                                  ),
                                  child: Center(
                                    child: Text(
                                      '译',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color:
                                            translationEnabled
                                                ? const Color(0xFF6A53A7)
                                                : const Color(
                                                  0xFF797979,
                                                ).withValues(alpha: 0.7),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const Spacer(),
                              // Display mode toggle
                              _SmallIconButton(
                                icon:
                                    _displayMode == 0
                                        ? Icons.lyrics_outlined
                                        : _displayMode == 1
                                        ? Icons.description_outlined
                                        : Icons.album_outlined,
                                onTap: _cycleDisplayMode,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  // Seek bar
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 37),
                    child: SeekBar(),
                  ),
                  const SizedBox(height: 8),
                  // Player controls
                  PlayerControls(
                    onPlaylistTap: _showPlaylist,
                    onRepeatModeTap: _showPlaySettingDialog,
                  ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !showPanelScrim,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 220),
                opacity: showPanelScrim ? panelProgress * 0.52 : 0,
                child: GestureDetector(
                  onTap: _closeControlPanel,
                  child: Container(color: Colors.black),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _buildDevicePanel(
              playerTokens: playerTokens,
              appearanceMode: appearanceMode,
              hasEntry: hasEntry,
              signalMode: signalMode,
              panelHeight: devicePanelHeight,
              collapsedHeight: collapsedPanelHeight,
              previewHeight: previewPanelHeight,
              expandedHeight: expandedPanelHeight,
              isDeviceConnected: isDeviceConnected,
              deviceName: connectedDevice?.name,
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildBackground(PlayerAppearanceTokens tokens) {
    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: tokens.pageBackgroundBase),
          Align(
            alignment: Alignment.topCenter,
            child: Container(
              height: 600,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    tokens.pageBackgroundGradientTop,
                    tokens.pageBackgroundGradientBottom,
                  ],
                  stops: const [0.0, 0.79328],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 400,
            child: IgnorePointer(
              child: Opacity(
                opacity: tokens.radialLightOpacity,
                child: Image.asset(
                  'assets/figma/player/radial_light.png',
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDiscStage({
    required PlayerAppearanceTokens playerTokens,
    String? coverPath,
    VoidCallback? onTap,
  }) {
    final resolvedCoverPath = coverPath?.trim();
    final hasUsableCover =
        resolvedCoverPath != null &&
        resolvedCoverPath.isNotEmpty &&
        File(resolvedCoverPath).existsSync();

    // 仅在封面文件真实可用时显示大封面，否则直接退回唱片台，
    // 避免在封面卡片内部再嵌套 fallback 唱片导致视觉偏移。
    if (hasUsableCover) {
      return _buildCoverStage(
        playerTokens: playerTokens,
        coverPath: resolvedCoverPath,
        onTap: onTap,
      );
    }
    return _buildVinylStage(playerTokens: playerTokens, onTap: onTap);
  }

  /// 有封面 — 圆角矩形封面图
  Widget _buildCoverStage({
    required PlayerAppearanceTokens playerTokens,
    required String coverPath,
    VoidCallback? onTap,
  }) {
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 260,
          height: 260,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 32,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0xFFF0ECE6)),
                Image.file(
                  File(coverPath),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) =>
                      _buildVinylFallbackArtwork(playerTokens: playerTokens),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 无封面 — 唱片台（disc + tonearm）
  Widget _buildVinylStage({
    required PlayerAppearanceTokens playerTokens,
    VoidCallback? onTap,
  }) {
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 280,
          height: 300,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: 20,
                left: 15,
                child: RotationTransition(
                  turns: _discRotationController,
                  child: Image.asset(// 暗色模式为disc_dark.png
                    playerTokens.discAsset,
                    width: 250,
                    height: 250,
                  ),
                ),
              ),
              Positioned(
                left: 5,
                top: 120,
                child: IgnorePointer(
                  child: _buildTonearm(playerTokens: playerTokens),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVinylFallbackArtwork({
    required PlayerAppearanceTokens playerTokens,
  }) {
    return ColoredBox(
      color: const Color(0xFFF0ECE6),
      child: Center(
        child: RotationTransition(
          turns: _discRotationController,
          child: Image(
            image: AssetImage(playerTokens.discAsset),// 暗色模式为disc_dark.png
            width: 220,
            height: 220,
            fit: BoxFit.cover,
          ),
        ),
      ),
    );
  }

  // Pivot alignment calculated from image pixel analysis:
  // Circle center at pixel (258, 645) in 451x800 image
  // Alignment = (258/(451/2) - 1, 645/(800/2) - 1) = (0.146, 0.613)
  static const _tonearmPivot = Alignment(0.146, 0.43);

  Widget _buildTonearm({required PlayerAppearanceTokens playerTokens}) {
    return AnimatedBuilder(
      animation: _tonearmController,
      builder: (context, child) {
        final angle =
            lerpDouble(
              _tonearmRestAngle,
              _tonearmPlayAngle,
              Curves.easeInOut.transform(_tonearmController.value),
            )!;
        return Transform.rotate(
          angle: angle,
          alignment: _tonearmPivot,
          child: child,
        );
      },
      child: Image.asset(
        playerTokens.tonearmAsset,// 暗色模式为tonearm_dark.png
        width: 74,
        height: 184,
      ),
    );
  }

  Widget _buildSubtitleStage() {
    return SubtitleView(onImportTap: _importSubtitleDirectly);
  }

  Future<void> _importSubtitleDirectly() async {
    if (!mounted) return;
    final currentEntry = ref.read(
      playerStateNotifierProvider.select((s) => s.currentEntry),
    );
    if (currentEntry == null) return;

    SubtitleCoverImportSheet.pickAndImportSubtitle(
      context: context,
      ref: ref,
      entryId: currentEntry.id,
    );
  }

  void _syncPlaybackAnimations(PlayerState playerState) {
    final shouldRotate =
        playerState.currentEntry != null && playerState.isPlaying;

    if (shouldRotate) {
      if (!_discRotationController.isAnimating) {
        _discRotationController.repeat();
      }
      if (_tonearmController.value < 1.0 &&
          _tonearmController.status != AnimationStatus.forward) {
        _tonearmController.forward();
      }
      return;
    }

    if (_discRotationController.isAnimating) {
      _discRotationController.stop();
    }
    if (_tonearmController.value > 0.0 &&
        _tonearmController.status != AnimationStatus.reverse) {
      _tonearmController.reverse();
    }
  }

  void _cycleDisplayMode() {
    setState(() => _displayMode = (_displayMode + 1) % 3);
  }

  void _setSubtitleTranslationEnabled(WidgetRef ref, bool enabled) {
    if (!enabled) {
      ref.read(subtitleTranslationEnabledProvider.notifier).state = false;
      return;
    }

    final currentSubtitle = ref.read(currentSubtitleNotifierProvider);
    if (currentSubtitle != null) {
      final detectedLanguage = _detectSubtitleLanguage(currentSubtitle);
      final translationLanguageNotifier = ref.read(
        subtitleTranslationLanguageProvider.notifier,
      );
      if (detectedLanguage != null &&
          translationLanguageNotifier.state == detectedLanguage) {
        final nextLanguage =
            detectedLanguage == SubtitleTranslationLanguage.zh
                ? SubtitleTranslationLanguage.ja
                : SubtitleTranslationLanguage.zh;
        translationLanguageNotifier.state = nextLanguage;
        if (mounted) {
          TopBannerToast.show(
            context,
            message: '已切换为翻译成${nextLanguage.label}',
            isError: false,
          );
        }
      }
    }

    ref.read(subtitleTranslationEnabledProvider.notifier).state = true;
  }

  SubtitleTranslationLanguage? _detectSubtitleLanguage(
    ParsedSubtitle subtitle,
  ) {
    final sample = subtitle.cues
        .take(12)
        .map((cue) => cue.text.trim())
        .where((text) => text.isNotEmpty)
        .join('\n');
    if (sample.isEmpty) {
      return null;
    }

    for (final rune in sample.runes) {
      final isKana =
          (rune >= 0x3040 && rune <= 0x309F) ||
          (rune >= 0x30A0 && rune <= 0x30FF) ||
          (rune >= 0x31F0 && rune <= 0x31FF);
      if (isKana) {
        return SubtitleTranslationLanguage.ja;
      }
    }

    final hasCjk = sample.runes.any(
      (rune) =>
          (rune >= 0x4E00 && rune <= 0x9FFF) ||
          (rune >= 0x3400 && rune <= 0x4DBF) ||
          (rune >= 0xF900 && rune <= 0xFAFF),
    );
    if (hasCjk) {
      return SubtitleTranslationLanguage.zh;
    }

    return null;
  }

  Widget _buildSongMeta({required String title, required String artist}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 64),
      child: Column(
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w500,
              color: Colors.black,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: Color(0xFF787878)),
          ),
        ],
      ),
    );
  }

  Widget _buildDevicePanel({
    required PlayerAppearanceTokens playerTokens,
    required AppAppearanceMode appearanceMode,
    required bool hasEntry,
    required SignalMode signalMode,
    required double panelHeight,
    required double collapsedHeight,
    required double previewHeight,
    required double expandedHeight,
    required bool isDeviceConnected,
    required String? deviceName,
  }) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final showExpanded = panelHeight > previewHeight + 36;
    final actionEnabled = hasEntry;
    final actionLabel =
        isDeviceConnected
            ? '打开控制'
            : actionEnabled
            ? '连接设备'
            : '暂无设备';

    return AnimatedContainer(
      duration:
          _isDraggingDevicePanel
              ? Duration.zero
              : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      height: panelHeight,
      width: double.infinity,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: playerTokens.secondarySheetBackground,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final metrics = _DevicePanelMetrics.fromWidth(constraints.maxWidth);

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (showExpanded) {
                      _closeControlPanel();
                    } else {
                      _openControlPanel();
                    }
                  },
                  onVerticalDragUpdate:
                      (details) => _handleDevicePanelDragUpdate(
                        details,
                        bottomInset: bottomInset,
                      ),
                  onVerticalDragEnd:
                      (details) => _handleDevicePanelDragEnd(
                        details,
                        bottomInset: bottomInset,
                      ),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      metrics.outerHorizontalPadding,
                      12,
                      metrics.outerHorizontalPadding,
                      0,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 40,
                          height: 6,
                          decoration: BoxDecoration(
                            color: const Color(0xFFDBD4EE),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        if (showExpanded)
                          Padding(
                            padding: EdgeInsets.only(top: metrics.headerTopGap),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '收起控制',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: metrics.headerTitleFontSize,
                                      fontWeight: FontWeight.w500,
                                      color: playerTokens.sheetPrimaryText,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: _closeControlPanel,
                                  iconSize: metrics.headerTrailingIconSize,
                                  constraints: BoxConstraints(
                                    minWidth: metrics.headerIconButtonSize,
                                    minHeight: metrics.headerIconButtonSize,
                                  ),
                                  padding: EdgeInsets.zero,
                                  icon: const Icon(
                                    Icons.expand_more_rounded,
                                    color: Color(0xFF8A8A8A),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: _buildDevicePanelButton(
                              label: actionLabel,
                              enabled: actionEnabled,
                              metrics: metrics,
                              playerTokens: playerTokens,
                              appearanceMode: appearanceMode,
                              onTap:
                                  actionEnabled
                                      ? () {
                                        if (isDeviceConnected) {
                                          _openControlPanel();
                                          return;
                                        }
                                        context.pushNamed(
                                          RouteNames.controller,
                                        );
                                      }
                                      : null,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (showExpanded)
                  Flexible(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        metrics.outerHorizontalPadding,
                        8,
                        metrics.outerHorizontalPadding,
                        12,
                      ),
                      child: _buildControlPanelContent(
                        playerTokens,
                        signalMode,
                        metrics,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildDevicePanelButton({
    required String label,
    required bool enabled,
    required _DevicePanelMetrics metrics,
    required PlayerAppearanceTokens playerTokens,
    required AppAppearanceMode appearanceMode,
    required VoidCallback? onTap,
  }) {
    final contentColor =
        enabled ? const Color(0xFF6A53A7) : const Color(0xFF9E9E9E);
    final buttonShadow = [
      BoxShadow(
        color: const Color(
          0xFFB8AEDA,
        ).withValues(alpha: enabled ? 0.18 : 0.05),
        blurRadius: 18,
        offset: const Offset(0, 10),
      ),
    ];
    final enabledDecoration =
        appearanceMode.isDark
            ? BoxDecoration(
              borderRadius: BorderRadius.circular(35),
              color: playerTokens.deviceConnectButtonBackground,
              boxShadow: buttonShadow,
            )
            : BoxDecoration(
              borderRadius: BorderRadius.circular(35),
              gradient: const LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [//播放器页面底部连接设备按钮背景
                  Color(0xFFEBE4FF),
                  Color(0xFFFAF9FF),
                  Color(0xFFFFFFFF),
                ],
                stops: [0.0, 0.53, 0.98],
              ),
              boxShadow: buttonShadow,
            );

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: metrics.actionButtonHeight,
        padding: EdgeInsets.symmetric(
          horizontal: metrics.buttonHorizontalPadding,
        ),
        decoration:
            enabled
                ? enabledDecoration
                : BoxDecoration(
                  borderRadius: BorderRadius.circular(35),
                  gradient: const LinearGradient(
                    colors: [Color(0xFFE3E3E3), Color(0xFFD8D8D8)],
                  ),
                  boxShadow: buttonShadow,
                ),
        child: Row(
          children: [
            SizedBox(
              width: metrics.buttonSideSlotWidth,
              child: Align(
                alignment: Alignment.centerLeft,
                child: AppIcons.asset(
                  AppIcons.linkBroken,
                  width: metrics.actionButtonIconSize,
                  height: metrics.actionButtonIconSize,
                ),
              ),
            ),
            SizedBox(width: metrics.buttonCenterGap),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: metrics.actionButtonFontSize,
                  fontWeight: FontWeight.w500,
                  color: contentColor,
                ),
              ),
            ),
            SizedBox(width: metrics.buttonCenterGap),
            SizedBox(
              width: metrics.buttonSideSlotWidth,
              child: Align(
                alignment: Alignment.centerRight,
                child: AppIcons.asset(
                  AppIcons.tripleArrowRight,
                  width: metrics.actionButtonIconSize,
                  height: metrics.actionButtonIconSize,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlPanelContent(
    PlayerAppearanceTokens playerTokens,
    SignalMode signalMode,
    _DevicePanelMetrics metrics,
  ) {
    final isResonanceMode = signalMode == SignalMode.resonance;
    final isPresetMode = signalMode == SignalMode.preset;
    final controllerState = ref.watch(controllerStateNotifierProvider);
    final resonanceIntensity = ref.watch(resonanceIntensityNotifierProvider);
    final swingName = controllerState.selectedSwingWaveform?.name ?? '预设名1';
    final vibrationName =
        controllerState.selectedVibrationWaveform?.name ?? '预设名1';

    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      child: Column(
        children: [
          // — 同步共鸣 card —
          if (isResonanceMode)
            Container(
              decoration: BoxDecoration(
                color: playerTokens.devicePanelCardBackground,
                borderRadius: BorderRadius.circular(18),
              ),
              padding: EdgeInsets.fromLTRB(
                metrics.cardHorizontalPadding,
                metrics.cardTopPadding,
                metrics.cardHorizontalPadding,
                metrics.cardBottomPadding,
              ),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '同步共鸣',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: metrics.cardTitleFontSize,
                        fontWeight: FontWeight.w500,
                        color: playerTokens.sheetPrimaryText,
                      ),
                    ),
                  ),
                  SizedBox(height: metrics.cardHeaderGap),
                  _buildPresetSection(
                    title: '摇摆',
                    svgPath: AppIcons.swing,
                    metrics: metrics,
                    playerTokens: playerTokens,
                    value:
                        _strengthIndexFromValue(
                          resonanceIntensity.swing,
                        ).toDouble(),
                    enabled: true,
                    onChanged: (value) {
                      ref
                          .read(resonanceIntensityNotifierProvider.notifier)
                          .setSwingIntensity(_strengthValues[value.round()]);
                    },
                  ),
                  SizedBox(height: metrics.sectionGap),
                  _buildPresetSection(
                    title: '震动',
                    svgPath: AppIcons.vibration,
                    metrics: metrics,
                    playerTokens: playerTokens,
                    value:
                        _strengthIndexFromValue(
                          resonanceIntensity.vibration,
                        ).toDouble(),
                    enabled: true,
                    onChanged: (value) {
                      ref
                          .read(resonanceIntensityNotifierProvider.notifier)
                          .setVibrationIntensity(
                            _strengthValues[value.round()],
                          );
                    },
                  ),
                ],
              ),
            )
          else
            _buildModeCard(
              label: '同步共鸣',
              metrics: metrics,
              onTap: () async {
                await ref
                    .read(signalModeNotifierProvider.notifier)
                    .setMode(SignalMode.resonance);
                ref
                    .read(bleSignalArbitratorProvider)
                    .releaseSource(SignalSource.preset);
              },
              playerTokens: playerTokens,
            ),
          const SizedBox(height: 8),
          // — 使用预设 card —
          if (isPresetMode)
            Container(
              decoration: BoxDecoration(
                color: playerTokens.devicePanelCardBackground,
                borderRadius: BorderRadius.circular(18),
              ),
              padding: EdgeInsets.fromLTRB(
                metrics.cardHorizontalPadding,
                metrics.cardTopPadding,
                metrics.cardHorizontalPadding,
                metrics.cardBottomPadding,
              ),
              child: Column(
                children: [
                  _buildPresetSectionWithName(
                    presetName: swingName,
                    title: '摇摆',
                    svgPath: AppIcons.swing,
                    metrics: metrics,
                    playerTokens: playerTokens,
                    value:
                        _strengthIndexFromValue(
                          controllerState.swingIntensity,
                        ).toDouble(),
                    onChanged: (value) {
                      ref
                          .read(controllerStateNotifierProvider.notifier)
                          .setSwingIntensity(_strengthValues[value.round()]);
                      _sendPresetSignal();
                    },
                    onSettingsTap: _showPresetSelection,
                  ),
                  SizedBox(height: metrics.sectionGap),
                  _buildPresetSectionWithName(
                    presetName: vibrationName,
                    title: '震动',
                    svgPath: AppIcons.vibration,
                    metrics: metrics,
                    playerTokens: playerTokens,
                    value:
                        _strengthIndexFromValue(
                          controllerState.vibrationIntensity,
                        ).toDouble(),
                    onChanged: (value) {
                      ref
                          .read(controllerStateNotifierProvider.notifier)
                          .setVibrationIntensity(
                            _strengthValues[value.round()],
                          );
                      _sendPresetSignal();
                    },
                    onSettingsTap: _showPresetSelection,
                  ),
                ],
              ),
            )
          else
            _buildModeCard(
              label: '使用预设',
              metrics: metrics,
              onTap: _activateOrPickPreset,
              playerTokens: playerTokens,
            ),
        ],
      ),
    );
  }

  Widget _buildModeCard({
    required String label,
    required _DevicePanelMetrics metrics,
    required VoidCallback onTap,
    required PlayerAppearanceTokens playerTokens,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: metrics.modeCardHeight,
        padding: EdgeInsets.symmetric(
          horizontal: metrics.cardHorizontalPadding,
        ),
        decoration: BoxDecoration(
          color: playerTokens.devicePanelCardBackground,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: metrics.modeCardFontSize, color: playerTokens.sheetPrimaryText),
          ),
        ),
      ),
    );
  }

  Widget _buildPresetSectionWithName({
    required String presetName,
    required String title,
    required String svgPath,
    required _DevicePanelMetrics metrics,
    required PlayerAppearanceTokens playerTokens,
    required double value,
    required ValueChanged<double> onChanged,
    required VoidCallback onSettingsTap,
  }) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                presetName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: metrics.presetNameFontSize,
                  fontWeight: FontWeight.w500,
                  color: playerTokens.sheetPrimaryText,
                ),
              ),
            ),
            SizedBox(width: metrics.presetHeaderGap),
            GestureDetector(
              onTap: onSettingsTap,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: EdgeInsets.all(metrics.presetSwitchPadding),
                child: AppIcons.asset(
                  AppIcons.switchPreset,
                  width: metrics.presetSwitchIconSize,
                  height: metrics.presetSwitchIconSize,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: metrics.presetHeaderBottomGap),
        _buildPresetSection(
          title: title,
          svgPath: svgPath,
          metrics: metrics,
          playerTokens: playerTokens,
          value: value,
          enabled: true,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildPresetSection({
    required String title,
    required String svgPath,
    required _DevicePanelMetrics metrics,
    required PlayerAppearanceTokens playerTokens,
    required double value,
    required bool enabled,
    required ValueChanged<double> onChanged,
  }) {
    return IgnorePointer(
      ignoring: !enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.38,
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: metrics.sectionIconContainerSize,
                  height: metrics.sectionIconContainerSize,
                  decoration: const BoxDecoration(// 底部同步共鸣图标标志背景色
                    color: Color(0xFF6A53A7),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: AppIcons.icon(
                      svgPath,
                      size: metrics.sectionIconSize,
                      color: Colors.white,
                    ),
                  ),
                ),
                SizedBox(width: metrics.sectionTitleGap),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: metrics.sectionTitleFontSize,
                    color: const Color(0xFF797979),
                  ),
                ),
              ],
            ),
            SizedBox(height: metrics.sectionControlsGap),
            _buildStrengthControl(
              playerTokens: playerTokens,
              value: value,
              metrics: metrics,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStrengthControl({
    required PlayerAppearanceTokens playerTokens,
    required double value,
    required _DevicePanelMetrics metrics,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      children: [
        SliderTheme(
          data: SliderThemeData(
            trackHeight: metrics.sliderTrackHeight,
            activeTrackColor: playerTokens.sliderActiveTrackColor,
            inactiveTrackColor: playerTokens.sliderInactiveTrackColor,
            thumbColor: Colors.white,
            overlayShape: SliderComponentShape.noOverlay,
          ),
          child: ScalingSlider(
            value: value.clamp(0, 3),
            min: 0,
            max: 3,
            divisions: 3,
            onChanged: onChanged,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '关',
                style: TextStyle(
                  fontSize: metrics.strengthLabelFontSize,
                  color: const Color(0xFF797979),
                ),
              ),
              Text(
                '弱',
                style: TextStyle(
                  fontSize: metrics.strengthLabelFontSize,
                  color: const Color(0xFF797979),
                ),
              ),
              Text(
                '中',
                style: TextStyle(
                  fontSize: metrics.strengthLabelFontSize,
                  color: const Color(0xFF797979),
                ),
              ),
              Text(
                '强',
                style: TextStyle(
                  fontSize: metrics.strengthLabelFontSize,
                  color: const Color(0xFF797979),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _openControlPanel() {
    final signalMode = ref.read(signalModeNotifierProvider);
    if (signalMode == SignalMode.off) {
      // 如果控制器已在运行预设波形，切换到预设模式以保持 UI 与实际状态一致；
      // 否则不自动激活任何模式，由用户手动选择。
      final waveformPlayer = ref.read(waveformPlayerServiceProvider);
      if (waveformPlayer.isPlaying) {
        ref
            .read(signalModeNotifierProvider.notifier)
            .setMode(SignalMode.preset);
      }
    }
    _snapDevicePanel(
      _DevicePanelSnap.expanded,
      bottomInset: MediaQuery.of(context).padding.bottom,
    );
  }

  void _closeControlPanel() {
    _snapDevicePanel(
      _DevicePanelSnap.preview,
      bottomInset: MediaQuery.of(context).padding.bottom,
    );
  }

  double _collapsedPanelHeight(double bottomInset) => 78 + bottomInset;

  double _previewPanelHeight(double bottomInset) => 90 + bottomInset;

  double _expandedPanelHeight(double bottomInset) =>
      math.min(MediaQuery.of(context).size.height * 0.52, 445).toDouble() +
      bottomInset;

  double _resolvedDevicePanelHeight({
    required double collapsedPanelHeight,
    required double previewPanelHeight,
    required double expandedPanelHeight,
  }) {
    // 首次进入播放器时，底部控制栏应该停在预览档位，而不是更贴底的 collapsed。
    final current = _devicePanelHeight ?? previewPanelHeight;
    return current.clamp(collapsedPanelHeight, expandedPanelHeight).toDouble();
  }

  double _devicePanelProgress({
    required double panelHeight,
    required double collapsedHeight,
    required double expandedHeight,
  }) {
    if (expandedHeight <= collapsedHeight) return 0;
    return ((panelHeight - collapsedHeight) /
            (expandedHeight - collapsedHeight))
        .clamp(0.0, 1.0);
  }

  void _snapDevicePanel(_DevicePanelSnap snap, {required double bottomInset}) {
    final target = switch (snap) {
      _DevicePanelSnap.collapsed => _collapsedPanelHeight(bottomInset),
      _DevicePanelSnap.preview => _previewPanelHeight(bottomInset),
      _DevicePanelSnap.expanded => _expandedPanelHeight(bottomInset),
    };

    if (snap == _DevicePanelSnap.expanded) {
      final signalMode = ref.read(signalModeNotifierProvider);
      if (signalMode == SignalMode.off) {
        ref
            .read(signalModeNotifierProvider.notifier)
            .setMode(SignalMode.resonance);
      }
    }

    setState(() {
      _isDraggingDevicePanel = false;
      _devicePanelHeight = target;
    });
  }

  void _handleDevicePanelDragUpdate(
    DragUpdateDetails details, {
    required double bottomInset,
  }) {
    final minHeight = _collapsedPanelHeight(bottomInset);
    final maxHeight = _expandedPanelHeight(bottomInset);
    final current = _resolvedDevicePanelHeight(
      collapsedPanelHeight: minHeight,
      previewPanelHeight: _previewPanelHeight(bottomInset),
      expandedPanelHeight: maxHeight,
    );

    setState(() {
      _isDraggingDevicePanel = true;
      _devicePanelHeight = (current - details.delta.dy).clamp(
        minHeight,
        maxHeight,
      );
    });
  }

  void _handleDevicePanelDragEnd(
    DragEndDetails details, {
    required double bottomInset,
  }) {
    final collapsedHeight = _collapsedPanelHeight(bottomInset);
    final previewHeight = _previewPanelHeight(bottomInset);
    final expandedHeight = _expandedPanelHeight(bottomInset);
    final current = _resolvedDevicePanelHeight(
      collapsedPanelHeight: collapsedHeight,
      previewPanelHeight: previewHeight,
      expandedPanelHeight: expandedHeight,
    );
    final velocity = details.primaryVelocity ?? 0;

    if (velocity <= -650) {
      if (current < previewHeight - 8) {
        _snapDevicePanel(_DevicePanelSnap.preview, bottomInset: bottomInset);
      } else {
        _snapDevicePanel(_DevicePanelSnap.expanded, bottomInset: bottomInset);
      }
      return;
    }

    if (velocity >= 650) {
      if (current > previewHeight + 32) {
        _snapDevicePanel(_DevicePanelSnap.preview, bottomInset: bottomInset);
      } else {
        _snapDevicePanel(_DevicePanelSnap.collapsed, bottomInset: bottomInset);
      }
      return;
    }

    final candidates = <_DevicePanelSnap, double>{
      _DevicePanelSnap.collapsed: collapsedHeight,
      _DevicePanelSnap.preview: previewHeight,
      _DevicePanelSnap.expanded: expandedHeight,
    };

    final nearest = candidates.entries.reduce(
      (best, candidate) =>
          (candidate.value - current).abs() < (best.value - current).abs()
              ? candidate
              : best,
    );
    _snapDevicePanel(nearest.key, bottomInset: bottomInset);
  }

  void _sendPresetSignal() {
    final mode = ref.read(signalModeNotifierProvider);
    final arbitrator = ref.read(bleSignalArbitratorProvider);
    if (mode != SignalMode.preset) {
      arbitrator.releaseSource(SignalSource.preset);
      return;
    }

    final state = ref.read(controllerStateNotifierProvider);
    final swing = _strengthIndexFromValue(state.swingIntensity);
    final vibration = _strengthIndexFromValue(state.vibrationIntensity);
    if (swing <= 0 && vibration <= 0) {
      arbitrator.releaseSource(SignalSource.preset);
      return;
    }

    arbitrator.submitSignal(
      BleSignal(
        swing: swing,
        vibration: vibration,
        source: SignalSource.preset,
      ),
    );
  }

  Future<void> _syncPresetsFromRemote() async {
    final apiClient = ref.read(apiClientProvider);
    final repository = ref.read(controllerRepositoryProvider);

    Future<void> syncChannel({
      required WaveformChannel channel,
      required String endpoint,
    }) async {
      var synced = false;
      try {
        final response = await apiClient.get(endpoint);
        synced = await repository.syncChannelConfigFromRemoteResponse(
          channel,
          response,
        );
      } catch (e) {
        AppLogger().debug(
          '[PresetSync] ${channel.name} remote fetch failed: $e',
        );
      }
      if (!synced) {
        await repository.ensureLocalChannelConfig(channel);
      }
    }

    await Future.wait([
      syncChannel(
        channel: WaveformChannel.swing,
        endpoint: ApiEndpoints.querySwing,
      ),
      syncChannel(
        channel: WaveformChannel.vibration,
        endpoint: ApiEndpoints.queryVibration,
      ),
    ]);

    if (!mounted) return;
    ref.invalidate(waveformsProvider);
    ref.invalidate(favoriteSlotsProvider);
  }

  void _activateOrPickPreset() {
    final state = ref.read(controllerStateNotifierProvider);
    if (state.selectedSwingWaveform != null &&
        state.selectedVibrationWaveform != null) {
      // Already have selections — activate preset mode directly.
      ref.read(signalModeNotifierProvider.notifier).setMode(SignalMode.preset);
      _sendPresetSignal();
    } else {
      // No prior selection — let user pick.
      _showPresetSelection();
    }
  }

  void _showPresetSelection() {
    final controllerNotifier = ref.read(
      controllerStateNotifierProvider.notifier,
    );
    final currentState = ref.read(controllerStateNotifierProvider);

    Waveform? selectedSwing = currentState.selectedSwingWaveform;
    Waveform? selectedVibration = currentState.selectedVibrationWaveform;

    // Trigger remote sync; the sheet will rebuild when data arrives.
    unawaited(_syncPresetsFromRemote());

    // Will hold the setSheetState callback so the subscription can trigger rebuilds.
    void Function(void Function())? sheetSetState;

    // Listen for provider refreshes outside of StatefulBuilder.build().
    final sub = ref.listenManual(waveformsProvider, (_, __) {
      sheetSetState?.call(() {});
    });
    final playerTokens = AppearanceTokenCatalog.player(
      ref.read(appAppearanceProvider),
    );

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: playerTokens.secondarySheetBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.55,
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            sheetSetState = setSheetState;

            // Re-read waveforms so the sheet updates after remote sync.
            final allWaveforms = ref.read(waveformsProvider).valueOrNull ?? [];
            final swingPresets =
                allWaveforms
                    .where((w) => w.channel == WaveformChannel.swing)
                    .toList();
            final vibrationPresets =
                allWaveforms
                    .where((w) => w.channel == WaveformChannel.vibration)
                    .toList();

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 6,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDBD4EE),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        '使用预设',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: playerTokens.sheetPrimaryText,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          if (selectedSwing != null) {
                            controllerNotifier.selectSwingWaveform(
                              selectedSwing!,
                            );
                          }
                          if (selectedVibration != null) {
                            controllerNotifier.selectVibrationWaveform(
                              selectedVibration!,
                            );
                          }
                          ref
                              .read(signalModeNotifierProvider.notifier)
                              .setMode(SignalMode.preset);
                          _sendPresetSignal();
                        },
                        child: const Text(
                          '完成',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF6A53A7),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.zero,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: Text(
                            '摇摆预设',
                            style: TextStyle(
                              fontSize: 14,
                              color: Color(0xFF797979),
                            ),
                          ),
                        ),
                        ...swingPresets.map((w) {
                          final isSelected = selectedSwing?.id == w.id;
                          return _PresetRow(
                            name: w.name,
                            isSelected: isSelected,
                            playerTokens: AppearanceTokenCatalog.player(
                              ref.read(appAppearanceProvider),
                            ),
                            onTap: () => setSheetState(() => selectedSwing = w),
                          );
                        }),
                        const SizedBox(height: 16),
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: Text(
                            '震动预设',
                            style: TextStyle(
                              fontSize: 14,
                              color: Color(0xFF797979),
                            ),
                          ),
                        ),
                        ...vibrationPresets.map((w) {
                          final isSelected = selectedVibration?.id == w.id;
                          return _PresetRow(
                            name: w.name,
                            isSelected: isSelected,
                            playerTokens: AppearanceTokenCatalog.player(
                              ref.read(appAppearanceProvider),
                            ),
                            onTap:
                                () =>
                                    setSheetState(() => selectedVibration = w),
                          );
                        }),
                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      sheetSetState = null;
      sub.close();
    });
  }

  Future<void> _showSubtitleOptions() async {
    if (!mounted) return;
    final playerTokens = AppearanceTokenCatalog.player(
      ref.read(appAppearanceProvider),
    );
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: playerTokens.secondarySheetBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return Consumer(
          builder: (context, sheetRef, _) {
            final tokens = AppearanceTokenCatalog.player(
              sheetRef.watch(appAppearanceProvider),
            );
            final followEnabled = sheetRef.watch(subtitleFollowEnabledProvider);
            final translationEnabled = sheetRef.watch(
              subtitleTranslationEnabledProvider,
            );
            final language = sheetRef.watch(
              subtitleTranslationLanguageProvider,
            );
            final currentEntry =
                sheetRef.watch(playerStateNotifierProvider).currentEntry;
            final primaryTextStyle = TextStyle(color: tokens.sheetPrimaryText);

            return SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 5,
                      decoration: BoxDecoration(
                        color: const Color(0xFFD8D8D8),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      title: Text('字幕跟随', style: primaryTextStyle),
                      subtitle: Text(
                        '滚动歌词后 3 秒自动恢复跟随',
                        style: primaryTextStyle,
                      ),
                      value: followEnabled,
                      activeThumbColor: AppColors.primary,
                      onChanged: (value) {
                        sheetRef
                            .read(subtitleFollowEnabledProvider.notifier)
                            .state = value;
                        if (value) {
                          sheetRef
                              .read(followModeNotifierProvider.notifier)
                              .enable();
                        }
                      },
                    ),
                    SwitchListTile(
                      title: Text('翻译字幕', style: primaryTextStyle),
                      subtitle: Text('支持中日互译', style: primaryTextStyle),
                      value: translationEnabled,
                      activeThumbColor: AppColors.primary,
                      onChanged:
                          (value) =>
                              _setSubtitleTranslationEnabled(sheetRef, value),
                    ),
                    if (translationEnabled) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(
                            '翻译语言',
                            style: primaryTextStyle.copyWith(fontSize: 15),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              alignment: WrapAlignment.end,
                              children: [
                                for (final option
                                    in SubtitleTranslationLanguage.values)
                                  ChoiceChip(
                                    label: Text(option.label),
                                    selected: language == option,
                                    onSelected: (_) {
                                      sheetRef
                                          .read(
                                            subtitleTranslationLanguageProvider
                                                .notifier,
                                          )
                                          .state = option;
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (currentEntry != null) ...[
                      const SizedBox(height: 10),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: AppIcons.icon(
                          AppIcons.importIcon,
                          size: 24,
                          color: tokens.sheetPrimaryText,
                        ),
                        title: Text('导入字幕/台本', style: primaryTextStyle),
                        subtitle: Text(
                          '会覆盖当前条目的字幕或台本',
                          style: primaryTextStyle,
                        ),
                        onTap: () {
                          Navigator.of(context).pop();
                          SubtitleCoverImportSheet.show(
                            this.context,
                            entry: currentEntry,
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showPlaylist() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PlaylistScreen(),
    );
  }

  /// 播放模式按钮入口:由下向上弹出 PlaySettingDialog
  /// (播放模式 + 定时关闭),取代原先的就地循环切换。
  void _showPlaySettingDialog() {
    PlaySettingDialog.show(context);
  }

  void _showAnalysisDialog() {
    if (_analysisDialogShowing || !mounted) return;
    _analysisDialogShowing = true;
    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black26,
      builder:
          (_) => Center(
            child: Container(
              width: 200,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: Color(0xFF6A53A7),
                    ),
                  ),
                  SizedBox(height: 16),
                  Text(
                    '正在解析音频...',
                    style: TextStyle(
                      fontSize: 14,
                      color: Color(0xFF49454F),
                      decoration: TextDecoration.none,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          ),
    ).then((_) {
      _analysisDialogShowing = false;
    });
  }

  void _dismissAnalysisDialog() {
    if (!_analysisDialogShowing || !mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
  }
}

class _SmallIconButton extends StatelessWidget {
  const _SmallIconButton({this.icon, required this.onTap});

  final IconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          border: Border.all(
            color: const Color(0xFF797979).withValues(alpha: 0.7),
            width: 1.5,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Center(
          child: Icon(
            icon,
            size: 16,
            color: const Color(0xFF797979).withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}

class _DevicePanelMetrics {
  const _DevicePanelMetrics({
    required this.outerHorizontalPadding,
    required this.headerTopGap,
    required this.headerTitleFontSize,
    required this.headerTrailingIconSize,
    required this.headerIconButtonSize,
    required this.actionButtonHeight,
    required this.buttonHorizontalPadding,
    required this.buttonSideSlotWidth,
    required this.buttonCenterGap,
    required this.actionButtonFontSize,
    required this.actionButtonIconSize,
    required this.cardHorizontalPadding,
    required this.cardTopPadding,
    required this.cardBottomPadding,
    required this.cardHeaderGap,
    required this.cardTitleFontSize,
    required this.modeCardHeight,
    required this.modeCardFontSize,
    required this.sectionGap,
    required this.presetNameFontSize,
    required this.presetHeaderGap,
    required this.presetSwitchPadding,
    required this.presetSwitchIconSize,
    required this.presetHeaderBottomGap,
    required this.sectionIconContainerSize,
    required this.sectionIconSize,
    required this.sectionTitleGap,
    required this.sectionTitleFontSize,
    required this.sectionControlsGap,
    required this.sliderTrackHeight,
    required this.strengthLabelFontSize,
  });

  final double outerHorizontalPadding;
  final double headerTopGap;
  final double headerTitleFontSize;
  final double headerTrailingIconSize;
  final double headerIconButtonSize;
  final double actionButtonHeight;
  final double buttonHorizontalPadding;
  final double buttonSideSlotWidth;
  final double buttonCenterGap;
  final double actionButtonFontSize;
  final double actionButtonIconSize;
  final double cardHorizontalPadding;
  final double cardTopPadding;
  final double cardBottomPadding;
  final double cardHeaderGap;
  final double cardTitleFontSize;
  final double modeCardHeight;
  final double modeCardFontSize;
  final double sectionGap;
  final double presetNameFontSize;
  final double presetHeaderGap;
  final double presetSwitchPadding;
  final double presetSwitchIconSize;
  final double presetHeaderBottomGap;
  final double sectionIconContainerSize;
  final double sectionIconSize;
  final double sectionTitleGap;
  final double sectionTitleFontSize;
  final double sectionControlsGap;
  final double sliderTrackHeight;
  final double strengthLabelFontSize;

  factory _DevicePanelMetrics.fromWidth(double width) {
    if (width <= 360) {
      return const _DevicePanelMetrics(
        outerHorizontalPadding: 16,
        headerTopGap: 12,
        headerTitleFontSize: 15,
        headerTrailingIconSize: 24,
        headerIconButtonSize: 36,
        actionButtonHeight: 50,
        buttonHorizontalPadding: 14,
        buttonSideSlotWidth: 24,
        buttonCenterGap: 6,
        actionButtonFontSize: 15,
        actionButtonIconSize: 22,
        cardHorizontalPadding: 20,
        cardTopPadding: 14,
        cardBottomPadding: 16,
        cardHeaderGap: 12,
        cardTitleFontSize: 15,
        modeCardHeight: 50,
        modeCardFontSize: 15,
        sectionGap: 18,
        presetNameFontSize: 14,
        presetHeaderGap: 6,
        presetSwitchPadding: 2,
        presetSwitchIconSize: 22,
        presetHeaderBottomGap: 10,
        sectionIconContainerSize: 28,
        sectionIconSize: 16,
        sectionTitleGap: 7,
        sectionTitleFontSize: 15,
        sectionControlsGap: 10,
        sliderTrackHeight: 7,
        strengthLabelFontSize: 11,
      );
    }

    if (width <= 390) {
      return const _DevicePanelMetrics(
        outerHorizontalPadding: 18,
        headerTopGap: 13,
        headerTitleFontSize: 15.5,
        headerTrailingIconSize: 25,
        headerIconButtonSize: 38,
        actionButtonHeight: 51,
        buttonHorizontalPadding: 15,
        buttonSideSlotWidth: 26,
        buttonCenterGap: 7,
        actionButtonFontSize: 15.5,
        actionButtonIconSize: 23,
        cardHorizontalPadding: 22,
        cardTopPadding: 15,
        cardBottomPadding: 17,
        cardHeaderGap: 13,
        cardTitleFontSize: 15.5,
        modeCardHeight: 51,
        modeCardFontSize: 15.5,
        sectionGap: 19,
        presetNameFontSize: 15,
        presetHeaderGap: 7,
        presetSwitchPadding: 3,
        presetSwitchIconSize: 23,
        presetHeaderBottomGap: 11,
        sectionIconContainerSize: 29,
        sectionIconSize: 17,
        sectionTitleGap: 8,
        sectionTitleFontSize: 15.5,
        sectionControlsGap: 11,
        sliderTrackHeight: 7.5,
        strengthLabelFontSize: 11.5,
      );
    }

    return const _DevicePanelMetrics(
      outerHorizontalPadding: 20,
      headerTopGap: 14,
      headerTitleFontSize: 16,
      headerTrailingIconSize: 26,
      headerIconButtonSize: 40,
      actionButtonHeight: 52,
      buttonHorizontalPadding: 16,
      buttonSideSlotWidth: 28,
      buttonCenterGap: 8,
      actionButtonFontSize: 16,
      actionButtonIconSize: 24,
      cardHorizontalPadding: 26,
      cardTopPadding: 16,
      cardBottomPadding: 18,
      cardHeaderGap: 14,
      cardTitleFontSize: 16,
      modeCardHeight: 52,
      modeCardFontSize: 16,
      sectionGap: 20,
      presetNameFontSize: 16,
      presetHeaderGap: 8,
      presetSwitchPadding: 4,
      presetSwitchIconSize: 24,
      presetHeaderBottomGap: 12,
      sectionIconContainerSize: 30,
      sectionIconSize: 18,
      sectionTitleGap: 8,
      sectionTitleFontSize: 16,
      sectionControlsGap: 12,
      sliderTrackHeight: 8,
      strengthLabelFontSize: 12,
    );
  }
}

enum _DevicePanelSnap { collapsed, preview, expanded }

class _PresetRow extends StatelessWidget {
  const _PresetRow({
    required this.name,
    required this.isSelected,
    required this.playerTokens,
    required this.onTap,
  });

  final String name;
  final bool isSelected;
  final PlayerAppearanceTokens playerTokens;
  final VoidCallback onTap;

  static const _selectedIcon =
      'assets/figma/import/icon_import_cover_select.png';
  static const _unselectedIcon =
      'assets/figma/import/icon_import_cover_select_no.png';

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFEDE6F8) : playerTokens.sheetOptionCardBackground,
          borderRadius: BorderRadius.circular(12),
          // border:
          //     isSelected
          //         ? Border.all(color: const Color(0xFF6A53A7), width: 1.5)
          //         : null,
        ),
        child: Row(// 调整选中icon放在左边，选中图片是import/icon_import_cover_select.png,未选中为import/icon_import_cover_select_no.png,
          children: [
            Image.asset(
              isSelected ? _selectedIcon : _unselectedIcon,
              width: 20,
              height: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                name,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                  color: playerTokens.presetRowTextColor,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
