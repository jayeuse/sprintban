"use client";

import { useId, useState, type FormEvent } from "react";

import { nameSchema } from "../schema";

const button = "rounded-md border px-3 py-2 text-sm disabled:opacity-50";

export function NameForm({
  label,
  submitLabel,
  initialValue = "",
  resetOnSave = false,
  cancelLabel,
  onSave,
  onCancel,
}: {
  label: string;
  submitLabel: string;
  initialValue?: string;
  resetOnSave?: boolean;
  cancelLabel?: string;
  onSave: (name: string) => Promise<void>;
  onCancel?: () => void;
}) {
  const id = useId();
  const errorId = `${id}-error`;
  const [value, setValue] = useState(initialValue);
  const [fieldError, setFieldError] = useState<string | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;

    const parsed = nameSchema.safeParse(value);
    if (!parsed.success) {
      setFieldError(parsed.error.issues[0]?.message ?? "Enter a name.");
      return;
    }

    setFieldError(null);
    setFailure(null);
    setPending(true);
    try {
      await onSave(parsed.data);
      if (resetOnSave) setValue("");
    } catch {
      setFailure("Could not save the name. Try again.");
    } finally {
      setPending(false);
    }
  }

  return (
    <form onSubmit={handleSubmit} className="flex w-full flex-col gap-2">
      <label htmlFor={id} className="text-sm font-medium">
        {label}
      </label>
      <input
        id={id}
        name="name"
        value={value}
        onChange={(event) => setValue(event.target.value)}
        aria-invalid={fieldError ? true : undefined}
        aria-describedby={fieldError ? errorId : undefined}
        className="w-full rounded-md border px-3 py-2"
      />
      {fieldError ? (
        <p id={errorId} role="alert" className="text-sm text-danger">
          {fieldError}
        </p>
      ) : null}
      {failure ? (
        <p role="alert" className="text-sm text-danger">
          {failure}
        </p>
      ) : null}
      <div className="flex flex-wrap items-center gap-2">
        <button type="submit" disabled={pending} className={button}>
          {submitLabel}
        </button>
        {onCancel ? (
          <button type="button" onClick={onCancel} className={button}>
            {cancelLabel ?? "Cancel"}
          </button>
        ) : null}
      </div>
    </form>
  );
}
