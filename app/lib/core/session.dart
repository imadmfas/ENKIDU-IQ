import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'api.dart';

enum Workspace { patient, doctor, frontDesk, pharmacy, lab, orgAdmin, platformAdmin, finance }

/// Authenticated user state and the realtime connection.
class Session extends ChangeNotifier {
  Session(this.api) {
    api.onSessionExpired = signOut;
  }

  final Api api;
  Map<String, dynamic>? me;
  bool loading = true;
  Workspace? current;
  Locale locale = const Locale('ar');
  io.Socket? _socket;
  final _listeners = <String, List<void Function(dynamic)>>{};

  bool get signedIn => me != null;
  String get name => (me?['fullNameAr'] as String?) ?? '';
  Map<String, dynamic>? get patient => me?['patient'] as Map<String, dynamic>?;
  Map<String, dynamic>? get doctor => me?['doctor'] as Map<String, dynamic>?;
  bool get doctorVerified => doctor?['verificationStatus'] == 'VERIFIED';
  List<Map<String, dynamic>> get memberships => ((me?['memberships'] as List?) ?? const []).cast<Map<String, dynamic>>();
  List<String> get platformRoles => ((me?['platformRoles'] as List?) ?? const []).cast<String>();
  bool get isPartner => me?['partner'] != null;

  List<Map<String, dynamic>> orgsWithRoles(List<String> roles) =>
      memberships.where((m) => roles.contains(m['role']) && (m['org'] as Map)['status'] == 'VERIFIED').map((m) => m['org'] as Map<String, dynamic>).toList();

  /// Workspaces derived from what the server says this person is — never from client claims.
  List<Workspace> get workspaces {
    final w = <Workspace>[Workspace.patient];
    if (doctor != null) w.add(Workspace.doctor);
    if (orgsWithRoles(['RECEPTIONIST', 'NURSE']).isNotEmpty) w.add(Workspace.frontDesk);
    if (orgsWithRoles(['PHARMACIST']).isNotEmpty) w.add(Workspace.pharmacy);
    if (orgsWithRoles(['LAB_MANAGER', 'LAB_TECH', 'RADIOLOGIST']).isNotEmpty) w.add(Workspace.lab);
    if (memberships.any((m) => m['role'] == 'ORG_OWNER')) w.add(Workspace.orgAdmin);
    if (platformRoles.any((r) => ['PLATFORM_OWNER', 'SUPER_ADMIN', 'SUPPORT', 'AUDITOR', 'TECH_ADMIN'].contains(r))) w.add(Workspace.platformAdmin);
    if (isPartner || platformRoles.contains('FINANCE_ADMIN')) w.add(Workspace.finance);
    return w;
  }

  Future<void> bootstrap() async {
    await api.restore();
    if (api.hasSession) {
      try {
        await refreshMe();
      } catch (_) {
        await api.clear();
      }
    }
    loading = false;
    notifyListeners();
  }

  Future<void> refreshMe() async {
    me = await api.get('/me') as Map<String, dynamic>;
    final ws = workspaces;
    if (current == null || !ws.contains(current)) {
      // Professionals land in their work area; everyone else in "My health".
      const priority = [Workspace.doctor, Workspace.pharmacy, Workspace.frontDesk, Workspace.lab, Workspace.finance, Workspace.platformAdmin, Workspace.orgAdmin, Workspace.patient];
      current = priority.firstWhere(ws.contains);
    }
    _connectSocket();
    notifyListeners();
  }

  Future<void> completeLogin(Map<String, dynamic> tokens) async {
    await api.saveSession(tokens);
    await refreshMe();
  }

  void switchTo(Workspace w) {
    current = w;
    notifyListeners();
  }

  void toggleLocale() {
    locale = locale.languageCode == 'ar' ? const Locale('en') : const Locale('ar');
    notifyListeners();
  }

  Future<void> signOut() async {
    try {
      if (api.accessToken != null) await api.post('/auth/logout');
    } catch (_) {}
    _socket?.dispose();
    _socket = null;
    await api.clear();
    me = null;
    current = null;
    notifyListeners();
  }

  // ───────────── realtime (identifiers only; content is fetched over REST) ─────────────

  void on(String event, void Function(dynamic) fn) => (_listeners[event] ??= []).add(fn);
  void off(String event, void Function(dynamic) fn) => _listeners[event]?.remove(fn);

  void _connectSocket() {
    if (_socket != null || api.accessToken == null) return;
    try {
      final s = io.io(kApiBase, io.OptionBuilder().setPath('/ws').setTransports(['websocket']).setAuth({'token': api.accessToken}).enableReconnection().build());
      for (final e in ['message:new', 'notification:new', 'conversation:read']) {
        s.on(e, (data) {
          for (final fn in List.of(_listeners[e] ?? const [])) {
            fn(data);
          }
        });
      }
      _socket = s;
    } catch (_) {
      // Realtime is an optimisation; screens also refresh on demand.
    }
  }
}
