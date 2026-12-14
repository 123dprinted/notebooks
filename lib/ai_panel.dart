// The Ask AI card: a floating, draggable chat that stays open beside the
// page while you keep writing, and shrinks to a bubble. Each page has its
// own conversation ([AiChat]), saved and synced with the page. A new
// selection is attached to the next question, so the AI sees your latest
// work; questions without one are follow-ups.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ai.dart';
import 'documents.dart' show documentTitle;
import 'floating_card.dart';
import 'markdown_text.dart';
import 'models.dart';

/// Claude's coral, for the Ask AI badge and bubble.
const aiAccent = Color(0xFFD97757);

/// One page's conversation, and the question being written. Lives as long
/// as the notebook is open, so a reply that arrives while the card is
/// closed or showing another page still lands in the right place.
class AiChat extends ChangeNotifier {
  AiChat({
    required this.page,
    required this.ai,
    required this.onChanged,
    this.documents = _none,
    this.prepareDocuments,
    this.viewerPage,
    this.renderPage,
  });

  static List<DocRef> _none() => const [];

  final NotebookPage page;
  final AiHelper ai;

  /// The notebook's attached documents (they can change while open).
  final List<DocRef> Function() documents;

  /// Makes sure the server has these documents before a question that
  /// sends them; throws an [AiException] if it can't.
  final Future<void> Function(List<DocRef> docs)? prepareDocuments;

  /// The document and page (from 0) open in the document viewer, if any.
  final ({DocRef doc, int page})? Function()? viewerPage;

  /// Draws a document's page as a picture to send.
  final Future<AiImage> Function(DocRef doc, int page)? renderPage;

  /// The conversation changed and the page should be saved.
  final VoidCallback onChanged;

  /// The question being typed (kept per page).
  final input = TextEditingController();

  /// A new selection, sent with the next question.
  AiImage? pending;
  bool busy = false;
  String? error;

  /// A reply arrived that the card hasn't shown yet.
  bool unread = false;

  List<AiTurn> get turns => page.chat;

  /// The notebook's documents that this conversation sends along.
  List<DocRef> get included => [
    for (final doc in documents())
      if (page.chatDocs.contains(doc.id)) doc,
  ];

  /// What the conversation sends of the documents.
  DocMode get docMode => page.chatDocMode;

  void setDocMode(DocMode mode) {
    if (mode == page.chatDocMode) return;
    page.chatDocMode = mode;
    notifyListeners();
    onChanged();
  }

  bool get pageMode => docMode == DocMode.page;

  /// The page the next question sends in [pageMode], if any.
  ({DocRef doc, int page})? get sendingPage =>
      pageMode && renderPage != null ? viewerPage?.call() : null;

  /// Whether that page was already sent in this conversation (it isn't
  /// sent again).
  bool get pageAlreadySent {
    final at = sendingPage;
    if (at == null) return false;
    final last = page.chat.lastWhere(
      (t) => t.docPage != null,
      orElse: () => const AiTurn.user(''),
    );
    return last.docPage?.sameAs(at.doc.id, at.page) ?? false;
  }

  /// The whole documents the next question will actually send: none in
  /// [pageMode], or if the chosen AI can't read them.
  List<DocRef> get sending =>
      ai.readsDocuments && docMode == DocMode.whole ? included : const [];

  /// Turns sending [id] with this conversation's questions on or off.
  void setIncluded(String id, bool include) {
    page.chatDocs.remove(id);
    if (include) {
      page.chatDocs.add(id);
      if (docMode == DocMode.none) page.chatDocMode = DocMode.whole;
    }
    notifyListeners();
    onChanged();
  }

  void attach(AiImage image) {
    pending = image;
    error = null;
    notifyListeners();
  }

  void detach() {
    pending = null;
    notifyListeners();
  }

  Future<void> send(String text) async {
    final prompt = text.trim();
    if (prompt.isEmpty || busy) return;
    final history = List<AiTurn>.of(page.chat);
    final image = pending;
    final by = ai.name;
    final docs = sending;
    final at = pageAlreadySent ? null : sendingPage;
    var question = AiTurn.user(prompt, image: image);
    pending = null;
    busy = true;
    error = null;
    input.clear();
    notifyListeners();
    try {
      if (at != null) {
        question = AiTurn.user(
          prompt,
          image: image,
          docPage: AiDocPage(
            docId: at.doc.id,
            page: at.page,
            label: '${documentTitle(at.doc.name)}, page ${at.page + 1}',
            image: await renderPage!(at.doc, at.page),
          ),
        );
      }
    } catch (_) {
      // Ask without it rather than not at all.
    }
    page.chat.add(question);
    if (!_disposed) notifyListeners();
    onChanged();
    final withDocs = docs.isNotEmpty || page.chat.any((t) => t.docPage != null);
    try {
      if (docs.isNotEmpty) await prepareDocuments?.call(docs);
      final answer = await ai.ask(
        AiRequest(
          image: image,
          docPage: question.docPage,
          history: history,
          prompt: prompt,
          documents: docs,
          instructions: withDocs
              ? '$aiInstructions\n\n$aiDocumentInstructions'
              : aiInstructions,
        ),
      );
      page.chat.add(AiTurn.assistant(answer.text, by: by, stats: answer.stats));
      unread = true;
    } catch (e) {
      // Take the question back, so it can be sent again.
      page.chat.remove(question);
      pending ??= image;
      if (!_disposed && input.text.isEmpty) input.text = prompt;
      error = e is AiException
          ? e.message
          : 'Something went wrong. Try again in a moment.';
    } finally {
      busy = false;
      onChanged();
      if (!_disposed) notifyListeners();
    }
  }

  void clear() {
    page.chat.clear();
    error = null;
    notifyListeners();
    onChanged();
  }

  /// The page's conversation was replaced (e.g. by a newer copy synced from
  /// another device).
  void reloaded() {
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    input.dispose();
    super.dispose();
  }
}

/// The open card.
class AiCard extends StatefulWidget {
  const AiCard({
    super.key,
    required this.chat,
    required this.pageNumber,
    required this.size,
    required this.onResize,
    required this.onResizeBy,
    required this.onDrag,
    required this.onMinimize,
    required this.onClose,
  });

  final AiChat chat;
  final int pageNumber;

  /// The card's size; pinch it with two fingers, or drag the corner handle,
  /// to change it.
  final Size size;
  final ValueChanged<Size> onResize;
  final ValueChanged<Offset> onResizeBy;

  /// Dragging the header moves the card.
  final ValueChanged<Offset> onDrag;
  final VoidCallback onMinimize;
  final VoidCallback onClose;

  @override
  State<AiCard> createState() => _AiCardState();
}

class _AiCardState extends State<AiCard> {
  final _scroll = ScrollController();
  int _shownTurns = -1;

  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_changed);
    _changed();
    _check();
  }

  /// An earlier check may have failed, or the server's setup changed.
  Future<void> _check() async {
    await widget.chat.ai.check();
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(AiCard old) {
    super.didUpdateWidget(old);
    if (old.chat != widget.chat) {
      old.chat.removeListener(_changed);
      widget.chat.addListener(_changed);
      _shownTurns = -1;
      _changed();
    }
  }

  @override
  void dispose() {
    widget.chat.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    final chat = widget.chat;
    chat.unread = false;
    if (chat.turns.length != _shownTurns || chat.busy) {
      _shownTurns = chat.turns.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    }
    if (mounted) setState(() {});
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Clear page ${widget.pageNumber}\'s conversation?'),
        content: const Text('This can\'t be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok == true) widget.chat.clear();
  }

  @override
  Widget build(BuildContext context) {
    return FloatingFrame(
      size: widget.size,
      onResize: widget.onResize,
      onResizeBy: widget.onResizeBy,
      builder: _content,
    );
  }

  Widget _content(BuildContext context, bool pinching) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chat = widget.chat;
    final pending = chat.pending;
    final docs = chat.documents();
    final sendsDocs = chat.sending.isNotEmpty || chat.sendingPage != null;
    final quickPrompts = [if (sendsDocs) aiGradePrompt, ...aiQuickPrompts];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header: drag it to move the card.
        GestureDetector(
          onPanUpdate: (d) {
            if (!pinching) widget.onDrag(d.delta);
          },
          child: Container(
            color: scheme.surfaceContainerHigh,
            padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
            child: Row(
              children: [
                const SizedBox(width: 4),
                const Icon(Icons.auto_awesome, color: aiAccent, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        chat.ai.name,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        'Page ${widget.pageNumber}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_contextUse(chat) case final use?)
                  _ContextMeter(
                    used: use.used,
                    size: use.context,
                    name: chat.ai.name,
                  ),
                if (!chat.ai.isConnected)
                  Tooltip(
                    message: '${chat.ai.name} isn\'t set up on the server',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(Icons.link_off, color: scheme.error),
                    ),
                  ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (choice) {
                    if (choice == 'clear') {
                      _confirmClear();
                    } else {
                      setState(() => chat.ai.model = choice);
                    }
                  },
                  itemBuilder: (context) => [
                    if (chat.ai.models.length > 1) ...[
                      for (final model in chat.ai.models)
                        CheckedPopupMenuItem(
                          value: model.id,
                          enabled: !chat.busy,
                          checked: model.id == chat.ai.model,
                          child: Text(
                            model.experimental
                                ? '${model.name} (experimental)'
                                : model.name,
                          ),
                        ),
                      const PopupMenuDivider(),
                    ],
                    PopupMenuItem(
                      value: 'clear',
                      enabled: chat.turns.isNotEmpty && !chat.busy,
                      child: const Text('Clear conversation'),
                    ),
                  ],
                ),
                IconButton(
                  tooltip: 'Minimize',
                  onPressed: widget.onMinimize,
                  icon: const Icon(Icons.remove),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ),
        if (docs.isNotEmpty) _DocumentChips(chat: chat, docs: docs),
        Expanded(
          child: ListView(
            controller: _scroll,
            // Two fingers on the card resize it instead of scrolling.
            physics: pinching ? const NeverScrollableScrollPhysics() : null,
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
            children: [
              if (chat.turns.isEmpty && pending == null && !chat.busy)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Select part of the page with the select tool and '
                    'tap the ✦ badge to ask about it. Keep writing '
                    'whenever you like; select again when you want '
                    '${chat.ai.name} to see your new work.'
                    '${sendsDocs ? ' ${chat.ai.name} also reads the '
                              'documents shown above, so it can grade '
                              'your answers against them.' : ''}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              for (final turn in chat.turns) _Message(turn: turn),
              if (chat.busy)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 28,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    ),
                  ),
                ),
              if (chat.error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(error, style: TextStyle(color: scheme.error)),
                ),
            ],
          ),
        ),
        if (pending != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 6, 0),
            child: Row(
              children: [
                _Picture(image: pending, maxHeight: 56, maxWidth: 110),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'New selection: sent with your next question',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove selection',
                  visualDensity: VisualDensity.compact,
                  onPressed: chat.busy ? null : chat.detach,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
        if (pending != null || chat.turns.isEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: Row(
              children: [
                for (final prompt in quickPrompts)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      label: Text(prompt),
                      side: BorderSide(color: scheme.outline),
                      onPressed: chat.busy ? null : () => chat.send(prompt),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 16, 20),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: chat.input,
                  enabled: !chat.busy,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: chat.send,
                  decoration: InputDecoration(
                    hintText: pending != null
                        ? 'Ask about your selection…'
                        : chat.turns.isEmpty
                        ? 'Ask a question…'
                        : 'Ask a follow-up…',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: 'Send',
                onPressed: chat.busy ? null : () => chat.send(chat.input.text),
                icon: const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// How full the context of the AI that answers next is: its last answer's
/// stats, or for a conversation it hasn't answered yet, 0 (nothing asked) or
/// unknown (used: null). Null when there's nothing to show (Claude, or a
/// local model whose context size isn't known).
({int? used, int context})? _contextUse(AiChat chat) {
  for (final turn in chat.turns.reversed) {
    if (turn.fromUser) continue;
    if (turn.stats case final stats?
        when turn.by == chat.ai.name && stats.contextShare != null) {
      return (used: stats.usedTokens, context: stats.contextTokens!);
    }
    break;
  }
  final context = chat.ai.contextTokens;
  if (context == null) return null;
  return (
    used: chat.turns.any((t) => !t.fromUser) ? null : 0,
    context: context,
  );
}

/// How full the local model's context was after its last answer, as a ring
/// with the percentage inside, so it's clear when to clear the conversation
/// before it runs out. Sits in the card's header.
class _ContextMeter extends StatelessWidget {
  const _ContextMeter({
    required this.used,
    required this.size,
    required this.name,
  });

  /// Null when it isn't known (its answers here are from before the dial).
  final int? used;
  final int size;
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final used = this.used;
    final share = used == null ? 0.0 : used / size;
    final color = share >= 0.9
        ? scheme.error
        : share >= 0.7
        ? Colors.orange
        : scheme.primary;
    final percent = (share * 100).round();
    final numbers = used == null
        ? 'Context: ${_tokens(size)} tokens (ask again to measure)'
        : 'Context: ${contextText(used, size)}';
    return Tooltip(
      message:
          '$numbers\n'
          'How much of $name\'s memory this conversation fills.\n'
          'When it\'s nearly full, clear the conversation.',
      triggerMode: TooltipTriggerMode.tap,
      child: Semantics(
        label: used == null ? 'Context unknown' : 'Context $percent% full',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: SizedBox.square(
            dimension: 34,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: CircularProgressIndicator(
                    value: share.clamp(0.0, 1.0),
                    strokeWidth: 3.5,
                    strokeCap: StrokeCap.round,
                    color: color,
                    backgroundColor: scheme.outlineVariant,
                  ),
                ),
                Text(
                  used == null ? '–' : '${percent.clamp(0, 999)}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: share >= 0.9 ? scheme.error : scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "12.3k / 22k · 56%"
String contextText(int used, int context) =>
    '${_tokens(used)} / ${_tokens(context)} · ${(used * 100 / context).round()}%';

String _tokens(int n) => n < 1000
    ? '$n'
    : n < 10000
    ? '${(n / 1000).toStringAsFixed(1)}k'
    : '${(n / 1000).round()}k';

/// What a conversation sends of the notebook's documents: whole PDFs
/// (chips to tick) or just the page open in the document viewer.
class _DocumentChips extends StatelessWidget {
  const _DocumentChips({required this.chat, required this.docs});

  final AiChat chat;
  final List<DocRef> docs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final reads = chat.ai.readsDocuments;
    final docMode = chat.docMode;
    final at = chat.sendingPage;
    Widget mode(String label, DocMode value, String tip, {bool on = true}) =>
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Tooltip(
            message: tip,
            child: ChoiceChip(
              visualDensity: VisualDensity.compact,
              label: Text(label),
              selected: docMode == value,
              onSelected: chat.busy || !on
                  ? null
                  : (_) => chat.setDocMode(value),
            ),
          ),
        );
    final String? note;
    switch (docMode) {
      case DocMode.none:
        note = null;
      case DocMode.page:
        final sent = chat.pageAlreadySent;
        note = at == null
            ? 'Open a PDF in the document viewer to send its page.'
            : '${sent ? 'Already sent' : 'Sends'}: '
                  '${documentTitle(at.doc.name)}, page ${at.page + 1}'
                  '${sent ? '' : ' (as a picture)'}';
      case DocMode.whole when !reads:
        note =
            '${chat.ai.name} can\'t read whole PDFs, so none are sent. Pick '
            'None or Page in viewer, or switch to Claude in the ⋮ menu.';
      case DocMode.whole:
        note = chat.included.isEmpty ? 'Tick the PDFs to send.' : null;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Tooltip(
                  message: 'What is sent from your documents',
                  child: Icon(
                    Icons.description_outlined,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                mode('None', DocMode.none, 'Send nothing from the PDFs'),
                mode(
                  'Whole PDF',
                  DocMode.whole,
                  reads
                      ? 'Send the whole PDFs ticked'
                      : 'Only Claude reads whole PDFs',
                  on: reads,
                ),
                mode(
                  'Page in viewer',
                  DocMode.page,
                  'Send only the page open in the document viewer: far '
                      'fewer tokens',
                  on: chat.renderPage != null,
                ),
                if (docMode == DocMode.whole && reads) ...[
                  Container(
                    width: 1,
                    height: 24,
                    margin: const EdgeInsets.only(left: 2, right: 8),
                    color: scheme.outlineVariant,
                  ),
                  for (final doc in docs)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        visualDensity: VisualDensity.compact,
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: Text(
                            documentTitle(doc.name),
                            overflow: TextOverflow.ellipsis,
                            softWrap: false,
                          ),
                        ),
                        selected: chat.page.chatDocs.contains(doc.id),
                        onSelected: chat.busy || !reads
                            ? null
                            : (on) => chat.setIncluded(doc.id, on),
                      ),
                    ),
                ],
              ],
            ),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 2),
              child: Text(note, style: muted),
            ),
        ],
      ),
    );
  }
}

/// The card, minimized: tap to open again, drag to move.
class AiBubble extends StatelessWidget {
  const AiBubble({
    super.key,
    required this.chat,
    required this.onTap,
    required this.onDrag,
  });

  static const size = 56.0;

  final AiChat chat;
  final VoidCallback onTap;
  final ValueChanged<Offset> onDrag;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) => GestureDetector(
        onPanUpdate: (d) => onDrag(d.delta),
        child: Tooltip(
          message: chat.busy
              ? '${chat.ai.name} is answering…'
              : 'Open the ${chat.ai.name} chat',
          child: SizedBox.square(
            dimension: size,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Material(
                    color: aiAccent,
                    elevation: 8,
                    shape: const CircleBorder(
                      side: BorderSide(color: Colors.white, width: 2),
                    ),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onTap,
                      child: const Icon(
                        Icons.auto_awesome,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                  ),
                ),
                if (chat.busy)
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: Colors.white,
                      ),
                    ),
                  ),
                if (chat.unread && !chat.busy)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.error,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A selection picture, ink on white.
class _Picture extends StatelessWidget {
  const _Picture({
    required this.image,
    required this.maxHeight,
    required this.maxWidth,
  });

  final AiImage image;
  final double maxHeight;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: maxWidth),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: scheme.outline),
        borderRadius: BorderRadius.circular(4),
      ),
      clipBehavior: Clip.antiAlias,
      child: AspectRatio(
        aspectRatio: image.width / image.height,
        child: Image.memory(
          image.png,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          semanticLabel: 'Your selection',
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.turn});

  final AiTurn turn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mine = turn.fromUser;
    final style = theme.textTheme.bodyLarge?.copyWith(
      color: mine ? scheme.onPrimaryContainer : scheme.onSurface,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (turn.docPage case final doc?)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    doc.label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 6),
                  _Picture(image: doc.image, maxHeight: 70, maxWidth: 60),
                ],
              ),
            ),
          if (turn.image case final image?)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _Picture(image: image, maxHeight: 140, maxWidth: 300),
            ),
          // Says who answered, for comparing AIs.
          if (turn.by case final by?) _AnsweredBy(by: by, stats: turn.stats),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 330),
            child: Container(
              padding: EdgeInsets.fromLTRB(12, 8, mine ? 12 : 4, 8),
              decoration: BoxDecoration(
                color: mine
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    // Your own questions show exactly as typed.
                    child: mine
                        ? SelectableText(turn.text, style: style)
                        : Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 4),
                            child: MarkdownText(turn.text, style: style),
                          ),
                  ),
                  if (!mine)
                    IconButton(
                      tooltip: 'Copy',
                      visualDensity: VisualDensity.compact,
                      iconSize: 16,
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: turn.text));
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                          const SnackBar(content: Text('Copied')),
                        );
                      },
                      icon: const Icon(Icons.copy),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The line above an answer: who wrote it and, for a local model, how long
/// it took and how fast it wrote. Tap it for the details.
class _AnsweredBy extends StatefulWidget {
  const _AnsweredBy({required this.by, required this.stats});

  final String by;
  final AiStats? stats;

  @override
  State<_AnsweredBy> createState() => _AnsweredByState();
}

class _AnsweredByState extends State<_AnsweredBy> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.labelSmall?.copyWith(color: muted);
    final stats = widget.stats;
    if (stats == null) {
      return Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 2),
        child: Text(widget.by, style: style),
      );
    }
    final speed = stats.outputPerSecond;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      [
                        widget.by,
                        formatMs(stats.ms),
                        if (speed != null) '${_perSecond(speed)} tok/s',
                      ].join(' · '),
                      style: style,
                    ),
                  ),
                  Icon(
                    _open ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: muted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              children: [
                for (final (label, value) in aiStatsDetails(stats))
                  TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 12, bottom: 2),
                        child: Text(label, style: style),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(value, style: style),
                      ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The rows shown under an answer's line; what isn't known is left out.
List<(String, String)> aiStatsDetails(AiStats stats) {
  String part(int? tokens, int? ms, double? speed) => [
    if (tokens != null) '$tokens tokens',
    if (ms != null) formatMs(ms),
    if (speed != null) '${_perSecond(speed)} tok/s',
  ].join(' · ');
  final read = part(stats.promptTokens, stats.promptMs, stats.promptPerSecond);
  final wrote = part(stats.outputTokens, stats.outputMs, stats.outputPerSecond);
  return [
    ('Total', formatMs(stats.ms)),
    // Less is ordinary overhead.
    if (stats.waitMs case final wait? when wait >= 1000)
      ('Loading', formatMs(wait)),
    if (read.isNotEmpty) ('Reading', read),
    if (stats.cachedTokens case final cached? when cached > 0)
      ('Remembered', '$cached tokens'),
    if (wrote.isNotEmpty) ('Writing', wrote),
    if (stats.thinkingPercent case final share?)
      ('Thinking', 'about $share% of the writing'),
    if (stats.contextShare != null)
      ('Context', contextText(stats.usedTokens!, stats.contextTokens!)),
    // Without the publisher: "unsloth/gemma-4" → "gemma-4".
    if (stats.model case final model?) ('Model', model.split('/').last),
  ];
}

String formatMs(int ms) {
  if (ms < 59950) return '${(ms / 1000).toStringAsFixed(1)} s';
  final seconds = (ms / 1000).round();
  return '${seconds ~/ 60} min ${seconds % 60} s';
}

String _perSecond(double speed) => speed.toStringAsFixed(speed < 10 ? 1 : 0);
