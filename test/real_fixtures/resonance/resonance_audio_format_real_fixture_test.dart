@Tags(['real-fixture'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/media_support.dart';

import '../../support/test_resources.dart';
import '../../../test_support/fixtures/flutter_fixture_protocol.dart';
import 'real_fixture_format_support.dart';

void main() {
  for (final slot in _audioSlots) {
    test(
      'resonance.format.audio.${fixtureExtension(slot)}.accepts-real-fixture',
      () async {
        final fixture = await requireFixture(slot);
        final resources = TestResources();
        addTearDown(resources.dispose);
        final directory = await resources.temporaryDirectory(
          '.resonance_audio_format_',
          parent: Directory.current,
        );
        await ResonanceMediaSupport.ensureLikelyPlayableMediaFile(
          (await copyFixture(fixture, directory, slot)).path,
          label: '真实音频 fixture',
        );
      },
      skip: skipReasonForFixtureScenario(
        FlutterFixtureScenario.resonanceFormatAudio,
      ),
    );
  }
}

const _audioSlots = [
  FlutterFixtureSlot.resonanceFormatAudioMp3,
  FlutterFixtureSlot.resonanceFormatAudioFlac,
  FlutterFixtureSlot.resonanceFormatAudioWav,
  FlutterFixtureSlot.resonanceFormatAudioAac,
  FlutterFixtureSlot.resonanceFormatAudioM4a,
  FlutterFixtureSlot.resonanceFormatAudioOgg,
];
