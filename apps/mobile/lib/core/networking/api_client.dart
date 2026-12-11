import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../constants/api_constants.dart';
import '../errors/exceptions.dart';

/// HTTP Client abstraction for MapLess AI
class ApiClient {
  static String? Function()? _defaultTokenProvider;
  static Future<bool> Function()? _defaultOnUnauthorizedRefresh;

  static void configureDefaultAuth({
    String? Function()? tokenProvider,
    Future<bool> Function()? onUnauthorizedRefresh,
  }) {
    _defaultTokenProvider = tokenProvider;
    _defaultOnUnauthorizedRefresh = onUnauthorizedRefresh;
  }

  final http.Client _client;
  final String baseUrl;
  String? Function()? _tokenProvider;
  Future<bool> Function()? _onUnauthorizedRefresh;

  ApiClient({
    http.Client? client,
    this.baseUrl = ApiConstants.defaultBaseUrl,
    String? Function()? tokenProvider,
    Future<bool> Function()? onUnauthorizedRefresh,
  })  : _client = client ?? http.Client(),
        _tokenProvider = tokenProvider,
        _onUnauthorizedRefresh = onUnauthorizedRefresh;

  void configureAuth({
    String? Function()? tokenProvider,
    Future<bool> Function()? onUnauthorizedRefresh,
  }) {
    _tokenProvider = tokenProvider;
    _onUnauthorizedRefresh = onUnauthorizedRefresh;
  }

  Map<String, String> _buildHeaders({bool includeContentType = false}) {
    final headers = <String, String>{'Accept': 'application/json'};
    if (includeContentType) {
      headers['Content-Type'] = 'application/json';
    }
    final token = (_tokenProvider ?? _defaultTokenProvider)?.call();
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  bool _shouldAttemptRefresh(String url) {
    final refreshCb = _onUnauthorizedRefresh ?? _defaultOnUnauthorizedRefresh;
    if (refreshCb == null) return false;
    final lower = url.toLowerCase();
    return !lower.endsWith('/auth/login') &&
        !lower.endsWith('/auth/register') &&
        !lower.endsWith('/auth/refresh');
  }

  Future<Map<String, dynamic>> _executeWithAuthRetry(
    String url,
    Future<http.Response> Function() requestFn,
  ) async {
    try {
      var response = await requestFn().timeout(ApiConstants.defaultTimeout);
      if (response.statusCode == 401 && _shouldAttemptRefresh(url)) {
        final refreshCb = _onUnauthorizedRefresh ?? _defaultOnUnauthorizedRefresh;
        final refreshed = await refreshCb!.call();
        if (refreshed) {
          response = await requestFn().timeout(ApiConstants.defaultTimeout);
        }
      }
      return _handleResponse(response);
    } on SocketException catch (e) {
      throw NetworkException('Unable to reach server: ${e.message}', code: 'SOCKET_ERROR');
    } on TimeoutException {
      throw const NetworkException('Request timed out', code: 'TIMEOUT');
    } catch (e) {
      if (e is AppException) rethrow;
      throw NetworkException('Unexpected network error: $e', code: 'UNKNOWN_NETWORK');
    }
  }

  Future<Map<String, dynamic>> get(String url) {
    return _executeWithAuthRetry(
      url,
      () => _client.get(Uri.parse(url), headers: _buildHeaders()),
    );
  }

  Future<Map<String, dynamic>> post(String url, Map<String, dynamic> body) {
    return _executeWithAuthRetry(
      url,
      () => _client.post(
        Uri.parse(url),
        headers: _buildHeaders(includeContentType: true),
        body: jsonEncode(body),
      ),
    );
  }

  Future<Map<String, dynamic>> put(String url, Map<String, dynamic> body) {
    return _executeWithAuthRetry(
      url,
      () => _client.put(
        Uri.parse(url),
        headers: _buildHeaders(includeContentType: true),
        body: jsonEncode(body),
      ),
    );
  }

  Future<Map<String, dynamic>> patch(String url, Map<String, dynamic> body) {
    return _executeWithAuthRetry(
      url,
      () => _client.patch(
        Uri.parse(url),
        headers: _buildHeaders(includeContentType: true),
        body: jsonEncode(body),
      ),
    );
  }

  Future<Map<String, dynamic>> delete(String url) {
    return _executeWithAuthRetry(
      url,
      () => _client.delete(Uri.parse(url), headers: _buildHeaders()),
    );
  }

  Map<String, dynamic> _handleResponse(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return {};
      return jsonDecode(response.body) as Map<String, dynamic>;
    } else {
      String message = 'HTTP Error ${response.statusCode}';
      String? code;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] != null) {
          message = decoded['error']['message']?.toString() ?? message;
          code = decoded['error']['code']?.toString();
        }
      } catch (_) {}
      throw NetworkException(message, code: code, statusCode: response.statusCode);
    }
  }

  void close() {
    _client.close();
  }
}
