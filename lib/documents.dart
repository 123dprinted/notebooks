// Documents (PDFs) attached to a notebook, such as a review downloaded from
// Canvas: kept beside the pages in a viewer (`document_panel.dart`) and read
// by Claude when a page's chat sends them along. Reading and drawing PDFs
// needs the browser (pdf.js, see `pdf_web.dart`), so the app works through
// [DocumentTools] and the rest stays testable on the Dart VM.

import 'dart:typed_data';
import 'dart:ui' as ui;

/// The largest PDF that can be attached. The server takes requests up to
/// 32 MB, and the file goes as base64 (a third bigger).
const maxDocumentBytes = 18 * 1024 * 1024;

/// Claude reads PDFs of up to 600 pages.
const maxDocumentPages = 600;

/// A file the student picked.
typedef PickedFile = ({String name, Uint8List bytes});

/// An open PDF.
abstract interface class PdfFile {
  int get pageCount;

  /// The size of page [index] (from 0), in PDF points.
  Future<ui.Size> pageSize(int index);

  /// Draws page [index] (from 0) [width] pixels wide, on white.
  Future<ui.Image> render(int index, int width);

  void dispose();
}

abstract interface class DocumentTools {
  /// Lets the student pick a PDF; null if they cancel.
  Future<PickedFile?> pickPdf();

  /// Opens a PDF; throws a [DocumentException] if it can't be read.
  Future<PdfFile> open(Uint8List bytes);
}

class DocumentException implements Exception {
  const DocumentException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// "Review 3.pdf" → "Review 3".
String documentTitle(String fileName) {
  final name = fileName.trim();
  final dot = name.lastIndexOf('.');
  final bare = dot > 0 && name.substring(dot).toLowerCase() == '.pdf'
      ? name.substring(0, dot)
      : name;
  return bare.isEmpty ? 'Document' : bare;
}

/// 1536 → "2 KB", 3.2e6 → "3.1 MB".
String formatBytes(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
