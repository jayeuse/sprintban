import { act, fireEvent, screen, waitFor, within } from "@testing-library/react";
import { HttpResponse, http } from "msw";
import type { ReactNode } from "react";
import { beforeEach, expect, test, vi } from "vitest";

import { renderWithQuery } from "@/test/render";
import { server } from "@/test/server";
import { REST_URL } from "@/test/supabase";

import { KanbanBoard } from "./kanban-board";

// Next keeps useSearchParams in step with the History API, so a card needs no server request.
const { search } = vi.hoisted(() => ({ search: { value: "" } }));

vi.mock("next/link", () => ({
  default: ({ href, children }: { href: string; children: ReactNode }) => (
    <a href={href}>{children}</a>
  ),
}));

vi.mock("next/navigation", () => ({
  useSearchParams: () => new URLSearchParams(search.value),
}));

const KANBAN_ID = "44444444-4444-4444-8444-444444444444";
const FIRST_ID = "55555555-5555-4555-8555-555555555555";
const SECOND_ID = "66666666-6666-4666-8666-666666666666";
const LAST_ID = "77777777-7777-4777-8777-777777777777";
const FIRST_CARD_ID = "88888888-8888-4888-8888-888888888888";
const SECOND_CARD_ID = "99999999-9999-4999-8999-999999999999";
const NEW_CARD_ID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";

type CardRow = {
  id: string;
  board_id: string;
  card_name: string;
  description: string;
  position: number;
  version: number;
};

type BoardRow = {
  id: string;
  board_name: string;
  position: number;
  is_done_column: boolean;
  cards: CardRow[];
};

function card(
  id: string,
  board_id: string,
  card_name: string,
  position: number,
  extra: Partial<CardRow> = {},
): CardRow {
  return {
    id,
    board_id,
    card_name,
    description: "",
    position,
    version: 1,
    ...extra,
  };
}

function board(id: string, board_name: string, position: number, cards: CardRow[] = []): BoardRow {
  return { id, board_name, position, is_done_column: false, cards };
}

const FIRST = board(FIRST_ID, "First", 1000);
const SECOND = board(SECOND_ID, "Second", 2000);
const FIRST_CARD = card(FIRST_CARD_ID, FIRST_ID, "First card", 1000);
const SECOND_CARD = card(SECOND_CARD_ID, FIRST_ID, "Second card", 2000);

const push = vi.spyOn(window.history, "pushState");
const replace = vi.spyOn(window.history, "replaceState");
const back = vi.spyOn(window.history, "back").mockImplementation(() => {});

beforeEach(() => {
  search.value = "";
  push.mockClear();
  replace.mockClear();
  back.mockClear();
});

function detailHandler(getBoards: () => BoardRow[], capture?: (url: URL) => void) {
  return http.get(`${REST_URL}/kanban`, ({ request }) => {
    capture?.(new URL(request.url));
    return HttpResponse.json([{ id: KANBAN_ID, kanban_name: "Product", boards: getBoards() }]);
  });
}

async function openBoard(name: string): Promise<HTMLElement> {
  return screen.findByRole("region", { name });
}

function cardNames(region: HTMLElement): string[] {
  return within(region)
    .queryAllByRole("listitem")
    .map((item) => item.querySelector("[data-card-title]")?.textContent ?? "");
}

/** Column actions sit behind one button, so the header stays a heading. */
async function openOptions(user: ReturnType<typeof renderWithQuery>["user"], region: HTMLElement) {
  await user.click(within(region).getByRole("button", { name: /^Options for / }));
}

function deferred() {
  let resolve: () => void = () => {};
  const promise = new Promise<void>((done) => {
    resolve = done;
  });
  return { promise, resolve };
}

function emptyHistoryHandler() {
  return http.get(`${REST_URL}/events`, () => HttpResponse.json([]));
}

test("shows the kanban and its boards in the served order", async () => {
  let query: URL | undefined;
  server.use(
    detailHandler(
      () => [{ ...FIRST, cards: [SECOND_CARD, FIRST_CARD] }, SECOND],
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

  const first = await openBoard("First");
  expect(cardNames(first)).toEqual(["First card", "Second card"]);
  expect(within(await openBoard("Second")).getByText("No cards yet.")).toBeInTheDocument();

  expect(query?.searchParams.get("select")).toBe(
    "id,kanban_name,boards(id,board_name,position,is_done_column,cards(id,board_id,card_name,description,position,version,card_type,tag_ids,events(event_type,event_detail,created_at),workers:events(performed_by))),card_types(type_key,type_name,paper),card_tags(tag_id,tag_name,colour)",
  );
  expect(query?.searchParams.get("id")).toBe(`eq.${KANBAN_ID}`);
  expect(query?.searchParams.get("is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("boards.is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("boards.order")).toBe("position.asc,id.asc");
  expect(query?.searchParams.get("boards.cards.is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("boards.cards.order")).toBe("position.asc,id.asc");
});

test("adds a card last in its column", async () => {
  let boards = [{ ...FIRST, cards: [FIRST_CARD] }, SECOND];
  let rpcBody: unknown;
  server.use(
    detailHandler(() => boards),
    http.post(`${REST_URL}/rpc/create_card`, async ({ request }) => {
      rpcBody = await request.json();
      boards = [
        {
          ...FIRST,
          cards: [...(boards[0]?.cards ?? []), card(NEW_CARD_ID, FIRST_ID, "Last", 2000)],
        },
        SECOND,
      ];
      return HttpResponse.json(NEW_CARD_ID);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = await openBoard("First");
  await user.click(within(first).getByRole("button", { name: "Add card" }));
  await user.type(within(first).getByLabelText("New card name"), "  Last  ");
  await user.click(within(first).getByRole("button", { name: "Add card" }));

  await waitFor(() => expect(cardNames(first)).toEqual(["First card", "Last"]));
  expect(rpcBody).toEqual({ p_board_id: FIRST_ID, p_card_name: "Last" });
  expect(within(first).getByLabelText("New card name")).toHaveValue("");
  expect(within(await openBoard("Second")).getByText("No cards yet.")).toBeInTheDocument();
});

test("opens a card by click or Enter", async () => {
  server.use(detailHandler(() => [{ ...FIRST, cards: [FIRST_CARD] }]));
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = await openBoard("First");
  const cardButton = within(first).getByRole("button", { name: "First card" });

  const url = `/kanbans/${KANBAN_ID}?card=${FIRST_CARD_ID}`;
  await user.click(cardButton);
  expect(push).toHaveBeenCalledWith(null, "", url);

  push.mockClear();
  cardButton.focus();
  await user.keyboard("{Enter}");
  expect(push).toHaveBeenCalledWith(null, "", url);
});

test("closing a card opened from the board goes back and returns focus to it", async () => {
  server.use(detailHandler(() => [{ ...FIRST, cards: [FIRST_CARD] }]));
  const { user, rerenderWithQuery } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  await user.click(await screen.findByRole("button", { name: "First card" }));
  search.value = `card=${FIRST_CARD_ID}`;
  rerenderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);
  const dialog = await screen.findByRole("dialog", { name: "Card" });
  await user.click(within(dialog).getByRole("button", { name: "Close card" }));
  expect(back).toHaveBeenCalledTimes(1);
  expect(replace).not.toHaveBeenCalled();

  search.value = "";
  rerenderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);
  await waitFor(() => expect(screen.getByRole("button", { name: "First card" })).toHaveFocus());
});

test("closing a card opened by its link removes it from the URL without leaving", async () => {
  server.use(detailHandler(() => [{ ...FIRST, cards: [FIRST_CARD] }]));
  search.value = `card=${FIRST_CARD_ID}`;
  renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  // Escape closes a dialog by firing its close event.
  const dialog = await screen.findByRole("dialog", { name: "Card" });
  fireEvent(dialog, new Event("close"));

  expect(replace).toHaveBeenCalledWith(null, "", `/kanbans/${KANBAN_ID}`);
  expect(back).not.toHaveBeenCalled();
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
  await user.click(within(newBoard).getByRole("button", { name: "New board" }));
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
  await openOptions(user, region);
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
  await openOptions(user, region);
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
  await openOptions(user, region);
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
  await openOptions(user, region);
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
  await openOptions(user, region);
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
  await openOptions(user, region);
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
  await user.click(within(newBoard).getByRole("button", { name: "New board" }));
  await user.click(within(newBoard).getByRole("button", { name: "Add board" }));

  expect(within(newBoard).getByText("Enter a name.")).toBeInTheDocument();
  expect(posted).toBe(false);
});

test("a failed refresh keeps the board and the typed text", async () => {
  server.use(detailHandler(() => [FIRST]));
  const { user, client } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const region = await openBoard("First");
  await user.click(within(region).getByRole("button", { name: "Add card" }));
  await user.type(within(region).getByLabelText("New card name"), "Half typed");
  server.use(
    http.get(`${REST_URL}/kanban`, () => HttpResponse.json({ message: "down" }, { status: 500 })),
  );
  await act(() => client.invalidateQueries());

  expect(await screen.findByText("Could not load this kanban.")).toBeInTheDocument();
  expect(screen.getByLabelText("New card name")).toHaveValue("Half typed");
});

function headingNames(): (string | null)[] {
  return screen.getAllByRole("heading", { level: 2 }).map((heading) => heading.textContent);
}

test("moves a board left and right with its buttons and keeps the server order", async () => {
  let boards = [FIRST, SECOND];
  let getCalls = 0;
  const bodies: unknown[] = [];
  const gate = deferred();
  server.use(
    detailHandler(
      () => boards,
      () => {
        getCalls += 1;
      },
    ),
    http.post(`${REST_URL}/rpc/move_board`, async ({ request }) => {
      const body: unknown = await request.json();
      bodies.push(body);
      if (bodies.length === 1) {
        await gate.promise;
        boards = [SECOND, FIRST];
      } else {
        boards = [FIRST, SECOND];
      }
      return HttpResponse.json(null);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const second = await openBoard("Second");
  await openOptions(user, second);
  await user.click(within(second).getByRole("button", { name: 'Move "Second" left' }));

  expect(headingNames()).toEqual(["Second", "First", "New board"]);
  expect(getCalls).toBe(1);

  gate.resolve();
  await waitFor(() => expect(getCalls).toBe(2));
  await waitFor(() => expect(headingNames()).toEqual(["Second", "First", "New board"]));

  const movedSecond = await openBoard("Second");
  await openOptions(user, movedSecond);
  await user.click(within(movedSecond).getByRole("button", { name: 'Move "Second" right' }));
  await waitFor(() => expect(headingNames()).toEqual(["First", "Second", "New board"]));

  expect(bodies).toEqual([
    { p_board_id: SECOND_ID, p_after_id: null },
    { p_board_id: SECOND_ID, p_after_id: FIRST_ID },
  ]);
});

test("moves a card to another board with Move to and keeps unsaved edits", async () => {
  let boards = [{ ...FIRST, cards: [FIRST_CARD] }, SECOND];
  let getCalls = 0;
  let moveBody: unknown;
  const gate = deferred();
  search.value = `card=${FIRST_CARD_ID}`;
  server.use(
    detailHandler(
      () => boards,
      () => {
        getCalls += 1;
      },
    ),
    emptyHistoryHandler(),
    http.post(`${REST_URL}/rpc/move_card`, async ({ request }) => {
      moveBody = await request.json();
      await gate.promise;
      boards = [
        { ...FIRST, cards: [] },
        { ...SECOND, cards: [{ ...FIRST_CARD, version: 2 }] },
      ];
      return HttpResponse.json(2);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const dialog = await screen.findByRole("dialog", { name: "Card" });
  await user.click(await within(dialog).findByRole("button", { name: "Turn over" }));
  const moveButton = within(dialog).getByRole("button", { name: "Move card" });
  expect(moveButton).toBeDisabled();

  await user.selectOptions(within(dialog).getByLabelText("Move to board"), SECOND_ID);
  await user.click(moveButton);

  expect(
    await within(await openBoard("Second")).findByRole("button", { name: "First card" }),
  ).toBeInTheDocument();
  expect(within(dialog).getByRole("button", { name: "Moving…" })).toBeDisabled();
  expect(getCalls).toBe(1);

  gate.resolve();
  await waitFor(() => expect(getCalls).toBe(2));
  expect(
    within(await openBoard("Second")).getByRole("button", { name: "First card" }),
  ).toBeInTheDocument();
  expect(moveBody).toEqual({
    p_card_id: FIRST_CARD_ID,
    p_version: 1,
    p_board_id: SECOND_ID,
    p_after_id: null,
  });
});

test("moves a card after a named card in the same column", async () => {
  let boards = [{ ...FIRST, cards: [FIRST_CARD, SECOND_CARD] }];
  let moveBody: unknown;
  search.value = `card=${FIRST_CARD_ID}`;
  server.use(
    detailHandler(() => boards),
    emptyHistoryHandler(),
    http.post(`${REST_URL}/rpc/move_card`, async ({ request }) => {
      moveBody = await request.json();
      boards = [
        {
          ...FIRST,
          cards: [
            { ...SECOND_CARD, position: 1000 },
            { ...FIRST_CARD, position: 2000, version: 2 },
          ],
        },
      ];
      return HttpResponse.json(2);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const dialog = await screen.findByRole("dialog", { name: "Card" });
  await user.click(await within(dialog).findByRole("button", { name: "Turn over" }));
  await user.selectOptions(within(dialog).getByLabelText("Move to board"), FIRST_ID);
  await user.selectOptions(within(dialog).getByLabelText("Place after"), SECOND_CARD_ID);
  await user.click(within(dialog).getByRole("button", { name: "Move card" }));

  await waitFor(() =>
    expect(moveBody).toEqual({
      p_card_id: FIRST_CARD_ID,
      p_version: 1,
      p_board_id: FIRST_ID,
      p_after_id: SECOND_CARD_ID,
    }),
  );
  await waitFor(() =>
    expect(cardNames(screen.getByRole("region", { name: "First" }))).toEqual([
      "Second card",
      "First card",
    ]),
  );
});

test("SB003 says the card changed elsewhere and shows the server state", async () => {
  const boards = [{ ...FIRST, cards: [FIRST_CARD] }, SECOND];
  let getCalls = 0;
  const gate = deferred();
  search.value = `card=${FIRST_CARD_ID}`;
  server.use(
    detailHandler(
      () => boards,
      () => {
        getCalls += 1;
      },
    ),
    emptyHistoryHandler(),
    http.post(`${REST_URL}/rpc/move_card`, async () => {
      await gate.promise;
      return HttpResponse.json(
        { code: "SB003", message: "Card version is stale", details: null, hint: null },
        { status: 400 },
      );
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const dialog = await screen.findByRole("dialog", { name: "Card" });
  await user.click(await within(dialog).findByRole("button", { name: "Turn over" }));
  await user.selectOptions(within(dialog).getByLabelText("Move to board"), SECOND_ID);
  await user.click(within(dialog).getByRole("button", { name: "Move card" }));

  expect(
    await within(await openBoard("Second")).findByRole("button", { name: "First card" }),
  ).toBeInTheDocument();

  gate.resolve();
  expect(await screen.findByText(/changed elsewhere, so it was not moved/i)).toBeInTheDocument();
  await waitFor(() => expect(getCalls).toBe(2));
  expect(
    within(await openBoard("First")).getByRole("button", { name: "First card" }),
  ).toBeInTheDocument();
  expect(
    within(await openBoard("Second")).queryByRole("button", { name: "First card" }),
  ).not.toBeInTheDocument();
});

test("SB001 says the card is no longer there and shows the server state", async () => {
  let boards = [{ ...FIRST, cards: [FIRST_CARD] }, SECOND];
  let getCalls = 0;
  search.value = `card=${FIRST_CARD_ID}`;
  server.use(
    detailHandler(
      () => boards,
      () => {
        getCalls += 1;
      },
    ),
    emptyHistoryHandler(),
    http.post(`${REST_URL}/rpc/move_card`, () => {
      boards = [{ ...FIRST, cards: [] }, SECOND];
      return HttpResponse.json(
        { code: "SB001", message: "Card does not exist", details: null, hint: null },
        { status: 400 },
      );
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const dialog = await screen.findByRole("dialog", { name: "Card" });
  await user.click(await within(dialog).findByRole("button", { name: "Turn over" }));
  await user.selectOptions(within(dialog).getByLabelText("Move to board"), SECOND_ID);
  await user.click(within(dialog).getByRole("button", { name: "Move card" }));

  expect(await screen.findByText(/is no longer there/i)).toBeInTheDocument();
  await waitFor(() => expect(getCalls).toBe(2));
  expect(await screen.findByText("Card not found.")).toBeInTheDocument();
  expect(
    within(await openBoard("First")).queryByRole("button", { name: "First card" }),
  ).not.toBeInTheDocument();
});

test("an earlier move does not refetch over a later optimistic move", async () => {
  const LAST = board(LAST_ID, "Last", 3000);
  let boards = [FIRST, SECOND, LAST];
  let getCalls = 0;
  let firstSettled = false;
  const first = deferred();
  const second = deferred();
  server.use(
    detailHandler(
      () => boards,
      () => {
        getCalls += 1;
      },
    ),
    http.post(`${REST_URL}/rpc/move_board`, async ({ request }) => {
      const body: unknown = await request.json();
      const boardId =
        typeof body === "object" && body !== null && "p_board_id" in body
          ? String(body.p_board_id)
          : "";
      if (boardId === SECOND_ID) {
        await first.promise;
        boards = [SECOND, FIRST, LAST];
        firstSettled = true;
      } else {
        await second.promise;
        boards = [FIRST, SECOND, LAST];
      }
      return HttpResponse.json(null);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  await openOptions(user, await openBoard("Second"));
  await user.click(
    within(await openBoard("Second")).getByRole("button", { name: 'Move "Second" left' }),
  );
  expect(headingNames()).toEqual(["Second", "First", "Last", "New board"]);

  await openOptions(user, await openBoard("First"));
  await user.click(
    within(await openBoard("First")).getByRole("button", { name: 'Move "First" left' }),
  );
  expect(headingNames()).toEqual(["First", "Second", "Last", "New board"]);

  first.resolve();
  await waitFor(() => expect(firstSettled).toBe(true));
  expect(getCalls).toBe(1);
  expect(headingNames()).toEqual(["First", "Second", "Last", "New board"]);

  second.resolve();
  await waitFor(() => expect(getCalls).toBe(2));
  await waitFor(() => expect(headingNames()).toEqual(["First", "Second", "Last", "New board"]));
});

test("a note says its type and its days in the column", async () => {
  const sixDaysAgo = new Date(Date.now() - 6 * 86_400_000).toISOString();
  server.use(
    detailHandler(() => [
      {
        ...FIRST,
        cards: [
          {
            ...FIRST_CARD,
            card_type: "bug",
            events: [{ event_type: "created", event_detail: {}, created_at: sixDaysAgo }],
          },
        ],
      },
    ]),
  );
  renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const note = await screen.findByRole("button", { name: "First card" });
  expect(note).toHaveAccessibleDescription("Bug, 6 days in this column");
});

test("a marker shows only the notes of its type, and a second press shows all", async () => {
  server.use(
    detailHandler(() => [{ ...FIRST, cards: [{ ...FIRST_CARD, card_type: "bug" }, SECOND_CARD] }]),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = await openBoard("First");
  const marker = screen.getByRole("button", { name: "Show only Bug" });
  await user.click(marker);
  expect(marker).toHaveAttribute("aria-pressed", "true");
  expect(cardNames(first)).toEqual(["First card"]);
  expect(within(first).getByText("1 of 2")).toBeInTheDocument();

  await user.click(marker);
  expect(cardNames(first)).toEqual(["First card", "Second card"]);
});

test("the note pad starts a card in the first column", async () => {
  server.use(detailHandler(() => [FIRST, SECOND]));
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = await openBoard("First");
  await user.click(screen.getByRole("button", { name: "New card" }));
  expect(within(first).getByLabelText("New card name")).toHaveFocus();
});

test("a new note stays visible when another type is filtered", async () => {
  let cards = [{ ...FIRST_CARD, card_type: "bug" }];
  server.use(
    detailHandler(() => [{ ...FIRST, cards }]),
    http.post(`${REST_URL}/rpc/create_card`, () => {
      cards = [...cards, { ...SECOND_CARD, card_type: "task" }];
      return HttpResponse.json(SECOND_CARD.id);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = await openBoard("First");
  await user.click(screen.getByRole("button", { name: "Show only Bug" }));
  await user.click(within(first).getByRole("button", { name: "Add card" }));
  await user.type(within(first).getByLabelText("New card name"), "Second card{Enter}");

  await waitFor(() => expect(cardNames(first)).toEqual(["First card", "Second card"]));
});

test("focus goes back to the options button after a board moves from its menu", async () => {
  server.use(
    detailHandler(() => [FIRST, SECOND]),
    http.post(`${REST_URL}/rpc/move_board`, () => new HttpResponse(null, { status: 204 })),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = await openBoard("First");
  await openOptions(user, first);
  await user.click(within(first).getByRole("button", { name: 'Move "First" right' }));

  expect(screen.getByRole("button", { name: "Options for First" })).toHaveFocus();
});

test("Enter writes a card and leaves a blank note ready, Escape puts it away", async () => {
  const posted: unknown[] = [];
  server.use(
    detailHandler(() => [FIRST]),
    http.post(`${REST_URL}/rpc/create_card`, async ({ request }) => {
      posted.push(await request.json());
      return HttpResponse.json(FIRST_CARD_ID);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = await openBoard("First");
  expect(within(first).queryByLabelText("New card name")).not.toBeInTheDocument();
  await user.click(within(first).getByRole("button", { name: "Add card" }));
  await user.type(within(first).getByLabelText("New card name"), "One{Enter}");
  await waitFor(() => expect(within(first).getByLabelText("New card name")).toHaveValue(""));
  await user.type(within(first).getByLabelText("New card name"), "Two{Escape}");

  expect(within(first).queryByLabelText("New card name")).not.toBeInTheDocument();
  expect(posted).toEqual([{ p_board_id: FIRST_ID, p_card_name: "One" }]);
});

test("leaving the blank note keeps what was written on it", async () => {
  const posted: unknown[] = [];
  server.use(
    detailHandler(() => [FIRST]),
    http.post(`${REST_URL}/rpc/create_card`, async ({ request }) => {
      posted.push(await request.json());
      return HttpResponse.json(FIRST_CARD_ID);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = await openBoard("First");
  await user.click(within(first).getByRole("button", { name: "Add card" }));
  await user.type(within(first).getByLabelText("New card name"), "Kept");
  await user.click(screen.getByRole("heading", { level: 1 }));

  await waitFor(() => expect(posted).toEqual([{ p_board_id: FIRST_ID, p_card_name: "Kept" }]));
  expect(within(first).queryByLabelText("New card name")).not.toBeInTheDocument();
});
