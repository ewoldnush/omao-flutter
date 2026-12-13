import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:omao_app/features/auth/domain/models/verification_status.dart';
import 'package:omao_app/features/device/application/providers/device_history_providers.dart';
import 'package:omao_app/features/story/application/providers/story_providers.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';
import 'package:omao_app/features/story/presentation/screens/story_screen.dart';
import 'package:omao_app/features/story/application/services/story_bridge_service.dart';
import 'package:omao_app/features/story/application/services/story_entry_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_unity_sync_coordinator.dart';
import 'package:omao_app/features/story/domain/models/story_checkpoint.dart';
import 'package:omao_app/features/story/domain/repositories/story_repository.dart';

import '../../../support/fake_user_storage.dart';

class _StorageNotifier extends UserStorageNotifier {
  _StorageNotifier(this.storage);
  UserStorageService storage;
  @override
  AsyncValue<UserStorageService> build() => AsyncData(storage);
  void loadingWithPrevious() {
    state = const AsyncLoading<UserStorageService>().copyWithPrevious(
      AsyncData(storage),
      isRefresh: true,
    );
  }

  void errorWithPrevious(Object error) {
    state = AsyncError<UserStorageService>(
      error,
      StackTrace.current,
    ).copyWithPrevious(AsyncData(storage), isRefresh: true);
  }

  void ready() => state = AsyncData(storage);
  void replace(UserStorageService next) {
    storage = next;
    state = AsyncData(next);
  }
}

class _UnavailableStorage implements UserStorageService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VerifiedAuth extends AuthNotifier {
  static const user = User(
    id: 'story-user',
    phone: '13800000000',
    isVerified: true,
    verificationStatus: VerificationStatus.verified,
  );
  @override
  AsyncValue<User?> build() => const AsyncData(user);
  @override
  Future<User?> refreshCurrentUser({
    bool preserveVerifiedOnStaleResponse = true,
  }) async => user;
}

class _Repository implements StoryRepository {
  _Repository({this.storage, this.readGate, this.syncGate});
  final UserStorageService? storage;
  final Completer<void>? readGate;
  final Completer<void>? syncGate;
  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) async {
    await readGate?.future;
    if (storage != null) await storage!.db.storyDao.getCheckpoints(storyId);
    return [];
  }

  @override
  Future<List<StoryCheckpoint>> syncStoryProgressFromServer(
    String storyId,
  ) async {
    await syncGate?.future;
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConcurrentRepository extends _Repository {
  final first = Completer<List<StoryCheckpoint>>();
  final second = Completer<List<StoryCheckpoint>>();
  int reads = 0;
  @override
  Future<List<StoryCheckpoint>> getCheckpoints(String storyId) =>
      (++reads == 1 ? first : second).future;
}

class _Harness {
  _Harness(
    this.fixture,
    this.storage,
    this.notifier,
    this.lifecycle,
    this.container,
    this.services,
    this.messages,
    this.invalidations,
  );
  final FakeUserStorage fixture;
  final UserStorageService storage;
  final _StorageNotifier notifier;
  final SessionLifecycle lifecycle;
  final ProviderContainer container;
  final List<StoryBridgeService> services;
  final List<UnityMessage> messages;
  final List<String> invalidations;

  static Future<_Harness> create({
    _Repository Function(UserStorageService)? repository,
  }) async {
    final fixture = await FakeUserStorage.create();
    final storage = await fixture.open('story-user');
    final notifier = _StorageNotifier(storage);
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final services = <StoryBridgeService>[];
    final messages = <UnityMessage>[];
    final invalidations = <String>[];
    final container = ProviderContainer(
      overrides: [
        userStorageNotifierProvider.overrideWith(() => notifier),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        storyBridgeServiceProvider.overrideWith((ref) {
          final currentStorage =
              ref.watch(userStorageNotifierProvider).requireValue;
          final service = StoryBridgeService(enableLegacyTestTransport: true, 
            unityMessages: const Stream.empty(),
            sendToUnity: (message) async {
              messages.add(message);
            },
            showUnity: () async {},
            showFlutter: () async {},
            initUnityEngine: () async {},
            storyRepository: repository?.call(currentStorage) ?? _Repository(),
            invalidateStoryProgress: (_, _) {},
            invalidateStoryCheckpoints: invalidations.add,
            sessionLifecycle: lifecycle,
            listenToUnityMessages: false,
          );
          services.add(service);
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    container.read(storyEntryBindingPublisherProvider);
    container.read(storyEntryDataBindingProvider);
    return _Harness(
      fixture,
      storage,
      notifier,
      lifecycle,
      container,
      services,
      messages,
      invalidations,
    );
  }

  StoryDataBindingRegistry get registry =>
      container.read(storyDataBindingRegistryProvider);
  Future<void> dispose() async {
    container.dispose();
    lifecycle.dispose();
    await fixture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('story.entry.binding-unavailable.rejects-stale-storage', () async {
    final readGate = Completer<void>();
    final h = await _Harness.create(
      repository:
          (storage) => _Repository(storage: storage, readGate: readGate),
    );
    addTearDown(h.dispose);
    final first = h.registry.current!;
    h.notifier.loadingWithPrevious();
    await h.container.pump();
    expect(first.isCurrent, isFalse);
    expect(h.registry.current, isNull);
    h.notifier.ready();
    await h.container.pump();
    final second = h.registry.current!;
    final error = StateError('storage failed');
    h.notifier.errorWithPrevious(error);
    await h.container.pump();
    expect(second.isCurrent, isFalse);
    expect(h.registry.failure, same(error));
    h.notifier.ready();
    await h.container.pump();
    final third = h.registry.current!;
    third.service.dispose();
    expect(third.isCurrent, isFalse);
    expect(h.registry.current, isNull);
    h.container.invalidate(storyBridgeServiceProvider);
    await h.container.pump();
    final fourth = h.registry.current!;
    final pending = fourth.service.syncUserProgress(storyId: 'story');
    final failed = expectLater(pending, throwsStateError);
    await h.storage.dispose();
    readGate.complete();
    await failed;
    expect(fourth.isCurrent, isFalse);
    expect(h.registry.failure, isA<StateError>());
    expect(h.messages, isEmpty);
    final replacement = await h.fixture.open('story-user');
    h.notifier.replace(replacement);
    await h.container.pump();
    final current = h.registry.current!;
    expect(current.isCurrent, isTrue);
    expect(current.storageEpoch, fourth.storageEpoch);
    expect(current.revision, greaterThan(fourth.revision));
    await current.service.syncUserProgress(storyId: 'story');
    expect(h.messages.map((message) => message.type), [
      FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress,
    ]);
  });

  testWidgets('story.entry.closed-binding.shows-retry-without-host', (
    tester,
  ) async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final notifier = _StorageNotifier(_UnavailableStorage());
    var registered = 0;
    final lease = StoryControlLeaseCoordinator(
      sessionLifecycle: lifecycle,
      enterStoryControl: () {
        registered++;
      },
      exitStoryControl: () {},
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userStorageNotifierProvider.overrideWith(() => notifier),
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          storyControlLeaseCoordinatorProvider.overrideWithValue(lease),
          storyBridgeServiceProvider.overrideWith(
            (ref) => throw StateError('database closed'),
          ),
          authNotifierProvider.overrideWith(_VerifiedAuth.new),
          hasEverConnectedDeviceProvider.overrideWith((_) async => true),
        ],
        child: const MaterialApp(home: StoryScreen()),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(find.text('重试'), findsOneWidget);
    expect(lease.currentLease, isNull);
    expect(registered, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    addTearDown(() async {
      await lease.dispose();
      lifecycle.dispose();
    });
  });

  test('story.entry.binding-loading.releases-retained-value', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final previous = h.registry.current!;
    h.notifier.loadingWithPrevious();
    await h.container.pump();
    final state = h.container.read(userStorageNotifierProvider);
    expect(state, isA<AsyncData<UserStorageService>>());
    expect(state.isLoading, isTrue);
    expect(state.valueOrNull, same(h.storage));
    expect(previous.isCurrent, isFalse);
    expect(h.registry.current, isNull);
    expect(h.container.read(storyEntryDataBindingProvider), isNull);
    h.notifier.ready();
    await h.container.pump();
    final next = h.registry.current!;
    expect(next.isCurrent, isTrue);
    expect(next.revision, greaterThan(previous.revision));
    expect(identical(next.service, previous.service), isFalse);
  });

  test(
    'story.entry.retained-loading.does-not-rebuild-ingress-service',
    () async {
      final h = await _Harness.create();
      addTearDown(h.dispose);
      final subscription = h.container.listen(
        storyUnitySyncCoordinatorProvider,
        (_, __) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);
      final oldService = h.registry.current!.service;
      h.notifier.loadingWithPrevious();
      await h.container.pump();
      final createdBeforeInvalidation = h.services.length;
      h.container.invalidate(storyBridgeServiceProvider);
      await h.container.pump();
      expect(h.services.length, createdBeforeInvalidation);
      expect(h.registry.current, isNull);
      expect(oldService.bindingUsable, isFalse);
      h.notifier.ready();
      await h.container.pump();
      expect(h.services.length, greaterThan(createdBeforeInvalidation));
      expect(h.registry.current?.isCurrent, isTrue);
    },
  );

  test('story.entry.binding-error.rejects-retained-value', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final previous = h.registry.current!;
    final error = StateError('storage unavailable');
    h.notifier.errorWithPrevious(error);
    await h.container.pump();
    final state = h.container.read(userStorageNotifierProvider);
    expect(state.hasError, isTrue);
    expect(state.valueOrNull, same(h.storage));
    expect(previous.isCurrent, isFalse);
    expect(h.registry.current, isNull);
    expect(h.registry.failure, same(error));
    expect(h.container.read(storyEntryDataBindingProvider), isNull);
    h.notifier.ready();
    await h.container.pump();
    expect(h.registry.current?.isCurrent, isTrue);
    expect(h.registry.failure, isNull);
  });

  test('story.entry.binding-error.wakes-waiting-entry', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final entry = StoryEntryCoordinator(sessions: h.lifecycle, nowMs: () => 0);
    addTearDown(entry.dispose);
    final handle =
        entry.begin(
          const StoryEntryTarget(characterId: '', sceneId: '', storyId: ''),
        )!;
    entry.acceptGate(handle);
    h.notifier.loadingWithPrevious();
    await h.container.pump();
    final error = StateError('storage unavailable');
    final waiting = expectLater(
      entry.waitForBinding(handle, h.registry),
      throwsA(same(error)),
    );
    h.notifier.errorWithPrevious(error);
    await h.container.pump();
    await waiting;
    expect(h.registry.current, isNull);
    expect(h.messages, isEmpty);
  });

  test('story.entry.service-disposal.revokes-active-binding', () async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final old = h.registry.current!;
    old.service.dispose();
    expect(old.isCurrent, isFalse);
    expect(h.registry.current, isNull);
    expect(
      (await old.service.showStoryMenu()).status,
      StoryEntryStatus.cancelled,
    );
    h.container.invalidate(storyBridgeServiceProvider);
    await h.container.pump();
    final replacement = h.registry.current!;
    expect(replacement.service, isNot(same(old.service)));
    expect(replacement.isCurrent, isTrue);
  });

  test('story.entry.closed-storage.rejects-pending-read', () async {
    final gate = Completer<void>();
    final h = await _Harness.create(
      repository: (storage) => _Repository(storage: storage, readGate: gate),
    );
    addTearDown(h.dispose);
    final old = h.registry.current!;
    final pending = old.service.syncUserProgress(storyId: 'story');
    final result = expectLater(pending, throwsStateError);
    await h.storage.dispose();
    gate.complete();
    await result;
    expect(h.messages, isEmpty);
    expect(old.isCurrent, isFalse);
    expect(h.registry.current, isNull);
    expect(h.registry.failure, isA<StateError>());
  });

  test('story.entry.stale-read-failure.preserves-new-binding', () async {
    final gate = Completer<void>();
    var instances = 0;
    final h = await _Harness.create(
      repository:
          (storage) => _Repository(
            storage: storage,
            readGate: instances++ == 0 ? gate : null,
          ),
    );
    addTearDown(h.dispose);
    final old = h.registry.current!;
    final pending = old.service.syncUserProgress(storyId: 'story');
    final result = expectLater(pending, throwsStateError);
    await h.storage.dispose();
    final nextStorage = await h.fixture.open('story-user');
    h.notifier.replace(nextStorage);
    await h.container.pump();
    final next = h.registry.current!;
    expect(next.isCurrent, isTrue);
    expect(next.service, isNot(same(old.service)));
    gate.complete();
    await result;
    expect(h.registry.current, same(next));
    expect(h.registry.failure, isNull);
    expect(h.messages, isEmpty);
    await next.service.syncUserProgress(storyId: 'story');
    expect(h.messages.map((message) => message.type), [
      FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress,
    ]);
  });

  test('story.entry.binding-revocation.blocks-old-snapshot', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final registry = StoryDataBindingRegistry();
    final repository = _ConcurrentRepository();
    final messages = <UnityMessage>[];
    final service = StoryBridgeService(enableLegacyTestTransport: true, 
      unityMessages: const Stream.empty(),
      sendToUnity: (message) async {
        messages.add(message);
      },
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: repository,
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
      listenToUnityMessages: false,
    );
    addTearDown(() {
      registry.dispose();
      service.dispose();
      lifecycle.dispose();
    });
    final old = registry.register(
      session: lifecycle.activeLease!,
      storageEpoch: 1,
      service: service,
    );
    final pending = service.syncUserProgress(storyId: 'story');
    registry.clear();
    final replacement = registry.register(
      session: lifecycle.activeLease!,
      storageEpoch: 2,
      service: service,
    );
    expect(old.isCurrent, isFalse);
    expect(replacement.isCurrent, isTrue);
    repository.first.complete([]);
    await pending;
    expect(messages, isEmpty);
    final current = service.syncUserProgress(storyId: 'story');
    repository.second.complete([]);
    await current;
    expect(messages.map((message) => message.type), [
      FlutterToUnityMessages.userProgress,
      FlutterToUnityMessages.restoreUnlockProgress,
    ]);
  });

  test('story.entry.old-binding-error.preserves-rebound-service', () async {
    final lifecycle = SessionLifecycle()..beginSession('story-user');
    final registry = StoryDataBindingRegistry();
    final repository = _ConcurrentRepository();
    final service = StoryBridgeService(enableLegacyTestTransport: true, 
      unityMessages: const Stream.empty(),
      sendToUnity: (_) async {},
      showUnity: () async {},
      showFlutter: () async {},
      initUnityEngine: () async {},
      storyRepository: repository,
      invalidateStoryProgress: (_, _) {},
      invalidateStoryCheckpoints: (_) {},
      sessionLifecycle: lifecycle,
      listenToUnityMessages: false,
    );
    addTearDown(() {
      registry.dispose();
      service.dispose();
      lifecycle.dispose();
    });
    registry.register(
      session: lifecycle.activeLease!,
      storageEpoch: 1,
      service: service,
    );
    final pending = service.syncUserProgress(storyId: 'story');
    final failed = expectLater(pending, throwsStateError);
    registry.clear();
    final current = registry.register(
      session: lifecycle.activeLease!,
      storageEpoch: 2,
      service: service,
    );
    repository.first.completeError(StateError('old read failed'));
    await failed;
    expect(registry.current, same(current));
    expect(registry.failure, isNull);
    expect(current.isCurrent, isTrue);
  });

  test('story.entry.read-failure.blocks-concurrent-snapshot', () async {
    final repository = _ConcurrentRepository();
    final h = await _Harness.create(repository: (_) => repository);
    addTearDown(h.dispose);
    final binding = h.registry.current!;
    final failing = binding.service.syncUserProgress(storyId: 'story');
    final stale = binding.service.syncUserProgress(storyId: 'story');
    final failed = expectLater(failing, throwsStateError);
    repository.first.completeError(StateError('database closed'));
    await failed;
    repository.second.complete([]);
    await stale;
    expect(binding.isCurrent, isFalse);
    expect(h.registry.current, isNull);
    expect(h.messages, isEmpty);
    await binding.service.syncUserProgress(storyId: 'story');
    expect(h.messages, isEmpty);
  });

  test('story.entry.service-disposal.blocks-pending-progress', () async {
    final gate = Completer<void>();
    final h = await _Harness.create(
      repository: (_) => _Repository(syncGate: gate),
    );
    addTearDown(h.dispose);
    final old = h.registry.current!;
    final pending = old.service.publishMenuUserProgressToUnity(
      storyId: 'story',
    );
    old.service.dispose();
    gate.complete();
    await pending;
    expect(h.registry.current, isNull);
    expect(h.invalidations, isEmpty);
    expect(h.messages, isEmpty);
  });
}
