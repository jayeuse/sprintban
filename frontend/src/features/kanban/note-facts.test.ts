import { expect, test } from "vitest";

import { daysSince, noteTilt } from "./note-facts";
import { cardSchema } from "./schema";

const CARD = {
  id: "88888888-8888-4888-8888-888888888888",
  board_id: "55555555-5555-4555-8555-555555555555",
  card_name: "Card",
  description: "",
  position: 1000,
  version: 1,
};

const MOVE = (from: string, to: string, created_at: string) => ({
  event_type: "moved",
  event_detail: { from_board_id: from, to_board_id: to },
  created_at,
});

test("counts calendar days in the column", () => {
  const now = new Date(2026, 11, 10, 9, 0);
  expect(daysSince(new Date(2026, 11, 10, 1, 0).toISOString(), now)).toBe(0);
  expect(daysSince(new Date(2026, 11, 9, 23, 0).toISOString(), now)).toBe(1);
  expect(daysSince(new Date(2026, 11, 4, 12, 0).toISOString(), now)).toBe(6);
  expect(daysSince(null, now)).toBeNull();
});

test("keeps the same small tilt for the same card", () => {
  expect(noteTilt(CARD.id)).toBe(noteTilt(CARD.id));
  expect(Math.abs(noteTilt(CARD.id))).toBeLessThanOrEqual(2.5);
});

test("a card without a type is a task", () => {
  expect(cardSchema.parse(CARD).card_type).toBe("task");
});

test("dates the column from the last move between boards, not a reorder", () => {
  const card = cardSchema.parse({
    ...CARD,
    events: [
      { event_type: "created", event_detail: {}, created_at: "2026-12-01T00:00:00+00:00" },
      MOVE("a", "b", "2026-12-03T00:00:00+00:00"),
      MOVE("b", "b", "2026-12-08T00:00:00+00:00"),
    ],
  });
  expect(card.entered_at).toBe("2026-12-03T00:00:00+00:00");
});
