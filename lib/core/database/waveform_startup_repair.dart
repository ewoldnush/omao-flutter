import '../logging/app_logger.dart';
import 'daos/controller_dao.dart';

/// Non-blocking cleanup for obsolete official waveform presets.
///
/// This is deliberately outside the schema migration: the v9 schema already
/// supports the current application, so a transient cleanup failure must not
/// prevent the user from opening their local database. It is safe to retry on
/// every later startup because the delete operation is idempotent.
class WaveformStartupRepair {
  const WaveformStartupRepair(this._controllerDao);

  final ControllerDao _controllerDao;

  Future<bool> run() async {
    try {
      await _controllerDao.deleteObsoleteOfficialWaveforms();
      return true;
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[DatabaseRepair] obsolete waveform cleanup deferred: $error',
      );
      AppLogger().error(
        '[DatabaseRepair] obsolete waveform cleanup failed',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }
}
