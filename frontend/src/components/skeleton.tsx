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
          <div key={index} className="blank-note min-h-16" />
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
          <div key={index} className="blank-note h-40 w-[40vw] shrink-0 sm:w-40" />
        ))}
    </div>
  );
}
