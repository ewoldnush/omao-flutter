import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('story.device-boundary.excludes-legacy-output-and-state-publishers', () {
    final providers = File('lib/features/story/application/providers/story_providers.dart').readAsStringSync();
    final service = File('lib/features/story/application/services/story_bridge_service.dart').readAsStringSync();
    for (final source in [providers, service]) {
      for (final forbidden in [
        'device_control_actions.dart', 'device_output_contract.dart', 'DeviceSignalOutput',
        'storyDeviceSignalOutputProvider', 'storyControlStateProvider', 'storyOutputTargetProvider',
        'FlutterToUnityMessages.bluetoothState', 'FlutterToUnityMessages.bluetoothToggle',
      ]) {
        expect(source, isNot(contains(forbidden)), reason: forbidden);
      }
    }
    expect(File('lib/features/story/application/services/story_device_signal_output.dart').existsSync(), isFalse);
  });
}
