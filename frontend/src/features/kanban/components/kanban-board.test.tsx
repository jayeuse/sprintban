import { screen, waitFor, within } from "@testing-library/react";
import { HttpResponse, http } from "msw";
import type { ReactNode } from "react";
import { expect, test, vi } from "vitest";

import { renderWithQuery } from "@/test/render";
import { server } from "@/test/server";
import { REST_URL } from "@/test/supabase";

import { KanbanBoard } from "./kanban-board";

vi.mock("next/link", () => ({
  default: ({ href, children }: { href: string; children: ReactNode }) => (
    <a href={href}>{children}</a>
  ),
}));

const KANBAN_ID = "44444444-4444-4444-8444-444444444444";
const FIRST_ID = "55555555-5555-4555-8555-555555555555";
const SECOND_ID = "66666666-6666-4666-8666-666666666666";
const LAST_ID = "77777777-7777-4777-8777-777777777777";

type BoardRow = {
  id: string;
  board_name: string;
  position: number;
  is_done_column: boolean;
};

function board(id: string, board_name: string, position: number): BoardRow {
  return { id, board_name, position, is_done_column: false };
}

const FIRST = board(FIRST_ID, "First", 1000);
const SECOND = board(SECOND_ID, "Second", 2000);

function detailHandler(getBoards: () => BoardRow[], capture?: (url: URL) => void) {
  return http.get(`${REST_URL}/kanban`, ({ request }) => {
    capture?.(new URL(request.url));
    return HttpResponse.json([{ id: KANBAN_ID, kanban_name: "Product", boards: getBoards() }]);
  });
}

async function openBoard(name: string): Promise<HTMLElement> {
  return screen.findByRole("region", { name });
}

test("shows the kanban and its boards in the served order", async () => {
  let query: URL | undefined;
  server.use(
    detailHandler(
      () => [FIRST, SECOND],
      (url) => {
        query = url;
      },
    ),
  );
  renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  expect(await screen.findByRole("heading", { name: "Product" })).toBeInTheDocument();
  const headings = screen
    .getAllByRole("heading", { level: 2 })
    .map((heading) => heading.textContent);
  expect(headings).toEqual(["First", "Second", "New board"]);
  expect(query?.searchParams.get("select")).toBe(
    "id,kanban_name,boards(id,board_name,position,is_done_column)",
  );
  expect(query?.searchParams.get("id")).toBe(`eq.${KANBAN_ID}`);
  expect(query?.searchParams.get("is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("boards.is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("boards.order")).toBe("position.asc,id.asc");
});

test("adds a board last with only the allowed columns", async () => {
  let boards = [FIRST];
  let posted: unknown;
  server.use(
    detailHandler(() => boards),
    http.post(`${REST_URL}/boards`, async ({ request }) => {
      posted = await request.json();
      boards = [...boards, board(LAST_ID, "Last", 2000)];
      return HttpResponse.json([{ id: LAST_ID }], { status: 201 });
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  await screen.findByRole("heading", { name: "First" });
  const newBoard = await openBoard("New board");
  await user.type(within(newBoard).getByLabelText("New board name"), "  Last  ");
  await user.click(within(newBoard).getByRole("button", { name: "Add board" }));

  expect(await screen.findByRole("heading", { name: "Last" })).toBeInTheDocument();
  expect(posted).toEqual({ kanban_id: KANBAN_ID, board_name: "Last", is_done_column: false });
  const headings = screen
    .getAllByRole("heading", { level: 2 })
    .map((heading) => heading.textContent);
  expect(headings).toEqual(["First", "Last", "New board"]);
  expect(within(newBoard).getByLabelText("New board name")).toHaveValue("");
});

test("renames a board and sends only the name column", async () => {
  let boards = [FIRST];
  let patched: unknown;
  server.use(
    detailHandler(() => boards),
    http.patch(`${REST_URL}/boards`, async ({ request }) => {
      expect(new URL(request.url).searchParams.get("id")).toBe(`eq.${FIRST.id}`);
      patched = await request.json();
      boards = [{ ...FIRST, board_name: "Renamed" }];
      return HttpResponse.json([{ id: FIRST.id }]);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const region = await openBoard("First");
  await user.click(within(region).getByRole("button", { name: "Rename" }));
  const input = within(region).getByLabelText("Board name");
  await user.clear(input);
  await user.type(input, "Renamed");
  await user.click(within(region).getByRole("button", { name: "Save name" }));

  expect(await screen.findByRole("heading", { name: "Renamed" })).toBeInTheDocument();
  expect(patched).toEqual({ board_name: "Renamed" });
});

test("sets the done column flag and shows the server state", async () => {
  let boards = [FIRST];
  let patched: unknown;
  server.use(
    detailHandler(() => boards),
    http.patch(`${REST_URL}/boards`, async ({ request }) => {
      patched = await request.json();
      boards = [{ ...FIRST, is_done_column: true }];
      return HttpResponse.json([{ id: FIRST.id }]);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const region = await openBoard("First");
  const checkbox = within(region).getByRole("checkbox", { name: "Done column for First" });
  expect(checkbox).not.toBeChecked();

  await user.click(checkbox);

  await waitFor(() =>
    expect(within(region).getByRole("checkbox", { name: "Done column for First" })).toBeChecked(),
  );
  expect(patched).toEqual({ is_done_column: true });
});

test("shows the chosen done flag while the save is still running", async () => {
  server.use(
    detailHandler(() => [FIRST]),
    http.patch(`${REST_URL}/boards`, () => new Promise<never>(() => {})),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const region = await openBoard("First");
  const checkbox = within(region).getByRole("checkbox", { name: "Done column for First" });
  await user.click(checkbox);

  await waitFor(() => expect(checkbox).toBeDisabled());
  expect(checkbox).toBeChecked();
});

test("deletes a board after a confirm and calls the function", async () => {
  let boards = [FIRST, SECOND];
  let rpcBody: unknown;
  server.use(
    detailHandler(() => boards),
    http.post(`${REST_URL}/rpc/delete_board`, async ({ request }) => {
      rpcBody = await request.json();
      boards = [SECOND];
      return HttpResponse.json(null);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const region = await openBoard("First");
  await user.click(within(region).getByRole("button", { name: "Delete" }));
  expect(within(region).getByText('Delete "First"?')).toBeInTheDocument();
  await user.click(within(region).getByRole("button", { name: "Delete board" }));

  await waitFor(() =>
    expect(screen.queryByRole("heading", { name: "First" })).not.toBeInTheDocument(),
  );
  expect(rpcBody).toEqual({ p_board_id: FIRST.id });
});

test("SB002 keeps the board and explains that it still has cards", async () => {
  let gets = 0;
  server.use(
    http.get(`${REST_URL}/kanban`, () => {
      gets += 1;
      return HttpResponse.json([{ id: KANBAN_ID, kanban_name: "Product", boards: [FIRST] }]);
    }),
    http.post(`${REST_URL}/rpc/delete_board`, () =>
      HttpResponse.json(
        { code: "SB002", message: "Board still has cards", details: null, hint: null },
        { status: 400 },
      ),
    ),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const region = await openBoard("First");
  await user.click(within(region).getByRole("button", { name: "Delete" }));
  await user.click(within(region).getByRole("button", { name: "Delete board" }));

  expect(await screen.findByRole("alert")).toHaveTextContent("still has cards");
  expect(screen.getByRole("heading", { name: "First" })).toBeInTheDocument();
  expect(gets).toBe(1);
});

test("SB001 refreshes the board view", async () => {
  const first = FIRST;
  let boards = [first];
  let gets = 0;
  server.use(
    http.get(`${REST_URL}/kanban`, () => {
      gets += 1;
      return HttpResponse.json([{ id: KANBAN_ID, kanban_name: "Product", boards }]);
    }),
    http.post(`${REST_URL}/rpc/delete_board`, () => {
      boards = [];
      return HttpResponse.json(
        { code: "SB001", message: "Board does not exist", details: null, hint: null },
        { status: 400 },
      );
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const region = await openBoard("First");
  await user.click(within(region).getByRole("button", { name: "Delete" }));
  await user.click(within(region).getByRole("button", { name: "Delete board" }));

  await waitFor(() =>
    expect(screen.queryByRole("heading", { name: "First" })).not.toBeInTheDocument(),
  );
  expect(gets).toBe(2);
});

test("a failed read shows a retry that loads the board", async () => {
  let calls = 0;
  server.use(
    http.get(`${REST_URL}/kanban`, () => {
      calls += 1;
      return calls === 1
        ? HttpResponse.json({ message: "failed" }, { status: 500 })
        : HttpResponse.json([{ id: KANBAN_ID, kanban_name: "Product", boards: [FIRST] }]);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  expect(await screen.findByText("Could not load this kanban.")).toBeInTheDocument();
  await user.click(screen.getByRole("button", { name: "Retry" }));
  expect(await screen.findByRole("heading", { name: "First" })).toBeInTheDocument();
});

test("a missing or deleted kanban shows a way back", async () => {
  server.use(http.get(`${REST_URL}/kanban`, () => HttpResponse.json([])));
  renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  expect(await screen.findByRole("heading", { name: "Kanban not found" })).toBeInTheDocument();
  expect(screen.getByRole("link", { name: "Back to kanbans" })).toHaveAttribute("href", "/kanbans");
});

test("a blank board name shows a field error and sends nothing", async () => {
  let posted = false;
  server.use(
    detailHandler(() => [FIRST]),
    http.post(`${REST_URL}/boards`, () => {
      posted = true;
      return HttpResponse.json([{ id: LAST_ID }], { status: 201 });
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const newBoard = await openBoard("New board");
  await user.click(within(newBoard).getByRole("button", { name: "Add board" }));

  expect(within(newBoard).getByText("Enter a name.")).toBeInTheDocument();
  expect(posted).toBe(false);
});
