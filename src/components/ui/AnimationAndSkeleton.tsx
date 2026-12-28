import React, { useEffect, useRef, useState } from 'react';

export const ANIMATION_TIMING = {
  fast: 140,
  standard: 260,
  page: 450,
  card: 420,
  counter: 800,
  progress: 1100,
  skeleton: 1600,
};

export const AnimatedPage: React.FC<{ children: React.ReactNode; className?: string }> = ({
  children,
  className = '',
}) => (
  <div className={`pg-page-enter ${className}`}>{children}</div>
);

export const AnimatedSection: React.FC<{
  children: React.ReactNode;
  className?: string;
  delay?: number;
}> = ({ children, className = '', delay = 0 }) => (
  <div
    className={`pg-reveal ${className}`}
    style={{ animationDelay: `${Math.min(delay, 280)}ms` }}
  >
    {children}
  </div>
);

export const SplitBlurText: React.FC<{
  text: string;
  as?: 'h1' | 'h2' | 'h3' | 'p';
  className?: string;
  id?: string;
}> = ({ text, as: Tag = 'h1', className = '', id }) => (
  <Tag id={id} className={`pg-split-text ${className}`} aria-label={text}>
    {text.split(' ').map((word, index) => (
      <span key={`${word}-${index}`} style={{ animationDelay: `${index * 55}ms` }} aria-hidden="true">
        {word}
      </span>
    ))}
  </Tag>
);

export const AnimatedCounter: React.FC<{
  value: number;
  format?: (value: number) => string;
  className?: string;
}> = ({ value, format = (item) => item.toLocaleString('en-IN'), className = '' }) => {
  const [display, setDisplay] = useState(0);
  const previous = useRef(0);

  useEffect(() => {
    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (reduced) {
      setDisplay(value);
      previous.current = value;
      return;
    }
    const start = previous.current;
    const startedAt = performance.now();
    let frame = 0;
    const tick = (now: number) => {
      const progress = Math.min(1, (now - startedAt) / ANIMATION_TIMING.counter);
      const eased = 1 - Math.pow(1 - progress, 3);
      setDisplay(Math.round(start + (value - start) * eased));
      if (progress < 1) frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
    previous.current = value;
    return () => cancelAnimationFrame(frame);
  }, [value]);

  return <span className={className}>{format(display)}</span>;
};

export const AnimatedProgressBar: React.FC<{
  value: number;
  max?: number;
  className?: string;
  label?: string;
}> = ({ value, max = 100, className = '', label }) => {
  const percentage = max > 0 ? Math.max(0, Math.min(100, (value / max) * 100)) : 0;
  return (
    <div
      className={`h-2.5 overflow-hidden rounded-full bg-slate-200 dark:bg-slate-700 ${className}`}
      role="progressbar"
      aria-label={label}
      aria-valuemin={0}
      aria-valuemax={max}
      aria-valuenow={value}
    >
      <div
        className="h-full rounded-full bg-[#047857] dark:bg-[#34D399] pg-progress-fill"
        style={{ '--progress': `${percentage}%` } as React.CSSProperties}
      />
    </div>
  );
};

export const Skeleton: React.FC<{ className?: string }> = ({ className = '' }) => (
  <div className={`pg-skeleton rounded-lg ${className}`} />
);

export const SkeletonCard: React.FC<{ className?: string }> = ({ className = '' }) => (
  <div className={`rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827] ${className}`}>
    <Skeleton className="h-4 w-2/5" />
    <Skeleton className="mt-3 h-7 w-1/3" />
    <Skeleton className="mt-3 h-3 w-3/4" />
  </div>
);

export const SkeletonReferralMilestoneJourney: React.FC = () => (
  <div className="min-w-0 overflow-hidden rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]" aria-label="Loading referral milestones">
    <Skeleton className="h-4 w-48" />
    <Skeleton className="mt-2 h-3 w-64 max-w-full" />
    <div className="mt-4 flex gap-3">
      <Skeleton className="h-3 w-28" />
      <Skeleton className="h-3 w-24" />
      <Skeleton className="h-3 w-32" />
    </div>
    <div className="referral-timeline-scroll mt-5 overflow-x-auto pb-2">
      <div className="relative flex w-max min-w-full">
        <div className="absolute left-[74px] right-[74px] top-[46px] h-[3px] rounded-full bg-[#E2E8F0] dark:bg-[#374151]" />
        {Array.from({ length: 6 }).map((_, index) => (
          <div className="flex w-[148px] shrink-0 flex-col items-center px-2" key={index}>
            <Skeleton className="h-3 w-12" />
            <Skeleton className="z-10 mt-2 h-8 w-8 rounded-full" />
            <Skeleton className="mt-3 h-3 w-24" />
            <Skeleton className="mt-2 h-2 w-16" />
          </div>
        ))}
      </div>
    </div>
  </div>
);

export const SkeletonReferralPage: React.FC = () => (
  <div className="space-y-4" aria-label="Loading referral dashboard">
    <Skeleton className="h-8 w-52" />
    <div className="rounded-2xl border border-[#E2E8F0] p-5 dark:border-[#374151]">
      <Skeleton className="h-5 w-32" />
      <Skeleton className="mt-4 h-10 w-64 max-w-full" />
      <Skeleton className="mt-4 h-3 w-full" />
    </div>
    <SkeletonReferralMilestoneJourney />
    <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
      {Array.from({ length: 6 }).map((_, index) => (
        <SkeletonCard key={index} />
      ))}
    </div>
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
      <SkeletonCard className="h-44" />
      <SkeletonCard className="h-44" />
    </div>
  </div>
);
