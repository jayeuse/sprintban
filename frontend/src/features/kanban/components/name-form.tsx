"use client";

import {
  useEffect,
  useId,
  useRef,
  useState,
  type FocusEvent,
  type FormEvent,
  type KeyboardEvent,
  type RefObject,
} from "react";

import { nameSchema } from "../schema";

/**
 * One line of writing. There is no box: the name is written straight on the board or the note.
 * Enter saves. Leaving the line saves what was written, and Escape puts the pen down.
 */
export function NameForm({
  label,
  submitLabel,
  initialValue = "",
  placeholder,
  resetOnSave = false,
  multiline = false,
  inputId,
  className = "",
  maxLength,
  stayOpen = false,
  saveRef,
  describeError,
  onSave,
  onDismiss,
}: {
  label: string;
  submitLabel: string;
  initialValue?: string;
  placeholder?: string;
  resetOnSave?: boolean;
  /** Lets a long name wrap, as on a sticky note. Enter still saves. */
  multiline?: boolean;
  inputId?: string;
  className?: string;
  maxLength?: number;
  /** Leaving the line saves but keeps it open, when other controls sit beside it. */
  stayOpen?: boolean;
  /** Lets a control outside the line save it, as "Done" on the ledge does. */
  saveRef?: RefObject<(() => Promise<boolean>) | null>;
  describeError?: (error: unknown) => string;
  onSave: (name: string) => Promise<void>;
  /** Without it the line stays open, as on an empty page. */
  onDismiss?: () => void;
}) {
  const generatedId = useId();
  const id = inputId ?? generatedId;
  const errorId = `${id}-error`;
  const [value, setValue] = useState(initialValue);
  // The latest written line, also before React has drawn the last keystroke.
  const draft = useRef(initialValue);
  const [fieldError, setFieldError] = useState<string | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  // One save at a time: a click and the leaving line share the answer.
  const inFlight = useRef<Promise<boolean> | null>(null);

  function write(next: string) {
    draft.current = next;
    setValue(next);
  }

  function save(): Promise<boolean> {
    if (inFlight.current) return inFlight.current;

    const run = (async () => {
      const parsed = nameSchema.safeParse(draft.current);
      if (!parsed.success) {
        setFieldError(parsed.error.issues[0]?.message ?? "Enter a name.");
        return false;
      }

      setFieldError(null);
      setFailure(null);
      setPending(true);
      try {
        await onSave(parsed.data);
        if (resetOnSave) write("");
        return true;
      } catch (error) {
        setFailure(describeError?.(error) ?? "Could not save the name. Try again.");
        return false;
      } finally {
        setPending(false);
      }
    })();

    inFlight.current = run.finally(() => {
      inFlight.current = null;
    });
    return inFlight.current;
  }

  // A control outside the line asks for the save, and an unchanged or blank line needs none.
  useEffect(() => {
    if (!saveRef) return;
    saveRef.current = () =>
      draft.current.trim() === "" || draft.current === initialValue
        ? Promise.resolve(true)
        : save();
    return () => {
      saveRef.current = null;
    };
  });

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    void save();
  }

  function handleBlur(event: FocusEvent<HTMLFormElement>) {
    if (!onDismiss || event.currentTarget.contains(event.relatedTarget)) return;
    // Looking at another window is not leaving the line.
    if (document.activeElement === event.target) return;
    if (draft.current.trim() === "" || draft.current === initialValue) {
      if (stayOpen) write(initialValue);
      else onDismiss();
      return;
    }
    void save().then((saved) => saved && !stayOpen && onDismiss());
  }

  function handleKeyDown(event: KeyboardEvent<HTMLElement>) {
    if (event.nativeEvent.isComposing) return;
    if (event.key === "Escape" && onDismiss) {
      event.preventDefault();
      event.stopPropagation();
      onDismiss();
    }
    if (event.key === "Enter" && multiline && event.target instanceof HTMLTextAreaElement) {
      event.preventDefault();
      void save();
    }
  }

  const field = {
    id,
    name: "name",
    value,
    placeholder,
    maxLength,
    autoFocus: Boolean(onDismiss),
    "aria-invalid": fieldError ? true : undefined,
    "aria-describedby": fieldError ? errorId : undefined,
  } as const;

  return (
    <form
      onSubmit={handleSubmit}
      onBlur={handleBlur}
      onKeyDown={handleKeyDown}
      className={`flex w-full min-w-0 flex-col gap-1 ${className}`}
    >
      <label htmlFor={id} className="sr-only">
        {label}
      </label>
      {multiline ? (
        <textarea
          {...field}
          rows={3}
          onChange={(event) => write(event.target.value.replace(/[\r\n]+/g, " "))}
          className="writing-field written-note"
        />
      ) : (
        <input
          {...field}
          onChange={(event) => write(event.target.value)}
          className="writing-field written-line"
        />
      )}
      {fieldError ? (
        <p id={errorId} role="alert" className="alert-strip">
          {fieldError}
        </p>
      ) : null}
      {failure ? (
        <p role="alert" className="alert-strip">
          {failure}
        </p>
      ) : null}
      {/* Not `disabled`: that drops focus, and the blur would save the line again. */}
      <button type="submit" aria-disabled={pending} className="link self-start text-sm">
        {submitLabel}
      </button>
    </form>
  );
}
