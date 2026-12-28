import React, { useEffect, useState } from 'react';
import { readTenantPhoto } from './rentApi';

export function TenantAvatar({
  mediaId,
  name,
  size = 44,
}: {
  mediaId: string | null;
  name: string;
  size?: number;
}) {
  const [url, setUrl] = useState('');
  const [failed, setFailed] = useState(false);
  const [retry, setRetry] = useState(0);
  useEffect(() => setRetry(0), [mediaId]);
  useEffect(() => {
    let active = true;
    setUrl('');
    setFailed(false);
    if (!mediaId) return () => { active = false; };
    void readTenantPhoto(mediaId)
      .then((value) => { if (active) setUrl(value); })
      .catch(() => { if (active) setFailed(true); });
    return () => { active = false; };
  }, [mediaId, retry]);
  const initials = name.trim().split(/\s+/).map((part) => part[0]).join('').slice(0, 2).toUpperCase() || 'PG';
  return (
    <span
      className="inline-flex shrink-0 items-center justify-center overflow-hidden rounded-full bg-[#D1FAE5] text-[#065F46] font-semibold"
      style={{ width: size, height: size }}
    >
      {url && !failed
        ? <img src={url} alt="" className="h-full w-full object-cover" onError={() => { if (retry === 0) { setUrl(''); setRetry(1); } else setFailed(true); }} />
        : initials}
    </span>
  );
}
