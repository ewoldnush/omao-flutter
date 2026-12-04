import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('story.output-grant.avoids-device-domain-and-ble-dependencies', () {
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
    expect(source, contains('deviceControlActionsProvider'));
    expect(source, contains('DeviceOutputOwner.story'));
    expect(source, contains('actions.requestOutput'));
    expect(source, isNot(contains('required DeviceOutputOwner? owner')));
    expect(bridge, isNot(contains('ble_signal_arbitrator.dart')));
    expect(bridge, isNot(contains('models/device_signal.dart')));
  });

  test('story.control-state.hides-device-arbitration-facts', () {
    const sourceFile =
        'lib/features/story/application/providers/story_providers.dart';
    final source = File(sourceFile).readAsStringSync();
    final stateStart = source.indexOf('class StoryControlState');
    final stateEnd = source.indexOf(
      'final storyControlStateProvider',
      stateStart,
    );
    final stateSource = source.substring(stateStart, stateEnd);

    expect(stateSource, contains('DeviceOutputGrantId? grantId'));
    for (final internalFact in const <String>[
      'DeviceOutputControlState',
      'activeOwner',
      'activeGrantId',
      'requestGeneration',
    ]) {
      expect(
        stateSource,
        isNot(contains(internalFact)),
        reason:
            'StoryControlState must publish only Story authorization facts.',
      );
    }
  });
}
