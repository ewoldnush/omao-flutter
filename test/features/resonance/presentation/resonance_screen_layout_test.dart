import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/providers/collection_providers.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/application/services/audio_player_service.dart';
import 'package:omao_app/features/resonance/application/services/playlist_service.dart';
import 'package:omao_app/features/resonance/domain/models/audio_collection.dart';
import 'package:omao_app/features/resonance/presentation/screens/collection_detail_screen.dart';
import 'package:omao_app/features/resonance/presentation/screens/resonance_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('resonance.screen.tabs-stay-below-internal-app-bar', (
    tester,
  ) async {
    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ResonanceScreen()),
      ),
    );
    await tester.pump();

    expect(find.bySemanticsIdentifier('resonance.tab.all'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('resonance.tab.collection'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('resonance.import.entry'),
      findsOneWidget,
    );
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resonance.collection.detail-stays-below-internal-app-bar', (
    tester,
  ) async {
    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: CollectionDetailScreen(collectionId: 1)),
      ),
    );
    await tester.pump();

    expect(find.text('合集'), findsOneWidget);
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

ProviderContainer _container() {
  SharedPreferences.setMockInitialValues({});
  final audioPlayer = _FakeAudioPlayerService();
  final playlist = PlaylistService();
  final collection = const AudioCollection(id: 1, title: '测试合集');
  return ProviderContainer(
    overrides: [
      audioPlayerServiceProvider.overrideWithValue(audioPlayer),
      playlistServiceProvider.overrideWithValue(playlist),
      audioEntriesProvider.overrideWith((ref) async => const []),
      collectionsProvider.overrideWith((ref) async => [collection]),
      collectionEntriesProvider(1).overrideWith((ref) => Stream.value([])),
    ],
  );
}

class _FakeAudioPlayerService extends AudioPlayerService {
  @override
  Stream<bool> get playingStream => const Stream.empty();

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<void> get completionStream => const Stream.empty();

  @override
  Stream<Object> get playbackErrorStream => const Stream.empty();

  @override
  Future<void> stop() async {}

  @override
  void setSkipHandlers({
    void Function()? onSkipToNext,
    void Function()? onSkipToPrevious,
  }) {}

  @override
  Future<void> dispose() async {}
}
