import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../../../shared/widgets/omao_app_bar.dart';
import '../../../../shared/widgets/top_banner_toast.dart';
import '../../../../core/theme/appearance/app_appearance_mode.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_scope.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../application/providers/controller_connection_flow.dart';
import '../../controller_assets.dart';
import '../widgets/controller_device_connect_item.dart';
import '../widgets/controller_page_background.dart';
import '../../../../core/logging/app_logger.dart';

/// Complete first-connection page used only when the account has no product
/// connection history.
class FirstConnectionScreen extends ConsumerWidget {
  const FirstConnectionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearanceMode = ref.watch(appAppearanceProvider);
    final controllerTokens = AppearanceTokenCatalog.controller(appearanceMode);

    return AppearanceScope.controller(
      mode: appearanceMode,
      tokens: controllerTokens,
      child: Scaffold(
        extendBodyBehindAppBar: true,
        body: Stack(
          children: [
            const ControllerPageBackground(),
            SafeArea(
              child: Column(
                children: [
                  OmaoAppBar(
                    primary: false,
                    title: '控制',
                    backStyle: OmaoBackStyle.white,
                    foregroundColor: Colors.white,
                    titleTextStyle: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                    ),
                    onBack: () => _handleBackTap(context, ref),
                    semanticsIdentifier: 'controller.first-connection.back',
                  ),
                  const Expanded(child: ControllerConnectDevicePage()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleBackTap(BuildContext context, WidgetRef ref) async {
    final connectionFlow = ref.read(controllerConnectionFlowProvider);
    if (connectionFlow.isSearching ||
        connectionFlow.isAwaitingDeviceSelection) {
      await ref.read(controllerConnectionFlowProvider.notifier).stopScan();
    }
    if (context.mounted) Navigator.of(context).maybePop();
  }
}

/// Reusable controller content for scanning and connecting another device.
///
/// It intentionally excludes page chrome so it can become the final page of
/// [ControllerScreen]'s product pager without nesting a Scaffold or AppBar.
class ControllerConnectDevicePage extends ConsumerStatefulWidget {
  const ControllerConnectDevicePage({super.key});

  @override
  ConsumerState<ControllerConnectDevicePage> createState() =>
      _ControllerConnectDevicePageState();
}

class _ControllerConnectDevicePageState
    extends ConsumerState<ControllerConnectDevicePage>
    with SingleTickerProviderStateMixin {
  static const _noDeviceAsset = ControllerAssets.noDevice;
  static const _connectButtonAsset = ControllerAssets.connectButton;
  static const _shopAsset = ControllerAssets.shopEntry;
  static const _searchLoadingAsset = ControllerAssets.searchLoading;
  static const _searchLoadingDarkAsset = ControllerAssets.searchLoadingDark;
  static const _bluetoothLogoAsset = ControllerAssets.bluetoothLogo;
  static const _bodyTextColor = ControllerAssets.bodyText;
  static const _accentColor = ControllerAssets.accent;

  late final AnimationController _rotationController;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );

    ref.listenManual<ControllerConnectionFlowState>(
      controllerConnectionFlowProvider,
      (previous, next) {
        if (next.isSearching && !_rotationController.isAnimating) {
          unawaited(_rotationController.repeat());
        }

        if (!next.isSearching && _rotationController.isAnimating) {
          _rotationController.stop();
        }

        final errorMessage = next.errorMessage;
        if (errorMessage != null &&
            errorMessage != previous?.errorMessage &&
            mounted) {
          TopBannerToast.show(context, message: errorMessage);
          ref.read(controllerConnectionFlowProvider.notifier).clearError();
        }
      },
    );
  }

  @override
  void dispose() {
    _rotationController.dispose();
    super.dispose();
  }

  Future<void> _openBluetoothSettings() async {
    await openAppSettings();
  }

  void _handleConnectTap() {
    final notifier = ref.read(controllerConnectionFlowProvider.notifier);
    final connectionFlow = ref.read(controllerConnectionFlowProvider);
    if (connectionFlow.isConnecting) {
      return;
    }
    unawaited(notifier.startScan());
  }

  static final Uri _purchaseUri = Uri.parse('https://j.youzan.com/4NWWvH');
  Future<void> _handleShopTap() async {
    try {
      final launched = await launchUrl(
        _purchaseUri,
        mode: LaunchMode.externalApplication,
      );

      if (!launched && mounted) {
        TopBannerToast.show(context, message: '无法打开购买页面');
        AppLogger().warning(
          'FirstConnectionScreen: failed to open purchase url=$_purchaseUri',
        );
      }
    } catch (error, stackTrace) {
      if (mounted) {
        TopBannerToast.show(context, message: '打开购买页面失败');
      }
      AppLogger().error(
        'FirstConnectionScreen: open purchase url failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final connectionFlow = ref.watch(controllerConnectionFlowProvider);
    return Semantics(
      container: true,
      identifier: 'controller.content.connect-device',
      child: Column(
        children: [
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child:
                  connectionFlow.shouldKeepSearchContent
                      ? _buildSearchingContent(connectionFlow)
                      : _buildInitialContent(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: _buildShopEntry(),
          ),
        ],
      ),
    );
  }

  Widget _buildInitialContent() {
    return SingleChildScrollView(
      key: const ValueKey('initial-content'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(height: 44),
            Image.asset(_noDeviceAsset, width: 140, fit: BoxFit.contain),
            const SizedBox(height: 12),
            const Text(
              '暂无已配对设备，快快添加吧～',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _bodyTextColor,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 70),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '为了更好的体验产品，请确保您的设备您满足以下要求：',
                style: TextStyle(
                  color: _bodyTextColor,
                  fontSize: 12,
                  height: 1.2,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildRequirementList(),
            Semantics(
              button: true,
              label: '开始连接设备',
              identifier: 'controller.first-connection.start',
              onTap: _handleConnectTap,
              child: ExcludeSemantics(
                child: GestureDetector(
                  onTap: _handleConnectTap,
                  child: AspectRatio(
                    aspectRatio: 960 / 156,
                    child: Image.asset(_connectButtonAsset, fit: BoxFit.cover),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Widget _buildRequirementList() {
    const textStyle = TextStyle(
      color: _bodyTextColor,
      fontSize: 13,
      height: 1.6,
      fontWeight: FontWeight.w500,
    );

    return Align(
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('1. 请将手机靠近已开机的玩具，请勿遮挡信号；', style: textStyle),
          const SizedBox(height: 2),
          const Text('2. 确认玩具已开机，指示灯亮起；', style: textStyle),
          const SizedBox(height: 2),
          const Text('3. 让玩具尽量靠近手机，切勿遮挡；', style: textStyle),
          const SizedBox(height: 2),
          Wrap(
            children: [
              const Text('4. 请开启手机蓝牙和Wi-Fi开关，并授予蓝牙权限，', style: textStyle),
              Semantics(
                button: true,
                label: '打开系统蓝牙设置',
                identifier: 'controller.first-connection.bluetooth-settings',
                onTap: _openBluetoothSettings,
                child: ExcludeSemantics(
                  child: GestureDetector(
                    onTap: _openBluetoothSettings,
                    child: const Text(
                      '打开系统蓝牙设置>',
                      style: TextStyle(
                        color: _bodyTextColor,
                        fontSize: 13,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.underline,
                        decorationColor: _bodyTextColor,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSearchingContent(ControllerConnectionFlowState connectionFlow) {
    final isDarkMode = ref.watch(appAppearanceProvider).isDark;

    return Padding(
      key: const ValueKey('searching-content'),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          const SizedBox(height: 72),
          SizedBox(
            width: 170,
            height: 170,
            child: Stack(
              alignment: Alignment.center,
              children: [
                RotationTransition(
                  turns: _rotationController,
                  child: Image.asset(
                    isDarkMode ? _searchLoadingDarkAsset : _searchLoadingAsset,
                    width: 170,
                    height: 170,
                    fit: BoxFit.contain,
                  ),
                ),
                Image.asset(
                  _bluetoothLogoAsset,
                  height: 44,
                  fit: BoxFit.contain,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            '设备搜索中...',
            style: TextStyle(
              color: _accentColor,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            connectionFlow.isConnecting
                ? '请保持设备靠近手机并稍候'
                : connectionFlow.hasMultipleDevices
                ? '请选择要连接的设备'
                : '请将手机靠近设备并保持蓝牙打开',
            textAlign: TextAlign.center,
            style: const TextStyle(color: _bodyTextColor, fontSize: 13),
          ),
          const SizedBox(height: 22),
          if (connectionFlow.hasMultipleDevices)
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: ListView.separated(
                      itemCount: connectionFlow.devices.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final candidate = connectionFlow.devices[index];
                        final device = candidate.device;
                        return ControllerDeviceConnectItem(
                          device: device,
                          isConnecting:
                              connectionFlow.connectingDeviceId == device.id,
                          onConnect:
                              () => ref
                                  .read(
                                    controllerConnectionFlowProvider.notifier,
                                  )
                                  .connectCandidate(candidate),
                        );
                      },
                    ),
                  ),
                  if (connectionFlow.isSearching) ...[
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              _accentColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '发现更多设备...',
                          style: TextStyle(
                            color: _accentColor.withValues(alpha: 0.88),
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            )
          else
            const Spacer(),
        ],
      ),
    );
  }

  Widget _buildShopEntry() {
    return Semantics(
      button: true,
      label: '前往购买 OMAO',
      identifier: 'controller.first-connection.shop',
      onTap: _handleShopTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: _handleShopTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text.rich(
                TextSpan(
                  text: '还没拥有OMAO？',
                  style: TextStyle(
                    color: _accentColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                  children: [
                    TextSpan(
                      text: '前往购买',
                      style: TextStyle(
                        decoration: TextDecoration.underline,
                        decorationColor: _accentColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Image.asset(
                _shopAsset,
                width: 14,
                height: 14,
                fit: BoxFit.contain,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
