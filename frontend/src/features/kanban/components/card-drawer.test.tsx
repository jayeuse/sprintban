import { act, fireEvent, screen, waitFor, within } from "@testing-library/react";
import userEvent, { type UserEvent } from "@testing-library/user-event";
import { HttpResponse, delay, http } from "msw";
import { expect, test, vi } from "vitest";

import { renderWithQuery } from "@/test/render";
import { server } from "@/test/server";
import { REST_URL } from "@/test/supabase";

import { KanbanMovesProvider } from "../move-controller";
import { CardDrawer } from "./card-drawer";

const KANBAN_ID = "44444444-4444-4444-8444-444444444444";
const BOARD_ID = "55555555-5555-4555-8555-555555555555";
const CARD_ID = "88888888-8888-4888-8888-888888888888";
const OTHER_CARD_ID = "99999999-9999-4999-8999-999999999999";

type CardRow = {
  id: string;
  board_id: string;
  card_name: string;
  description: string;
  position: number;
  version: number;
};

type EventRow = {
  id: string;
  event_type: string;
  event_detail: unknown;
  created_at: string;
};

const CARD: CardRow = {
  id: CARD_ID,
  board_id: BOARD_ID,
  card_name: "Fix login",
  description: "Make it work",
  position: 1000,
  version: 1,
};

const CREATED: EventRow = {
  id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
  event_type: "created",
  event_detail: { card_name: "Fix login", board_id: BOARD_ID, board_name: "Todo" },
  created_at: "2026-12-10T09:00:00+00:00",
};

const EDITED: EventRow = {
  id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
  event_type: "edited",
  event_detail: {
    changes: {
      card_name: { from: "Fix login", to: "Fix login page" },
      description: { from: "Make it work", to: "Make it work everywhere" },
    },
  },
  created_at: "2026-12-10T10:00:00+00:00",
};

const MOVED: EventRow = {
  id: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
  event_type: "moved",
  event_detail: {
    from_board_id: BOARD_ID,
    from_board_name: "Todo",
    to_board_id: "66666666-6666-4666-8666-666666666666",
    to_board_name: "Doing",
  },
  created_at: "2026-12-10T11:00:00+00:00",
};

function kanbanHandler(getCards: () => CardRow[], onRequest?: () => void) {
  return http.get(`${REST_URL}/kanban`, () => {
    onRequest?.();
    return HttpResponse.json([
      {
        id: KANBAN_ID,
        kanban_name: "Product",
        boards: [
          {
            id: BOARD_ID,
            board_name: "Todo",
            position: 1000,
            is_done_column: false,
            cards: getCards(),
          },
        ],
      },
    ]);
  });
}

/** Takes the pen off the note, which keeps what was written. */
function stopWriting() {
  const active = document.activeElement;
  act(() => {
    if (active instanceof HTMLElement) active.blur();
  });
}

async function turnOver(user: UserEvent) {
  await user.click(await screen.findByRole("button", { name: "Turn over" }));
}

function historyHandler(getEvents: () => EventRow[], onRequest?: (url: URL) => void) {
  return http.get(`${REST_URL}/events`, ({ request }) => {
    onRequest?.(new URL(request.url));
    return HttpResponse.json(getEvents());
  });
}

test("shows the card and its history oldest first in plain words", async () => {
  let query: URL | undefined;
  server.use(
    kanbanHandler(() => [CARD]),
    historyHandler(
      () => [CREATED, EDITED, MOVED],
      (url) => {
        query = url;
      },
    ),
  );
  renderWithQuery(<CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />);

  expect(await screen.findByLabelText("Card name")).toHaveValue("Fix login");
  expect(screen.getByLabelText("Description")).toHaveValue("Make it work");

  await turnOver(userEvent.setup());
  const history = await screen.findByRole("list", { name: "Card history" });
  const items = within(history).getAllByRole("listitem");
  expect(items).toHaveLength(3);
  expect(items[0]).toHaveTextContent('Created "Fix login" in "Todo".');
  expect(items[1]).toHaveTextContent(
    'Renamed "Fix login" to "Fix login page" and edited the description.',
  );
  expect(items[2]).toHaveTextContent('Moved from "Todo" to "Doing".');

  expect(query?.searchParams.get("card_id")).toBe(`eq.${CARD_ID}`);
  expect(query?.searchParams.get("select")).toBe("id,event_type,event_detail,created_at");
  expect(query?.searchParams.get("order")).toBe("created_at.asc,id.asc");
});

test("an unknown event shape shows a generic line instead of crashing", async () => {
  server.use(
    kanbanHandler(() => [CARD]),
    historyHandler(() => [
      CREATED,
      {
        ...MOVED,
        id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
        event_type: "archived",
      },
      {
        ...EDITED,
        id: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
        event_detail: { changes: "not the expected shape" },
      },
    ]),
  );
  renderWithQuery(<CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />);

  await turnOver(userEvent.setup());
  const history = await screen.findByRole("list", { name: "Card history" });
  const items = within(history).getAllByRole("listitem");
  expect(items[1]).toHaveTextContent("Changed the card.");
  expect(items[2]).toHaveTextContent("Changed the card.");
});

test("saves the name and description with the loaded version and shows the server state", async () => {
  let card = CARD;
  let events = [CREATED];
  let boardCalls = 0;
  let historyCalls = 0;
  let updateBody: unknown;
  server.use(
    kanbanHandler(
      () => [card],
      () => {
        boardCalls += 1;
      },
    ),
    historyHandler(
      () => events,
      () => {
        historyCalls += 1;
      },
    ),
    http.post(`${REST_URL}/rpc/update_card`, async ({ request }) => {
      updateBody = await request.json();
      card = {
        ...card,
        card_name: "Fix login page",
        description: "Make it work everywhere",
        version: 2,
      };
      events = [CREATED, EDITED];
      return HttpResponse.json(2);
    }),
  );
  const { user } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />,
  );

  const name = await screen.findByLabelText("Card name");
  const description = screen.getByLabelText("Description");
  await user.clear(name);
  await user.type(name, "Fix login page");
  await user.clear(description);
  await user.type(description, "Make it work everywhere");
  stopWriting();

  await waitFor(() => expect(boardCalls).toBe(2));
  expect(updateBody).toEqual({
    p_card_id: CARD_ID,
    p_version: 1,
    p_card_name: "Fix login page",
    p_description: "Make it work everywhere",
  });
  expect(await screen.findByText("Saved.")).toBeInTheDocument();
  expect(name).toHaveValue("Fix login page");
  expect(description).toHaveValue("Make it work everywhere");
  await turnOver(user);
  expect(
    await screen.findByText('Renamed "Fix login" to "Fix login page" and edited the description.'),
  ).toBeInTheDocument();
  expect(historyCalls).toBeGreaterThanOrEqual(1);
});

test("SB003 keeps the typed text, reloads the card and history, and saves with the new version", async () => {
  let card = CARD;
  let events = [CREATED];
  let boardCalls = 0;
  const updateBodies: unknown[] = [];
  server.use(
    kanbanHandler(
      () => [card],
      () => {
        boardCalls += 1;
      },
    ),
    historyHandler(() => events),
    http.post(`${REST_URL}/rpc/update_card`, async ({ request }) => {
      updateBodies.push(await request.json());
      if (updateBodies.length === 1) {
        card = {
          ...card,
          card_name: "Server name",
          description: "Server text",
          version: 2,
        };
        events = [CREATED, { ...EDITED, event_detail: { changes: {} } }];
        return HttpResponse.json(
          { code: "SB003", message: "Stale version", details: null, hint: null },
          { status: 400 },
        );
      }
      return HttpResponse.json(3);
    }),
  );
  const { user } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />,
  );

  const name = await screen.findByLabelText("Card name");
  const description = screen.getByLabelText("Description");
  await user.clear(name);
  await user.type(name, "Mine");
  await user.clear(description);
  await user.type(description, "Mine text");
  stopWriting();

  expect(await screen.findByText(/changed elsewhere/i)).toBeInTheDocument();
  expect(name).toHaveValue("Mine");
  expect(description).toHaveValue("Mine text");
  await waitFor(() => expect(boardCalls).toBeGreaterThanOrEqual(2));

  // Touching the note again must not replace the other change by itself.
  await user.click(name);
  stopWriting();
  expect(updateBodies).toHaveLength(1);

  await user.click(screen.getByRole("button", { name: "Load saved version" }));
  await waitFor(() => expect(name).toHaveValue("Server name"));
  expect(description).toHaveValue("Server text");

  await user.type(name, " too");
  stopWriting();
  await waitFor(() => expect(updateBodies).toHaveLength(2));
  expect(updateBodies[1]).toMatchObject({ p_version: 2, p_card_name: "Server name too" });
});

test("SB001 refreshes the board and shows that the card is gone", async () => {
  let cards = [CARD];
  let boardCalls = 0;
  server.use(
    kanbanHandler(
      () => cards,
      () => {
        boardCalls += 1;
      },
    ),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/update_card`, () => {
      cards = [];
      return HttpResponse.json(
        { code: "SB001", message: "Card does not exist", details: null, hint: null },
        { status: 400 },
      );
    }),
  );
  const { user } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />,
  );

  const name = await screen.findByLabelText("Card name");
  await user.clear(name);
  await user.type(name, "Mine");
  stopWriting();

  await waitFor(() => expect(boardCalls).toBeGreaterThanOrEqual(2));
  expect(await screen.findByText("Card not found.")).toBeInTheDocument();
  expect(screen.getByRole("button", { name: "Close card" })).toBeInTheDocument();
});

test("delete asks first, calls the function, and closes the drawer", async () => {
  let cards = [CARD];
  let deleteBody: unknown;
  server.use(
    kanbanHandler(() => cards),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/delete_card`, async ({ request }) => {
      deleteBody = await request.json();
      cards = [];
      return HttpResponse.json(null);
    }),
  );
  const onClose = vi.fn();
  const { user } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={onClose} />,
  );

  await turnOver(user);
  await user.click(screen.getByRole("button", { name: "Delete" }));
  expect(screen.getByText('Delete "Fix login"?')).toBeInTheDocument();
  expect(deleteBody).toBeUndefined();

  await user.click(screen.getByRole("button", { name: "Delete card" }));
  await waitFor(() => expect(onClose).toHaveBeenCalled());
  expect(deleteBody).toEqual({ p_card_id: CARD_ID });
});

test("a missing, deleted, foreign, or invalid card shows not found with a close button", async () => {
  server.use(kanbanHandler(() => [CARD]));
  for (const cardId of [OTHER_CARD_ID, "not-a-uuid"]) {
    const onClose = vi.fn();
    const { unmount } = renderWithQuery(
      <CardDrawer kanbanId={KANBAN_ID} cardId={cardId} onClose={onClose} />,
    );

    expect(await screen.findByText("Card not found.")).toBeInTheDocument();
    await screen.findByRole("button", { name: "Close card" }).then((button) => button.click());
    expect(onClose).toHaveBeenCalled();
    unmount();
  }
});

test("history loading and failure states show, and retry loads the history", async () => {
  let calls = 0;
  server.use(
    kanbanHandler(() => [CARD]),
    http.get(`${REST_URL}/events`, async () => {
      calls += 1;
      if (calls === 1) {
        await delay(100);
        return HttpResponse.json({ message: "failed" }, { status: 500 });
      }
      return HttpResponse.json([CREATED]);
    }),
  );
  const { user } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />,
  );

  await turnOver(user);
  const dialog = screen.getByRole("dialog", { name: "Card" });
  expect(
    await within(dialog).findByRole("status", { name: "Loading history" }),
  ).toBeInTheDocument();
  expect(await screen.findByText("Could not load the history.")).toBeInTheDocument();

  await user.click(screen.getByRole("button", { name: "Retry history" }));
  expect(await screen.findByText(/Created "Fix login" in "Todo"./)).toBeInTheDocument();
});

test("a blank name or a description over 10000 characters shows a field error and sends nothing", async () => {
  let posted = false;
  server.use(
    kanbanHandler(() => [CARD]),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/update_card`, () => {
      posted = true;
      return HttpResponse.json(2);
    }),
  );
  renderWithQuery(<CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />);

  const name = await screen.findByLabelText("Card name");
  const description = screen.getByLabelText("Description");
  fireEvent.change(description, { target: { value: "a".repeat(10001) } });
  fireEvent.focusOut(description);

  expect(screen.getByText("Use 10000 characters or fewer.")).toBeInTheDocument();
  expect(description).toHaveAttribute("aria-invalid", "true");

  fireEvent.change(description, { target: { value: "Fine" } });
  fireEvent.change(name, { target: { value: "   " } });
  fireEvent.focusOut(name);

  expect(screen.getByText("Enter a name.")).toBeInTheDocument();
  expect(posted).toBe(false);
});

test("a refresh while typing does not let the save overwrite the other change", async () => {
  let card = CARD;
  let updateBody: unknown;
  server.use(
    kanbanHandler(() => [card]),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/update_card`, async ({ request }) => {
      updateBody = await request.json();
      return HttpResponse.json(
        { code: "SB003", message: "Stale version", details: null, hint: null },
        { status: 400 },
      );
    }),
  );
  const { user, client } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />,
  );

  const name = await screen.findByLabelText("Card name");
  await user.clear(name);
  await user.type(name, "Mine");
  card = { ...card, description: "Changed somewhere else", version: 2 };
  await act(() => client.invalidateQueries());
  stopWriting();

  await waitFor(() => expect(updateBody).toMatchObject({ p_version: 1 }));
  expect(name).toHaveValue("Mine");
});

test("an untouched drawer follows a newer server version", async () => {
  let card = CARD;
  server.use(
    kanbanHandler(() => [card]),
    historyHandler(() => [CREATED]),
  );
  const { client } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />,
  );

  const name = await screen.findByLabelText("Card name");
  card = { ...card, card_name: "Server name", version: 2 };
  await act(() => client.invalidateQueries());

  await waitFor(() => expect(name).toHaveValue("Server name"));
});

test("a failed refresh keeps the typed text", async () => {
  server.use(
    kanbanHandler(() => [CARD]),
    historyHandler(() => [CREATED]),
  );
  const { user, client } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />,
  );

  const name = await screen.findByLabelText("Card name");
  await user.clear(name);
  await user.type(name, "Mine");
  server.use(
    http.get(`${REST_URL}/kanban`, () => HttpResponse.json({ message: "down" }, { status: 500 })),
  );
  await act(() => client.invalidateQueries());

  expect(await screen.findByText("Could not refresh this card.")).toBeInTheDocument();
  expect(screen.getByLabelText("Card name")).toHaveValue("Mine");
});

const SECOND_CARD: CardRow = { ...CARD, id: OTHER_CARD_ID, card_name: "Other", position: 2000 };

function renderWithMoves() {
  return renderWithQuery(
    <KanbanMovesProvider kanbanId={KANBAN_ID}>
      <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />
    </KanbanMovesProvider>,
  );
}

test("a move does not let a later save overwrite a change that was not seen", async () => {
  let card = CARD;
  let updateBody: unknown;
  server.use(
    kanbanHandler(() => [card, SECOND_CARD]),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/move_card`, () => {
      card = { ...card, version: 3 };
      return HttpResponse.json(3);
    }),
    http.post(`${REST_URL}/rpc/update_card`, async ({ request }) => {
      updateBody = await request.json();
      return HttpResponse.json(
        { code: "SB003", message: "Stale version", details: null, hint: null },
        { status: 400 },
      );
    }),
  );
  const { user, client } = renderWithMoves();

  const name = await screen.findByLabelText("Card name");
  await user.clear(name);
  await user.type(name, "Mine");
  card = { ...card, description: "Changed somewhere else", version: 2 };
  await act(() => client.invalidateQueries());

  // Turning the note over keeps the writing, and the stale save is refused.
  await turnOver(user);
  await waitFor(() => expect(updateBody).toMatchObject({ p_version: 1 }));
  updateBody = undefined;
  await user.selectOptions(screen.getByLabelText("Place after"), OTHER_CARD_ID);
  await user.click(screen.getByRole("button", { name: "Move card" }));
  await waitFor(() => expect(card.version).toBe(3));
  // The move must not make the typed text look current, so nothing saves by itself.
  await user.click(screen.getByRole("button", { name: "Turn back" }));
  await user.click(screen.getByRole("button", { name: "Keep my text" }));
  await waitFor(() => expect(updateBody).toBeDefined());
});

test("a refused move says why inside the drawer", async () => {
  server.use(
    kanbanHandler(() => [CARD, SECOND_CARD]),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/move_card`, () =>
      HttpResponse.json(
        { code: "SB003", message: "Stale version", details: null, hint: null },
        { status: 400 },
      ),
    ),
  );
  const { user } = renderWithMoves();

  await turnOver(user);
  await user.selectOptions(screen.getByLabelText("Place after"), OTHER_CARD_ID);
  await user.click(screen.getByRole("button", { name: "Move card" }));

  const dialog = screen.getByRole("dialog", { name: "Card" });
  expect(await within(dialog).findByRole("alert")).toHaveTextContent(
    '"Fix login" changed elsewhere, so it was not moved.',
  );
});

test("choosing another paper on the back saves the new type at once", async () => {
  const bodies: unknown[] = [];
  server.use(
    kanbanHandler(() => [CARD]),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/update_card`, async ({ request }) => {
      bodies.push(await request.json());
      return HttpResponse.json(bodies.length + 1);
    }),
  );
  const { user } = renderWithMoves();

  await turnOver(user);
  expect(screen.getByRole("radio", { name: "Task" })).toBeChecked();
  await user.click(screen.getByRole("radio", { name: "Bug" }));

  await waitFor(() => expect(bodies).toHaveLength(1));
  expect(bodies[0]).toMatchObject({ p_card_type: "bug", p_card_name: "Fix login" });
});

test("the front is only for writing, and the details are on the back", async () => {
  server.use(
    kanbanHandler(() => [CARD]),
    historyHandler(() => [CREATED]),
  );
  const { user } = renderWithMoves();

  await screen.findByLabelText("Card name");
  expect(screen.queryByRole("radio", { name: "Task" })).not.toBeInTheDocument();
  expect(screen.queryByRole("button", { name: "Delete" })).not.toBeInTheDocument();
  expect(screen.queryByLabelText("Place after")).not.toBeInTheDocument();

  await turnOver(user);
  expect(screen.queryByLabelText("Card name")).not.toBeInTheDocument();
  expect(screen.getByRole("button", { name: "Delete" })).toBeInTheDocument();
  expect(screen.getByLabelText("Place after")).toBeInTheDocument();

  await user.click(screen.getByRole("button", { name: "Turn back" }));
  expect(screen.getByLabelText("Card name")).toBeInTheDocument();
});

test("closing the note saves the writing once, then closes", async () => {
  const bodies: unknown[] = [];
  server.use(
    kanbanHandler(() => [CARD]),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/update_card`, async ({ request }) => {
      bodies.push(await request.json());
      await delay(50);
      return HttpResponse.json(2);
    }),
  );
  const onClose = vi.fn(() => expect(bodies).toHaveLength(1));
  const { user } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={onClose} />,
  );

  await user.type(await screen.findByLabelText("Description"), " today");
  await user.click(screen.getByRole("button", { name: "Close card" }));

  await waitFor(() => expect(onClose).toHaveBeenCalled());
  expect(bodies).toEqual([expect.objectContaining({ p_description: "Make it work today" })]);
});

test("a failed save keeps the note open and offers to close without saving", async () => {
  server.use(
    kanbanHandler(() => [CARD]),
    http.post(`${REST_URL}/rpc/update_card`, () =>
      HttpResponse.json({ message: "down" }, { status: 500 }),
    ),
  );
  const onClose = vi.fn();
  const { user } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={onClose} />,
  );

  await user.type(await screen.findByLabelText("Description"), " today");
  await user.click(screen.getByRole("button", { name: "Close card" }));

  expect(await screen.findByText("Could not save the card. Try again.")).toBeInTheDocument();
  expect(onClose).not.toHaveBeenCalled();
  expect(screen.getByLabelText("Description")).toHaveValue("Make it work today");

  await user.click(screen.getByRole("button", { name: "Close without saving" }));
  expect(onClose).toHaveBeenCalled();
});

test("writing is kept when the note goes away without a close, as on browser Back", async () => {
  const bodies: unknown[] = [];
  server.use(
    kanbanHandler(() => [CARD]),
    http.post(`${REST_URL}/rpc/update_card`, async ({ request }) => {
      bodies.push(await request.json());
      return HttpResponse.json(2);
    }),
  );
  const { user, unmount } = renderWithQuery(
    <CardDrawer kanbanId={KANBAN_ID} cardId={CARD_ID} onClose={() => {}} />,
  );

  await user.type(await screen.findByLabelText("Description"), " today");
  unmount();

  await waitFor(() =>
    expect(bodies).toEqual([expect.objectContaining({ p_description: "Make it work today" })]),
  );
});

test("a move cannot start until the writing is saved, then uses the new version", async () => {
  let card = CARD;
  let moveBody: unknown;
  server.use(
    kanbanHandler(() => [card, SECOND_CARD]),
    historyHandler(() => [CREATED]),
    http.post(`${REST_URL}/rpc/update_card`, async () => {
      await delay(100);
      card = { ...card, card_name: "Mine", version: 2 };
      return HttpResponse.json(2);
    }),
    http.post(`${REST_URL}/rpc/move_card`, async ({ request }) => {
      moveBody = await request.json();
      return HttpResponse.json(3);
    }),
  );
  const { user } = renderWithMoves();

  const name = await screen.findByLabelText("Card name");
  await user.clear(name);
  await user.type(name, "Mine");
  await turnOver(user);
  await user.selectOptions(screen.getByLabelText("Place after"), OTHER_CARD_ID);
  const move = screen.getByRole("button", { name: "Move card" });
  expect(move).toBeDisabled();

  await waitFor(() => expect(move).toBeEnabled());
  await user.click(move);
  await waitFor(() => expect(moveBody).toMatchObject({ p_version: 2 }));
});
