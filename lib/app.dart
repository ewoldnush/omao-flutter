import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/network/session_heartbeat.dart';
import 'core/router/app_router.dart';
import 'core/startup/startup_artifact_cleanup.dart';
import 'core/theme/app_theme.dart';
import 'features/controller/presentation/widgets/controller_connection_notice_listener.dart';
import 'features/controller/application/providers/controller_providers.dart';
import 'features/profile/application/services/app_update_checker.dart';
import 'features/story/application/services/story_account_sync.dart';
import 'shared/widgets/bluetooth_disconnect_notice_listener.dart';

class OmaoApp extends ConsumerStatefulWidget {
  const OmaoApp({super.key});

  @override
  ConsumerState<OmaoApp> createState() => _OmaoAppState();
}

class _OmaoAppState extends ConsumerState<OmaoApp> {
  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    // Start session heartbeat — detects being kicked by another device.
    ref.watch(sessionHeartbeatProvider);
    ref.watch(startupArtifactCleanupProvider);
    ref.watch(storyAccountSyncProvider);
    ref.watch(appUpdateCheckerProvider);
    ref.watch(waveformConfigSyncLauncherProvider);

    return MediaQuery.withClampedTextScaling(
      minScaleFactor: 1.0,
      maxScaleFactor: 1.0,
      child: MaterialApp.router(
        title: 'OMAO',
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        routerConfig: router,
        debugShowCheckedModeBanner: false,
        builder:
            (context, child) => ControllerConnectionNoticeListener(
              child: BluetoothDisconnectNoticeListener(
                child: child ?? const SizedBox.shrink(),
              ),
            ),
      ),
    );
  }
}
