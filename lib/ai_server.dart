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
  }) : _api = baseUri.resolve('api/'),
       _client = client ?? http.Client();

  static const claudeId = 'claude';
  static const localId = 'local';

  /// Called with the new [model] when another one is chosen, to remember it.
  final ValueChanged<String>? onModelChanged;
  String _model;

  /// The local model's name, if the server has one set up.
  String? _localName;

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

  /// Asks the server whether Claude is set up. Called at start and again
  /// before a question while the answer is still "no", so adding the key
  /// on the server works without reloading the app.
  Future<void> check() async {
    try {
      final res = await _client
          .get(_api.resolve('ping'))
          .timeout(const Duration(seconds: 10));
      final json = res.statusCode == 200 ? jsonDecode(res.body) : null;
      _isNotesServer = json is Map && json['app'] == 'notebooks';
      _serverHasAi = _isNotesServer && (json as Map)['ai'] == true;
      final local = _isNotesServer ? (json as Map)['local'] : null;
      _localName = local is String ? local : null;
    } catch (_) {
      // Offline or no server: leave the last answer as it was.
    }
  }

  @override
  Future<AiAnswer> ask(AiRequest request) async {
    // Which AI answers, even if another is chosen while this one works.
    final model = _model;
    if (_serverHasAi != true || (model == localId && _localName == null)) {
      await check();
    }
    final name = this.name;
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
            body: jsonEncode({...aiRequestJson(request), 'model': model}),
          )
          .timeout(Duration(minutes: model == localId ? 10 : 5));
    } on TimeoutException {
      throw AiException('$name took too long to answer. Try again.');
    } catch (_) {
      throw const AiException(
        'Couldn\'t reach the server. Check your connection and try again.',
      );
    }
    Object? json;
    try {
      json = jsonDecode(res.body);
    } on FormatException {
      json = null;
    }
    if (res.statusCode == 200 && json is Map && json['text'] is String) {
      return AiAnswer(
        json['text'] as String,
        stats: AiStats.fromJson(json['stats']),
      );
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

/// The body of `POST /api/ai`.
Map<String, Object?> aiRequestJson(AiRequest request) {
  var pictures = request.image == null ? 0 : 1;
  final history = <Map<String, Object?>>[];
  for (final turn in request.history.reversed) {
    final image = turn.image;
    final send = image != null && pictures < aiMaxPictures;
    if (send) pictures++;
    history.add({
      'role': turn.fromUser ? 'user' : 'assistant',
      'text': turn.text,
      if (send) 'image': base64Encode(image.png),
    });
  }
  return {
    'instructions': request.instructions,
    'history': history.reversed.toList(),
    'prompt': request.prompt,
    if (request.image case final image?) 'image': base64Encode(image.png),
  };
}
