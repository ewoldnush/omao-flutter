import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'bridges/unity_device/unity_device_bridge.dart';
import 'bridges/unity_device/unity_communication_coordinator.dart';
import 'bridges/unity_device/unity_preparation_lifecycle.dart';
import 'bridges/unity_device/unity_host_visit_lifecycle.dart';
import 'core/network/session_heartbeat.dart';
import 'core/router/app_router.dart';
import 'core/startup/startup_artifact_cleanup.dart';
import 'core/theme/app_theme.dart';
import 'features/controller/presentation/widgets/controller_connection_notice_listener.dart';
import 'features/controller/application/providers/controller_providers.dart';
import 'features/controller/presentation/widgets/background_control_ui_host.dart';
import 'features/profile/application/services/app_update_checker.dart';
import 'features/profile/application/services/app_update_coordinator.dart';
import 'features/profile/application/services/app_update_download_service.dart';
import 'features/profile/presentation/widgets/force_update_gate.dart';
import 'features/story/application/services/story_account_sync.dart';
import 'features/story/application/services/story_unity_sync_coordinator.dart';
import 'features/story/application/providers/story_providers.dart';
import 'shared/widgets/bluetooth_disconnect_notice_listener.dart';

class OmaoApp extends ConsumerStatefulWidget {
  const OmaoApp({super.key});

  @override
  ConsumerState<OmaoApp> createState() => _OmaoAppState();
}

class _OmaoAppState extends ConsumerState<OmaoApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    AppUpdateDownloadService.instance.markInstallIncompleteOnResume();
    unawaited(
      ref.read(appUpdateCoordinatorProvider.notifier).refreshRequiredUpdate(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    // Start session heartbeat — detects being kicked by another device.
    ref.watch(sessionHeartbeatProvider);
    ref.watch(startupArtifactCleanupProvider);
    ref.watch(storyAccountSyncProvider);
    ref.watch(unityDeviceBridgeProvider);
    ref.watch(unityDeviceCleanupTrackerProvider);
    ref.watch(unityDeviceGrantLedgerProvider);
    ref.watch(unityDeviceCommunicationProvider);
    ref.watch(unityHostVisitLifecycleProvider);
    ref.watch(unityPreparationLifecycleProvider);
    // Unity ready/config signals are broadcast and non-replayable. Keep the
    // story bridge listener alive independently from the story route.
    ref.watch(storyUnitySyncCoordinatorProvider);
    // BLE control ownership must survive story route/data-service recreation.
    ref.watch(storyControlLeaseCoordinatorProvider);
    ref.watch(storyEntryCoordinatorProvider);
    ref.watch(storyDataBindingRegistryProvider);
    ref.watch(storyEntryBindingPublisherProvider);
    ref.watch(appUpdateCheckerProvider);
    ref.watch(waveformConfigSyncLauncherProvider);
    final updateUi = ref.watch(appUpdateCoordinatorProvider);

    return BackgroundControlUiHost(
      navigatorKey: rootNavigatorKey,
      child: MediaQuery.withClampedTextScaling(
        minScaleFactor: 1.0,
        maxScaleFactor: 1.0,
        child: MaterialApp.router(
          title: 'OMAO',
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          routerConfig: router,
          debugShowCheckedModeBanner: false,
          builder:
              (context, child) => Stack(
                children: [
                  ControllerConnectionNoticeListener(
                    child: BluetoothDisconnectNoticeListener(
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                  if (updateUi.requiredUpdate case final requiredUpdate?)
                    Positioned.fill(
                      child: ForceUpdateGate(record: requiredUpdate),
                    ),
                ],
              ),
        ),
      ),
    );
  }
}
