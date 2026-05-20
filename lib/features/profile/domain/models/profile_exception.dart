import '../../../../core/error/omao_exception.dart';

enum ProfileErrorCode {
  // Validation
  emptyNickname,
  emptyAvatar,
  avatarNotFound,
  emptyOldPassword,
  emptyNewPassword,
  emptyPhone,
  emptyCode,
  emptyFeedback,
  missingOldPhoneVerification,
  missingNewPhoneInput,
  codeNotRequested,
  passwordTooShort,
  passwordMismatch,

  // API failures
  updateNicknameFailed,
  updateAvatarFailed,
  changePasswordFailed,
  changePhoneFailed,
  sendCodeFailed,
  feedbackFailed,
  deactivateFailed,
  fetchProfileFailed,

  // Passthrough
  serverMessage,
}

class ProfileException extends OmaoException {
  final ProfileErrorCode code;

  const ProfileException({
    required this.code,
    required super.message,
  });

  @override
  String get displayMessage => switch (code) {
    ProfileErrorCode.emptyNickname => '用户名不能为空',
    ProfileErrorCode.emptyAvatar => '头像地址为空',
    ProfileErrorCode.avatarNotFound => '头像文件不存在',
    ProfileErrorCode.emptyOldPassword => '原密码不能为空',
    ProfileErrorCode.emptyNewPassword => '新密码不能为空',
    ProfileErrorCode.emptyPhone => '手机号不能为空',
    ProfileErrorCode.emptyCode => '验证码不能为空',
    ProfileErrorCode.emptyFeedback => '反馈内容不能为空',
    ProfileErrorCode.missingOldPhoneVerification => '请先验证原手机号',
    ProfileErrorCode.missingNewPhoneInput => '请输入新手机号和验证码',
    ProfileErrorCode.codeNotRequested => '请先获取验证码',
    ProfileErrorCode.passwordTooShort => '密码长度至少8个字符',
    ProfileErrorCode.passwordMismatch => '两次输入的密码不一致',
    ProfileErrorCode.updateNicknameFailed => '修改用户名失败',
    ProfileErrorCode.updateAvatarFailed => '修改头像失败',
    ProfileErrorCode.changePasswordFailed => '修改密码失败',
    ProfileErrorCode.changePhoneFailed => '修改手机号失败',
    ProfileErrorCode.sendCodeFailed => '验证码发送失败',
    ProfileErrorCode.feedbackFailed => '反馈提交失败',
    ProfileErrorCode.deactivateFailed => '注销失败，请重试',
    ProfileErrorCode.fetchProfileFailed => '获取用户信息失败',
    ProfileErrorCode.serverMessage => message,
  };
}
