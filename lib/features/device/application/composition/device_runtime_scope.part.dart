part of 'device_runtime_composition_internal.dart';

final class DeviceRuntimeScopeToken {
  DeviceRuntimeScopeToken._() : _identityNonce = Object();

  // Prevents future accidental const/value canonicalization.
  final Object _identityNonce;
}
