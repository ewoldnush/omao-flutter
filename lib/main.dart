import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'core/error/client_error_reporter.dart';
import 'core/storage/app_storage.dart';

void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      ClientErrorReporter.install();
      AppStorage.init();
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      runApp(const ProviderScope(child: OmaoApp()));
    },
    (error, stackTrace) {
      ClientErrorReporter.reportUncaught(error, stackTrace);
      FlutterError.presentError(
        FlutterErrorDetails(exception: error, stack: stackTrace),
      );
    },
  );
}
