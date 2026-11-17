import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'story.output-participant.avoids-device-domain-and-ble-dependencies',
    () {
      final source =
          File(
            'lib/features/story/application/providers/story_providers.dart',
          ).readAsStringSync();
      final bridge =
          File(
            'lib/features/story/application/services/story_bridge_service.dart',
          ).readAsStringSync();

      expect(source, isNot(contains('.domainOf(')));
      expect(source, isNot(contains('arbitratorForTarget')));
      expect(source, isNot(contains('arbitratorForLease')));
      expect(source, contains('deviceOutputParticipantRegistryProvider'));
      expect(source, contains('DeviceOutputParticipantSource.story'));
      expect(bridge, isNot(contains('ble_signal_arbitrator.dart')));
      expect(bridge, isNot(contains('models/device_signal.dart')));
    },
  );
}
