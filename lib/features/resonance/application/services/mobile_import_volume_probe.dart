import 'dart:io';

import 'package:flutter/services.dart';

import '../../domain/models/import_space_budget.dart';
import '../../domain/services/import_budget_arithmetic.dart';

/// A single filesystem is supported until a shared capacity pool or independent
/// backing for distinct filesystems can be proven by the platform adapter.
class MobileImportVolumeProbe implements ImportVolumeProbe {
  MobileImportVolumeProbe({MethodChannel? channel, bool Function()? isMobile})
    : _channel = channel ?? const MethodChannel('com.omao/import_space'),
      _isMobile = isMobile ?? (() => Platform.isAndroid || Platform.isIOS);

  final MethodChannel _channel;
  final bool Function() _isMobile;
  final Map<String, String> _directories = {};
  String? _knownVolume;

  @override
  Future<ImportVolumeObservation> observeDirectory(String directory) async {
    if (!_isMobile() || directory.isEmpty) {
      throw const ImportBudgetObservationUnavailable();
    }
    try {
      final value = await _channel.invokeMapMethod<Object?, Object?>(
        'observeDirectory',
        {'path': directory},
      );
      final key = value?['volumeKey'];
      final free = value?['availableBytes'];
      if (key is! String || key.isEmpty || free is! int) {
        throw const ImportBudgetObservationUnavailable();
      }
      ImportBudgetArithmetic.value(BigInt.from(free));
      if (_knownVolume != null && _knownVolume != key) {
        throw const ImportBudgetObservationUnavailable();
      }
      _knownVolume = key;
      _directories[key] = directory;
      return ImportVolumeObservation(
        volumeKey: key,
        poolKey: 'mobile-conservative-pool',
        availableBytes: free,
        poolAvailableBytes: free,
      );
    } on ImportBudgetObservationUnavailable {
      rethrow;
    } catch (_) {
      throw const ImportBudgetObservationUnavailable();
    }
  }

  @override
  Future<Map<String, ImportVolumeObservation>> refresh(
    Set<String> volumeKeys,
  ) async {
    final observations = <String, ImportVolumeObservation>{};
    for (final key in volumeKeys) {
      final directory = _directories[key];
      if (directory == null) throw const ImportBudgetObservationUnavailable();
      final observation = await observeDirectory(directory);
      if (observation.volumeKey != key) {
        throw const ImportBudgetObservationUnavailable();
      }
      observations[key] = observation;
    }
    return observations;
  }
}
