import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../device/application/connection/device_connection_orchestrator.dart';
import '../../../../core/theme/appearance/app_appearance_provider.dart';
import '../../../../core/theme/appearance/appearance_tokens.dart';
import '../../controller_assets.dart';

class ControllerDeviceConnectItem extends ConsumerWidget {
  const ControllerDeviceConnectItem({
    required this.device,
    required this.onConnect,
    this.isConnecting = false,
    super.key,
  });

  final DeviceDiscoveryCandidate device;
  final VoidCallback onConnect;
  final bool isConnecting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = AppearanceTokenCatalog.controller(
      ref.watch(appAppearanceProvider),
    );

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: tokens.deviceConnectItemBackground,
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 12,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: const BoxDecoration(
              color: ControllerAssets.deviceLogoBackground,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Image.asset(
              ControllerAssets.deviceLogo,
              width: 20,
              height: 20,
              fit: BoxFit.contain,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              device.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: tokens.deviceConnectItemTitle,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            button: true,
            label:
                isConnecting
                    ? '正在连接 ${device.displayName}'
                    : '连接 ${device.displayName}',
            identifier:
                'controller.connection.connect.${device.ref.discoverySessionId}.${device.ref.candidateId}',
            enabled: !isConnecting,
            onTap: isConnecting ? null : onConnect,
            child: ExcludeSemantics(
              child: GestureDetector(
                onTap: isConnecting ? null : onConnect,
                child: Container(
                  width: 72,
                  height: 28,
                  decoration: BoxDecoration(
                    color: tokens.deviceConnectItemConnectButtonBackground,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: Alignment.center,
                  child:
                      isConnecting
                          ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                ControllerAssets.accent,
                              ),
                            ),
                          )
                          : const Text(
                            '连接',
                            style: TextStyle(
                              color: ControllerAssets.accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
