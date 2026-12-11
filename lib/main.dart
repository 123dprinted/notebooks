import 'package:material_ui/material_ui.dart';

import 'home_screen.dart';
import 'storage.dart';
import 'web_files.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = NoteStore();
  await store.init();
  requestPersistentStorage();
  runApp(ClassNotesApp(store: store));
}

class ClassNotesApp extends StatelessWidget {
  const ClassNotesApp({super.key, required this.store});

  final NoteStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Class Notes',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3F51B5)),
      ),
      home: HomeScreen(store: store),
    );
  }
}
