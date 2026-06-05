import 'package:dio/dio.dart';

/// Base exception for all OMAO business errors.
///
/// Each feature defines its own error code enum and exception subclass.
/// The [displayMessage] getter returns a user-facing Chinese message.
class OmaoException implements Exception {
  final String message;

  const OmaoException({required this.message});

  /// User-facing error message. Subclasses override for code-based mapping.
  String get displayMessage => message;

  @override
  String toString() => message;
}

// ── Network errors (shared across all features) ─────────────────

enum NetworkErrorCode {
  connectionTimeout,
  serverError,
  unknown,
}

class NetworkException extends OmaoException {
  final NetworkErrorCode code;

  const NetworkException({
    required this.code,
    required super.message,
  });

  @override
  String get displayMessage => switch (code) {
    NetworkErrorCode.connectionTimeout => '网络连接失败，请检查网络后重试',
    NetworkErrorCode.serverError => message,
    NetworkErrorCode.unknown => message,
  };

  /// Create from [DioException], replacing duplicated handling in repositories.
  factory NetworkException.fromDio(
    DioException e, {
    String? fallbackMessage,
  }) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError) {
      return const NetworkException(
        code: NetworkErrorCode.connectionTimeout,
        message: '网络连接失败',
      );
    }

    final data = e.response?.data;
    if (data is Map<String, dynamic>) {
      final msg =
          '${data['message'] ?? data['msg'] ?? ''}'.trim();
      if (msg.isNotEmpty) {
        return NetworkException(
          code: NetworkErrorCode.serverError,
          message: msg,
        );
      }
    }

    return NetworkException(
      code: NetworkErrorCode.unknown,
      message: fallbackMessage ?? e.message ?? '请求失败',
    );
  }
}

// ── API response helper ─────────────────────────────────────────

/// Returns true when the response indicates success.
///
/// Supports both standard `{code: 0|200}` and legacy `{success: true}` payloads.
bool isApiSuccess(Map<String, dynamic> json) {
  if (json['success'] == true) return true;

  final code = json['code'];
  final numeric =
      code is int ? code : int.tryParse('${code ?? ''}'.trim());
  return numeric == 200 || numeric == 0;
}

/// Checks a standard API response `{code, message, data}` and throws
/// [NetworkException] when the response indicates failure.
void ensureApiSuccess(
  Map<String, dynamic> json, {
  required String fallbackMessage,
}) {
  if (isApiSuccess(json)) return;

  final msg = '${json['message'] ?? json['msg'] ?? ''}'.trim();
  throw NetworkException(
    code: NetworkErrorCode.serverError,
    message: msg.isEmpty ? fallbackMessage : msg,
  );
}

// ── Presentation helper ─────────────────────────────────────────

/// Extension for extracting user-friendly error messages in catch blocks.
///
/// Usage: `catch (e) { showToast(e.errorDisplayMessage); }`
extension ErrorDisplayMessage on Object {
  String get errorDisplayMessage {
    if (this is OmaoException) return (this as OmaoException).displayMessage;
    final text = toString().replaceFirst('Exception: ', '').trim();
    return text.isEmpty ? '操作失败，请稍后重试' : text;
  }
}
