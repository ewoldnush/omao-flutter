import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/error/client_error_reporter.dart';
import 'core/storage/app_storage.dart';
import 'features/device/application/providers/device_binding_providers.dart';
import 'features/device/domain/models/device_binding.dart';

/// Local-debug entry point.
///
/// It only makes the controller entry regard a virtual device as previously
/// bound, so local debugging can reach the waveform menus after hot restart or
/// reinstall. It neither writes a binding to the database nor simulates a BLE
/// connection; BLE-dependent controls remain governed by the real connection
/// state.
void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      ClientErrorReporter.install();
      AppStorage.init();
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      runApp(
        ProviderScope(
          overrides: [
            activeDeviceBindingsProvider.overrideWith(
              (ref) async => <DeviceBinding>[
                DeviceBinding(
                  deviceId: 'debug-controller-device',
                  logicalDeviceId: 'debug-controller-logical-device',
                  profileId: 'debug.profile',
                  deviceName: 'Debug OMAO',
                  boundAt: DateTime.fromMillisecondsSinceEpoch(0),
                  identityStatus: DeviceBindingIdentityStatus.resolved,
                ),
              ],
            ),
          ],
          child: const OmaoApp(),
        ),
      );
    },
    (error, stackTrace) {
      ClientErrorReporter.reportUncaught(error, stackTrace);
      FlutterError.presentError(
        FlutterErrorDetails(exception: error, stack: stackTrace),
      );
    },
  );
}
