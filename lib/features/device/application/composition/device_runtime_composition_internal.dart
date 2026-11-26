import 'package:flutter_riverpod/flutter_riverpod.dart';

part 'device_runtime_scope.part.dart';

/// The sole composition-issued identity for one Device runtime.
///
/// Consumers may carry and compare this token with [identical], but cannot
/// construct a replacement because its constructor is private to this library.
final deviceRuntimeScopeProvider = Provider<DeviceRuntimeScopeToken>(
  (_) => _issueRuntimeScopeToken(),
);

DeviceRuntimeScopeToken _issueRuntimeScopeToken() =>
    DeviceRuntimeScopeToken._();
