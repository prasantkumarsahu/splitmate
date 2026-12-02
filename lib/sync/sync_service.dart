import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nsd/nsd.dart' as nsd;

import '../data/store.dart';
import 'peer_sync.dart';

const serviceType = '_splitmate._tcp';

class Peer {
  final String deviceId;
  final String host;
  final int port;
  String name;
  DateTime? lastSynced;
  String? lastError;

  Peer(this.deviceId, this.host, this.port, this.name);
}

enum SyncPhase { offline, idle, syncing }

/// Advertises this phone on the Wi‑Fi, finds other SplitMate phones, and
/// syncs with them: when found, after local edits, every 45 s, and on demand.
class SyncService extends ChangeNotifier {
  final Store store;
  String Function() myName;

  late final PeerServer _server = PeerServer(
    store,
    myName: () => myName(),
    onSynced: _onIncoming,
  );
  late final PeerClient _client = PeerClient(store, myName: () => myName());

  nsd.Registration? _registration;
  nsd.Discovery? _discovery;
  Timer? _periodic;
  Timer? _debounce;
  StreamSubscription<void>? _localSub;
  bool _running = false;
  Future<void>? _syncing;

  final Map<String, Peer> peers = {};
  SyncPhase phase = SyncPhase.offline;
  DateTime? lastSync;
  String? error;

  SyncService(this.store, {required this.myName});

  Future<void> start() async {
    if (_running) return;
    _running = true;
    error = null;
    try {
      final port = await _server.start();
      _registration = await nsd.register(
        nsd.Service(
          name: 'splitmate-${store.deviceId.substring(0, 8)}',
          type: serviceType,
          port: port,
          txt: {'id': Uint8List.fromList(store.deviceId.codeUnits)},
        ),
      );
      _discovery = await nsd.startDiscovery(
        serviceType,
        ipLookupType: nsd.IpLookupType.v4,
      );
      _discovery!.addServiceListener(_onService);
      phase = SyncPhase.idle;
    } catch (e) {
      error = 'Wi‑Fi sync unavailable: $e';
      phase = SyncPhase.offline;
    }
    _localSub = store.localChanges.listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 2), syncNow);
    });
    _periodic = Timer.periodic(const Duration(seconds: 45), (_) => syncNow());
    notifyListeners();
  }

  /// Stops advertising and closes the server, e.g. when the app is in the
  /// background. Peers are kept so the list doesn't flicker on resume.
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _periodic?.cancel();
    _debounce?.cancel();
    await _localSub?.cancel();
    try {
      if (_discovery != null) await nsd.stopDiscovery(_discovery!);
      if (_registration != null) await nsd.unregister(_registration!);
    } catch (_) {}
    _discovery = null;
    _registration = null;
    await _server.stop();
    phase = SyncPhase.offline;
    notifyListeners();
  }

  void _onService(nsd.Service s, nsd.ServiceStatus status) {
    final idBytes = s.txt?['id'];
    final id = idBytes == null ? null : String.fromCharCodes(idBytes);
    if (id == null || id == store.deviceId) return;
    if (status == nsd.ServiceStatus.lost) {
      peers.remove(id);
      notifyListeners();
      return;
    }
    final addr =
        s.addresses
            ?.where((a) => a.type == InternetAddressType.IPv4)
            .firstOrNull
            ?.address ??
        s.host;
    if (addr == null || s.port == null) return;
    final existing = peers[id];
    peers[id] = Peer(id, addr, s.port!, existing?.name ?? 'Nearby phone')
      ..lastSynced = existing?.lastSynced;
    notifyListeners();
    syncNow();
  }

  void _onIncoming(String deviceId, String name, int received) {
    final p = peers[deviceId];
    if (p != null) {
      if (name.isNotEmpty) p.name = name;
      p.lastSynced = DateTime.now();
    }
    lastSync = DateTime.now();
    notifyListeners();
  }

  /// Syncs with every phone found. Calls while a sync runs join that run.
  Future<void> syncNow() {
    if (!_running) return Future.value();
    return _syncing ??= _syncAll().whenComplete(() => _syncing = null);
  }

  Future<void> _syncAll() async {
    if (peers.isEmpty) return;
    phase = SyncPhase.syncing;
    notifyListeners();
    for (final p in peers.values.toList()) {
      try {
        final results = await _client.syncAll(p.host, p.port);
        if (results.isNotEmpty && results.first.peerName.isNotEmpty) {
          p.name = results.first.peerName;
        }
        p.lastSynced = DateTime.now();
        p.lastError = null;
        lastSync = DateTime.now();
      } catch (e) {
        p.lastError = e is SyncException && e.status == 401
            ? 'Group key mismatch'
            : 'Could not reach';
      }
    }
    phase = _running ? SyncPhase.idle : SyncPhase.offline;
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    _client.close();
    super.dispose();
  }
}
