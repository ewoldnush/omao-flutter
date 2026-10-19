import 'package:dio/dio.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../data/controller_waveform_config_codec.dart';
import '../../domain/models/waveform.dart';

/// Fetches and transport-decodes remote favorite waveform configurations.
///
/// This component deliberately has no user-storage dependency. In particular,
/// it does not resolve official keys against the local catalog, compare a
/// remote payload with local data, or write sync state. Those operations need
/// a current session and user database and belong to the sync coordinator.
class RemoteWaveformConfigFetcher {
  RemoteWaveformConfigFetcher({required ApiClient apiClient})
    : _apiClient = apiClient;

  final ApiClient _apiClient;

  Future<RemoteWaveformConfigFetchBatch> fetch(
    RemoteWaveformConfigFetchRequest request,
  ) async {
    final outcomes = await Future.wait(request.channels.map(_fetchChannel));
    return RemoteWaveformConfigFetchBatch(outcomes);
  }

  Future<RemoteWaveformConfigFetchOutcome> _fetchChannel(
    WaveformChannel channel,
  ) async {
    try {
      final response = await _apiClient.get(_endpointFor(channel));
      final slots = ControllerWaveformConfigCodec.decodeRemoteSlots(
        channel: channel,
        response: response,
      );
      if (slots == null) {
        return RemoteWaveformConfigFetchFailure(
          channel: channel,
          kind: RemoteWaveformConfigFetchFailureKind.invalidPayload,
          diagnostics: const ['Remote configuration payload is invalid.'],
        );
      }
      return RemoteWaveformConfigFetchSuccess(
        channel: channel,
        payload: RemoteWaveformConfigPayload(channel: channel, slots: slots),
      );
    } on DioException catch (error) {
      return RemoteWaveformConfigFetchFailure(
        channel: channel,
        kind:
            error.type == DioExceptionType.badResponse
                ? RemoteWaveformConfigFetchFailureKind.malformedResponse
                : RemoteWaveformConfigFetchFailureKind.transport,
        diagnostics: [error.toString()],
      );
    } on FormatException catch (error) {
      return RemoteWaveformConfigFetchFailure(
        channel: channel,
        kind: RemoteWaveformConfigFetchFailureKind.malformedResponse,
        diagnostics: [error.toString()],
      );
    } catch (error) {
      return RemoteWaveformConfigFetchFailure(
        channel: channel,
        kind: RemoteWaveformConfigFetchFailureKind.unexpected,
        diagnostics: [error.toString()],
      );
    }
  }

  String _endpointFor(WaveformChannel channel) => switch (channel) {
    WaveformChannel.swing => ApiEndpoints.querySwing,
    WaveformChannel.vibration => ApiEndpoints.queryVibration,
  };
}

class RemoteWaveformConfigFetchRequest {
  RemoteWaveformConfigFetchRequest({
    required Iterable<WaveformChannel> channels,
  }) : channels = List.unmodifiable({...channels}) {
    if (this.channels.isEmpty) {
      throw ArgumentError.value(channels, 'channels', 'must not be empty');
    }
  }

  final List<WaveformChannel> channels;
}

class RemoteWaveformConfigFetchBatch {
  RemoteWaveformConfigFetchBatch(
    Iterable<RemoteWaveformConfigFetchOutcome> outcomes,
  ) : outcomesByChannel = Map.unmodifiable({
        for (final outcome in outcomes) outcome.channel: outcome,
      });

  final Map<WaveformChannel, RemoteWaveformConfigFetchOutcome>
  outcomesByChannel;

  RemoteWaveformConfigFetchOutcome operator [](WaveformChannel channel) =>
      outcomesByChannel[channel]!;
}

sealed class RemoteWaveformConfigFetchOutcome {
  const RemoteWaveformConfigFetchOutcome({required this.channel});

  final WaveformChannel channel;
}

class RemoteWaveformConfigFetchSuccess
    extends RemoteWaveformConfigFetchOutcome {
  const RemoteWaveformConfigFetchSuccess({
    required super.channel,
    required this.payload,
  });

  final RemoteWaveformConfigPayload payload;
}

class RemoteWaveformConfigFetchFailure
    extends RemoteWaveformConfigFetchOutcome {
  RemoteWaveformConfigFetchFailure({
    required super.channel,
    required this.kind,
    required Iterable<String> diagnostics,
  }) : diagnostics = List.unmodifiable(diagnostics);

  final RemoteWaveformConfigFetchFailureKind kind;
  final List<String> diagnostics;
}

enum RemoteWaveformConfigFetchFailureKind {
  transport,
  malformedResponse,
  invalidPayload,
  unexpected,
}

/// A decoded remote payload that has not yet been associated with local rows.
class RemoteWaveformConfigPayload {
  RemoteWaveformConfigPayload({
    required this.channel,
    required Iterable<DecodedWaveformSlot> slots,
  }) : slots = List.unmodifiable(slots);

  final WaveformChannel channel;
  final List<DecodedWaveformSlot> slots;
}
