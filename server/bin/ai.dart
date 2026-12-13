// Ask AI: passes a question about a selected part of a notebook page on to
// Claude (the Messages API) and returns the answer. Dart has no official
// Anthropic SDK, so this is plain HTTP with dart:io.
//
// Request body (from the app's ServerAiHelper):
//   {"instructions": system prompt,
//    "history": [{"role": "user" | "assistant", "text": ...,
//                 "image": base64 PNG (optional, user turns),
//                 "docImage": base64 PNG of a document page (optional,
//                 user turns), "docLabel": e.g. "Review, page 3"}, ...],
//    "prompt": the new question,
//    "image": base64 PNG of a new selection (optional),
//    "docImage", "docLabel": a document page sent with it (optional),
//    "model": "claude" (default) or "local" (see local_model.dart),
//    "documents": [{"id", "name"}] (optional; Claude only)}
// The server looks up the documents (PDFs attached to the notebook, such as
// a review to grade against) and passes them in as [AiDocument]s; they go at
// the start of the conversation, marked for prompt caching, so follow-up
// questions don't pay to read them again.
// A conversation belongs to one notebook page; the student sends a new
// picture whenever they want Claude to see their latest work. Each picture
// goes in front of the question it came with.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// On trial since 2026-12-12 to see how accurate it is; before that this was
/// claude-opus-5-5 with effort high.
const aiModel = 'claude-sonnet-5-5';
const aiEffort = 'medium';

/// The student sees this when the server has no API key.
const aiNotSetUp =
    'Claude isn\'t set up on the server yet: it needs an Anthropic API key '
    '(see "Ask AI" in the README).';

const _maxImageChars = 12 * 1024 * 1024;
const _maxTurns = 200;
const _maxPictures = 20;
const _maxText = 20000;

/// Added to an answer that hit the length limit.
const aiCutOff = '(The answer was cut off here.)';

/// An attached PDF: its file name and its contents, base64.
typedef AiDocument = ({String name, String pdf});

/// At most this many documents go with one question.
const maxDocuments = 5;

/// A checked question from the app: the standing instructions, and the
/// conversation ending with the new question. Images are base64 PNGs.
typedef AiQuestionTurn = ({
  String role,
  String text,
  String? image,
  String? docImage,
  String? docLabel,
});

class AiQuestion {
  AiQuestion._(this.instructions, this.turns);

  final String instructions;
  final List<AiQuestionTurn> turns;

  /// Null if [body] isn't a valid question.
  static AiQuestion? parse(Object? body) {
    if (body is! Map) return null;
    final prompt = body['prompt'];
    final instructions = body['instructions'];
    final history = body['history'];
    if (prompt is! String ||
        prompt.trim().isEmpty ||
        prompt.length > _maxText) {
      return null;
    }
    if (instructions is! String || instructions.length > _maxText) return null;
    if (history is! List || history.length > _maxTurns) return null;

    // The conversation must alternate, starting with the student.
    final turns = <AiQuestionTurn>[];
    var pictures = 0;
    bool badPicture(Object? image, Object? role) =>
        image != null &&
        (role != 'user' ||
            image is! String ||
            image.isEmpty ||
            image.length > _maxImageChars ||
            ++pictures > _maxPictures);
    for (final turn in [
      ...history,
      {
        'role': 'user',
        'text': prompt,
        'image': body['image'],
        'docImage': body['docImage'],
        'docLabel': body['docLabel'],
      },
    ]) {
      if (turn is! Map) return null;
      final role = turn['role'];
      final text = turn['text'];
      final image = turn['image'];
      final docImage = turn['docImage'];
      final docLabel = turn['docLabel'];
      final expected = turns.length.isEven ? 'user' : 'assistant';
      if (role != expected || text is! String || text.length > _maxText) {
        return null;
      }
      if (badPicture(image, role) || badPicture(docImage, role)) return null;
      turns.add((
        role: role as String,
        text: text,
        image: image as String?,
        docImage: docImage as String?,
        docLabel: docImage == null
            ? null
            : docLabel is String && docLabel.length <= 300
            ? docLabel
            : 'Attached document',
      ));
    }
    return AiQuestion._(instructions, turns);
  }
}

class ClaudeProxy {
  ClaudeProxy({required this.keyFile, Uri? api})
    : _messages = (api ?? Uri.parse('https://api.anthropic.com/')).resolve(
        'v1/messages',
      );

  /// Holds the API key (one line). ANTHROPIC_API_KEY takes precedence.
  final File keyFile;
  final Uri _messages;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);

  Future<String?> _key() async {
    final env = Platform.environment['ANTHROPIC_API_KEY']?.trim();
    if (env != null && env.isNotEmpty) return env;
    try {
      final key = (await keyFile.readAsString()).trim();
      return key.isEmpty ? null : key;
    } on FileSystemException {
      return null;
    }
  }

  Future<bool> isConfigured() async => await _key() != null;

  /// Answers [body] (the decoded request JSON). Returns the HTTP status
  /// and the JSON to send back to the app.
  Future<(int, Map<String, Object?>)> ask(
    Object? body, {
    List<AiDocument> documents = const [],
  }) async {
    final question = AiQuestion.parse(body);
    if (question == null) {
      return (400, {'error': 'The question couldn\'t be read.'});
    }
    final request = _buildRequest(question, documents);
    final key = await _key();
    if (key == null) return (503, {'error': aiNotSetUp});

    // Overloaded or rate-limited: try again a couple of times, briefly.
    const waits = [Duration(seconds: 2), Duration(seconds: 6)];
    for (var attempt = 0; ; attempt++) {
      final (int, Object?, Duration?) result;
      try {
        result = await _post(key, request);
      } on TimeoutException {
        return (504, {'error': 'Claude took too long to answer. Try again.'});
      } on IOException catch (e) {
        stderr.writeln('Ask AI: could not reach the Claude API: $e');
        return (
          502,
          {'error': 'The server couldn\'t reach Claude. Try again later.'},
        );
      }
      final (status, json, retryAfter) = result;
      final retryable = status == 429 || status == 529 || status >= 500;
      if (retryable && attempt < waits.length) {
        final wait = retryAfter != null && retryAfter < waits.last * 2
            ? retryAfter
            : waits[attempt];
        await Future<void>.delayed(wait);
        continue;
      }
      return _answer(status, json);
    }
  }

  Map<String, Object?> _buildRequest(
    AiQuestion question,
    List<AiDocument> documents,
  ) {
    return {
      'model': aiModel,
      'max_tokens': 16000,
      'thinking': {'type': 'adaptive'},
      'output_config': {'effort': aiEffort},
      // If a safety check declines the question on this model, the API
      // retries it on a fallback model that Anthropic picks.
      'fallbacks': 'default',
      if (question.instructions.isNotEmpty) 'system': question.instructions,
      'messages': [
        for (final (i, (:role, :text, :image, :docImage, :docLabel))
            in question.turns.indexed)
          {
            'role': role,
            'content': [
              // The documents open the conversation. The cache mark on the
              // last one keeps them (and the instructions) cached between
              // questions.
              if (i == 0)
                for (final (j, doc) in documents.indexed)
                  {
                    'type': 'document',
                    'source': {
                      'type': 'base64',
                      'media_type': 'application/pdf',
                      'data': doc.pdf,
                    },
                    'title': doc.name,
                    if (j == documents.length - 1)
                      'cache_control': {'type': 'ephemeral'},
                  },
              if (docImage != null) ...[
                {'type': 'text', 'text': 'Page from $docLabel:'},
                _png(docImage),
                if (image != null)
                  {'type': 'text', 'text': 'My selected work:'},
              ],
              if (image != null) _png(image),
              {'type': 'text', 'text': text},
            ],
          },
      ],
    };
  }

  static Map<String, Object?> _png(String data) => {
    'type': 'image',
    'source': {'type': 'base64', 'media_type': 'image/png', 'data': data},
  };

  /// Sends one request: status, decoded JSON (null if none), retry-after.
  Future<(int, Object?, Duration?)> _post(
    String key,
    Map<String, Object?> request,
  ) async {
    final req = await _client.postUrl(_messages);
    req.headers
      ..contentType = ContentType.json
      ..set('x-api-key', key)
      ..set('anthropic-version', '2026-10-21')
      ..set('anthropic-beta', 'server-side-fallback-2026-07-01');
    req.add(utf8.encode(jsonEncode(request)));
    final res = await req.close().timeout(const Duration(minutes: 4));
    final text = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(minutes: 4));
    final seconds = int.tryParse(res.headers.value('retry-after') ?? '');
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      json = null;
    }
    return (
      res.statusCode,
      json,
      seconds == null ? null : Duration(seconds: seconds),
    );
  }

  /// Turns the Messages API response into the reply for the app.
  (int, Map<String, Object?>) _answer(int status, Object? json) {
    if (status == 200 && json is Map) {
      final stop = json['stop_reason'];
      if (stop == 'refusal') {
        return (
          422,
          {
            'error':
                'Claude declined to answer this one. Try asking it '
                'differently.',
          },
        );
      }
      final content = json['content'];
      final text = [
        if (content is List)
          for (final block in content)
            if (block is Map &&
                block['type'] == 'text' &&
                block['text'] is String)
              block['text'] as String,
      ].join().trim();
      if (text.isEmpty) {
        return (502, {'error': 'Claude didn\'t send an answer. Try again.'});
      }
      return (
        200,
        {'text': stop == 'max_tokens' ? '$text\n\n$aiCutOff' : text},
      );
    }

    // An error from the API. Log the details; tell the student plainly.
    final error = json is Map ? json['error'] : null;
    final type = error is Map ? error['type'] : null;
    final message = error is Map ? error['message'] : null;
    stderr.writeln('Ask AI: Claude API error $status $type: $message');
    final String forStudent;
    switch (status) {
      case 401:
        forStudent =
            'The server\'s Anthropic API key was rejected. Check the key on '
            'the server.';
      case 402:
        forStudent = 'The Anthropic account is out of credit.';
      case 403:
        forStudent =
            'The server\'s Anthropic API key isn\'t allowed to do this.';
      case 413:
        forStudent =
            'That is too much to send at once. Select less, or turn off '
            'a document.';
      case 429:
        forStudent = 'Claude is busy (rate limit). Try again in a minute.';
      case 400:
        forStudent = 'Claude couldn\'t take this question: $message';
      default:
        forStudent = 'Claude is unavailable right now. Try again shortly.';
    }
    return (status == 429 || status >= 500 ? 503 : 502, {'error': forStudent});
  }
}
