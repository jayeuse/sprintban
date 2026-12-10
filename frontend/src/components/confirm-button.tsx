"use client";

import { useState } from "react";

const button = "rounded-md border px-3 py-1.5 text-sm disabled:opacity-50";

/** A destructive action takes two deliberate clicks, and the question names the thing. */
export function ConfirmButton({
  label,
  question,
  confirmLabel,
  pending,
  onConfirm,
}: {
  label: string;
  question: string;
  confirmLabel: string;
  pending: boolean;
  onConfirm: () => void;
}) {
  const [asking, setAsking] = useState(false);

  if (!asking) {
    return (
      <button type="button" className={button} onClick={() => setAsking(true)}>
        {label}
      </button>
    );
  }
  return (
    <div role="group" aria-label={question} className="flex flex-wrap items-center gap-2">
      <span className="text-sm">{question}</span>
      <button
        type="button"
        className={`${button} text-danger`}
        disabled={pending}
        onClick={onConfirm}
      >
        {confirmLabel}
      </button>
      <button type="button" className={button} autoFocus onClick={() => setAsking(false)}>
        Keep it
      </button>
    </div>
  );
}
