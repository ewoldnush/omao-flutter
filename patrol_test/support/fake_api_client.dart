import 'package:dio/dio.dart';
import 'package:omao_app/core/network/api_client.dart';

/// Patrol 主页用例的离线 API 边界。
///
/// 这些用例预置的是本地数据库数据。若让控制器页走真实 [ApiClient]，匿名
/// bypass 请求可能收到 401 并触发 AuthInterceptor 强制登出，进而使测试中的
/// Fake BLE 被会话门控关闭。调用方已有本地降级路径，因此这里返回普通错误，
/// 而不是产生任何 HTTP/认证副作用。
class PatrolOfflineApiClient extends ApiClient {
  PatrolOfflineApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) => Future<Map<String, dynamic>>.error(
    StateError('Patrol offline API: GET $path is unavailable'),
  );

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) => Future<Map<String, dynamic>>.error(
    StateError('Patrol offline API: POST $path is unavailable'),
  );

  @override
  Future<Map<String, dynamic>> put(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) => Future<Map<String, dynamic>>.error(
    StateError('Patrol offline API: PUT $path is unavailable'),
  );
}
