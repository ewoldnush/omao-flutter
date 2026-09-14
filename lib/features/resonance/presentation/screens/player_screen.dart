import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/error/omao_exception.dart';
import '../../../../core/storage/app_storage.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../../../core/theme/appearance/player_appearance_tokens.dart';
import '../../../../shared/widgets/marquee_text.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_dialog.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../application/providers/player_providers.dart';
import '../../application/providers/signal_providers.dart';
import '../../application/providers/subtitle_providers.dart';
import '../../domain/models/player_state.dart';
import '../../domain/models/subtitle.dart';
import '../widgets/play_setting_dialog.dart';
import '../widgets/player_bottom_device_panel.dart';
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
    final connectionState =
        ref.watch(connectionStateProvider).valueOrNull ??
        BleConnectionState.disconnected;
    final connectedDevice =
        ref.watch(bleConnectionManagerProvider).connectedDevice;
    final isDeviceConnected =
        connectionState == BleConnectionState.ready && connectedDevice != null;
    final showSubtitleStage = hasEntry && _displayMode == 1;
    final showScriptStage = hasEntry && _displayMode == 2;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final contentBottomPadding = PlayerBottomDevicePanel.contentBottomPadding(
      bottomInset,
    );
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
                    // Top bar — back button + title（与共鸣页顶栏间距一致）
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: SizedBox(
                        height: 40,
                        child: Stack(
                          children: [
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: OmaoBackButton(),
                            ),
                            if (_displayMode != 0)
                              // 左右各留 48（40 返回键 + 8 间距），标题区屏幕居中且不压住返回键
                              Positioned.fill(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 48,
                                  ),
                                  child: _buildStageTopMeta(
                                    title: currentEntry?.title ?? '无播放',
                                    artist:
                                        (currentEntry?.artist
                                                    ?.trim()
                                                    .isNotEmpty ??
                                                false)
                                            ? currentEntry!.artist!
                                            : 'Unknown Artist',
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
                        key: const ValueKey('player-main-stage'),
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragEnd:
                            hasEntry && _displayMode != 2
                                ? (details) {
                                  final velocity = details.primaryVelocity ?? 0;
                                  if (velocity < -300) {
                                    // Swipe left → next mode
                                    setState(
                                      () =>
                                          _displayMode = (_displayMode + 1) % 3,
                                    );
                                  } else if (velocity > 300) {
                                    // Swipe right → previous mode
                                    setState(
                                      () =>
                                          _displayMode = (_displayMode + 2) % 3,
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
                                  semanticLabel: '字幕选项',
                                  semanticsIdentifier:
                                      'resonance.player.subtitle-options',
                                  onTap: _showSubtitleOptions,
                                ),
                                const SizedBox(width: 12),
                                Semantics(
                                  button: true,
                                  label:
                                      translationEnabled ? '关闭字幕翻译' : '开启字幕翻译',
                                  selected: translationEnabled,
                                  identifier:
                                      'resonance.player.subtitle-translate',
                                  child: ExcludeSemantics(
                                    child: GestureDetector(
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
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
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
                                  semanticLabel: switch (_displayMode) {
                                    0 => '切换到字幕',
                                    1 => '切换到剧本',
                                    _ => '切换到封面',
                                  },
                                  semanticsIdentifier:
                                      'resonance.player.display-mode',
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
            PlayerBottomDevicePanel(
              playerTokens: playerTokens,
              appearanceMode: appearanceMode,
              hasEntry: hasEntry,
              isDeviceConnected: isDeviceConnected,
              deviceName: connectedDevice?.name,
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
                  errorBuilder:
                      (_, __, ___) => _buildVinylFallbackArtwork(
                        playerTokens: playerTokens,
                      ),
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
                  child: Image.asset(
                    // 暗色模式为disc_dark.png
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
            image: AssetImage(playerTokens.discAsset), // 暗色模式为disc_dark.png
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
        playerTokens.tonearmAsset, // 暗色模式为tonearm_dark.png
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

    final currentSubtitle =
        ref.read(currentSubtitleNotifierProvider).valueOrNull;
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

  Widget _buildStageTopMeta({required String title, required String artist}) {
    var titleStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w500,
      height: 1.0,
      // color: Colors.black,
      color:
          AppStorage.isDarkOpen
              ? Colors.white.withValues(alpha: 0.85)
              : Colors.black,
    );
    final artistStyle = TextStyle(
      fontSize: 11,
      height: 1.0,
      color: Colors.white.withValues(alpha: 0.9),
    );
    final titleSlotHeight = MarqueeText.compactLineHeightFor(titleStyle);
    final artistSlotHeight = MarqueeText.compactLineHeightFor(artistStyle);

    const fadeFraction = 0.15;

    return Align(
      alignment: Alignment.center,
      child: ShaderMask(
        shaderCallback: (bounds) {
          return const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
            stops: [0.0, 0.15, 0.85, 1.0],
          ).createShader(bounds);
        },
        blendMode: BlendMode.dstIn,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              height: titleSlotHeight,
              child: MarqueeText(
                text: title,
                textAlign: TextAlign.center,
                style: titleStyle,
                fadeInsetFraction: fadeFraction,
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: artistSlotHeight,
              child: MarqueeText(
                text: artist,
                textAlign: TextAlign.center,
                style: artistStyle,
                fadeInsetFraction: fadeFraction,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSongMeta({required String title, required String artist}) {
    var titleStyle = TextStyle(
      fontSize: 24,
      fontWeight: FontWeight.w500,
      color:
          AppStorage.isDarkOpen
              ? Colors.white.withValues(alpha: 0.65)
              : Colors.black,
    );
    const artistStyle = TextStyle(fontSize: 14, color: Color(0xFF787878));
    // 用含 CJK 字符的样本预测槽高，确保滚/不滚时布局高度一致。
    final titleSlotHeight = MarqueeText.lineHeightFor(context, titleStyle);
    final artistSlotHeight = MarqueeText.lineHeightFor(context, artistStyle);

    const fadeFraction = 0.15;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 64),
      child: ShaderMask(
        shaderCallback: (bounds) {
          return const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
            stops: [0.0, 0.15, 0.85, 1.0],
          ).createShader(bounds);
        },
        blendMode: BlendMode.dstIn,
        child: Column(
          children: [
            SizedBox(
              width: double.infinity,
              height: titleSlotHeight,
              child: MarqueeText(
                text: title,
                textAlign: TextAlign.center,
                style: titleStyle,
                fadeInsetFraction: fadeFraction,
              ),
            ),
            const SizedBox(height: 5),
            SizedBox(
              width: double.infinity,
              height: artistSlotHeight,
              child: MarqueeText(
                text: artist,
                textAlign: TextAlign.center,
                style: artistStyle,
                fadeInsetFraction: fadeFraction,
              ),
            ),
          ],
        ),
      ),
    );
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
                        title: Text('导入字幕/封面/台本', style: primaryTextStyle),
                        subtitle: Text(
                          '会覆盖当前条目的字幕、封面或台本',
                          style: primaryTextStyle,
                        ),
                        onTap: () {
                          Navigator.of(context).pop();
                          SubtitleCoverImportSheet.show(
                            this.context,
                            entry: currentEntry,
                            allowCoverImport: true,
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
          (_) => const OmaoDialogFrame(
            maxWidth: 200,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Column(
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
  const _SmallIconButton({
    this.icon,
    required this.onTap,
    required this.semanticLabel,
    this.semanticsIdentifier,
  });

  final IconData? icon;
  final VoidCallback onTap;
  final String semanticLabel;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      identifier: semanticsIdentifier,
      child: ExcludeSemantics(
        child: GestureDetector(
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
        ),
      ),
    );
  }
}
