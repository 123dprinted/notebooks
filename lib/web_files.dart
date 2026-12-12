import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Saves [text] as a file. On iPad this opens the share sheet, where
/// "Save to Files" puts it in iCloud Drive or on the iPad. Elsewhere it
/// falls back to a normal browser download.
///
/// Call it straight from a button press: Safari only allows sharing in
/// response to a tap.
Future<void> saveTextFile(String filename, String text) async {
  const type = 'application/json';
  try {
    final file = web.File(
      [text.toJS].toJS,
      filename,
      web.FilePropertyBag(type: type),
    );
    final data = web.ShareData(files: [file].toJS);
    if (web.window.navigator.canShare(data)) {
      await web.window.navigator.share(data).toDart;
      return;
    }
  } catch (e) {
    // The user closed the share sheet: nothing more to do.
    if (e.toString().contains('AbortError')) return;
    // Sharing files is unsupported here: download instead.
  }

  final blob = web.Blob([text.toJS].toJS, web.BlobPropertyBag(type: type));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  web.document.body!.append(anchor);
  anchor.click();
  anchor.remove();
  Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
}

/// Lets the user choose a text file and returns its contents, or null if
/// they cancel.
Future<String?> pickTextFile() {
  final completer = Completer<String?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.json,application/json';

  input.onchange = (web.Event _) {
    final file = input.files?.item(0);
    if (file == null) {
      if (!completer.isCompleted) completer.complete(null);
      return;
    }
    file.text().toDart.then(
      (value) {
        if (!completer.isCompleted) completer.complete(value.toDart);
      },
      onError: (Object e) {
        if (!completer.isCompleted) completer.completeError(e);
      },
    );
  }.toJS;
  input.addEventListener(
    'cancel',
    (web.Event _) {
      if (!completer.isCompleted) completer.complete(null);
    }.toJS,
  );

  input.click();
  return completer.future;
}

/// Asks the browser not to clear this site's saved data when space is low.
void requestPersistentStorage() {
  try {
    web.window.navigator.storage.persist().toDart.ignore();
  } catch (_) {
    // Not supported: nothing to do.
  }
}

/// Fetches the server's version of every saved app file, then restarts the
/// app with them. Throws, changing nothing, if any can't be fetched.
Future<void> installUpdate() async {
  // The same name as in web/sw.js.
  final cache = await web.window.caches.open('notebooks-v1').toDart;
  final saved = (await cache.keys().toDart).toDart;
  final fresh = await Future.wait([
    for (final file in saved)
      web.window
          .fetch(
            file.url.toJS,
            web.RequestInit(
              cache: 'no-cache',
              // Tells sw.js to stay out of it.
              headers: {'x-update': '1'}.jsify()! as JSObject,
            ),
          )
          .toDart,
  ]);
  for (final (i, res) in fresh.indexed) {
    if (!res.ok && res.status != 404) {
      throw Exception('${saved[i].url}: HTTP ${res.status}');
    }
  }
  for (final (i, res) in fresh.indexed) {
    if (res.ok) {
      await cache.put(saved[i], res).toDart;
    } else {
      await cache.delete(saved[i]).toDart;
    }
  }
  web.window.location.reload();
}

/// Remembers the chosen look in the browser, so the loading screen in
/// `web/index.html` can match it before the app has started.
void rememberUiStyle(String name) {
  try {
    web.window.localStorage
      ..setItem('notebooksUi', name)
      // The key's name from before the app was renamed.
      ..removeItem('classNotesUi');
  } catch (_) {
    // Storage unavailable (e.g. private browsing): the loading screen
    // just uses the classic look.
  }
}
