// Giữ đăng nhập bằng token làm mới trên app (spec 022): làm mới khi 401, dùng chung một lần làm mới,
// hết phiên thì về đăng nhập, lỗi mạng thì giữ phiên, chuyển phiên cũ khỏi SharedPreferences.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:juice_app/core/api/api_client.dart';
import 'package:juice_app/core/services/app_services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tạo JWT giả (không ký) với exp cách hiện tại [conLai].
String jwtGia(Duration conLai, {String nhan = 'a'}) {
  String phan(Map<String, dynamic> json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final exp = DateTime.now().toUtc().add(conLai).millisecondsSinceEpoch ~/ 1000;
  return '${phan({'alg': 'none'})}.${phan({'exp': exp, 'nhan': nhan})}.chu-ky-gia';
}

Map<String, dynamic> phienGia(String token, String refreshToken) => {
      'userId': 'test-giu-dang-nhap-user',
      'email': 'test-giu-dang-nhap@example.test',
      'displayName': 'TEST',
      'token': token,
      'refreshToken': refreshToken,
    };

/// Server giả: ghi lại các request, trả lời theo đường dẫn.
class ServerGia {
  final List<http.Request> requests = [];
  int soLanLamMoi = 0;
  String tokenHopLe = jwtGia(const Duration(minutes: 30), nhan: 'moi');
  int maLamMoi = 200;
  bool lamMoiMatMang = false;
  Completer<void>? choLamMoi;

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/auth/tokens')) {
      return http.Response(jsonEncode(phienGia(tokenHopLe, 'refresh-1')), 200);
    }
    if (path.endsWith('/auth/tokens/refresh')) {
      soLanLamMoi++;
      if (choLamMoi != null) await choLamMoi!.future;
      if (lamMoiMatMang) throw const SocketException('mat mang gia');
      if (maLamMoi != 200) return http.Response('', maLamMoi);
      return http.Response(jsonEncode(phienGia(tokenHopLe, 'refresh-$soLanLamMoi-moi')), 200);
    }
    if (path.endsWith('/auth/tokens/revoke')) return http.Response('', 204);
    final auth = request.headers['Authorization'];
    if (auth != 'Bearer $tokenHopLe') return http.Response('', 401);
    return http.Response('[]', 200);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ServerGia server;
  late ApiClient api;
  late AuthService auth;
  var soLanHetPhien = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    server = ServerGia();
    api = ApiClient(client: server.client);
    auth = AuthService(api);
    soLanHetPhien = 0;
    auth.onSessionExpired = () => soLanHetPhien++;
  });

  Future<void> dangNhapVoiTokenCu() async {
    final tokenCu = server.tokenHopLe;
    await auth.login('test-giu-dang-nhap@example.test', 'mat-khau-gia');
    server.tokenHopLe = jwtGia(const Duration(minutes: 30), nhan: 'sau-lam-moi');
    expect(auth.user!.token, tokenCu);
  }

  test('đăng nhập gửi mã máy; mã máy giữ nguyên ở lần đăng nhập sau', () async {
    await auth.login('a', 'b');
    await auth.logout();
    await auth.login('a', 'b');
    final maMay = server.requests
        .where((r) => r.url.path.endsWith('/auth/tokens'))
        .map((r) => jsonDecode(r.body)['deviceId'] as String)
        .toList();
    expect(maMay, hasLength(2));
    expect(maMay.first.length, greaterThanOrEqualTo(20));
    expect(maMay.first, maMay.last);
  });

  test('token không còn nằm trong SharedPreferences sau đăng nhập', () async {
    await auth.login('a', 'b');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((k) => k.contains('token')), isEmpty);
  });

  test('gặp 401: làm mới một lần rồi gửi lại request, không đăng xuất', () async {
    await dangNhapVoiTokenCu();
    await api.getWatchlist();
    expect(server.soLanLamMoi, 1);
    expect(auth.isLoggedIn, isTrue);
    expect(soLanHetPhien, 0);
    expect(server.requests.last.headers['Authorization'], 'Bearer ${server.tokenHopLe}');
  });

  test('hai request cùng gặp 401 chỉ làm mới một lần', () async {
    await dangNhapVoiTokenCu();
    server.choLamMoi = Completer<void>();
    final hai = Future.wait([api.getWatchlist(), api.getWatchlist()]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    server.choLamMoi!.complete();
    await hai;
    expect(server.soLanLamMoi, 1);
  });

  test('làm mới bị 401: xoá phiên và báo hết phiên', () async {
    await dangNhapVoiTokenCu();
    server.maLamMoi = 401;
    await expectLater(api.getWatchlist(), throwsA(isA<ApiException>()));
    expect(auth.isLoggedIn, isFalse);
    expect(soLanHetPhien, 1);
  });

  test('lỗi mạng khi làm mới: giữ phiên, không báo hết phiên', () async {
    await dangNhapVoiTokenCu();
    server.lamMoiMatMang = true;
    await expectLater(api.getWatchlist(), throwsA(isA<ApiException>()));
    expect(auth.isLoggedIn, isTrue);
    expect(soLanHetPhien, 0);
  });

  test('mở app khi token truy cập hết hạn: tự làm mới, vẫn đăng nhập', () async {
    await auth.login('a', 'b');
    FlutterSecureStorage.setMockInitialValues({
      'stockradar_access_token': jwtGia(const Duration(minutes: -5)),
      'stockradar_refresh_token': 'refresh-1',
      'stockradar_user_email': 'test-giu-dang-nhap@example.test',
      'stockradar_device_id': 'test-giu-dang-nhap-may',
    });
    final authMoi = AuthService(ApiClient(client: server.client));
    await authMoi.load();
    expect(authMoi.isLoggedIn, isTrue);
    expect(authMoi.user!.token, server.tokenHopLe);
  });

  test('nâng cấp từ bản cũ: token còn hạn chuyển sang vùng mã hoá, xoá khỏi SharedPreferences', () async {
    final tokenCu = jwtGia(const Duration(hours: 5));
    SharedPreferences.setMockInitialValues({
      'stockradar_token': tokenCu,
      'stockradar_user_email': 'test-giu-dang-nhap@example.test',
    });
    final authMoi = AuthService(ApiClient(client: server.client));
    await authMoi.load();
    expect(authMoi.isLoggedIn, isTrue);
    expect(authMoi.user!.token, tokenCu);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('stockradar_token'), isNull);
  });

  test('nâng cấp từ bản cũ: token đã hết hạn thì phải đăng nhập lại', () async {
    SharedPreferences.setMockInitialValues({
      'stockradar_token': jwtGia(const Duration(minutes: -1)),
      'stockradar_user_email': 'test-giu-dang-nhap@example.test',
    });
    final authMoi = AuthService(ApiClient(client: server.client));
    await authMoi.load();
    expect(authMoi.isLoggedIn, isFalse);
  });

  test('nút Đăng xuất thu hồi phiên trên server rồi xoá phiên trên máy', () async {
    await auth.login('a', 'b');
    await auth.logout(goMay: true, revokeOnServer: true);
    expect(server.requests.any((r) => r.url.path.endsWith('/auth/tokens/revoke')), isTrue);
    expect(auth.isLoggedIn, isFalse);
    expect(soLanHetPhien, 0);
  });
}
