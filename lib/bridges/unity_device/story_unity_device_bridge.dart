/// Story's identity for one account-scoped Unity visit.
final class UnityDeviceVisit {
  const UnityDeviceVisit({
    required this.sessionGeneration,
    required this.token,
  });

  final int sessionGeneration;
  final int token;
}

/// Story-facing operations and read-only playback projection.
///
/// Device sessions, grants and output resources remain private to the Bridge.
abstract interface class StoryUnityDeviceBridge {
  bool beginVisit(UnityDeviceVisit visit, {int? startupDeadlineMs});
  bool confirmShown(UnityDeviceVisit visit);
  bool nextStory(UnityDeviceVisit visit);
  bool requestResync(UnityDeviceVisit visit);
  bool endVisit(UnityDeviceVisit visit);

  bool get connected;
  bool get playbackEnabled;
}
