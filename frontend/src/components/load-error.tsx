import { ApiError, isStatus } from "@/lib/api";

/** One place that turns the API's error statuses into what the user reads. */
export function LoadError({
  error,
  what,
  onRetry,
}: {
  error: Error;
  what: string;
  onRetry: () => void;
}) {
  if (isStatus(error, 401)) return <p role="alert">Sign in to see {what}.</p>;
  if (isStatus(error, 403)) return <p role="alert">You do not have access to {what}.</p>;
  if (isStatus(error, 404)) return <p role="alert">We could not find {what}.</p>;
  return (
    <div role="alert" className="flex flex-col items-start gap-2">
      <p>We could not load {what}.</p>
      {error instanceof ApiError && error.requestId && (
        <p className="text-muted text-sm">Reference: {error.requestId}</p>
      )}
      <button type="button" className="rounded-md border px-3 py-1.5 text-sm" onClick={onRetry}>
        Load again
      </button>
    </div>
  );
}
