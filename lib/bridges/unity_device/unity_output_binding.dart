import '../../features/device/application/control/device_control_actions.dart';

/// The exact grant selected for one playback generation.
final class UnityOutputBinding {
  const UnityOutputBinding({
    required this.playbackGeneration,
    required this.grant,
  });

  final int playbackGeneration;
  final DeviceOutputGrant grant;
}

/// An immutable selection captured synchronously for one incoming message.
/// Installation and validation of grants remain the preparation coordinator's
/// responsibility; taking a snapshot does not grant permission to output.
final class UnityOutputBindingSnapshot {
  UnityOutputBindingSnapshot({
    required this.dartReceivedAtMs,
    required Iterable<UnityOutputBinding> bindings,
  }) : bindings = List.unmodifiable(bindings);

  final int dartReceivedAtMs;
  final List<UnityOutputBinding> bindings;
}

/// Synchronous per-visit binding registry. The caller must check the session,
/// capability and executor before installing a grant.
final class UnityOutputBindingRegistry {
  final Map<String, _ObservedBinding> _bindings = {};

  bool install({
    required UnityOutputBinding binding,
    required DeviceOutputControlState state,
  }) {
    final grant = binding.grant;
    if (grant.owner != DeviceOutputOwner.story || !state.isActive(grant)) {
      return false;
    }
    final old = _bindings[grant.target.key];
    if (old != null &&
        (state.revision < old.revision ||
            (state.revision == old.revision &&
                !identical(old.binding.grant.id, grant.id)))) {
      return false;
    }
    _bindings[grant.target.key] = _ObservedBinding(binding, state.revision);
    return true;
  }

  void observe({
    required DeviceOutputGrant grant,
    required DeviceOutputControlState state,
  }) {
    final current = _bindings[grant.target.key];
    if (current == null ||
        !identical(current.binding.grant.id, grant.id) ||
        state.target != grant.target ||
        state.revision < current.revision) {
      return;
    }
    if (!state.isActive(grant)) {
      _bindings.remove(grant.target.key);
    } else {
      _bindings[grant.target.key] = _ObservedBinding(
        current.binding,
        state.revision,
      );
    }
  }

  UnityOutputBindingSnapshot capture(int dartReceivedAtMs) =>
      UnityOutputBindingSnapshot(
        dartReceivedAtMs: dartReceivedAtMs,
        bindings: _bindings.values.map((value) => value.binding),
      );

  void clear() => _bindings.clear();

  void remove(DeviceOutputGrant grant) {
    final current = _bindings[grant.target.key];
    if (current != null && identical(current.binding.grant.id, grant.id)) {
      _bindings.remove(grant.target.key);
    }
  }

  bool contains(UnityOutputBinding binding) =>
      identical(_bindings[binding.grant.target.key]?.binding, binding);

  /// Removes only bindings for which the current exact session is invalid.
  void retainWhere(bool Function(UnityOutputBinding binding) retain) {
    _bindings.removeWhere((_, value) => !retain(value.binding));
  }
}

final class _ObservedBinding {
  const _ObservedBinding(this.binding, this.revision);

  final UnityOutputBinding binding;
  final int revision;
}
