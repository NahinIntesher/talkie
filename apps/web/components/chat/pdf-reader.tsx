'use client';

import { useEffect, useRef, useState } from 'react';
import { ChevronLeft, ChevronRight, Download, ExternalLink, FileText, Loader2, Minus, Plus, RotateCw } from 'lucide-react';
import type { PDFDocumentProxy } from 'pdfjs-dist';
import { Dialog } from '@/components/ui/overlay';

const buttonStyle = 'grid size-10 shrink-0 place-items-center rounded-lg hover:bg-surface-3 focus-visible:outline-2 disabled:opacity-35';

export function PdfReader({ name, url, locale, failed, retry, close }: {
  name: string; url: string | null; locale: 'en' | 'bn'; failed: boolean; retry: () => void; close: () => void;
}) {
  const bn = locale === 'bn';
  const [document, setDocument] = useState<PDFDocumentProxy>();
  const [error, setError] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const [page, setPage] = useState(1);
  const [zoom, setZoom] = useState(1);
  const [width, setWidth] = useState(0);
  const viewport = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const element = viewport.current!;
    const resize = new ResizeObserver(([entry]) => setWidth(entry!.contentRect.width));
    resize.observe(element);
    return () => resize.disconnect();
  }, []);

  useEffect(() => {
    if (!url) return;
    let disposed = false;
    let loading: ReturnType<typeof import('pdfjs-dist')['getDocument']> | undefined;
    void import('pdfjs-dist').then(({ GlobalWorkerOptions, getDocument }) => {
      if (disposed) return;
      GlobalWorkerOptions.workerSrc = '/pdf-engine/pdf.worker.min.mjs';
      loading = getDocument({
        url, enableXfa: false,
        cMapUrl: '/pdf-engine/cmaps/', cMapPacked: true,
        iccUrl: '/pdf-engine/iccs/', standardFontDataUrl: '/pdf-engine/standard_fonts/', wasmUrl: '/pdf-engine/wasm/',
      });
      return loading.promise.then((pdf) => { if (!disposed) setDocument(pdf); });
    }).catch(() => { if (!disposed) setError(true); });
    return () => {
      disposed = true;
      void loading?.destroy().catch(() => {});
    };
  }, [url, attempt]);

  const pages = document?.numPages ?? 0;
  const changePage = (next: number) => {
    setPage(Math.max(1, Math.min(pages, next)));
    viewport.current?.scrollTo(0, 0);
  };
  return <Dialog open title={name} onClose={close} className="h-[92dvh] sm:max-w-[64rem]!">
    <div className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1 border-y border-border bg-surface-2 px-2 py-1.5 sm:px-4">
      <div className="flex items-center">
        <button type="button" className={buttonStyle} disabled={page <= 1} onClick={() => changePage(page - 1)} aria-label={bn ? 'আগের পৃষ্ঠা' : 'Previous page'}><ChevronLeft size={18} /></button>
        <span className="min-w-14 text-center text-xs font-medium tabular-nums" aria-live="polite">{pages > 0 ? `${page} / ${pages}` : '—'}</span>
        <button type="button" className={buttonStyle} disabled={page >= pages} onClick={() => changePage(page + 1)} aria-label={bn ? 'পরের পৃষ্ঠা' : 'Next page'}><ChevronRight size={18} /></button>
      </div>
      <div className="flex items-center">
        <button type="button" className={buttonStyle} disabled={!document || zoom <= 0.5} onClick={() => setZoom(zoom - 0.25)} aria-label={bn ? 'ছোট করুন' : 'Zoom out'}><Minus size={17} /></button>
        <button type="button" disabled={!document} onClick={() => setZoom(1)} className="min-w-12 rounded-lg py-2 text-xs tabular-nums hover:bg-surface-3" aria-label={bn ? 'পৃষ্ঠার প্রস্থে দেখুন' : 'Fit to width'}>{Math.round(zoom * 100)}%</button>
        <button type="button" className={buttonStyle} disabled={!document || zoom >= 2.5} onClick={() => setZoom(zoom + 0.25)} aria-label={bn ? 'বড় করুন' : 'Zoom in'}><Plus size={17} /></button>
      </div>
      <div className="flex items-center">
        {url && <>
          <a className={buttonStyle} href={url} download={name} aria-label={bn ? 'PDF ডাউনলোড করুন' : 'Download PDF'}><Download size={18} /></a>
          <a className={buttonStyle} href={url} target="_blank" rel="noopener noreferrer" aria-label={bn ? 'নতুন ট্যাবে PDF খুলুন' : 'Open PDF in a new tab'}><ExternalLink size={18} /></a>
        </>}
      </div>
    </div>
    <div ref={viewport} className="min-h-0 flex-1 overflow-auto overscroll-contain bg-surface-3 p-3 sm:p-5"
      onKeyDown={(event) => {
        if (!pages || event.target !== event.currentTarget) return;
        if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
          event.preventDefault();
          changePage(page + (event.key === 'ArrowRight' ? 1 : -1));
        }
      }} tabIndex={0}>
      {failed || error ? <div className="grid min-h-full place-content-center justify-items-center gap-3 text-center">
        <FileText className="size-7 text-muted" />
        <p className="text-sm">{bn ? 'PDF প্রিভিউ খোলা যায়নি।' : 'Couldn’t open the PDF preview.'}</p>
        <button type="button" className="flex items-center gap-2 rounded-lg bg-surface px-4 py-2 text-sm"
          onClick={() => { if (failed) retry(); else { setError(false); setDocument(undefined); setAttempt(attempt + 1); } }}>
          <RotateCw size={16} />{bn ? 'আবার চেষ্টা করুন' : 'Try again'}
        </button>
      </div> : document && width > 0 ? (
        <PdfPage key={page} document={document} page={page} width={Math.min(width, 860) * zoom} label={bn ? `পৃষ্ঠা ${page}` : `Page ${page}`}
          onError={() => setError(true)} />
      ) : <div className="grid min-h-full place-content-center justify-items-center gap-3 text-sm text-muted" role="status">
        <Loader2 className="size-6 animate-spin" />{bn ? 'PDF খুলছে' : 'Opening PDF'}
      </div>}
    </div>
  </Dialog>;
}

function PdfPage({ document, page, width, label, onError }: { document: PDFDocumentProxy; page: number; width: number; label: string; onError: () => void }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const renderQueue = useRef<Promise<void>>(Promise.resolve());
  const reportError = useRef(onError);
  reportError.current = onError;
  useEffect(() => {
    const element = canvas.current!;
    let cancelled = false;
    let render: ReturnType<Awaited<ReturnType<PDFDocumentProxy['getPage']>>['render']> | undefined;
    renderQueue.current = renderQueue.current.catch(() => {}).then(async () => {
      const pdfPage = await document.getPage(page);
      if (cancelled) return;
      const fit = pdfPage.getViewport({ scale: 1 });
      const scale = width / fit.width;
      const density = Math.min(window.devicePixelRatio || 1, 2, Math.sqrt(12_000_000 / (fit.width * fit.height * scale * scale)));
      const viewport = pdfPage.getViewport({ scale: scale * density });
      element.width = Math.ceil(viewport.width);
      element.height = Math.ceil(viewport.height);
      element.style.width = `${width}px`;
      element.style.height = `${fit.height * scale}px`;
      render = pdfPage.render({ canvas: element, viewport });
      await render.promise;
    }).catch(() => { if (!cancelled) reportError.current(); });
    return () => { cancelled = true; render?.cancel(); };
  }, [document, page, width]);
  return <div className="mx-auto w-max min-w-0"><canvas ref={canvas} role="img" aria-label={label} className="block bg-white shadow-lg" /></div>;
}
