import { expect, test } from "vitest";

import {
  applyBoardMove,
  applyCardMove,
  boardMovePlacement,
  dragAnnouncement,
  isSameCardPlacement,
  planBoardDrop,
  planCardDrop,
  type CardDropTarget,
} from "./move-logic";
import type { Board, Card } from "./schema";

function card(id: string, name: string, version = 1): Card {
  return {
    id,
    board_id: "unused",
    card_name: name,
    description: "",
    position: 1000,
    version,
    card_type: "task",
    tag_ids: [],
    worker_ids: [],
    entered_at: null,
  };
}

function board(id: string, name: string, cards: Card[] = []): Board {
  return {
    id,
    board_name: name,
    position: 1000,
    is_done_column: false,
    cards: cards.map((item, index) => ({
      ...item,
      board_id: id,
      position: (index + 1) * 1000,
    })),
  };
}

const A = card("a", "Alpha");
const B = card("b", "Bravo");
const C = card("c", "Charlie");
const D = card("d", "Delta");

const ONE = board("board-1", "Todo", [A, B, C, D]);
const TWO = board("board-2", "Doing", []);
const THREE = board("board-3", "Done", []);

function cardTarget(id: string): CardDropTarget {
  return { kind: "card", id };
}

test("drops a card after the card it lands on when moving down", () => {
  expect(planCardDrop([ONE], "a", cardTarget("c"))).toEqual({
    boardId: "board-1",
    afterId: "c",
  });
});

test("drops a card before the card it lands on when moving up", () => {
  expect(planCardDrop([ONE], "d", cardTarget("b"))).toEqual({
    boardId: "board-1",
    afterId: "a",
  });
  expect(planCardDrop([ONE], "c", cardTarget("a"))).toEqual({
    boardId: "board-1",
    afterId: null,
  });
});

test("moves a card before the hovered card of another board", () => {
  const e = card("e", "Echo");
  const f = card("f", "Foxtrot");
  const target = board("board-2", "Doing", [e, f]);
  expect(planCardDrop([ONE, target], "a", cardTarget("f"))).toEqual({
    boardId: "board-2",
    afterId: "e",
  });
  expect(planCardDrop([ONE, target], "a", cardTarget("e"))).toEqual({
    boardId: "board-2",
    afterId: null,
  });
});

test("appends a card dropped on a column body, including an empty column", () => {
  expect(planCardDrop([ONE, TWO], "a", { kind: "column", boardId: "board-2" })).toEqual({
    boardId: "board-2",
    afterId: null,
  });
  expect(planCardDrop([ONE, TWO], "b", { kind: "column", boardId: "board-2" })).toEqual({
    boardId: "board-2",
    afterId: null,
  });
  expect(planCardDrop([ONE], "b", { kind: "column", boardId: "board-1" })).toEqual({
    boardId: "board-1",
    afterId: "d",
  });
});

test("a drop that changes nothing has no placement and sends nothing", () => {
  expect(planCardDrop([ONE], "a", cardTarget("a"))).toBeNull();
  expect(planCardDrop([ONE], "d", { kind: "column", boardId: "board-1" })).toBeNull();
  expect(planCardDrop([ONE], "a", { kind: "column", boardId: "board-1" })).toEqual({
    boardId: "board-1",
    afterId: "d",
  });
  expect(isSameCardPlacement([ONE], "b", "board-1", "a")).toBe(true);
  expect(isSameCardPlacement([ONE], "b", "board-1", "b")).toBe(false);
  expect(isSameCardPlacement([ONE], "b", "board-2", null)).toBe(false);
});

test("applies a card move to a new board without changing the input", () => {
  const boards = [ONE, TWO];
  const moved = applyCardMove(boards, "a", { boardId: "board-2", afterId: null });

  expect(moved[0]?.cards.map((item) => item.id)).toEqual(["b", "c", "d"]);
  expect(moved[1]?.cards.map((item) => item.id)).toEqual(["a"]);
  expect(moved[1]?.cards[0]?.board_id).toBe("board-2");
  expect(boards[0]?.cards.map((item) => item.id)).toEqual(["a", "b", "c", "d"]);
});

test("applies a card move after a named card", () => {
  const moved = applyCardMove([ONE], "d", { boardId: "board-1", afterId: "b" });
  expect(moved[0]?.cards.map((item) => item.id)).toEqual(["a", "b", "d", "c"]);
});

test("reorders boards like the dragged slot", () => {
  expect(planBoardDrop([ONE, TWO, THREE], "board-1", "board-3")).toEqual({ afterId: "board-3" });
  expect(planBoardDrop([ONE, TWO, THREE], "board-3", "board-1")).toEqual({ afterId: null });
  expect(planBoardDrop([ONE, TWO, THREE], "board-2", "board-1")).toEqual({ afterId: null });
  expect(planBoardDrop([ONE, TWO, THREE], "board-2", "board-2")).toBeNull();
});

test("move left and right send the board that stays before the moved board", () => {
  const boards = [ONE, TWO, THREE];
  expect(boardMovePlacement(boards, "board-1", "left")).toBeNull();
  expect(boardMovePlacement(boards, "board-3", "right")).toBeNull();
  expect(boardMovePlacement(boards, "board-2", "left")).toEqual({ afterId: null });
  expect(boardMovePlacement(boards, "board-2", "right")).toEqual({ afterId: "board-3" });
  expect(boardMovePlacement(boards, "board-3", "left")).toEqual({ afterId: "board-1" });
});

test("applies a board move and keeps the board order", () => {
  const moved = applyBoardMove([ONE, TWO, THREE], "board-3", null);
  expect(moved.map((item) => item.id)).toEqual(["board-3", "board-1", "board-2"]);

  const later = applyBoardMove([ONE, TWO, THREE], "board-1", "board-3");
  expect(later.map((item) => item.id)).toEqual(["board-2", "board-3", "board-1"]);
});

test("announcements name the card or board, never its id", () => {
  const active = { kind: "card" as const, name: "Fix login" };
  const over = { kind: "board" as const, name: "Doing" };

  expect(dragAnnouncement("start", active, null)).toBe('Picked up card "Fix login".');
  expect(dragAnnouncement("over", active, over)).toBe('Over board "Doing".');
  expect(dragAnnouncement("end", active, over)).toBe(
    'Dropped card "Fix login" over board "Doing".',
  );
  expect(dragAnnouncement("cancel", active, over)).toBe('Dragging card "Fix login" was cancelled.');
});

test("moves a card after the hovered card of another board when released below it", () => {
  const e = card("e", "Echo");
  const f = card("f", "Foxtrot");
  const target = board("board-2", "Doing", [e, f]);
  expect(planCardDrop([ONE, target], "a", { kind: "card", id: "f", after: true })).toEqual({
    boardId: "board-2",
    afterId: "f",
  });
  expect(planCardDrop([ONE, target], "a", { kind: "card", id: "e", after: true })).toEqual({
    boardId: "board-2",
    afterId: "e",
  });
});
