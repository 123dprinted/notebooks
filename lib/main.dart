import 'package:material_ui/material_ui.dart';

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
  runApp(ClassNotesApp(store: store, sync: sync));
}

class ClassNotesApp extends StatelessWidget {
  const ClassNotesApp({super.key, required this.store, this.sync});

  final NoteStore store;
  final SyncService? sync;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Class Notes',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3F51B5)),
      ),
      home: HomeScreen(store: store, sync: sync),
    );
  }
}
