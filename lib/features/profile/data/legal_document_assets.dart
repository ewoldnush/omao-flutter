import 'package:flutter/services.dart';

/// 本地保底协议/隐私政策文案资源路径。
class LegalDocumentAssets {
  LegalDocumentAssets._();

  static const userAgreement = 'assets/legal/user_agreement.txt';
  static const privacyPolicy = 'assets/legal/privacy_policy.txt';

  static Future<String> loadUserAgreement() {
    return rootBundle.loadString(userAgreement);
  }

  static Future<String> loadPrivacyPolicy() {
    return rootBundle.loadString(privacyPolicy);
  }
}
