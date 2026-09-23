import 'package:dio/dio.dart';
import 'package:omao_app/core/network/interceptors/logging_interceptor.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/auth/application/providers/auth_providers.dart';
import '../session/session_lifecycle.dart';
import '../storage/token_storage.dart';
import 'api_endpoints.dart';
import 'client_risk_metadata.dart';
import 'interceptors/app_metadata_interceptor.dart';
import 'interceptors/auth_interceptor.dart';

part 'api_client.g.dart';

final authInterceptorProvider = Provider<AuthInterceptor>((ref) {
  return AuthInterceptor(
    TokenStorage(),
    currentSessionGeneration: () {
      final lifecycle = ref.read(sessionLifecycleProvider);
      return lifecycle.isActive ? lifecycle.generation : null;
    },
    onForceLogout: (sessionGeneration) {
      ref
          .read(authNotifierProvider.notifier)
          .forceLogout(expectedSessionGeneration: sessionGeneration);
    },
  );
});

class ApiClient {
  final Dio _dio;

  ApiClient(this._dio);

  /// Marks a request as eligible for the high-risk [X-Client-Ext] header.
  static Options withClientRiskMetadata(Options? base) {
    return (base ?? Options()).copyWith(
      extra: {...?base?.extra, clientRiskMetadataExtraKey: true},
    );
  }

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      path,
      queryParameters: queryParameters,
      options: options,
    );
    return _ensureData(response, path);
  }

  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    final requestOptions = _resolveOptions(data, options);
    final response = await _dio.post<Map<String, dynamic>>(
      path,
      data: data,
      queryParameters: queryParameters,
      options: requestOptions,
    );
    return _ensureData(response, path);
  }

  Future<Map<String, dynamic>> put(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    final requestOptions = _resolveOptions(data, options);
    final response = await _dio.put<Map<String, dynamic>>(
      path,
      data: data,
      queryParameters: queryParameters,
      options: requestOptions,
    );
    return _ensureData(response, path);
  }

  Map<String, dynamic> _ensureData(
    Response<Map<String, dynamic>> response,
    String path,
  ) {
    final data = response.data;
    if (data == null) {
      throw DioException(
        requestOptions: response.requestOptions,
        response: response,
        message: '服务器返回了无效的响应格式 ($path)',
        type: DioExceptionType.badResponse,
      );
    }
    return data;
  }

  Options? _resolveOptions(dynamic data, Options? options) {
    if (data is! FormData) {
      return options;
    }

    final merged = options?.copyWith() ?? Options();
    merged.contentType = Headers.multipartFormDataContentType;
    return merged;
  }
}

@Riverpod(keepAlive: true)
Dio dio(Ref ref) {
  final dio = Dio(
    BaseOptions(
      baseUrl: ApiEndpoints.baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
      headers: {'Content-Type': 'application/json'},
    ),
  );
  dio.interceptors.add(AppMetadataInterceptor());
  dio.interceptors.add(ref.watch(authInterceptorProvider));
  dio.interceptors.add(LoggingInterceptor());
  return dio;
}

@Riverpod(keepAlive: true)
ApiClient apiClient(Ref ref) {
  return ApiClient(ref.watch(dioProvider));
}
