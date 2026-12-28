import React, { useEffect, useId, useRef } from 'react';
import { createPortal } from 'react-dom';
import { X } from 'lucide-react';

/** Native modal behavior supplies focus trapping and makes the background inert. */
export function PropertyDialog({ title, description, children, footer, onClose, busy = false, wide = false }: {
  title: string; description: string; children: React.ReactNode; footer?: React.ReactNode;
  onClose: () => void; busy?: boolean; wide?: boolean;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const titleId = useId();
  const descriptionId = useId();
  useEffect(() => {
    const element = ref.current;
    const trigger = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    element?.showModal();
    return () => { element?.close(); if (trigger?.isConnected) trigger.focus(); };
  }, []);
  return createPortal(
    <dialog ref={ref} aria-labelledby={titleId} aria-describedby={descriptionId} aria-busy={busy}
      onCancel={(event) => { event.preventDefault(); if (!busy) onClose(); }}
      onKeyDown={(event) => {
        if (event.key !== 'Tab') return;
        const controls = Array.from(event.currentTarget.querySelectorAll<HTMLElement>('button:not(:disabled), input:not(:disabled), textarea:not(:disabled), select:not(:disabled), a[href], [tabindex="0"]'))
          .filter((element) => element.getClientRects().length > 0);
        const first = controls[0]; const last = controls[controls.length - 1];
        if (!first) { event.preventDefault(); return; }
        if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last.focus(); }
        else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first.focus(); }
      }}
      className={`m-auto w-[calc(100%_-_1rem)] max-h-[calc(100dvh_-_1rem)] overflow-hidden rounded-2xl border border-slate-200 bg-white p-0 text-slate-900 shadow-2xl backdrop:bg-slate-950/60 dark:border-slate-700 dark:bg-[#111827] dark:text-slate-100 ${wide ? 'max-w-6xl' : 'max-w-xl'}`}>
      <div className="flex max-h-[calc(100dvh_-_1rem)] min-w-0 flex-col">
        <header className="flex shrink-0 items-start justify-between gap-3 border-b border-slate-200 px-4 py-4 dark:border-slate-700 sm:px-6">
          <div className="min-w-0"><h2 id={titleId} tabIndex={-1} className="break-words text-lg font-semibold outline-none">{title}</h2>
            <p id={descriptionId} className="mt-1 break-words text-sm text-slate-500 dark:text-slate-400">{description}</p></div>
          <button type="button" autoFocus disabled={busy} onClick={onClose} aria-label="Close dialog"
            className="grid size-11 shrink-0 place-items-center rounded-lg hover:bg-slate-100 disabled:opacity-40 dark:hover:bg-slate-800"><X className="size-5" /></button>
        </header>
        <div className="min-h-0 overflow-y-auto overscroll-contain break-words px-4 py-5 sm:px-6">{children}</div>
        {footer && <footer className="flex shrink-0 flex-col-reverse gap-2 border-t border-slate-200 bg-slate-50 px-4 py-4 dark:border-slate-700 dark:bg-slate-900 sm:flex-row sm:justify-end sm:px-6">{footer}</footer>}
      </div>
    </dialog>, document.body,
  );
}

export const propertyDialogButton = 'min-h-11 rounded-lg border border-slate-300 px-4 py-2 text-sm font-semibold disabled:opacity-50 dark:border-slate-600';
