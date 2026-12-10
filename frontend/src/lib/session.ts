type Listener = () => void;

const listeners = new Set<Listener>();

/** Register work that must run when the session ends. Returns an unsubscribe function. */
export function onSessionEnded(listener: Listener): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

/** Tell the app that the session ended, so it can clear data and return to sign-in. */
export function notifySessionEnded(): void {
  for (const listener of listeners) listener();
}
