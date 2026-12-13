// Picks and draws PDFs in the browser with pdf.js, bundled in web/pdfjs
// (see notebooks_pdf.mjs there). Web only: tests run on the Dart VM and
// must not import this.

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:web/web.dart' as web;

import 'documents.dart';

extension type _Bridge(JSObject _) implements JSObject {
  external JSPromise<_Doc> open(JSUint8Array bytes);
  external JSPromise<JSArray<JSNumber>> pageSize(_Doc doc, int n);
  external JSPromise<JSAny> render(_Doc doc, int n, int width);
}

extension type _Doc(JSObject _) implements JSObject {
  external int get numPages;
  external JSPromise<JSAny?> destroy();
}

class WebDocumentTools implements DocumentTools {
  Future<_Bridge>? _bridge;

  Future<_Bridge> _load() => _bridge ??= importModule(
    Uri.base.resolve('pdfjs/notebooks_pdf.mjs').toString().toJS,
  ).toDart.then((module) => module as _Bridge);

  @override
  Future<PickedFile?> pickPdf() {
    final completer = Completer<PickedFile?>();
    final input = web.HTMLInputElement()
      ..type = 'file'
      ..accept = '.pdf,application/pdf';
    input.onchange = (web.Event _) {
      final file = input.files?.item(0);
      if (file == null) {
        if (!completer.isCompleted) completer.complete(null);
        return;
      }
      file.arrayBuffer().toDart.then(
        (buffer) {
          if (!completer.isCompleted) {
            completer.complete((
              name: file.name,
              bytes: buffer.toDart.asUint8List(),
            ));
          }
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

  @override
  Future<PdfFile> open(Uint8List bytes) async {
    final _Bridge bridge;
    try {
      bridge = await _load();
    } catch (e) {
      throw const DocumentException(
        'The PDF viewer couldn\'t load. Connect to the server once so it '
        'can be saved for offline use.',
      );
    }
    try {
      final doc = await bridge.open(bytes.toJS).toDart;
      return _WebPdf(bridge, doc);
    } catch (e) {
      final text = e.toString();
      throw DocumentException(
        text.contains('Password')
            ? 'This PDF is protected by a password. Save an unprotected '
                  'copy and attach that.'
            : 'This file couldn\'t be read as a PDF.',
      );
    }
  }
}

class _WebPdf implements PdfFile {
  _WebPdf(this._bridge, this._doc);

  final _Bridge _bridge;
  final _Doc _doc;

  @override
  int get pageCount => _doc.numPages;

  @override
  Future<ui.Size> pageSize(int index) async {
    final size = (await _bridge.pageSize(_doc, index + 1).toDart).toDart;
    return ui.Size(size[0].toDartDouble, size[1].toDartDouble);
  }

  @override
  Future<ui.Image> render(int index, int width) async {
    final bitmap = await _bridge.render(_doc, index + 1, width).toDart;
    return ui_web.createImageFromImageBitmap(bitmap);
  }

  @override
  void dispose() {
    _doc.destroy().toDart.ignore();
  }
}
