// End-to-end sync tests: starts the real server (server/bin) on a free port
// and syncs two independent stores ("devices") through it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:notebooks/models.dart';
import 'package:notebooks/storage.dart';
import 'package:notebooks/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

late Directory tmp;
late Process server;
late Uri base;
var prefixCount = 0;

String get dart {
  final root = Platform.environment['FLUTTER_ROOT'];
  final candidate = root == null ? null : File('$root/bin/dart');
  return candidate != null && candidate.existsSync() ? candidate.path : 'dart';
}

/// A fresh store, as if on a new device.
Future<NoteStore> device() async {
  final store = NoteStore(boxPrefix: 'd${prefixCount++}_');
  await store.init();
  return store;
}

Stroke line(double y) => Stroke(color: 0xFF000000, width: 3)
  ..add(10, y, 0.5)
  ..add(200, y, 0.5);

void main() {
  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('notebooks_sync_test');
    Hive.init('${tmp.path}/hive');
    final web = await Directory('${tmp.path}/web').create();
    await File('${web.path}/index.html').writeAsString('<!DOCTYPE html>');
    server = await Process.start(dart, [
      'run',
      'server/bin/notebooks_server.dart',
      '--web',
      web.path,
      '--data',
      '${tmp.path}/data',
      '--port',
      '0',
    ]);
    server.stderr.transform(utf8.decoder).listen(stderr.write);
    final ready = Completer<Uri>();
    server.stdout.transform(utf8.decoder).listen((text) {
      final match = RegExp(r'http://[\d.]+:\d+').firstMatch(text);
      if (match != null && !ready.isCompleted) {
        ready.complete(Uri.parse('${match[0]}/'));
      }
    });
    base = await ready.future.timeout(const Duration(seconds: 60));
  });

  tearDownAll(() async {
    server.kill();
    await Hive.close();
    await tmp.delete(recursive: true);
  });

  test('a notebook written on one device appears on another', () async {
    final a = await device(), b = await device();
    final syncA = SyncService(a, baseUri: base);
    final syncB = SyncService(b, baseUri: base);

    final nb = await a.createNotebook(
      name: 'Calculus',
      color: 0xFF3F51B5,
      paper: PaperStyle.grid,
    );
    final page = a.loadPage(nb.pageIds.first)..strokes.add(line(100));
    await a.savePage(page);

    await syncA.sync();
    expect(syncA.state.value, SyncState.synced);
    expect(a.syncMeta().values.every((m) => !m.dirty), isTrue);

    await syncB.sync();
    expect(b.notebooks.map((n) => n.name), ['Calculus']);
    final onB = b.notebooks.single;
    expect(onB.paper, PaperStyle.grid);
    expect(b.loadPage(onB.pageIds.first).strokes, hasLength(1));
  });

  test('changes flow both ways, and the later edit of a page wins', () async {
    final a = await device(), b = await device();
    final syncA = SyncService(a, baseUri: base);
    final syncB = SyncService(b, baseUri: base);
    final nb = await a.createNotebook(
      name: 'Physics',
      color: 0xFF43A047,
      paper: PaperStyle.ruled,
    );
    await syncA.sync();
    await syncB.sync();
    final pageId = nb.pageIds.first;

    // B adds a page and writes on the first one; A then syncs.
    final onB = b.loadNotebook(nb.id)!;
    final newPage = NotebookPage(id: newId())..strokes.add(line(50));
    await b.savePage(newPage);
    onB.pageIds.add(newPage.id);
    await b.saveNotebook(onB);
    await b.savePage(b.loadPage(pageId)..strokes.add(line(300)));
    await syncB.sync();
    await syncA.sync();
    expect(a.loadNotebook(nb.id)!.pageIds, [pageId, newPage.id]);
    expect(a.loadPage(newPage.id).strokes, hasLength(1));
    expect(a.loadPage(pageId).strokes, hasLength(1));

    // Both edit the same page without syncing; B's edit is later.
    await a.savePage(a.loadPage(pageId)..strokes.add(line(400)));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await b.savePage(b.loadPage(pageId)..strokes.add(line(500)));
    await syncA.sync(); // A's edit reaches the server first...
    await syncB.sync(); // ...then B's later edit replaces it.
    await syncA.sync();
    final strokesA = a.loadPage(pageId).strokes.map((s) => s.pointAt(0).dy);
    final strokesB = b.loadPage(pageId).strokes.map((s) => s.pointAt(0).dy);
    expect(strokesB, [300, 500]);
    expect(strokesA, [300, 500]);
  });

  test('a deleted notebook is deleted on the other device', () async {
    final a = await device(), b = await device();
    final syncA = SyncService(a, baseUri: base);
    final syncB = SyncService(b, baseUri: base);
    final nb = await a.createNotebook(
      name: 'History',
      color: 0xFFE53935,
      paper: PaperStyle.blank,
    );
    await syncA.sync();
    await syncB.sync();
    expect(b.loadNotebook(nb.id), isNotNull);

    final removed = <String>[];
    final sub = b.remoteChanges.listen(removed.add);
    await a.deleteNotebook(nb);
    await syncA.sync();
    await syncB.sync();
    await Future<void>.delayed(Duration.zero); // deliver pending events
    await sub.cancel();
    expect(b.loadNotebook(nb.id), isNull);
    expect(b.notebooks.where((n) => n.id == nb.id), isEmpty);
    expect(removed, containsAll(['n/${nb.id}', 'p/${nb.pageIds.first}']));

    // A third device that never saw it doesn't get it either.
    final c = await device();
    await SyncService(c, baseUri: base).sync();
    expect(c.loadNotebook(nb.id), isNull);
  });

  test(
    'an attached document reaches the other device, and its removal',
    () async {
      final a = await device(), b = await device();
      final syncA = SyncService(a, baseUri: base);
      final syncB = SyncService(b, baseUri: base);
      final nb = await a.createNotebook(
        name: 'CprE 281',
        color: 0xFF3F51B5,
        paper: PaperStyle.ruled,
      );
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 a review'));
      const doc = DocRef(id: 'review1', name: 'Review.pdf', pages: 3, size: 17);
      await a.saveDocument(doc.id, pdf);
      nb.docs.add(doc);
      await a.saveNotebook(nb);
      final page = a.loadPage(nb.pageIds.first)..chatDocs.add(doc.id);
      await a.savePage(page);
      expect(a.isDirty('d/${doc.id}'), isTrue);

      await syncA.syncNow();
      expect(a.isDirty('d/${doc.id}'), isFalse);
      await syncB.sync();
      final onB = b.loadNotebook(nb.id)!;
      expect(onB.docs.single.name, 'Review.pdf');
      expect(onB.docs.single.pages, 3);
      expect(b.loadPage(nb.pageIds.first).chatDocs, [doc.id]);
      expect(await b.loadDocument(doc.id), pdf);

      await b.deleteDocument(doc.id);
      await syncB.sync();
      await syncA.sync();
      expect(await a.loadDocument(doc.id), isNull);
    },
  );

  test('changes made offline wait and are sent later', () async {
    final a = await device();
    // Nothing listens on this port.
    final dead = await ServerSocket.bind('127.0.0.1', 0);
    final deadPort = dead.port;
    await dead.close();
    final offline = SyncService(
      a,
      baseUri: Uri.parse('http://127.0.0.1:$deadPort/'),
    );
    final nb = await a.createNotebook(
      name: 'Offline',
      color: 0xFF546E7A,
      paper: PaperStyle.dots,
    );
    await offline.sync();
    expect(offline.state.value, SyncState.offline);
    expect(a.syncMeta()['n/${nb.id}']!.dirty, isTrue);

    final online = SyncService(a, baseUri: base);
    await online.sync();
    expect(online.state.value, SyncState.synced);
    final b = await device();
    await SyncService(b, baseUri: base).sync();
    expect(b.loadNotebook(nb.id)?.name, 'Offline');
  });

  test('without a sync server, notes stay on the device', () async {
    // A plain web server that knows nothing about the API.
    final plain = await HttpServer.bind('127.0.0.1', 0);
    plain.listen((req) {
      req.response.statusCode = 404;
      req.response.close();
    });
    final a = await device();
    final sync = SyncService(
      a,
      baseUri: Uri.parse('http://127.0.0.1:${plain.port}/'),
    );
    await a.createNotebook(
      name: 'Local',
      color: 0xFF000000,
      paper: PaperStyle.ruled,
    );
    await sync.sync();
    expect(sync.state.value, SyncState.unavailable);
    expect(a.notebooks.single.name, 'Local');
    await plain.close(force: true);
  });
}
