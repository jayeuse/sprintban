"use client";

import { useId, useState, type FormEvent } from "react";

import { nameSchema } from "../schema";

export function NameForm({
  label,
  submitLabel,
  initialValue = "",
  resetOnSave = false,
  cancelLabel,
  inputId,
  inline = false,
  onSave,
  onCancel,
}: {
  label: string;
  submitLabel: string;
  initialValue?: string;
  resetOnSave?: boolean;
  cancelLabel?: string;
  inputId?: string;
  /** Input and button on one line, for the add field under a column. */
  inline?: boolean;
  onSave: (name: string) => Promise<void>;
  onCancel?: () => void;
}) {
  const generatedId = useId();
  const id = inputId ?? generatedId;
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
    <form
      onSubmit={handleSubmit}
      className={`flex w-full gap-2 ${inline ? "flex-wrap items-center" : "flex-col"}`}
    >
      <label htmlFor={id} className={`text-sm font-bold ${inline ? "w-full" : ""}`}>
        {label}
      </label>
      <input
        id={id}
        name="name"
        value={value}
        onChange={(event) => setValue(event.target.value)}
        aria-invalid={fieldError ? true : undefined}
        aria-describedby={fieldError ? errorId : undefined}
        className={`field ${inline ? "flex-1" : ""}`}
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
        <button type="submit" disabled={pending} className="btn">
          {submitLabel}
        </button>
        {onCancel ? (
          <button type="button" onClick={onCancel} className="btn">
            {cancelLabel ?? "Cancel"}
          </button>
        ) : null}
      </div>
    </form>
  );
}
