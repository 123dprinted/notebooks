import 'package:material_ui/material_ui.dart';

import 'ai.dart';
import 'ai_server.dart';
import 'app_theme.dart';
import 'home_screen.dart';
import 'storage.dart';
import 'sync.dart';
import 'web_files.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = NoteStore();
  await store.init();
  requestPersistentStorage();
  // Syncs with the Class Notes server when the app is served by it (see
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
  // API key). Without a Class Notes server it falls back to the placeholder.
  final ai = ServerAiHelper(baseUri: Uri.base)..check();
  runApp(ClassNotesApp(store: store, sync: sync, uiStyle: uiStyle, ai: ai));
}

class ClassNotesApp extends StatelessWidget {
  const ClassNotesApp({
    super.key,
    required this.store,
    required this.uiStyle,
    this.sync,
    this.ai = const PlaceholderAiHelper(),
  });

  final NoteStore store;
  final SyncService? sync;
  final ValueNotifier<UiStyle> uiStyle;
  final AiHelper ai;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: uiStyle,
      builder: (context, style, _) => MaterialApp(
        title: 'Class Notes',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(style),
        home: HomeScreen(store: store, sync: sync, uiStyle: uiStyle, ai: ai),
      ),
    );
  }
}
