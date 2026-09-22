import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/logging/app_logger.dart';
import '../../../../shared/widgets/omao_task_progress_dialog.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../domain/models/app_version.dart';
import '../../domain/models/update_check_result.dart';
import '../providers/profile_providers.dart';
import 'app_update_download_service.dart';
import 'required_update_storage.dart';
import '../../presentation/widgets/app_update_dialog.dart';

part 'app_update_coordinator.g.dart';

enum UpdateCheckSource { auto, manual }

/// 检查更新 UI 状态（个人中心菜单等）。
class AppUpdateUiState {
  const AppUpdateUiState({
    this.isManualChecking = false,
    this.hasUpdateAvailable = false,
    this.requiredUpdate,
  });

  final bool isManualChecking;
  final bool hasUpdateAvailable;
  final RequiredUpdateRecord? requiredUpdate;

  AppUpdateUiState copyWith({
    bool? isManualChecking,
    bool? hasUpdateAvailable,
    RequiredUpdateRecord? requiredUpdate,
  }) {
    return AppUpdateUiState(
      isManualChecking: isManualChecking ?? this.isManualChecking,
      hasUpdateAvailable: hasUpdateAvailable ?? this.hasUpdateAvailable,
      requiredUpdate: requiredUpdate ?? this.requiredUpdate,
    );
  }
}

/// 检查更新统一协调：合并 in-flight 请求、单 dialog、下载 slot。
@Riverpod(keepAlive: true)
class AppUpdateCoordinator extends _$AppUpdateCoordinator {
  Future<UpdateCheckResult>? _inFlightCheck;

  /// 本会话内自动弹窗已处理过的版本（稍后再说 / 立即更新）。
  String? _autoHandledVersion;
  bool _updateDialogVisible = false;
  int _manualSessionId = 0;
  int? _discardedManualSessionId;
  final _requiredUpdateStorage = RequiredUpdateStorage();

  @override
  AppUpdateUiState build() {
    unawaited(_restoreRequiredUpdate());
    return const AppUpdateUiState();
  }

  Future<void> _restoreRequiredUpdate() async {
    final record = await _requiredUpdateStorage.read();
    if (record == null) return;
    final installed = (await PackageInfo.fromPlatform()).version;
    if (_compareVersions(installed, record.requiredVersion) >= 0) {
      await _requiredUpdateStorage.clear();
      return;
    }
    state = state.copyWith(requiredUpdate: record, hasUpdateAvailable: true);
  }

  /// 手动检查：立即禁用 + loading，可取消（仅 discard UI，不 abort HTTP）。
  Future<void> runManualCheck(BuildContext context) async {
    if (state.isManualChecking) {
      return;
    }

    final sessionId = ++_manualSessionId;
    state = state.copyWith(isManualChecking: true);

    OmaoTaskProgressDialogHandle? progressHandle;
    var progressClosed = false;

    void closeProgress() {
      if (progressClosed) {
        return;
      }
      progressClosed = true;
      progressHandle?.close();
    }

    if (context.mounted) {
      progressHandle = showOmaoTaskProgressDialog(
        context,
        title: '正在检查更新…',
        cancelLabel: '取消',
        onCancel: () {
          _discardedManualSessionId = sessionId;
        },
      );
    }

    try {
      final result = await _sharedCheck();
      closeProgress();

      if (await _activateRequiredUpdate(result)) {
        return;
      }

      if (_discardedManualSessionId == sessionId) {
        AppLogger().info('[AppUpdateCoordinator] manual check discarded');
        return;
      }
      if (!context.mounted) {
        return;
      }

      await _handleResult(context, result, source: UpdateCheckSource.manual);
    } finally {
      closeProgress();
      if (state.isManualChecking) {
        state = state.copyWith(isManualChecking: false);
      }
    }
  }

  /// 自动检查：静默，无 loading；有新版本才弹窗。
  /// 返回 `true` 表示远端检查成功（无论是否有新版本）。
  Future<bool> runAutoCheck(BuildContext context) async {
    try {
      final result = await _sharedCheck();
      if (await _activateRequiredUpdate(result)) {
        return result is UpdateCheckSuccess;
      }
      if (!context.mounted) {
        return result is UpdateCheckSuccess;
      }
      await _handleResult(context, result, source: UpdateCheckSource.auto);
      return result is UpdateCheckSuccess;
    } catch (error, stackTrace) {
      AppLogger().warning('[AppUpdateCoordinator] auto check failed: $error');
      AppLogger().debug('[AppUpdateCoordinator] stackTrace: $stackTrace');
      return false;
    }
  }

  /// 应用回到前台时仅刷新强制策略；普通更新不在此处重复弹窗。
  Future<void> refreshRequiredUpdate() async {
    try {
      final result = await _sharedCheck();
      if (result case UpdateCheckSuccess(:final version)) {
        state = state.copyWith(hasUpdateAvailable: version.hasUpdate);
        final requiredRecord = _requiredRecordFor(version);
        if (requiredRecord != null) {
          await _requiredUpdateStorage.save(requiredRecord);
          state = state.copyWith(
            hasUpdateAvailable: true,
            requiredUpdate: requiredRecord,
          );
        }
      }
    } catch (error, stackTrace) {
      AppLogger().warning(
        '[AppUpdateCoordinator] refresh required update failed: $error',
      );
      AppLogger().debug(
        '[AppUpdateCoordinator] refresh required update stackTrace: $stackTrace',
      );
    }
  }

  Future<UpdateCheckResult> _sharedCheck() {
    final inFlight = _inFlightCheck;
    if (inFlight != null) {
      return inFlight;
    }

    final future = ref.read(profileRepositoryProvider).checkForUpdate();
    _inFlightCheck = future;
    return future.whenComplete(() {
      if (identical(_inFlightCheck, future)) {
        _inFlightCheck = null;
      }
    });
  }

  Future<void> _handleResult(
    BuildContext context,
    UpdateCheckResult result, {
    required UpdateCheckSource source,
  }) async {
    switch (result) {
      case UpdateCheckSuccess(:final version):
        state = state.copyWith(hasUpdateAvailable: version.hasUpdate);
        if (await _activateRequiredUpdate(result)) {
          return;
        }
        if (!context.mounted) {
          return;
        }
        if (source == UpdateCheckSource.manual) {
          await _presentManual(context, version);
        } else {
          await _presentAuto(context, version);
        }
      case UpdateCheckFailure():
        if (source == UpdateCheckSource.manual && context.mounted) {
          OmaoToast.show(context, '检查更新失败，请稍后重试', isSuccess: false);
        }
    }
  }

  Future<bool> _activateRequiredUpdate(UpdateCheckResult result) async {
    if (result is! UpdateCheckSuccess) return false;
    final requiredRecord = _requiredRecordFor(result.version);
    if (requiredRecord == null) return false;
    await _requiredUpdateStorage.save(requiredRecord);
    state = state.copyWith(
      hasUpdateAvailable: true,
      requiredUpdate: requiredRecord,
    );
    return true;
  }

  RequiredUpdateRecord? _requiredRecordFor(AppVersion version) {
    if (!version.hasUpdate) return null;
    final latest = version.latestVersion?.trim();
    if (latest == null || latest.isEmpty) return null;
    final min = version.minSupportedVersion?.trim();
    final belowMinimum =
        min != null &&
        min.isNotEmpty &&
        _compareVersions(version.version, min) < 0;
    if (!version.isForceUpdate && !belowMinimum) return null;
    return RequiredUpdateRecord(
      requiredVersion: version.isForceUpdate ? latest : min!,
      latestVersion: latest,
      downloadUrl: version.downloadUrl,
      appStoreUrl: version.appStoreUrl,
      changelog: version.changelog,
    );
  }

  int _compareVersions(String left, String right) {
    final leftParts = left.split('.').map((part) => int.tryParse(part) ?? 0);
    final rightParts = right.split('.').map((part) => int.tryParse(part) ?? 0);
    final leftList = leftParts.toList();
    final rightList = rightParts.toList();
    final length =
        leftList.length > rightList.length ? leftList.length : rightList.length;
    for (var index = 0; index < length; index++) {
      final l = index < leftList.length ? leftList[index] : 0;
      final r = index < rightList.length ? rightList[index] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  Future<void> _presentManual(BuildContext context, AppVersion version) async {
    if (!version.hasUpdate) {
      OmaoToast.show(context, '已是最新版本', isSuccess: true);
      return;
    }
    await _showUpdateDialog(context, version);
  }

  Future<void> _presentAuto(BuildContext context, AppVersion version) async {
    if (!version.hasUpdate) {
      return;
    }

    final latest = version.latestVersion?.trim();
    if (latest != null && latest.isNotEmpty && latest == _autoHandledVersion) {
      AppLogger().info(
        '[AppUpdateCoordinator] auto update suppressed for handled version=$latest',
      );
      return;
    }

    // 后台已在下载同版本+url：不再弹窗，完成后自动调起安装。
    if (Platform.isAndroid) {
      final url = resolveAndroidDownloadUrl(version);
      if (url != null &&
          await AppUpdateDownloadService.instance.isDownloadingTarget(
            downloadUrl: url,
            versionLabel: version.latestVersion,
          )) {
        if (latest != null && latest.isNotEmpty) {
          _autoHandledVersion = latest;
        }
        AppLogger().info(
          '[AppUpdateCoordinator] auto dialog skipped; download already in flight '
          'version=$latest',
        );
        return;
      }
    }

    if (!context.mounted) {
      return;
    }

    await _showUpdateDialog(context, version, markAutoHandled: true);
  }

  Future<void> _showUpdateDialog(
    BuildContext context,
    AppVersion version, {
    bool markAutoHandled = false,
  }) async {
    if (_updateDialogVisible) {
      AppLogger().info('[AppUpdateCoordinator] update dialog already visible');
      return;
    }

    _updateDialogVisible = true;
    try {
      final confirmed = await showAppUpdateConfirmDialog(context, version);
      final latest = version.latestVersion?.trim();
      if (markAutoHandled && latest != null && latest.isNotEmpty) {
        // 稍后再说 / 立即更新后，本会话不再自动弹同一版本。
        _autoHandledVersion = latest;
      }
      if (confirmed != true) {
        return;
      }
      if (!context.mounted) {
        return;
      }
      await startUpdateDownload(context, version);
    } finally {
      _updateDialogVisible = false;
    }
  }
}
