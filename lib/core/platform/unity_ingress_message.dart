import 'unity_message.dart';

/// A message and the Dart monotonic timestamp fixed at platform callback entry.
/// The timestamp is meaningful only with the clock instance used to create it.
final class UnityIngressMessage {
  const UnityIngressMessage({
    required this.message,
    required this.dartReceivedAtMs,
    this.nativeEvidence,
  });

  final UnityMessage message;
  final int dartReceivedAtMs;
  final UnityNativeIngressEvidence? nativeEvidence;
}

/// Host observations captured together before asynchronous forwarding.
final class UnityNativeIngressEvidence {
  const UnityNativeIngressEvidence({
    required this.ingressSequence,
    required this.hostVisitToken,
    required this.gateGeneration,
    required this.allowedAtIngress,
    required this.closedSyncGeneration,
    required this.relayedRevision,
  });

  final int ingressSequence;
  final int hostVisitToken;
  final int? gateGeneration;
  final bool allowedAtIngress;
  final int? closedSyncGeneration;
  final int? relayedRevision;

  static UnityNativeIngressEvidence? fromMap(Object? value) {
    if (value is! Map) return null;
    final sequence = value['ingressSequence'];
    final host = value['hostVisitToken'];
    final gate = value['gateGeneration'];
    final allowed = value['allowedAtIngress'];
    final sync = value['closedSyncGeneration'];
    final revision = value['relayedRevision'];
    if (sequence is! int ||
        sequence < 0 ||
        host is! int ||
        host < 0 ||
        (gate != null && (gate is! int || gate < 0)) ||
        allowed is! bool ||
        (sync != null && (sync is! int || sync < 0)) ||
        (revision != null && (revision is! int || revision < 0)))
      return null;
    return UnityNativeIngressEvidence(
      ingressSequence: sequence,
      hostVisitToken: host,
      gateGeneration: gate as int?,
      allowedAtIngress: allowed,
      closedSyncGeneration: sync as int?,
      relayedRevision: revision as int?,
    );
  }
}
