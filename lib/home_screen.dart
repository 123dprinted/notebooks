import 'package:material_ui/material_ui.dart';

import 'ai.dart';
import 'app_theme.dart';
import 'models.dart';
import 'notebook_screen.dart';
import 'pdf_web.dart';
import 'painting.dart';
import 'storage.dart';
import 'sync.dart';
import 'update.dart';
import 'web_files.dart';

const coverColors = <int>[
  0xFF3F51B5, // indigo
  0xFF1E88E5, // blue
  0xFF00897B, // teal
  0xFF43A047, // green
  0xFFF9A825, // yellow
  0xFFEF6C00, // orange
  0xFFE53935, // red
  0xFF8E24AA, // purple
  0xFF6D4C41, // brown
  0xFF546E7A, // slate
];

/// Reads and shows attached PDFs (one for the whole app, so pdf.js loads
/// once).
final _documentTools = WebDocumentTools();

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.store,
    this.sync,
    this.uiStyle,
    this.ai = const PlaceholderAiHelper(),
    this.updates,
  });

  final NoteStore store;
  final SyncService? sync;
  final ValueNotifier<UiStyle>? uiStyle;
  final AiHelper ai;
  final UpdateChecker? updates;

  Future<void> _create(BuildContext context) async {
    final result = await showDialog<_NotebookDetails>(
      context: context,
      builder: (_) => const _NotebookDialog(),
    );
    if (result == null || !context.mounted) return;
    final notebook = await store.createNotebook(
      name: result.name,
      color: result.color,
      paper: result.paper,
    );
    if (context.mounted) _open(context, notebook);
  }

  void _open(BuildContext context, Notebook notebook) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NotebookScreen(
          store: store,
          notebook: notebook,
          ai: ai,
          documents: _documentTools,
          syncNow: sync?.syncNow,
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, Notebook notebook) async {
    final result = await showDialog<_NotebookDetails>(
      context: context,
      builder: (_) => _NotebookDialog(
        initial: _NotebookDetails(
          notebook.name,
          notebook.color,
          notebook.paper,
        ),
      ),
    );
    if (result == null) return;
    notebook
      ..name = result.name
      ..color = result.color
      ..paper = result.paper;
    await store.saveNotebook(notebook);
  }

  Future<void> _delete(BuildContext context, Notebook notebook) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${notebook.name}"?'),
        content: Text(
          'All ${notebook.pageIds.length} '
          '${notebook.pageIds.length == 1 ? 'page' : 'pages'} will be '
          'deleted${sync?.state.value == SyncState.unavailable ? ' from this iPad' : ', on all your devices'}. '
          'This can\'t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await store.deleteNotebook(notebook);
  }

  void _showBackup(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => _BackupDialog(store: store),
    );
  }

  @override
  Widget build(BuildContext context) {
    final terminal = Look.of(context).terminal;
    return Scaffold(
      appBar: AppBar(
        title: Text(terminal ? '~/notebooks' : 'Notebooks'),
        actions: [
          if (updates case final updates?) _UpdateButton(updates: updates),
          if (sync case final sync?) _SyncIndicator(sync: sync),
          if (uiStyle case final uiStyle?) _LookMenu(uiStyle: uiStyle),
          TextButton.icon(
            onPressed: () => _showBackup(context),
            icon: const Icon(Icons.backup),
            label: const Text('Backup'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context),
        icon: const Icon(Icons.add),
        label: const Text('New notebook'),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final notebooks = store.notebooks;
          if (notebooks.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.auto_stories,
                    size: 64,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No notebooks yet',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text('Make one for each class to get started.'),
                ],
              ),
            );
          }
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 100),
            gridDelegate: terminal
                ? const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 360,
                    mainAxisExtent: 104,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  )
                : const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    childAspectRatio: 0.72,
                    crossAxisSpacing: 24,
                    mainAxisSpacing: 24,
                  ),
            itemCount: notebooks.length,
            itemBuilder: (context, i) {
              final nb = notebooks[i];
              if (terminal) {
                return _NotebookRow(
                  notebook: nb,
                  onOpen: () => _open(context, nb),
                  onEdit: () => _edit(context, nb),
                  onDelete: () => _delete(context, nb),
                );
              }
              return _NotebookCover(
                notebook: nb,
                onOpen: () => _open(context, nb),
                onEdit: () => _edit(context, nb),
                onDelete: () => _delete(context, nb),
              );
            },
          );
        },
      ),
    );
  }
}

/// Shows up when the server has a newer version of the app; tapping it
/// installs that and restarts the app.
class _UpdateButton extends StatefulWidget {
  const _UpdateButton({required this.updates});

  final UpdateChecker updates;

  @override
  State<_UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<_UpdateButton> {
  bool _busy = false;

  Future<void> _install() async {
    setState(() => _busy = true);
    try {
      await installUpdate();
      // The app restarts now.
    } catch (e) {
      debugPrint('Update failed: $e');
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Couldn\'t download the update. Check your connection and try '
            'again.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: widget.updates.available,
      builder: (context, available, _) => available
          ? Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                onPressed: _busy ? null : _install,
                icon: const Icon(Icons.system_update_alt),
                label: Text(_busy ? 'Updating…' : 'Update app'),
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}

/// Switches between the app's looks (see `app_theme.dart`).
class _LookMenu extends StatelessWidget {
  const _LookMenu({required this.uiStyle});

  final ValueNotifier<UiStyle> uiStyle;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<UiStyle>(
      tooltip: 'Look',
      icon: const Icon(Icons.palette_outlined),
      initialValue: uiStyle.value,
      onSelected: (style) => uiStyle.value = style,
      itemBuilder: (_) => [
        for (final style in UiStyle.values)
          CheckedPopupMenuItem(
            value: style,
            checked: style == uiStyle.value,
            child: Text(style.label),
          ),
      ],
    );
  }
}

/// A cloud icon showing whether notes are on the server. Tap to sync now.
class _SyncIndicator extends StatelessWidget {
  const _SyncIndicator({required this.sync});

  final SyncService sync;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SyncState>(
      valueListenable: sync.state,
      builder: (context, state, _) {
        final (icon, message) = switch (state) {
          SyncState.unavailable => (null, ''),
          SyncState.syncing => (Icons.cloud_sync, 'Syncing…'),
          SyncState.synced => (Icons.cloud_done, 'All notes are on the server'),
          SyncState.offline => (
            Icons.cloud_off,
            'Can\'t reach the server. Changes are saved here and will sync '
                'when it\'s back.',
          ),
        };
        if (icon == null) return const SizedBox.shrink();
        return IconButton(
          tooltip: message,
          onPressed: sync.sync,
          icon: Icon(icon),
        );
      },
    );
  }
}

class _NotebookCover extends StatelessWidget {
  const _NotebookCover({
    required this.notebook,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final Notebook notebook;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final color = Color(notebook.color);
    final onColor = color.computeLuminance() > 0.5
        ? Colors.black87
        : Colors.white;
    final pages = notebook.pageIds.length;
    return Material(
      color: color,
      elevation: 3,
      borderRadius: const BorderRadius.horizontal(
        left: Radius.circular(4),
        right: Radius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onEdit,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Spine
            Container(width: 14, color: Colors.black.withValues(alpha: 0.18)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 4, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Align(
                      alignment: Alignment.topRight,
                      child: PopupMenuButton<String>(
                        tooltip: 'Notebook options',
                        iconColor: onColor,
                        onSelected: (choice) =>
                            choice == 'edit' ? onEdit() : onDelete(),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text('Rename / change paper'),
                          ),
                          PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        notebook.name,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w600,
                              // The label is white in every look.
                              color: Colors.black87,
                            ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '$pages ${pages == 1 ? 'page' : 'pages'} · '
                      '${notebook.paper.label}',
                      style: TextStyle(color: onColor, fontSize: 12),
                    ),
                    Text(
                      'Edited ${_ago(notebook.updatedAt)}',
                      style: TextStyle(
                        color: onColor.withValues(alpha: 0.8),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _ago(int millis) {
    final then = DateTime.fromMillisecondsSinceEpoch(millis);
    final diff = DateTime.now().difference(then);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes} min ago';
    if (diff.inDays < 1) return '${diff.inHours} h ago';
    if (diff.inDays < 7) {
      return '${diff.inDays} ${diff.inDays == 1 ? 'day' : 'days'} ago';
    }
    return '${then.month}/${then.day}/${then.year}';
  }
}

/// A notebook in the Terminal look: a flat card with a colored edge, like
/// an embed in Discord.
class _NotebookRow extends StatelessWidget {
  const _NotebookRow({
    required this.notebook,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final Notebook notebook;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final pages = notebook.pageIds.length;
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: BorderSide(color: scheme.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onEdit,
        hoverColor: scheme.onSurface.withValues(alpha: 0.04),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: Color(notebook.color)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '> ',
                            style: TextStyle(color: scheme.primary),
                          ),
                          TextSpan(text: notebook.name),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '$pages ${pages == 1 ? 'page' : 'pages'} · '
                      '${notebook.paper.label.toLowerCase()}',
                      style: muted,
                    ),
                    Text(
                      'edited ${_NotebookCover._ago(notebook.updatedAt)}',
                      style: muted,
                    ),
                  ],
                ),
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Notebook options',
              iconColor: scheme.onSurfaceVariant,
              onSelected: (choice) => choice == 'edit' ? onEdit() : onDelete(),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'edit',
                  child: Text('Rename / change paper'),
                ),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _NotebookDetails {
  const _NotebookDetails(this.name, this.color, this.paper);
  final String name;
  final int color;
  final PaperStyle paper;
}

class _NotebookDialog extends StatefulWidget {
  const _NotebookDialog({this.initial});

  final _NotebookDetails? initial;

  @override
  State<_NotebookDialog> createState() => _NotebookDialogState();
}

class _NotebookDialogState extends State<_NotebookDialog> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late int _color = widget.initial?.color ?? coverColors.first;
  late PaperStyle _paper = widget.initial?.paper ?? PaperStyle.ruled;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, _NotebookDetails(name, _color, _paper));
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.initial != null;
    return AlertDialog(
      title: Text(editing ? 'Edit notebook' : 'New notebook'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              autofocus: !editing,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. Biology 101',
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 20),
            Text('Cover', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in coverColors)
                  InkResponse(
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: c == _color
                            ? Border.all(color: Colors.white, width: 3)
                            : null,
                        boxShadow: c == _color
                            ? [BoxShadow(color: Color(c), spreadRadius: 2)]
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text('Paper', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final style in PaperStyle.values)
                  _PaperChoice(
                    style: style,
                    selected: style == _paper,
                    onTap: () => setState(() => _paper = style),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _name.text.trim().isEmpty ? null : _submit,
          child: Text(editing ? 'Save' : 'Create'),
        ),
      ],
    );
  }
}

class _PaperChoice extends StatelessWidget {
  const _PaperChoice({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final PaperStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 78,
            height: 100,
            decoration: BoxDecoration(
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
              borderRadius: BorderRadius.circular(4),
            ),
            clipBehavior: Clip.antiAlias,
            child: CustomPaint(painter: _PaperPreview(style)),
          ),
          const SizedBox(height: 4),
          Text(style.label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _PaperPreview extends CustomPainter {
  _PaperPreview(this.style);
  final PaperStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    // Show the top-left corner of a page at a readable size.
    canvas.scale(size.width / 300);
    paintPaper(canvas, style);
  }

  @override
  bool shouldRepaint(_PaperPreview old) => old.style != style;
}

class _BackupDialog extends StatelessWidget {
  const _BackupDialog({required this.store});

  final NoteStore store;

  String _filename() {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'notebooks-backup-${now.year}-${two(now.month)}-${two(now.day)}.json';
  }

  Future<void> _import(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final text = await pickTextFile();
    if (text == null) return;
    final List<(Notebook, List<NotebookPage>)> items;
    try {
      items = NoteStore.parseBackup(text);
    } on FormatException {
      messenger.showSnackBar(
        const SnackBar(content: Text('That file isn\'t a Notebooks backup.')),
      );
      return;
    }
    if (!context.mounted) return;
    final names = items.map((e) => e.$1.name).join(', ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Restore ${items.length} '
          '${items.length == 1 ? 'notebook' : 'notebooks'}?',
        ),
        content: Text(
          '$names\n\nNotebooks already on this iPad that are also in the '
          'backup will be replaced by the backup\'s copy. Others are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await store.importBackup(items);
    navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Restored ${items.length} '
          '${items.length == 1 ? 'notebook' : 'notebooks'}.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Backup'),
      content: const SizedBox(
        width: 440,
        child: Text(
          'Your notebooks are saved only on this iPad. Save a backup now and '
          'then, choosing "Save to Files" (iCloud Drive is a good place), so '
          'you can get them back if Safari clears its data or you switch '
          'devices.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        OutlinedButton.icon(
          onPressed: () => _import(context),
          icon: const Icon(Icons.upload_file),
          label: const Text('Restore from file'),
        ),
        FilledButton.icon(
          // Called straight from the tap: Safari requires that for sharing.
          onPressed: () => saveTextFile(_filename(), store.exportJson()),
          icon: const Icon(Icons.download),
          label: const Text('Save backup'),
        ),
      ],
    );
  }
}
