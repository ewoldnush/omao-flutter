import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/bluetooth/ble_signal_arbitrator.dart';
import '../../data/controller_repository_impl.dart' as controller_data;
import '../../domain/models/device_binding.dart' as domain;
import '../../domain/models/favorite_slot.dart' as domain;
import '../../domain/models/waveform.dart';
import '../../domain/repositories/controller_repository.dart';
import '../services/waveform_player_service.dart';
import '../services/waveform_usage_log_service.dart';
import '../../../../core/database/app_database.dart'
    hide Waveform, DeviceBinding, FavoriteSlot;

part 'controller_providers.g.dart';

@riverpod
ControllerRepository controllerRepository(Ref ref) {
  final db = ref.watch(appDatabaseProvider);
  return controller_data.ControllerRepositoryImpl(db.controllerDao, db.userDao);
}

final waveformUsageLogServiceProvider = Provider<WaveformUsageLogService>((
  ref,
) {
  return WaveformUsageLogService(
    repository: ref.watch(controllerRepositoryProvider),
    apiClient: ref.watch(apiClientProvider),
    bleConnectionManager: ref.watch(bleConnectionManagerProvider),
  );
});

@riverpod
Future<List<Waveform>> waveforms(Ref ref) {
  final repository = ref.watch(controllerRepositoryProvider);
  return repository.initializeOfficialCatalog().then(
    (_) => repository.getAllWaveforms(),
  );
}

/// Sync waveform presets from remote API, then refresh local provider.
/// Returns true if remote sync succeeded, false if fell back to local.
Future<bool> syncWaveformsFromRemote(Ref ref) async {
  final apiClient = ref.read(apiClientProvider);
  final repository = ref.read(controllerRepositoryProvider);
  var anyChannelSynced = false;

  Future<void> syncChannel({
    required WaveformChannel channel,
    required String endpoint,
  }) async {
    var channelSynced = false;
    try {
      final response = await apiClient.get(endpoint);
      channelSynced = await repository.syncChannelConfigFromRemoteResponse(
        channel,
        response,
      );
      if (channelSynced) anyChannelSynced = true;
    } catch (e) {
      AppLogger().debug(
        '[WaveformSync] ${channel.name} remote fetch failed: $e',
      );
    }
    if (!channelSynced) {
      await repository.ensureLocalChannelConfig(channel);
    }
  }

  await Future.wait([
    syncChannel(
      channel: WaveformChannel.swing,
      endpoint: ApiEndpoints.querySwing,
    ),
    syncChannel(
      channel: WaveformChannel.vibration,
      endpoint: ApiEndpoints.queryVibration,
    ),
  ]);

  // Refresh waveforms & favorite slots providers so UI picks up changes.
  ref.invalidate(waveformsProvider);
  ref.invalidate(favoriteSlotsProvider);

  return anyChannelSynced;
}

@riverpod
Future<List<domain.FavoriteSlot>> favoriteSlots(Ref ref) {
  final repository = ref.watch(controllerRepositoryProvider);
  return repository.initializeOfficialCatalog().then(
    (_) => repository.getAllFavoriteSlots(),
  );
}

@riverpod
Future<List<domain.FavoriteSlot>> favoriteSlotsByChannel(
  Ref ref,
  WaveformChannel channel,
) {
  return ref
      .watch(controllerRepositoryProvider)
      .getFavoriteSlotsByChannel(channel);
}

@riverpod
Future<domain.DeviceBinding?> activeDeviceBinding(Ref ref) {
  return ref.watch(controllerRepositoryProvider).getActiveDeviceBinding();
}

@riverpod
Stream<BleConnectionState> connectionState(Ref ref) {
  final manager = ref.watch(bleConnectionManagerProvider);
  // 广播流不会重放最新事件，需要先发出当前状态，否则新订阅者看不到已连接状态。
  final initial = manager.connectionState;
  return manager.connectionStateStream.transform(
    StreamTransformer<BleConnectionState, BleConnectionState>.fromBind((
      stream,
    ) async* {
      yield initial;
      yield* stream;
    }),
  );
}

@riverpod
WaveformPlayerService waveformPlayerService(Ref ref) {
  ref.keepAlive();

  final arbitrator = ref.watch(bleSignalArbitratorProvider);
  final service = WaveformPlayerService(arbitrator);
  ref.onDispose(service.dispose);
  return service;
}

@riverpod
class ControllerStateNotifier extends _$ControllerStateNotifier {
  // A preset selected from the resonance surface is allowed to be outside the
  // controller's favorite slots. Keep that explicit choice while it remains a
  // valid waveform; a selection that used to be a favorite still falls back
  // when its slot is removed.
  bool _preserveExplicitNonFavoriteSwingSelection = false;
  bool _preserveExplicitNonFavoriteVibrationSelection = false;

  @override
  ControllerUiState build() {
    ref.keepAlive();
    ref.watch(waveformPlayerServiceProvider);

    ref.listen(connectionStateProvider, (prev, next) {
      next.whenData((connState) {
        if (connState == BleConnectionState.disconnected ||
            connState == BleConnectionState.degraded) {
          _onDisconnected();
        }
      });
    });

    ref.listen<AsyncValue<List<domain.FavoriteSlot>>>(
      favoriteSlotsProvider,
      (_, __) => _syncDefaultSelections(),
    );
    ref.listen<AsyncValue<List<Waveform>>>(
      waveformsProvider,
      (_, __) => _syncDefaultSelections(),
    );

    Future.microtask(_syncDefaultSelections);

    return const ControllerUiState();
  }

  void _syncDefaultSelections() {
    final slots = ref.read(favoriteSlotsProvider).valueOrNull;
    final allWaveforms = ref.read(waveformsProvider).valueOrNull;
    if (slots == null || allWaveforms == null) {
      return;
    }

    final nextSwingWaveform = _resolveCurrentOrDefaultWaveform(
      channel: WaveformChannel.swing,
      currentWaveform: state.selectedSwingWaveform,
      preserveExplicitNonFavorite: _preserveExplicitNonFavoriteSwingSelection,
      slots: slots,
      waveforms: allWaveforms,
    );
    final nextVibrationWaveform = _resolveCurrentOrDefaultWaveform(
      channel: WaveformChannel.vibration,
      currentWaveform: state.selectedVibrationWaveform,
      preserveExplicitNonFavorite:
          _preserveExplicitNonFavoriteVibrationSelection,
      slots: slots,
      waveforms: allWaveforms,
    );

    final shouldClearIntensities =
        nextSwingWaveform == null || nextVibrationWaveform == null;
    final didChange =
        nextSwingWaveform?.id != state.selectedSwingWaveform?.id ||
        nextVibrationWaveform?.id != state.selectedVibrationWaveform?.id ||
        (shouldClearIntensities &&
            (state.swingIntensity != 0 || state.vibrationIntensity != 0));
    if (!didChange) {
      return;
    }

    AppLogger().debug(
      'ControllerStateNotifier: sync defaults '
      'swing=${nextSwingWaveform?.name} '
      'vibration=${nextVibrationWaveform?.name}',
    );

    state = ControllerUiState(
      selectedPage: state.selectedPage,
      lastSelectedPage: state.lastSelectedPage,
      selectedSwingWaveform: nextSwingWaveform,
      selectedVibrationWaveform: nextVibrationWaveform,
      swingIntensity: shouldClearIntensities ? 0 : state.swingIntensity,
      vibrationIntensity: shouldClearIntensities ? 0 : state.vibrationIntensity,
    );
    _updatePlayer();
  }

  Waveform? _resolveCurrentOrDefaultWaveform({
    required WaveformChannel channel,
    required Waveform? currentWaveform,
    required bool preserveExplicitNonFavorite,
    required List<domain.FavoriteSlot> slots,
    required List<Waveform> waveforms,
  }) {
    if (currentWaveform != null) {
      final isStillFavorite = slots.any(
        (slot) =>
            slot.channel == channel && slot.waveformId == currentWaveform.id,
      );
      final hasFavoriteInChannel = slots.any((slot) => slot.channel == channel);
      final currentInChannel =
          waveforms
              .where(
                (waveform) =>
                    waveform.id == currentWaveform.id &&
                    waveform.channel == channel &&
                    waveform.name.trim().isNotEmpty,
              )
              .firstOrNull;
      if (currentInChannel != null &&
          (isStillFavorite ||
              (preserveExplicitNonFavorite && hasFavoriteInChannel))) {
        return currentInChannel;
      }
    }

    return _findDefaultWaveform(
      channel: channel,
      slots: slots,
      waveforms: waveforms,
    );
  }

  Waveform? _findDefaultWaveform({
    required WaveformChannel channel,
    required List<domain.FavoriteSlot> slots,
    required List<Waveform> waveforms,
  }) {
    final channelSlots =
        slots.where((slot) => slot.channel == channel).toList()..sort((a, b) {
          final pageComparison = a.page.compareTo(b.page);
          return pageComparison != 0
              ? pageComparison
              : a.index.compareTo(b.index);
        });
    if (channelSlots.isEmpty) {
      return null;
    }

    for (final slot in channelSlots) {
      final waveform =
          waveforms
              .where(
                (waveform) =>
                    waveform.id == slot.waveformId &&
                    waveform.channel == channel &&
                    waveform.name.trim().isNotEmpty,
              )
              .firstOrNull;
      if (waveform != null) {
        return waveform;
      }
    }
    return null;
  }

  void selectPage(int page) {
    state = state.copyWith(selectedPage: page);
  }

  void selectSwingWaveform(Waveform waveform) {
    AppLogger().debug(
      'ControllerStateNotifier: select swing waveform '
      'id=${waveform.id} name=${waveform.name}',
    );
    _preserveExplicitNonFavoriteSwingSelection =
        _isExplicitNonFavoriteSelection(waveform);
    state = state.copyWith(
      selectedSwingWaveform: waveform,
      lastSelectedPage: state.selectedPage,
    );
    _updatePlayer();
  }

  void selectVibrationWaveform(Waveform waveform) {
    AppLogger().debug(
      'ControllerStateNotifier: select vibration waveform '
      'id=${waveform.id} name=${waveform.name}',
    );
    _preserveExplicitNonFavoriteVibrationSelection =
        _isExplicitNonFavoriteSelection(waveform);
    state = state.copyWith(
      selectedVibrationWaveform: waveform,
      lastSelectedPage: state.selectedPage,
    );
    _updatePlayer();
  }

  bool _isExplicitNonFavoriteSelection(Waveform waveform) {
    final slots = ref.read(favoriteSlotsProvider).valueOrNull;
    if (slots == null) {
      return false;
    }
    final channelSlots = slots.where(
      (slot) => slot.channel == waveform.channel,
    );
    return channelSlots.isNotEmpty &&
        !channelSlots.any((slot) => slot.waveformId == waveform.id);
  }

  void setSwingIntensity(int value) {
    AppLogger().debug('ControllerStateNotifier: set swing intensity=$value');
    state = state.copyWith(swingIntensity: value);
    _updatePlayer();
  }

  void setVibrationIntensity(int value) {
    AppLogger().debug(
      'ControllerStateNotifier: set vibration intensity=$value',
    );
    state = state.copyWith(vibrationIntensity: value);
    _updatePlayer();
  }

  void resetIntensities() {
    state = state.copyWith(swingIntensity: 0, vibrationIntensity: 0);
    ref.read(waveformPlayerServiceProvider).stop();
    unawaited(
      ref
          .read(waveformUsageLogServiceProvider)
          .syncState(
            swingWaveform: state.selectedSwingWaveform,
            swingIntensity: state.swingIntensity,
            vibrationWaveform: state.selectedVibrationWaveform,
            vibrationIntensity: state.vibrationIntensity,
          ),
    );
  }

  void _updatePlayer() {
    AppLogger().debug(
      'ControllerStateNotifier: update player '
      'swingWaveform=${state.selectedSwingWaveform?.name} '
      'vibrationWaveform=${state.selectedVibrationWaveform?.name} '
      'swingIntensity=${state.swingIntensity} '
      'vibrationIntensity=${state.vibrationIntensity}',
    );
    final player = ref.read(waveformPlayerServiceProvider);
    player.update(
      swingWaveform: state.selectedSwingWaveform,
      vibrationWaveform: state.selectedVibrationWaveform,
      swingIntensity: state.swingIntensity,
      vibrationIntensity: state.vibrationIntensity,
    );
    unawaited(
      ref
          .read(waveformUsageLogServiceProvider)
          .syncState(
            swingWaveform: state.selectedSwingWaveform,
            swingIntensity: state.swingIntensity,
            vibrationWaveform: state.selectedVibrationWaveform,
            vibrationIntensity: state.vibrationIntensity,
          ),
    );
  }

  void _onDisconnected() {
    state = state.copyWith(swingIntensity: 0, vibrationIntensity: 0);
    ref.read(waveformPlayerServiceProvider).stop();
    unawaited(
      ref
          .read(waveformUsageLogServiceProvider)
          .syncState(
            swingWaveform: state.selectedSwingWaveform,
            swingIntensity: state.swingIntensity,
            vibrationWaveform: state.selectedVibrationWaveform,
            vibrationIntensity: state.vibrationIntensity,
          ),
    );
  }
}

class ControllerUiState {
  final int selectedPage;
  final int? lastSelectedPage;
  final Waveform? selectedSwingWaveform;
  final Waveform? selectedVibrationWaveform;
  final int swingIntensity;
  final int vibrationIntensity;

  const ControllerUiState({
    this.selectedPage = 0,
    this.lastSelectedPage,
    this.selectedSwingWaveform,
    this.selectedVibrationWaveform,
    this.swingIntensity = 0,
    this.vibrationIntensity = 0,
  });

  ControllerUiState copyWith({
    int? selectedPage,
    int? lastSelectedPage,
    Waveform? selectedSwingWaveform,
    Waveform? selectedVibrationWaveform,
    int? swingIntensity,
    int? vibrationIntensity,
  }) {
    return ControllerUiState(
      selectedPage: selectedPage ?? this.selectedPage,
      lastSelectedPage: lastSelectedPage ?? this.lastSelectedPage,
      selectedSwingWaveform:
          selectedSwingWaveform ?? this.selectedSwingWaveform,
      selectedVibrationWaveform:
          selectedVibrationWaveform ?? this.selectedVibrationWaveform,
      swingIntensity: swingIntensity ?? this.swingIntensity,
      vibrationIntensity: vibrationIntensity ?? this.vibrationIntensity,
    );
  }
}
