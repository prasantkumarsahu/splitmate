import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../data/store.dart';

/// Phone-to-phone sync over plain HTTP on the local Wi‑Fi.
///
/// Every request and response is signed with HMAC-SHA256 using the group's
/// secret (from the invite), so a phone that isn't in the group can neither
/// read nor change its data.
///
/// One sync of a group, started by phone A against phone B:
///   1. A → B  POST /pull {group, vector of A}  → B replies with rows A lacks
///      and B's own vector.
///   2. A merges them, then A → B  POST /push {group, rows B lacks}.
/// Both phones then hold the same rows.

const _maxSkew = Duration(minutes: 10);
const _timeout = Duration(seconds: 8);

String _sign(String secret, String ts, String path, String body) => Hmac(
  sha256,
  utf8.encode(secret),
).convert(utf8.encode('$ts\n$path\n$body')).toString();

bool _fresh(String? ts) {
  final t = int.tryParse(ts ?? '');
  if (t == null) return false;
  final diff = DateTime.now().millisecondsSinceEpoch - t;
  return diff.abs() < _maxSkew.inMilliseconds;
}

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var r = 0;
  for (var i = 0; i < a.length; i++) {
    r |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return r == 0;
}

Map<String, int> _vec(Object? v) =>
    (v as Map? ?? const {}).map((k, n) => MapEntry(k as String, n as int));

/// Answers sync requests from other phones.
class PeerServer {
  final Store store;
  final String Function() myName;

  /// Called after another phone synced with us.
  final void Function(String deviceId, String name, int received)? onSynced;
  HttpServer? _server;

  PeerServer(this.store, {required this.myName, this.onSynced});

  int get port => _server!.port;

  Future<int> start({int port = 0}) async {
    _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server!.listen(_handle, onError: (_) {});
    return _server!.port;
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/hello') {
        _json(res, 200, {'app': 'splitmate', 'id': store.deviceId});
        return;
      }
      if (req.method != 'POST' || (path != '/pull' && path != '/push')) {
        _json(res, 404, {'error': 'not found'});
        return;
      }
      final body = await utf8.decodeStream(req).timeout(_timeout);
      final groupId = req.headers.value('x-group') ?? '';
      final key = await store.groupKey(groupId);
      final ts = req.headers.value('x-ts');
      final sig = req.headers.value('x-sig') ?? '';
      if (key == null) {
        _json(res, 404, {'error': 'unknown group'});
        return;
      }
      if (!_fresh(ts) ||
          !_constantTimeEquals(sig, _sign(key.secret, ts!, path, body))) {
        _json(res, 401, {'error': 'bad signature'});
        return;
      }
      final j = jsonDecode(body) as Map<String, dynamic>;
      final Map<String, dynamic> reply;
      if (path == '/pull') {
        final rows = await store.missingFor(groupId, _vec(j['vector']));
        reply = {
          'id': store.deviceId,
          'name': myName(),
          'rows': rows.map(recordToJson).toList(),
          'vector': await store.vector(groupId),
        };
      } else {
        final rows = (j['rows'] as List)
            .map((r) => recordFromJson(r as Map<String, dynamic>))
            .toList();
        final n = await store.applyRemote(groupId, rows);
        onSynced?.call(j['id'] as String? ?? '', j['name'] as String? ?? '', n);
        reply = {'applied': n};
      }
      final out = jsonEncode(reply);
      final rts = '${DateTime.now().millisecondsSinceEpoch}';
      res.headers
        ..set('x-ts', rts)
        ..set('x-sig', _sign(key.secret, rts, '$path#reply', out));
      res.headers.contentType = ContentType.json;
      res.statusCode = 200;
      res.write(out);
      await res.close();
    } catch (e) {
      try {
        _json(res, 400, {'error': '$e'});
      } catch (_) {}
    }
  }

  void _json(HttpResponse res, int status, Object body) {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    res.close();
  }
}

class SyncResult {
  final String peerId;
  final String peerName;
  final int received;
  final int sent;
  const SyncResult(this.peerId, this.peerName, this.received, this.sent);
}

class SyncException implements Exception {
  final String message;
  final int? status;
  SyncException(this.message, [this.status]);
  @override
  String toString() => 'SyncException($status): $message';
}

/// Syncs this phone's groups with one other phone.
class PeerClient {
  final Store store;
  final String Function() myName;
  final HttpClient _http = HttpClient()..connectionTimeout = _timeout;

  PeerClient(this.store, {required this.myName});

  void close() => _http.close(force: true);

  /// Syncs one group with the phone at [host]:[port]. Returns null when that
  /// phone isn't in this group.
  Future<SyncResult?> syncGroup(String host, int port, String groupId) async {
    final key = await store.groupKey(groupId);
    if (key == null) return null;
    final pull = await _post(host, port, '/pull', key.groupId, key.secret, {
      'id': store.deviceId,
      'name': myName(),
      'vector': await store.vector(groupId),
    });
    if (pull == null) return null;
    final rows = (pull['rows'] as List)
        .map((r) => recordFromJson(r as Map<String, dynamic>))
        .toList();
    final received = await store.applyRemote(groupId, rows);
    final toSend = await store.missingFor(groupId, _vec(pull['vector']));
    if (toSend.isNotEmpty) {
      await _post(host, port, '/push', key.groupId, key.secret, {
        'id': store.deviceId,
        'name': myName(),
        'rows': toSend.map(recordToJson).toList(),
      });
    }
    return SyncResult(
      pull['id'] as String,
      pull['name'] as String? ?? '',
      received,
      toSend.length,
    );
  }

  /// Syncs every group both phones share.
  Future<List<SyncResult>> syncAll(String host, int port) async {
    final out = <SyncResult>[];
    for (final g in await store.groups()) {
      final r = await syncGroup(host, port, g.groupId);
      if (r != null) out.add(r);
    }
    return out;
  }

  Future<Map<String, dynamic>?> _post(
    String host,
    int port,
    String path,
    String groupId,
    String secret,
    Map<String, dynamic> body,
  ) async {
    final text = jsonEncode(body);
    final ts = '${DateTime.now().millisecondsSinceEpoch}';
    final req = await _http.post(host, port, path).timeout(_timeout);
    req.headers
      ..set('x-group', groupId)
      ..set('x-ts', ts)
      ..set('x-sig', _sign(secret, ts, path, text));
    req.headers.contentType = ContentType.json;
    req.write(text);
    final res = await req.close().timeout(_timeout);
    final out = await utf8.decodeStream(res).timeout(_timeout);
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw SyncException(out, res.statusCode);
    }
    final rts = res.headers.value('x-ts');
    final rsig = res.headers.value('x-sig') ?? '';
    if (!_fresh(rts) ||
        !_constantTimeEquals(rsig, _sign(secret, rts!, '$path#reply', out))) {
      throw SyncException('reply not signed by a group member');
    }
    return jsonDecode(out) as Map<String, dynamic>;
  }
}
