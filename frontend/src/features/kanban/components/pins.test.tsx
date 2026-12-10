import { screen, within } from "@testing-library/react";
import { HttpResponse, http } from "msw";
import type { ReactNode } from "react";
import { afterEach, expect, test, vi } from "vitest";

import { renderWithQuery } from "@/test/render";
import { server } from "@/test/server";
import { REST_URL } from "@/test/supabase";

import { KanbanBoard } from "./kanban-board";
import { YourName } from "./your-name";

vi.mock("next/link", () => ({
  default: ({ href, children }: { href: string; children: ReactNode }) => (
    <a href={href}>{children}</a>
  ),
}));

vi.mock("next/navigation", () => ({
  useSearchParams: () => new URLSearchParams(""),
}));

const KANBAN_ID = "44444444-4444-4444-8444-444444444444";
const BOARD_ID = "55555555-5555-4555-8555-555555555555";
const CARD_ID = "88888888-8888-4888-8888-888888888888";
const OTHER_ID = "99999999-9999-4999-8999-999999999999";
const ME = "11111111-1111-4111-8111-111111111111";
const MARA = "22222222-2222-4222-8222-222222222222";
const NOBODY = "33333333-3333-4333-8333-333333333333";

function card(id: string, name: string, position: number, workers: string[]) {
  return {
    id,
    board_id: BOARD_ID,
    card_name: name,
    description: "",
    position,
    version: 1,
    workers: workers.map((performed_by) => ({ performed_by })),
  };
}

function kanbanHandler(cards: ReturnType<typeof card>[], capture?: (url: URL) => void) {
  return http.get(`${REST_URL}/kanban`, ({ request }) => {
    capture?.(new URL(request.url));
    return HttpResponse.json([
      {
        id: KANBAN_ID,
        kanban_name: "Product",
        boards: [
          { id: BOARD_ID, board_name: "Todo", position: 1000, is_done_column: false, cards },
        ],
      },
    ]);
  });
}

function peopleHandler(
  rows: () => { id: string; first_name: string; last_name: string }[],
  onRequest?: () => void,
) {
  return http.get(`${REST_URL}/profiles`, () => {
    onRequest?.();
    return HttpResponse.json(rows());
  });
}

const PEOPLE = [
  { id: ME, first_name: "Jay", last_name: "Eruelo" },
  { id: MARA, first_name: "Mara", last_name: "" },
  { id: NOBODY, first_name: "", last_name: "" },
];

/** Signed in, as the app is: the session lives in a cookie. */
function signIn() {
  const session = {
    access_token: "token",
    refresh_token: "refresh",
    token_type: "bearer",
    expires_in: 3600,
    expires_at: Math.floor(Date.now() / 1000) + 3600,
    user: { id: ME, aud: "authenticated", role: "authenticated" },
  };
  document.cookie = `sb-test-auth-token=base64-${btoa(JSON.stringify(session))}; path=/`;
}

function noteOf(button: HTMLElement): HTMLElement {
  const item = button.closest("li");
  if (!item) throw new Error("The note is not in a list.");
  return item;
}

afterEach(() => {
  document.cookie = "sb-test-auth-token=; max-age=0; path=/";
});

test("while one person works in a kanban, no note has a pin", async () => {
  let asked = false;
  let query: URL | undefined;
  server.use(
    kanbanHandler([card(CARD_ID, "Fix login", 1000, [ME, ME])], (url) => (query = url)),
    peopleHandler(
      () => PEOPLE,
      () => (asked = true),
    ),
  );
  renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const note = await screen.findByRole("button", { name: "Fix login" });

  expect(note.closest("li")?.querySelector(".pin")).toBeNull();
  expect(asked).toBe(false);
  expect(query?.searchParams.get("select")).toContain("workers:events(performed_by)");
});

test("with two people, each note carries the initials of those who worked on it", async () => {
  server.use(
    kanbanHandler([
      card(CARD_ID, "Fix login", 1000, [ME, MARA, ME]),
      card(OTHER_ID, "Write docs", 2000, [NOBODY]),
    ]),
    peopleHandler(() => PEOPLE),
  );
  renderWithQuery(<KanbanBoard kanbanId={KANBAN_ID} />);

  const first = noteOf(await screen.findByRole("button", { name: "Fix login" }));
  expect(await within(first).findByText("JE")).toBeInTheDocument();
  expect(within(first).getByText("MA")).toBeInTheDocument();
  expect(screen.getByRole("button", { name: "Fix login" })).toHaveAccessibleDescription(
    /worked on by Jay Eruelo and Mara/,
  );
  const second = screen.getByRole("button", { name: "Write docs" }).closest("li");
  expect(second?.querySelector(".pin")).toHaveTextContent("?");
});

test("you write your name once, and it is saved on your profile", async () => {
  signIn();
  let patched: unknown;
  let mine = { id: ME, first_name: "", last_name: "" };
  server.use(
    peopleHandler(() => [mine]),
    http.patch(`${REST_URL}/profiles`, async ({ request }) => {
      patched = await request.json();
      mine = { id: ME, first_name: "Jay", last_name: "Ar Eruelo" };
      return HttpResponse.json([{ id: ME }]);
    }),
  );
  const { user } = renderWithQuery(<YourName />);

  await user.click(await screen.findByRole("button", { name: "Write your name" }));
  await user.type(screen.getByLabelText("Your name"), "  Jay Ar Eruelo {Enter}");

  expect(
    await screen.findByRole("button", { name: "Your name: Jay Ar Eruelo" }),
  ).toBeInTheDocument();
  expect(patched).toEqual({ first_name: "Jay", last_name: "Ar Eruelo" });
});
