import React, { useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';
import { LoaderCircle, Trash2 } from 'lucide-react';
import type { OnboardingRow } from './onboardingApi';

export function DeleteTenantDraftDialog({ draft, busy, error, onClose, onConfirm }: {
  draft: OnboardingRow | null; busy: boolean; error: string; onClose: () => void; onConfirm: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    if (!draft) return;
    const element = dialog.current;
    const previous = document.activeElement as HTMLElement | null;
    element?.showModal();
    return () => { element?.close(); previous?.focus(); };
  }, [draft]);
  if (!draft) return null;
  return createPortal(<dialog ref={dialog} className="owner-draft-dialog" aria-labelledby="delete-draft-title" aria-describedby="delete-draft-description" onCancel={event => { event.preventDefault(); if (!busy) onClose(); }}>
    <div className="owner-delete-icon"><Trash2 size={25} /></div>
    <h2 id="delete-draft-title">Delete this draft?</h2>
    <p id="delete-draft-description">This unfinished tenant application will be permanently removed. This action cannot be undone.</p>
    <div className="owner-delete-identity"><strong>{draft.fullName || 'Unfinished draft'}</strong>{draft.propertyName && <span>{draft.propertyName}</span>}</div>
    {error && <p role="alert" className="on-error">{error}</p>}
    <div className="owner-delete-actions"><button type="button" disabled={busy} onClick={onClose} autoFocus>Cancel</button><button type="button" disabled={busy} className="owner-delete-confirm" onClick={onConfirm}>{busy && <LoaderCircle size={17} className="animate-spin" />}{busy ? 'Deleting…' : 'Delete Draft'}</button></div>
  </dialog>, document.body);
}
