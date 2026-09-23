import 'package:dio/dio.dart';
import 'package:logger/logger.dart';

class LoggingInterceptor extends Interceptor {
  LoggingInterceptor({void Function(Object? message)? debugLog})
    : _debugLog = debugLog;

  final _logger = Logger();
  final void Function(Object? message)? _debugLog;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final message = '''
    ${options.method} ${_safeRequestTarget(options.uri)}
    query: ${_describeData(options.queryParameters)}
    body: ${_describeData(options.data)}
    headers: ${_formatHeaders(options.headers)}
        ''';
    _logDebug(message);
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    _logDebug('''
    ${response.statusCode} ${_safeRequestTarget(response.requestOptions.uri)}
    body: ${_describeData(response.data)}
    ''');
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    _logError('''
    type=${err.type}
    ${err.requestOptions.method} ${_safeRequestTarget(err.requestOptions.uri)}
    query=${_describeData(err.requestOptions.queryParameters)}
    body=${_describeData(err.requestOptions.data)}
    status=${err.response?.statusCode}
    response=${_describeData(err.response?.data)}
    ''', err);
    handler.next(err);
  }

  void _logDebug(String message) {
    if (_debugLog case final debugLog?) {
      debugLog(message);
    } else {
      _logger.d(message);
    }
  }

  void _logError(String message, Object error) {
    if (_debugLog case final debugLog?) {
      debugLog(message);
    } else {
      _logger.e(message, error: error);
    }
  }

  /// Network payloads frequently include account and user-entered data. Logs
  /// therefore retain only a structural description, never values.
  static String _describeData(dynamic data) {
    if (data == null) return 'null';
    if (data is FormData) {
      return 'form-data(fields=${data.fields.length}, files=${data.files.length})';
    }
    if (data is Map) return 'map(entries=${data.length})';
    if (data is Iterable) return 'list(entries=${data.length})';
    return '<omitted:${data.runtimeType}>';
  }

  static String _safeRequestTarget(Uri uri) {
    final authority = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
    if (authority.isEmpty) return uri.path;
    return '${uri.scheme}://$authority${uri.path}';
  }

  static Map<String, String> _formatHeaders(Map<String, dynamic> headers) {
    return headers.map(
      (key, value) =>
          MapEntry(key, _isSensitiveHeader(key) ? '<redacted>' : '<present>'),
    );
  }

  static bool _isSensitiveHeader(String key) {
    final normalized = key.toLowerCase();
    return normalized == 'authorization' ||
        normalized == 'cookie' ||
        normalized == 'set-cookie' ||
        normalized == 'x-client-ext' ||
        normalized.contains('token') ||
        normalized.contains('api-key') ||
        normalized.contains('apikey');
  }
}
