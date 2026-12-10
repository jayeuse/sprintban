"use client";

import { BoardPage } from "@/components/whiteboard";

export default function ErrorPage({ reset }: { error: Error; reset: () => void }) {
  return (
    <BoardPage>
      <div role="alert" className="flex flex-col items-start gap-2 p-6">
        <h1 className="text-2xl">This page did not load.</h1>
        <button type="button" onClick={reset} className="btn">
          Load again
        </button>
      </div>
    </BoardPage>
  );
}
