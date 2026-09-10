import 'package:shared_preferences/shared_preferences.dart';

/// Immutable credentials captured before an asynchronous session termination.
///
/// The target is deliberately compared as a pair.  Matching only a user ID is
/// insufficient because the same account can sign in again with a new token
/// while cleanup for its previous session is still pending.
class TokenClearTarget {
  const TokenClearTarget({required this.userId, required this.token});

  final String userId;
  final String token;
}

class TokenStorage {
  static const _tokenKey = 'auth_token';
  static const _currentUserIdKey = 'current_user_id';

  Future<void> saveToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
  }

  Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_tokenKey);
  }

  Future<void> saveCurrentUserId(String userId) async {
    final value = userId.trim();
    if (value.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_currentUserIdKey, value);
  }

  Future<String?> getCurrentUserId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_currentUserIdKey);
  }

  Future<void> clearToken() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
  }

  Future<void> clearCurrentUserId() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_currentUserIdKey);
  }

  /// Captures credentials for a later, compare-and-clear cleanup operation.
  /// Returns null when credentials are incomplete; callers must fail closed.
  Future<TokenClearTarget?> captureClearTarget() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    final userId = prefs.getString(_currentUserIdKey)?.trim();
    if (token == null || token.isEmpty || userId == null || userId.isEmpty) {
      return null;
    }
    return TokenClearTarget(userId: userId, token: token);
  }

  /// Clears credentials only if they are still exactly the captured session.
  ///
  /// A false result means another session has replaced them (or they were
  /// already removed), so this method must not mutate the current values.
  Future<bool> clearIfMatches(TokenClearTarget target) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_tokenKey) != target.token ||
        prefs.getString(_currentUserIdKey)?.trim() != target.userId) {
      return false;
    }
    await prefs.remove(_tokenKey);
    await prefs.remove(_currentUserIdKey);
    return true;
  }
}
