import 'package:material_ui/material_ui.dart';

import 'ai.dart';
import 'ai_server.dart';
import 'app_theme.dart';
import 'home_screen.dart';
import 'storage.dart';
import 'sync.dart';
import 'update.dart';
import 'web_files.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = NoteStore();
  await store.init();
  requestPersistentStorage();
  // Syncs with the Notebooks server when the app is served by it (see
  // server/); elsewhere notes simply stay on this device.
  final sync = SyncService(store, baseUri: Uri.base)..start();
  AppLifecycleListener(onResume: sync.sync);
  final uiStyle = ValueNotifier(
    UiStyle.fromName(store.setting<String?>('uiStyle', null)),
  );
  rememberUiStyle(uiStyle.value.name);
  uiStyle.addListener(() {
    store.setSetting('uiStyle', uiStyle.value.name);
    rememberUiStyle(uiStyle.value.name);
  });
  // "Ask AI" about a selection: Claude, through the server (which holds the
  // API key), or a local model if the server has one and it was chosen in
  // the chat's menu. Without a Notebooks server it falls back to the placeholder.
  final ai = ServerAiHelper(
    baseUri: Uri.base,
    model: store.setting<String>('aiModel', ServerAiHelper.claudeId),
    onModelChanged: (id) => store.setSetting('aiModel', id),
    localName: store.setting<String?>('aiLocalName', null),
    onLocalChanged: (name) => store.setSetting('aiLocalName', name ?? false),
    localContext: store.setting<int?>('aiLocalContext', null),
    onLocalContext: (tokens) => store.setSetting('aiLocalContext', tokens),
  )..check();
  AppLifecycleListener(onResume: ai.check);
  final updates = UpdateChecker(baseUri: Uri.base)..start();
  AppLifecycleListener(onResume: updates.check);
  runApp(
    NotebooksApp(
      store: store,
      sync: sync,
      uiStyle: uiStyle,
      ai: ai,
      updates: updates,
    ),
  );
}

class NotebooksApp extends StatelessWidget {
  const NotebooksApp({
    super.key,
    required this.store,
    required this.uiStyle,
    this.sync,
    this.ai = const PlaceholderAiHelper(),
    this.updates,
  });

  final NoteStore store;
  final SyncService? sync;
  final ValueNotifier<UiStyle> uiStyle;
  final AiHelper ai;
  final UpdateChecker? updates;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: uiStyle,
      builder: (context, style, _) => MaterialApp(
        title: 'Notebooks',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(style),
        home: HomeScreen(
          store: store,
          sync: sync,
          uiStyle: uiStyle,
          ai: ai,
          updates: updates,
        ),
      ),
    );
  }
}
