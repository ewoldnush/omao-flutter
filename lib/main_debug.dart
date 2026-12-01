import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/error/client_error_reporter.dart';
import 'core/storage/app_storage.dart';
import 'features/controller/application/providers/controller_product_providers.dart';
import 'features/controller/presentation/models/controller_product.dart';

/// Local-debug entry point.
///
/// It only makes the controller entry regard OMAO-ONE and OMAO-MIO as
/// previously connected, so local debugging can reach both controller pages
/// after hot restart or reinstall. It neither writes product history to the
/// database nor simulates a BLE connection; BLE-dependent controls remain
/// governed by the real connection state.
List<Override> debugControllerEntryOverrides() => [
  connectedControllerProductsProvider.overrideWith(
    (ref) async => const [ControllerProduct.omaoOne, ControllerProduct.omaoMio],
  ),
];

void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      ClientErrorReporter.install();
      AppStorage.init();
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      runApp(
        ProviderScope(
          overrides: debugControllerEntryOverrides(),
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
