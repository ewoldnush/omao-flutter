import 'unity_message.dart';

String _entryId(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid Unity entry operation identity');
  }
  return value;
}

int _identity(Object? value, String field) {
  if (value is! int || value < 0) {
    throw FormatException('Invalid Unity host $field');
  }
  return value;
}

bool _boolean(Object? value, String field) {
  if (value is! bool) throw FormatException('Invalid Unity host $field');
  return value;
}

/// Shared entry/cancellation identity; never contains a fabricated host token.
final class UnityHostEntryRequest {
  UnityHostEntryRequest(String entryOperationId)
    : entryOperationId = _entryId(entryOperationId);

  final String entryOperationId;
  Map<String, Object> toMap() => {'entryOperationId': entryOperationId};
}

final class UnityHostHandshake {
  const UnityHostHandshake({
    required this.entryOperationId,
    required this.hostVisitToken,
    required this.canRelay,
  });

  factory UnityHostHandshake.fromMap(
    Map<Object?, Object?> map, {
    required String expectedEntryOperationId,
  }) {
    final expected = _entryId(expectedEntryOperationId);
    final entry = _entryId(map['entryOperationId']);
    if (entry != expected) throw const FormatException('Mismatched Unity entry');
    return UnityHostHandshake(
      entryOperationId: entry,
      hostVisitToken: _identity(map['hostVisitToken'], 'hostVisitToken'),
      canRelay: _boolean(map['canRelay'], 'canRelay'),
    );
  }

  final String entryOperationId;
  final int hostVisitToken;
  final bool canRelay;
}

/// Internal versioned state; the two Unity payloads keep their original shape.
final class UnityHostStateEnvelope {
  UnityHostStateEnvelope({
    required int hostVisitToken,
    required int availabilityRevision,
    required int attemptId,
    required int closedSyncGeneration,
    required int gateGeneration,
    required this.canAcceptStart,
    required this.connected,
    required this.enabled,
    this.deviceModel,
    this.resync = false,
  }) : hostVisitToken = _identity(hostVisitToken, 'hostVisitToken'),
       availabilityRevision = _identity(availabilityRevision, 'availabilityRevision'),
       attemptId = _identity(attemptId, 'attemptId'),
       closedSyncGeneration = _identity(closedSyncGeneration, 'closedSyncGeneration'),
       gateGeneration = _identity(gateGeneration, 'gateGeneration');

  final int hostVisitToken;
  final int availabilityRevision;
  final int attemptId;
  final int closedSyncGeneration;
  final int gateGeneration;
  final bool canAcceptStart;
  final bool connected;
  final bool enabled;
  final String? deviceModel;
  final bool resync;

  Map<String, Object?> toMap() => {
    'hostVisitToken': hostVisitToken,
    'availabilityRevision': availabilityRevision,
    'attemptId': attemptId,
    'closedSyncGeneration': closedSyncGeneration,
    'gateGeneration': gateGeneration,
    'canAcceptStart': canAcceptStart,
    'resync': resync,
    'bluetoothState': UnityMessage(
      type: FlutterToUnityMessages.bluetoothState,
      data: {'connected': connected, 'deviceModel': deviceModel},
    ).toJson(),
    'bluetoothToggle': UnityMessage(
      type: FlutterToUnityMessages.bluetoothToggle,
      data: {'enabled': enabled},
    ).toJson(),
  };
}

enum UnityHostSubmissionStatus { queued, stale, dropped, failed }

/// Receipt for one specific submission, not proof that Unity consumed it.
final class UnityHostSubmissionResult {
  const UnityHostSubmissionResult({
    required this.hostVisitToken,
    required this.availabilityRevision,
    required this.attemptId,
    required this.status,
  });

  factory UnityHostSubmissionResult.fromMap(
    Map<Object?, Object?> map, {
    required UnityHostStateEnvelope expected,
  }) {
    final raw = map['status'];
    final statuses = UnityHostSubmissionStatus.values.where((value) => value.name == raw);
    if (statuses.isEmpty) throw const FormatException('Invalid Unity submission status');
    final host = _identity(map['hostVisitToken'], 'hostVisitToken');
    final revision = _identity(map['availabilityRevision'], 'availabilityRevision');
    final attempt = _identity(map['attemptId'], 'attemptId');
    if (host != expected.hostVisitToken ||
        revision != expected.availabilityRevision ||
        attempt != expected.attemptId) {
      throw const FormatException('Mismatched Unity submission identity');
    }
    return UnityHostSubmissionResult(
      hostVisitToken: host,
      availabilityRevision: revision,
      attemptId: attempt,
      status: statuses.single,
    );
  }

  final int hostVisitToken;
  final int availabilityRevision;
  final int attemptId;
  final UnityHostSubmissionStatus status;
}

enum UnityHostEventType { hostState, relayCompleted, relayFailed }

/// Host state and relay events carry identities fixed by the native host.
final class UnityHostEvent {
  const UnityHostEvent._({
    required this.type,
    required this.entryOperationId,
    required this.hostVisitToken,
    this.canRelay,
    this.availabilityRevision,
    this.attemptId,
    this.closedSyncGeneration,
  });

  factory UnityHostEvent.fromMap(Map<Object?, Object?> map) {
    final types = UnityHostEventType.values.where((value) => value.name == map['type']);
    if (types.isEmpty) throw const FormatException('Invalid Unity host event');
    final type = types.single;
    final isHostState = type == UnityHostEventType.hostState;
    return UnityHostEvent._(
      type: type,
      entryOperationId: _entryId(map['entryOperationId']),
      hostVisitToken: _identity(map['hostVisitToken'], 'hostVisitToken'),
      canRelay: isHostState ? _boolean(map['canRelay'], 'canRelay') : null,
      availabilityRevision: isHostState ? null : _identity(map['availabilityRevision'], 'availabilityRevision'),
      attemptId: isHostState ? null : _identity(map['attemptId'], 'attemptId'),
      closedSyncGeneration: isHostState ? null : _identity(map['closedSyncGeneration'], 'closedSyncGeneration'),
    );
  }

  final UnityHostEventType type;
  final String entryOperationId;
  final int hostVisitToken;
  final bool? canRelay;
  final int? availabilityRevision;
  final int? attemptId;
  final int? closedSyncGeneration;
}
