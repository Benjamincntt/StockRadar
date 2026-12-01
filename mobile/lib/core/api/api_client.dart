import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../config/api_config.dart';
import '../models/models.dart';
import '../models/mua_tet_theo_doi.dart';
import '../models/vi_the_dang_giu.dart';

class ApiException implements Exception {
  ApiException(this.message, [this.statusCode]);
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({http.Client? client, String? token}) : _client = client ?? http.Client() {
    _token = token;
  }

  final http.Client _client;
  String? _token;

  /// Gọi khi server trả 401 cho request có gửi token mà làm mới phiên cũng không được.
  void Function()? onUnauthorized;

  /// Gọi khi request có token nhận 401: AuthService làm mới phiên rồi trả token truy cập mới.
  /// Trả null nếu phiên đã hết hẳn; ném ApiException nếu lỗi mạng (không coi là hết phiên).
  Future<String?> Function()? onRefreshNeeded;

  void setToken(String? token) => _token = token;

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = ApiConfig.baseUrl.endsWith('/')
        ? ApiConfig.baseUrl.substring(0, ApiConfig.baseUrl.length - 1)
        : ApiConfig.baseUrl;
    final normalized = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$base$normalized').replace(queryParameters: query);
  }

  static String friendlyMessage(String? raw, int? statusCode) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) {
      return _fallbackForStatus(statusCode);
    }
    final lower = text.toLowerCase();
    // Chuỗi tiếng Anh ở đây là PATTERN khớp phản hồi từ backend — không phải chữ hiển thị cho người dùng.
    // Không dịch: dịch sẽ làm hỏng việc nhận diện lỗi từ server.
    if (lower.contains('an unexpected error occurred') ||
        lower == 'internal server error' ||
        lower.contains('connection timeout') ||
        lower.contains('sql')) {
      return 'Server hoặc database tạm thời không phản hồi. Thử lại sau vài giây.';
    }
    if (statusCode == 401 &&
        (lower == 'unauthorized' || lower.contains('invalid credentials') ||
            lower.contains('invalid application'))) {
      return 'Sai tên đăng nhập hoặc mật khẩu.';
    }
    return text;
  }

  static String _fallbackForStatus(int? statusCode) {
    final code = statusCode;
    if (code == null) return 'Không tải được dữ liệu từ server.';
    if (code == 504 || code == 408) {
      return 'Hết thời gian chờ máy chủ. Thử lại — không phải danh sách trống.';
    }
    if (code == 503) return 'Dịch vụ tạm thời không sẵn sàng. Thử lại sau.';
    if (code == 404) return 'Không tìm thấy dữ liệu. Kiểm tra mã cổ phiếu hoặc API.';
    if (code == 401 || code == 403) {
      return 'Phiên đăng nhập hết hạn hoặc không có quyền truy cập.';
    }
    if (code >= 500) return 'Server lỗi tạm thời ($code). Thử lại sau.';
    return 'Không tải được dữ liệu từ server.';
  }

  ApiException _apiError(http.Response response) {
    final code = response.statusCode;
    if (response.body.isNotEmpty) {
      try {
        final body = jsonDecode(response.body);
        if (body is Map<String, dynamic>) {
          final detail = body['detail'] as String?;
          final title = body['title'] as String?;
          final message = body['message'] as String?;
          if (detail != null && detail.isNotEmpty) {
            return ApiException(friendlyMessage(detail, code), code);
          }
          // 'Not Found' là title chuẩn HTTP từ backend (pattern khớp, không phải UI text).
          if (title != null && title.isNotEmpty && title != 'Not Found') {
            return ApiException(friendlyMessage(title, code), code);
          }
          if (message != null && message.isNotEmpty) {
            return ApiException(friendlyMessage(message, code), code);
          }
        }
      } catch (_) {}
    }
    if (code == 404) {
      return ApiException(
        'Không tìm thấy dữ liệu (404). Kiểm tra mã cổ phiếu hoặc API ${ApiConfig.baseUrl}',
        code,
      );
    }
    return ApiException(_fallbackForStatus(code), code);
  }

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.statusCode == 204 || response.body.isEmpty) return {};
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw _apiError(response);
  }

  Future<List<dynamic>> _decodeList(http.Response response) async {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return jsonDecode(response.body) as List<dynamic>;
    }
    throw _apiError(response);
  }

  Future<T> _request<T>(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Map<String, String>? headers,
    T Function(Map<String, dynamic> json)? map,
    T Function(List<dynamic> json)? mapList,
    bool isAuthEndpoint = false,
  }) async {
    final sentToken = _token != null && _token!.isNotEmpty;
    var streamed = await _send(method, _uri(path, query), body, headers, _token);

    // DO-NOT-CHANGE: endpoint đăng nhập / làm mới / thu hồi không được đi vào vòng làm mới, nếu không 401 của chính
    // nó sẽ gọi làm mới lần nữa và lặp vô hạn.
    if (streamed.statusCode == 401 && sentToken && !isAuthEndpoint) {
      final newToken = await onRefreshNeeded?.call();
      if (newToken != null) {
        streamed = await _send(method, _uri(path, query), body, headers, newToken);
      }
      if (newToken == null || streamed.statusCode == 401) {
        onUnauthorized?.call();
      }
    }

    if (mapList != null) {
      final list = await _decodeList(streamed);
      return mapList(list);
    }
    final json = await _decode(streamed);
    if (map != null) return map(json);
    return json as T;
  }

  /// Gửi một request HTTP, không xử lý 401.
  ///
  /// [token] token truy cập gắn vào header Authorization; null thì không gắn.
  /// Trả về phản hồi đã đọc hết body; ném ApiException khi lỗi mạng.
  Future<http.Response> _send(
    String method,
    Uri uri,
    Map<String, dynamic>? body,
    Map<String, String>? headers,
    String? token,
  ) async {
    final requestHeaders = <String, String>{'Accept': 'application/json'};
    if (token != null && token.isNotEmpty) {
      requestHeaders['Authorization'] = 'Bearer $token';
    }
    if (headers != null) requestHeaders.addAll(headers);
    if (body != null) requestHeaders['Content-Type'] = 'application/json';
    try {
      final response = await _client.send(
        http.Request(method, uri)
          ..headers.addAll(requestHeaders)
          ..body = body == null ? '' : jsonEncode(body),
      );
      return await http.Response.fromStream(response);
    } on SocketException catch (e) {
      throw ApiException('Không kết nối được server (${ApiConfig.baseUrl}): ${e.message}');
    } on HttpException catch (e) {
      throw ApiException('Lỗi mạng: ${e.message}');
    }
  }

  /// Đăng nhập; [deviceId] để server cấp token làm mới gắn với máy này (spec 022).
  Future<AuthUser> login(String email, String password, String deviceId) => _request(
        'POST',
        '/auth/tokens',
        body: {'email': email, 'password': password, 'deviceId': deviceId},
        map: AuthUser.fromJson,
        isAuthEndpoint: true,
      );

  /// Đổi token làm mới lấy cặp token mới; server trả 401 nếu phiên đã hết hoặc bị thu hồi.
  Future<AuthUser> refreshSession(String refreshToken, String deviceId) => _request(
        'POST',
        '/auth/tokens/refresh',
        body: {'refreshToken': refreshToken, 'deviceId': deviceId},
        map: AuthUser.fromJson,
        isAuthEndpoint: true,
      );

  /// Thu hồi phiên của máy này trên server (nút Đăng xuất).
  Future<void> revokeSession() => _request<Map<String, dynamic>>(
        'POST',
        '/auth/tokens/revoke',
        isAuthEndpoint: true,
      );

  /// Thu hồi mọi phiên trên mọi máy (dùng khi mất máy).
  Future<void> revokeAllSessions() => _request<Map<String, dynamic>>(
        'POST',
        '/auth/tokens/revoke-all',
        isAuthEndpoint: true,
      );

  Future<AuthUser> register(String email, String password, String displayName) => _request(
        'POST',
        '/users',
        body: {'email': email, 'password': password, 'displayName': displayName},
        map: AuthUser.fromJson,
      );

  Future<List<WatchlistItem>> getWatchlist() => _request(
        'GET',
        '/watchlist-items',
        mapList: (list) =>
            list.map((e) => WatchlistItem.fromJson(e as Map<String, dynamic>)).toList(),
      );

  Future<void> addToWatchlist(String symbol) => _request(
        'PUT',
        '/watchlist-items/$symbol',
      );

  Future<void> removeFromWatchlist(String symbol) => _request(
        'DELETE',
        '/watchlist-items/$symbol',
      );

  // ==== Multi-watchlist (api/v1/watchlists) ====

  /// Tất cả danh sách theo dõi của user — server lazy seed danh sách mặc định + ngành lần đầu gọi.
  Future<List<Watchlist>> getWatchlists() => _request(
        'GET',
        '/watchlists',
        mapList: (list) =>
            list.map((e) => Watchlist.fromJson(e as Map<String, dynamic>)).toList(),
      );

  /// Tạo danh sách tùy chỉnh mới.
  Future<Watchlist> createWatchlist(String name) => _request(
        'POST',
        '/watchlists',
        body: {'name': name},
        map: Watchlist.fromJson,
      );

  /// Xóa danh sách tùy chỉnh (danh sách mặc định/ngành sẽ báo lỗi 400 từ server).
  Future<void> deleteWatchlist(int id) => _request(
        'DELETE',
        '/watchlists/$id',
      );

  /// Đổi tên danh sách tùy chỉnh (danh sách ngành sẽ báo lỗi 400 từ server).
  Future<void> renameWatchlist(int id, String name) => _request(
        'PATCH',
        '/watchlists/$id',
        body: {'name': name},
      );

  /// Items của một danh sách (đã enrich tên + ngành + trạng thái V3 + % biến động).
  /// Danh sách ngành: items động query theo ngành.
  Future<List<WatchlistItem>> getWatchlistItems(int id) => _request(
        'GET',
        '/watchlists/$id/items',
        mapList: (list) =>
            list.map((e) => WatchlistItem.fromJson(e as Map<String, dynamic>)).toList(),
      );

  /// Thêm mã vào danh sách theo id (danh sách ngành sẽ báo lỗi 400 từ server).
  Future<void> addToWatchlistById(int watchlistId, String symbol) => _request(
        'PUT',
        '/watchlists/$watchlistId/items/$symbol',
      );

  /// Xóa mã khỏi danh sách theo id (danh sách ngành sẽ báo lỗi 400 từ server).
  Future<void> removeFromWatchlistById(int watchlistId, String symbol) => _request(
        'DELETE',
        '/watchlists/$watchlistId/items/$symbol',
      );

  Future<StockDetail> getStockDetail(String symbol) => _request(
        'GET',
        '/stocks/$symbol',
        map: StockDetail.fromJson,
      );

  /// Lấy danh sách tín hiệu V3 (kịch bản P1++) của một mã, mới nhất trước.
  /// GET /stocks/{symbol}/v3 — trả mảng rỗng khi mã chưa có tín hiệu V3.
  Future<List<Map<String, dynamic>>> getV3TinHieuTheoSymbol(String symbol) => _request(
        'GET',
        '/stocks/$symbol/v3',
        mapList: (rows) => rows.cast<Map<String, dynamic>>(),
      );

  Future<List<SuKienQuyen>> laySuKienQuyen(String symbol) => _request(
        'GET',
        '/stocks/$symbol/rights-events',
        mapList: (list) =>
            list.map((e) => SuKienQuyen.fromJson(e as Map<String, dynamic>)).toList(),
      );

  Future<SuKienQuyen> themSuKienQuyen({
    required String symbol,
    required String exDate,
    required double cash,
    required double dilution,
    int oldShares = 0,
    int newShares = 0,
    double issuePrice = 0,
  }) =>
      _request(
        'POST',
        '/stocks/$symbol/rights-events',
        body: {
          'exDate': exDate,
          'cash': cash,
          'dilution': dilution,
          'oldShares': oldShares,
          'newShares': newShares,
          'issuePrice': issuePrice,
        },
        map: SuKienQuyen.fromJson,
      );

  Future<List<StockSearchHit>> searchStocks(String query, {int limit = 10}) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    return _request(
      'GET',
      '/market/stock-search',
      query: {'q': q, 'limit': limit.toString()},
      mapList: (list) => list.map((e) => StockSearchHit.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  Future<StockChart> getStockChart(String symbol, {String interval = '1D'}) => _request(
        'GET',
        '/stocks/$symbol/chart',
        query: {'interval': interval},
        map: StockChart.fromJson,
      );

  Future<VnIndexChartSnapshot> getVnIndexChart({int sessions = 90}) => _request(
        'GET',
        '/market/vnindex/chart',
        query: {'sessions': sessions.toString()},
        map: VnIndexChartSnapshot.fromJson,
      );

  Future<List<QuoteTick>> getQuoteSnapshot() => _request(
        'GET',
        '/market/quotes',
        mapList: (list) => list.map((e) => QuoteTick.fromJson(e as Map<String, dynamic>)).toList(),
      );

  Future<List<SparklineSeries>> getSparklines(List<String> symbols) async {
    if (symbols.isEmpty) return [];
    return _request(
      'GET',
      '/market/sparklines',
      query: {'symbols': symbols.join(',')},
      mapList: (list) => list.map((e) => SparklineSeries.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  Future<List<String>> getSectorCatalog() => _request(
        'GET',
        '/sectors/catalog',
        mapList: (rows) => rows
            .map((e) => (e as Map<String, dynamic>)['name'] as String? ?? '')
            .where((s) => s.isNotEmpty)
            .toList(),
      );

  Future<void> updateStockSector(String symbol, String sector) async {
    await _request<Map<String, dynamic>>(
      'PATCH',
      '/stocks/$symbol/sector',
      body: {'sector': sector},
    );
  }

  /// Lấy tóm tắt hiệu quả V3 theo kịch bản + danh mục (Phụ lục H).
  /// GET /v3/hieu-qua/tom-tat?tu=YYYY-MM-DD&den=YYYY-MM-DD
  Future<Map<String, dynamic>> getV3HieuQuaTomTat({String? tu, String? den}) => _request(
        'GET',
        '/v3/hieu-qua/tom-tat',
        query: {
          if (tu != null) 'tu': tu,
          if (den != null) 'den': den,
        },
      );

  /// Vị thế V3 đang giữ (đã lọc DangGiu, bỏ chờ mua) cho Home.
  /// GET /v3/hieu-qua/vi-the-dang-giu
  Future<List<ViTheDangGiu>> getViTheV3DangGiu() => _request(
        'GET',
        '/v3/hieu-qua/vi-the-dang-giu',
        mapList: (list) => list
            .map((e) => e as Map<String, dynamic>)
            .where((e) => e['trangThai'] == 'DangGiu')
            .map(ViTheDangGiu.fromJson)
            .toList(),
      );

  /// Giỏ Mùa Tết đã mua: giá hiện tại, lãi/lỗ so giá mua và trong ngày.
  Future<MuaTetTheoDoi> getMuaTetTheoDoi() => _request(
        'GET',
        '/v3/mua-tet/theo-doi',
        map: MuaTetTheoDoi.fromJson,
      );

  /// Giỏ gợi ý Mùa Tết theo luật hệ thống (nến đã đóng gần nhất).
  Future<MuaTetGioGoiY> getMuaTetGioGoiY() => _request(
        'GET',
        '/v3/mua-tet/gio',
        map: MuaTetGioGoiY.fromJson,
      );

  /// Lấy lịch sử vị thế V3 phân trang. status: 'mo' | 'dong' | 'huy' (bỏ trống = tất cả).
  /// GET /v3/hieu-qua/lich-su?page=$page&size=$size&status=$status
  Future<Map<String, dynamic>> getV3HieuQuaLichSu({int page = 1, int size = 20, String? status}) => _request(
        'GET',
        '/v3/hieu-qua/lich-su',
        query: {
          'page': page.toString(),
          'size': size.toString(),
          if (status != null && status.isNotEmpty) 'status': status,
        },
      );

  /// Danh sách lệnh nhật ký giao dịch thật của user đang đăng nhập.
  Future<Map<String, dynamic>> getNhatKyLenh({int page = 1, int size = 50}) => _request(
        'GET',
        '/nhat-ky/lenh',
        query: {'page': page.toString(), 'size': size.toString()},
      );

  Future<NhatKyLenh> themLenhNhatKy(Map<String, dynamic> body) => _request(
        'POST',
        '/nhat-ky/lenh',
        body: body,
        map: NhatKyLenh.fromJson,
      );

  Future<NhatKyLenh> suaLenhNhatKy(String id, Map<String, dynamic> body) => _request(
        'PUT',
        '/nhat-ky/lenh/$id',
        body: body,
        map: NhatKyLenh.fromJson,
      );

  Future<void> xoaLenhNhatKy(String id) async {
    await _request<Map<String, dynamic>>('DELETE', '/nhat-ky/lenh/$id');
  }

  Future<List<ViTheThat>> getViTheNhatKy() => _request(
        'GET',
        '/nhat-ky/vi-the',
        mapList: (rows) =>
            rows.map((e) => ViTheThat.fromJson(e as Map<String, dynamic>)).toList(),
      );

  /// US3 — tổng hợp tài khoản thật: ky 'week' | 'month' | 'quarter' | 'all'.
  Future<ThongKeNhatKy> getThongKeNhatKy({String ky = 'month'}) => _request(
        'GET',
        '/nhat-ky/thong-ke',
        query: {'ky': ky},
        map: ThongKeNhatKy.fromJson,
      );

  /// Picker tín hiệu US2 — nguon 'v3', chỉ đọc, mới nhất trước.
  Future<List<TinHieuNhatKy>> getTinHieuNhatKy(String nguon, {int page = 1, int size = 30}) => _request(
        'GET',
        '/nhat-ky/tin-hieu/$nguon',
        query: {'page': page.toString(), 'size': size.toString()},
        map: (json) => (json['items'] as List<dynamic>? ?? [])
            .map((e) => TinHieuNhatKy.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Future<void> datBoQuaTinHieu(String nguon, String maTinHieu, {String? lyDo}) async {
    await _request<Map<String, dynamic>>(
      'PUT',
      '/nhat-ky/tin-hieu/$nguon/$maTinHieu/bo-qua',
      body: {'lyDoBoQua': lyDo},
    );
  }

  Future<void> xoaBoQuaTinHieu(String nguon, String maTinHieu) async {
    await _request<Map<String, dynamic>>(
      'DELETE',
      '/nhat-ky/tin-hieu/$nguon/$maTinHieu/bo-qua',
    );
  }

  /// Đăng ký mã thiết bị nhận thông báo đẩy; tokenCu để server xoá mã cũ nếu thuộc user này.
  Future<Map<String, dynamic>> dangKyThietBi(String token, {String? tokenCu}) => _request(
        'POST',
        '/thiet-bi/dang-ky',
        body: {
          'token': token,
          'nenTang': 'android',
          if (tokenCu != null && tokenCu.isNotEmpty) 'tokenCu': tokenCu,
        },
      );

  /// Gỡ mã thiết bị khỏi danh sách nhận tin (chỉ gọi khi bấm Đăng xuất, lúc Bearer còn hiệu lực).
  Future<void> goThietBi(String token) async {
    await _request<Map<String, dynamic>>('POST', '/thiet-bi/go', body: {'token': token});
  }

  /// Gửi tin thử tới các máy của user hiện tại; 503 khi kênh đẩy chưa bật.
  Future<Map<String, dynamic>> guiThuThongBao() => _request('POST', '/thiet-bi/gui-thu');
}
