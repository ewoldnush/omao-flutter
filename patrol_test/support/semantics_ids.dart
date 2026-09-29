/// Patrol E2E 锚点常量，与 [UI组件与无障碍约定] §11 命名一致。
///
/// 动态列表项使用下方 `*ForId` / `*ForUid` 辅助方法生成后缀。
abstract final class SemanticsIds {
  // --- smoke ---
  // 仅用于 harness 的合成语义节点；真实 App 冒烟仍断言被测页面自己的业务锚点。
  static const smokeHarnessSemanticsTarget = 'smoke.harness.semantics-target';

  // --- auth ---
  static const authLoginPhoneField = 'auth.login.phone-field';
  static const authLoginSendCode = 'auth.login.send-code';
  static const authAgreementToggle = 'auth.agreement.toggle';
  static const authAgreementUser = 'auth.agreement.user';
  static const authAgreementPrivacy = 'auth.agreement.privacy';
  static const authRegisterPhoneField = 'auth.register.phone-field';
  static const authRegisterSendCode = 'auth.register.send-code';
  static const authVerificationCode = 'auth.verification.code';
  static const authVerificationResend = 'auth.verification.resend';
  static const authSetupPasswordUsername = 'auth.setup-password.username';
  static const authSetupPasswordPassword = 'auth.setup-password.password';
  static const authSetupPasswordSubmit = 'auth.setup-password.submit';

  // --- common ---
  // showOmaoConfirmDialog 两个按钮的默认锚点，调用方不覆盖时全局通用。
  static const commonDialogConfirm = 'common.dialog.confirm';
  static const commonDialogCancel = 'common.dialog.cancel';

  /// `OmaoBackButton` 的默认锚点，各页头栏共用。
  static const commonBack = 'common.back';

  // --- tab ---
  static const tabHome = 'tab.home';
  static const tabMessage = 'tab.message';
  static const tabProfile = 'tab.profile';

  // --- home ---
  static const homeAvatar = 'home.avatar';
  static const homeMenuController = 'home.menu.controller';
  static const homeMenuExploration = 'home.menu.exploration';
  static const explorationMenuResonance = 'exploration.menu.resonance';
  static const explorationMenuLinkedAudioDemo =
      'exploration.menu.linked-audio-demo';

  // --- profile ---
  static const profileAccountSecurity = 'profile.account-security';
  static const profileFeedback = 'profile.feedback';
  static const profileFeedbackInput = 'profile.feedback.input';
  static const profileFeedbackSubmit = 'profile.feedback.submit';
  static const profileDarkMode = 'profile.dark-mode';
  static const profileAvatar = 'profile.avatar';
  static const profileHeaderEdit = 'profile.header.edit';
  static const profileSecurityPhone = 'profile.security.phone';
  static const profileSecurityChangePassword =
      'profile.security.change-password';
  static const profileSecurityLogout = 'profile.security.logout';
  static const profileSecurityDeactivate = 'profile.security.deactivate';
  static const profileChangePasswordConfirm = 'profile.change-password.confirm';
  static const profileDeviceActivation = 'profile.device-activation';
  static const profileDeviceActivationCode = 'profile.device-activation.code';
  static const profileDeviceActivationConfirm =
      'profile.device-activation.confirm';
  static const profileDeviceActivationCancel =
      'profile.device-activation.cancel';
  static const profileContact = 'profile.contact';
  static const profileContactRednote = 'profile.contact.rednote';
  static const profileContactWechat = 'profile.contact.wechat';
  static const profileUserAgreement = 'profile.user-agreement';
  static const profileUserAgreementScroll = 'profile.user-agreement.scroll';
  static const profilePrivacyPolicy = 'profile.privacy-policy';
  static const profilePrivacyPolicyScroll = 'profile.privacy-policy.scroll';
  static const profileAppInfo = 'profile.app-info';
  static const profileAppInfoIcp = 'profile.app-info.icp';
  static const profileCheckUpdate = 'profile.check-update';

  // --- message ---
  static const messageMarkAllRead = 'message.mark-all-read';
  static const messageDetailScroll = 'message.detail.scroll';

  static String messageItemFor(String messageId) => 'message.item.$messageId';

  // --- resonance ---
  static const resonanceTabAll = 'resonance.tab.all';
  static const resonanceTabCollection = 'resonance.tab.collection';
  static const resonanceSort = 'resonance.sort';
  static const resonanceSortDone = 'resonance.sort.done';
  static const resonanceCollectionCreate = 'resonance.collection.create';
  static const resonanceCollectionDetailPlayAll =
      'resonance.collection-detail.play-all';
  static const resonanceCollectionDetailSort =
      'resonance.collection-detail.sort';

  // 排序面板的四个选项，与 SortMode 一一对应。
  static const resonanceSortAlphabeticalAsc =
      'resonance.sort.option.alphabetical-asc';
  static const resonanceSortAlphabeticalDesc =
      'resonance.sort.option.alphabetical-desc';
  static const resonanceSortTimeAsc = 'resonance.sort.option.time-asc';
  static const resonanceSortTimeDesc = 'resonance.sort.option.time-desc';

  static String resonanceAudioItemFor(Object entryId) =>
      'resonance.audio.item.$entryId';
  static const resonancePlaylistRepeatMode = 'resonance.playlist.repeat-mode';
  static const resonancePlaylistClear = 'resonance.playlist.clear';
  static const resonanceImportEntry = 'resonance.import.entry';
  static const resonanceImportInstructionConfirm =
      'resonance.import.instruction.confirm';
  static const resonanceImportTopBar = 'resonance.import.top-bar';
  static const resonanceImportSourceFiles = 'resonance.import.source.files';
  static const resonanceImportSourceZip = 'resonance.import.source.zip';
  static const resonanceImportConfirm = 'resonance.import.confirm';
  static const resonanceImportCoverConfirm = 'resonance.import.cover.confirm';
  static const resonanceImportCoverMediaConfirm =
      'resonance.import.cover-media.confirm';
  static const resonanceImportAgain = 'resonance.import.again';
  static const resonanceImportFinish = 'resonance.import.finish';

  /// 封面网格项的后缀是**暂存后的绝对路径**，每台设备都不同，只能运行时回读。
  static String resonanceImportCoverItemFor(String coverId) =>
      'resonance.import.cover.item.$coverId';

  static String resonanceImportCoverMediaItemFor(Object entryId) =>
      'resonance.import.cover-media.item.$entryId';
  static const resonanceMiniPlayerPlayPause =
      'resonance.mini-player.play-pause';
  static const resonanceMiniPlayerPlaylist = 'resonance.mini-player.playlist';
  static const resonanceMiniPlayerOpen = 'resonance.mini-player.open';
  static const resonancePlayerPlayPause = 'resonance.player.play-pause';
  static const resonancePlayerSeek = 'resonance.player.seek';
  static const resonancePlayerNext = 'resonance.player.next';
  static const resonancePlayerDisplayMode = 'resonance.player.display-mode';
  static const resonancePlayerRepeatMode = 'resonance.player.repeat-mode';
  static const resonancePlayerTimerCustom = 'resonance.player.timer.custom';
  static const resonancePlayerTimerConfirm = 'resonance.player.timer.confirm';
  static const resonancePlayerTimerCancel = 'resonance.player.timer.cancel';
  static const resonancePlayerTimerStatus = 'resonance.player.timer.status';
  static const resonancePlayerDevicePanelToggle =
      'resonance.player.device-panel.toggle';
  static const resonancePlayerDevicePanelAction =
      'resonance.player.device-panel.action';
  static const resonancePlayerModeResonance = 'resonance.player.mode.resonance';
  static const resonancePlayerModePreset = 'resonance.player.mode.preset';
  static String resonancePlayerPresetSwitchFor(String channel) =>
      'resonance.player.preset.$channel.switch';
  static const resonancePlayerPresetDone = 'resonance.player.preset.done';

  /// 「使用预设」面板中按频道和波形 id 区分的候选项。
  static String resonancePlayerPresetRowFor(String channel, int waveformId) =>
      'resonance.player.preset.$channel.$waveformId';
  static String resonancePlayerPresetStrengthFor(String channel) =>
      'resonance.player.preset.$channel.strength';
  static String resonancePlayerResonanceStrengthFor(String channel) =>
      'resonance.player.resonance.$channel.strength';
  static String resonancePlayerPresetSelectedWaveformFor(String channel) =>
      'resonance.player.preset.$channel.selected-waveform';

  /// 多选态的「取消选择」，同时也是「当前处于多选态」的判据。
  static const resonanceSelectionClear = 'resonance.selection.clear';

  static String resonancePlaylistItemFor(String itemUid) =>
      'resonance.playlist.item.$itemUid';

  static String resonancePlaylistRemoveFor(String itemUid) =>
      'resonance.playlist.remove.$itemUid';

  static String resonanceCollectionItemFor(Object collectionId) =>
      'resonance.collection.item.$collectionId';

  /// 音声条目右侧的「更多」，打开操作面板。
  static String resonanceAudioMoreFor(Object entryId) =>
      'resonance.audio.item.$entryId.more';

  // 操作面板的动作项。面板在「全部」与合集详情下项目略有不同：
  // 前者末项是「删除音频」，后者是「移除音频」，且没有删除项。
  static const resonanceAudioActionExport = 'resonance.audio.action.export';
  static const resonanceAudioActionImportResource =
      'resonance.audio.action.import-resource';
  static const resonanceAudioActionRename = 'resonance.audio.action.rename';
  static const resonanceAudioActionAddToCollection =
      'resonance.audio.action.add-to-collection';
  static const resonanceAudioActionAddToPlaylist =
      'resonance.audio.action.add-to-playlist';
  static const resonanceAudioActionDelete = 'resonance.audio.action.delete';
  static const resonanceAudioActionRemoveFromCollection =
      'resonance.audio.action.remove-from-collection';

  // 「添加到合集」选择器。它的新建入口与合集 Tab 的新建卡片会同时在树上，
  // 所以用的是另一个锚点。
  static const resonanceCollectionPickerDone =
      'resonance.collection-picker.done';
  static const resonanceCollectionPickerNew = 'resonance.collection-picker.new';

  static String resonanceCollectionPickerItemFor(Object collectionId) =>
      'resonance.collection-picker.item.$collectionId';

  /// 合集卡片右上角的「更多」，打开重命名 / 删除 / 换封面动作面板。
  static String resonanceCollectionMoreFor(Object collectionId) =>
      'resonance.collection.item.$collectionId.more';

  static const resonanceCollectionActionRename =
      'resonance.collection-action.rename';
  static const resonanceCollectionActionDelete =
      'resonance.collection-action.delete';

  /// 新建与重命名共用同一个对话框，锚点也只有这一套。
  static const resonanceCollectionNameField = 'resonance.collection.name-field';
  static const resonanceCollectionNameConfirm =
      'resonance.collection.name-confirm';
  static const resonanceCollectionNameCancel =
      'resonance.collection.name-cancel';

  // --- controller ---
  static const controllerScreenBack = 'controller.screen.back';
  static const controllerFirstConnectionBack =
      'controller.first-connection.back';
  static const controllerFirstConnectionStart =
      'controller.first-connection.start';
  static const controllerContentScroll = 'controller.content.scroll';
  static String controllerWaveformItemFor(
    String channel,
    int page,
    int index,
  ) => 'controller.waveform.$channel.item.$page.$index';
  static String controllerWaveformPageFor(String channel, int page) =>
      'controller.waveform.$channel.page.$page';
  static const controllerSwingWaveformSettings =
      'controller.waveform.swing.settings';
  static const controllerVibrationWaveformSettings =
      'controller.waveform.vibration.settings';
  static const controllerConnectionToggle = 'controller.connection.toggle';
  static const controllerConnectionStatus = 'controller.connection.status';
  static const controllerSwingStrength = 'controller.swing.strength';
  static const controllerVibrationStrength = 'controller.vibration.strength';
  static const controllerWaveformEditorCandidatesScroll =
      'controller.waveform.editor.candidates.scroll';
  static const controllerWaveformEditorPresetCreate =
      'controller.waveform.preset.create';
  static const controllerWaveformEditorNewCancel =
      'controller.waveform.new.cancel';
  static const controllerWaveformEditorNewName = 'controller.waveform.new.name';
  static const controllerWaveformEditorNewConfirm =
      'controller.waveform.new.confirm';
  static const controllerWaveformEditorName = 'controller.waveform.editor.name';
  static const controllerWaveformEditorDelete =
      'controller.waveform.editor.delete';
  static const controllerWaveformEditorSave = 'controller.waveform.editor.save';
  static const controllerWaveformEditorDialogCancel =
      'controller.waveform.dialog.cancel';
  static const controllerWaveformEditorDialogConfirm =
      'controller.waveform.dialog.confirm';
  static const controllerWaveformEditorReset =
      'controller.waveform.editor.reset';
  static const controllerWaveformEditorDisable =
      'controller.waveform.editor.disable';
  static const controllerWaveformEditorEnable =
      'controller.waveform.editor.enable';
  static const controllerWaveformEditorPrevious =
      'controller.waveform.editor.prev';
  static const controllerWaveformEditorNext = 'controller.waveform.editor.next';

  static String controllerWaveformCommonItemFor(int page, int index) =>
      'controller.waveform.common.item.$page.$index';
  static String controllerWaveformCommonPageFor(int page) =>
      'controller.waveform.common.page.$page';

  /// 阶段二 MVP 用到的全部静态 identifier（动态项见辅助方法）。
  static const phase2Mvp = <String>[
    authLoginPhoneField,
    authLoginSendCode,
    authAgreementToggle,
    tabHome,
    tabMessage,
    tabProfile,
    homeMenuController,
    homeMenuExploration,
    explorationMenuResonance,
    explorationMenuLinkedAudioDemo,
    profileAccountSecurity,
    profileFeedback,
    profileFeedbackInput,
    profileFeedbackSubmit,
    profileDarkMode,
    messageMarkAllRead,
    resonancePlaylistRepeatMode,
    resonancePlaylistClear,
    resonanceSort,
    resonanceSortDone,
    resonanceImportTopBar,
    resonanceImportConfirm,
  ];
}
