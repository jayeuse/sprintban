import { screen, waitFor } from "@testing-library/react";
import { expect, test, vi } from "vitest";

import { renderWithQuery } from "@/test/render";
import { SignOutButton } from "./sign-out-button";

const { replace, refresh } = vi.hoisted(() => ({
  replace: vi.fn(),
  refresh: vi.fn(),
}));

vi.mock("next/navigation", () => ({
  useRouter: () => ({ replace, refresh }),
}));

test("signing out clears the query cache and returns to sign-in", async () => {
  const { client, user } = renderWithQuery(<SignOutButton />);
  client.setQueryData(["kanbans"], [{ id: "kanban-1" }]);

  await user.click(screen.getByRole("button", { name: "Sign out" }));

  await waitFor(() => expect(replace).toHaveBeenCalledWith("/sign-in"));
  expect(client.getQueryData(["kanbans"])).toBeUndefined();
  expect(refresh).toHaveBeenCalled();
});
