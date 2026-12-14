// Ask AI, experimental: answers from a model on one of your own computers
// instead of Claude. Works with a llama.cpp server (or another server with
// the OpenAI chat completions API) whose model can read images.
//
// It is set up by a small JSON file on the server (default
// ~/.config/notebooks/local-model.json), read on every question:
//   {"url": "http://my-computer:8080", "model": "model id", "name": "Qwen"}
// "name" is what the app shows. An optional "context" (tokens) gives the
// model's context size for the app's context meter; without it, it's asked
// from llama.cpp's /props. Delete the file to turn the option off.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai.dart';

/// The whole answer has to arrive within this time.
const localTimeout = Duration(minutes: 9);

/// Includes the model's thinking. Local models are slow: at 15 tokens a
/// second this is about 9 minutes.
const _maxTokens = 8000;

/// Local models often run with a small context, and a picture can take over
/// 2000 tokens, so only the newest few are sent.
const _maxPictures = 3;

class LocalModel {
  LocalModel({required this.configFile});

  final File configFile;

  Future<({Uri url, String model, String name, int? context})?>
  _config() async {
    try {
      final json = jsonDecode(await configFile.readAsString());
      if (json is! Map) return null;
      final (url, model, name, context) = (
        json['url'],
        json['model'],
        json['name'],
        json['context'],
      );
      if (url is! String || model is! String) return null;
      return (
        url: Uri.parse(url.endsWith('/') ? url : '$url/'),
        model: model,
        name: name is String && name.isNotEmpty ? name : 'Local model',
        context: context is num && context > 0 ? context.round() : null,
      );
    } on FileSystemException {
      return null;
    } on FormatException catch (e) {
      stderr.writeln('Ask AI: ${configFile.path} is not valid: $e');
      return null;
    }
  }

  /// The name to show in the app, or null if no local model is set up.
  Future<String?> name() async => (await _config())?.name;

  /// The context size last seen, and when it was last asked for.
  int? _context;
  DateTime? _contextAsked;

  /// The model's context size, for the app to show before the first answer:
  /// from the settings file, else the last one seen. Asks llama.cpp again
  /// in the background now and then, so a ping never waits for it.
  Future<int?> context() async {
    final config = await _config();
    if (config == null) return null;
    if (config.context case final n?) return n;
    final now = DateTime.now();
    final asked = _contextAsked;
    if (asked == null || now.difference(asked) > const Duration(minutes: 5)) {
      _contextAsked = now;
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 3);
      unawaited(
        _contextSize(client, config.url, config.model)
            .then((n) => _context = n ?? _context)
            .whenComplete(() => client.close(force: true)),
      );
    }
    return _context;
  }

  /// Answers [body]; the same shape of result as [ClaudeProxy.ask]. It never
  /// turns to Claude instead: that would cost money and send notes out.
  Future<(int, Map<String, Object?>)> ask(Object? body) async {
    final question = AiQuestion.parse(body);
    if (question == null) {
      return (400, {'error': 'The question couldn\'t be read.'});
    }
    final config = await _config();
    if (config == null) {
      return (503, {'error': 'No local model is set up on the server.'});
    }
    final name = config.name;
    final clock = Stopwatch()..start();
    // Its own client, so giving up also stops the model working on it.
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final (status, json) = await _post(
        client,
        config.url.resolve('v1/chat/completions'),
        _request(config.model, question),
      ).timeout(localTimeout);
      final took = clock.elapsed;
      final context = status == 200
          ? config.context ??
                await _contextSize(client, config.url, config.model)
          : null;
      if (context != null) _context = context;
      return _answer(name, status, json, took, context);
    } on TimeoutException {
      return (504, {'error': '$name took too long to answer. Try again.'});
    } on IOException catch (e) {
      stderr.writeln('Ask AI: could not reach the local model: $e');
      return (
        502,
        {
          'error':
              'The server couldn\'t reach $name. Is the computer it runs on '
              'switched on?',
        },
      );
    } finally {
      client.close(force: true);
    }
  }

  Map<String, Object?> _request(String model, AiQuestion question) {
    // Turns with pictures (a selection, a document page or both).
    final pictures = question.turns
        .where((t) => t.image != null || t.docImage != null)
        .length;
    var skip = pictures - _maxPictures;
    return {
      'model': model,
      'max_tokens': _maxTokens,
      'messages': [
        if (question.instructions.isNotEmpty)
          {'role': 'system', 'content': question.instructions},
        for (final turn in question.turns)
          if (turn.image == null && turn.docImage == null || skip-- > 0)
            {'role': turn.role, 'content': turn.text}
          else
            {
              'role': turn.role,
              'content': [
                if (turn.docImage case final doc?) ...[
                  {'type': 'text', 'text': 'Page from ${turn.docLabel}:'},
                  _png(doc),
                ],
                if (turn.image case final image?) _png(image),
                {'type': 'text', 'text': turn.text},
              ],
            },
      ],
    };
  }

  static Map<String, Object?> _png(String data) => {
    'type': 'image_url',
    'image_url': {'url': 'data:image/png;base64,$data'},
  };

  Future<(int, Object?)> _post(
    HttpClient client,
    Uri url,
    Map<String, Object?> request,
  ) async {
    final bytes = utf8.encode(jsonEncode(request));
    final req = await client.postUrl(url);
    req.headers.contentType = ContentType.json;
    req.contentLength = bytes.length;
    req.add(bytes);
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    try {
      return (res.statusCode, jsonDecode(text));
    } on FormatException {
      return (res.statusCode, null);
    }
  }

  /// The context size (tokens) the model runs with, as llama.cpp's /props
  /// says (in router mode, for [model]; behind llama-swap, through its
  /// upstream path). Null if it can't tell.
  Future<int?> _contextSize(HttpClient client, Uri url, String model) async {
    final id = Uri.encodeComponent(model);
    for (final path in ['props?model=$id', 'upstream/$id/props']) {
      try {
        final req = await client
            .getUrl(url.resolve(path))
            .timeout(const Duration(seconds: 3));
        final res = await req.close().timeout(const Duration(seconds: 3));
        final text = await res
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 3));
        if (res.statusCode != 200) continue;
        final json = jsonDecode(text);
        final n = switch (json) {
          {'default_generation_settings': {'n_ctx': final num n}} => n,
          {'n_ctx': final num n} => n,
          _ => null,
        };
        if (n != null && n > 0) return n.round();
      } on Object {
        // Try the next way, or go without.
      }
    }
    return null;
  }

  /// How the answer was made, for the app to show. [took] also covers
  /// loading the model. The rest is what a llama.cpp server reports; another
  /// server may leave out `timings`.
  Map<String, Object?> _stats(Map json, Duration took, int? context) {
    final usage = json['usage'];
    final timings = json['timings'];
    Object? of(Object? map, String key) => map is Map ? map[key] : null;
    int? whole(Object? value) => value is num ? value.round() : null;

    final cached =
        whole(of(timings, 'cache_n')) ??
        whole(of(of(usage, 'prompt_tokens_details'), 'cached_tokens'));
    // The thinking isn't counted separately, so go by its length.
    var thinking = 0.0;
    if (json
        case {
          'choices': [
            {
              'message': {
                'content': final String text,
                'reasoning_content': final String thoughts,
              },
            },
            ...,
          ],
        }
        when thoughts.isNotEmpty) {
      thinking = thoughts.length / (thoughts.length + text.length);
    }
    final model = json['model'];
    return {
      'ms': took.inMilliseconds,
      'in': ?whole(of(usage, 'prompt_tokens')),
      'cached': ?cached,
      'inMs': ?whole(of(timings, 'prompt_ms')),
      'out': ?whole(of(usage, 'completion_tokens')),
      'outMs': ?whole(of(timings, 'predicted_ms')),
      if (thinking > 0) 'think': (thinking * 100).round(),
      if (model is String) 'model': model,
      'ctx': ?context,
    };
  }

  (int, Map<String, Object?>) _answer(
    String name,
    int status,
    Object? json,
    Duration took,
    int? context,
  ) {
    if (json
        case {
          'choices': [
            {
              'message': {'content': final content},
              'finish_reason': final stop,
            },
            ...,
          ],
        }
        when status == 200) {
      // The model's thinking comes separately, as reasoning_content.
      final text = content is String ? content.trim() : '';
      if (text.isNotEmpty) {
        return (
          200,
          {
            'text': stop == 'length' ? '$text\n\n$aiCutOff' : text,
            'stats': _stats(json as Map, took, context),
          },
        );
      }
      return (
        502,
        {
          'error': stop == 'length'
              ? '$name ran out of room while thinking. Try a smaller '
                    'question, or clear the conversation.'
              : '$name didn\'t send an answer. Try again.',
        },
      );
    }
    final error = json is Map ? json['error'] : null;
    final type = error is Map ? error['type'] : null;
    final message = error is Map ? error['message'] : null;
    stderr.writeln('Ask AI: local model error $status $type: $message');
    if (type == 'exceed_context_size_error') {
      return (
        502,
        {
          'error':
              'This conversation is too long for $name. Clear it, or switch '
              'to Claude.',
        },
      );
    }
    return (502, {'error': '$name had a problem. Try again in a moment.'});
  }
}
