import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';

/// Router-backed output fixture for arbitrator consumers.
///
/// Tests supply one fake transport per target. This deliberately mirrors the
/// production boundary: each target owns its sender/profile session while the
/// arbitrator owns only source arbitration.
class RouterSignalArbitratorHarness {
  RouterSignalArbitratorHarness._({
    required this.router,
    required this.arbitrator,
    required this.targets,
  });

  /// Creates ready Router targets before exposing the arbitrator to a test.
  ///
  /// Tests deliberately inject transports instead of a connection manager: a
  /// target represents the confirmed Profile/session output owned by one
  /// Registry Entry.
  static Future<RouterSignalArbitratorHarness> create({
    required List<RouterSignalTargetFixture> targets,
  }) async {
    final router = BleDeviceOutputRouter();
    for (final fixture in targets) {
      await router.registerReadySession(
        target: fixture.target,
        profile: fixture.profile,
        transport: fixture.transport,
      );
    }
    final arbitrator = BleSignalArbitrator.forRouter(router)
      ..replaceOutputTargets(targets.map((fixture) => fixture.target));
    return RouterSignalArbitratorHarness._(
      router: router,
      arbitrator: arbitrator,
      targets: List<RouterSignalTargetFixture>.unmodifiable(targets),
    );
  }

  final BleDeviceOutputRouter router;
  final BleSignalArbitrator arbitrator;
  final List<RouterSignalTargetFixture> targets;

  Future<void> dispose() async {
    arbitrator.dispose();
    await router.dispose();
  }
}

class RouterSignalTargetFixture {
  const RouterSignalTargetFixture({
    required this.target,
    required this.profile,
    required this.transport,
  });

  final BleDeviceOutputTarget target;
  final BleDeviceProfile profile;
  final BleDeviceOutputTransport transport;
}
