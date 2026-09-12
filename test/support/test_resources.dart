import 'dart:async';
import 'dart:io';

import 'package:riverpod/riverpod.dart';

/// Owns resources created by one test and disposes them in reverse order.
///
/// Use this for provider containers, temporary directories, databases, stream
/// subscriptions, and other resources that must not leak into the next test.
class TestResources {
  final List<FutureOr<void> Function()> _cleanups = [];
  var _disposed = false;

  T own<T>(T resource, FutureOr<void> Function(T resource) dispose) {
    _ensureActive();
    _cleanups.add(() => dispose(resource));
    return resource;
  }

  void addCleanup(FutureOr<void> Function() cleanup) {
    _ensureActive();
    _cleanups.add(cleanup);
  }

  ProviderContainer providerContainer({List<Override> overrides = const []}) {
    return own(ProviderContainer(overrides: overrides), (container) {
      container.dispose();
    });
  }

  Future<Directory> temporaryDirectory(
    String prefix, {
    Directory? parent,
  }) async {
    _ensureActive();
    final directory = await (parent ?? Directory.systemTemp).createTemp(prefix);
    return own<Directory>(directory, (directory) async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    Object? firstError;
    StackTrace? firstStackTrace;
    for (final cleanup in _cleanups.reversed) {
      try {
        await cleanup();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }
    _cleanups.clear();
    if (firstError != null) Error.throwWithStackTrace(firstError, firstStackTrace!);
  }

  void _ensureActive() {
    if (_disposed) throw StateError('TestResources 已释放');
  }
}
