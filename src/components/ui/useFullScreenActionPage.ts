import { useEffect, useRef } from 'react';
import type { RefObject } from 'react';

function isTopActionPage(page: HTMLElement): boolean {
  const pages = Array.from(document.querySelectorAll<HTMLElement>(
    '.rent-details-backdrop, .rent-finance-action-backdrop, .owner-full-screen-action-backdrop',
  ));
  const topPage = pages.reduce<HTMLElement | null>((top, candidate) => {
    if (!top) return candidate;
    const topZIndex = Number.parseInt(window.getComputedStyle(top).zIndex, 10) || 0;
    const candidateZIndex = Number.parseInt(window.getComputedStyle(candidate).zIndex, 10) || 0;
    return candidateZIndex >= topZIndex ? candidate : top;
  }, null);
  return topPage === page;
}

export function useFullScreenActionPage<T extends HTMLElement>(
  pageRef: RefObject<T | null>,
  onClose: () => void,
) {
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;

  useEffect(() => {
    const page = pageRef.current;
    if (!page) return;

    const previousOverflow = document.body.style.overflow;
    const previouslyFocused = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    document.body.style.overflow = 'hidden';
    const focusFrame = window.requestAnimationFrame(() => {
      if (!isTopActionPage(page)) return;
      page.querySelector<HTMLButtonElement>('header button[aria-label="Close"]')?.focus();
    });
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key !== 'Escape') return;
      if (!isTopActionPage(page)) return;
      event.preventDefault();
      onCloseRef.current();
    };
    window.addEventListener('keydown', closeOnEscape);
    return () => {
      window.cancelAnimationFrame(focusFrame);
      window.removeEventListener('keydown', closeOnEscape);
      document.body.style.overflow = previousOverflow;
      if (previouslyFocused?.isConnected) previouslyFocused.focus();
    };
  }, [pageRef]);
}
