import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../models/models.dart';

/// Phiên đăng nhập: token truy cập ngắn hạn + token làm mới 30 ngày, lưu trong vùng mã hoá của máy.
/// Luật giữ đăng nhập, làm mới, thu hồi: specs/022-giu-dang-nhap/spec.md.
class AuthService extends ChangeNotifier {
  AuthService(this._api, {FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage() {
    _api.onRefreshNeeded = refreshAccessToken;
    _api.onUnauthorized = () {
      if (isLoggedIn && !_loggingOut) {
        logout();
        onSessionExpired?.call();
      }
    };
  }

  /// Báo cho UI (app.dart) khi phiên hết hạn — dẫn về màn đăng nhập kèm thông báo.
  void Function()? onSessionExpired;

  /// Sau khi lưu phiên: app.dart nối vào để đăng ký máy nhận thông báo (không import Firebase ở file này).
  Future<void> Function()? onLoggedIn;

  /// Trước khi xoá phiên khi bấm Đăng xuất: gỡ mã thiết bị lúc Bearer còn hiệu lực.
  Future<void> Function()? onLoggingOut;

  static const _accessTokenKey = 'stockradar_access_token';
  static const _refreshTokenKey = 'stockradar_refresh_token';
  static const _deviceIdKey = 'stockradar_device_id';
  static const _userIdKey = 'stockradar_user_id';
  static const _emailKey = 'stockradar_user_email';
  static const _displayNameKey = 'stockradar_user_display_name';

  static const _legacyTokenKey = 'stockradar_token';
  static const _legacyUserKey = 'stockradar_user';

  final ApiClient _api;
  final FlutterSecureStorage _storage;
  AuthUser? _user;
  Future<String?>? _refreshInProgress;
  bool _loggingOut = false;

  AuthUser? get user => _user;
  bool get isLoggedIn => _user != null && _user!.token.isNotEmpty;

  /// Khôi phục phiên khi mở app.
  ///
  /// Chuyển phiên cũ từ SharedPreferences sang vùng mã hoá; token truy cập hết hạn thì thử làm mới một lần.
  /// Lỗi mạng khi làm mới: giữ phiên, request sau sẽ thử lại.
  Future<void> load() async {
    await _moveLegacySession();
    final token = await _storage.read(key: _accessTokenKey);
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    final email = await _storage.read(key: _emailKey);
    if (token == null || email == null) return;
    if (_isExpired(token) && refreshToken == null) {
      await _clearSession();
      return;
    }
    _user = AuthUser(
      userId: await _storage.read(key: _userIdKey) ?? '',
      email: email,
      displayName: await _storage.read(key: _displayNameKey) ?? email,
      token: token,
      refreshToken: refreshToken,
    );
    _api.setToken(token);
    if (_isExpired(token)) {
      try {
        final newToken = await refreshAccessToken();
        if (newToken == null) {
          await _clearSession();
          return;
        }
      } on ApiException {
        // Mất mạng lúc mở app: giữ phiên, không bắt đăng nhập lại (spec 022, FR-020).
      }
    }
    notifyListeners();
  }

  Future<void> login(String email, String password) async {
    final result = await _api.login(email, password, await _getOrCreateDeviceId());
    await _persist(result);
    try {
      await onLoggedIn?.call();
    } catch (_) {
      // BUSINESS-RULE: Đăng ký máy lỗi không được làm hỏng đăng nhập; lần mở app sau sẽ đăng ký lại.
    }
  }

  Future<void> register(String email, String password, String displayName) async {
    final result = await _api.register(email, password, displayName);
    await _persist(result);
    try {
      await onLoggedIn?.call();
    } catch (_) {
      // BUSINESS-RULE: Đăng ký máy lỗi không được làm hỏng đăng nhập; lần mở app sau sẽ đăng ký lại.
    }
  }

  /// Làm mới token truy cập bằng token làm mới; nhiều request cùng gặp 401 dùng chung một lần làm mới.
  ///
  /// Trả về token truy cập mới; null nếu phiên đã hết (không có token làm mới, hoặc server trả 400/401).
  /// Ném ApiException khi lỗi mạng — không coi là hết phiên.
  Future<String?> refreshAccessToken() {
    // DO-NOT-CHANGE: hai lần làm mới song song gửi cùng một token cũ, server coi là dùng lại và thu hồi cả phiên.
    final running = _refreshInProgress;
    if (running != null) return running;
    final refresh = _refreshOnce();
    _refreshInProgress = refresh;
    return refresh.whenComplete(() => _refreshInProgress = null);
  }

  /// Gọi server làm mới một lần và lưu cặp token mới.
  ///
  /// Trả về token truy cập mới hoặc null nếu phiên đã hết.
  Future<String?> _refreshOnce() async {
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    if (refreshToken == null) return null;
    try {
      final result = await _api.refreshSession(refreshToken, await _getOrCreateDeviceId());
      await _persist(result);
      return result.token;
    } on ApiException catch (e) {
      if (e.statusCode == 400 || e.statusCode == 401) return null;
      rethrow;
    }
  }

  Future<void> _persist(AuthUser user) async {
    _user = user;
    _api.setToken(user.token);
    await _storage.write(key: _accessTokenKey, value: user.token);
    if (user.refreshToken != null) {
      await _storage.write(key: _refreshTokenKey, value: user.refreshToken);
    }
    await _storage.write(key: _userIdKey, value: user.userId);
    await _storage.write(key: _emailKey, value: user.email);
    await _storage.write(key: _displayNameKey, value: user.displayName);
    notifyListeners();
  }

  /// Đăng xuất. `goMay` chỉ true từ nút Đăng xuất — hai đường hết phiên 401/JWT giữ nguyên không gỡ máy.
  ///
  /// [revokeOnServer] true thì thu hồi phiên máy này trên server trước khi xoá phiên trên máy.
  Future<void> logout({bool goMay = false, bool revokeOnServer = false}) async {
    _loggingOut = true;
    try {
      if (goMay) {
        try {
          await onLoggingOut?.call();
        } catch (_) {
          // BUSINESS-RULE: Gỡ mã thiết bị lỗi không chặn đăng xuất, không thử lại (contracts/thiet-bi-api.md §2).
        }
      }
      if (revokeOnServer) await _revokeCurrentSession();
      await _clearSession();
    } finally {
      _loggingOut = false;
    }
  }

  /// Đăng xuất mọi máy: thu hồi mọi phiên trên server rồi đăng xuất máy này.
  ///
  /// Ném ApiException nếu server không thu hồi được (lỗi mạng): khi đó máy này vẫn giữ phiên để thử lại.
  Future<void> logoutAllDevices() async {
    try {
      await _api.revokeAllSessions();
    } on ApiException catch (e) {
      if (e.statusCode != 401) rethrow;
      if (await refreshAccessToken() == null) rethrow;
      await _api.revokeAllSessions();
    }
    await logout(goMay: true);
  }

  /// Thu hồi phiên máy này trên server; token truy cập hết hạn thì làm mới một lần rồi thử lại.
  ///
  /// Lỗi mạng: bỏ qua, phiên trên server tự hết sau 30 ngày không dùng (spec 022, giới hạn đăng xuất khi mất mạng).
  Future<void> _revokeCurrentSession() async {
    try {
      await _api.revokeSession();
    } on ApiException catch (e) {
      if (e.statusCode != 401) return;
      try {
        if (await refreshAccessToken() != null) await _api.revokeSession();
      } on ApiException {
        return;
      }
    }
  }

  /// Xoá phiên khỏi bộ nhớ và vùng mã hoá; giữ mã máy để lần đăng nhập sau dùng lại.
  Future<void> _clearSession() async {
    _user = null;
    _api.setToken(null);
    for (final key in [_accessTokenKey, _refreshTokenKey, _userIdKey, _emailKey, _displayNameKey]) {
      await _storage.delete(key: key);
    }
    notifyListeners();
  }

  /// Chuyển phiên từ SharedPreferences (bản app trước spec 022, không mã hoá) sang vùng mã hoá rồi xoá bản cũ.
  ///
  /// Token cũ không có token làm mới: còn hạn thì giữ tới hạn, hết hạn thì bỏ.
  Future<void> _moveLegacySession() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_legacyTokenKey);
    final email = prefs.getString('${_legacyUserKey}_email');
    if (token != null && email != null && !_isExpired(token)) {
      await _storage.write(key: _accessTokenKey, value: token);
      await _storage.write(key: _emailKey, value: email);
      await _storage.write(
          key: _displayNameKey, value: prefs.getString('${_legacyUserKey}_displayName') ?? email);
      await _storage.write(key: _userIdKey, value: prefs.getString('${_legacyUserKey}_userId') ?? '');
    }
    for (final key in [
      _legacyTokenKey,
      '${_legacyUserKey}_email',
      '${_legacyUserKey}_displayName',
      '${_legacyUserKey}_userId',
    ]) {
      await prefs.remove(key);
    }
  }

  /// Đọc mã máy trong vùng mã hoá; chưa có thì sinh chuỗi ngẫu nhiên 128 bit và lưu lại.
  ///
  /// Không dùng mã push FCM vì mã đó đổi theo Firebase (spec 022, A8).
  Future<String> _getOrCreateDeviceId() async {
    final existing = await _storage.read(key: _deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    final deviceId = base64UrlEncode(bytes).replaceAll('=', '');
    await _storage.write(key: _deviceIdKey, value: deviceId);
    return deviceId;
  }

  /// Đọc trường exp trong JWT, so với giờ hiện tại.
  ///
  /// [token] JWT đã lưu từ lần đăng nhập trước.
  /// Trả về true nếu token đã hết hạn; false nếu còn hạn hoặc không đọc được exp
  /// (khi đó để server quyết, 401 sẽ đi qua luồng làm mới).
  static bool _isExpired(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return false;
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final exp = (payload as Map<String, dynamic>)['exp'];
      if (exp is! num) return false;
      final expiresAt = DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true);
      return DateTime.now().toUtc().isAfter(expiresAt);
    } catch (_) {
      return false;
    }
  }
}

class ThemeService extends ChangeNotifier {
  static const _key = 'stockradar_theme';

  ThemeMode _mode = ThemeMode.dark;

  ThemeMode get mode => _mode;
  bool get isDark => _mode == ThemeMode.dark;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_key);
    if (stored == 'light') _mode = ThemeMode.light;
    if (stored == 'dark') _mode = ThemeMode.dark;
    notifyListeners();
  }

  Future<void> toggle() async {
    _mode = _mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, _mode == ThemeMode.dark ? 'dark' : 'light');
    notifyListeners();
  }
}
