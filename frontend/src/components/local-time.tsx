"use client";

/** The API sends UTC. Show it in the viewer's own language and time zone. */
export function LocalTime({ iso }: { iso: string }) {
  const text = new Intl.DateTimeFormat(undefined, {
    dateStyle: "medium",
    timeStyle: "short",
  }).format(new Date(iso));

  // The server's time zone differs from the viewer's, so the text may differ.
  return (
    <time dateTime={iso} suppressHydrationWarning>
      {text}
    </time>
  );
}
