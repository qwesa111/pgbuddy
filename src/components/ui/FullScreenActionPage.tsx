import React, { useCallback, useEffect, useId, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { ArrowLeft, X } from 'lucide-react';
import { SplitBlurText } from './AnimationAndSkeleton';
import { useFullScreenActionPage } from './useFullScreenActionPage';
import './FullScreenActionPage.css';

export function FullScreenActionPage({
  title,
  backButton = false,
  description,
  closing = false,
  closeDisabled = false,
  stackLevel = 0,
  className = '',
  footer,
  onClose,
  children,
}: {
  title: string;
  backButton?: boolean;
  description?: string;
  closing?: boolean;
  closeDisabled?: boolean;
  stackLevel?: number;
  className?: string;
  footer?: React.ReactNode | ((close: () => void) => React.ReactNode);
  onClose: () => void;
  children: React.ReactNode;
}) {
  const pageRef = useRef<HTMLDivElement>(null);
  const onCloseRef = useRef(onClose);
  const closeDisabledRef = useRef(closeDisabled);
  const closeTimerRef = useRef<number | null>(null);
  const [internalClosing, setInternalClosing] = useState(false);
  const isClosingRef = useRef(false);
  const isClosing = closing || internalClosing;
  const titleId = useId();
  onCloseRef.current = onClose;
  closeDisabledRef.current = closeDisabled || closing;
  const closePage = useCallback(() => {
    if (closeDisabledRef.current || isClosingRef.current) return;
    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (reducedMotion) {
      onCloseRef.current();
      return;
    }
    isClosingRef.current = true;
    setInternalClosing(true);
    closeTimerRef.current = window.setTimeout(() => onCloseRef.current(), 260);
  }, []);
  useFullScreenActionPage(pageRef, closePage);
  useEffect(() => () => {
    if (closeTimerRef.current !== null) window.clearTimeout(closeTimerRef.current);
  }, []);

  return createPortal(
    <div
      ref={pageRef}
      className={`owner-full-screen-action-backdrop ${isClosing ? 'is-closing' : ''}`}
      style={{ zIndex: 1200 + stackLevel * 2 }}
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) closePage();
      }}
    >
      <section
        className={`owner-full-screen-action ${className} ${footer ? 'has-footer' : ''} ${isClosing ? 'is-closing' : ''}`}
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleId}
        onKeyDown={(event) => {
          if (event.key !== 'Tab') return;
          const controls = Array.from(event.currentTarget.querySelectorAll<HTMLElement>(
            'button:not(:disabled), input:not(:disabled), textarea:not(:disabled), select:not(:disabled), a[href], [tabindex="0"]',
          )).filter((element) => element.getClientRects().length > 0);
          const first = controls[0];
          const last = controls[controls.length - 1];
          if (!first) {
            event.preventDefault();
          } else if (event.shiftKey && document.activeElement === first) {
            event.preventDefault();
            last.focus();
          } else if (!event.shiftKey && document.activeElement === last) {
            event.preventDefault();
            first.focus();
          }
        }}
      >
        <header className="owner-full-screen-action-header">
          <span aria-hidden="true" />
          <div>
            <SplitBlurText id={titleId} as="h2" text={title} />
            {description && <p>{description}</p>}
          </div>
          <button type="button" aria-label={backButton ? "Back" : "Close"} disabled={closeDisabled || isClosing} onClick={closePage}>
            {backButton ? <ArrowLeft size={22} aria-hidden="true" /> : <X size={22} aria-hidden="true" />}
          </button>
        </header>
        <div className="owner-full-screen-action-body">{children}</div>
        {footer && (
          <footer className="owner-full-screen-action-footer">
            {typeof footer === 'function' ? footer(closePage) : footer}
          </footer>
        )}
      </section>
    </div>,
    document.body,
  );
}
