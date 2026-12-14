// Connects "Ask AI" to Claude, or to a local model if one is set up, through
// the Notebooks server (see server/bin/ai.dart and local_model.dart). The API key stays on the server; the app only sends
// the selection and the question to its own server.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueChanged;
import 'package:http/http.dart' as http;

import 'ai.dart';

class ServerAiHelper implements AiHelper {
  ServerAiHelper({
    required Uri baseUri,
    http.Client? client,
    this._model = claudeId,
    this.onModelChanged,
    this._localName,
    this.onLocalChanged,
    this._localContext,
    this.onLocalContext,
  }) : _api = baseUri.resolve('api/'),
       _client = client ?? http.Client();

  static const claudeId = 'claude';
  static const localId = 'local';

  static const _unreachable =
      'Couldn\'t reach the server. Check your connection and try again.';

  /// Called with the new [model] when another one is chosen, to remember it.
  final ValueChanged<String>? onModelChanged;
  String _model;

  /// The local model's name, if the server has one set up. Remembered from
  /// last time until the server says otherwise, so that a check that fails
  /// (offline, server restarting) doesn't take it out of the menu.
  String? _localName;

  /// Called when the server has another local model, or none any more.
  final ValueChanged<String?>? onLocalChanged;

  /// The local model's context size, as last heard from the server or an
  /// answer; remembered like [_localName].
  int? _localContext;

  /// Called with a newly heard context size, to remember it.
  final ValueChanged<int>? onLocalContext;

  void _heardContext(int? tokens) {
    if (tokens == null || tokens <= 0 || tokens == _localContext) return;
    _localContext = tokens;
    onLocalContext?.call(tokens);
  }

  final Uri _api;
  final http.Client _client;

  /// What the server's ping said: null before it answered, false if there
  /// is no Notebooks server or it has no API key.
  bool? _serverHasAi;
  bool _isNotesServer = false;

  @override
  String get name => _model == localId ? _localName ?? 'Local model' : 'Claude';

  @override
  bool get isConnected => _model == localId
      ? _serverHasAi == null || _localName != null
      : _serverHasAi ?? true;

  @override
  bool get readsDocuments => _model != localId;

  @override
  int? get contextTokens => _model == localId ? _localContext : null;

  @override
  List<AiModel> get models => [
    const AiModel(claudeId, 'Claude'),
    // Also while it is chosen but no longer set up, so the menu shows it.
    if (_localName != null || _model == localId)
      AiModel(localId, _localName ?? 'Local model', experimental: true),
  ];

  @override
  String get model => _model;

  @override
  set model(String id) {
    if (id == _model) return;
    _model = id;
    onModelChanged?.call(id);
  }

  /// Asks the server whether Claude and a local model are set up. Called at
  /// start, when the app returns or the chat opens, and before a question
  /// while the answer is still "no".
  @override
  Future<void> check() async {
    try {
      final res = await _client
          .get(_api.resolve('ping'))
          .timeout(const Duration(seconds: 10));
      // The server is down behind its HTTPS proxy: that says nothing.
      if (res.statusCode >= 500) return;
      Object? json;
      try {
        json = res.statusCode == 200 ? jsonDecode(res.body) : null;
      } on FormatException {
        // A page, so not our server.
      }
      _isNotesServer = json is Map && json['app'] == 'notebooks';
      _serverHasAi = json is Map && _isNotesServer && json['ai'] == true;
      final local = json is Map ? json['local'] : null;
      final name = local is String ? local : null;
      // Another kind of server says nothing about ours.
      if (_isNotesServer && name != _localName) {
        _localName = name;
        onLocalChanged?.call(name);
      }
      if (json case {'localContext': final num n} when _isNotesServer) {
        _heardContext(n.round());
      }
    } catch (_) {
      // Offline or no server: leave the last answer as it was.
    }
  }

  @override
  Future<AiAnswer> ask(AiRequest request) async {
    // Which AI answers, even if another is chosen while this one works.
    final model = _model;
    if (!_isNotesServer ||
        (model == localId ? _localName == null : _serverHasAi != true)) {
      await check();
    }
    final name = this.name;
    if (_serverHasAi == null) {
      throw const AiException(_unreachable);
    }
    if (!_isNotesServer) {
      // Served by something else (e.g. a plain test server): show what would
      // be sent, as before.
      return const PlaceholderAiHelper().ask(request);
    }
    final http.Response res;
    try {
      res = await _client
          .post(
            _api.resolve('ai'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              ...aiRequestJson(request),
              'model': model,
              // Only Claude reads documents (the local model's context is
              // far too small).
              if (model != localId && request.documents.isNotEmpty)
                'documents': [
                  for (final doc in request.documents)
                    {'id': doc.id, 'name': doc.name},
                ],
            }),
          )
          .timeout(Duration(minutes: model == localId ? 10 : 5));
    } on TimeoutException {
      throw AiException('$name took too long to answer. Try again.');
    } catch (_) {
      throw const AiException(_unreachable);
    }
    Object? json;
    try {
      json = jsonDecode(res.body);
    } on FormatException {
      json = null;
    }
    if (res.statusCode == 200 && json is Map && json['text'] is String) {
      final stats = AiStats.fromJson(json['stats']);
      if (model == localId) _heardContext(stats?.contextTokens);
      return AiAnswer(json['text'] as String, stats: stats);
    }
    if (json is Map && json['error'] is String) {
      throw AiException(json['error'] as String);
    }
    throw AiException('The server had a problem (${res.statusCode}).');
  }
}

/// At most this many pictures are sent (the newest); older questions keep
/// their text. A long conversation stays affordable and quick to send.
const aiMaxPictures = 8;

/// The body of `POST /api/ai`. Selections and document pages both count
/// as pictures.
Map<String, Object?> aiRequestJson(AiRequest request) {
  var pictures =
      (request.image == null ? 0 : 1) + (request.docPage == null ? 0 : 1);
  bool room() => pictures < aiMaxPictures && ++pictures > 0;
  final history = <Map<String, Object?>>[];
  for (final turn in request.history.reversed) {
    final image = turn.image;
    final doc = turn.docPage;
    final sendImage = image != null && room();
    final sendDoc = doc != null && room();
    history.add({
      'role': turn.fromUser ? 'user' : 'assistant',
      'text': turn.text,
      if (sendImage) 'image': base64Encode(image.png),
      if (sendDoc) ...{
        'docImage': base64Encode(doc.image.png),
        'docLabel': doc.label,
      },
    });
  }
  return {
    'instructions': request.instructions,
    'history': history.reversed.toList(),
    'prompt': request.prompt,
    if (request.image case final image?) 'image': base64Encode(image.png),
    if (request.docPage case final doc?) ...{
      'docImage': base64Encode(doc.image.png),
      'docLabel': doc.label,
    },
  };
}
