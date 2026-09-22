import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/services/waveform_config_sync_coordinator.dart';

void main() {
  group('controller.config.sync-launcher', () {
    test('waits-for-current-user-storage', () async {
      final lifecycle = SessionLifecycle();
      var storageUserId = '';
      var starts = 0;
      final launcher = WaveformConfigSyncLauncher(
        lifecycle: lifecycle,
        isStorageReadyFor: (userId) => storageUserId == userId,
        startCoordinator: () async {
          starts += 1;
        },
      );
      addTearDown(() {
        launcher.dispose();
        lifecycle.dispose();
      });

      lifecycle.beginSession('user-1');
      expect(starts, 0);

      // This mirrors the storage listener's ready notification.
      storageUserId = 'user-1';
      launcher.startIfReady();
      await Future<void>.delayed(Duration.zero);
      expect(starts, 1);

      launcher.startIfReady();
      await Future<void>.delayed(Duration.zero);
      expect(starts, 1);
    });

    test('switches-user-after-storage-matches', () async {
      final lifecycle = SessionLifecycle();
      var storageUserId = '';
      final startedUsers = <String>[];
      final launcher = WaveformConfigSyncLauncher(
        lifecycle: lifecycle,
        isStorageReadyFor: (userId) => storageUserId == userId,
        startCoordinator: () async {
          startedUsers.add(lifecycle.activeLease!.userId);
        },
      );
      addTearDown(() {
        launcher.dispose();
        lifecycle.dispose();
      });

      storageUserId = 'user-1';
      lifecycle.beginSession('user-1');
      await Future<void>.delayed(Duration.zero);
      expect(startedUsers, ['user-1']);

      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      lifecycle.completeTermination(termination);
      storageUserId = 'user-1';
      lifecycle.beginSession('user-2');
      await Future<void>.delayed(Duration.zero);
      expect(startedUsers, ['user-1']);

      storageUserId = 'user-2';
      launcher.startIfReady();
      await Future<void>.delayed(Duration.zero);
      expect(startedUsers, ['user-1', 'user-2']);
    });

    test('retries-outbox-on-network-recovery', () async {
      final lifecycle = SessionLifecycle();
      final recovered = StreamController<void>();
      var storageUserId = 'user-1';
      var retries = 0;
      final launcher = WaveformConfigSyncLauncher(
        lifecycle: lifecycle,
        isStorageReadyFor: (userId) => storageUserId == userId,
        startCoordinator: () async {},
        retryPendingUploads: () async {
          retries += 1;
        },
        networkAvailable: recovered.stream,
      );
      addTearDown(() async {
        launcher.dispose();
        await recovered.close();
        lifecycle.dispose();
      });

      // No active, ready session means a connectivity event must be ignored.
      recovered.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(retries, 0);

      lifecycle.beginSession('user-1');
      await Future<void>.delayed(Duration.zero);
      recovered.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(retries, 1);

      storageUserId = 'other-user';
      recovered.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(retries, 1);
    });
  });
}
