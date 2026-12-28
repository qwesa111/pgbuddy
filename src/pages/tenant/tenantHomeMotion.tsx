import React, { createContext, useContext, useEffect, useRef, useState } from 'react';

export const HomeEntranceContext = createContext(0);

/** Observe a buffered viewport: only hide after the entire section has left it. */
export function HomeSection({ delay = 0, children, className = '', ...props }: React.ComponentProps<'section'> & { delay?: number }) {
  const ref = useRef<HTMLElement>(null);
  const enteredAt = useContext(HomeEntranceContext);
  const [visible, setVisible] = useState(true);
  const [entrance, setEntrance] = useState(true);
  const [remaining] = useState(() => Math.max(0, delay - (performance.now() - enteredAt)));
  useEffect(() => {
    const element = ref.current;
    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
    if (!element || reduced.matches || !('IntersectionObserver' in window)) return;
    const observer = new IntersectionObserver(([entry]) => {
      setVisible(entry.isIntersecting);
    }, { rootMargin: '48px 0px', threshold: 0 });
    observer.observe(element);
    const timer = window.setTimeout(() => setEntrance(false), remaining + 500);
    return () => { observer.disconnect(); window.clearTimeout(timer); };
    // Entrance timing belongs to this mount, never to live data updates.
  }, []);
  return <section {...props} ref={ref}
    className={`${className} home-reveal ${visible ? 'is-visible' : ''} ${entrance ? 'is-entering' : ''}`}
    style={{ ...props.style, '--home-delay': `${remaining}ms` } as React.CSSProperties}>
    {children}
  </section>;
}

export function HomeText({ children }: { children: string | null | undefined }) {
  const text = typeof children === 'string' ? children : '';
  return <span className="home-text" aria-label={text}>
    {text.split(/(\s+)/).map((word, index) => <span aria-hidden="true" key={index}
      style={{ '--word-delay': `${Math.min(index, 10) * 25}ms` } as React.CSSProperties}>{word}</span>)}
  </span>;
}
