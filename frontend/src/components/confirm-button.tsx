"use client";

import { useState } from "react";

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
      <button type="button" className="btn" onClick={() => setAsking(true)}>
        {label}
      </button>
    );
  }
  return (
    <div role="group" aria-label={question} className="flex flex-wrap items-center gap-2">
      <span className="text-sm font-bold">{question}</span>
      <button type="button" className="btn text-danger" disabled={pending} onClick={onConfirm}>
        {confirmLabel}
      </button>
      <button type="button" className="btn" autoFocus onClick={() => setAsking(false)}>
        Keep it
      </button>
    </div>
  );
}
