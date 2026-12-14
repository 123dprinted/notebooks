// "Ask AI" about a selected area of a page. The app talks to an [AiHelper]:
// `ai_server.dart` connects Claude through the Notebooks server, and
// [PlaceholderAiHelper] stands in where there is no server. Another AI (for
// example a local llama.cpp model) would be another [AiHelper], passed in
// `main.dart`; the panel (`ai_panel.dart`) and select tool needn't change.

import 'dart:ui' as ui;

import 'models.dart';

export 'models.dart' show AiDocPage, AiImage, AiStats, AiTurn, DocRef;
import 'painting.dart';

/// Everything an AI needs to answer: the conversation so far (the page's
/// earlier questions, with their pictures, and answers), the new question,
/// a new picture if the student selected something, and standing
/// instructions (the system prompt).
class AiRequest {
  const AiRequest({
    this.image,
    this.docPage,
    required this.history,
    required this.prompt,
    this.instructions = aiInstructions,
    this.documents = const [],
  });

  /// A new selection to ask about, or null for a follow-up.
  final AiImage? image;

  /// A page of a document to send with the question, if any.
  final AiDocPage? docPage;

  /// Earlier questions and answers on this page, oldest first.
  final List<AiTurn> history;
  final String prompt;
  final String instructions;

  /// Attached documents to read along (only AIs that [AiHelper.readsDocuments]).
  final List<DocRef> documents;
}

/// What an AI answered.
class AiAnswer {
  const AiAnswer(this.text, {this.stats});

  final String text;

  /// How it was made, if the AI says (local models).
  final AiStats? stats;
}

/// One of the AIs a question can go to.
class AiModel {
  const AiModel(this.id, this.name, {this.experimental = false});

  final String id;

  /// Shown in the app, e.g. "Claude".
  final String name;
  final bool experimental;
}

/// Something that can answer questions about a selection.
abstract interface class AiHelper {
  /// Shown in the panel, e.g. "Claude".
  String get name;

  /// The AIs to choose from in the panel's menu; with fewer than two there
  /// is no choice to show.
  List<AiModel> get models;

  /// The chosen one's [AiModel.id].
  String get model;
  set model(String id);

  /// Looks again at what is available; [models], [name] and [isConnected]
  /// may change.
  Future<void> check();

  /// False until a real AI is connected; the panel then says so.
  bool get isConnected;

  /// Whether the chosen AI can read attached documents (PDFs).
  bool get readsDocuments;

  /// The chosen AI's context size in tokens, if it is a local model and
  /// it's known (shown by the chat card's context dial).
  int? get contextTokens;

  /// Returns the answer, or throws an [AiException] with a message for
  /// the student.
  Future<AiAnswer> ask(AiRequest request);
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
  bool get readsDocuments => true;

  @override
  int? get contextTokens => null;

  @override
  List<AiModel> get models => const [];

  @override
  String get model => '';

  @override
  set model(String id) {}

  @override
  Future<void> check() async {}

  @override
  Future<AiAnswer> ask(AiRequest request) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final image = request.image;
    final pictures =
        request.history.where((t) => t.image != null).length +
        (image == null ? 0 : 1) +
        (request.docPage == null ? 0 : 1);
    return AiAnswer(
      'AI isn\'t connected yet, so here is what would have been sent:\n'
      '${image == null ? '• no new selection' : '• your selection as a ${image.width} × ${image.height} px image (${(image.png.length / 1024).toStringAsFixed(0)} KB)'}\n'
      '• $pictures picture${pictures == 1 ? '' : 's'} in all\n'
      '• ${request.history.length} earlier message'
      '${request.history.length == 1 ? '' : 's'}\n'
      '• ${request.documents.length} document'
      '${request.documents.length == 1 ? '' : 's'}'
      '${request.documents.isEmpty ? '' : ': ${request.documents.map((d) => d.name).join(', ')}'}\n'
      '• your question: "${request.prompt}"',
    );
  }
}

/// Quick questions offered in the panel.
const aiQuickPrompts = [
  'What\'s the next step?',
  'Check my work',
  'Give me a hint',
  'Explain this',
];

/// Offered first when the conversation sends documents along.
const aiGradePrompt = 'Grade my work';

/// Added to [aiInstructions] when documents go with the conversation.
const aiDocumentInstructions = '''
The student attached documents from their class, such as an assignment, a
review, a worksheet or an answer key. Whole documents come first in the
conversation; single pages come as pictures labeled with the document and
page. Use them to know what the questions are and, if there is a key, what
the right answers are. Refer to questions by their number in the document.

When the student asks you to grade their work, go through each answer you
can see in their pictures: say which question it answers, whether it is
correct, and for a wrong or incomplete one what is wrong and why, without
writing out the full solution unless they ask. Use an answer key if one is
attached; otherwise work the answer out yourself first. End with a short
tally (for example "4 of 6 correct") and list questions from the document
you didn't see an answer to. If a picture doesn't make clear which question
an answer belongs to, say so rather than guessing.''';

/// Standing instructions (system prompt) for whatever AI is connected.
const aiInstructions = '''
You are a patient tutor helping a student with their handwritten class notes.
Each image shows part of a notebook page that the student selected; it may
contain handwriting, math, diagrams or a mix. Read it carefully first. The
conversation belongs to one page: the student keeps working between
questions and sends a new picture when they want you to see their latest
work, so the newest picture shows where they are now.

If messy handwriting leaves you unsure what something says, don't guess and
carry on. Say which part you can't read, and what it might be if you have an
idea, then ask the student to type it out or rewrite it more clearly and
select it again. Do this whenever the answer depends on that part, such as a
digit, sign, exponent or variable. When the writing is clear, just answer.

Help the student learn rather than doing the work for them. When they ask
for the next step, give only that step and a short reason. When they ask
you to check their work, point to the first mistake and why it is wrong
without solving the rest.

Keep answers short. The app shows basic Markdown: bold, italics, lists,
headings, tables and code. Use it lightly, where it makes the answer easier
to read. Write every formula and variable in LaTeX between dollar signs:
\$x^2\$ inside a sentence, and \$\$\\frac{x^3}{3} + C\$\$ on a line of its own for
fractions, integrals and longer formulas. Keep to common commands, put no
LaTeX in code, and use no dollar signs around ordinary text.''';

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
