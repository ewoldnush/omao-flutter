/// Business-visible lifecycle state for a logical Device connection.
///
/// This intentionally collapses BLE transport-only phases into the states
/// that Feature code can act on.
enum DeviceConnectionState {
  offline,
  connecting,
  ready,
  reconnecting,
  disconnecting,
}
