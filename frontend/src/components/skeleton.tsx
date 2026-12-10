"use client";

import { useEffect, useState } from "react";

/** Same shape as the content. Appears only if the wait is long enough to notice. */
export function ListSkeleton({ rows = 3, delayMs = 200 }: { rows?: number; delayMs?: number }) {
  const [visible, setVisible] = useState(false);

  useEffect(() => {
    const timer = setTimeout(() => setVisible(true), delayMs);
    return () => clearTimeout(timer);
  }, [delayMs]);

  return (
    <div role="status" aria-label="Loading" className="flex flex-col gap-2">
      {visible &&
        Array.from({ length: rows }, (_, index) => (
          <div key={index} className="h-16 rounded-md bg-skeleton" />
        ))}
    </div>
  );
}

/** Column-shaped placeholder for the board screen. */
export function BoardSkeleton({
  columns = 3,
  delayMs = 200,
}: {
  columns?: number;
  delayMs?: number;
}) {
  const [visible, setVisible] = useState(false);

  useEffect(() => {
    const timer = setTimeout(() => setVisible(true), delayMs);
    return () => clearTimeout(timer);
  }, [delayMs]);

  return (
    <div role="status" aria-label="Loading" className="flex gap-4 overflow-hidden p-4">
      {visible &&
        Array.from({ length: columns }, (_, index) => (
          <div key={index} className="h-64 w-[85vw] shrink-0 rounded-md bg-skeleton xl:w-80" />
        ))}
    </div>
  );
}
