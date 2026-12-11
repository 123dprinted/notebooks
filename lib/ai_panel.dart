import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ai.dart';

/// Opens the Ask AI panel for an image of the selected area.
Future<void> showAiPanel(
  BuildContext context, {
  required AiImage image,
  required AiHelper ai,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _AiPanel(image: image, ai: ai),
  );
}

class _AiPanel extends StatefulWidget {
  const _AiPanel({required this.image, required this.ai});

  final AiImage image;
  final AiHelper ai;

  @override
  State<_AiPanel> createState() => _AiPanelState();
}

class _AiPanelState extends State<_AiPanel> {
  final _turns = <AiTurn>[];
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    final prompt = text.trim();
    if (prompt.isEmpty || _busy) return;
    final history = List<AiTurn>.of(_turns);
    setState(() {
      _turns.add(AiTurn.user(prompt));
      _busy = true;
      _error = null;
      _input.clear();
    });
    _scrollToEnd();
    try {
      final answer = await widget.ai.ask(
        AiRequest(image: widget.image, history: history, prompt: prompt),
      );
      if (!mounted) return;
      setState(() => _turns.add(AiTurn.assistant(answer)));
    } catch (e) {
      if (!mounted) return;
      // Take the question back, so it can be sent again.
      setState(() {
        _turns.removeLast();
        _input.text = prompt;
        _error = e is AiException
            ? e.message
            : 'Something went wrong. Try again in a moment.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    _scrollToEnd();
  }

  void _scrollToEnd() {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        // A fixed width (on screens wide enough), so the panel doesn't
        // change size as the conversation grows.
        constraints: const BoxConstraints(
          minWidth: 620,
          maxWidth: 620,
          maxHeight: 760,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome, color: scheme.primary),
                  const SizedBox(width: 10),
                  Text(
                    'Ask ${widget.ai.name}',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(width: 10),
                  if (!widget.ai.isConnected)
                    Chip(
                      label: const Text('Not connected yet'),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: scheme.outline),
                    ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                controller: _scroll,
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                children: [
                  _Selection(image: widget.image),
                  for (final turn in _turns) _Message(turn: turn),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(error, style: TextStyle(color: scheme.error)),
                    ),
                ],
              ),
            ),
            if (_turns.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final prompt in aiQuickPrompts)
                      ActionChip(
                        label: Text(prompt),
                        side: BorderSide(color: scheme.outline),
                        onPressed: _busy ? null : () => _send(prompt),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 16),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      enabled: !_busy,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _send,
                      decoration: InputDecoration(
                        hintText: _turns.isEmpty
                            ? 'Ask about your selection…'
                            : 'Ask a follow-up…',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Send',
                    onPressed: _busy ? null : () => _send(_input.text),
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The selected area, as it will be sent.
class _Selection extends StatelessWidget {
  const _Selection({required this.image});

  final AiImage image;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxHeight: 220),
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
            semanticLabel: 'Your selection',
          ),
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
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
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
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: SelectableText(
                      turn.text,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: mine
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface,
                      ),
                    ),
                  ),
                ),
                if (!mine)
                  IconButton(
                    tooltip: 'Copy',
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: turn.text));
                      ScaffoldMessenger.maybeOf(
                        context,
                      )?.showSnackBar(const SnackBar(content: Text('Copied')));
                    },
                    icon: const Icon(Icons.copy),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
