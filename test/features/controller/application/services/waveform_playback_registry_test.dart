import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_registry.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

void main() {
  late WaveformPlaybackRegistry registry;

  setUp(() => registry = WaveformPlaybackRegistry());
  tearDown(() => registry.dispose());

  test('controller.waveform-playback.identity-requires-a-usable-id-or-key', () {
    expect(() => WaveformPlaybackIdentity(), throwsArgumentError);
    expect(() => WaveformPlaybackIdentity(waveformId: 0), throwsArgumentError);
    expect(
      () => WaveformPlaybackIdentity(waveformKey: '  '),
      throwsArgumentError,
    );
  });

  test(
    'controller.waveform-playback.activity-rejects-out-of-range-intensity',
    () {
      expect(() => _activity(intensity: -1), throwsArgumentError);
      expect(() => _activity(intensity: 101), throwsArgumentError);
    },
  );

  test(
    'controller.waveform-playback.active-matching-waveform-denies-mutation-lease',
    () {
      final identity = WaveformPlaybackIdentity(
        waveformId: 7,
        waveformKey: 'custom:seven',
      );
      expect(registry.tryRegister(_activity(identity: identity)), isTrue);

      final acquisition = registry.tryAcquireMutationLease([identity]);

      final denied = acquisition as WaveformMutationLeaseDenied;
      expect(denied.reason, WaveformMutationLeaseDenial.playbackActive);
      expect(denied.blockingActivities, hasLength(1));
      expect(denied.blockingActivities.single.identity, identity);
    },
  );

  test(
    'controller.waveform-playback.all-matching-activities-are-returned-as-mutation-blockers',
    () {
      final identity = WaveformPlaybackIdentity(waveformId: 7);
      expect(registry.tryRegister(_activity(identity: identity)), isTrue);
      expect(
        registry.tryRegister(
          _activity(
            source: WaveformPlaybackSource.resonance,
            channel: WaveformChannel.vibration,
            identity: identity,
          ),
        ),
        isTrue,
      );

      final acquisition = registry.tryAcquireMutationLease([identity]);

      final denied = acquisition as WaveformMutationLeaseDenied;
      expect(denied.reason, WaveformMutationLeaseDenial.playbackActive);
      expect(denied.blockingActivities, hasLength(2));
    },
  );

  test(
    'controller.waveform-playback.key-or-id-match-denies-mutation-lease',
    () {
      expect(
        registry.tryRegister(
          _activity(
            identity: WaveformPlaybackIdentity(
              waveformId: 7,
              waveformKey: 'custom:seven',
            ),
          ),
        ),
        isTrue,
      );

      final byId = registry.tryAcquireMutationLease([
        WaveformPlaybackIdentity(waveformId: 7),
      ]);
      final byKey = registry.tryAcquireMutationLease([
        WaveformPlaybackIdentity(waveformKey: 'custom:seven'),
      ]);

      expect(byId, isA<WaveformMutationLeaseDenied>());
      expect(byKey, isA<WaveformMutationLeaseDenied>());
    },
  );

  test(
    'controller.waveform-playback.reports-only-matching-actual-output-for-immediate-ui-guards',
    () {
      expect(
        registry.tryRegister(
          _activity(
            identity: WaveformPlaybackIdentity(
              waveformId: 7,
              waveformKey: 'custom:seven',
            ),
          ),
        ),
        isTrue,
      );

      expect(
        registry.isActuallyOutputting(WaveformPlaybackIdentity(waveformId: 7)),
        isTrue,
      );
      expect(
        registry.isActuallyOutputting(
          WaveformPlaybackIdentity(waveformKey: 'custom:seven'),
        ),
        isTrue,
      );
      expect(
        registry.isActuallyOutputting(WaveformPlaybackIdentity(waveformId: 8)),
        isFalse,
      );

      expect(
        registry.tryRegister(
          _activity(
            channel: WaveformChannel.vibration,
            identity: WaveformPlaybackIdentity(waveformId: 9),
            intensity: 0,
          ),
        ),
        isTrue,
      );
      expect(
        registry.isActuallyOutputting(WaveformPlaybackIdentity(waveformId: 9)),
        isFalse,
      );
    },
  );

  test(
    'controller.waveform-playback.zero-or-inactive-output-does-not-lock-mutation',
    () {
      final identity = WaveformPlaybackIdentity(waveformId: 7);
      expect(
        registry.tryRegister(_activity(identity: identity, intensity: 0)),
        isTrue,
      );
      expect(
        registry.tryAcquireMutationLease([identity]),
        isA<WaveformMutationLeaseGranted>(),
      );

      registry.stop(
        source: WaveformPlaybackSource.controllerPreset,
        channel: WaveformChannel.swing,
      );
      expect(
        registry.tryRegister(
          _activity(identity: identity, outputActive: false),
        ),
        isTrue,
      );
    },
  );

  test(
    'controller.waveform-playback.unidentified-output-does-not-lock-specific-mutation',
    () {
      expect(registry.tryRegister(_activity(unidentified: true)), isTrue);

      expect(
        registry.tryAcquireMutationLease([
          WaveformPlaybackIdentity(waveformId: 7),
        ]),
        isA<WaveformMutationLeaseGranted>(),
      );
    },
  );

  test(
    'controller.waveform-playback.lease-blocks-matching-playback-and-release-restores-it',
    () {
      final identity = WaveformPlaybackIdentity(waveformId: 7);
      final granted =
          registry.tryAcquireMutationLease([identity])
              as WaveformMutationLeaseGranted;

      expect(registry.tryRegister(_activity(identity: identity)), isFalse);
      expect(granted.lease.isActive, isTrue);

      granted.lease.release();
      granted.lease.release();

      expect(granted.lease.isActive, isFalse);
      expect(registry.tryRegister(_activity(identity: identity)), isTrue);
    },
  );

  test(
    'controller.waveform-playback.lease-rejected-playback-update-preserves-the-old-activity',
    () {
      final oldIdentity = WaveformPlaybackIdentity(waveformId: 7);
      final lockedIdentity = WaveformPlaybackIdentity(waveformId: 8);
      expect(registry.tryRegister(_activity(identity: oldIdentity)), isTrue);
      expect(
        registry.tryAcquireMutationLease([lockedIdentity]),
        isA<WaveformMutationLeaseGranted>(),
      );

      expect(
        registry.tryRegister(_activity(identity: lockedIdentity)),
        isFalse,
      );

      expect(registry.activities, hasLength(1));
      expect(registry.activities.single.identity, oldIdentity);
    },
  );

  test(
    'controller.waveform-playback.empty-mutation-target-is-a-no-op-lease',
    () {
      final acquisition = registry.tryAcquireMutationLease(const []);

      final granted = acquisition as WaveformMutationLeaseGranted;
      expect(granted.lease.targets, isEmpty);
      expect(
        registry.tryRegister(
          _activity(identity: WaveformPlaybackIdentity(waveformId: 7)),
        ),
        isTrue,
      );
    },
  );

  test(
    'controller.waveform-playback.disjoint-mutations-and-playback-can-proceed-in-parallel',
    () {
      final first = WaveformPlaybackIdentity(waveformId: 7);
      final second = WaveformPlaybackIdentity(waveformId: 8);
      final third = WaveformPlaybackIdentity(waveformId: 9);
      final firstLease = registry.tryAcquireMutationLease([first]);

      expect(firstLease, isA<WaveformMutationLeaseGranted>());
      expect(registry.tryRegister(_activity(identity: second)), isTrue);
      expect(
        registry.tryAcquireMutationLease([third]),
        isA<WaveformMutationLeaseGranted>(),
      );
      expect(registry.tryRegister(_activity(identity: first)), isFalse);
    },
  );

  test('controller.waveform-playback.overlapping-mutations-are-serialized', () {
    final first = WaveformPlaybackIdentity(
      waveformId: 7,
      waveformKey: 'custom:seven',
    );
    final granted = registry.tryAcquireMutationLease([first]);

    final overlapByKey = registry.tryAcquireMutationLease([
      WaveformPlaybackIdentity(waveformKey: 'custom:seven'),
    ]);

    expect(granted, isA<WaveformMutationLeaseGranted>());
    expect(overlapByKey, isA<WaveformMutationLeaseDenied>());
    expect(
      (overlapByKey as WaveformMutationLeaseDenied).reason,
      WaveformMutationLeaseDenial.mutationInProgress,
    );
  });

  test(
    'controller.waveform-playback.target-session-stop-keeps-replacement-active',
    () {
      final oldSession = WaveformPlaybackIdentity(
        waveformId: 7,
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );
      final newSession = WaveformPlaybackIdentity(
        waveformId: 7,
        logicalDeviceId: 'device-a',
        connectionSessionId: 2,
      );
      registry
        ..tryRegister(
          _activity(identity: oldSession, channel: WaveformChannel.vibration),
        )
        ..tryRegister(
          _activity(identity: newSession, channel: WaveformChannel.vibration),
        );

      registry.stop(
        source: WaveformPlaybackSource.controllerPreset,
        channel: WaveformChannel.vibration,
        logicalDeviceId: 'device-a',
        connectionSessionId: 1,
      );

      expect(registry.activities, hasLength(1));
      expect(registry.activities.single.identity, newSession);
    },
  );

  test('controller.waveform-playback.stop-and-clear-source-are-isolated', () {
    expect(registry.tryRegister(_activity()), isTrue);
    expect(
      registry.tryRegister(
        _activity(
          source: WaveformPlaybackSource.controllerPreset,
          channel: WaveformChannel.vibration,
          identity: WaveformPlaybackIdentity(waveformId: 8),
        ),
      ),
      isTrue,
    );
    expect(
      registry.tryRegister(
        _activity(
          source: WaveformPlaybackSource.resonance,
          channel: WaveformChannel.swing,
          identity: WaveformPlaybackIdentity(waveformId: 9),
        ),
      ),
      isTrue,
    );

    registry.stop(
      source: WaveformPlaybackSource.controllerPreset,
      channel: WaveformChannel.swing,
    );
    expect(
      registry.activities.map((activity) => activity.identity?.waveformId),
      {8, 9},
    );

    registry.clearSource(WaveformPlaybackSource.controllerPreset);
    expect(registry.activities, hasLength(1));
    expect(registry.activities.single.source, WaveformPlaybackSource.resonance);
  });

  test(
    'controller.waveform-playback.updating-the-same-source-channel-replaces-the-old-activity',
    () {
      expect(registry.tryRegister(_activity()), isTrue);
      expect(
        registry.tryRegister(
          _activity(identity: WaveformPlaybackIdentity(waveformId: 8)),
        ),
        isTrue,
      );

      expect(registry.activities, hasLength(1));
      expect(registry.activities.single.identity?.waveformId, 8);
    },
  );

  test('controller.waveform-playback.activity-snapshot-cannot-be-mutated', () {
    expect(registry.tryRegister(_activity()), isTrue);
    final snapshot = registry.activities;

    expect(
      () => snapshot.add(
        _activity(identity: WaveformPlaybackIdentity(waveformId: 8)),
      ),
      throwsUnsupportedError,
    );
    expect(registry.activities, hasLength(1));
  });

  test(
    'controller.waveform-playback.reports-activity-changes-to-listeners',
    () {
      var notifications = 0;
      registry.addListener(() => notifications++);

      registry.tryRegister(_activity());
      registry.stop(
        source: WaveformPlaybackSource.controllerPreset,
        channel: WaveformChannel.swing,
      );
      registry.clearSource(WaveformPlaybackSource.controllerPreset);

      expect(notifications, 2);
    },
  );

  test('controller.waveform-playback.disposed-registry-rejects-new-work', () {
    final disposedRegistry = WaveformPlaybackRegistry()..dispose();

    expect(disposedRegistry.tryRegister(_activity()), isFalse);
    final acquisition = disposedRegistry.tryAcquireMutationLease([
      WaveformPlaybackIdentity(waveformId: 7),
    ]);

    expect(acquisition, isA<WaveformMutationLeaseDenied>());
    expect(
      (acquisition as WaveformMutationLeaseDenied).reason,
      WaveformMutationLeaseDenial.disposed,
    );
  });
}

WaveformPlaybackActivity _activity({
  WaveformPlaybackSource source = WaveformPlaybackSource.controllerPreset,
  WaveformChannel channel = WaveformChannel.swing,
  WaveformPlaybackIdentity? identity,
  bool unidentified = false,
  bool outputActive = true,
  int intensity = 50,
}) {
  return WaveformPlaybackActivity(
    source: source,
    channel: channel,
    identity:
        unidentified
            ? null
            : identity ?? WaveformPlaybackIdentity(waveformId: 7),
    outputActive: outputActive,
    intensity: intensity,
  );
}
