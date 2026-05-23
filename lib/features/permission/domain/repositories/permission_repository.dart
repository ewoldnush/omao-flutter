import '../models/permission_code.dart';

abstract class PermissionRepository {
  Future<List<PermissionCode>> getPermissions();
  Future<bool> checkPermission(String code);
  Future<void> activatePermission(String code, {String? deviceSerialNumber});
  Future<void> bindDevice(String deviceSn, {required String omaoId});
}
