import { screen, waitFor, within } from "@testing-library/react";
import { HttpResponse, delay, http } from "msw";
import type { ReactNode } from "react";
import { expect, test, vi } from "vitest";

import { renderWithQuery } from "@/test/render";
import { server } from "@/test/server";
import { REST_URL } from "@/test/supabase";

import { KanbanList } from "./kanban-list";

vi.mock("next/link", () => ({
  default: ({
    href,
    children,
    "aria-label": ariaLabel,
  }: {
    href: string;
    children: ReactNode;
    "aria-label"?: string;
  }) => (
    <a href={href} aria-label={ariaLabel}>
      {children}
    </a>
  ),
}));

const ALPHA = { id: "11111111-1111-4111-8111-111111111111", kanban_name: "Alpha" };
const BETA = { id: "22222222-2222-4222-8222-222222222222", kanban_name: "Beta" };
const GAMMA = { id: "33333333-3333-4333-8333-333333333333", kanban_name: "Gamma" };

type KanbanRow = { id: string; kanban_name: string; boards?: unknown[] };

function listHandler(getRows: () => KanbanRow[], capture?: (url: URL) => void) {
  return http.get(`${REST_URL}/kanban`, ({ request }) => {
    capture?.(new URL(request.url));
    return HttpResponse.json(getRows());
  });
}

function findRow(name: string): HTMLElement {
  const row = screen.getByText(name).closest("li");
  if (!(row instanceof HTMLElement)) throw new Error(`No row for ${name}`);
  return row;
}

test("lists kanbans oldest first in the order the server returns", async () => {
  let query: URL | undefined;
  server.use(
    listHandler(
      () => [ALPHA, BETA],
      (url) => {
        query = url;
      },
    ),
  );
  renderWithQuery(<KanbanList />);

  expect(await screen.findByText("Alpha")).toBeInTheDocument();
  const [first, second] = within(screen.getByRole("list")).getAllByRole("listitem");
  expect(first).toHaveTextContent("Alpha");
  expect(second).toHaveTextContent("Beta");
  expect(screen.getByRole("link", { name: "Open Alpha" })).toHaveAttribute(
    "href",
    `/kanbans/${ALPHA.id}`,
  );
  expect(query?.searchParams.get("select")).toBe(
    "id,kanban_name,boards(id,board_name,position,is_done_column,cards(id,card_type,position)),card_types(type_key,paper)",
  );
  expect(query?.searchParams.get("boards.is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("boards.cards.is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("order")).toBe("created_at.asc,id.asc");
});

test("shows a loading status before the list arrives", async () => {
  server.use(
    http.get(`${REST_URL}/kanban`, async () => {
      await delay(100);
      return HttpResponse.json([ALPHA]);
    }),
  );
  renderWithQuery(<KanbanList />);

  expect(screen.getByRole("status", { name: "Loading" })).toBeInTheDocument();
  expect(await screen.findByText("Alpha")).toBeInTheDocument();
  expect(screen.queryByRole("status", { name: "Loading" })).not.toBeInTheDocument();
});

test("shows an empty state that keeps the list structure", async () => {
  server.use(listHandler(() => []));
  renderWithQuery(<KanbanList />);

  const list = await screen.findByRole("list");
  expect(
    within(list).getByText("No kanbans yet. Write the name of your first one."),
  ).toBeInTheDocument();
  expect(screen.getByLabelText("Kanban name")).toBeInTheDocument();
});

test("creates a kanban with a trimmed name and shows the server state", async () => {
  let rows: KanbanRow[] = [ALPHA];
  let posted: unknown;
  server.use(
    listHandler(() => rows),
    http.post(`${REST_URL}/kanban`, async ({ request }) => {
      posted = await request.json();
      rows = [...rows, GAMMA];
      return HttpResponse.json([{ id: GAMMA.id }], { status: 201 });
    }),
  );
  const { user } = renderWithQuery(<KanbanList />);

  await screen.findByText("Alpha");
  await user.click(screen.getByRole("button", { name: "New kanban" }));
  await user.type(screen.getByLabelText("Kanban name"), "  Gamma  ");
  await user.click(screen.getByRole("button", { name: "Create kanban" }));

  expect(await screen.findByText("Gamma")).toBeInTheDocument();
  expect(posted).toEqual({ kanban_name: "Gamma" });
  expect(screen.getByLabelText("Kanban name")).toHaveValue("");
});

test("a blank or long name shows a field error and sends nothing", async () => {
  let posted = false;
  server.use(
    listHandler(() => []),
    http.post(`${REST_URL}/kanban`, () => {
      posted = true;
      return HttpResponse.json([{ id: ALPHA.id }], { status: 201 });
    }),
  );
  const { user } = renderWithQuery(<KanbanList />);

  await screen.findByRole("list");
  await user.click(screen.getByRole("button", { name: "Create kanban" }));
  expect(screen.getByText("Enter a name.")).toBeInTheDocument();
  expect(screen.getByLabelText("Kanban name")).toHaveAttribute("aria-invalid", "true");

  await user.type(screen.getByLabelText("Kanban name"), "a".repeat(201));
  await user.click(screen.getByRole("button", { name: "Create kanban" }));
  expect(screen.getByText("Use 200 characters or fewer.")).toBeInTheDocument();
  expect(posted).toBe(false);
});

test("a failed create shows a message and keeps the typed name", async () => {
  server.use(
    listHandler(() => []),
    http.post(`${REST_URL}/kanban`, () =>
      HttpResponse.json({ message: "failed" }, { status: 500 }),
    ),
  );
  const { user } = renderWithQuery(<KanbanList />);

  await screen.findByRole("list");
  await user.type(screen.getByLabelText("Kanban name"), "Gamma");
  await user.click(screen.getByRole("button", { name: "Create kanban" }));

  expect(await screen.findByRole("alert")).toHaveTextContent("Could not save the name. Try again.");
  expect(screen.getByLabelText("Kanban name")).toHaveValue("Gamma");
});

test("renames a kanban and shows the server state", async () => {
  let rows: KanbanRow[] = [ALPHA];
  let patched: unknown;
  server.use(
    listHandler(() => rows),
    http.patch(`${REST_URL}/kanban`, async ({ request }) => {
      expect(new URL(request.url).searchParams.get("id")).toBe(`eq.${ALPHA.id}`);
      patched = await request.json();
      rows = [{ id: ALPHA.id, kanban_name: "Gamma" }];
      return HttpResponse.json([{ id: ALPHA.id }]);
    }),
  );
  const { user } = renderWithQuery(<KanbanList />);

  await screen.findByText("Alpha");
  const row = findRow("Alpha");
  await user.click(within(row).getByRole("button", { name: "Rename" }));
  const input = within(row).getByLabelText("Kanban name");
  await user.clear(input);
  await user.type(input, "Gamma");
  await user.click(within(row).getByRole("button", { name: "Save name" }));

  expect(await screen.findByText("Gamma")).toBeInTheDocument();
  expect(patched).toEqual({ kanban_name: "Gamma" });
});

test("deletes only after a confirm that names the kanban", async () => {
  let rows: KanbanRow[] = [ALPHA, BETA];
  let patched: unknown;
  server.use(
    listHandler(() => rows),
    http.patch(`${REST_URL}/kanban`, async ({ request }) => {
      patched = await request.json();
      rows = [BETA];
      return HttpResponse.json([{ id: ALPHA.id }]);
    }),
  );
  const { user } = renderWithQuery(<KanbanList />);

  await screen.findByText("Alpha");
  const row = findRow("Alpha");
  await user.click(within(row).getByRole("button", { name: "Delete" }));
  expect(within(row).getByText('Delete "Alpha"?')).toBeInTheDocument();
  expect(patched).toBeUndefined();

  await user.click(within(row).getByRole("button", { name: "Delete kanban" }));
  await waitFor(() => expect(screen.queryByText("Alpha")).not.toBeInTheDocument());
  expect(patched).toEqual({ is_deleted: true });
});

test("a failed read shows a retry that loads the list", async () => {
  let calls = 0;
  server.use(
    http.get(`${REST_URL}/kanban`, () => {
      calls += 1;
      return calls === 1
        ? HttpResponse.json({ message: "failed" }, { status: 500 })
        : HttpResponse.json([ALPHA]);
    }),
  );
  const { user } = renderWithQuery(<KanbanList />);

  expect(await screen.findByText("Could not load your kanbans.")).toBeInTheDocument();
  await user.click(screen.getByRole("button", { name: "Retry" }));
  expect(await screen.findByText("Alpha")).toBeInTheDocument();
});

test("each kanban shows a small picture of its board", async () => {
  server.use(
    listHandler(() => [
      {
        ...ALPHA,
        boards: [
          {
            id: "b1111111-1111-4111-8111-111111111111",
            board_name: "To do",
            position: 1000,
            is_done_column: false,
            cards: [
              { id: "c1111111-1111-4111-8111-111111111111", card_type: "bug", position: 1000 },
              { id: "c2222222-2222-4222-8222-222222222222", card_type: "task", position: 2000 },
            ],
          },
          {
            id: "b2222222-2222-4222-8222-222222222222",
            board_name: "Done",
            position: 2000,
            is_done_column: true,
            cards: [],
          },
        ],
      },
    ]),
  );
  renderWithQuery(<KanbanList />);

  await screen.findByText("Alpha");
  const tile = findRow("Alpha");
  expect(tile).toHaveTextContent("2 columns, 2 notes");
  expect(within(tile).getByText("To do")).toBeInTheDocument();
  expect(tile.querySelectorAll(".paper-pink")).toHaveLength(1);
});
