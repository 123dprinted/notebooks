// The document viewer: a floating card beside the pages that shows a PDF
// attached to the notebook (e.g. a review from Canvas), so you can read the
// questions while writing your answers. Pinching zooms the document; drag
// the card's corner to make it bigger. It reports the page in view, which a
// chat can send to the AI instead of the whole PDF.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'documents.dart';
import 'floating_card.dart';
import 'models.dart';

/// Where a document was being read: [top] in pages from the start (2.5 is
/// halfway down page 3), [left] as a share of the page's width, and the
/// zoom.
typedef DocView = ({double top, double left, double scale});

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
    required this.page,
    required this.onPage,
    this.view,
    this.onView,
    this.attaching = false,
  });

  /// Where [current] was last read, to show it the same way; and when that
  /// changes.
  final DocView? view;
  final void Function(DocRef doc, DocView view)? onView;

  /// The page of [current] in view (from 0), and when it changes.
  final int page;
  final void Function(DocRef doc, int page) onPage;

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
      // Pinching zooms the document instead.
      pinchResize: false,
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
                      startPage: page,
                      startView: view,
                      onPage: (i) => onPage(doc, i),
                      onView: (v) => onView?.call(doc, v),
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
              : 'Page ${page + 1} of ${doc.pages}'
                    '${docs.length > 1 ? ' · document ${docs.indexOf(doc) + 1} of ${docs.length}' : ''}',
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

/// The document's pages, one under the other. Pinch to zoom (up to 5×),
/// drag to move around, double-tap to zoom in or back out.
class _PdfPages extends StatefulWidget {
  const _PdfPages({
    super.key,
    required this.file,
    required this.startPage,
    required this.onPage,
    this.startView,
    this.onView,
  });

  /// Exactly where to show, if known (else the top of [startPage]).
  final DocView? startView;
  final ValueChanged<DocView>? onView;

  final Future<PdfFile?> file;

  /// The page to show first (from 0).
  final int startPage;

  /// The page in the middle of the view changed.
  final ValueChanged<int> onPage;

  @override
  State<_PdfPages> createState() => _PdfPagesState();
}

class _PdfPagesState extends State<_PdfPages> {
  static const _pad = 8.0;
  static const _maxScale = 5.0;

  final _transform = TransformationController();
  PdfFile? _pdf;
  double _aspect = kPageWidth / kPageHeight;
  bool _loaded = false;
  Object? _error;
  Size _viewport = Size.zero;
  bool _placed = false;
  int _reported = -1;
  Offset _doubleTapAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_track);
    _open();
  }

  Future<void> _open() async {
    try {
      final pdf = await widget.file;
      if (pdf != null && pdf.pageCount > 0) {
        final size = await pdf.pageSize(0);
        if (size.width > 0 && size.height > 0) {
          _aspect = size.width / size.height;
        }
      }
      if (mounted) {
        setState(() {
          _pdf = pdf;
          _loaded = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  double get _pageWidth => math.max(1.0, _viewport.width - 2 * _pad);
  double get _extent => _pageWidth / _aspect + _pad;
  double get _contentHeight =>
      _pad + (_pdf?.pageCount ?? 0) * _extent + 2 * _pad;
  double get _scale => _transform.value.getMaxScaleOnAxis();

  /// Tells which page is in the middle of the view.
  void _track() {
    final pdf = _pdf;
    if (pdf == null || _viewport == Size.zero) return;
    final scale = _scale;
    final top = -_transform.value.getTranslation().y / scale;
    final middle = top + _viewport.height / 2 / scale;
    final page = ((middle - _pad) / _extent).floor().clamp(
      0,
      pdf.pageCount - 1,
    );
    if (page != _reported) {
      _reported = page;
      widget.onPage(page);
    }
    if (_placed) {
      widget.onView?.call((
        top: (top - _pad) / _extent,
        left: -_transform.value.getTranslation().x / scale / _viewport.width,
        scale: scale,
      ));
    }
  }

  /// Keeps the content filling the view.
  Matrix4 _clamped(double scale, double dx, double dy) {
    final minX = math.min(0.0, _viewport.width - _viewport.width * scale);
    final minY = math.min(0.0, _viewport.height - _contentHeight * scale);
    return Matrix4.identity()
      ..translateByDouble(dx.clamp(minX, 0.0), dy.clamp(minY, 0.0), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _panBy(Offset delta) {
    final t = _transform.value.getTranslation();
    _transform.value = _clamped(_scale, t.x + delta.dx, t.y + delta.dy);
  }

  /// A mouse wheel scrolls (the viewer would zoom); with Ctrl it zooms.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        HardwareKeyboard.instance.isControlPressed) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (e) => _panBy(-(e as PointerScrollEvent).scrollDelta),
    );
  }

  /// Double tap: zoom in at that spot, or back out to the full width.
  void _doubleTap() {
    final scale = _scale;
    final t = _transform.value.getTranslation();
    if (scale > 1.05) {
      // Back to 1×, keeping the same part of the document in view.
      final top = -t.y / scale;
      _transform.value = _clamped(1, 0, -top);
      return;
    }
    const zoom = 2.5;
    final at = _doubleTapAt; // in the content's coordinates
    final onScreen = Offset(t.x + at.dx * scale, t.y + at.dy * scale);
    _transform.value = _clamped(
      zoom,
      onScreen.dx - at.dx * zoom,
      onScreen.dy - at.dy * zoom,
    );
  }

  /// Shows [widget.startPage] once the view's size is known.
  void _place() {
    if (_placed || _pdf == null || _viewport == Size.zero) return;
    _placed = true;
    final view = widget.startView;
    if (view != null) {
      final scale = view.scale.clamp(1.0, _maxScale);
      _transform.value = _clamped(
        scale,
        -view.left * _viewport.width * scale,
        -(_pad + view.top * _extent) * scale,
      );
    } else {
      final page = widget.startPage.clamp(0, _pdf!.pageCount - 1);
      _transform.value = _clamped(1, 0, -(page * _extent));
    }
    _track();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return _Message(
        error is DocumentException ? '$error' : 'This PDF couldn\'t be shown.',
      );
    }
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    final pdf = _pdf;
    if (pdf == null) {
      return const _Message(
        'This PDF isn\'t on this device yet. It will appear once it has '
        'synced from the server.',
      );
    }
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          if (size != _viewport) {
            final first = _viewport == Size.zero;
            _viewport = size;
            if (first) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _place();
              });
            } else {
              // Resized: keep the view inside the content.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                final t = _transform.value.getTranslation();
                _transform.value = _clamped(_scale, t.x, t.y);
              });
            }
          }
          return InteractiveViewer.builder(
            transformationController: _transform,
            minScale: 1,
            maxScale: _maxScale,
            boundaryMargin: EdgeInsets.zero,
            builder: (context, viewport) {
              final scale = _scale;
              final top = viewport.point0.y < viewport.point2.y
                  ? viewport.point0.y
                  : viewport.point2.y;
              final bottom = math.max(viewport.point0.y, viewport.point2.y);
              final first = ((top - _pad) / _extent).floor().clamp(
                0,
                pdf.pageCount - 1,
              );
              final last = ((bottom - _pad) / _extent).ceil().clamp(
                0,
                pdf.pageCount - 1,
              );
              final pixels = (_pageWidth * scale * ratio).round();
              return Listener(
                onPointerSignal: _wheel,
                child: GestureDetector(
                  onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
                  onDoubleTap: _doubleTap,
                  child: SizedBox(
                    width: size.width,
                    height: _contentHeight,
                    child: Stack(
                      children: [
                        for (var i = first; i <= last; i++)
                          Positioned(
                            key: ValueKey(i),
                            left: _pad,
                            top: _pad + i * _extent,
                            width: _pageWidth,
                            height: _extent - _pad,
                            child: _PdfPage(pdf: pdf, index: i, pixels: pixels),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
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

/// One page, drawn [pixels] wide. It is drawn in steps of [_step] pixels,
/// so zooming doesn't redraw it on every move; in between it is scaled.
class _PdfPage extends StatefulWidget {
  const _PdfPage({
    required this.pdf,
    required this.index,
    required this.pixels,
  });

  final PdfFile pdf;
  final int index;
  final int pixels;

  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  static const _step = 384;

  /// Safari refuses canvases much over 16 million pixels.
  static const _maxPixels = 2560;

  ui.Image? _image;
  int _drawnAt = 0;
  int _wanted = 0;
  bool _drawing = false;
  bool _failed = false;
  bool _disposed = false;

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
    final pixels = math.min(_maxPixels, (widget.pixels / _step).ceil() * _step);
    if (pixels != _wanted && !_failed) {
      _wanted = pixels;
      scheduleMicrotask(_draw);
    }
    final image = _image;
    return DecoratedBox(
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
          ? RawImage(image: image, fit: BoxFit.contain)
          : _failed
          ? const Center(child: Icon(Icons.broken_image_outlined))
          : null,
    );
  }
}
