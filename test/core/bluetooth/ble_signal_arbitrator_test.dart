import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';

void main() {
  Logger.level = Level.off;

  group('core.bluetooth.arbitrator', () {
    test('unauthorized-source.cannot-start-output-before-authorization', () {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender(manager, BleDeviceProtocol());
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      arbitrator.submitSignal(
        const BleSignal(swing: 10, vibration: 0, source: SignalSource.preset),
      );
      expect(arbitrator.activeSource, isNull);
      expect(sender.currentSignal, isNull);
    });

    test('authorized-source.rejects-unexpected-higher-source', () {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender(manager, BleDeviceProtocol());
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(swing: 10, vibration: 0, source: SignalSource.preset),
      );
      arbitrator.submitSignal(
        const BleSignal(
          swing: 20,
          vibration: 0,
          source: SignalSource.resonance,
        ),
      );
      arbitrator.submitSignal(
        const BleSignal(swing: 30, vibration: 0, source: SignalSource.story),
      );

      expect(arbitrator.authorizedSource, SignalSource.preset);
      expect(arbitrator.activeSource, SignalSource.preset);
      expect(sender.currentSignal?.swing, 10);

      arbitrator.authorizeSource(SignalSource.resonance);
      expect(arbitrator.activeSource, isNull);
      expect(sender.currentSignal?.swing, 0);
      arbitrator.submitSignal(
        const BleSignal(
          swing: 40,
          vibration: 0,
          source: SignalSource.resonance,
        ),
      );
      expect(arbitrator.activeSource, SignalSource.resonance);
      expect(sender.currentSignal?.swing, 40);
    });

    test('connection.disconnected.releases-source', () async {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender(manager, BleDeviceProtocol());
      final arbitrator = BleSignalArbitrator(sender, manager);
      arbitrator.activateSessionOutput();
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(swing: 10, vibration: 20, source: SignalSource.preset),
      );
      expect(sender.isRunning, isTrue);

      manager.emit(BleConnectionState.disconnected);
      await Future<void>.delayed(Duration.zero);

      expect(arbitrator.activeSource, isNull);
      expect(sender.isRunning, isFalse);
      expect(sender.currentSignal, isNull);
    });

    test(
      'story-exclusive-control.rejects-other-sources-before-first-story-packet',
      () {
        final manager = _FakeBleConnectionManager();
        final sender = BleSignalSender(manager, BleDeviceProtocol());
        final arbitrator = BleSignalArbitrator(sender, manager);
        arbitrator.activateSessionOutput();
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        arbitrator.beginExclusiveControl(SignalSource.story);
        arbitrator.submitSignal(
          const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
        );

        expect(arbitrator.exclusiveSource, SignalSource.story);
        expect(arbitrator.activeSource, isNull);
        expect(sender.currentSignal?.swing, 0);

        arbitrator.submitSignal(
          const BleSignal(swing: 0, vibration: 70, source: SignalSource.story),
        );
        expect(arbitrator.activeSource, SignalSource.story);

        arbitrator.endExclusiveControl(SignalSource.story);
        expect(arbitrator.exclusiveSource, isNull);
        expect(arbitrator.activeSource, isNull);
      },
    );

    test('anonymous-session-rejects-all-producers', () {
      final manager = _FakeBleConnectionManager();
      final sender = BleSignalSender(manager, BleDeviceProtocol());
      final arbitrator = BleSignalArbitrator(sender, manager);
      addTearDown(() {
        arbitrator.dispose();
        manager.dispose();
      });

      arbitrator.authorizeSource(SignalSource.preset);
      arbitrator.submitSignal(
        const BleSignal(swing: 60, vibration: 0, source: SignalSource.preset),
      );
      arbitrator.beginExclusiveControl(SignalSource.story);

      expect(arbitrator.isSessionOutputEnabled, isFalse);
      expect(arbitrator.authorizedSource, isNull);
      expect(sender.currentSignal, isNull);
    });

    test(
      'terminated-session-rejects-stale-producers-until-reactivated',
      () async {
        final manager = _FakeBleConnectionManager();
        final sender = BleSignalSender(manager, BleDeviceProtocol());
        final arbitrator = BleSignalArbitrator(sender, manager);
        addTearDown(() {
          arbitrator.dispose();
          manager.dispose();
        });

        await arbitrator.terminateSessionOutput();
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
        );
        arbitrator.beginExclusiveControl(SignalSource.story);
        arbitrator.prepareForStorySession();

        expect(arbitrator.isSessionOutputEnabled, isFalse);
        expect(arbitrator.authorizedSource, isNull);
        expect(arbitrator.exclusiveSource, isNull);
        expect(sender.currentSignal, isNull);

        arbitrator.activateSessionOutput();
        arbitrator.authorizeSource(SignalSource.preset);
        arbitrator.submitSignal(
          const BleSignal(swing: 70, vibration: 0, source: SignalSource.preset),
        );

        expect(arbitrator.activeSource, SignalSource.preset);
        expect(sender.currentSignal?.swing, 70);
      },
    );
  });
}

class _FakeBleConnectionManager extends BleConnectionManager {
  final StreamController<BleConnectionState> _states =
      StreamController.broadcast();

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  @override
  bool get isConnected => false;

  void emit(BleConnectionState state) => _states.add(state);

  @override
  void dispose() {
    _states.close();
    super.dispose();
  }
}
