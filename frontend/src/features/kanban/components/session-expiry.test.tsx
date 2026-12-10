import { screen, waitFor } from "@testing-library/react";
import { HttpResponse, http } from "msw";
import { beforeEach, expect, test, vi } from "vitest";

import { SessionGuard } from "@/features/auth/components/session-guard";
import { KanbanList } from "@/features/kanban/components/kanban-list";
import { renderWithQuery } from "@/test/render";
import { server } from "@/test/server";
import { REST_URL } from "@/test/supabase";

const { replace } = vi.hoisted(() => ({ replace: vi.fn() }));

vi.mock("next/navigation", () => ({ useRouter: () => ({ replace }) }));

beforeEach(() => replace.mockClear());

test("a request refused because the session ended returns to sign-in", async () => {
  server.use(
    http.get(`${REST_URL}/kanban`, () =>
      HttpResponse.json(
        { code: "PGRST301", message: "JWT expired", details: null, hint: null },
        { status: 401 },
      ),
    ),
  );
  const { client } = renderWithQuery(
    <>
      <SessionGuard />
      <KanbanList />
    </>,
  );

  await waitFor(() => expect(replace).toHaveBeenCalledWith("/sign-in"));
  expect(client.getQueryCache().getAll()).toHaveLength(0);
});

test("a permission refusal shows the load error and stays signed in", async () => {
  // Sign-in sends a signed-in user back here, so a redirect on 403 would loop.
  server.use(
    http.get(`${REST_URL}/kanban`, () =>
      HttpResponse.json(
        { code: "42501", message: "permission denied for table kanban", details: null, hint: null },
        { status: 403 },
      ),
    ),
  );
  renderWithQuery(
    <>
      <SessionGuard />
      <KanbanList />
    </>,
  );

  expect(await screen.findByText("Could not load your kanbans.")).toBeInTheDocument();
  expect(replace).not.toHaveBeenCalled();
});
