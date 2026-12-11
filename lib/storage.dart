import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import 'models.dart';

/// Saves notebooks in the browser's IndexedDB through Hive.
/// Notebook details and each page's strokes are stored as JSON strings.
class NoteStore extends ChangeNotifier {
  late Box<String> _notebooks;
  late Box<String> _pages;
  late Box<dynamic> _settings;

  Future<void> init() async {
    _notebooks = await Hive.openBox<String>('notebooks');
    _pages = await Hive.openBox<String>('pages');
    _settings = await Hive.openBox<dynamic>('settings');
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

  Future<void> saveNotebook(Notebook notebook) async {
    await _notebooks.put(notebook.id, jsonEncode(notebook.toJson()));
    notifyListeners();
  }

  Future<void> deleteNotebook(Notebook notebook) async {
    await _pages.deleteAll(notebook.pageIds);
    await _notebooks.delete(notebook.id);
    notifyListeners();
  }

  NotebookPage loadPage(String id) {
    final json = _pages.get(id);
    if (json == null) return NotebookPage(id: id);
    return NotebookPage.fromJson(jsonDecode(json) as Map<String, dynamic>);
  }

  Future<void> savePage(NotebookPage page) =>
      _pages.put(page.id, jsonEncode(page.toJson()));

  Future<void> deletePage(String id) => _pages.delete(id);

  T setting<T>(String key, T fallback) {
    final value = _settings.get(key);
    return value is T ? value : fallback;
  }

  Future<void> setSetting(String key, Object value) =>
      _settings.put(key, value);

  // ---- Backup ----

  String exportJson() {
    return jsonEncode({
      'app': 'class_notes',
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
      if (data is! Map || data['app'] != 'class_notes') {
        throw const FormatException('Not a Class Notes backup');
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
        await _pages.deleteAll(old.pageIds);
      }
      for (final page in pages) {
        await savePage(page);
      }
      await _notebooks.put(notebook.id, jsonEncode(notebook.toJson()));
    }
    notifyListeners();
  }
}
