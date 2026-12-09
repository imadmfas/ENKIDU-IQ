import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// API base URL, injected at build time:
///   flutter build web --dart-define=API_BASE_URL=https://api.example.iq
const String kApiBase = String.fromEnvironment('API_BASE_URL', defaultValue: 'http://localhost:3000');

class ApiException implements Exception {
  ApiException(this.status, this.code, [this.details = const {}]);
  final int status;
  final String code;
  final Map<String, dynamic> details;
  @override
  String toString() => 'ApiException($status, $code)';
}

/// Thin HTTP client: bearer auth, transparent refresh-token rotation,
/// idempotency keys for retry-safe writes, and stable error codes.
/// Tokens live in the platform keystore (Keychain / Keystore / DPAPI / WebCrypto);
/// no clinical data is ever written to local storage.
class Api {
  Api({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  final http.Client _http = http.Client();
  String? _access;
  String? _refresh;
  Future<bool>? _refreshing;
  VoidCallback? onSessionExpired;

  String? get accessToken => _access;
  bool get hasSession => _refresh != null;

  Future<void> restore() async {
    _refresh = await _storage.read(key: 'enk_refresh');
  }

  Future<void> saveSession(Map<String, dynamic> s) async {
    _access = s['accessToken'] as String?;
    _refresh = s['refreshToken'] as String?;
    await _storage.write(key: 'enk_refresh', value: _refresh);
  }

  Future<void> clear() async {
    _access = null;
    _refresh = null;
    await _storage.delete(key: 'enk_refresh');
  }

  static String newKey() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Uri _uri(String path, [Map<String, String>? q]) => Uri.parse('$kApiBase/api/v1$path').replace(queryParameters: q);

  Future<dynamic> get(String path, {Map<String, String>? query}) => _send('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body]) => _send('POST', path, body: body);
  Future<dynamic> put(String path, [Object? body]) => _send('PUT', path, body: body);
  Future<dynamic> patch(String path, [Object? body]) => _send('PATCH', path, body: body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(String method, String path, {Object? body, Map<String, String>? query, bool retried = false}) async {
    if (_access == null && _refresh != null && !retried) await _doRefresh();
    final req = http.Request(method, _uri(path, query));
    req.headers['Accept'] = 'application/json';
    if (_access != null) req.headers['Authorization'] = 'Bearer $_access';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    late http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 30)));
    } catch (_) {
      throw ApiException(0, 'NETWORK');
    }
    if (res.statusCode == 401 && !retried && _refresh != null) {
      if (await _doRefresh()) return _send(method, path, body: body, query: query, retried: true);
      onSessionExpired?.call();
    }
    return _decode(res);
  }

  Future<Map<String, dynamic>> upload(String purpose, List<int> bytes, String filename) async {
    final req = http.MultipartRequest('POST', _uri('/files'))
      ..fields['purpose'] = purpose
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    if (_access != null) req.headers['Authorization'] = 'Bearer $_access';
    final res = await http.Response.fromStream(await req.send());
    return _decode(res) as Map<String, dynamic>;
  }

  Future<Uint8List> download(String fileId) async {
    final res = await _http.get(_uri('/files/$fileId'), headers: {'Authorization': 'Bearer $_access'});
    if (res.statusCode != 200) throw ApiException(res.statusCode, 'DOWNLOAD_FAILED');
    return res.bodyBytes;
  }

  Future<bool> _doRefresh() {
    return _refreshing ??= () async {
      try {
        final res = await _http.post(_uri('/auth/refresh'), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'refreshToken': _refresh}));
        if (res.statusCode != 200) {
          await clear();
          return false;
        }
        await saveSession(jsonDecode(res.body) as Map<String, dynamic>);
        return true;
      } catch (_) {
        return false;
      } finally {
        _refreshing = null;
      }
    }();
  }

  dynamic _decode(http.Response res) {
    final text = utf8.decode(res.bodyBytes);
    final data = text.isEmpty ? null : jsonDecode(text);
    if (res.statusCode >= 200 && res.statusCode < 300) return data;
    final map = data is Map<String, dynamic> ? data : <String, dynamic>{};
    final code = map['code'] is String ? map['code'] as String : (map['message'] is List ? 'VALIDATION' : 'HTTP_${res.statusCode}');
    throw ApiException(res.statusCode, code, map);
  }
}
