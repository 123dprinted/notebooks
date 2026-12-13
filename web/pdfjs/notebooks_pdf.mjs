// The app's bridge to pdf.js (Mozilla, Apache 2.0; see LICENSE), used by
// lib/pdf_web.dart to show attached PDFs. Everything pdf.js needs is in this
// folder, so it works offline once the service worker has saved it.
import * as pdfjs from './pdf.min.mjs';

const here = (path) => new URL(path, import.meta.url).href;
pdfjs.GlobalWorkerOptions.workerSrc = here('./pdf.worker.min.mjs');

// Opens a PDF from its bytes (a Uint8Array); resolves to the document.
export function open(bytes) {
  return pdfjs.getDocument({
    // The worker takes the buffer it is given: pass a copy.
    data: bytes.slice(),
    standardFontDataUrl: here('./standard_fonts/'),
    wasmUrl: here('./wasm/'),
    isEvalSupported: false,
    enableXfa: false,
  }).promise;
}

// Page n's size (from 1) in PDF points, as [width, height].
export async function pageSize(doc, n) {
  const page = await doc.getPage(n);
  const { width, height } = page.getViewport({ scale: 1 });
  return [width, height];
}

// Draws page n (from 1) `width` pixels wide on white; resolves to an
// ImageBitmap.
export async function render(doc, n, width) {
  const page = await doc.getPage(n);
  const base = page.getViewport({ scale: 1 });
  const viewport = page.getViewport({ scale: width / base.width });
  const canvas = document.createElement('canvas');
  canvas.width = Math.max(1, Math.round(viewport.width));
  canvas.height = Math.max(1, Math.round(viewport.height));
  try {
    await page.render({
      canvas,
      canvasContext: canvas.getContext('2d'),
      viewport,
      background: 'white',
    }).promise;
    return await createImageBitmap(canvas);
  } finally {
    page.cleanup();
    // Safari keeps a canvas's memory until it is shrunk.
    canvas.width = canvas.height = 0;
  }
}
