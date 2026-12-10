import { act, waitFor } from "@testing-library/react";
import { beforeEach, expect, test, vi } from "vitest";

import { notifySessionEnded } from "@/lib/session";
import { renderWithQuery } from "@/test/render";

import { SessionGuard } from "./session-guard";

const { replace, signOut, listeners } = vi.hoisted(() => {
  const listeners: ((event: string) => void)[] = [];
  return { replace: vi.fn(), signOut: vi.fn(async () => ({ error: null })), listeners };
});

vi.mock("next/navigation", () => ({ useRouter: () => ({ replace }) }));

vi.mock("@/lib/supabase/client", () => ({
  createBrowserSupabaseClient: () => ({
    auth: {
      signOut,
      onAuthStateChange: (listener: (event: string) => void) => {
        listeners.push(listener);
        return { data: { subscription: { unsubscribe: vi.fn() } } };
      },
    },
  }),
}));

beforeEach(() => {
  vi.clearAllMocks();
  listeners.length = 0;
});

test("SIGNED_OUT clears the query cache and returns to sign-in", async () => {
  const { client } = renderWithQuery(<SessionGuard />);
  client.setQueryData(["kanban", "list"], [{ id: "kanban-1" }]);
  await waitFor(() => expect(listeners.length).toBeGreaterThan(0));

  await act(async () => {
    for (const listener of listeners) listener("SIGNED_OUT");
  });

  await waitFor(() => expect(replace).toHaveBeenCalledWith("/sign-in"));
  expect(client.getQueryData(["kanban", "list"])).toBeUndefined();
});

test("a refused request removes the stored session before it goes to sign-in", async () => {
  // Sign-in sends a user with a stored session straight back to the app.
  renderWithQuery(<SessionGuard />);

  await act(async () => notifySessionEnded());

  await waitFor(() => expect(replace).toHaveBeenCalledWith("/sign-in"));
  expect(signOut).toHaveBeenCalledWith({ scope: "local" });
  expect(signOut.mock.invocationCallOrder[0]).toBeLessThan(
    replace.mock.invocationCallOrder[0] ?? 0,
  );
});
