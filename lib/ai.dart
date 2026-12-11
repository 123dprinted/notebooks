// "Ask AI" about a selected area of a page. The app talks to an [AiHelper]:
// `ai_server.dart` connects Claude through the Class Notes server, and
// [PlaceholderAiHelper] stands in where there is no server. Another AI (for
// example a local llama.cpp model) would be another [AiHelper], passed in
// `main.dart`; the panel (`ai_panel.dart`) and select tool needn't change.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'models.dart';
import 'painting.dart';

/// A picture of the selected part of a page, as PNG.
class AiImage {
  const AiImage({required this.png, required this.width, required this.height});

  final Uint8List png;
  final int width;
  final int height;
}

/// One message in an Ask AI conversation.
class AiTurn {
  const AiTurn.user(this.text) : fromUser = true;
  const AiTurn.assistant(this.text) : fromUser = false;

  final bool fromUser;
  final String text;
}

/// Everything an AI needs to answer: the selected image, the conversation
/// so far, the new question, and standing instructions. A typical client
/// sends [instructions] as the system prompt, then one user message with
/// [image] plus the first question, then [history] and [prompt].
class AiRequest {
  const AiRequest({
    required this.image,
    required this.history,
    required this.prompt,
    this.instructions = aiInstructions,
  });

  final AiImage image;

  /// Earlier questions and answers about this image, oldest first.
  final List<AiTurn> history;
  final String prompt;
  final String instructions;
}

/// Something that can answer questions about a selection.
abstract interface class AiHelper {
  /// Shown in the panel, e.g. "Claude".
  String get name;

  /// False until a real AI is connected; the panel then says so.
  bool get isConnected;

  /// Returns the answer, or throws an [AiException] with a message for
  /// the student.
  Future<String> ask(AiRequest request);
}

class AiException implements Exception {
  const AiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Stands in until a real AI is connected: it answers by describing what
/// would have been sent, so the whole flow can be tried out.
class PlaceholderAiHelper implements AiHelper {
  const PlaceholderAiHelper();

  @override
  String get name => 'AI';

  @override
  bool get isConnected => false;

  @override
  Future<String> ask(AiRequest request) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final kb = (request.image.png.length / 1024).toStringAsFixed(0);
    return 'AI isn\'t connected yet, so here is what would have been sent:\n'
        '• your selection as a ${request.image.width} × '
        '${request.image.height} px image ($kb KB)\n'
        '• ${request.history.length} earlier message'
        '${request.history.length == 1 ? '' : 's'}\n'
        '• your question: "${request.prompt}"';
  }
}

/// Quick questions offered in the panel.
const aiQuickPrompts = [
  'What\'s the next step?',
  'Check my work',
  'Give me a hint',
  'Explain this',
];

/// Standing instructions (system prompt) for whatever AI is connected.
const aiInstructions = '''
You are a patient tutor helping a student with their handwritten class notes.
The image shows part of a notebook page that the student selected; it may
contain handwriting, math, diagrams or a mix. Read it carefully first. If
something is unreadable, say what you can't read rather than guessing.

Help the student learn rather than doing the work for them. When they ask
for the next step, give only that step and a short reason. When they ask
you to check their work, point to the first mistake and why it is wrong
without solving the rest.

Keep answers short. The app shows plain text only, so don't use Markdown or
LaTeX: write math with plain Unicode, for example ∫ x² dx = x³/3 + C, √2,
π, θ, →, ≤.''';

/// Images are sent at most this many pixels on their long edge. Vision
/// models shrink bigger images anyway (Claude above 1568 px), so larger
/// only costs more to send.
const aiMaxImageEdge = 1568;

/// Renders the part of [page] inside [rect] (page coordinates) as a PNG:
/// dark ink on white, without the paper's lines, which only distract a
/// model reading handwriting. Small selections are scaled up (up to 4×) so
/// the writing is large and sharp; big ones are capped at [maxEdge].
Future<AiImage> renderSelection(
  NotebookPage page,
  ui.Rect rect, {
  int maxEdge = aiMaxImageEdge,
}) async {
  final longEdge = rect.longestSide;
  if (longEdge <= 0) throw ArgumentError.value(rect, 'rect', 'is empty');
  final scale = (maxEdge / longEdge).clamp(0.0, 4.0);
  final width = (rect.width * scale).round().clamp(1, maxEdge);
  final height = (rect.height * scale).round().clamp(1, maxEdge);

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  canvas.scale(width / rect.width, height / rect.height);
  canvas.translate(-rect.left, -rect.top);
  canvas.clipRect(rect);
  for (final stroke in page.strokes) {
    if (stroke.bounds.inflate(stroke.width).overlaps(rect)) {
      paintStroke(canvas, stroke);
    }
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const AiException('Could not capture the image.');
    return AiImage(
      png: data.buffer.asUint8List(),
      width: width,
      height: height,
    );
  } finally {
    image.dispose();
  }
}
