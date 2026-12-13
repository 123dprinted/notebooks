import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'storage.dart';

enum SyncState {
  /// No sync server where the app is served from (for example a plain test
  /// server), so notes stay on this device only.
  unavailable,

  /// Talking to the server right now.
  syncing,

  /// Everything on this device is on the server.
  synced,

  /// The server couldn't be reached; changes wait on this device.
  offline,
}

/// Keeps the [NoteStore] in step with the Notebooks server that serves the
/// app (see `server/`). Works offline-first: notes are always saved on the
/// device, and sent when the server can be reached.
///
/// Each notebook and page is a record with the time of its last change. A
/// sync sends this device's unsent changes and takes the server's newer ones;
/// when both changed the same record, the later change wins. Documents go
/// first, then pages, then notebooks, so a notebook never arrives ahead of
/// what it refers to.
class SyncService {
  SyncService(this.store, {required Uri baseUri, http.Client? client})
    : _api = baseUri.resolve('api/'),
      _client = client ?? http.Client();

  final NoteStore store;
  final Uri _api;
  final http.Client _client;

  final state = ValueNotifier<SyncState>(SyncState.unavailable);

  /// When the last sync finished without problems.
  DateTime? lastSynced;

  bool _running = false;
  bool _again = false;
  bool _available = false;
  Timer? _debounce;
  Timer? _periodic;

  /// Syncs now, after each local change (once writing pauses), and every
  /// 30 seconds.
  void start() {
    store.onLocalChange = _changed;
    _periodic = Timer.periodic(const Duration(seconds: 30), (_) => sync());
    sync();
  }

  void dispose() {
    _debounce?.cancel();
    _periodic?.cancel();
    store.onLocalChange = null;
    _client.close();
    state.dispose();
  }

  /// Syncs and waits for it to finish, also when a sync is already running.
  /// Throws if the server can't be reached.
  Future<void> syncNow() async {
    while (_running) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await sync();
    if (state.value == SyncState.offline) {
      throw http.ClientException('The server couldn\'t be reached.');
    }
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1500), sync);
  }

  /// Runs one sync. A call during a sync runs another one right after.
  Future<void> sync() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      if (!_available) {
        _available = await _ping();
        if (!_available) {
          state.value = SyncState.unavailable;
          return;
        }
      }
      state.value = SyncState.syncing;
      await _syncOnce();
      lastSynced = DateTime.now();
      state.value = SyncState.synced;
    } catch (e) {
      debugPrint('Sync failed: $e');
      state.value = SyncState.offline;
    } finally {
      _running = false;
      if (_again) {
        _again = false;
        scheduleMicrotask(sync);
      }
    }
  }

  /// Whether a Notebooks server answers. A network error counts as
  /// offline (throws); any other answer means there is no server here.
  Future<bool> _ping() async {
    final res = await _client.get(_api.resolve('ping'));
    if (res.statusCode != 200) return false;
    try {
      final body = jsonDecode(res.body);
      return body is Map && body['app'] == 'notebooks';
    } on FormatException {
      return false;
    }
  }

  Future<void> _syncOnce() async {
    final remote = await _manifest();
    final local = store.syncMeta();

    // Send this device's changes that are newer than the server's.
    for (final key in _ordered(local.keys)) {
      final meta = local[key]!;
      if (!meta.dirty) continue;
      final server = remote[key];
      if (server != null && server.t > meta.t) continue; // taken below
      final body = meta.deleted ? null : await store.exportRecord(key);
      if (!meta.deleted && body == null) continue;
      final res = await _client.put(
        _api.resolve('rec/$key'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'t': meta.t, 'd': meta.deleted, 'body': body}),
      );
      if (res.statusCode == 200) {
        await store.markSynced(key, meta.t);
        remote[key] = (t: meta.t, deleted: meta.deleted);
      } else if (res.statusCode == 409) {
        // Another device changed it later; fetch that version below.
        remote[key] = (
          t: ((jsonDecode(res.body) as Map)['t'] as num).toInt(),
          deleted: false,
        );
      } else {
        throw http.ClientException('Saving $key: HTTP ${res.statusCode}');
      }
    }

    // Take the server's changes that are newer than this device's.
    final current = store.syncMeta();
    for (final key in _ordered(remote.keys)) {
      final server = remote[key]!;
      final mine = current[key];
      if (mine != null && mine.t >= server.t) continue;
      if (server.deleted) {
        // Nothing to download for a deletion.
        await store.applyRemote(key, server.t, deleted: true);
        continue;
      }
      final res = await _client.get(_api.resolve('rec/$key'));
      if (res.statusCode != 200) {
        throw http.ClientException('Loading $key: HTTP ${res.statusCode}');
      }
      final rec = jsonDecode(res.body) as Map<String, dynamic>;
      await store.applyRemote(
        key,
        (rec['t'] as num).toInt(),
        deleted: rec['d'] == true,
        body: (rec['body'] as Map?)?.cast<String, dynamic>(),
      );
    }
  }

  Future<Map<String, ({int t, bool deleted})>> _manifest() async {
    final res = await _client.get(_api.resolve('manifest'));
    if (res.statusCode != 200) {
      throw http.ClientException('Manifest: HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return {
      for (final MapEntry(:key, :value) in data.entries)
        key: (
          t: ((value as List)[0] as num).toInt(),
          deleted: value[1] == true,
        ),
    };
  }

  /// Documents first, then pages, then notebooks.
  static List<String> _ordered(Iterable<String> keys) => [
    ...keys.where((k) => k.startsWith('d/')),
    ...keys.where((k) => k.startsWith('p/')),
    ...keys.where((k) => k.startsWith('n/')),
  ];
}
