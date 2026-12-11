import { screen, waitFor, within } from "@testing-library/react";
import { HttpResponse, http } from "msw";
import type { ReactNode } from "react";
import { beforeEach, expect, test, vi } from "vitest";
import { z } from "zod";

import { renderWithQuery } from "@/test/render";
import { server } from "@/test/server";
import { REST_URL } from "@/test/supabase";

import { describeCardEvent } from "../events";
import { KanbanBoard } from "./kanban-board";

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
const BOARD_ID = "55555555-5555-4555-8555-555555555555";
const CARD_ID = "88888888-8888-4888-8888-888888888888";

type TypeRow = { type_key: string; type_name: string; paper: string };

const TASK: TypeRow = { type_key: "task", type_name: "Task", paper: "yellow" };
const RESEARCH: TypeRow = { type_key: "research", type_name: "Research", paper: "orange" };

const CARD = {
  id: CARD_ID,
  board_id: BOARD_ID,
  card_name: "Read the report",
  description: "",
  position: 1000,
  version: 1,
  card_type: "research",
};

const updateSchema = z.object({ p_type_name: z.string(), p_paper: z.string() });

beforeEach(() => {
  search.value = "";
});

function kanbanHandler(getTypes: () => TypeRow[], capture?: (url: URL) => void) {
  return http.get(`${REST_URL}/kanban`, ({ request }) => {
    capture?.(new URL(request.url));
    return HttpResponse.json([
      {
        id: KANBAN_ID,
        kanban_name: "Product",
        card_types: getTypes(),
        boards: [
          {
            id: BOARD_ID,
            board_name: "Todo",
            position: 1000,
            is_done_column: false,
            cards: [CARD],
          },
        ],
      },
    ]);
  });
}

/** Records the call and answers with `body`. */
function rpc(name: string, calls: unknown[], body: string | null = null, onCall?: () => void) {
  return http.post(`${REST_URL}/rpc/${name}`, async ({ request }) => {
    calls.push(await request.json());
    onCall?.();
    return HttpResponse.json(body);
  });
}

async function openEditor(user: ReturnType<typeof renderWithQuery>["user"]) {
  await user.click(await screen.findByRole("button", { name: "Edit types" }));
  return screen.getByRole("list", { name: "Card types" });
}

test("a note takes the paper and name of its kanban's type", async () => {
  let query: URL | undefined;
  server.use(
    kanbanHandler(
      () => [TASK, RESEARCH],
      (url) => {
        query = url;
      },
    ),
  );
  renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const note = await screen.findByRole("button", { name: "Read the report" });
  expect(note).toHaveClass("paper-orange");
  expect(note).toHaveTextContent("Research");
  expect(screen.getByRole("button", { name: "Show only Research" })).toBeInTheDocument();
  expect(screen.queryByRole("button", { name: "Show only Bug" })).not.toBeInTheDocument();
  expect(query?.searchParams.get("select")).toContain("card_types(type_key,type_name,paper)");
  expect(query?.searchParams.get("card_types.is_deleted")).toBe("eq.false");
  expect(query?.searchParams.get("card_types.order")).toBe("position.asc");
});

test("a new type is written on a pad and takes the first unused paper", async () => {
  const calls: unknown[] = [];
  let types = [TASK, RESEARCH];
  server.use(
    kanbanHandler(() => types),
    rpc("create_card_type", calls, "new-key", () => {
      types = [...types, { type_key: "new-key", type_name: "Idea", paper: "pink" }];
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  await user.click(within(pads).getByRole("button", { name: "Add type" }));
  await user.type(screen.getByLabelText("New type name"), "  Idea {Enter}");

  expect(await within(pads).findByRole("button", { name: "Idea" })).toHaveClass("paper-pink");
  expect(calls).toEqual([{ p_kanban_id: KANBAN_ID, p_type_name: "Idea", p_paper: "pink" }]);
});

test("a type is renamed and recoloured on its pad", async () => {
  const calls: unknown[] = [];
  let types = [TASK, RESEARCH];
  server.use(
    kanbanHandler(() => types),
    rpc("update_card_type", calls, null, () => {
      const last = updateSchema.parse(calls.at(-1));
      types = [TASK, { type_key: "research", type_name: last.p_type_name, paper: last.p_paper }];
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  await user.click(within(pads).getByRole("button", { name: "Research" }));
  const name = screen.getByLabelText("Type name");
  await user.clear(name);
  await user.type(name, "Study{Enter}");
  expect(await within(pads).findByRole("button", { name: "Study" })).toBeInTheDocument();

  await user.click(screen.getByRole("radio", { name: "Mint" }));
  await waitFor(() =>
    expect(within(pads).getByRole("button", { name: "Study" })).toHaveClass("paper-mint"),
  );
  expect(calls).toEqual([
    { p_kanban_id: KANBAN_ID, p_type_key: "research", p_type_name: "Study", p_paper: "orange" },
    { p_kanban_id: KANBAN_ID, p_type_key: "research", p_type_name: "Study", p_paper: "mint" },
  ]);
});

test("a chosen paper shows at once, and goes back when it cannot be saved", async () => {
  let answer: () => void = () => {};
  const held = new Promise<void>((done) => {
    answer = done;
  });
  server.use(
    kanbanHandler(() => [TASK, RESEARCH]),
    http.post(`${REST_URL}/rpc/update_card_type`, async () => {
      await held;
      return HttpResponse.json({ code: "XX000", message: "no" }, { status: 400 });
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  await user.click(within(pads).getByRole("button", { name: "Research" }));
  await user.click(screen.getByRole("radio", { name: "Mint" }));
  expect(screen.getByRole("radio", { name: "Mint" })).toBeChecked();
  expect(within(pads).getByRole("button", { name: "Research" })).toHaveClass("paper-mint");

  answer();
  expect(await screen.findByRole("alert")).toHaveTextContent("Could not save the type. Try again.");
  expect(screen.getByRole("radio", { name: "Orange" })).toBeChecked();
});

test("a refused name stays written on the pad when Done is pressed", async () => {
  const calls: unknown[] = [];
  let types = [TASK, RESEARCH];
  server.use(
    kanbanHandler(() => types),
    http.post(`${REST_URL}/rpc/update_card_type`, async ({ request }) => {
      const body: unknown = await request.json();
      calls.push(body);
      const sent = updateSchema.parse(body);
      if (sent.p_type_name === "Task") {
        return HttpResponse.json({ code: "SB005", message: "duplicate" }, { status: 400 });
      }
      types = [TASK, { type_key: "research", type_name: sent.p_type_name, paper: sent.p_paper }];
      return HttpResponse.json(null);
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  await user.click(within(pads).getByRole("button", { name: "Research" }));
  const name = screen.getByLabelText("Type name");
  await user.clear(name);
  await user.type(name, "Task");
  await user.click(screen.getByRole("button", { name: "Done" }));

  expect(await screen.findByRole("alert")).toHaveTextContent("That name is already used.");
  expect(screen.getByRole("list", { name: "Card types" })).toBeInTheDocument();
  expect(screen.getByLabelText("Type name")).toHaveValue("Task");

  await user.clear(screen.getByLabelText("Type name"));
  await user.type(screen.getByLabelText("Type name"), "Study");
  await user.click(screen.getByRole("button", { name: "Done" }));

  await waitFor(() =>
    expect(screen.queryByRole("list", { name: "Card types" })).not.toBeInTheDocument(),
  );
  expect(screen.getByRole("button", { name: "Edit types" })).toHaveFocus();
  expect(calls).toEqual([
    { p_kanban_id: KANBAN_ID, p_type_key: "research", p_type_name: "Task", p_paper: "orange" },
    { p_kanban_id: KANBAN_ID, p_type_key: "research", p_type_name: "Study", p_paper: "orange" },
  ]);
});

test("a refused new name stays written on the new pad when Done is pressed", async () => {
  server.use(
    kanbanHandler(() => [TASK, RESEARCH]),
    http.post(`${REST_URL}/rpc/create_card_type`, () =>
      HttpResponse.json({ code: "SB005", message: "duplicate" }, { status: 400 }),
    ),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  await user.click(within(pads).getByRole("button", { name: "Add type" }));
  await user.type(screen.getByLabelText("New type name"), "Task");
  await user.click(screen.getByRole("button", { name: "Done" }));

  expect(await screen.findByRole("alert")).toHaveTextContent("That name is already used.");
  expect(screen.getByRole("list", { name: "Card types" })).toBeInTheDocument();
  expect(screen.getByLabelText("New type name")).toHaveValue("Task");
});

test("Done acts on release, so a press can be taken back", async () => {
  server.use(kanbanHandler(() => [TASK, RESEARCH]));
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  const done = screen.getByRole("button", { name: "Done" });
  await user.pointer({ keys: "[MouseLeft>]", target: done });
  await user.pointer({ keys: "[/MouseLeft]", target: pads });

  expect(screen.getByRole("list", { name: "Card types" })).toBeInTheDocument();
});

test("removing a type asks first, and Task cannot be removed", async () => {
  const calls: unknown[] = [];
  let types = [TASK, RESEARCH];
  server.use(
    kanbanHandler(() => types),
    rpc("delete_card_type", calls, null, () => {
      types = [TASK];
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  await user.click(within(pads).getByRole("button", { name: "Task" }));
  expect(screen.queryByRole("button", { name: "Remove type" })).not.toBeInTheDocument();

  await user.click(within(pads).getByRole("button", { name: "Research" }));
  await user.click(screen.getByRole("button", { name: "Remove type" }));
  expect(screen.getByText(/its cards become Task/i)).toBeInTheDocument();
  expect(calls).toEqual([]);
  await user.click(screen.getByRole("button", { name: "Remove it" }));

  await waitFor(() =>
    expect(within(pads).queryByRole("button", { name: "Research" })).not.toBeInTheDocument(),
  );
  expect(calls).toEqual([{ p_kanban_id: KANBAN_ID, p_type_key: "research" }]);
});

test("says when a type name is already used", async () => {
  server.use(
    kanbanHandler(() => [TASK, RESEARCH]),
    http.post(`${REST_URL}/rpc/create_card_type`, () =>
      HttpResponse.json({ code: "SB005", message: "duplicate" }, { status: 400 }),
    ),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  await user.click(within(pads).getByRole("button", { name: "Add type" }));
  await user.type(screen.getByLabelText("New type name"), "Task{Enter}");

  expect(await screen.findByRole("alert")).toHaveTextContent("That name is already used.");
});

test("a kanban with eight types has no place for a ninth", async () => {
  const types = [
    TASK,
    ...Array.from({ length: 7 }, (_, index) => ({
      type_key: `type-${index}`,
      type_name: `Type ${index}`,
      paper: "blue",
    })),
  ];
  server.use(kanbanHandler(() => types));
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const pads = await openEditor(user);
  expect(within(pads).queryByRole("button", { name: "Add type" })).not.toBeInTheDocument();
});

test("Done puts the markers back", async () => {
  server.use(kanbanHandler(() => [TASK, RESEARCH]));
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  await openEditor(user);
  await user.click(screen.getByRole("button", { name: "Done" }));

  expect(screen.queryByRole("list", { name: "Card types" })).not.toBeInTheDocument();
  expect(screen.getByRole("button", { name: "Edit types" })).toHaveFocus();
});

test("the history names a changed type", () => {
  const event = {
    id: CARD_ID,
    event_type: "edited",
    created_at: "2026-12-10T10:00:00+00:00",
    event_detail: {
      changes: {
        card_type: { from: "task", to: "k-1", from_name: "Task", to_name: "Research" },
      },
    },
  };
  expect(describeCardEvent(event)).toBe("Changed the type from Task to Research.");
});
