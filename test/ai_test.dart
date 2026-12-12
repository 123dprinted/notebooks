import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:notebooks/ai.dart';
import 'package:notebooks/ai_panel.dart';
import 'package:notebooks/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Width and height from a PNG's header.
(int, int) pngSize(Uint8List png) {
  final data = ByteData.sublistView(png);
  return (data.getUint32(16), data.getUint32(20));
}

void main() {
  final page = NotebookPage(
    id: 'p',
    strokes: [
      Stroke(color: 0xFF000000, width: 3)
        ..add(100, 100, 0.5)
        ..add(300, 150, 0.5),
    ],
  );

  testWidgets('a small selection is scaled up 4× into a PNG', (tester) async {
    final image = (await tester.runAsync(
      () => renderSelection(page, const ui.Rect.fromLTWH(50, 50, 300, 150)),
    ))!;
    expect(image.png.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect((image.width, image.height), (1200, 600));
    expect(pngSize(image.png), (1200, 600));
  });

  testWidgets('a big selection is capped at the maximum edge', (tester) async {
    final image = (await tester.runAsync(
      () => renderSelection(page, const ui.Rect.fromLTWH(0, 0, 1000, 500)),
    ))!;
    expect((image.width, image.height), (aiMaxImageEdge, 784));
    expect(pngSize(image.png), (aiMaxImageEdge, 784));
  });

  test('the placeholder describes what would be sent', () async {
    final image = AiImage(png: Uint8List(2048), width: 640, height: 320);
    final reply = await const PlaceholderAiHelper().ask(
      AiRequest(
        image: image,
        history: const [AiTurn.user('hi'), AiTurn.assistant('hello')],
        prompt: 'What\'s the next step?',
      ),
    );
    expect(reply.text, contains('640 × 320 px image (2 KB)'));
    expect(reply.text, contains('2 earlier messages'));
    expect(reply.text, contains('"What\'s the next step?"'));
    expect(const PlaceholderAiHelper().isConnected, isFalse);
  });

  test('instructions ask for plain-text math and clear handwriting', () {
    expect(aiInstructions, contains(r'$$\frac{x^3}{3} + C$$'));
    expect(aiInstructions, contains('type it out or rewrite it'));
    expect(aiQuickPrompts, contains('What\'s the next step?'));
  });

  test('a page\'s conversation is saved with the page', () {
    final page = NotebookPage(
      id: 'p',
      chat: [
        AiTurn.user(
          'Next step?',
          image: AiImage(
            png: Uint8List.fromList([1, 2, 3]),
            width: 4,
            height: 2,
          ),
        ),
        const AiTurn.assistant(
          'Integrate by parts.',
          by: 'Claude',
          stats: AiStats(ms: 4200, outputTokens: 90),
        ),
      ],
    );
    final copy = NotebookPage.fromJson(
      jsonDecode(jsonEncode(page.toJson())) as Map<String, dynamic>,
    );
    expect(
      [for (final t in copy.chat) (t.fromUser, t.text)],
      [(true, 'Next step?'), (false, 'Integrate by parts.')],
    );
    expect(copy.chat.first.image!.png, [1, 2, 3]);
    expect(
      (copy.chat.first.image!.width, copy.chat.first.image!.height),
      (4, 2),
    );
    expect(copy.chat.last.image, isNull);
    expect(copy.chat.last.by, 'Claude');
    expect(copy.chat.last.stats!.ms, 4200);
    expect(copy.chat.last.stats!.outputTokens, 90);
    expect(copy.chat.last.stats!.promptMs, isNull);
    // Pages without a conversation are stored as before.
    expect(NotebookPage(id: 'q').toJson().containsKey('ai'), isFalse);
  });

  test('stats are described, leaving out what is unknown', () {
    expect(formatMs(10449), '10.4 s');
    expect(formatMs(83000), '1 min 23 s');
    expect(
      aiStatsDetails(
        const AiStats(
          ms: 62000,
          promptTokens: 600,
          cachedTokens: 100,
          promptMs: 1000,
          outputTokens: 660,
          outputMs: 10000,
          thinkingPercent: 85,
          model: 'me/gemma:Q4',
        ),
      ),
      [
        ('Total', '1 min 2 s'),
        ('Loading', '51.0 s'),
        ('Reading', '600 tokens · 1.0 s · 500 tok/s'),
        ('Remembered', '100 tokens'),
        ('Writing', '660 tokens · 10.0 s · 66 tok/s'),
        ('Thinking', 'about 85% of the writing'),
        ('Model', 'gemma:Q4'),
      ],
    );
    expect(aiStatsDetails(const AiStats(ms: 3000)), [('Total', '3.0 s')]);
    expect(AiStats.fromJson('x'), isNull);
  });
}
