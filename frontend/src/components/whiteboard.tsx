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
