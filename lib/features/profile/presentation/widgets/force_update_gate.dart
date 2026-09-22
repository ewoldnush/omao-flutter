import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../shared/widgets/omao_dialog.dart';
import '../../application/services/app_update_download_service.dart';
import '../../application/services/required_update_storage.dart';
import '../../domain/models/app_version.dart';
import 'app_update_dialog.dart';

/// 覆盖根 Navigator 的不可关闭强制更新门禁。
class ForceUpdateGate extends StatefulWidget {
  const ForceUpdateGate({
    super.key,
    required this.record,
    this.downloadStates,
    this.initialDownloadState,
    this.onStartUpdate,
    this.onOpenInstallPermissionSettings,
  });

  final RequiredUpdateRecord record;
  final Stream<AppUpdateDownloadState>? downloadStates;
  final AppUpdateDownloadState? initialDownloadState;
  final Future<void> Function(BuildContext context, AppVersion info)?
  onStartUpdate;
  final Future<void> Function()? onOpenInstallPermissionSettings;

  @override
  State<ForceUpdateGate> createState() => _ForceUpdateGateState();
}

class _ForceUpdateGateState extends State<ForceUpdateGate> {
  AppUpdateDownloadState _downloadState = const AppUpdateDownloadState(
    AppUpdateDownloadPhase.idle,
  );
  StreamSubscription<AppUpdateDownloadState>? _stateSubscription;

  @override
  void initState() {
    super.initState();
    _downloadState =
        widget.initialDownloadState ??
        AppUpdateDownloadService.instance.currentState;
    final states =
        widget.downloadStates ?? AppUpdateDownloadService.instance.states;
    _stateSubscription = states.listen((state) {
      if (mounted) setState(() => _downloadState = state);
    });
  }

  @override
  void dispose() {
    _stateSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.record.toAppVersion();
    final changelog = info.changelog?.trim();
    return PopScope(
      canPop: false,
      child: Material(
        color: const Color(0xFFF8F6FC),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '需要更新应用',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '当前版本暂不支持继续使用，请更新至 v${widget.record.latestVersion}。',
                    textAlign: TextAlign.center,
                  ),
                  if (changelog != null && changelog.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(changelog, textAlign: TextAlign.center),
                  ],
                  const SizedBox(height: 28),
                  if (_downloadState.phase ==
                      AppUpdateDownloadPhase.downloading) ...[
                    LinearProgressIndicator(value: _downloadState.progress),
                    const SizedBox(height: 8),
                    Text(_progressText()),
                    const SizedBox(height: 16),
                  ] else if (_downloadState.message case final message?) ...[
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFFB3261E)),
                    ),
                    const SizedBox(height: 16),
                  ] else if (_downloadState.phase ==
                      AppUpdateDownloadPhase.installing) ...[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 8),
                    const Text('正在打开安装程序…'),
                    const SizedBox(height: 16),
                  ],
                  SizedBox(
                    width: 180,
                    child: OmaoDialogActionButton(
                      label: _buttonLabel(),
                      filled: true,
                      enabled:
                          _downloadState.phase !=
                          AppUpdateDownloadPhase.downloading,
                      onTap: () => _startUpdate(context, info),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _buttonLabel() {
    if (_downloadState.phase == AppUpdateDownloadPhase.downloading) {
      return '正在下载';
    }
    if (_downloadState.phase ==
        AppUpdateDownloadPhase.installPermissionRequired) {
      return '前往设置';
    }
    if (_downloadState.phase == AppUpdateDownloadPhase.failed) return '重试更新';
    return '立即更新';
  }

  String _progressText() {
    final progress = _downloadState.progress;
    if (progress == null) return '正在下载更新…';
    return '正在下载更新 ${(progress * 100).round()}%';
  }

  Future<void> _startUpdate(BuildContext context, AppVersion info) async {
    if (_downloadState.phase ==
        AppUpdateDownloadPhase.installPermissionRequired) {
      await (widget.onOpenInstallPermissionSettings ??
          AppUpdateDownloadService.instance.openInstallPermissionSettings)();
      return;
    }
    await (widget.onStartUpdate ?? startUpdateDownload)(context, info);
  }
}
