"use client";

export default function ErrorPage({ reset }: { error: Error; reset: () => void }) {
  return (
    <main role="alert" className="flex flex-col items-start gap-2 p-6">
      <h1 className="text-lg font-semibold">This page did not load.</h1>
      <button type="button" onClick={reset} className="rounded-md border px-3 py-1.5">
        Load again
      </button>
    </main>
  );
}
