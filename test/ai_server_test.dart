// Ask AI end to end: the app's ServerAiHelper → the real server (server/bin)
// → a stand-in for the Claude API that records what it was sent.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:notebooks/ai.dart';
import 'package:notebooks/ai_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

late Directory tmp;
late Process server;
late HttpServer fakeClaude;
late Uri base;
late File keyFile;
late File localFile;

/// What the stand-in answers next: status and JSON body.
var reply = (200, <String, Object?>{});
final received = <(HttpHeaders, Map)>[];

String get dart {
  final root = Platform.environment['FLUTTER_ROOT'];
  final candidate = root == null ? null : File('$root/bin/dart');
  return candidate != null && candidate.existsSync() ? candidate.path : 'dart';
}

final image = AiImage(
  png: Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]),
  width: 10,
  height: 5,
);

final newWork = AiImage(
  png: Uint8List.fromList([137, 80, 78, 71, 9, 9]),
  width: 20,
  height: 8,
);

Map<String, Object?> message(String text, {String stop = 'end_turn'}) => {
  'type': 'message',
  'role': 'assistant',
  'model': 'claude-sonnet-5-5',
  'content': [
    {'type': 'thinking', 'thinking': '', 'signature': 'x'},
    {'type': 'text', 'text': text},
  ],
  'stop_reason': stop,
};

void main() {
  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('notebooks_ai_test');
    keyFile = File('${tmp.path}/key');
    localFile = File('${tmp.path}/local-model.json');
    fakeClaude = await HttpServer.bind('127.0.0.1', 0);
    fakeClaude.listen((req) async {
      // llama.cpp's settings, asked for the context size.
      if (req.method == 'GET' && req.uri.path == '/props') {
        req.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'default_generation_settings': {'n_ctx': 22016},
            }),
          );
        await req.response.close();
        return;
      }
      final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
      received.add((req.headers, body));
      req.response
        ..statusCode = reply.$1
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(reply.$2));
      await req.response.close();
    });
    final web = await Directory('${tmp.path}/web').create();
    server = await Process.start(
      dart,
      [
        'run',
        'server/bin/notebooks_server.dart',
        '--web',
        web.path,
        '--data',
        '${tmp.path}/data',
        '--port',
        '0',
        '--ai-key-file',
        keyFile.path,
        '--local-model-file',
        localFile.path,
        '--anthropic-url',
        'http://127.0.0.1:${fakeClaude.port}/',
      ],
      environment: {'ANTHROPIC_API_KEY': ''},
    );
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
    await fakeClaude.close(force: true);
    await tmp.delete(recursive: true);
  });

  test('without a key, the app says Claude isn\'t set up', () async {
    final ai = ServerAiHelper(baseUri: base);
    await ai.check();
    expect(ai.isConnected, isFalse);
    await expectLater(
      ai.ask(AiRequest(image: image, history: const [], prompt: 'Hi')),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          contains('API key'),
        ),
      ),
    );
    expect(received, isEmpty);
  });

  test(
    'a question goes to Claude with the image, and the answer comes back',
    () async {
      await keyFile.writeAsString('test-key-123\n');
      final ai = ServerAiHelper(baseUri: base);
      await ai.check();
      expect(ai.isConnected, isTrue);

      reply = (200, message('Next, integrate x² to get x³/3.'));
      final answer = await ai.ask(
        AiRequest(
          image: newWork,
          history: [
            AiTurn.user('What is this?', image: image),
            const AiTurn.assistant('An integral.'),
          ],
          prompt: 'What\'s the next step?',
        ),
      );
      expect(answer.text, 'Next, integrate x² to get x³/3.');

      final (headers, body) = received.last;
      expect(headers.value('x-api-key'), 'test-key-123');
      expect(headers.value('anthropic-version'), isNotNull);
      expect(
        headers.value('anthropic-beta'),
        'server-side-fallback-2026-07-01',
      );
      expect(body['model'], 'claude-sonnet-5-5');
      expect(body['output_config'], {'effort': 'medium'});
      expect(body['fallbacks'], 'default');
      expect(body['thinking'], {'type': 'adaptive'});
      expect(body['system'], aiInstructions);
      final messages = body['messages'] as List;
      expect(
        [for (final m in messages) (m as Map)['role']],
        ['user', 'assistant', 'user'],
      );
      final first = (messages[0] as Map)['content'] as List;
      expect((first[0] as Map)['type'], 'image');
      expect(
        ((first[0] as Map)['source'] as Map)['data'],
        base64Encode(image.png),
      );
      expect((first[1] as Map)['text'], 'What is this?');
      // The new selection goes with the new question.
      final last = (messages[2] as Map)['content'] as List;
      expect(
        ((last[0] as Map)['source'] as Map)['data'],
        base64Encode(newWork.png),
      );
      expect((last[1] as Map)['text'], 'What\'s the next step?');
    },
  );

  test('a refusal and a rejected key give readable messages', () async {
    final ai = ServerAiHelper(baseUri: base);
    final request = AiRequest(image: image, history: const [], prompt: 'Hi');

    reply = (200, {...message(''), 'content': [], 'stop_reason': 'refusal'});
    await expectLater(
      ai.ask(request),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          contains('declined'),
        ),
      ),
    );

    reply = (
      401,
      {
        'type': 'error',
        'error': {
          'type': 'authentication_error',
          'message': 'invalid x-api-key',
        },
      },
    );
    await expectLater(
      ai.ask(request),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          contains('rejected'),
        ),
      ),
    );
  });

  test('an answer cut off by the length limit says so', () async {
    final ai = ServerAiHelper(baseUri: base);
    reply = (200, message('Step one is', stop: 'max_tokens'));
    final answer = await ai.ask(
      AiRequest(image: image, history: const [], prompt: 'Explain'),
    );
    expect(answer.text, startsWith('Step one is'));
    expect(answer.text, contains('cut off'));
  });

  test('a follow-up without a new selection sends no new picture', () async {
    final ai = ServerAiHelper(baseUri: base);
    reply = (200, message('Yes.'));
    await ai.ask(
      AiRequest(
        history: [
          AiTurn.user('Check this', image: image),
          const AiTurn.assistant('Looks right.'),
        ],
        prompt: 'Even the sign?',
      ),
    );
    final messages = received.last.$2['messages'] as List;
    final last = (messages[2] as Map)['content'] as List;
    expect([for (final b in last) (b as Map)['type']], ['text']);
  });

  test('attached documents go first, cached, and only to Claude', () async {
    final pdf = base64Encode(utf8.encode('%PDF-1.7 review'));
    final key = await File('${tmp.path}/data/d/rev1.json')
        .create(recursive: true);
    await key.writeAsString(
      jsonEncode({
        't': 1,
        'd': false,
        'body': {'id': 'rev1', 'pdf': pdf},
      }),
    );
    const doc = DocRef(id: 'rev1', name: 'Review 3.pdf', pages: 2, size: 15);
    final ai = ServerAiHelper(baseUri: base);
    expect(ai.readsDocuments, isTrue);
    reply = (200, message('Question 2 is wrong.'));
    final answer = await ai.ask(
      AiRequest(
        history: [
          AiTurn.user('Q1?', image: image),
          const AiTurn.assistant('Right.'),
        ],
        prompt: aiGradePrompt,
        image: newWork,
        documents: const [doc],
        instructions: '$aiInstructions\n\n$aiDocumentInstructions',
      ),
    );
    expect(answer.text, 'Question 2 is wrong.');
    final body = received.last.$2;
    expect(body['system'], contains('grade their work'));
    final messages = (body['messages'] as List).cast<Map>();
    final first = (messages.first['content'] as List).cast<Map>();
    expect([for (final b in first) b['type']], ['document', 'image', 'text']);
    expect(first.first, {
      'type': 'document',
      'source': {
        'type': 'base64',
        'media_type': 'application/pdf',
        'data': pdf,
      },
      'title': 'Review 3.pdf',
      'cache_control': {'type': 'ephemeral'},
    });
    // Later questions carry no copy.
    final last = (messages.last['content'] as List).cast<Map>();
    expect([for (final b in last) b['type']], ['image', 'text']);

    // A document the server doesn't have yet.
    final before = received.length;
    await expectLater(
      ai.ask(
        const AiRequest(
          history: [],
          prompt: 'Grade',
          documents: [DocRef(id: 'notyet', name: 'x.pdf', pages: 1, size: 1)],
        ),
      ),
      throwsA(
        isA<AiException>().having(
          (e) => e.message,
          'message',
          contains('hasn\'t reached the server'),
        ),
      ),
    );
    expect(received.length, before);

    ai.model = ServerAiHelper.localId;
    expect(ai.readsDocuments, isFalse);
  });

  test('a page from the document viewer goes as a labeled picture', () async {
    final page = AiDocPage(
      docId: 'rev1',
      page: 2,
      label: 'Review 3, page 3',
      image: AiImage(
        png: Uint8List.fromList([137, 80, 78, 71, 7]),
        width: 9,
        height: 12,
      ),
    );
    final ai = ServerAiHelper(baseUri: base);
    reply = (200, message('Looks right.'));
    await ai.ask(
      AiRequest(
        history: [
          AiTurn.user('Q1?', docPage: page),
          const AiTurn.assistant('Yes.'),
        ],
        prompt: 'And this?',
        image: newWork,
        docPage: page,
      ),
    );
    final messages = (received.last.$2['messages'] as List).cast<Map>();
    List<Object?> shape(Map m) => [
      for (final b in (m['content'] as List).cast<Map>())
        b['type'] == 'text' ? b['text'] : b['type'],
    ];
    expect(shape(messages.first), [
      'Page from Review 3, page 3:',
      'image',
      'Q1?',
    ]);
    expect(shape(messages.last), [
      'Page from Review 3, page 3:',
      'image',
      'My selected work:',
      'image',
      'And this?',
    ]);
    // No whole documents.
    expect(jsonEncode(received.last.$2), isNot(contains('"document"')));
  });

  test('a failed check keeps the local model in the menu', () async {
    Future<http.Response> Function() server = () async =>
        http.Response('{"app":"notebooks","ai":true,"local":"Gemma"}', 200);
    final names = <String?>[];
    ServerAiHelper helper({String model = 'claude', String? localName}) =>
        ServerAiHelper(
          baseUri: Uri.parse('http://notebooks.test/'),
          client: MockClient((_) => server()),
          model: model,
          localName: localName,
          onLocalChanged: names.add,
        );
    List<String> menu(ServerAiHelper ai) => [for (final m in ai.models) m.name];

    final first = helper();
    await first.check();
    expect(names, ['Gemma']);

    // The app starts again while the server can't be reached.
    for (final down in <Future<http.Response> Function()>[
      () async => throw http.ClientException('offline'),
      () async => http.Response('', 502),
    ]) {
      server = down;
      final ai = helper(model: 'local', localName: 'Gemma');
      await ai.check();
      ai.model = ServerAiHelper.claudeId;
      expect(menu(ai), ['Claude', 'Gemma']);
      await first.check();
      expect(menu(first), ['Claude', 'Gemma']);
      await expectLater(
        ai.ask(const AiRequest(history: [], prompt: 'Hi')),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            contains('reach the server'),
          ),
        ),
      );
    }

    // Once the server says there is none, it goes.
    server = () async => http.Response('{"app":"notebooks","ai":true}', 200);
    await first.check();
    expect(menu(first), ['Claude']);
    expect(names, ['Gemma', null]);
  });

  group('local model', () {
    Map<String, Object?> completion(String? text, {String stop = 'stop'}) => {
      'model': 'me/qwen-test:Q4',
      'usage': {'prompt_tokens': 1200, 'completion_tokens': 600},
      'timings': {
        'cache_n': 200,
        'prompt_n': 1000,
        'prompt_ms': 500.2,
        'predicted_n': 600,
        'predicted_ms': 10000.4,
      },
      'choices': [
        {
          'finish_reason': stop,
          'message': {
            'role': 'assistant',
            'content': text,
            'reasoning_content': 'Let me think…',
          },
        },
      ],
    };

    Future<void> setUpLocal([int? port]) => localFile.writeAsString(
      jsonEncode({
        'url': 'http://127.0.0.1:${port ?? fakeClaude.port}',
        'model': 'qwen-test',
        'name': 'Qwen',
      }),
    );

    Matcher failsWith(String text) => throwsA(
      isA<AiException>().having((e) => e.message, 'message', contains(text)),
    );

    test('it is offered only once set up, and Claude stays chosen', () async {
      final chosen = <String>[];
      final ai = ServerAiHelper(baseUri: base, onModelChanged: chosen.add);
      await ai.check();
      expect([for (final m in ai.models) m.name], ['Claude']);

      await setUpLocal();
      await ai.check();
      expect([for (final m in ai.models) m.name], ['Claude', 'Qwen']);
      expect(ai.models.last.experimental, isTrue);
      expect(ai.name, 'Claude');
      ai.model = ServerAiHelper.localId;
      expect(ai.name, 'Qwen');
      expect(chosen, ['local']);
    });

    test('ping tells its context size, once the server has asked', () async {
      await setUpLocal();
      final heard = <int>[];
      final ai = ServerAiHelper(
        baseUri: base,
        model: ServerAiHelper.localId,
        onLocalContext: heard.add,
      );
      // The first ping only starts the server asking llama.cpp.
      for (var i = 0; i < 20 && ai.contextTokens == null; i++) {
        await ai.check();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(ai.contextTokens, 22016);
      expect(heard, [22016]);
      ai.model = ServerAiHelper.claudeId;
      expect(ai.contextTokens, isNull);
    });

    test('questions go to it, with the newest three pictures', () async {
      await setUpLocal();
      final ai = ServerAiHelper(baseUri: base, model: ServerAiHelper.localId);
      reply = (200, completion('The sign is **wrong**.'));
      final before = received.length;
      final answer = await ai.ask(
        AiRequest(
          image: newWork,
          history: [
            for (var i = 0; i < 4; i++) ...[
              AiTurn.user('q$i', image: image),
              AiTurn.assistant('a$i'),
            ],
          ],
          prompt: 'now?',
        ),
      );
      expect(answer.text, 'The sign is **wrong**.');
      final stats = answer.stats!;
      expect(
        (stats.promptTokens, stats.cachedTokens, stats.promptMs),
        (1200, 200, 500),
      );
      expect((stats.outputPerSecond, stats.promptPerSecond), (60, 2000));
      expect(stats.thinkingPercent, inInclusiveRange(1, 99));
      expect(stats.model, 'me/qwen-test:Q4');
      expect(stats.contextTokens, 22016);
      // What it read plus the answer, without the thinking.
      expect(
        stats.usedTokens,
        1200 + (600 * (100 - stats.thinkingPercent!) / 100).round(),
      );
      // Remembered for the context dial.
      expect(ai.contextTokens, 22016);
      expect(received.length, before + 1);
      final (headers, body) = received.last;
      expect(headers.value('x-api-key'), isNull);
      expect(body['model'], 'qwen-test');
      final messages = (body['messages'] as List).cast<Map>();
      expect(messages.first, {'role': 'system', 'content': aiInstructions});
      expect(
        [
          for (final m in messages.skip(1))
            if (m['content'] case [_, {'text': final text}]) text,
        ],
        ['q2', 'q3', 'now?'],
      );
      expect(messages[1], {'role': 'user', 'content': 'q0'});
      expect(
        (((messages.last['content'] as List).first as Map)['image_url']
            as Map)['url'],
        'data:image/png;base64,${base64Encode(newWork.png)}',
      );
    });

    test('problems are explained, and Claude is never asked instead', () async {
      await setUpLocal();
      final ai = ServerAiHelper(baseUri: base, model: ServerAiHelper.localId);
      const request = AiRequest(history: [], prompt: 'Hi');
      reply = (200, completion('', stop: 'length'));
      await expectLater(ai.ask(request), failsWith('ran out of room'));
      reply = (
        400,
        {
          'error': {'type': 'exceed_context_size_error', 'message': 'x'},
        },
      );
      await expectLater(ai.ask(request), failsWith('too long for Qwen'));

      // Nothing listens on the port of a server that was just closed.
      final gone = await ServerSocket.bind('127.0.0.1', 0);
      final port = gone.port;
      await gone.close();
      await setUpLocal(port);
      final before = received.length;
      await expectLater(ai.ask(request), failsWith('couldn\'t reach Qwen'));
      await localFile.delete();
      await expectLater(ai.ask(request), failsWith('No local model'));
      expect(received.length, before);
    });
  });

  test('document pages count as pictures too', () {
    final page = AiDocPage(
      docId: 'd',
      page: 0,
      label: 'R, page 1',
      image: image,
    );
    final json = aiRequestJson(
      AiRequest(
        image: newWork,
        docPage: page,
        history: [
          for (var i = 0; i < 4; i++) ...[
            AiTurn.user('q$i', image: image, docPage: page),
            AiTurn.assistant('a$i'),
          ],
        ],
        prompt: 'now?',
      ),
    );
    expect(json['docLabel'], 'R, page 1');
    final history = (json['history'] as List).cast<Map>();
    // 2 new + 6 earlier = 8: the newest three turns' both, nothing older.
    expect(
      [
        for (final t in history)
          (t.containsKey('image'), t.containsKey('docImage')),
      ],
      [
        (false, false),
        (false, false),
        (true, true),
        (false, false),
        (true, true),
        (false, false),
        (true, true),
        (false, false),
      ],
    );
  });

  test('only the newest pictures are sent', () {
    final json = aiRequestJson(
      AiRequest(
        image: newWork,
        history: [
          for (var i = 0; i < 10; i++) ...[
            AiTurn.user('q$i', image: image),
            AiTurn.assistant('a$i'),
          ],
        ],
        prompt: 'now?',
      ),
    );
    final history = json['history'] as List;
    final withPictures = [
      for (final t in history)
        if ((t as Map).containsKey('image')) t['text'],
    ];
    // The new selection plus the 7 newest earlier ones.
    expect(withPictures, ['q3', 'q4', 'q5', 'q6', 'q7', 'q8', 'q9']);
    expect(json['image'], base64Encode(newWork.png));
  });
}
