import 'dart:async';

import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'api.dart';

enum Workspace { patient, doctor, dentist, frontDesk, pharmacy, lab, orgAdmin, platformAdmin, finance, blood }

/// Trial personas (staging only). Each maps to a synthetic demo account on the server.
class Persona {
  const Persona(this.id, this.workspace);
  final String id;
  final Workspace workspace;
}

const demoPersonas = [
  Persona('patient', Workspace.patient),
  Persona('doctor', Workspace.doctor),
  Persona('dentist', Workspace.dentist),
  Persona('pharmacist', Workspace.pharmacy),
  Persona('receptionist', Workspace.frontDesk),
  Persona('labTech', Workspace.lab),
  Persona('donor', Workspace.blood),
  Persona('bloodbank', Workspace.blood),
  Persona('clinicowner', Workspace.orgAdmin),
  Persona('storeowner', Workspace.orgAdmin),
  Persona('partner2', Workspace.platformAdmin),
  Persona('partner1', Workspace.finance),
];

/// Authenticated user state and the realtime connection.
class Session extends ChangeNotifier {
  Session(this.api) {
    api.onSessionExpired = signOut;
    api.onPinRequired = _onPinRequired;
    _lifecycle = AppLifecycleListener(onResume: _onResume, onHide: () => _hiddenAt = DateTime.now());
  }

  // ───────────── clinic gate (PIN per person on a shared clinic device) ─────────────

  /// The clinic is locked: only the gate is shown until someone enters their PIN.
  bool locked = false;
  /// Showing the sign-in screen to add another clinic account to this device.
  bool addingAccount = false;
  /// Minutes of inactivity before the clinic locks itself (0 = never).
  int autoLockMinutes = 5;
  Timer? _idle;
  DateTime? _hiddenAt;
  // ignore: unused_field
  late final AppLifecycleListener _lifecycle;

  static const demoPins = {'doctor': '1234', 'dentist': '1234', 'secretary': '0000'};

  bool get pinSet => me?['pinSet'] == true;

  /// Accounts of this clinic device for the gate (doctor first).
  List<MapEntry<String, Map<String, dynamic>>> get gateAccounts {
    const order = {'doctor': 0, 'dentist': 0, 'secretary': 1, 'other': 2};
    return api.accounts.entries.toList()..sort((a, b) => (order[a.value['kind']] ?? 3).compareTo(order[b.value['kind']] ?? 3));
  }

  void _onPinRequired() {
    if (locked) return;
    locked = true;
    _idle?.cancel();
    _socket?.dispose();
    _socket = null;
    notifyListeners();
  }

  void _onResume() {
    if (_hiddenAt != null && pinSet && autoLockMinutes > 0 && DateTime.now().difference(_hiddenAt!).inMinutes >= autoLockMinutes) lockNow();
    _hiddenAt = null;
  }

  /// Called on every touch while the clinic is open.
  void touch() {
    if (!pinSet || locked || autoLockMinutes <= 0) return;
    _idle?.cancel();
    _idle = Timer(Duration(minutes: autoLockMinutes), lockNow);
  }

  Future<void> setAutoLock(int minutes) async {
    autoLockMinutes = minutes;
    await api.writePref('autolock', '$minutes');
    touch();
    notifyListeners();
  }

  Future<void> lockNow() async {
    if (!pinSet || locked) return;
    await api.lock();
    _onPinRequired();
  }

  /// Open the clinic as one of this device's accounts.
  Future<void> unlock(String userId, String pin) async {
    await api.useAccount(userId);
    await api.pinUnlock(pin);
    locked = false;
    current = null;
    try {
      await refreshMe();
    } on ApiException catch (e) {
      if (e.status != 0) rethrow; // offline: keep the cached profile
    }
    touch();
  }

  void startAddAccount() {
    api.detachActive();
    addingAccount = true;
    notifyListeners();
  }

  void cancelAddAccount() {
    addingAccount = false;
    notifyListeners();
  }

  /// Remove a clinic account from this device (it must sign in again with its phone).
  Future<void> forgetDeviceAccount(String userId) async {
    await api.removeAccount(userId);
    if (api.accounts.isEmpty) locked = false;
    notifyListeners();
  }

  String _kindOf() {
    if (doctor != null) return isDentist ? 'dentist' : 'doctor';
    if (orgsWithRoles(['RECEPTIONIST', 'NURSE']).isNotEmpty) return 'secretary';
    return 'other';
  }

  final Api api;
  Map<String, dynamic>? me;
  bool loading = true;
  Workspace? current;
  Locale locale = const Locale('ar');
  /// True while the platform is in its open trial: no sign-in, one-tap personas.
  bool demoMode = false;
  String? persona;
  io.Socket? _socket;
  final _listeners = <String, List<void Function(dynamic)>>{};

  bool get signedIn => me != null;
  String get name => (me?['fullNameAr'] as String?) ?? '';
  Map<String, dynamic>? get patient => me?['patient'] as Map<String, dynamic>?;
  Map<String, dynamic>? get doctor => me?['doctor'] as Map<String, dynamic>?;
  bool get isDentist => doctor?['kind'] == 'DENTIST';
  bool get doctorVerified => doctor?['verificationStatus'] == 'VERIFIED';
  List<Map<String, dynamic>> get memberships => ((me?['memberships'] as List?) ?? const []).cast<Map<String, dynamic>>();
  List<String> get platformRoles => ((me?['platformRoles'] as List?) ?? const []).cast<String>();
  bool get isPartner => me?['partner'] != null;

  List<Map<String, dynamic>> orgsWithRoles(List<String> roles) =>
      memberships.where((m) => roles.contains(m['role']) && (m['org'] as Map)['status'] == 'VERIFIED').map((m) => m['org'] as Map<String, dynamic>).toList();

  /// Workspaces derived from what the server says this person is — never from client claims.
  List<Workspace> get workspaces {
    final w = <Workspace>[];
    if (doctor != null) w.add(isDentist ? Workspace.dentist : Workspace.doctor);
    if (orgsWithRoles(['RECEPTIONIST', 'NURSE']).any((o) => o['type'] == 'CLINIC' || o['type'] == 'HOSPITAL')) w.add(Workspace.frontDesk);
    if (orgsWithRoles(['PHARMACIST']).isNotEmpty) w.add(Workspace.pharmacy);
    if (orgsWithRoles(['LAB_MANAGER', 'LAB_TECH', 'RADIOLOGIST']).isNotEmpty) w.add(Workspace.lab);
    if (memberships.any((m) => m['role'] == 'ORG_OWNER')) w.add(Workspace.orgAdmin);
    if (platformRoles.any((r) => ['PLATFORM_OWNER', 'SUPER_ADMIN', 'SUPPORT', 'AUDITOR', 'TECH_ADMIN'].contains(r))) w.add(Workspace.platformAdmin);
    if (isPartner || platformRoles.contains('FINANCE_ADMIN')) w.add(Workspace.finance);
    // "My health" for people with a record, and for everyone who has nothing else yet.
    if (patient != null || (w.isEmpty && persona != 'donor' && persona != 'bloodbank') || !demoMode) w.insert(0, Workspace.patient);
    // The blood bank network is open to everyone.
    w.add(Workspace.blood);
    return w;
  }

  Future<void> bootstrap() async {
    try {
      final ref = await api.get('/public/reference') as Map<String, dynamic>;
      demoMode = ref['demoOpenAccess'] == true;
    } catch (_) {}
    await api.restore();
    await api.loadOfflineState();
    autoLockMinutes = int.tryParse(await api.readPref('autolock') ?? '') ?? 5;
    if (api.hasSession) {
      try {
        await refreshMe();
      } on ApiException catch (e) {
        if (e.code == 'PIN_REQUIRED') {
          locked = true;
        } else if (e.status != 0) {
          await api.clear(); // a network cut must not sign the doctor out
        }
      } catch (_) {
        await api.clear();
      }
    } else if (api.accounts.isNotEmpty) {
      locked = true;
    }
    loading = false;
    notifyListeners();
  }

  Future<void> refreshMe() async {
    me = await api.get('/me') as Map<String, dynamic>;
    addingAccount = false;
    if (pinSet) await api.rememberAccount(userId: me!['id'] as String, name: name, kind: _kindOf());
    final ws = workspaces;
    if (current == null || !ws.contains(current)) {
      // Professionals land in their work area; everyone else in "My health".
      const priority = [Workspace.doctor, Workspace.dentist, Workspace.pharmacy, Workspace.frontDesk, Workspace.lab, Workspace.finance, Workspace.platformAdmin, Workspace.orgAdmin, Workspace.patient];
      current = priority.firstWhere(ws.contains);
    }
    _connectSocket();
    notifyListeners();
  }

  /// One tap into the trial as a persona; switching personas replaces the session.
  Future<void> enterDemo(Persona p) async {
    if (signedIn) await _dropSession();
    await api.forgetAccounts();
    final tokens = await api.post('/auth/demo', {'persona': p.id}) as Map<String, dynamic>;
    persona = p.id;
    current = p.workspace;
    if (tokens['pinRequired'] == true) {
      // A clinic persona opens on the clinic gate, with the doctor and the secretary side by side.
      final companion = p.id == 'receptionist' ? 'doctor' : 'receptionist';
      try {
        final c = await api.post('/auth/demo', {'persona': companion}) as Map<String, dynamic>;
        await api.saveSession(c);
        await api.rememberAccount(userId: (c['user'] as Map)['id'] as String, name: '${(c['user'] as Map)['fullNameAr']}', kind: companion == 'receptionist' ? 'secretary' : 'doctor');
      } catch (_) {}
      api.detachActive();
      await api.saveSession(tokens);
      await api.rememberAccount(userId: (tokens['user'] as Map)['id'] as String, name: '${(tokens['user'] as Map)['fullNameAr']}', kind: switch (p.id) { 'receptionist' => 'secretary', 'dentist' => 'dentist', _ => 'doctor' });
      locked = true;
      notifyListeners();
      return;
    }
    await completeLogin(tokens);
    if (workspaces.contains(p.workspace)) current = p.workspace;
    notifyListeners();
  }

  Future<void> _dropSession() async {
    try {
      if (api.accessToken != null) await api.post('/auth/logout');
    } catch (_) {}
    _socket?.dispose();
    _socket = null;
    await api.clear();
    me = null;
  }

  Future<void> completeLogin(Map<String, dynamic> tokens) async {
    await api.saveSession(tokens);
    locked = false;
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
    if (demoMode) await api.forgetAccounts();
    _idle?.cancel();
    me = null;
    current = null;
    persona = null;
    locked = demoMode ? false : api.accounts.isNotEmpty;
    notifyListeners();
  }

  /// Leave the trial's clinic gate back to the persona page.
  Future<void> leaveDemoClinic() async {
    await api.forgetAccounts();
    await api.clear();
    me = null;
    locked = false;
    persona = null;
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
