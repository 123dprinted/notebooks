import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'ai.dart';
import 'ai_panel.dart';
import 'app_theme.dart';
import 'document_panel.dart';
import 'documents.dart';
import 'editing.dart';
import 'models.dart';
import 'page_canvas.dart';
import 'painting.dart';
import 'radial_menu.dart';
import 'storage.dart';

/// The starting "Recent" colors, before you've picked any of your own.
const defaultColors = <int>[
  0xFF1E1E1E, // black
  0xFF1F5FBF, // blue
  0xFFD22F2F, // red
  0xFF2E8B57, // green
];

/// How many recent colors the picker remembers.
const _historySize = 10;

const double minPenWidth = 1;
const double maxPenWidth = 12;

/// Eraser radius in page units at 100% zoom. It keeps the same size on
/// screen at any zoom, so zooming in erases more finely.
const double minEraserSize = 4;
const double maxEraserSize = 60;

/// Zoom 1 fits the page to the window width (at most 1000 px wide).
const double minZoom = 0.5;
const double maxZoom = 3.0;
const _zoomSteps = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0];

// Pages sit side by side in a horizontal strip. These sizes are fixed so a
// zoom can keep the spot under your fingers in place without waiting for
// layout.
const double _edgePad = 16; // above and below the pages
const double _sideGap = 16; // left and right of each page
const double _labelHeight = 48; // the "Page 1 of 3" row under a page

/// A swipe faster than this (logical px/s) flips to the next page. Slower
/// drags just move the view and leave it where you let go. Set well above a
/// pan's usual lift-off speed, so ending a pan doesn't flip.
const double _flipVelocity = 700;
const double _pinchSlop = 16; // finger travel before a pinch takes effect

/// What the tool menu shows: the ring of everyday tools, the ring of
/// extras, or the color or size panel.
enum _MenuView { tools, extras, color, size }

class NotebookScreen extends StatefulWidget {
  const NotebookScreen({
    super.key,
    required this.store,
    required this.notebook,
    this.ai = const PlaceholderAiHelper(),
    this.documents,
    this.syncNow,
  });

  final NoteStore store;
  final Notebook notebook;
  final AiHelper ai;

  /// Picks and shows PDFs; null where there is no browser (tests).
  final DocumentTools? documents;

  /// Syncs right away (to get an attached document to the server before
  /// Claude is asked about it); null without a sync server.
  final Future<void> Function()? syncNow;

  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends State<NotebookScreen>
    with WidgetsBindingObserver {
  late final List<PageModel> _pages;
  final _history = History();
  StreamSubscription<String>? _remoteSub;

  /// Set when another device deleted this notebook: nothing more is saved.
  bool _deletedElsewhere = false;
  final _penDown = ValueNotifier<bool>(false);
  final _pinching = ValueNotifier<bool>(false);
  // They start with the first page in view (see [_pageOffset]), or where
  // this notebook was last left ([_view]); the viewport size is known by
  // the time they attach.
  late final _hScroll = _StartOffsetController(_startX)
    ..addListener(_viewMoved);
  late final _vScroll = _StartOffsetController(_startY)
    ..addListener(_viewMoved);
  final _touches = <int, Offset>{};
  final _pens = <int>{};
  _Pinch? _pinch;
  Size _viewport = Size.zero;
  late double _zoom;
  final _dirtyPages = <String>{};
  bool _notebookDirty = false;
  Timer? _saveTimer;

  Tool _tool = Tool.pen;

  /// The pen moves the page around instead of drawing. A double tap with
  /// the pen turns it on and off.
  bool _panning = false;

  /// The area picked with the select tool, to ask AI about.
  ({PageModel model, Rect rect})? _selection;
  bool _capturing = false;

  /// The strokes picked with the lasso, to move them.
  ({PageModel model, Set<Stroke> strokes})? _lasso;

  /// The tool to go back to after asking about a selection.
  Tool _drawTool = Tool.pen;

  /// Each page's Ask AI conversation, made when first needed.
  final _chats = <String, AiChat>{};

  /// The page whose conversation the AI card shows; null when it is closed.
  String? _chatPageId;
  bool _chatMinimized = false;

  /// The card's top-left corner and size; null until it is first shown.
  Offset? _chatPos;
  Size? _chatSize;

  /// Whether the document viewer is open, and which document it shows.
  bool _docsOpen = false;
  String? _docId;
  bool _attaching = false;

  /// The page in view (from 0) of each document the viewer has shown.
  final _docPage = <String, int>{};

  /// Exactly where each document was being read, and how zoomed.
  final _docView = <String, DocView>{};

  /// The spot in the middle of the window, independent of zoom and window
  /// size: x in page widths (with their gaps) from the first page, y as a
  /// share of the paper's height. Kept up to date while scrolling, so it can
  /// still be saved once the scroll views are gone.
  ({double x, double y})? _view;

  /// The cards' layout as last saved (see [_layoutJson]).
  String? _savedLayout;
  Timer? _layoutTimer;

  /// The viewer's top-left corner and size; null until it is first shown.
  Offset? _docPos;
  Size? _docSize;

  /// Opened documents, by id; a null result means the file isn't on this
  /// device yet (tried again when a sync brings it).
  final _pdfFiles = <String, Future<PdfFile?>>{};

  /// The tool menu's center (in the body's coordinates); null when closed.
  Offset? _menuAt;
  _MenuView _menuView = _MenuView.tools;

  /// True while the pen that opened the menu is still down: lifting it on a
  /// button picks that button.
  bool _menuTracking = false;

  /// Where the pen was when the menu opened, and whether it has moved off
  /// that spot since (only then does sliding pick anything).
  Offset _menuStart = Offset.zero;
  bool _menuMoved = false;
  int? _menuHover;
  final _bodyKey = GlobalKey();
  late final _penHold = PenHold(
    start: (at) => _openMenu(_local(at), tracking: true),
    move: _menuTrack,
    end: _menuRelease,
  );
  late int _color;
  late List<int> _colorHistory;
  late double _width;
  late double _eraserSize;
  late bool _fingerDraws;

  NoteStore get _store => widget.store;
  Notebook get _notebook => widget.notebook;

  @override
  void initState() {
    super.initState();
    _pages = [
      for (final id in _notebook.pageIds) PageModel(_store.loadPage(id)),
    ];
    _color = _store.setting<int>('penColor', defaultColors.first);
    final saved = _store.setting<String>('colorHistory', '');
    _colorHistory = saved.isEmpty
        ? [...defaultColors]
        : [for (final part in saved.split(',')) ?int.tryParse(part)];
    _width = _store
        .setting<double>('penWidth', 3.5)
        .clamp(minPenWidth, maxPenWidth);
    _eraserSize = _store
        .setting<double>('eraserSize', 14)
        .clamp(minEraserSize, maxEraserSize);
    _fingerDraws = _store.setting<bool>('fingerDraws', false);
    _zoom = _store.setting<double>('zoom', 1.0).clamp(minZoom, maxZoom);
    WidgetsBinding.instance.addObserver(this);
    if (!_store.setting<bool>('holdHintShown', false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _store.setSetting('holdHintShown', true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 6),
            content: Text(
              'Tip: hold the pen still on the page to open the tools.',
            ),
          ),
        );
      });
    }
    _remoteSub = _store.remoteChanges.listen(_onRemoteChange);
    _restoreLayout();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _remoteSub?.cancel();
    _save();
    _saveLayout();
    _penDown.dispose();
    _pinching.dispose();
    _hScroll.dispose();
    _vScroll.dispose();
    for (final p in _pages) {
      p.dispose();
    }
    for (final chat in _chats.values) {
      chat.dispose();
    }
    for (final file in _pdfFiles.values) {
      file.then((pdf) => pdf?.dispose(), onError: (_) {});
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Save right away when the app is hidden: iPadOS may close it.
    if (state != AppLifecycleState.resumed) {
      _save();
      _saveLayout();
    }
  }

  // ---- Layout (per notebook, on this device) ----

  /// The zoom and the part of the pages in view, where the document viewer
  /// and AI card are, what they show, and where each document was being
  /// read. Kept per device, as screens differ.
  String get _layoutKey => 'layout/${_notebook.id}';

  String _layoutJson() {
    List<double>? pair(double? a, double? b) =>
        a == null || b == null ? null : [_round(a), _round(b)];
    final view = _currentView();
    return jsonEncode({
      'zoom': _round(_zoom, 1000),
      'view': ?(view == null
          ? null
          : [_round(view.x, 1000), _round(view.y, 1000)]),
      'docs': _docsOpen,
      'doc': ?_docId,
      'docPos': ?pair(_docPos?.dx, _docPos?.dy),
      'docSize': ?pair(_docSize?.width, _docSize?.height),
      'pages': _docPage,
      'views': {
        for (final MapEntry(:key, value: v) in _docView.entries)
          key: [_round(v.top, 1000), _round(v.left, 1000), _round(v.scale)],
      },
      'chat': ?_chatPageId,
      'chatMin': _chatMinimized,
      'chatPos': ?pair(_chatPos?.dx, _chatPos?.dy),
      'chatSize': ?pair(_chatSize?.width, _chatSize?.height),
    });
  }

  static double _round(double v, [int by = 10]) => (v * by).round() / by;

  void _restoreLayout() {
    final text = _store.setting<String?>(_layoutKey, null);
    if (text == null) return;
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      Offset? offset(Object? v) => v is List && v.length == 2
          ? Offset((v[0] as num).toDouble(), (v[1] as num).toDouble())
          : null;
      Size? size(Object? v) => switch (offset(v)) {
        final o? => Size(o.dx, o.dy),
        null => null,
      };
      if (json['zoom'] case final num zoom) {
        _zoom = zoom.toDouble().clamp(minZoom, maxZoom);
      }
      if (json['view'] case [final num x, final num y]) {
        _view = (x: x.toDouble(), y: y.toDouble());
      }
      final docs = {for (final d in _notebook.docs) d.id};
      _docsOpen = json['docs'] == true;
      final doc = json['doc'];
      if (doc is String && docs.contains(doc)) _docId = doc;
      _docPos = offset(json['docPos']);
      _docSize = size(json['docSize']);
      for (final MapEntry(:key, :value)
          in (json['pages'] as Map? ?? {}).entries) {
        if (docs.contains(key) && value is num) {
          _docPage['$key'] = value.toInt();
        }
      }
      for (final MapEntry(:key, :value)
          in (json['views'] as Map? ?? {}).entries) {
        if (docs.contains(key) && value is List && value.length == 3) {
          final [top, left, scale] = [
            for (final n in value) (n as num).toDouble(),
          ];
          _docView['$key'] = (top: top, left: left, scale: scale);
        }
      }
      final chat = json['chat'];
      if (chat is String && _pages.any((m) => m.page.id == chat)) {
        _chatPageId = chat;
      }
      _chatMinimized = json['chatMin'] == true;
      _chatPos = offset(json['chatPos']);
      _chatSize = size(json['chatSize']);
    } catch (_) {
      // An unreadable layout: start with the default one.
    }
    _savedLayout = text;
  }

  /// Saves the layout once it has stayed the same for a moment.
  void _layoutChanged() {
    if (_layoutJson() == _savedLayout) return;
    _layoutTimer?.cancel();
    _layoutTimer = Timer(const Duration(seconds: 1), _saveLayout);
  }

  /// Updates [_view] from the scroll views, if they are there.
  ({double x, double y})? _currentView() {
    if (_hScroll.hasClients && _vScroll.hasClients && _viewport != Size.zero) {
      final w = _pageWidth(_zoom);
      _view = (
        x:
            (_hScroll.offset + _viewport.width / 2 - _endPad(w)) /
            _itemExtent(w),
        y:
            (_vScroll.offset + _viewport.height / 2 - _pageTop) /
            _paperHeight(w),
      );
    }
    return _view;
  }

  /// The strip scrolled: save where it is once it rests (checking costs
  /// too much to do on every move).
  void _viewMoved() {
    _currentView();
    _layoutTimer?.cancel();
    _layoutTimer = Timer(const Duration(seconds: 1), _saveLayout);
  }

  /// The scroll offsets that bring back [_view], else the first page.
  double _startX() {
    final view = _view;
    if (view == null || _viewport == Size.zero) return _pageOffset(0);
    final w = _pageWidth(_zoom);
    return (_endPad(w) + view.x * _itemExtent(w) - _viewport.width / 2)
        .clamp(0.0, math.max(0.0, _stripWidth(w) - _viewport.width))
        .toDouble();
  }

  double _startY() {
    final view = _view;
    if (view == null || _viewport == Size.zero) return _slackY;
    final w = _pageWidth(_zoom);
    return (_pageTop + view.y * _paperHeight(w) - _viewport.height / 2)
        .clamp(0.0, math.max(0.0, _stripHeight(w) - _viewport.height))
        .toDouble();
  }

  void _saveLayout() {
    _layoutTimer?.cancel();
    if (_deletedElsewhere) return;
    final json = _layoutJson();
    if (json == _savedLayout) return;
    _savedLayout = json;
    _store.setSetting(_layoutKey, json);
  }

  // ---- Saving ----

  void _markDirty(PageModel model) {
    _dirtyPages.add(model.page.id);
    _notebookDirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _save);
  }

  void _save() {
    if (_deletedElsewhere) return;
    _saveTimer?.cancel();
    for (final model in _pages) {
      if (_dirtyPages.contains(model.page.id)) _store.savePage(model.page);
    }
    _dirtyPages.clear();
    if (_notebookDirty) {
      _notebookDirty = false;
      _notebook.updatedAt = DateTime.now().millisecondsSinceEpoch;
      _store.saveNotebook(_notebook);
    }
  }

  // ---- Changes from other devices ----

  /// The sync stored a newer copy of a page or notebook from another device.
  /// Show it, unless this device has unsaved changes of its own there (those
  /// are newer, so they will win when they are sent).
  void _onRemoteChange(String key) {
    if (!mounted) return;
    final id = key.substring(2);
    if (key.startsWith('d/')) {
      // A document's file arrived (or went): open it afresh.
      if (_pdfFiles.remove(id) case final old?) {
        old.then((pdf) => pdf?.dispose(), onError: (_) {});
        setState(() {});
      }
    } else if (key.startsWith('p/')) {
      final model = _modelFor(id);
      if (model == null || _dirtyPages.contains(id) || _penDown.value) return;
      final fresh = _store.loadPage(id);
      model.page.strokes
        ..clear()
        ..addAll(fresh.strokes);
      if (_lasso?.model == model) _lasso = null;
      if (_chats[id]?.busy != true) {
        model.page.chat
          ..clear()
          ..addAll(fresh.chat);
        _chats[id]?.reloaded();
      }
      model.changed();
      setState(_history.clear);
    } else if (id == _notebook.id && !_notebookDirty) {
      final fresh = _store.loadNotebook(id);
      if (fresh == null) {
        _deletedElsewhere = true;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This notebook was deleted on another device.'),
          ),
        );
        Navigator.of(context).maybePop();
        return;
      }
      final old = {for (final m in _pages) m.page.id: m};
      setState(() {
        _notebook
          ..name = fresh.name
          ..color = fresh.color
          ..paper = fresh.paper
          ..updatedAt = fresh.updatedAt
          ..pageIds.clear()
          ..pageIds.addAll(fresh.pageIds)
          ..docs.clear()
          ..docs.addAll(fresh.docs);
        _pages
          ..clear()
          ..addAll([
            for (final pid in fresh.pageIds)
              old.remove(pid) ?? PageModel(_store.loadPage(pid)),
          ]);
        _history.clear();
      });
      // Pages removed elsewhere: their widgets go away in the next frame.
      for (final gone in old.values) {
        _dirtyPages.remove(gone.page.id);
        WidgetsBinding.instance.addPostFrameCallback((_) => gone.dispose());
      }
    }
  }

  // ---- Editing ----

  PageModel? _modelFor(String pageId) {
    for (final m in _pages) {
      if (m.page.id == pageId) return m;
    }
    return null;
  }

  void _onAction(PageModel model, EditAction action) {
    _history.push(action);
    _markDirty(model);
    setState(() {});
  }

  void _undo() {
    // Skip changes on pages that have since been deleted.
    while (_history.canUndo) {
      final action = _history.undo()!;
      final model = _modelFor(action.pageId);
      if (model == null) continue;
      action.revert(model.page);
      _lasso = null;
      model.changed();
      _markDirty(model);
      break;
    }
    setState(() {});
  }

  void _redo() {
    while (_history.canRedo) {
      final action = _history.redo()!;
      final model = _modelFor(action.pageId);
      if (model == null) continue;
      action.apply(model.page);
      _lasso = null;
      model.changed();
      _markDirty(model);
      break;
    }
    setState(() {});
  }

  // ---- Pages ----

  void _insertPage(int index, {bool show = true}) {
    final model = PageModel(NotebookPage(id: newId()));
    setState(() {
      _pages.insert(index, model);
      _notebook.pageIds.insert(index, model.page.id);
    });
    _markDirty(model);
    if (show) _showPage(index);
  }

  /// A new page can follow only a page with writing on it, so the notebook
  /// never fills up with blank pages.
  bool _canAddAfter(int index) => _pages[index].page.strokes.isNotEmpty;

  /// Whether a faded blank page waits after the last page. Swiping onto it
  /// makes it a real page.
  bool get _hasNextBlank => _canAddAfter(_pages.length - 1);

  /// Pages in the strip, counting the blank one.
  int get _stripItems => _pages.length + (_hasNextBlank ? 1 : 0);

  /// Where the strip was when the current finger drag began, so a page
  /// flip moves exactly one page from there and keeps your offset.
  double? _dragStart;

  /// When scrolling stops with the blank page in the middle of the window,
  /// turn it into a real page.
  bool _onStripScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.horizontal) return false;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _dragStart = n.metrics.pixels;
      return false;
    }
    if (n is! ScrollEndNotification) return false;
    if (!_hasNextBlank || _pinching.value) return false;
    final w = _pageWidth(_zoom);
    final blankStart = _endPad(w) + _pages.length * _itemExtent(w);
    final center = n.metrics.pixels + n.metrics.viewportDimension / 2;
    if (center >= blankStart) {
      // Not while the scroll view is still finishing its notification.
      scheduleMicrotask(() {
        if (mounted && _hasNextBlank) {
          _insertPage(_pages.length, show: false);
        }
      });
    }
    return false;
  }

  void _clearPage(PageModel model) {
    if (model.page.strokes.isEmpty) return;
    final removed = clearPage(model.page);
    _lasso = null;
    model.changed();
    _onAction(model, EditAction.erase(model.page.id, removed));
  }

  Future<void> _deletePage(PageModel model, int number) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete page $number?'),
        content: const Text('This can\'t be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _pages.remove(model);
      _notebook.pageIds.remove(model.page.id);
    });
    _dirtyPages.remove(model.page.id);
    await _store.deletePage(model.page.id);
    _notebookDirty = true;
    _save();
    // Its page widget is removed in the next frame; dispose after that.
    WidgetsBinding.instance.addPostFrameCallback((_) => model.dispose());
  }

  // ---- Layout and zoom ----

  double get _baseWidth =>
      math.max(100, math.min(_viewport.width - 2 * _sideGap, kPageWidth));

  double _pageWidth(double zoom) => _baseWidth * zoom;

  double _paperHeight(double pageWidth) => pageWidth * kPageHeight / kPageWidth;

  /// Width of one page with its gaps: the distance from page to page.
  double _itemExtent(double pageWidth) => pageWidth + 2 * _sideGap;

  // Free space around the pages: half a window on every side, so you can
  // push a page anywhere until its edge reaches the middle of the screen and
  // it stays there. (Without it, the ends of the strip are the scroll
  // limits, and a pan there bounces the page back to the center.)

  /// Space before the first page and after the last.
  double _endPad(double pageWidth) => _viewport.width / 2;

  /// Space above and below the pages.
  double get _slackY => _viewport.height / 2;

  /// Top of the paper within the strip.
  double get _pageTop => _slackY + _edgePad;

  double _stripWidth(double pageWidth) =>
      2 * _endPad(pageWidth) + _stripItems * _itemExtent(pageWidth);

  double _stripHeight(double pageWidth) =>
      _pageTop + _paperHeight(pageWidth) + _labelHeight + _slackY;

  /// The strip offset that shows page [index]: centered when it fits the
  /// window, else its left edge at the window's left edge.
  double _pageOffset(int index) {
    if (_viewport == Size.zero) return 0;
    final w = _pageWidth(_zoom), e = _itemExtent(w);
    final start = _endPad(w) + index * e;
    return e <= _viewport.width ? start + (e - _viewport.width) / 2 : start;
  }

  /// Where strip position [x] (at page width [w0]) ends up at width [w1].
  double _mapX(double x, double w0, double w1) {
    final rel = x - _endPad(w0);
    final start1 = _endPad(w1);
    if (rel <= 0) return start1 + rel;
    final e0 = _itemExtent(w0), e1 = _itemExtent(w1);
    final i = (rel / e0).floor();
    final n = _stripItems;
    if (i >= n) {
      return start1 + n * e1 + (rel - n * e0);
    }
    final within = rel - i * e0;
    final double within1;
    if (within <= _sideGap) {
      within1 = within;
    } else if (within <= _sideGap + w0) {
      within1 = _sideGap + (within - _sideGap) * w1 / w0;
    } else {
      within1 = within + w1 - w0;
    }
    return start1 + i * e1 + within1;
  }

  /// Where strip position [y] (at page width [w0]) ends up at width [w1].
  double _mapY(double y, double w0, double w1) {
    final rel = y - _pageTop;
    if (rel <= 0) return y;
    final h0 = _paperHeight(w0), h1 = _paperHeight(w1);
    if (rel <= h0) return _pageTop + rel * w1 / w0;
    return y + h1 - h0;
  }

  /// Stops any fling or snap animation, so it can't overwrite an offset
  /// we set. (A finger that lands just before a pinch may have started a
  /// scroll, which ends in a fling when the pinch locks scrolling.)
  void _stopScrolling() {
    for (final c in [_hScroll, _vScroll]) {
      if (!c.hasClients) continue;
      final p = c.position;
      if (p is ScrollPositionWithSingleContext) p.goIdle();
    }
  }

  /// Sets the zoom so the spot at [from] in the window moves to [to]
  /// (for a button, both are the window's center).
  void _setZoom(double zoom, {Offset? from, Offset? to, bool save = true}) {
    zoom = zoom.clamp(minZoom, maxZoom);
    from ??= _viewport.center(Offset.zero);
    to ??= from;
    if (_hScroll.hasClients && _vScroll.hasClients && _viewport != Size.zero) {
      _stopScrolling();
      final w0 = _pageWidth(_zoom), w1 = _pageWidth(zoom);
      final x = (_mapX(_hScroll.offset + from.dx, w0, w1) - to.dx)
          .clamp(0.0, math.max(0.0, _stripWidth(w1) - _viewport.width))
          .toDouble();
      final y = (_mapY(_vScroll.offset + from.dy, w0, w1) - to.dy)
          .clamp(0.0, math.max(0.0, _stripHeight(w1) - _viewport.height))
          .toDouble();
      if (zoom == _zoom) {
        // Nothing is laid out again, so move the views directly.
        _hScroll.jumpTo(x);
        _vScroll.jumpTo(y);
      } else {
        // The layout for the new zoom uses these offsets in the same frame,
        // so the view doesn't jump.
        _hScroll.position.correctPixels(x);
        _vScroll.position.correctPixels(y);
      }
    }
    if (zoom != _zoom) {
      setState(() => _zoom = zoom);
      if (save) _store.setSetting('zoom', zoom);
    }
  }

  void _zoomStep(int direction) {
    final next = direction > 0
        ? _zoomSteps.firstWhere((z) => z > _zoom + 0.01, orElse: () => maxZoom)
        : _zoomSteps.lastWhere((z) => z < _zoom - 0.01, orElse: () => minZoom);
    _setZoom(next);
  }

  /// Where a quick swipe from [pixels] at [velocity] should land, or null
  /// to just let the strip coast. A flip turns to the next page from the one
  /// in the middle when the drag began, and centers it (even if you had
  /// pushed the last one off center). No flips when zoomed in past the window width (you
  /// pan across a big page instead), nor past the first or last page.
  double? _flipTarget(double pixels, double velocity) {
    if (_viewport == Size.zero || velocity.abs() < _flipVelocity) return null;
    final w = _pageWidth(_zoom), e = _itemExtent(w);
    if (e > _viewport.width + 0.5) return null;
    final start = _dragStart ?? pixels;
    final dir = velocity > 0 ? 1 : -1;
    // The page under the middle of the window when the drag began.
    final current = ((start + _viewport.width / 2 - _endPad(w)) / e)
        .floor()
        .clamp(0, _stripItems - 1);
    // The next page, or further if the drag already went past where that
    // one sits centered.
    var target = current + dir;
    while (target >= 0 &&
        target < _stripItems &&
        (_pageOffset(target) - pixels) * dir < 0) {
      target += dir;
    }
    if (target < 0 || target >= _stripItems) return null;
    return _pageOffset(target);
  }

  /// Scrolls the strip so page [index] is in view.
  void _showPage(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_hScroll.hasClients) return;
      final pos = _hScroll.position;
      final target = _pageOffset(index)
          .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      _hScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  // Pinch zoom. A raw Listener sees every pointer, even ones the scroll
  // views or pages are using, so it can watch for a second finger.

  void _pointerDown(PointerDownEvent e) {
    switch (e.kind) {
      case PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus:
        // Writing wins: a resting palm must not zoom. There is only one
        // pencil, so forget any earlier pencil whose lift we never got.
        _pens
          ..clear()
          ..add(e.pointer);
        _endPinch(commit: false);
      case PointerDeviceKind.touch:
        _touches[e.pointer] = e.localPosition;
        if (_touches.length == 2 && _pens.isEmpty && _pinch == null) {
          final ids = _touches.keys.toList();
          _pinch = _Pinch(ids[0], ids[1], _touches[ids[0]]!, _touches[ids[1]]!);
          // Stops scrolling and finger drawing while two fingers are down.
          _pinching.value = true;
          // Locking scrolling ends any finger scroll in a fling on the next
          // frame; stop it so the view holds still under the pinch.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_pinch != null) _stopScrolling();
          });
        }
      default:
    }
  }

  void _pointerMove(PointerMoveEvent e) {
    if (!_touches.containsKey(e.pointer)) return;
    _touches[e.pointer] = e.localPosition;
    final pinch = _pinch;
    if (pinch == null || !pinch.uses(e.pointer)) return;
    final a = _touches[pinch.a]!, b = _touches[pinch.b]!;
    final focal = (a + b) / 2;
    final span = math.max((a - b).distance, 1.0);
    if (!pinch.active) {
      if ((span - pinch.startSpan).abs() < _pinchSlop &&
          (focal - pinch.startFocal).distance < _pinchSlop) {
        return;
      }
      // Start measuring from here, so the view doesn't jump by the slop.
      pinch
        ..active = true
        ..startFocal = focal
        ..focal = focal
        ..startSpan = span
        ..startZoom = _zoom;
    }
    // Zoom for real on every move (not a scaled snapshot), so pages that
    // come into view while zooming out are drawn right away. The point
    // under the fingers stays under them.
    final zoom = (pinch.startZoom * span / pinch.startSpan)
        .clamp(minZoom, maxZoom)
        .toDouble();
    _setZoom(zoom, from: pinch.focal, to: focal, save: false);
    pinch.focal = focal;
  }

  void _pointerUp(PointerEvent e) {
    _pens.remove(e.pointer);
    _touches.remove(e.pointer);
    final pinch = _pinch;
    if (pinch != null && pinch.uses(e.pointer)) {
      _endPinch(commit: e is PointerUpEvent);
    }
  }

  void _endPinch({required bool commit}) {
    final pinch = _pinch;
    if (pinch == null) return;
    _pinch = null;
    if (pinch.active) {
      if (commit) {
        _store.setSetting('zoom', _zoom);
      } else {
        // The pencil came down mid-pinch, so it was probably a resting
        // palm: put the view back where the pinch started.
        _setZoom(pinch.startZoom, from: pinch.focal, to: pinch.startFocal);
      }
    }
    _pinching.value = false;
  }

  /// Ctrl + mouse wheel and trackpad pinch in desktop browsers.
  void _pointerSignal(PointerSignalEvent e) {
    if (e is! PointerScaleEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (event) {
      final scale = (event as PointerScaleEvent).scale;
      _setZoom(_zoom * scale, from: event.localPosition);
    });
  }

  // ---- Tools ----

  /// Shows [color] while you choose it; saved when the picker closes.
  void _previewColor(int color) {
    setState(() {
      _color = color;
      _tool = Tool.pen;
    });
  }

  /// Saves the chosen color and moves it to the front of "Recent".
  void _commitColor() {
    _store.setSetting('penColor', _color);
    setState(() {
      _colorHistory
        ..remove(_color)
        ..insert(0, _color);
      if (_colorHistory.length > _historySize) {
        _colorHistory.removeRange(_historySize, _colorHistory.length);
      }
    });
    _store.setSetting('colorHistory', _colorHistory.join(','));
  }

  void _changeWidth(double width) {
    setState(() {
      _width = width;
      _tool = Tool.pen;
    });
  }

  void _changeEraserSize(double size) {
    setState(() {
      _eraserSize = size;
      _tool = Tool.eraser;
    });
  }

  void _setTool(Tool tool) {
    setState(() {
      _tool = tool;
      _panning = false;
      _lasso = null;
      if (tool != Tool.select) _selection = null;
      if (tool == Tool.pen || tool == Tool.eraser) _drawTool = tool;
    });
  }

  /// The selection, if it is still showing (select tool on, page exists).
  ({PageModel model, Rect rect})? get _activeSelection {
    final selection = _selection;
    if (_tool != Tool.select || selection == null) return null;
    return _pages.contains(selection.model) ? selection : null;
  }

  /// The lassoed strokes, if they are still showing.
  ({PageModel model, Set<Stroke> strokes})? get _activeLasso {
    final lasso = _lasso;
    if (_tool != Tool.lasso || lasso == null) return null;
    return _pages.contains(lasso.model) ? lasso : null;
  }

  /// Attaches the selection to its page's conversation, opens the AI card
  /// there, and goes back to writing: select again to show the AI new work.
  Future<void> _askAi() async {
    final selection = _activeSelection;
    if (selection == null || _capturing) return;
    setState(() => _capturing = true);
    try {
      final image = await renderSelection(selection.model.page, selection.rect);
      if (!mounted) return;
      _chatFor(selection.model).attach(image);
      setState(() {
        _capturing = false;
        _chatPageId = selection.model.page.id;
        _chatMinimized = false;
        _selection = null;
        _tool = _drawTool;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Couldn\'t capture the selection: $e')),
      );
    } finally {
      if (mounted && _capturing) setState(() => _capturing = false);
    }
  }

  AiChat _chatFor(PageModel model) {
    final id = model.page.id;
    final page = model.page;
    final store = _store;
    return _chats.putIfAbsent(
      id,
      () => AiChat(
        page: page,
        ai: widget.ai,
        documents: () => _notebook.docs,
        prepareDocuments: _uploadDocuments,
        viewerPage: _viewerPage,
        renderPage: widget.documents == null ? null : _renderDocPage,
        onChanged: () {
          final m = mounted ? _modelFor(id) : null;
          if (m != null) {
            _markDirty(m);
          } else if (!mounted && !_deletedElsewhere) {
            // A reply arrived after the notebook was closed: save it into
            // the stored page, keeping any newer strokes there.
            final fresh = store.loadPage(id);
            fresh.chat
              ..clear()
              ..addAll(page.chat);
            store.savePage(fresh);
          }
        },
      ),
    );
  }

  /// The index of the page nearest the middle of the window.
  int get _pageInView {
    if (!_hScroll.hasClients || _pages.isEmpty) return 0;
    final x = _hScroll.offset;
    var best = 0;
    for (var i = 1; i < _pages.length; i++) {
      if ((_pageOffset(i) - x).abs() < (_pageOffset(best) - x).abs()) best = i;
    }
    return best;
  }

  /// Opens the AI card for the page in view, or closes it if it is showing.
  void _toggleChat() {
    final id = _pages[_pageInView].page.id;
    setState(() {
      if (_chatPageId == id && !_chatMinimized) {
        _chatPageId = null;
      } else {
        _chatPageId = id;
        _chatMinimized = false;
      }
    });
  }

  // ---- Documents ----

  void _toggleDocs() => setState(() => _docsOpen = !_docsOpen);

  Future<PdfFile?> _openPdf(DocRef doc) =>
      _pdfFiles.putIfAbsent(doc.id, () async {
        final tools = widget.documents;
        if (tools == null) {
          throw const DocumentException('PDFs can only be shown in the app.');
        }
        final bytes = await _store.loadDocument(doc.id);
        return bytes == null ? null : tools.open(bytes);
      });

  void _notebookChanged() {
    _notebookDirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), _save);
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Picks a PDF, keeps it with the notebook, shows it, and has the AI
  /// chat of the page in view send it along.
  Future<void> _attachDocument() async {
    final tools = widget.documents;
    if (tools == null || _attaching) return;
    final PickedFile? picked;
    try {
      picked = await tools.pickPdf();
    } catch (_) {
      if (mounted) _say('That file couldn\'t be opened.');
      return;
    }
    if (picked == null || !mounted) return;
    if (picked.bytes.length > maxDocumentBytes) {
      _say(
        'That PDF is ${formatBytes(picked.bytes.length)}; the most is '
        '${formatBytes(maxDocumentBytes)}.',
      );
      return;
    }
    setState(() => _attaching = true);
    try {
      // Opening it checks that it is a PDF Claude can read, and counts pages.
      final pdf = await tools.open(picked.bytes);
      final pages = pdf.pageCount;
      if (pages > maxDocumentPages) {
        pdf.dispose();
        throw const DocumentException(
          'That PDF has more than $maxDocumentPages pages, more than Claude '
          'can read at once.',
        );
      }
      final doc = DocRef(
        id: newId(),
        name: picked.name,
        pages: pages,
        size: picked.bytes.length,
      );
      await _store.saveDocument(doc.id, picked.bytes);
      if (!mounted) {
        pdf.dispose();
        return;
      }
      _pdfFiles[doc.id] = Future.value(pdf);
      final model = _pages.isEmpty ? null : _pages[_pageInView];
      setState(() {
        _notebook.docs.add(doc);
        _docId = doc.id;
        _docsOpen = true;
      });
      _notebookChanged();
      if (model != null) {
        _setInChat(model, doc, true);
        _say(
          'Attached. Page ${_pages.indexOf(model) + 1}\'s AI chat will send '
          'it to Claude.',
        );
      }
    } on DocumentException catch (e) {
      if (mounted) _say(e.message);
    } catch (e) {
      if (mounted) _say('Couldn\'t attach the PDF: $e');
    } finally {
      if (mounted) setState(() => _attaching = false);
    }
  }

  bool _sendsWhole(PageModel model, DocRef doc) =>
      model.page.chatDocMode == DocMode.whole &&
      model.page.chatDocs.contains(doc.id);

  void _setInChat(PageModel model, DocRef doc, bool include) {
    final chat = _chatFor(model);
    if (chat.busy) return;
    chat.setIncluded(doc.id, include);
    setState(() {});
  }

  Future<void> _renameDocument(DocRef doc) async {
    final controller = TextEditingController(text: documentTitle(doc.name));
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename document'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    controller.dispose();
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || !mounted) return;
    final i = _notebook.docs.indexWhere((d) => d.id == doc.id);
    if (i < 0) return;
    setState(() => _notebook.docs[i] = doc.renamed(trimmed));
    _notebookChanged();
  }

  Future<void> _removeDocument(DocRef doc) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove "${documentTitle(doc.name)}"?'),
        content: const Text(
          'It is removed from this notebook on all your devices. Your pages '
          'and AI chats stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _notebook.docs.removeWhere((d) => d.id == doc.id);
      if (_docId == doc.id) _docId = null;
    });
    _pdfFiles.remove(doc.id)?.then((pdf) => pdf?.dispose(), onError: (_) {});
    _notebookChanged();
    _save();
    await _store.deleteDocument(doc.id);
    // Chats that sent it just skip it now.
    for (final chat in _chats.values) {
      chat.reloaded();
    }
  }

  /// Before a question that sends [docs]: the server reads them from its own
  /// copy, so any not uploaded yet go now.
  Future<void> _uploadDocuments(List<DocRef> docs) async {
    bool waiting() => docs.any((d) => _store.isDirty('d/${d.id}'));
    if (!waiting()) return;
    final syncNow = widget.syncNow;
    if (syncNow != null) {
      try {
        await syncNow();
      } catch (_) {
        // Said below.
      }
    }
    if (waiting()) {
      throw const AiException(
        'Your document hasn\'t reached the server yet. Check your '
        'connection and try again.',
      );
    }
  }

  /// The document the viewer shows (or showed last).
  DocRef? get _currentDoc {
    final docs = _notebook.docs;
    return docs.where((d) => d.id == _docId).firstOrNull ?? docs.firstOrNull;
  }

  /// The page a chat in page mode sends: the one in the viewer, or last
  /// seen there.
  ({DocRef doc, int page})? _viewerPage() {
    final doc = _currentDoc;
    return doc == null ? null : (doc: doc, page: _docPage[doc.id] ?? 0);
  }

  /// A document's page as a picture for the AI: about 1.15 million pixels,
  /// the most Claude uses without shrinking it (about 1,600 tokens).
  Future<AiImage> _renderDocPage(DocRef doc, int page) async {
    final pdf = await _openPdf(doc);
    if (pdf == null) throw const DocumentException('Not on this device yet.');
    final size = await pdf.pageSize(page);
    final fit = math.sqrt(1.15e6 / math.max(1.0, size.width * size.height));
    final longest = math.max(size.width, size.height) * fit;
    final shrink = longest > aiMaxImageEdge ? aiMaxImageEdge / longest : 1.0;
    final width = math.max(1, (size.width * fit * shrink).round());
    final image = await pdf.render(page, width);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const DocumentException('Couldn\'t draw it.');
      return AiImage(
        png: data.buffer.asUint8List(),
        width: image.width,
        height: image.height,
      );
    } finally {
      image.dispose();
    }
  }

  /// The document viewer, floating over the pages.
  List<Widget> _docOverlay() {
    if (!_docsOpen || _viewport == Size.zero) return const [];
    final docs = _notebook.docs;
    final current = _currentDoc;
    const margin = 8.0;
    final maxW = math.max(0.0, _viewport.width - 2 * margin);
    final maxH = math.max(0.0, _viewport.height - 2 * margin);
    final size = Size(
      (_docSize?.width ?? 440).clamp(math.min(260.0, maxW), maxW),
      (_docSize?.height ?? 600).clamp(math.min(220.0, maxH), maxH),
    );
    final start = _docPos ?? const Offset(16, 16);
    final pos = Offset(
      start.dx.clamp(
        margin,
        math.max(margin, _viewport.width - size.width - margin),
      ),
      start.dy.clamp(
        margin,
        math.max(margin, _viewport.height - size.height - margin),
      ),
    );
    _docPos = pos;
    _docSize = size;
    final model = _pages.isEmpty ? null : _pages[_pageInView];
    return [
      Positioned(
        left: pos.dx,
        top: pos.dy,
        width: size.width,
        height: size.height,
        child: DocumentCard(
          docs: docs,
          current: current,
          openFile: _openPdf,
          size: size,
          attaching: _attaching,
          onResize: (size) => setState(() => _docSize = size),
          onResizeBy: (delta) => setState(() => _docSize = _docSize! + delta),
          onDrag: (delta) => setState(() => _docPos = _docPos! + delta),
          onClose: () => setState(() => _docsOpen = false),
          onShow: (doc) => setState(() => _docId = doc.id),
          page: current == null ? 0 : _docPage[current.id] ?? 0,
          view: current == null ? null : _docView[current.id],
          onView: (doc, view) {
            _docView[doc.id] = view;
            _layoutChanged();
          },
          onPage: (doc, page) {
            if (_docPage[doc.id] == page) return;
            // Called while the viewer lays out: update after this frame.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() => _docPage[doc.id] = page);
            });
          },
          onAttach: _attachDocument,
          onRemove: _removeDocument,
          onRename: _renameDocument,
          chatPage: model == null ? 1 : _pages.indexOf(model) + 1,
          inChat: (doc) => model != null && _sendsWhole(model, doc),
          onToggleChat: (doc) {
            if (model == null) return;
            final on = !_sendsWhole(model, doc);
            _setInChat(model, doc, on);
            if (on) _chatFor(model).setDocMode(DocMode.whole);
          },
        ),
      ),
    ];
  }

  /// The AI card (or its bubble), floating over the pages.
  List<Widget> _aiOverlay() {
    final id = _chatPageId;
    final model = id == null ? null : _modelFor(id);
    if (model == null || _viewport == Size.zero) return const [];
    final chat = _chatFor(model);
    const margin = 8.0;
    final maxW = math.max(0.0, _viewport.width - 2 * margin);
    final maxH = math.max(0.0, _viewport.height - 2 * margin);
    final size = Size(
      (_chatSize?.width ?? 400).clamp(math.min(320.0, maxW), maxW),
      (_chatSize?.height ?? 520).clamp(math.min(240.0, maxH), maxH),
    );
    final w = size.width;
    final start = _chatPos ?? Offset(_viewport.width - w - 16, 16);
    final pos = Offset(
      start.dx.clamp(margin, math.max(margin, _viewport.width - w - margin)),
      start.dy.clamp(
        margin,
        math.max(margin, _viewport.height - size.height - margin),
      ),
    );
    // Keep the clamped place and size, and add up every move (several can
    // arrive before the next frame).
    _chatPos = pos;
    _chatSize = size;
    void drag(Offset delta) => setState(() => _chatPos = _chatPos! + delta);
    if (_chatMinimized) {
      return [
        Positioned(
          left: pos.dx + w - AiBubble.size,
          top: pos.dy,
          child: AiBubble(
            chat: chat,
            onTap: () => setState(() => _chatMinimized = false),
            onDrag: drag,
          ),
        ),
      ];
    }
    return [
      Positioned(
        left: pos.dx,
        top: pos.dy,
        width: size.width,
        height: size.height,
        child: AiCard(
          chat: chat,
          pageNumber: _pages.indexOf(model) + 1,
          size: size,
          onResize: (size) => setState(() => _chatSize = size),
          onResizeBy: (delta) => setState(() => _chatSize = _chatSize! + delta),
          onDrag: drag,
          onMinimize: () => setState(() => _chatMinimized = true),
          onClose: () => setState(() => _chatPageId = null),
        ),
      ),
    ];
  }

  void _toggleFingerDraws() {
    setState(() => _fingerDraws = !_fingerDraws);
    _store.setSetting('fingerDraws', _fingerDraws);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            _fingerDraws
                ? 'Fingers now draw. Use the scroll bars to move around.'
                : 'Fingers now scroll. Draw with Apple Pencil.',
          ),
        ),
      );
  }

  void _togglePanning() {
    setState(() => _panning = !_panning);
  }

  /// Moving the page with the pen: both directions at once, and a quick
  /// sideways swipe flips the page, as with a finger.
  late final _penPan = PenPan(
    start: () {
      _stopScrolling();
      if (_hScroll.hasClients) _dragStart = _hScroll.offset;
    },
    update: (delta) {
      void move(ScrollController c, double by) {
        if (!c.hasClients) return;
        final p = c.position;
        final to = (p.pixels - by).clamp(p.minScrollExtent, p.maxScrollExtent);
        if (to != p.pixels) c.jumpTo(to);
      }

      move(_hScroll, delta.dx);
      move(_vScroll, delta.dy);
    },
    end: (velocity) {
      if (!_hScroll.hasClients) return;
      // Dragging left moves forward through the pages.
      final target = _flipTarget(_hScroll.offset, -velocity.dx);
      if (target == null) return;
      final p = _hScroll.position;
      _hScroll.animateTo(
        target.clamp(p.minScrollExtent, p.maxScrollExtent),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    },
  );

  // ---- Tool menu ----

  Offset _local(Offset global) {
    final box = _bodyKey.currentContext?.findRenderObject() as RenderBox?;
    return box == null ? global : box.globalToLocal(global);
  }

  /// Opens the tool menu around [at], kept inside the window. With
  /// [tracking], the pen that opened it is still down.
  void _openMenu(Offset at, {required bool tracking}) {
    const half = radialSize / 2 + 4;
    final w = _viewport.width, h = _viewport.height;
    setState(() {
      _menuAt = Offset(
        w < 2 * half ? w / 2 : at.dx.clamp(half, w - half),
        h < 2 * half ? h / 2 : at.dy.clamp(half, h - half),
      );
      _menuStart = at;
      _menuTracking = tracking;
      _menuMoved = false;
      _menuHover = null;
      _menuView = _MenuView.tools;
    });
  }

  void _closeMenu() {
    if (_menuAt == null) return;
    if (_menuView == _MenuView.color) _commitColor();
    setState(() {
      _menuAt = null;
      _menuTracking = false;
      _menuHover = null;
      _menuView = _MenuView.tools;
    });
  }

  void _showMenuView(_MenuView view) {
    if (_menuView == _MenuView.color && view != _MenuView.color) {
      _commitColor();
    }
    setState(() => _menuView = view);
  }

  /// The pen slides while the menu is open: highlight the button it points
  /// at.
  void _menuTrack(Offset global) {
    final center = _menuAt;
    final items = _menuItems();
    if (center == null || !_menuTracking) return;
    final at = _local(global);
    final moved = _menuMoved || (at - _menuStart).distance > PenHold.slop;
    final hover = moved && items != null
        ? radialHit(at - center, items.length)
        : null;
    if (moved != _menuMoved || hover != _menuHover) {
      setState(() {
        _menuMoved = moved;
        _menuHover = hover;
      });
    }
  }

  /// The pen lifted: on a button, pick it; far outside the ring, close;
  /// otherwise the menu stays open for tapping.
  void _menuRelease(Offset? global) {
    final center = _menuAt;
    if (center == null) return;
    final items = _menuItems();
    final hover = _menuHover;
    final outside =
        global != null && _menuMoved && radialOutside(_local(global) - center);
    setState(() {
      _menuTracking = false;
      _menuHover = null;
    });
    if (items != null && hover != null && items[hover].enabled) {
      items[hover].onPick();
    } else if (outside) {
      _closeMenu();
    }
  }

  void _pickTool(Tool tool) {
    _setTool(tool);
    _closeMenu();
  }

  /// The buttons on the ring, clockwise from the top; null while a panel
  /// shows instead.
  List<RadialItem>? _menuItems() => switch (_menuView) {
    _MenuView.tools => [
      RadialItem(
        label: 'Pen',
        icon: _toolIcon(Tool.pen),
        selected: _tool == Tool.pen,
        onPick: () => _pickTool(Tool.pen),
      ),
      RadialItem(
        label: 'Eraser',
        icon: _toolIcon(Tool.eraser),
        selected: _tool == Tool.eraser,
        onPick: () => _pickTool(Tool.eraser),
      ),
      RadialItem(
        label: 'Lasso (move)',
        icon: _toolIcon(Tool.lasso),
        selected: _tool == Tool.lasso,
        onPick: () => _pickTool(Tool.lasso),
      ),
      RadialItem(
        label: 'Select (ask AI)',
        icon: _toolIcon(Tool.select),
        selected: _tool == Tool.select,
        onPick: () => _pickTool(Tool.select),
      ),
      RadialItem(
        label: 'Redo',
        icon: const Icon(Icons.redo),
        enabled: _history.canRedo,
        onPick: _redo,
      ),
      RadialItem(
        label: 'More',
        icon: const Icon(Icons.more_horiz),
        onPick: () => _showMenuView(_MenuView.extras),
      ),
      RadialItem(
        label: 'Undo',
        icon: const Icon(Icons.undo),
        enabled: _history.canUndo,
        onPick: _undo,
      ),
      RadialItem(
        label: _tool == Tool.eraser ? 'Eraser size' : 'Line width',
        icon: _SizeIcon(
          erasing: _tool == Tool.eraser,
          width: _width,
          eraserSize: _eraserSize,
          color: _color,
        ),
        onPick: () => _showMenuView(_MenuView.size),
      ),
      RadialItem(
        label: 'Color',
        icon: _ColorDot(Color(_color)),
        onPick: () => _showMenuView(_MenuView.color),
      ),
    ],
    _MenuView.extras => [
      RadialItem(
        label: 'Back',
        icon: const Icon(Icons.arrow_back),
        onPick: () => _showMenuView(_MenuView.tools),
      ),
      RadialItem(
        label: '${widget.ai.name} chat',
        icon: const Icon(Icons.auto_awesome),
        selected: _chatPageId != null && !_chatMinimized,
        enabled: _pages.isNotEmpty,
        onPick: () {
          _toggleChat();
          _closeMenu();
        },
      ),
      RadialItem(
        label: 'Documents',
        icon: const Icon(Icons.description_outlined),
        selected: _docsOpen,
        onPick: () {
          _toggleDocs();
          _closeMenu();
        },
      ),
      RadialItem(
        label: _fingerDraws ? 'Fingers draw' : 'Fingers scroll',
        icon: const Icon(Icons.touch_app),
        selected: _fingerDraws,
        onPick: () {
          _toggleFingerDraws();
          _closeMenu();
        },
      ),
      RadialItem(
        label: 'Zoom in',
        icon: const Icon(Icons.zoom_in),
        enabled: _zoom < maxZoom,
        onPick: () => _zoomStep(1),
      ),
      RadialItem(
        label: 'Reset zoom',
        icon: Text('${(_zoom * 100).round()}%'),
        enabled: _zoom != 1,
        onPick: () => _setZoom(1),
      ),
      RadialItem(
        label: 'Zoom out',
        icon: const Icon(Icons.zoom_out),
        enabled: _zoom > minZoom,
        onPick: () => _zoomStep(-1),
      ),
    ],
    _MenuView.color || _MenuView.size => null,
  };

  /// The open tool menu over everything else, with a see-through backdrop:
  /// touching outside it closes it (and never draws).
  List<Widget> _menuOverlay(ToolSettings settings) {
    final center = _menuAt;
    if (center == null) return const [];
    final items = _menuItems();
    final Widget menu;
    if (items != null) {
      menu = RadialMenu(items: items, hover: _menuHover);
    } else {
      final color = _menuView == _MenuView.color;
      menu = _MenuPanel(
        title: color
            ? 'Color'
            : _tool == Tool.eraser
            ? 'Eraser size'
            : 'Line width',
        onBack: () => _showMenuView(_MenuView.tools),
        child: color
            ? _ColorPanel(
                color: _color,
                history: _colorHistory,
                onColor: _previewColor,
                onPicked: _closeMenu,
              )
            : _SizePanel(
                width: _width,
                color: _color,
                pageScale: _pageWidth(_zoom) / kPageWidth,
                onChanged: _changeWidth,
                onChangeEnd: (w) => _store.setSetting('penWidth', w),
                erasing: _tool == Tool.eraser,
                eraserSize: _eraserSize,
                eraserRadius: settings.eraserRadius,
                onEraserChanged: _changeEraserSize,
                onEraserChangeEnd: (r) => _store.setSetting('eraserSize', r),
              ),
      );
    }
    return [
      Positioned.fill(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          // While the pen that opened the menu is down, a palm landing here
          // mustn't close it.
          onPointerDown: (_) {
            if (!_menuTracking) _closeMenu();
          },
          child: const ColoredBox(color: Color(0x14000000)),
        ),
      ),
      Positioned.fill(
        child: CustomSingleChildLayout(
          delegate: _CenterAt(center),
          child: menu,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final selection = _activeSelection;
    final settings = ToolSettings(
      tool: _tool,
      color: _color,
      width: _width,
      fingerDraws: _fingerDraws,
      eraserRadius: _eraserSize / _zoom,
      panning: _panning,
    );
    // Moving, resizing, opening or closing a card: remember it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _layoutChanged();
    });
    return Scaffold(
      backgroundColor: Look.of(context).desk,
      appBar: AppBar(
        toolbarHeight: 52,
        titleSpacing: 0,
        // Like a path in a terminal, following the shelf's "~/notebooks".
        title: Text(
          Look.of(context).terminal
              ? '~/notebooks/${_notebook.name}'
              : _notebook.name,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Documents',
            isSelected: _docsOpen,
            onPressed: _toggleDocs,
            icon: Badge(
              isLabelVisible: _notebook.docs.isNotEmpty,
              label: Text('${_notebook.docs.length}'),
              child: const Icon(Icons.description_outlined),
            ),
          ),
          IconButton(
            tooltip: 'Tools (or hold the pen still on the page)',
            onPressed: () => _menuAt == null
                ? _openMenu(_viewport.center(Offset.zero), tracking: false)
                : _closeMenu(),
            icon: _panning ? const Icon(Icons.pan_tool) : _toolIcon(_tool),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          _viewport = constraints.biggest;
          final listener = Listener(
            onPointerDown: _pointerDown,
            onPointerMove: _pointerMove,
            onPointerUp: _pointerUp,
            onPointerCancel: _pointerUp,
            onPointerSignal: _pointerSignal,
            child: Stack(
              children: [
                Positioned.fill(child: ClipRect(child: _scrollArea(settings))),
                if (_panning)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 20,
                    child: Center(
                      child: _PanHint(
                        onStop: () => setState(() => _panning = false),
                      ),
                    ),
                  )
                else if (_tool == Tool.select && selection == null ||
                    _tool == Tool.lasso && _activeLasso == null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 20,
                    child: Center(
                      child: _SelectHint(
                        _tool == Tool.lasso
                            ? 'Draw a loop around writing, then drag it'
                            : 'Drag a box around the part you want help with',
                      ),
                    ),
                  ),
              ],
            ),
          );
          // The AI card sits outside the page listener, so touching it
          // never draws, scrolls or zooms.
          return Stack(
            key: _bodyKey,
            children: [
              Positioned.fill(child: listener),
              ..._docOverlay(),
              ..._aiOverlay(),
              ..._menuOverlay(settings),
            ],
          );
        },
      ),
    );
  }

  Widget _scrollArea(ToolSettings settings) {
    final pageWidth = _pageWidth(_zoom);
    return ListenableBuilder(
      listenable: Listenable.merge([_penDown, _pinching]),
      builder: (context, _) {
        // While the pencil is down, a resting palm can't scroll; during a
        // pinch the pinch moves the view instead.
        final locked = _penDown.value || _pinching.value;
        const never = NeverScrollableScrollPhysics();
        final thickness = _fingerDraws ? 14.0 : null;
        return ScrollConfiguration(
          behavior: _NotebookScrollBehavior(fingerDraws: _fingerDraws),
          // The page strip sits inside the vertical scroll view, so its
          // notifications arrive one level deep.
          child: Scrollbar(
            controller: _vScroll,
            interactive: true,
            thickness: thickness,
            notificationPredicate: (n) =>
                n.depth == 0 && n.metrics.axis == Axis.vertical,
            child: Scrollbar(
              controller: _hScroll,
              interactive: true,
              thickness: thickness,
              notificationPredicate: (n) =>
                  n.depth == 1 && n.metrics.axis == Axis.horizontal,
              child: SingleChildScrollView(
                controller: _vScroll,
                physics: locked ? never : null,
                child: SizedBox(
                  height: _stripHeight(pageWidth),
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _onStripScroll,
                    child: ListView.builder(
                      controller: _hScroll,
                      scrollDirection: Axis.horizontal,
                      physics: locked ? never : _PageSnapPhysics(_flipTarget),
                      padding: EdgeInsets.symmetric(
                        horizontal: _endPad(pageWidth),
                      ),
                      itemCount: _stripItems,
                      // Exact sizes, so the strip's length is known even
                      // for pages that aren't built yet (zoom relies on it).
                      itemExtentBuilder: (i, _) => _itemExtent(pageWidth),
                      itemBuilder: (context, i) {
                        if (i == _pages.length) return _blankItem(pageWidth);
                        return _pageItem(i, settings, pageWidth);
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The faded blank page after the last page.
  Widget _blankItem(double pageWidth) {
    return SizedBox(
      key: const ValueKey('next-blank'),
      width: _itemExtent(pageWidth),
      child: Padding(
        padding: EdgeInsets.fromLTRB(_sideGap, _pageTop, _sideGap, 0),
        child: Opacity(
          opacity: 0.55,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                elevation: 1,
                child: SizedBox(
                  width: pageWidth,
                  height: _paperHeight(pageWidth),
                  child: CustomPaint(
                    painter: _BlankPaperPainter(_notebook.paper),
                  ),
                ),
              ),
              SizedBox(
                height: _labelHeight,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      'New page',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pageItem(int i, ToolSettings settings, double pageWidth) {
    final model = _pages[i];
    return SizedBox(
      key: ValueKey(model.page.id),
      width: _itemExtent(pageWidth),
      child: Padding(
        padding: EdgeInsets.fromLTRB(_sideGap, _pageTop, _sideGap, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              elevation: 2,
              child: SizedBox(
                width: pageWidth,
                height: _paperHeight(pageWidth),
                child: PageCanvas(
                  model: model,
                  paper: _notebook.paper,
                  settings: settings,
                  penDown: _penDown,
                  pinching: _pinching,
                  onAction: _onAction,
                  hold: _penHold,
                  onDoubleTap: _togglePanning,
                  pan: _penPan,
                  selection: _activeSelection?.model == model
                      ? _activeSelection?.rect
                      : null,
                  selectionBadge: _AskAiBadge(
                    busy: _capturing,
                    onPressed: _askAi,
                  ),
                  lasso: _activeLasso?.model == model
                      ? _activeLasso?.strokes
                      : null,
                  onLasso: (strokes) {
                    // A tap is reported a moment later: the tool may have
                    // changed by then.
                    if (!mounted || _tool != Tool.lasso) return;
                    setState(
                      () => _lasso = strokes == null
                          ? null
                          : (model: model, strokes: strokes),
                    );
                  },
                  onSelect: (rect) => setState(
                    () => _selection = rect == null
                        ? null
                        : (model: model, rect: rect),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: _labelHeight,
              child: Row(
                children: [
                  const SizedBox(width: 4),
                  Text(
                    'Page ${i + 1} of ${_pages.length}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const Spacer(),
                  PopupMenuButton<String>(
                    tooltip: 'Page options',
                    onSelected: (choice) {
                      switch (choice) {
                        case 'insert':
                          _insertPage(i + 1);
                        case 'clear':
                          _clearPage(model);
                        case 'delete':
                          _deletePage(model, i + 1);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'insert',
                        // Same rule as swiping: only after a written page.
                        enabled: _canAddAfter(i),
                        child: const Text('Insert page after'),
                      ),
                      const PopupMenuItem(
                        value: 'clear',
                        child: Text('Clear page'),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        enabled: _pages.length > 1,
                        child: const Text('Delete page'),
                      ),
                    ],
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

/// Turns the page on a quick swipe; [flipTarget] decides where to land
/// (null = no flip, just the usual coasting and edge bounce). It is read on
/// each fling, so it follows the zoom without replacing the scroll position.
class _PageSnapPhysics extends ScrollPhysics {
  const _PageSnapPhysics(this.flipTarget, {super.parent});

  final double? Function(double pixels, double velocity) flipTarget;

  @override
  _PageSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _PageSnapPhysics(flipTarget, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final raw = position.outOfRange
        ? null
        : flipTarget(position.pixels, velocity);
    if (raw == null) {
      return super.createBallisticSimulation(position, velocity);
    }
    final target = raw.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final tolerance = toleranceFor(position);
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}

/// A scroll controller whose starting offset is computed when it attaches,
/// after the window size is known.
class _StartOffsetController extends ScrollController {
  _StartOffsetController(this._start);

  final double Function() _start;

  @override
  double get initialScrollOffset => _start();
}

/// Empty paper for the blank page after the last page.
class _BlankPaperPainter extends CustomPainter {
  _BlankPaperPainter(this.paper);

  final PaperStyle paper;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / kPageWidth);
    paintPaper(canvas, paper);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BlankPaperPainter old) => old.paper != paper;
}

/// Two fingers on the notebook. It takes effect once they move past
/// [_pinchSlop], so two resting fingers (or a palm) don't nudge the view.
/// Floats over the pages while the select tool or lasso is on and nothing is
/// selected yet.
class _SelectHint extends StatelessWidget {
  const _SelectHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 4,
      shape: StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
      ),
    );
  }
}

/// Shown while the pen moves the page; tapping it goes back to writing.
class _PanHint extends StatelessWidget {
  const _PanHint({required this.onStop});

  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 4,
      shape: StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onStop,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.pan_tool, size: 18),
              const SizedBox(width: 10),
              Text(
                'Moving the page. Double-tap to write again.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Ask AI button, hovering over the selection's top-left corner.
class _AskAiBadge extends StatelessWidget {
  const _AskAiBadge({required this.busy, required this.onPressed});

  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Ask AI about this',
      child: Material(
        color: aiAccent,
        shape: const CircleBorder(
          side: BorderSide(color: Colors.white, width: 2),
        ),
        elevation: 4,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: busy ? null : onPressed,
          child: Center(
            child: busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                // To use a logo image instead: add it under assets/, list it
                // in pubspec.yaml, and use Image.asset(...) here.
                : const Icon(Icons.auto_awesome, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}

class _Pinch {
  _Pinch(this.a, this.b, Offset pa, Offset pb)
    : startFocal = (pa + pb) / 2,
      startSpan = math.max((pa - pb).distance, 1.0),
      focal = (pa + pb) / 2;

  final int a, b;
  bool active = false;
  Offset startFocal;
  double startSpan;
  Offset focal;
  double startZoom = 1;

  bool uses(int pointer) => pointer == a || pointer == b;
}

/// Lets fingers (and trackpads) drag-scroll, but never Apple Pencil or the
/// mouse, which draw instead. When fingers draw, they don't scroll either.
class _NotebookScrollBehavior extends MaterialScrollBehavior {
  const _NotebookScrollBehavior({required this.fingerDraws});

  final bool fingerDraws;

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.trackpad,
    if (!fingerDraws) PointerDeviceKind.touch,
  };
}

/// The pen color panel: a color wheel (hue around the circle, more color
/// toward the edge), a brightness bar and the recent colors.
class _ColorPanel extends StatefulWidget {
  const _ColorPanel({
    required this.color,
    required this.history,
    required this.onColor,
    required this.onPicked,
  });

  final int color;
  final List<int> history;

  /// Called as the color changes, while you drag.
  final ValueChanged<int> onColor;

  /// Called after tapping a recent color, to close the menu.
  final VoidCallback onPicked;

  @override
  State<_ColorPanel> createState() => _ColorPanelState();
}

class _ColorPanelState extends State<_ColorPanel> {
  static const double _wheelSize = 220;

  // Kept as HSV so hue and saturation survive dark colors: black has no hue
  // of its own, and converting back from it would lose your place.
  late HSVColor _hsv = HSVColor.fromColor(Color(widget.color));
  late int _sent = widget.color;

  @override
  void didUpdateWidget(_ColorPanel old) {
    super.didUpdateWidget(old);
    if (widget.color != _sent) {
      _hsv = HSVColor.fromColor(Color(widget.color));
      _sent = widget.color;
    }
  }

  void _set(HSVColor hsv) {
    setState(() => _hsv = hsv);
    _sent = hsv.toColor().toARGB32();
    widget.onColor(_sent);
  }

  void _pickFromWheel(Offset p) {
    const r = _wheelSize / 2;
    final d = p - const Offset(r, r);
    final hue = (math.atan2(d.dy, d.dx) * 180 / math.pi + 360) % 360;
    final sat = (d.distance / r).clamp(0.0, 1.0);
    var hsv = _hsv.withHue(hue).withSaturation(sat);
    // On a near-black color the wheel would seem to do nothing, so brighten.
    if (hsv.value < 0.15) hsv = hsv.withValue(0.85);
    _set(hsv);
  }

  @override
  Widget build(BuildContext context) {
    final current = Color(widget.color);
    return SizedBox(
      width: _wheelSize,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Raw pointer events, so dragging here never fights scrolling.
          Listener(
            onPointerDown: (e) => _pickFromWheel(e.localPosition),
            onPointerMove: (e) => _pickFromWheel(e.localPosition),
            child: CustomPaint(
              size: const Size.square(_wheelSize),
              painter: _WheelPainter(_hsv),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _BrightnessBar(
                  hsv: _hsv,
                  onChanged: (v) => _set(_hsv.withValue(v)),
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: current,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Recent', style: Theme.of(context).textTheme.labelMedium),
          Wrap(
            children: [
              for (final c in widget.history)
                _Swatch(
                  color: Color(c),
                  selected: c == widget.color,
                  onTap: () {
                    setState(() => _hsv = HSVColor.fromColor(Color(c)));
                    _sent = c;
                    widget.onColor(c);
                    widget.onPicked();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The color wheel: hue around the circle, saturation from the white center
/// out to the edge, all darkened to the chosen brightness.
class _WheelPainter extends CustomPainter {
  _WheelPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    final center = Offset(r, r);
    final rect = Rect.fromCircle(center: center, radius: r);
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = SweepGradient(
          colors: [
            for (var h = 0; h <= 360; h += 60)
              HSVColor.fromAHSV(1, h % 360, 1, 1).toColor(),
          ],
        ).createShader(rect),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = const RadialGradient(
          colors: [Colors.white, Color(0x00FFFFFF)],
        ).createShader(rect),
    );
    if (hsv.value < 1) {
      canvas.drawCircle(
        center,
        r,
        Paint()..color = Colors.black.withValues(alpha: 1 - hsv.value),
      );
    }
    final angle = hsv.hue * math.pi / 180;
    final marker =
        center + Offset(math.cos(angle), math.sin(angle)) * hsv.saturation * r;
    canvas.drawCircle(marker, 10, Paint()..color = hsv.toColor());
    canvas.drawCircle(
      marker,
      10,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white,
    );
    canvas.drawCircle(
      marker,
      11.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.black38,
    );
  }

  @override
  bool shouldRepaint(_WheelPainter old) => old.hsv != hsv;
}

/// A bar from black to the full-brightness color; drag to set brightness.
class _BrightnessBar extends StatelessWidget {
  const _BrightnessBar({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        void update(Offset p) => onChanged((p.dx / width).clamp(0.0, 1.0));
        return Listener(
          onPointerDown: (e) => update(e.localPosition),
          onPointerMove: (e) => update(e.localPosition),
          child: CustomPaint(
            size: Size(width, 28),
            painter: _BrightnessPainter(hsv),
          ),
        );
      },
    );
  }
}

class _BrightnessPainter extends CustomPainter {
  _BrightnessPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final bar = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 6, size.width, size.height - 12),
      const Radius.circular(8),
    );
    canvas.drawRRect(
      bar,
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.black, hsv.withValue(1).toColor()],
        ).createShader(bar.outerRect),
    );
    final x = hsv.value * size.width;
    final knob = Offset(x.clamp(8.0, size.width - 8), size.height / 2);
    canvas.drawCircle(knob, 10, Paint()..color = hsv.toColor());
    canvas.drawCircle(
      knob,
      10,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white,
    );
    canvas.drawCircle(
      knob,
      11.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.black38,
    );
  }

  @override
  bool shouldRepaint(_BrightnessPainter old) => old.hsv != hsv;
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 22,
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        child: Container(
          width: selected ? 30 : 28,
          height: selected ? 30 : 28,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: selected
                ? Border.all(color: Colors.white, width: 3)
                // A faint ring keeps dark colors visible on a dark menu.
                : Border.all(
                    color: Theme.of(context).colorScheme.outline,
                    width: 1,
                  ),
            boxShadow: selected
                ? [BoxShadow(color: color, spreadRadius: 1.5)]
                : null,
          ),
        ),
      ),
    );
  }
}

/// A button showing the line width; it opens a slider with a preview.
/// The line width slider, or with the eraser selected, the eraser size.
class _SizePanel extends StatelessWidget {
  const _SizePanel({
    required this.width,
    required this.color,
    required this.pageScale,
    required this.onChanged,
    required this.onChangeEnd,
    required this.erasing,
    required this.eraserSize,
    required this.eraserRadius,
    required this.onEraserChanged,
    required this.onEraserChangeEnd,
  });

  final double width;
  final int color;

  /// With the eraser selected, this sets the eraser's size instead.
  final bool erasing;

  /// The eraser setting (radius at 100% zoom) and its radius right now,
  /// in page units.
  final double eraserSize;
  final double eraserRadius;
  final ValueChanged<double> onEraserChanged;
  final ValueChanged<double> onEraserChangeEnd;

  /// Screen pixels per page unit, so the preview matches the page.
  final double pageScale;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The eraser's size on screen, as drawn on the page while erasing.
    final eraserPx = eraserRadius * pageScale;
    return SizedBox(
      width: 260,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: erasing
            ? [
                SizedBox(
                  height: 100,
                  child: CustomPaint(
                    painter: _EraserPreviewPainter(eraserPx, scheme.outline),
                  ),
                ),
                Slider(
                  value: eraserSize,
                  min: minEraserSize,
                  max: maxEraserSize,
                  onChanged: onEraserChanged,
                  onChangeEnd: onEraserChangeEnd,
                ),
              ]
            : [
                Container(
                  height: 48,
                  // In a dark look, show the ink on paper.
                  decoration: scheme.brightness == Brightness.dark
                      ? BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                        )
                      : null,
                  child: CustomPaint(
                    painter: _WidthPreviewPainter(width, color, pageScale),
                  ),
                ),
                Slider(
                  value: width,
                  min: minPenWidth,
                  max: maxPenWidth,
                  label: width.toStringAsFixed(1),
                  onChanged: onChanged,
                  onChangeEnd: onChangeEnd,
                ),
              ],
      ),
    );
  }
}

/// The size button's icon: a line as thick as the pen, or a circle that
/// grows with the eraser.
class _SizeIcon extends StatelessWidget {
  const _SizeIcon({
    required this.erasing,
    required this.width,
    required this.eraserSize,
    required this.color,
  });

  final bool erasing;
  final double width;
  final double eraserSize;
  final int color;

  @override
  Widget build(BuildContext context) {
    final fg = IconTheme.of(context).color ?? Colors.black;
    // Dark ink would vanish on a dark button.
    final lost =
        Theme.of(context).brightness == Brightness.dark &&
        Color(color).computeLuminance() < 0.1;
    return SizedBox.square(
      dimension: 24,
      child: Center(
        child: erasing
            ? Container(
                width: _eraserIconSize(eraserSize),
                height: _eraserIconSize(eraserSize),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: fg, width: 1.5),
                ),
              )
            : Container(
                width: 22,
                height: (width * 0.8 + 1).clamp(1.5, 10.0),
                decoration: BoxDecoration(
                  color: lost ? fg : Color(color),
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
      ),
    );
  }
}

/// The color button's icon.
class _ColorDot extends StatelessWidget {
  const _ColorDot(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 24,
    height: 24,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2),
      boxShadow: [BoxShadow(color: color, spreadRadius: 1.5)],
    ),
  );
}

Widget _toolIcon(Tool tool) => switch (tool) {
  Tool.pen => const Icon(Icons.edit),
  Tool.eraser => const _EraserIcon(),
  Tool.select => const Icon(Icons.highlight_alt),
  Tool.lasso => const _LassoIcon(),
};

/// A panel the tool menu opens (color, size), with a way back to the ring.
class _MenuPanel extends StatelessWidget {
  const _MenuPanel({
    required this.title,
    required this.onBack,
    required this.child,
  });

  final String title;
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 14, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Back to tools',
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back),
                ),
                Text(title, style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            Padding(padding: const EdgeInsets.only(left: 10), child: child),
          ],
        ),
      ),
    );
  }
}

/// Centers its child on [center], moved as needed to stay inside.
class _CenterAt extends SingleChildLayoutDelegate {
  _CenterAt(this.center);

  final Offset center;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    (center.dx - child.width / 2).clamp(
      0.0,
      math.max(0.0, size.width - child.width),
    ),
    (center.dy - child.height / 2).clamp(
      0.0,
      math.max(0.0, size.height - child.height),
    ),
  );

  @override
  bool shouldRelayout(_CenterAt old) => old.center != center;
}

/// 6–22 px: the size icon grows with the eraser.
double _eraserIconSize(double size) =>
    6 + 16 * (size - minEraserSize) / (maxEraserSize - minEraserSize);

/// The eraser at its real size on screen, over a sample line.
class _EraserPreviewPainter extends CustomPainter {
  _EraserPreviewPainter(this.radius, this.color);

  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.min(this.radius, size.shortestSide / 2 - 1);
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = color.withValues(alpha: 0.18),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_EraserPreviewPainter old) =>
      old.radius != radius || old.color != color;
}

/// A sample squiggle at the chosen width, drawn like a real stroke.
class _WidthPreviewPainter extends CustomPainter {
  _WidthPreviewPainter(this.width, this.color, this.scale);

  final double width;
  final int color;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Stroke(color: color, width: width);
    final w = size.width / scale, h = size.height / scale;
    const n = 60;
    for (var i = 0; i <= n; i++) {
      final t = i / n;
      stroke.add(
        w * (0.08 + 0.84 * t),
        h / 2 + math.sin(t * math.pi * 2) * h * 0.22,
        0.5,
      );
    }
    canvas.save();
    canvas.scale(scale);
    paintStroke(canvas, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WidthPreviewPainter old) =>
      old.width != width || old.color != color || old.scale != scale;
}

/// Material icons have no lasso either.
class _LassoIcon extends StatelessWidget {
  const _LassoIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? Colors.black;
    return SizedBox.square(
      dimension: 24,
      child: CustomPaint(painter: _LassoPainter(color)),
    );
  }
}

/// A loop of rope with a knot and a loose end.
class _LassoPainter extends CustomPainter {
  _LassoPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rope = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2
      ..color = color;
    canvas.drawOval(const Rect.fromLTWH(2.5, 3, 19, 12), rope);
    canvas.drawCircle(const Offset(7, 15), 2, rope);
    canvas.drawPath(
      Path()
        ..moveTo(7, 17)
        ..quadraticBezierTo(7.5, 21, 12, 21.5),
      rope,
    );
  }

  @override
  bool shouldRepaint(_LassoPainter old) => old.color != color;
}

/// Material icons have no eraser, so draw a simple one.
class _EraserIcon extends StatelessWidget {
  const _EraserIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? Colors.black;
    return SizedBox.square(
      dimension: 24,
      child: CustomPaint(painter: _EraserPainter(color)),
    );
  }
}

class _EraserPainter extends CustomPainter {
  _EraserPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-0.7);
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(-10, -5, 20, 10),
      const Radius.circular(2.5),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        const Rect.fromLTWH(-10, -5, 8, 10),
        topLeft: const Radius.circular(2.5),
        bottomLeft: const Radius.circular(2.5),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_EraserPainter old) => old.color != color;
}
