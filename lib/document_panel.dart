// The document viewer: a floating card beside the pages that shows a PDF
// attached to the notebook (e.g. a review from Canvas), so you can read the
// questions while writing your answers. Pinch it or drag its corner to make
// it bigger; the pages grow with it.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'documents.dart';
import 'floating_card.dart';
import 'models.dart';

class DocumentCard extends StatelessWidget {
  const DocumentCard({
    super.key,
    required this.docs,
    required this.current,
    required this.openFile,
    required this.size,
    required this.onResize,
    required this.onResizeBy,
    required this.onDrag,
    required this.onClose,
    required this.onShow,
    required this.onAttach,
    required this.onRemove,
    required this.onRename,
    required this.chatPage,
    required this.inChat,
    required this.onToggleChat,
    this.attaching = false,
  });

  /// The notebook's documents, and the one shown (null if there are none).
  final List<DocRef> docs;
  final DocRef? current;

  /// Opens a document's file; null while it isn't on this device yet.
  final Future<PdfFile?> Function(DocRef doc) openFile;

  final Size size;
  final ValueChanged<Size> onResize;
  final ValueChanged<Offset> onResizeBy;
  final ValueChanged<Offset> onDrag;
  final VoidCallback onClose;
  final ValueChanged<DocRef> onShow;
  final VoidCallback onAttach;
  final ValueChanged<DocRef> onRemove;
  final ValueChanged<DocRef> onRename;

  /// The number of the page whose AI chat the menu turns the document on
  /// or off for (the page in view), and whether it is on there.
  final int chatPage;
  final bool Function(DocRef doc) inChat;
  final ValueChanged<DocRef> onToggleChat;

  /// A picked file is being read.
  final bool attaching;

  @override
  Widget build(BuildContext context) {
    return FloatingFrame(
      size: size,
      onResize: onResize,
      onResizeBy: onResizeBy,
      builder: (context, pinching) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final doc = current;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header: drag it to move the card.
            GestureDetector(
              onPanUpdate: (d) {
                if (!pinching) onDrag(d.delta);
              },
              child: Container(
                color: scheme.surfaceContainerHigh,
                padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    Icon(Icons.description_outlined, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(child: _title(context, doc)),
                    if (attaching)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                      ),
                    _menu(context, doc),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: onClose,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: doc == null
                  ? _Empty(onAttach: attaching ? null : onAttach)
                  : _PdfPages(
                      key: ValueKey(doc.id),
                      file: openFile(doc),
                      pages: doc.pages,
                      pinching: pinching,
                    ),
            ),
          ],
        );
      },
    );
  }

  /// The document's name; with more than one, tapping it switches.
  Widget _title(BuildContext context, DocRef? doc) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          doc == null ? 'Documents' : documentTitle(doc.name),
          style: theme.textTheme.titleMedium,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          doc == null
              ? 'None attached yet'
              : '${doc.pages} page${doc.pages == 1 ? '' : 's'}'
                    '${docs.length > 1 ? ' · ${docs.indexOf(doc) + 1} of ${docs.length}' : ''}',
          style: theme.textTheme.labelSmall?.copyWith(color: muted),
        ),
      ],
    );
    if (docs.length < 2) return text;
    return PopupMenuButton<DocRef>(
      tooltip: 'Show another document',
      onSelected: onShow,
      itemBuilder: (context) => [
        for (final d in docs)
          CheckedPopupMenuItem(
            value: d,
            checked: d.id == doc?.id,
            child: Text(documentTitle(d.name)),
          ),
      ],
      child: Row(
        children: [
          Flexible(child: text),
          Icon(Icons.arrow_drop_down, color: muted),
        ],
      ),
    );
  }

  Widget _menu(BuildContext context, DocRef? doc) {
    return PopupMenuButton<String>(
      tooltip: 'More',
      icon: const Icon(Icons.more_vert),
      onSelected: (choice) {
        switch (choice) {
          case 'attach':
            onAttach();
          case 'chat' when doc != null:
            onToggleChat(doc);
          case 'rename' when doc != null:
            onRename(doc);
          case 'remove' when doc != null:
            onRemove(doc);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'attach',
          enabled: !attaching,
          child: const ListTile(
            leading: Icon(Icons.attach_file),
            title: Text('Attach a PDF…'),
          ),
        ),
        if (doc != null) ...[
          CheckedPopupMenuItem(
            value: 'chat',
            checked: inChat(doc),
            child: Text('Send with page $chatPage\'s AI chat'),
          ),
          const PopupMenuItem(
            value: 'rename',
            child: ListTile(
              leading: Icon(Icons.edit_outlined),
              title: Text('Rename'),
            ),
          ),
          const PopupMenuItem(
            value: 'remove',
            child: ListTile(
              leading: Icon(Icons.delete_outline),
              title: Text('Remove from notebook'),
            ),
          ),
        ],
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onAttach});

  final VoidCallback? onAttach;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Attach a PDF, such as a review or worksheet downloaded from '
          'Canvas, to keep it open beside your pages. Claude can read it '
          'too: tick it in a page\'s AI chat and ask "Grade my work" about '
          'your answers.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: FilledButton.icon(
            onPressed: onAttach,
            icon: const Icon(Icons.attach_file),
            label: const Text('Attach a PDF'),
          ),
        ),
      ],
    );
  }
}

/// The document's pages, one under the other, as wide as the card.
class _PdfPages extends StatelessWidget {
  const _PdfPages({
    super.key,
    required this.file,
    required this.pages,
    required this.pinching,
  });

  final Future<PdfFile?> file;
  final int pages;
  final bool pinching;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder(
      future: file,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _Message(
            snapshot.error is DocumentException
                ? '${snapshot.error}'
                : 'This PDF couldn\'t be shown.',
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final pdf = snapshot.data;
        if (pdf == null) {
          return const _Message(
            'This PDF isn\'t on this device yet. It will appear once it has '
            'synced from the server.',
          );
        }
        return Container(
          color: theme.colorScheme.surfaceContainerHighest,
          child: LayoutBuilder(
            builder: (context, constraints) => ListView.builder(
              physics: pinching ? const NeverScrollableScrollPhysics() : null,
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
              itemCount: pdf.pageCount,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _PdfPage(
                  pdf: pdf,
                  index: i,
                  width: math.max(1.0, constraints.maxWidth - 16),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

/// One page. It is drawn in steps of [_step] pixels, so resizing the card
/// doesn't redraw it on every move; in between it is scaled.
class _PdfPage extends StatefulWidget {
  const _PdfPage({required this.pdf, required this.index, required this.width});

  final PdfFile pdf;
  final int index;
  final double width;

  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  static const _step = 256;
  static const _maxPixels = 2560;

  ui.Size? _pageSize;
  ui.Image? _image;
  int _drawnAt = 0;
  int _wanted = 0;
  bool _drawing = false;
  bool _failed = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    widget.pdf.pageSize(widget.index).then((size) {
      if (!_disposed) setState(() => _pageSize = size);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _disposed = true;
    _image?.dispose();
    super.dispose();
  }

  Future<void> _draw() async {
    if (_drawing) return;
    _drawing = true;
    try {
      while (_wanted != _drawnAt && !_disposed) {
        final pixels = _wanted;
        final image = await widget.pdf.render(widget.index, pixels);
        if (_disposed) {
          image.dispose();
          return;
        }
        setState(() {
          _image?.dispose();
          _image = image;
          _drawnAt = pixels;
        });
      }
    } catch (_) {
      if (!_disposed) setState(() => _failed = true);
    } finally {
      _drawing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final pixels = math.min(
      _maxPixels,
      ((widget.width * ratio) / _step).ceil() * _step,
    );
    if (pixels != _wanted && !_failed) {
      _wanted = pixels;
      scheduleMicrotask(_draw);
    }
    final size = _pageSize;
    final aspect = size == null || size.height <= 0
        ? kPageWidth / kPageHeight
        : size.width / size.height;
    final image = _image;
    return AspectRatio(
      aspectRatio: aspect,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: image != null
            ? RawImage(image: image, fit: BoxFit.fill)
            : _failed
            ? const Center(child: Icon(Icons.broken_image_outlined))
            : null,
      ),
    );
  }
}
