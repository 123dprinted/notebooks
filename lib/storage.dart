import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import 'models.dart';

/// One record's sync state: when it last changed, whether that change was
/// a deletion, and whether the change still has to be sent to the server.
typedef SyncMeta = ({int t, bool deleted, bool dirty});

/// Saves notebooks in the browser's IndexedDB through Hive.
/// Notebook details and each page's strokes are stored as JSON strings.
///
/// Attached documents (PDFs) are kept as bytes in the `docs` box, which is
/// lazy: a file is only read when it is opened or sent.
///
/// For syncing (see `sync.dart`), every record also has a [SyncMeta] in the
/// `sync` box, keyed `n/<id>` for a notebook, `p/<id>` for a page and `d/<id>`
/// for a document. Local
/// saves and deletes mark the record dirty; the sync sends it and clears the
/// mark. Deleted records keep their entry so the deletion reaches the server.
class NoteStore extends ChangeNotifier {
  /// [boxPrefix] lets tests run two independent stores side by side.
  NoteStore({this.boxPrefix = ''});

  final String boxPrefix;
  late Box<String> _notebooks;
  late Box<String> _pages;
  late LazyBox<Uint8List> _docs;
  late Box<dynamic> _settings;
  late Box<List<dynamic>> _sync;

  final _remoteChanges = StreamController<String>.broadcast();

  /// Called after every local change, so the sync can send it soon.
  VoidCallback? onLocalChange;

  /// Keys (`n/<id>`, `p/<id>`, `d/<id>`) of records just replaced by the sync with a
  /// newer copy from another device, so an open notebook can reload them.
  Stream<String> get remoteChanges => _remoteChanges.stream;

  Future<void> init() async {
    _notebooks = await Hive.openBox<String>('${boxPrefix}notebooks');
    _pages = await Hive.openBox<String>('${boxPrefix}pages');
    _docs = await Hive.openLazyBox<Uint8List>('${boxPrefix}docs');
    _settings = await Hive.openBox<dynamic>('${boxPrefix}settings');
    _sync = await Hive.openBox<List<dynamic>>('${boxPrefix}sync');
    // Records saved before syncing existed: send them, unless the server
    // already has a copy (time 1 loses to any real change).
    for (final id in _notebooks.keys) {
      if (!_sync.containsKey('n/$id')) {
        await _sync.put('n/$id', [1, false, true]);
      }
    }
    for (final id in _pages.keys) {
      if (!_sync.containsKey('p/$id')) {
        await _sync.put('p/$id', [1, false, true]);
      }
    }
  }

  @override
  void dispose() {
    _remoteChanges.close();
    super.dispose();
  }

  // ---- Sync bookkeeping ----

  Future<void> _mark(String key, {bool deleted = false}) async {
    // Strictly increasing, so a quick second change always counts as newer.
    final previous = _sync.get(key)?.first as int? ?? 0;
    final t = math.max(DateTime.now().millisecondsSinceEpoch, previous + 1);
    await _sync.put(key, [t, deleted, true]);
    onLocalChange?.call();
  }

  /// Every record's sync state.
  Map<String, SyncMeta> syncMeta() => {
    for (final key in _sync.keys.cast<String>())
      if (_sync.get(key) case [final int t, final bool d, final bool dirty])
        key: (t: t, deleted: d, dirty: dirty),
  };

  /// Whether [key]'s latest change still has to reach the server.
  bool isDirty(String key) => _sync.get(key)?[2] == true;

  /// The JSON to send for [key], or null if it isn't stored here.
  Future<Map<String, dynamic>?> exportRecord(String key) async {
    final id = key.substring(2);
    if (key.startsWith('d/')) {
      final bytes = await _docs.get(id);
      return bytes == null ? null : {'id': id, 'pdf': base64Encode(bytes)};
    }
    final json = key.startsWith('n/') ? _notebooks.get(id) : _pages.get(id);
    return json == null ? null : jsonDecode(json) as Map<String, dynamic>;
  }

  /// The server now has the change made at [t]. A newer local change made
  /// while it was being sent stays marked.
  Future<void> markSynced(String key, int t) async {
    final meta = _sync.get(key);
    if (meta != null && meta[0] == t) await _sync.put(key, [t, meta[1], false]);
  }

  /// Stores a newer copy of a record from the server (or its deletion).
  Future<void> applyRemote(
    String key,
    int t, {
    required bool deleted,
    Map<String, dynamic>? body,
  }) async {
    final id = key.substring(2);
    if (key.startsWith('d/')) {
      final pdf = body?['pdf'];
      if (deleted || pdf is! String) {
        await _docs.delete(id);
      } else {
        await _docs.put(id, base64Decode(pdf));
      }
    } else {
      final box = key.startsWith('n/') ? _notebooks : _pages;
      if (deleted || body == null) {
        await box.delete(id);
      } else {
        await box.put(id, jsonEncode(body));
      }
    }
    await _sync.put(key, [t, deleted, false]);
    _remoteChanges.add(key);
    notifyListeners();
  }

  List<Notebook> get notebooks {
    final list = [
      for (final json in _notebooks.values)
        Notebook.fromJson(jsonDecode(json) as Map<String, dynamic>),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  Future<Notebook> createNotebook({
    required String name,
    required int color,
    required PaperStyle paper,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final page = NotebookPage(id: newId());
    final notebook = Notebook(
      id: newId(),
      name: name,
      color: color,
      paper: paper,
      pageIds: [page.id],
      createdAt: now,
      updatedAt: now,
    );
    await savePage(page);
    await saveNotebook(notebook);
    return notebook;
  }

  /// The stored copy of a notebook, or null if it is gone.
  Notebook? loadNotebook(String id) {
    final json = _notebooks.get(id);
    if (json == null) return null;
    return Notebook.fromJson(jsonDecode(json) as Map<String, dynamic>);
  }

  Future<void> saveNotebook(Notebook notebook) async {
    await _notebooks.put(notebook.id, jsonEncode(notebook.toJson()));
    await _mark('n/${notebook.id}');
    notifyListeners();
  }

  Future<void> deleteNotebook(Notebook notebook) async {
    for (final id in notebook.pageIds) {
      await deletePage(id);
    }
    for (final doc in notebook.docs) {
      await deleteDocument(doc.id);
    }
    await _notebooks.delete(notebook.id);
    await _settings.delete('layout/${notebook.id}');
    await _mark('n/${notebook.id}', deleted: true);
    notifyListeners();
  }

  NotebookPage loadPage(String id) {
    final json = _pages.get(id);
    if (json == null) return NotebookPage(id: id);
    return NotebookPage.fromJson(jsonDecode(json) as Map<String, dynamic>);
  }

  Future<void> savePage(NotebookPage page) async {
    await _pages.put(page.id, jsonEncode(page.toJson()));
    await _mark('p/${page.id}');
  }

  Future<void> deletePage(String id) async {
    await _pages.delete(id);
    await _mark('p/$id', deleted: true);
  }

  /// An attached document's file, or null if it isn't on this device (yet:
  /// a sync may still bring it).
  Future<Uint8List?> loadDocument(String id) => _docs.get(id);

  Future<void> saveDocument(String id, Uint8List bytes) async {
    await _docs.put(id, bytes);
    await _mark('d/$id');
  }

  Future<void> deleteDocument(String id) async {
    await _docs.delete(id);
    await _mark('d/$id', deleted: true);
  }

  T setting<T>(String key, T fallback) {
    final value = _settings.get(key);
    return value is T ? value : fallback;
  }

  Future<void> setSetting(String key, Object value) =>
      _settings.put(key, value);

  // ---- Backup ----
  //
  // Backups hold the notebooks and pages, not attached documents' files
  // (which can be large and are easy to download again): a restored
  // notebook lists them, and their files come back with a sync.

  String exportJson() {
    return jsonEncode({
      'app': 'notebooks',
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'notebooks': [
        for (final nb in notebooks)
          {
            ...nb.toJson(),
            'pages': [for (final id in nb.pageIds) loadPage(id).toJson()],
          },
      ],
    });
  }

  /// Parses a backup without saving it. Throws [FormatException] if the
  /// text is not a backup from this app.
  static List<(Notebook, List<NotebookPage>)> parseBackup(String text) {
    try {
      final data = jsonDecode(text);
      // Backups from before the app was renamed say 'class_notes'.
      if (data is! Map ||
          (data['app'] != 'notebooks' && data['app'] != 'class_notes')) {
        throw const FormatException('Not a Notebooks backup');
      }
      return [
        for (final raw in data['notebooks'] as List)
          (
            Notebook.fromJson((raw as Map).cast<String, dynamic>()),
            [
              for (final p in raw['pages'] as List)
                NotebookPage.fromJson((p as Map).cast<String, dynamic>()),
            ],
          ),
      ];
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('Backup file is damaged: $e');
    }
  }

  /// Adds the backup's notebooks. A notebook that already exists here is
  /// replaced by the backup's copy.
  Future<void> importBackup(List<(Notebook, List<NotebookPage>)> items) async {
    for (final (notebook, pages) in items) {
      final existing = _notebooks.get(notebook.id);
      if (existing != null) {
        final old = Notebook.fromJson(
          jsonDecode(existing) as Map<String, dynamic>,
        );
        for (final id in old.pageIds) {
          if (!notebook.pageIds.contains(id)) await deletePage(id);
        }
      }
      for (final page in pages) {
        await savePage(page);
      }
      await _notebooks.put(notebook.id, jsonEncode(notebook.toJson()));
      await _mark('n/${notebook.id}');
    }
    notifyListeners();
  }
}
