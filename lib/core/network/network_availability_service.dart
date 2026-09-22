import 'package:connectivity_plus/connectivity_plus.dart';

/// A transport-availability hint, not proof that an API request will succeed.
/// Consumers must keep durable work queued when the subsequent request fails.
abstract interface class NetworkAvailabilityService {
  Stream<void> get onNetworkAvailable;
}

class ConnectivityNetworkAvailabilityService
    implements NetworkAvailabilityService {
  ConnectivityNetworkAvailabilityService({Connectivity? connectivity})
    : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  @override
  Stream<void> get onNetworkAvailable => _connectivity.onConnectivityChanged
      .map(
        (results) => results.any((result) => result != ConnectivityResult.none),
      )
      .distinct()
      .where((available) => available)
      .map((_) {});
}
