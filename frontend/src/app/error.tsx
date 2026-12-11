"use client";

import { BoardNotice, BoardPage } from "@/components/whiteboard";

export default function ErrorPage({ reset }: { error: Error; reset: () => void }) {
  return (
    <BoardPage>
      <BoardNotice title="This page did not load." alert danger>
        <button type="button" onClick={reset} className="btn">
          Load again
        </button>
      </BoardNotice>
    </BoardPage>
  );
}
