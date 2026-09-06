import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/services/waveform_usage_log_service.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_screen.dart';

import '../../../support/test_database.dart';

void main() {
  testWidgets(
    'controller.screen.selected-waveforms-resolve-to-their-slot-pages',
    (tester) async {
      final database = TestDatabase();
      final manager = _TestBleConnectionManager();
      final repository = ControllerRepositoryImpl(
        database.db.controllerDao,
        database.db.userDao,
      );
      final arbitrator = BleSignalArbitrator(
        BleSignalSender(manager, BleDeviceProtocol()),
        manager,
      );
      final player = WaveformPlayerService(arbitrator);
      final apiClient = _NoRemoteConfigApiClient();
      addTearDown(() async {
        player.dispose();
        arbitrator.dispose();
        manager.dispose();
        await database.close();
      });

      const swing = Waveform(
        id: 101,
        name: '第3页摇摆已选波形',
        channel: WaveformChannel.swing,
        isBuiltIn: false,
      );
      const vibration = Waveform(
        id: 202,
        name: '第3页震动已选波形',
        channel: WaveformChannel.vibration,
        isBuiltIn: false,
      );
      const slots = [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 2,
          index: 1,
          waveformId: 101,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 2,
          index: 2,
          waveformId: 202,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerRepositoryProvider.overrideWithValue(repository),
            waveformsProvider.overrideWith((ref) async => [swing, vibration]),
            favoriteSlotsProvider.overrideWith((ref) async => slots),
            bleConnectionManagerProvider.overrideWithValue(manager),
            apiClientProvider.overrideWithValue(apiClient),
            waveformPlayerServiceProvider.overrideWithValue(player),
            waveformUsageLogServiceProvider.overrideWithValue(
              WaveformUsageLogService(
                repository: repository,
                apiClient: apiClient,
                bleConnectionManager: manager,
              ),
            ),
          ],
          child: const MaterialApp(home: ControllerScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(swing.name), findsOneWidget);
      expect(find.text(vibration.name), findsOneWidget);
    },
  );
}

class _NoRemoteConfigApiClient extends ApiClient {
  _NoRemoteConfigApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async => const {};
}

class _TestBleConnectionManager extends BleConnectionManager {
  final _states = StreamController<BleConnectionState>.broadcast();

  @override
  bool get isConnected => true;

  @override
  bool get hasActiveLink => true;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  @override
  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async => true;

  @override
  void dispose() {
    _states.close();
  }
}
