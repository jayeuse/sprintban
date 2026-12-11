import type { ReactNode } from "react";

/** The enamel board in its aluminium frame. Every page is written on it. */
export function Frame({ children }: { children: ReactNode }) {
  return (
    <div className="frame">
      <div className="surface">{children}</div>
    </div>
  );
}

/** A page that fills the window and scrolls inside the frame. */
export function BoardPage({ children }: { children: ReactNode }) {
  return (
    <main className="flex h-dvh flex-col p-1.5 sm:p-3">
      <Frame>{children}</Frame>
    </main>
  );
}

/**
 * A message is a sheet of paper pinned to the board, not a note. It keeps one magnet
 * at the top edge and the marker hand for its heading, as the sign-in sheet does.
 */
export function BoardNotice({
  title,
  level = 1,
  alert = false,
  danger = false,
  children,
}: {
  title: string;
  /** The page's place in the heading order: 1 on its own page, 2 inside another. */
  level?: 1 | 2;
  alert?: boolean;
  /** A failure is written in marker red; colour always comes with the words. */
  danger?: boolean;
  children: ReactNode;
}) {
  const Heading = level === 1 ? "h1" : "h2";
  return (
    <div className="flex min-h-0 flex-1 overflow-y-auto p-4">
      <div
        role={alert ? "alert" : undefined}
        className="notice sheet relative m-auto flex w-full max-w-sm flex-col items-start gap-4 px-6 pt-9 pb-6"
      >
        <span aria-hidden="true" className="magnet notice-magnet" />
        <Heading className={`notice-title ${danger ? "text-danger" : ""}`}>{title}</Heading>
        {children}
      </div>
    </div>
  );
}
