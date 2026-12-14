import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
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

/// Connection state shown to the user: offline flag and writes waiting to upload.
class OfflineState {
  const OfflineState({this.offline = false, this.pending = 0, this.lastSync});
  final bool offline;
  final int pending;
  final DateTime? lastSync;
}

/// Writes that are safe to replay later, in order, when the connection returns.
final _replayable = <RegExp>[
  RegExp(r'^/appointments/[^/]+/(check-in|start-exam|complete|no-show|payment|accept|whatsapp-sent|chair)$'),
  RegExp(r'^/encounters$'),
  RegExp(r'^/encounters/[^/]+/(draft|sign)$'),
  RegExp(r'^/prescriptions$'),
  RegExp(r'^/patients/[^/]+/(allergies|conditions)$'),
  RegExp(r'^/clinic/agenda$'),
];

/// Reads worth keeping for offline use (today's board, files the doctor opened, schedules).
final _cacheable = <RegExp>[
  RegExp(r'^/(me|orgs/mine|users/me)$'),
  RegExp(r'^/clinic/'),
  RegExp(r'^/patients/'),
  RegExp(r'^/appointments'),
  RegExp(r'^/dental/'),
  RegExp(r'^/doctors/me/'),
  RegExp(r'^/orgs/[^/]+/(doctors|staff|incoming-investigations)$'),
];

/// Thin HTTP client: bearer auth, transparent refresh-token rotation,
/// idempotency keys for retry-safe writes, and stable error codes.
/// Tokens live in the platform keystore (Keychain / Keystore / DPAPI / WebCrypto).
/// For work during power or internet cuts, recent reads are cached and safe writes are
/// queued — both encrypted by the same keystore and wiped when the session is revoked.
class Api {
  Api({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  final http.Client _http = http.Client();
  String? _access;
  String? _refresh;
  Future<bool>? _refreshing;
  VoidCallback? onSessionExpired;
  /// The server says this session needs the clinic PIN before anything else.
  VoidCallback? onPinRequired;

  /// Clinic accounts kept on this device (e.g. the doctor and the secretary sharing one tablet).
  /// Each is protected server-side by its own PIN; tokens alone open nothing once locked.
  final Map<String, Map<String, dynamic>> accounts = {};
  String? activeUserId;

  final offline = ValueNotifier<OfflineState>(const OfflineState());
  Timer? _syncTimer;

  String? get accessToken => _access;
  bool get hasSession => _refresh != null;

  Future<void> restore() async {
    _refresh = await _storage.read(key: 'enk_refresh');
    activeUserId = await _storage.read(key: 'enk_active');
    try {
      final raw = await _storage.read(key: 'enk_accounts');
      if (raw != null) {
        for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries) {
          accounts[e.key] = (e.value as Map).cast<String, dynamic>();
        }
      }
    } catch (_) {}
  }

  Future<void> _persistAccounts() async {
    await _storage.write(key: 'enk_accounts', value: jsonEncode(accounts));
    if (activeUserId != null) await _storage.write(key: 'enk_active', value: activeUserId);
  }

  Future<void> saveSession(Map<String, dynamic> s) async {
    _access = s['accessToken'] as String?;
    _refresh = s['refreshToken'] as String?;
    await _storage.write(key: 'enk_refresh', value: _refresh);
    if (activeUserId != null && accounts.containsKey(activeUserId)) {
      accounts[activeUserId!]!['refresh'] = _refresh;
      await _persistAccounts();
    }
  }

  /// Keep the current session as a clinic account on this device.
  Future<void> rememberAccount({required String userId, required String name, required String kind}) async {
    activeUserId = userId;
    accounts[userId] = {'name': name, 'kind': kind, 'refresh': _refresh};
    await _persistAccounts();
  }

  Future<void> useAccount(String userId) async {
    final a = accounts[userId];
    if (a == null) return;
    activeUserId = userId;
    _access = null;
    _refresh = a['refresh'] as String?;
    await _storage.write(key: 'enk_refresh', value: _refresh);
    await _persistAccounts();
  }

  /// Opens the active account with its PIN.
  Future<void> pinUnlock(String pin) async {
    late http.Response res;
    try {
      res = await _http.post(_uri('/auth/pin/unlock'), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'refreshToken': _refresh, 'pin': pin})).timeout(const Duration(seconds: 15));
    } catch (_) {
      // No internet: accept the PIN against the verifier saved at the last online unlock,
      // so the clinic keeps working from its offline copy. The server session stays locked.
      if (await _offlinePinOk(pin)) {
        _markOffline();
        return;
      }
      throw ApiException(0, 'NETWORK');
    }
    final data = _decode(res) as Map<String, dynamic>;
    await saveSession(data);
    await _saveOfflinePin(pin);
  }

  String _pinDigest(String pin, String salt) {
    List<int> d = utf8.encode('enk-pin|$_ns|$pin|$salt');
    for (var i = 0; i < 5000; i++) {
      d = sha256.convert(d).bytes;
    }
    return base64Encode(d);
  }

  Future<void> _saveOfflinePin(String pin) async {
    final salt = newKey();
    await _storage.write(key: 'enk_pinv_$_ns', value: '$salt:${_pinDigest(pin, salt)}');
  }

  Future<bool> _offlinePinOk(String pin) async {
    final v = await _storage.read(key: 'enk_pinv_$_ns');
    if (v == null || !v.contains(':')) return false;
    final salt = v.substring(0, v.indexOf(':'));
    return v.substring(v.indexOf(':') + 1) == _pinDigest(pin, salt);
  }

  /// Locks the active session on the server; the refresh token stays but opens nothing without the PIN.
  Future<void> lock() async {
    try {
      if (_access != null) await post('/auth/lock');
    } catch (_) {}
    _access = null;
  }

  Future<String?> readPref(String k) => _storage.read(key: 'enk_pref_$k');
  Future<void> writePref(String k, String v) => _storage.write(key: 'enk_pref_$k', value: v);

  /// Start a fresh sign-in without touching the saved clinic accounts.
  void detachActive() {
    activeUserId = null;
    _access = null;
    _refresh = null;
  }

  Future<void> removeAccount(String userId) async {
    accounts.remove(userId);
    if (activeUserId == userId) {
      activeUserId = null;
      _access = null;
      _refresh = null;
      await _storage.delete(key: 'enk_refresh');
      await _storage.delete(key: 'enk_active');
    }
    await _storage.write(key: 'enk_accounts', value: jsonEncode(accounts));
  }

  Future<void> forgetAccounts() async {
    accounts.clear();
    activeUserId = null;
    await _storage.delete(key: 'enk_accounts');
    await _storage.delete(key: 'enk_active');
  }

  Future<void> clear() async {
    await wipeOfflineData();
    _access = null;
    _refresh = null;
    await _storage.delete(key: 'enk_refresh');
    if (activeUserId != null) {
      accounts.remove(activeUserId);
      activeUserId = null;
      await _persistAccounts();
    }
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

  Future<dynamic> _send(String method, String path, {Object? body, Map<String, String>? query, bool retried = false, bool replay = false}) async {
    if (_access == null && _refresh != null && !retried) {
      await _doRefresh();
      if (_pinBlocked) throw ApiException(401, 'PIN_REQUIRED');
    }
    final req = http.Request(method, _uri(path, query));
    req.headers['Accept'] = 'application/json';
    if (_access != null) req.headers['Authorization'] = 'Bearer $_access';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    late http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 20)));
    } catch (_) {
      _markOffline();
      if (method == 'GET') {
        final cached = await _readCache(path, query);
        if (cached != null) return cached;
      } else if (!replay && _replayable.any((r) => r.hasMatch(path))) {
        await _enqueue(method, path, body);
        throw ApiException(0, 'QUEUED_OFFLINE');
      }
      throw ApiException(0, 'NETWORK');
    }
    if (offline.value.offline) _markOnline();
    if (res.statusCode == 401 && _isPinRequired(res)) {
      _access = null;
      onPinRequired?.call();
      throw ApiException(401, 'PIN_REQUIRED');
    }
    if (res.statusCode == 401 && !retried && _refresh != null) {
      if (await _doRefresh()) return _send(method, path, body: body, query: query, retried: true, replay: replay);
      if (_pinBlocked) throw ApiException(401, 'PIN_REQUIRED');
      onSessionExpired?.call();
    }
    final data = _decode(res);
    if (method == 'GET' && _cacheable.any((r) => r.hasMatch(path))) unawaited(_writeCache(path, query, data));
    return data;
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
        _pinBlocked = res.statusCode == 401 && _isPinRequired(res);
        if (_pinBlocked) {
          onPinRequired?.call();
          return false;
        }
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

  bool _pinBlocked = false;

  bool _isPinRequired(http.Response res) {
    try {
      return (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['code'] == 'PIN_REQUIRED';
    } catch (_) {
      return false;
    }
  }

  dynamic _decode(http.Response res) {
    final text = utf8.decode(res.bodyBytes);
    final data = text.isEmpty ? null : jsonDecode(text);
    if (res.statusCode >= 200 && res.statusCode < 300) return data;
    final map = data is Map<String, dynamic> ? data : <String, dynamic>{};
    final code = map['code'] is String ? map['code'] as String : (map['message'] is List ? 'VALIDATION' : 'HTTP_${res.statusCode}');
    throw ApiException(res.statusCode, code, map);
  }

  // ─────────────────────────── offline ───────────────────────────

  String get _ns => activeUserId ?? 'anon';
  String _hash(String x) {
    var h = 0x811c9dc5;
    for (final c in x.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16);
  }

  String _cacheKey(String path, Map<String, String>? q) => 'enk_c_${_ns}_${_hash('$path?${q == null ? '' : Uri(queryParameters: q).query}')}';

  Future<void> _writeCache(String path, Map<String, String>? q, dynamic data) async {
    try {
      final key = _cacheKey(path, q);
      await _storage.write(key: key, value: jsonEncode({'t': DateTime.now().toIso8601String(), 'd': data}));
      final idxKey = 'enk_cidx_$_ns';
      final idx = ((jsonDecode(await _storage.read(key: idxKey) ?? '[]') as List).cast<String>())..remove(key)..add(key);
      while (idx.length > 150) {
        await _storage.delete(key: idx.removeAt(0));
      }
      await _storage.write(key: idxKey, value: jsonEncode(idx));
    } catch (_) {}
  }

  Future<dynamic> _readCache(String path, Map<String, String>? q) async {
    try {
      final raw = await _storage.read(key: _cacheKey(path, q));
      if (raw == null) return null;
      return (jsonDecode(raw) as Map)['d'];
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _outbox() async {
    try {
      return ((jsonDecode(await _storage.read(key: 'enk_outbox_$_ns') ?? '[]') as List).cast<Map>()).map((e) => e.cast<String, dynamic>()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveOutbox(List<Map<String, dynamic>> box) async {
    await _storage.write(key: 'enk_outbox_$_ns', value: jsonEncode(box));
    offline.value = OfflineState(offline: offline.value.offline, pending: box.length, lastSync: offline.value.lastSync);
  }

  Future<void> _enqueue(String method, String path, Object? body) async {
    final box = await _outbox();
    final sig = '$method $path ${jsonEncode(body)}';
    if (box.any((e) => e['sig'] == sig)) return; // a double tap while offline
    box.add({'m': method, 'p': path, 'b': body, 'sig': sig, 'at': DateTime.now().toIso8601String()});
    await _saveOutbox(box);
  }

  void _markOffline() {
    if (!offline.value.offline) offline.value = OfflineState(offline: true, pending: offline.value.pending, lastSync: offline.value.lastSync);
    _syncTimer ??= Timer.periodic(const Duration(seconds: 15), (_) => syncNow());
  }

  void _markOnline() {
    offline.value = OfflineState(offline: false, pending: offline.value.pending, lastSync: offline.value.lastSync);
    unawaited(syncNow());
  }

  bool _syncing = false;

  /// Checks the connection and uploads queued writes in the order they were made.
  Future<void> syncNow() async {
    if (_syncing) return;
    _syncing = true;
    try {
      try {
        final r = await _http.get(Uri.parse('$kApiBase/health')).timeout(const Duration(seconds: 8));
        if (r.statusCode >= 500) return;
      } catch (_) {
        return; // still offline
      }
      var box = await _outbox();
      while (box.isNotEmpty) {
        final e = box.first;
        try {
          await _send(e['m'] as String, e['p'] as String, body: e['b'], replay: true);
        } on ApiException catch (x) {
          if (x.status == 0) return; // connection dropped again; keep the rest
          // Rejected by the server (e.g. already done elsewhere): drop it, keep going.
        }
        box = (await _outbox())..removeAt(0);
        await _saveOutbox(box);
      }
      _syncTimer?.cancel();
      _syncTimer = null;
      offline.value = OfflineState(offline: false, pending: 0, lastSync: DateTime.now());
    } finally {
      _syncing = false;
    }
  }

  /// Called when the session is revoked (lost device) or on sign-out.
  Future<void> wipeOfflineData() async {
    try {
      final idxKey = 'enk_cidx_$_ns';
      for (final k in (jsonDecode(await _storage.read(key: idxKey) ?? '[]') as List).cast<String>()) {
        await _storage.delete(key: k);
      }
      await _storage.delete(key: idxKey);
      await _storage.delete(key: 'enk_outbox_$_ns');
      await _storage.delete(key: 'enk_pinv_$_ns');
    } catch (_) {}
    offline.value = const OfflineState();
  }

  /// Restores the pending count after an app restart.
  Future<void> loadOfflineState() async {
    final box = await _outbox();
    offline.value = OfflineState(pending: box.length);
    if (box.isNotEmpty) _markOffline();
  }
}
