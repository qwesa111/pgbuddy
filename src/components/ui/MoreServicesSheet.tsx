import React, { useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { Check, RotateCcw, Search, SlidersHorizontal, X } from 'lucide-react';
import type { OwnerServiceTone } from '../../data/serviceRegistry';

export interface MoreService {
  id: string;
  label: string;
  icon: React.ReactNode;
  to?: string;
  tone?: OwnerServiceTone;
  count?: number;
  disabled?: boolean;
  onClick?: () => void;
}

export interface MoreServiceCategory {
  title: string;
  services: MoreService[];
}

export interface MoreServicesSheetProps {
  open: boolean;
  onClose: () => void;
  title: string;
  categories: MoreServiceCategory[];
  onNavigate: (service: MoreService) => void;
  customizeLabel: string;
  availableForCustomization?: MoreService[];
  selectedIds?: string[];
  maxSelections?: number;
  onSaveCustomization?: (ids: string[]) => void;
  onResetCustomization?: () => void;
  initialCustomizing?: boolean;
}

export const MoreServicesSheet: React.FC<MoreServicesSheetProps> = ({
  open,
  onClose,
  title,
  categories,
  onNavigate,
  customizeLabel,
  availableForCustomization = [],
  selectedIds = [],
  maxSelections,
  onSaveCustomization,
  onResetCustomization,
  initialCustomizing = false,
}) => {
  const [query, setQuery] = useState('');
  const [customizing, setCustomizing] = useState(initialCustomizing);
  const [draftSelection, setDraftSelection] = useState<string[]>(selectedIds);

  useEffect(() => {
    if (!open) {
      setQuery('');
      setCustomizing(false);
      setDraftSelection(selectedIds);
      return;
    }
    setDraftSelection(selectedIds);
    setCustomizing(initialCustomizing);
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose();
    };
    const handlePopState = () => onClose();
    window.addEventListener('keydown', handleKeyDown);
    window.addEventListener('popstate', handlePopState);
    return () => {
      document.body.style.overflow = previous;
      window.removeEventListener('keydown', handleKeyDown);
      window.removeEventListener('popstate', handlePopState);
    };
  }, [open, onClose, selectedIds, initialCustomizing]);

  const filteredCategories = useMemo(() => {
    const normalized = query.trim().toLowerCase();
    if (!normalized) return categories;
    return categories
      .map((category) => ({
        ...category,
        services: category.services.filter((service) =>
          service.label.toLowerCase().includes(normalized)
        ),
      }))
      .filter((category) => category.services.length > 0);
  }, [categories, query]);

  if (!open) return null;

  const toggleService = (id: string) => {
    setDraftSelection((current) => {
      if (current.includes(id)) return current.filter((item) => item !== id);
      if (maxSelections && current.length >= maxSelections) return current;
      return [...current, id];
    });
  };

  return createPortal(
    <div
      className="fixed inset-0 z-[70] flex items-end bg-black/50 backdrop-blur-[1px]"
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
    >
      <section
        role="dialog"
        aria-modal="true"
        aria-label={title}
        className="flex h-[92dvh] w-full flex-col rounded-t-3xl border-t border-[#E2E8F0] bg-white shadow-2xl animate-[sheetUp_240ms_ease-out] dark:border-[#374151] dark:bg-[#111827]"
      >
        <div className="mx-auto mt-2.5 h-1.5 w-10 rounded-full bg-slate-300 dark:bg-slate-700" />
        <div className="flex shrink-0 items-start justify-between gap-3 px-4 pb-3 pt-3">
          <div>
            <h2 className="text-base font-semibold">{title}</h2>
            <p className="mt-0.5 text-xs text-[#64748B] dark:text-[#9CA3AF]">
              {customizing ? 'Choose dashboard services' : 'All available services'}
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            aria-label="Close more services"
            className="flex h-10 w-10 items-center justify-center rounded-lg text-[#64748B] hover:bg-slate-100 dark:text-[#9CA3AF] dark:hover:bg-slate-800"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <div className="shrink-0 px-4 pb-3">
          {customizing ? (
            <div className="flex items-center justify-between gap-2 rounded-xl bg-[#F8FAFC] px-3 py-2 text-xs dark:bg-[#1F2937]">
              <span className="font-semibold">
                {draftSelection.length} / {maxSelections} selected
              </span>
              <button
                type="button"
                onClick={() => {
                  setDraftSelection(selectedIds);
                  setCustomizing(false);
                }}
                className="inline-flex min-h-9 items-center gap-1.5 rounded-lg px-2 font-medium"
              >
                <RotateCcw className="h-3.5 w-3.5" /> Cancel
              </button>
            </div>
          ) : (
            <div className="relative">
              <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#64748B]" />
              <input
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                placeholder="Search services..."
                className="h-11 w-full rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] pl-9 pr-3 text-sm outline-none focus:border-[#047857] dark:border-[#374151] dark:bg-[#1F2937]"
              />
            </div>
          )}
        </div>

        <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-4 pb-[calc(1rem+env(safe-area-inset-bottom))]">
          {customizing ? (
            <div className="space-y-3">
              <div className="grid grid-cols-3 gap-2 min-[390px]:grid-cols-4">
                {availableForCustomization.map((service) => {
                  const selected = draftSelection.includes(service.id);
                  const disabled = Boolean(maxSelections && !selected && draftSelection.length >= maxSelections);
                  return (
                    <button
                      key={service.id}
                      type="button"
                      disabled={disabled}
                      onClick={() => toggleService(service.id)}
                      className={`relative flex h-[82px] min-w-0 flex-col items-center justify-center gap-1.5 rounded-xl border px-1.5 text-center transition active:scale-[0.98] disabled:opacity-40 ${
                        selected
                          ? 'border-[#047857] bg-[#047857]/5 text-[#047857] dark:border-[#34D399] dark:bg-[#34D399]/10 dark:text-[#34D399]'
                          : 'border-[#E2E8F0] text-[#64748B] dark:border-[#374151] dark:text-[#9CA3AF]'
                      }`}
                    >
                      {selected && (
                        <span className="absolute right-1.5 top-1.5 flex h-4 w-4 items-center justify-center rounded-full bg-[#047857] text-white dark:bg-[#34D399] dark:text-[#0B1220]">
                          <Check className="h-3 w-3" />
                        </span>
                      )}
                      <span className={`owner-service-icon owner-service-${service.tone || 'more'} [&>svg]:h-5 [&>svg]:w-5`}>{service.icon}</span>
                      <span className="line-clamp-2 text-[11px] leading-snug">{service.label}</span>
                    </button>
                  );
                })}
              </div>
              <div className="sticky bottom-0 grid grid-cols-2 gap-2 bg-white pb-1 pt-2 dark:bg-[#111827]">
                <button
                  type="button"
                  onClick={onResetCustomization}
                  className="h-11 rounded-xl border border-[#E2E8F0] text-xs font-semibold dark:border-[#374151]"
                >
                  Restore Defaults
                </button>
                <button
                  type="button"
                  onClick={() => {
                    onSaveCustomization?.(draftSelection);
                    setCustomizing(false);
                  }}
                  className="h-11 rounded-xl bg-[#047857] text-xs font-semibold text-white dark:bg-[#34D399] dark:text-[#0B1220]"
                >
                  Save Changes
                </button>
              </div>
            </div>
          ) : filteredCategories.length === 0 ? (
            <div className="py-10 text-center text-sm text-[#64748B] dark:text-[#9CA3AF]">
              No services match "{query}"
            </div>
          ) : (
            <div className="space-y-5">
              {filteredCategories.map((category) => (
                <section key={category.title}>
                  <h3 className="mb-2 text-xs font-semibold text-[#64748B] dark:text-[#9CA3AF]">
                    {category.title}
                  </h3>
                  <div className="grid grid-cols-3 gap-2 min-[390px]:grid-cols-4">
                    {category.services.map((service) => (
                      <button
                        key={service.id}
                        type="button"
                        disabled={service.disabled}
                        onClick={() => {
                          if (service.disabled) return;
                          onNavigate(service);
                          onClose();
                        }}
                        className="relative flex h-[82px] min-w-0 flex-col items-center justify-center gap-1.5 rounded-xl border border-[#E2E8F0] px-1.5 text-center transition hover:border-[#047857]/50 active:scale-[0.98] disabled:opacity-40 dark:border-[#374151]"
                      >
                        {typeof service.count === 'number' && service.count > 0 && (
                          <span className="absolute right-1.5 top-1.5 min-w-4 rounded-full bg-[#047857] px-1 text-[10px] font-bold text-white dark:bg-[#34D399] dark:text-[#0B1220]">
                            {service.count > 99 ? '99+' : service.count}
                          </span>
                        )}
                        <span className={`owner-service-icon owner-service-${service.tone || 'more'} [&>svg]:h-5 [&>svg]:w-5`}>
                          {service.icon}
                        </span>
                        <span className="line-clamp-2 max-w-full text-[11px] font-medium leading-snug">
                          {service.label}
                        </span>
                      </button>
                    ))}
                  </div>
                </section>
              ))}
              {onSaveCustomization && availableForCustomization.length > 0 && (
                <button
                  type="button"
                  onClick={() => setCustomizing(true)}
                  className="flex h-11 w-full items-center justify-center gap-2 rounded-xl border border-[#E2E8F0] text-xs font-semibold dark:border-[#374151]"
                >
                  <SlidersHorizontal className="h-4 w-4" />
                  {customizeLabel}
                </button>
              )}
            </div>
          )}
        </div>
      </section>
    </div>,
    document.body
  );
};
