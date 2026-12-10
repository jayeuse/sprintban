import { screen, waitFor, within } from "@testing-library/react";
import { HttpResponse, http } from "msw";
import type { ReactNode } from "react";
import { beforeEach, expect, test, vi } from "vitest";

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
const OTHER_ID = "99999999-9999-4999-8999-999999999999";

type TagRow = { tag_id: string; tag_name: string; colour: string };

const URGENT: TagRow = { tag_id: "tag-urgent", tag_name: "Urgent", colour: "red" };
const WAITING: TagRow = { tag_id: "tag-waiting", tag_name: "Waiting", colour: "blue" };
const LATER: TagRow = { tag_id: "tag-later", tag_name: "Later", colour: "teal" };
const IDEA: TagRow = { tag_id: "tag-idea", tag_name: "Idea", colour: "violet" };

function card(id: string, name: string, position: number, tag_ids: string[] = []) {
  return {
    id,
    board_id: BOARD_ID,
    card_name: name,
    description: "",
    position,
    version: 1,
    tag_ids,
  };
}

beforeEach(() => {
  search.value = "";
});

function kanbanHandler(
  getTags: () => TagRow[],
  getCards = () => [card(CARD_ID, "Fix login", 1000, ["tag-urgent"])],
  capture?: (url: URL) => void,
) {
  return http.get(`${REST_URL}/kanban`, ({ request }) => {
    capture?.(new URL(request.url));
    return HttpResponse.json([
      {
        id: KANBAN_ID,
        kanban_name: "Product",
        card_tags: getTags(),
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

const history = http.get(`${REST_URL}/events`, () => HttpResponse.json([]));

function rpc(name: string, calls: unknown[], onCall?: () => void, body: string | null = null) {
  return http.post(`${REST_URL}/rpc/${name}`, async ({ request }) => {
    calls.push(await request.json());
    onCall?.();
    return HttpResponse.json(body);
  });
}

async function openBack(user: ReturnType<typeof renderWithQuery>["user"]) {
  const dialog = await screen.findByRole("dialog");
  await user.click(await within(dialog).findByRole("button", { name: "Turn over" }));
  return within(dialog).getByRole("group", { name: "Tags" });
}

test("a note shows its tags as tabs, and says them", async () => {
  let query: URL | undefined;
  server.use(
    kanbanHandler(
      () => [URGENT, WAITING],
      undefined,
      (url) => {
        query = url;
      },
    ),
  );
  renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const note = await screen.findByRole("button", { name: "Fix login" });
  const item = note.closest("li");
  expect(item?.querySelector(".tag-tab")).toHaveClass("tag-red");
  expect(item?.querySelector(".tag-tab")).toHaveTextContent("Urgent");
  expect(note).toHaveAccessibleDescription(/tags: Urgent/);
  expect(query?.searchParams.get("select")).toContain("tag_ids");
  expect(query?.searchParams.get("select")).toContain("card_tags(tag_id,tag_name,colour)");
  expect(query?.searchParams.get("card_tags.is_deleted")).toBe("eq.false");
});

test("a tag tool shows only the notes with that tag", async () => {
  server.use(
    kanbanHandler(
      () => [URGENT],
      () => [card(CARD_ID, "Fix login", 1000, ["tag-urgent"]), card(OTHER_ID, "Write docs", 2000)],
    ),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  await user.click(await screen.findByRole("button", { name: "Show only Urgent" }));

  expect(screen.getByRole("button", { name: "Fix login" })).toBeInTheDocument();
  expect(screen.queryByRole("button", { name: "Write docs" })).not.toBeInTheDocument();
});

test("a new tag is written on a pad", async () => {
  const calls: unknown[] = [];
  let tags: TagRow[] = [];
  server.use(
    kanbanHandler(() => tags),
    rpc("create_card_tag", calls, () => (tags = [URGENT]), URGENT.tag_id),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  await user.click(await screen.findByRole("button", { name: "Edit tags" }));
  const pads = screen.getByRole("list", { name: "Card tags" });
  await user.click(within(pads).getByRole("button", { name: "Add tag" }));
  const input = screen.getByLabelText("New tag name");
  expect(input).toHaveAttribute("maxlength", "12");
  await user.type(input, "Urgent{Enter}");

  expect(await within(pads).findByRole("button", { name: "Urgent" })).toHaveClass("tag-red");
  expect(calls).toEqual([{ p_kanban_id: KANBAN_ID, p_tag_name: "Urgent", p_colour: "red" }]);
});

test("removing a tag takes it off every card", async () => {
  const calls: unknown[] = [];
  let tags = [URGENT];
  server.use(
    kanbanHandler(() => tags),
    rpc("delete_card_tag", calls, () => (tags = [])),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  await user.click(await screen.findByRole("button", { name: "Edit tags" }));
  await user.click(
    within(screen.getByRole("list", { name: "Card tags" })).getByRole("button", {
      name: "Urgent",
    }),
  );
  await user.click(screen.getByRole("button", { name: "Remove tag" }));
  expect(screen.getByText("It comes off every card.")).toBeInTheDocument();
  await user.click(screen.getByRole("button", { name: "Remove it" }));

  await waitFor(() =>
    expect(screen.queryByRole("button", { name: "Urgent" })).not.toBeInTheDocument(),
  );
  expect(calls).toEqual([{ p_kanban_id: KANBAN_ID, p_tag_id: URGENT.tag_id }]);
});

test("tags are put on and taken off the back of the card", async () => {
  search.value = `card=${CARD_ID}`;
  const calls: unknown[] = [];
  let tagIds = ["tag-urgent"];
  server.use(
    history,
    kanbanHandler(
      () => [URGENT, WAITING],
      () => [card(CARD_ID, "Fix login", 1000, tagIds)],
    ),
    rpc("set_card_tag", calls, () => {
      tagIds = ["tag-urgent", "tag-waiting"];
    }),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const group = await openBack(user);
  expect(within(group).getByRole("checkbox", { name: "Urgent" })).toBeChecked();
  await user.click(within(group).getByRole("checkbox", { name: "Waiting" }));

  expect(within(group).getByRole("checkbox", { name: "Waiting" })).toBeChecked();
  await waitFor(() =>
    expect(calls).toEqual([{ p_card_id: CARD_ID, p_tag_id: WAITING.tag_id, p_on: true }]),
  );
});

test("a card with three tags takes no more", async () => {
  search.value = `card=${CARD_ID}`;
  server.use(
    history,
    kanbanHandler(
      () => [URGENT, WAITING, LATER, IDEA],
      () => [card(CARD_ID, "Fix login", 1000, ["tag-urgent", "tag-waiting", "tag-later"])],
    ),
  );
  const { user } = renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const group = await openBack(user);

  expect(within(group).getByRole("checkbox", { name: "Idea" })).toBeDisabled();
  expect(within(group).getByRole("checkbox", { name: "Urgent" })).toBeEnabled();
  expect(within(group).getByText("3 tags is the most.")).toBeInTheDocument();
});

test("the history says which tag came and went", () => {
  const event = (added: boolean) => ({
    id: CARD_ID,
    event_type: "edited",
    created_at: "2026-12-10T10:00:00+00:00",
    event_detail: { changes: {}, tag: { tag_id: "t", tag_name: "Urgent", added } },
  });
  expect(describeCardEvent(event(true))).toBe('Added the tag "Urgent".');
  expect(describeCardEvent(event(false))).toBe('Removed the tag "Urgent".');
});
