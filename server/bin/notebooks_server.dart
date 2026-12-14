// Notebooks server: serves the web app and stores notebooks so devices can
// sync. Meant to run behind `tailscale serve`, which adds HTTPS and limits
// access to your own devices; by default it only listens on 127.0.0.1.
//
//   notebooks_server --web build/web --data ~/notebooks-data [--port 8780]
//
// Storage: one JSON file per record, <data>/<kind>/<id>.json, where kind is
// `n` (notebook), `p` (page) or `d` (an attached document: {"id", "pdf":
// base64}). Each file holds {"t": changed-at ms,
// "d": deleted?, "body": the notebook or page JSON}. Deleted records stay as
// small markers ("tombstones") so other devices learn about the deletion.
//
// API (JSON):
//   GET /api/ping                 {"app": "notebooks", "ai": is Claude set up,
//                                 "local": local model's name, if set up,
//                                 "localContext": its context size, if known}
//   GET /api/manifest             {"n/<id>": [t, deleted], "p/<id>": ...}
//   GET /api/rec/<kind>/<id>      the record
//   PUT /api/rec/<kind>/<id>      store {t, d, body} if t is not older than
//                                 the stored copy; otherwise 409 {"t": stored}
//   POST /api/ai                  ask Claude, or a local model, about a
//                                 selection (see ai.dart and local_model.dart); {"text": answer} or
//                                 {"error": message for the student}. Claude
//                                 also reads the documents listed in
//                                 "documents": [{"id", "name"}], taken from
//                                 the stored `d` records.
//
// Ask AI: the Claude API key stays on this server and never reaches the
// browser. It is read from the ANTHROPIC_API_KEY environment variable, or
// else from the file given by --ai-key-file (default
// ~/.config/notebooks/anthropic-key). The file is read on every question,
// so adding or changing the key needs no restart. Without a key, ping
// reports "ai": false and the app says Claude isn't set up.
// --local-model-file names the local model's settings file (default
// ~/.config/notebooks/local-model.json).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'ai.dart';
import 'local_model.dart';

const _maxBody = 32 * 1024 * 1024;
final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
const _kinds = {'n', 'p', 'd'};

Future<void> main(List<String> args) async {
  final options = _parseArgs(args);
  if (options == null) {
    stderr.writeln(
      'Usage: notebooks_server --web <dir> --data <dir> '
      '[--port 8780] [--host 127.0.0.1] [--ai-key-file <file>] '
      '[--local-model-file <file>]',
    );
    exit(64);
  }
  final settings = '${Platform.environment['HOME'] ?? '.'}/.config/notebooks';
  final server = await NotesServer.start(
    web: Directory(options['web']!),
    data: Directory(options['data']!),
    host: options['host'] ?? '127.0.0.1',
    port: int.parse(options['port'] ?? '8780'),
    ai: ClaudeProxy(
      keyFile: File(options['ai-key-file'] ?? '$settings/anthropic-key'),
      // Only for tests: a stand-in for the Claude API.
      api: Uri.parse(options['anthropic-url'] ?? 'https://api.anthropic.com/'),
    ),
    local: LocalModel(
      configFile: File(
        options['local-model-file'] ?? '$settings/local-model.json',
      ),
    ),
  );
  stdout.writeln(
    'Notebooks server listening on http://${server.address}:${server.port} '
    '(web: ${options['web']}, data: ${options['data']})',
  );
  // Exit cleanly on Ctrl+C.
  ProcessSignal.sigint.watch().listen((_) async {
    await server.close();
    exit(0);
  });
}

Map<String, String>? _parseArgs(List<String> args) {
  final result = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--') || i + 1 >= args.length) return null;
    result[arg.substring(2)] = args[++i];
  }
  if (!result.containsKey('web') || !result.containsKey('data')) return null;
  return result;
}

class NotesServer {
  NotesServer._(this._http, this._web, this._data, this._ai, this._local);

  final HttpServer _http;
  final Directory _web;
  final Directory _data;
  final ClaudeProxy? _ai;
  final LocalModel? _local;

  /// Every record's change time and deleted flag, kept in memory.
  final _manifest = <String, (int, bool)>{};

  /// Writes run one at a time, so two saves of one record can't interleave.
  Future<void> _writeQueue = Future.value();

  String get address => _http.address.address;
  int get port => _http.port;

  static Future<NotesServer> start({
    required Directory web,
    required Directory data,
    String host = '127.0.0.1',
    int port = 8780,
    ClaudeProxy? ai,
    LocalModel? local,
  }) async {
    for (final kind in _kinds) {
      await Directory('${data.path}/$kind').create(recursive: true);
    }
    final http = await HttpServer.bind(host, port);
    final server = NotesServer._(http, web, data, ai, local);
    await server._loadManifest();
    http.listen(server._handle);
    return server;
  }

  Future<void> close() => _http.close(force: true);

  Future<void> _loadManifest() async {
    for (final kind in _kinds) {
      await for (final file in Directory('${_data.path}/$kind').list()) {
        if (file is! File || !file.path.endsWith('.json')) continue;
        try {
          final rec = jsonDecode(await file.readAsString()) as Map;
          final id = file.uri.pathSegments.last.replaceAll('.json', '');
          _manifest['$kind/$id'] = (
            (rec['t'] as num).toInt(),
            rec['d'] == true,
          );
        } catch (e) {
          stderr.writeln('Skipping unreadable record ${file.path}: $e');
        }
      }
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final res = request.response;
    try {
      final path = request.uri.path;
      if (path.startsWith('/api/')) {
        await _api(request, path.substring(5));
      } else if (request.method == 'GET' || request.method == 'HEAD') {
        await _static(request, path);
      } else {
        _send(res, 405, {'error': 'method not allowed'});
      }
    } catch (e, st) {
      stderr.writeln(
        'Error handling ${request.method} ${request.uri}: $e\n$st',
      );
      try {
        _send(res, 500, {'error': 'server error'});
      } catch (_) {}
    } finally {
      await res.close();
    }
  }

  // ---- API ----

  Future<void> _api(HttpRequest request, String route) async {
    final res = request.response;
    // Never let a browser or the app's service worker cache API answers.
    res.headers.set('Cache-Control', 'no-store');
    final parts = route.split('/');
    if (route == 'ping' && request.method == 'GET') {
      _send(res, 200, {
        'app': 'notebooks',
        'ai': await _ai?.isConfigured() ?? false,
        'local': ?await _local?.name(),
        'localContext': ?await _local?.context(),
        'build': ?await _build(),
      });
    } else if (route == 'ai' && request.method == 'POST') {
      await _askAi(request);
    } else if (route == 'manifest' && request.method == 'GET') {
      _send(res, 200, {
        for (final MapEntry(:key, value: (t, d)) in _manifest.entries)
          key: [t, d],
      });
    } else if (parts.length == 3 &&
        parts[0] == 'rec' &&
        _kinds.contains(parts[1]) &&
        _idPattern.hasMatch(parts[2])) {
      final key = '${parts[1]}/${parts[2]}';
      final file = File('${_data.path}/$key.json');
      switch (request.method) {
        case 'GET':
          if (!await file.exists()) {
            _send(res, 404, {'error': 'not found'});
          } else {
            res.headers.contentType = ContentType.json;
            res.add(await file.readAsBytes());
          }
        case 'PUT':
          await _put(request, key, file);
        default:
          _send(res, 405, {'error': 'method not allowed'});
      }
    } else {
      _send(res, 404, {'error': 'not found'});
    }
  }

  /// The build number of the app being served (written by tool/bundle.sh).
  Future<String?> _build() async {
    try {
      return (await File('${_web.path}/build.txt').readAsString()).trim();
    } on FileSystemException {
      return null;
    }
  }

  /// Reads a JSON request body; sends an error and returns null if it is
  /// too large or not JSON.
  Future<(Object?,)?> _readJson(HttpRequest request) async {
    final res = request.response;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request) {
      bytes.add(chunk);
      if (bytes.length > _maxBody) {
        _send(res, 413, {'error': 'too large'});
        return null;
      }
    }
    try {
      return (jsonDecode(utf8.decode(bytes.takeBytes())),);
    } on FormatException {
      _send(res, 400, {'error': 'invalid JSON'});
      return null;
    }
  }

  Future<void> _askAi(HttpRequest request) async {
    final res = request.response;
    final body = await _readJson(request);
    if (body == null) return;
    final question = body.$1;
    if (question is Map && question['model'] == 'local') {
      return _askLocal(res, question);
    }
    final ai = _ai;
    if (ai == null) {
      _send(res, 503, {'error': aiNotSetUp});
      return;
    }
    final documents = await _documents(question);
    if (documents == null) {
      _send(res, 409, {
        'error':
            'A document hasn\'t reached the server yet. Check your '
            'connection and try again.',
      });
      return;
    }
    final (status, reply) = await ai.ask(question, documents: documents);
    _send(res, status, reply);
  }

  /// The PDFs a question lists under "documents", read from their stored
  /// records; null if one isn't here (not synced yet, or deleted).
  Future<List<AiDocument>?> _documents(Object? question) async {
    final list = question is Map ? question['documents'] : null;
    if (list is! List) return const [];
    final documents = <AiDocument>[];
    for (final item in list.take(maxDocuments)) {
      final id = item is Map ? item['id'] : null;
      final name = item is Map ? item['name'] : null;
      if (id is! String || !_idPattern.hasMatch(id)) return null;
      try {
        final rec = jsonDecode(
          await File('${_data.path}/d/$id.json').readAsString(),
        );
        final body = rec is Map && rec['d'] != true ? rec['body'] : null;
        final pdf = body is Map ? body['pdf'] : null;
        if (pdf is! String) return null;
        documents.add((name: name is String ? name : 'Document', pdf: pdf));
      } on FileSystemException {
        return null;
      } on FormatException {
        return null;
      }
    }
    return documents;
  }

  /// A local model can take minutes, and browsers give up on a connection
  /// that stays silent. So the reply starts at once (always status 200; a
  /// problem shows as "error" in the JSON) and a space, which JSON ignores,
  /// follows every few seconds until the answer is ready.
  Future<void> _askLocal(HttpResponse res, Map question) async {
    final local = _local;
    if (local == null) {
      _send(res, 503, {'error': 'No local model is set up on the server.'});
      return;
    }
    res
      ..headers.contentType = ContentType.json
      ..bufferOutput = false
      ..write(' ');
    final beat = Timer.periodic(
      const Duration(seconds: 10),
      (_) => res.write(' '),
    );
    try {
      final (_, reply) = await local.ask(question);
      beat.cancel();
      res.write(jsonEncode(reply));
    } finally {
      beat.cancel();
    }
  }

  Future<void> _put(HttpRequest request, String key, File file) async {
    final res = request.response;
    final body = await _readJson(request);
    if (body == null) return;
    final rec = body.$1;
    if (rec is! Map || rec['t'] is! num || rec['d'] is! bool) {
      _send(res, 400, {'error': 'expected {t, d, body}'});
      return;
    }
    final Map record = rec;
    final t = (record['t'] as num).toInt();
    final deleted = record['d'] as bool;
    final completer = Completer<void>();
    _writeQueue = _writeQueue.then((_) async {
      try {
        final stored = _manifest[key];
        if (stored != null && stored.$1 > t) {
          // The server has a newer change; the device should take it.
          _send(res, 409, {'t': stored.$1});
          return;
        }
        final text = jsonEncode({
          't': t,
          'd': deleted,
          'body': deleted ? null : record['body'],
        });
        // Write a temporary file, then rename: a crash mid-write never
        // leaves a half-written record.
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(file.path);
        _manifest[key] = (t, deleted);
        _send(res, 200, {'ok': true});
      } finally {
        completer.complete();
      }
    });
    await completer.future;
  }

  void _send(HttpResponse res, int status, Object body) {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
  }

  // ---- Static files (the web app) ----

  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'json': 'application/json',
    'wasm': 'application/wasm',
    'png': 'image/png',
    'ico': 'image/x-icon',
    'svg': 'image/svg+xml',
    'otf': 'font/otf',
    'ttf': 'font/ttf',
    'woff2': 'font/woff2',
    'bin': 'application/octet-stream',
    'symbols': 'application/octet-stream',
    'frag': 'application/octet-stream',
  };

  Future<void> _static(HttpRequest request, String path) async {
    final res = request.response;
    var rel = Uri.decodeComponent(path);
    if (rel.endsWith('/')) rel = '${rel}index.html';
    final segments = rel.split('/').where((s) => s.isNotEmpty).toList();
    // Refuse anything that tries to climb out of the web folder.
    if (segments.any((s) => s == '..' || s.startsWith('.'))) {
      _send(res, 404, {'error': 'not found'});
      return;
    }
    final file = File([_web.path, ...segments].join('/'));
    if (!await file.exists()) {
      _send(res, 404, {'error': 'not found'});
      return;
    }
    final modified = (await file.lastModified()).toUtc();
    final ext = segments.isEmpty ? 'html' : segments.last.split('.').last;
    res.headers
      ..set('Content-Type', _types[ext] ?? 'application/octet-stream')
      // Always check for a newer version (cheap: unchanged files get 304).
      ..set('Cache-Control', 'no-cache')
      ..set('Last-Modified', HttpDate.format(modified));
    final since = request.headers.ifModifiedSince;
    if (since != null &&
        !modified.isAfter(since.add(const Duration(seconds: 1)))) {
      res.statusCode = 304;
      return;
    }
    if (request.method == 'HEAD') return;
    await res.addStream(file.openRead());
  }
}
