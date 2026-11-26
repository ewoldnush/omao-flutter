/// Core-owned lifetime proof for one logical output generation.
///
/// The callback is notification-only: Device owns the grant state and
/// decides how a physical write failure changes its control state.
final class BleOutputDispatch {
  const BleOutputDispatch({
    required this.generation,
    required this.isStillCurrent,
    required this.onWriteFailed,
  });

  final int generation;
  final bool Function() isStillCurrent;
  final void Function() onWriteFailed;
}
