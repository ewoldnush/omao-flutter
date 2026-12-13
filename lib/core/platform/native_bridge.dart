import 'dart:async';

import 'package:flutter/services.dart';

import '../logging/app_logger.dart';
import 'unity_host_protocol.dart';
import 'unity_message.dart';
import 'story_data_dispatch.dart';

export 'unity_host_protocol.dart' show UnityHostHandshake;

/// MethodChannel bridge for native platform communication.
class NativeBridge {
  static const _channel = MethodChannel('com.omao/native');
  static const _unityChannel = MethodChannel('com.omao/unity');
  static Future<Map<String, dynamic>?>? _admissionInFlight;
  static final _admissionObservers = <void Function()>{};
  static void Function() observeAdmissionSlot(void Function() observer) {
    _admissionObservers.add(observer);
    return () => _admissionObservers.remove(observer);
  }
  static void _notifyAdmissionSlot() {
    for (final observer in List.of(_admissionObservers)) { try { observer(); } catch (_) {} }
  }
  static Object? _storyDispatchSlot;
  static int _storyDispatchSequence = 0;
  static int? nextStoryDispatchSequence() {
    if (_storyDispatchSequence >= 0x7fffffffffffffff) return null;
    return ++_storyDispatchSequence;
  }
  static final _entryIncarnations = <String, String>{};
  static final _entryTokens = <String, int>{};
  static final _queryingEntries = <String>{};
  static final _cancelledQueries = <String>{};

  Future<Map<String, dynamic>> _queryAdmission() async {
    if (_admissionInFlight != null) {
      throw PlatformException(code: 'host_state_unknown');
    }
    final request = _channel.invokeMapMethod<String, dynamic>(
      'queryUnityHostAdmission',
    );
    _admissionInFlight = request;
    _notifyAdmissionSlot();
    unawaited(
      request.then<void>(
        (_) {
          if (identical(_admissionInFlight, request)) { _admissionInFlight = null; _notifyAdmissionSlot(); }
        },
        onError: (Object _, StackTrace __) {
          if (identical(_admissionInFlight, request)) { _admissionInFlight = null; _notifyAdmissionSlot(); }
        },
      ),
    );
    final evidence = await request.timeout(const Duration(seconds: 2));
    if (evidence == null ||
        evidence['status'] != 'idle' ||
        evidence['nativeIncarnation'] is! String ||
        (evidence['nativeIncarnation'] as String).isEmpty ||
        evidence['admissionRevision'] is! int ||
        (evidence['admissionRevision'] as int) < 0) {
      throw PlatformException(code: 'host_admission_rejected');
    }
    return evidence;
  }

  /// Read-only; a timed-out underlying request keeps the shared query slot.
  Future<UnityHostAdmissionEvidence> queryUnityHostAdmission() async {
    final evidence = await _queryAdmission();
    return UnityHostAdmissionEvidence(
      nativeIncarnation: evidence['nativeIncarnation'] as String,
      admissionRevision: evidence['admissionRevision'] as int,
    );
  }

  /// Uses the original query evidence; native atomically rechecks it at begin.
  Future<UnityHostHandshake> beginUnityVisitWithAdmission(
      String entryOperationId, UnityHostAdmissionEvidence evidence) async {
    final request = UnityHostEntryRequest(entryOperationId);
    if (evidence.nativeIncarnation.isEmpty || evidence.admissionRevision < 0) {
      throw PlatformException(code: 'host_admission_rejected');
    }
    _entryIncarnations[entryOperationId] = evidence.nativeIncarnation;
    Map<String, dynamic>? result;
    try {
      result = await _channel.invokeMapMethod<String, dynamic>('beginUnityVisit', {
        ...request.toMap(), 'nativeIncarnation': evidence.nativeIncarnation,
        'admissionRevision': evidence.admissionRevision,
      });
    } on PlatformException catch (error) {
      if (error.code == 'host_admission_rejected' &&
          _entryIncarnations[entryOperationId] == evidence.nativeIncarnation) {
        _entryIncarnations.remove(entryOperationId);
        _entryTokens.remove(entryOperationId);
      }
      rethrow;
    }
    if (result == null) throw const FormatException('Invalid Unity host handshake');
    final handshake = UnityHostHandshake.fromMap(result,
      expectedEntryOperationId: request.entryOperationId);
    if (_entryIncarnations[entryOperationId] == evidence.nativeIncarnation) {
      _entryTokens[entryOperationId] = handshake.hostVisitToken;
    }
    return handshake;
  }

  /// Reserves a host cycle before Unity is started. The returned token is
  /// host-generated and must be checked against the local entry operation.
  Future<UnityHostHandshake> beginUnityVisit(String entryOperationId) async {
    final request = UnityHostEntryRequest(entryOperationId);
    _queryingEntries.add(entryOperationId);
    late final Map<String, dynamic> evidence;
    try {
      evidence = await _queryAdmission();
      if (_cancelledQueries.contains(entryOperationId)) {
        throw PlatformException(code: 'host_entry_cancelled');
      }
    } finally {
      _queryingEntries.remove(entryOperationId);
      _cancelledQueries.remove(entryOperationId);
    }
    _entryIncarnations[entryOperationId] =
        evidence['nativeIncarnation'] as String;
    final result = await _channel
        .invokeMapMethod<String, dynamic>('beginUnityVisit', {
          ...request.toMap(),
          'nativeIncarnation': evidence['nativeIncarnation'],
          'admissionRevision': evidence['admissionRevision'],
        });
    if (result == null) {
      throw const FormatException('Invalid Unity host handshake');
    }
    final handshake = UnityHostHandshake.fromMap(
      result,
      expectedEntryOperationId: request.entryOperationId,
    );
    if (_entryIncarnations[entryOperationId] == evidence['nativeIncarnation']) {
      _entryTokens[entryOperationId] = handshake.hostVisitToken;
    }
    return handshake;
  }

  Future<UnityHostTerminalResult> finishUnityVisit(
    String entryOperationId, {
    required bool notifyUnity,
    String reason = 'unknown',
  }) async {
    final wasQuerying = _queryingEntries.contains(entryOperationId);
    if (wasQuerying) _cancelledQueries.add(entryOperationId);
    final incarnation = _entryIncarnations[entryOperationId];
    if (incarnation == null) {
      return UnityHostTerminalResult(
        notification: 'skipped',
        hostState: wasQuerying ? 'ended' : 'unknown',
      );
    }
    final result = await _channel
        .invokeMapMethod<String, dynamic>('finishUnityVisit', {
          'entryOperationId': entryOperationId,
          'nativeIncarnation': incarnation,
          'hostVisitToken': _entryTokens[entryOperationId],
          'notifyUnity': notifyUnity,
          'reason': reason,
        });
    final notification = result?['notification'];
    final hostState = result?['hostState'];
    if (!const {
          'relayed',
          'skipped',
          'failed',
          'stale',
          'unknown',
        }.contains(notification) ||
        !const {'ended', 'returning', 'unknown'}.contains(hostState)) {
      throw const FormatException('Invalid Unity terminal result');
    }
    if (_entryIncarnations[entryOperationId] == incarnation) {
      _entryIncarnations.remove(entryOperationId);
      _entryTokens.remove(entryOperationId);
    }
    return UnityHostTerminalResult(
      notification: notification as String,
      hostState: hostState as String,
    );
  }

  Future<void> cancelUnityVisit(String entryOperationId) async {
    if (_queryingEntries.contains(entryOperationId)) {
      _cancelledQueries.add(entryOperationId);
    }
    final incarnation = _entryIncarnations[entryOperationId];
    if (incarnation == null) return;
    await _channel.invokeMethod<void>('cancelUnityVisit', {
      ...UnityHostEntryRequest(entryOperationId).toMap(),
      'nativeIncarnation': incarnation,
    });
    if (_entryIncarnations[entryOperationId] == incarnation) {
      _entryIncarnations.remove(entryOperationId);
      _entryTokens.remove(entryOperationId);
    }
  }

  /// Displays the exact host cycle reserved by [beginUnityVisit].
  Future<void> showUnityVisit(String entryOperationId) {
    final incarnation = _entryIncarnations[entryOperationId];
    if (incarnation == null) {
      throw PlatformException(code: 'host_entry_cancelled');
    }
    return _channel.invokeMethod<void>('showUnityVisit', {
      ...UnityHostEntryRequest(entryOperationId).toMap(),
      'nativeIncarnation': incarnation,
    });
  }

  /// Registers a scene generation under the original native reservation.
  /// The response proves only that the native rejection gate was advanced.
  Future<bool> advanceStorySceneGeneration(String entryOperationId, int generation) async {
    final incarnation = _entryIncarnations[entryOperationId];
    final token = _entryTokens[entryOperationId];
    if (incarnation == null || token == null || generation <= 0) return false;
    final response = await _channel.invokeMapMethod<String, dynamic>(
      'advanceStorySceneGeneration', {
        'entryOperationId': entryOperationId,
        'nativeIncarnation': incarnation,
        'hostVisitToken': token,
        'sceneGeneration': generation,
      },
    );
    return response != null && response['status'] == 'registered' &&
        response['entryOperationId'] == entryOperationId &&
        response['nativeIncarnation'] == incarnation &&
        response['hostVisitToken'] == token && response['sceneGeneration'] == generation &&
        _entryIncarnations[entryOperationId] == incarnation && _entryTokens[entryOperationId] == token;
  }

  /// The returned outcome describes native relay evidence, never Unity consumption.
  Future<StoryDataDispatchResult> relayStorySceneMessage(String entryOperationId, int generation,
      int dispatchSequence, UnityMessage message) =>
      _relayStoryData(entryOperationId, generation, dispatchSequence, message, StoryDataScope.scene);

  Future<StoryDataDispatchResult> relayStoryCatalogMessage(String entryOperationId,
      int dispatchSequence, UnityMessage message) =>
      _relayStoryData(entryOperationId, 0, dispatchSequence, message, StoryDataScope.catalog);

  Future<StoryDataDispatchResult> _relayStoryData(String entryOperationId, int generation,
      int dispatchSequence, UnityMessage message, StoryDataScope scope) async {
    final incarnation = _entryIncarnations[entryOperationId];
    final token = _entryTokens[entryOperationId];
    final operationId = '$entryOperationId:$dispatchSequence';
    var platformSubmitted = false;
    StoryDataDispatchResult result(StoryDataRelayOutcome outcome) => StoryDataDispatchResult(
      entryOperationId: entryOperationId, nativeIncarnation: incarnation,
      hostVisitToken: token, sceneGeneration: generation, dispatchSequence: dispatchSequence,
      dispatchOperationId: operationId, messageType: message.type, outcome: outcome, scope: scope,
      platformSubmitted: platformSubmitted,
    );
    final allowedTypes = scope == StoryDataScope.scene
        ? {FlutterToUnityMessages.enterScene, FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress}
        : {FlutterToUnityMessages.userProgress, FlutterToUnityMessages.restoreUnlockProgress};
    if (incarnation == null || token == null || dispatchSequence <= 0 ||
        (scope == StoryDataScope.scene ? generation <= 0 : generation != 0) ||
        !allowedTypes.contains(message.type)) {
      return result(StoryDataRelayOutcome.notAttempted);
    }
    if (_storyDispatchSlot != null) return result(StoryDataRelayOutcome.busy);
    final slot = Object();
    _storyDispatchSlot = slot;
    try {
      platformSubmitted = true;
      final response = await _unityChannel.invokeMapMethod<String, dynamic>('relayStorySceneMessage', {
        'entryOperationId': entryOperationId, 'nativeIncarnation': incarnation,
        'hostVisitToken': token, 'sceneGeneration': generation, 'scope': scope.name,
        'dispatchSequence': dispatchSequence, 'dispatchOperationId': operationId,
        'message': message.toJson(),
      });
      if (response == null || response['entryOperationId'] != entryOperationId ||
          response['nativeIncarnation'] != incarnation || response['hostVisitToken'] != token ||
          response['sceneGeneration'] != generation || response['dispatchSequence'] != dispatchSequence ||
          response['dispatchOperationId'] != operationId || response['scope'] != scope.name) {
        return result(StoryDataRelayOutcome.unknown);
      }
      switch (response['status']) {
        case 'relayed': return result(StoryDataRelayOutcome.relayed);
        case 'busy': return result(StoryDataRelayOutcome.busy);
        case 'in_progress': return result(StoryDataRelayOutcome.inProgress);
        case 'identity_conflict': return result(StoryDataRelayOutcome.identityConflict);
        case 'retired_unknown': return result(StoryDataRelayOutcome.retiredUnknown);
        case 'invalid_host':
        case 'invalid_generation':
        case 'not_registered':
        case 'not_ready':
        case 'stale': return result(StoryDataRelayOutcome.rejected);
        default: return result(StoryDataRelayOutcome.unknown);
      }
    } catch (_) {
      // Platform exceptions can occur after native invoked Unity.
      return result(StoryDataRelayOutcome.unknown);
    } finally {
      if (identical(_storyDispatchSlot, slot)) _storyDispatchSlot = null;
    }
  }

  Future<void> switchToUnity() async {
    await _channel.invokeMethod('switchToUnity');
  }

  Future<void> switchToFlutter() async {
    await _channel.invokeMethod('switchToFlutter');
  }

  Future<void> initUnityEngine() async {
    await _channel.invokeMethod('initUnityEngine');
  }

  /// Attempts the optional startup prewarm without blocking Flutter startup.
  ///
  /// Explicit story-entry flows keep using [initUnityEngine], so they can turn
  /// a native failure into a user-visible, retryable error. Startup prewarm is
  /// only an optimization and must degrade when the host channel is absent.
  Future<bool> tryInitUnityEngine() async {
    try {
      await initUnityEngine();
      return true;
    } on MissingPluginException catch (error, stackTrace) {
      AppLogger().warning('Unity prewarm is unavailable on this platform.');
      AppLogger().debug('$error\n$stackTrace');
      return false;
    } on PlatformException catch (error, stackTrace) {
      AppLogger().warning(
        'Unity prewarm failed: ${error.message ?? error.code}',
      );
      AppLogger().debug('$stackTrace');
      return false;
    }
  }

  Future<void> destroyUnityEngine() async {
    await _channel.invokeMethod('destroyUnityEngine');
  }
}
