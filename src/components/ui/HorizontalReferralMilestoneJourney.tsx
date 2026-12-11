import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Check, ChevronRight, LockKeyhole } from 'lucide-react';
import { SkeletonReferralMilestoneJourney } from './AnimationAndSkeleton';

export type ReferralMilestone = {
  count: number;
  reward: string;
  proposed?: boolean;
};

type HorizontalReferralMilestoneJourneyProps = {
  title: string;
  description: string;
  milestones: ReferralMilestone[];
  qualified: number;
  availableReward?: string;
  loading?: boolean;
};

const ANIMATION_DURATION = 2200;
const NODE_WIDTH = 148;

export const getReferralMilestoneProgress = (qualified: number, milestones: ReferralMilestone[]) => {
  if (milestones.length === 0) return 0;

  const targets = [0, ...milestones.map(({ count }) => count)];
  const segmentCount = targets.length - 1;
  const count = Math.max(0, qualified);

  for (let index = 1; index < targets.length; index += 1) {
    if (count <= targets[index]) {
      const segmentProgress =
        (count - targets[index - 1]) / (targets[index] - targets[index - 1]);
      return ((index - 1 + segmentProgress) / segmentCount) * 100;
    }
  }

  return 100;
};

const prefersReducedMotion = () =>
  typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

export const HorizontalReferralMilestoneJourney: React.FC<HorizontalReferralMilestoneJourneyProps> = ({
  title,
  description,
  milestones,
  qualified,
  availableReward,
  loading = false,
}) => {
  const scrollRef = useRef<HTMLDivElement>(null);
  const milestoneRefs = useRef<Array<HTMLDivElement | null>>([]);
  const previousQualified = useRef(0);
  const pendingMilestones = useRef(new Set<number>());
  const revealedMilestonesRef = useRef(new Set<number>());
  const [progress, setProgress] = useState(0);
  const [revealedMilestones, setRevealedMilestones] = useState<Set<number>>(() => new Set());

  const safeMilestones = useMemo(
    () => milestones.filter((milestone) => milestone.count > 0).sort((a, b) => a.count - b.count),
    [milestones],
  );
  const nodes = useMemo(
    () => [{ count: 0, reward: 'Journey begins', start: true }, ...safeMilestones],
    [safeMilestones],
  );
  const nextTarget = safeMilestones.find((milestone) => milestone.count > qualified)
    ?? safeMilestones[safeMilestones.length - 1];
  const remaining = nextTarget ? Math.max(0, nextTarget.count - qualified) : 0;
  const targetIndex = nextTarget ? safeMilestones.indexOf(nextTarget) + 1 : nodes.length - 1;
  const progressValue = getReferralMilestoneProgress(qualified, safeMilestones);

  useEffect(() => {
    if (loading) return undefined;
    if (prefersReducedMotion()) {
      setProgress(progressValue);
      return undefined;
    }
    const frame = window.requestAnimationFrame(() => setProgress(progressValue));
    return () => window.cancelAnimationFrame(frame);
  }, [loading, progressValue]);

  useEffect(() => {
    if (loading) return undefined;
    const currentQualified = Math.max(0, qualified);
    const oldQualified = previousQualified.current;
    previousQualified.current = currentQualified;

    if (prefersReducedMotion()) {
      setRevealedMilestones(
        new Set(safeMilestones.filter((milestone) => milestone.count <= currentQualified).map(({ count }) => count)),
      );
      revealedMilestonesRef.current = new Set(
        safeMilestones.filter((milestone) => milestone.count <= currentQualified).map(({ count }) => count),
      );
      return undefined;
    }

    const retained = new Set([...revealedMilestonesRef.current].filter((count) => count <= currentQualified));
    revealedMilestonesRef.current = retained;
    setRevealedMilestones(retained);

    const newlyReached = safeMilestones.filter(
      (milestone) =>
        milestone.count <= currentQualified &&
        !revealedMilestonesRef.current.has(milestone.count) &&
        !pendingMilestones.current.has(milestone.count),
    );
    if (newlyReached.length === 0) return undefined;

    const oldProgress = getReferralMilestoneProgress(oldQualified, safeMilestones);
    const newProgress = getReferralMilestoneProgress(currentQualified, safeMilestones);
    const range = Math.max(1, newProgress - oldProgress);
    const timers = newlyReached.map((milestone) => {
      const milestoneProgress = getReferralMilestoneProgress(milestone.count, safeMilestones);
      const delay =
        milestone.count <= oldQualified
          ? 0
          : Math.min(
              ANIMATION_DURATION,
              Math.max(0, ((milestoneProgress - oldProgress) / range) * ANIMATION_DURATION),
            );
      pendingMilestones.current.add(milestone.count);
      return {
        count: milestone.count,
        timer: window.setTimeout(() => {
          pendingMilestones.current.delete(milestone.count);
          const revealed = new Set(revealedMilestonesRef.current).add(milestone.count);
          revealedMilestonesRef.current = revealed;
          setRevealedMilestones(revealed);
        }, delay),
      };
    });

    return () => timers.forEach(({ count, timer }) => {
      window.clearTimeout(timer);
      pendingMilestones.current.delete(count);
    });
  }, [loading, qualified, safeMilestones]);

  const scrollToCurrentTarget = () => {
    const container = scrollRef.current;
    const target = milestoneRefs.current[targetIndex];
    if (!container || !target) return;

    const targetLeft = target.offsetLeft - (container.clientWidth - target.clientWidth) / 2;
    container.scrollTo({
      left: targetLeft,
      behavior: prefersReducedMotion() ? 'auto' : 'smooth',
    });
  };

  if (loading) {
    return <SkeletonReferralMilestoneJourney />;
  }

  return (
    <section className="min-w-0 rounded-2xl border border-[#E2E8F0] bg-white p-4 dark:border-[#374151] dark:bg-[#111827]">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h2 className="text-sm font-semibold">{title}</h2>
          <p className="mt-1 text-xs text-[#64748B] dark:text-[#9CA3AF]">{description}</p>
        </div>
        <button
          type="button"
          onClick={scrollToCurrentTarget}
          className="inline-flex h-9 shrink-0 items-center gap-1 rounded-lg border border-[#E2E8F0] px-2.5 text-[11px] font-semibold text-[#047857] hover:bg-[#047857]/5 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#047857] dark:border-[#374151] dark:text-[#34D399]"
          aria-label="Scroll to the current referral target"
        >
          Current target <ChevronRight className="h-3.5 w-3.5" />
        </button>
      </div>

      <div className="mt-3 flex flex-wrap items-center gap-x-3 gap-y-1 text-[11px] text-[#64748B] dark:text-[#9CA3AF]">
        <span className="font-semibold text-[#0F172A] dark:text-white">{qualified} qualified {qualified === 1 ? 'PG' : 'PGs'}</span>
        {nextTarget ? (
          <span>
            {remaining === 0
              ? `Final displayed target: ${nextTarget.count} PGs`
              : `${remaining} more to ${nextTarget.count} PGs`}
          </span>
        ) : (
          <span>All displayed targets reached</span>
        )}
        {availableReward && <span>{availableReward}</span>}
      </div>

      <div
        ref={scrollRef}
        className="referral-timeline-scroll mt-4 min-w-0 overflow-x-auto overscroll-x-contain pb-2"
        tabIndex={0}
        role="region"
        aria-label={`${title} timeline. Scroll horizontally to explore milestones.`}
      >
        <div
          className="relative"
          style={{
            width: `max(100%, ${nodes.length * NODE_WIDTH}px)`,
          }}
        >
          <div
            className="absolute top-[52px] h-[3px] rounded-full bg-[#E2E8F0] dark:bg-[#374151]"
            style={{ left: `${50 / nodes.length}%`, right: `${50 / nodes.length}%` }}
            role="progressbar"
            aria-label="Referral milestone progress"
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={Math.round(progressValue)}
          >
            <div
              className="h-full origin-left rounded-full bg-[#047857] transition-transform duration-[2200ms] ease-out motion-reduce:!transition-none dark:bg-[#34D399]"
              style={{ transform: `scaleX(${progress / 100})` }}
            />
          </div>

          <div className="relative flex">
            {nodes.map((node, index) => {
              const isStart = 'start' in node;
              const completed = !isStart && qualified >= node.count;
              const current = !isStart && !completed && node.count === nextTarget?.count;
              const revealed = completed && revealedMilestones.has(node.count);
              const proposed = !isStart && 'proposed' in node && node.proposed;

              return (
                <div
                  key={node.count}
                  ref={(element) => { milestoneRefs.current[index] = element; }}
                  className="flex shrink-0 flex-col items-center px-2 text-center"
                  style={{ width: NODE_WIDTH }}
                  aria-current={current ? 'step' : undefined}
                >
                  <div className="flex h-7 items-end justify-center">
                    <span className="text-[11px] font-bold text-[#0F172A] dark:text-white">
                      {isStart ? 'Start' : `${node.count} PGs`}
                    </span>
                  </div>
                  <div
                    className={`relative z-10 mt-2 flex h-8 w-8 items-center justify-center rounded-full border-2 transition-[background-color,border-color,color,transform] duration-300 ${
                      isStart
                        ? 'border-[#047857] bg-white text-[#047857] dark:bg-[#111827] dark:text-[#34D399]'
                        : revealed
                        ? 'scale-100 border-[#047857] bg-[#047857] text-white dark:border-[#34D399] dark:bg-[#34D399] dark:text-[#0B1220]'
                        : current
                        ? 'border-[#047857] bg-white text-[#047857] ring-4 ring-[#047857]/10 dark:border-[#34D399] dark:bg-[#111827] dark:text-[#34D399]'
                        : 'border-[#CBD5E1] bg-white text-[#64748B] dark:border-[#4B5563] dark:bg-[#111827] dark:text-[#9CA3AF]'
                    }`}
                    style={{
                      transitionDelay: completed && revealed ? '0ms' : undefined,
                    }}
                    aria-label={
                      isStart
                        ? 'Journey starts at zero qualified PGs'
                        : `${node.count} qualified PGs${completed ? ', target reached' : current ? ', current target' : ', upcoming target'}${proposed ? ', proposed reward' : ''}`
                    }
                  >
                    {isStart ? (
                      <span className="text-[10px] font-bold">0</span>
                    ) : revealed ? (
                      <Check className="h-4 w-4" />
                    ) : current ? (
                      <span className="h-2 w-2 rounded-full bg-[#047857] dark:bg-[#34D399]" />
                    ) : (
                      <LockKeyhole className="h-3.5 w-3.5" />
                    )}
                  </div>
                  <div className="mt-2 min-h-[58px] w-full px-1">
                    {isStart ? (
                      <span className="text-[10px] text-[#64748B] dark:text-[#9CA3AF]">0 qualified PGs</span>
                    ) : (
                      <>
                        <div className="text-[10px] font-semibold leading-snug text-[#334155] dark:text-[#D1D5DB]">{node.reward}</div>
                        <div className={`mt-1 text-[9px] ${completed ? 'text-[#047857] dark:text-[#34D399]' : current ? 'font-semibold text-[#047857] dark:text-[#34D399]' : 'text-[#64748B] dark:text-[#9CA3AF]'}`}>
                          {proposed ? 'Proposed · not guaranteed' : completed ? 'Target reached' : current ? 'Next target' : 'Upcoming'}
                        </div>
                      </>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      </div>
    </section>
  );
};
