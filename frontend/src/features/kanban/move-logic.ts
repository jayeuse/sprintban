import type { Board, Card } from "./schema";

export type CardDropTarget =
  /** `after` counts only on another board: the card was released below the hovered card. */
  { kind: "card"; id: string; after?: boolean } | { kind: "column"; boardId: string };

export type MovePlacement = { boardId: string; afterId: string | null };

export type DragKind = "card" | "board";
export type DragName = { kind: DragKind; name: string };

export function findCard(boards: Board[], cardId: string): Card | null {
  for (const board of boards) {
    const card = board.cards.find((item) => item.id === cardId);
    if (card) return card;
  }
  return null;
}

function findCardBoard(boards: Board[], cardId: string): Board | null {
  return boards.find((board) => board.cards.some((card) => card.id === cardId)) ?? null;
}

function previousCardId(cards: Card[], cardId: string): string | null {
  const index = cards.findIndex((card) => card.id === cardId);
  return index > 0 ? (cards[index - 1]?.id ?? null) : null;
}

export function isSameCardPlacement(
  boards: Board[],
  cardId: string,
  boardId: string,
  afterId: string | null,
): boolean {
  const card = findCard(boards, cardId);
  if (!card) return true;
  if (card.board_id !== boardId) return false;
  const board = boards.find((item) => item.id === boardId);
  if (!board) return true;
  return previousCardId(board.cards, cardId) === afterId;
}

export function isSameBoardPlacement(
  boards: Board[],
  boardId: string,
  afterId: string | null,
): boolean {
  const index = boards.findIndex((board) => board.id === boardId);
  if (index < 0) return true;
  const previous = index > 0 ? (boards[index - 1]?.id ?? null) : null;
  return previous === afterId;
}

/**
 * The server takes an `after_id`. This works out which card stays before the
 * moved card, using the same slot the sortable list shows under the pointer.
 */
export function planCardDrop(
  boards: Board[],
  cardId: string,
  target: CardDropTarget,
): MovePlacement | null {
  const source = findCardBoard(boards, cardId);
  if (!source) return null;

  let targetBoard: Board | undefined;
  let afterId: string | null = null;

  if (target.kind === "column") {
    targetBoard = boards.find((board) => board.id === target.boardId);
    if (!targetBoard) return null;
    const remaining = targetBoard.cards.filter((card) => card.id !== cardId);
    afterId = remaining[remaining.length - 1]?.id ?? null;
  } else {
    if (target.id === cardId) return null;
    targetBoard = boards.find((board) => board.cards.some((card) => card.id === target.id));
    if (!targetBoard) return null;

    const overIndex = targetBoard.cards.findIndex((card) => card.id === target.id);
    const remaining = targetBoard.cards.filter((card) => card.id !== cardId);
    // arrayMove keeps the hovered card's slot, so the moved card lands after it
    // when it comes from above, and before it when it comes from below.
    const below = target.after === true && targetBoard.id !== source.id ? 1 : 0;
    const insertIndex = Math.min(Math.max(overIndex, 0) + below, remaining.length);
    afterId = insertIndex === 0 ? null : (remaining[insertIndex - 1]?.id ?? null);
  }

  const placement = { boardId: targetBoard.id, afterId };
  return isSameCardPlacement(boards, cardId, placement.boardId, placement.afterId)
    ? null
    : placement;
}

export function applyCardMove(boards: Board[], cardId: string, placement: MovePlacement): Board[] {
  const source = findCardBoard(boards, cardId);
  const target = boards.find((board) => board.id === placement.boardId);
  if (
    !source ||
    !target ||
    isSameCardPlacement(boards, cardId, placement.boardId, placement.afterId)
  ) {
    return boards;
  }

  const card = source.cards.find((item) => item.id === cardId);
  if (!card) return boards;

  const targetCards = target.cards.filter((item) => item.id !== cardId);
  const insertIndex =
    placement.afterId === null
      ? 0
      : targetCards.findIndex((item) => item.id === placement.afterId) + 1;
  if (placement.afterId !== null && insertIndex === 0) return boards;

  // A new column starts its own tally. A reorder keeps the old one.
  const moved: Card = {
    ...card,
    board_id: target.id,
    ...(source.id === target.id ? {} : { entered_at: new Date().toISOString() }),
  };
  const nextTarget = [
    ...targetCards.slice(0, insertIndex),
    moved,
    ...targetCards.slice(insertIndex),
  ];

  return boards.map((board) => {
    if (board.id === target.id) return { ...board, cards: nextTarget };
    if (board.id === source.id) {
      return { ...board, cards: board.cards.filter((item) => item.id !== cardId) };
    }
    return board;
  });
}

export function planBoardDrop(
  boards: Board[],
  boardId: string,
  overId: string,
): { afterId: string | null } | null {
  const from = boards.findIndex((board) => board.id === boardId);
  const to = boards.findIndex((board) => board.id === overId);
  if (from < 0 || to < 0 || from === to) return null;

  const remaining = boards.filter((board) => board.id !== boardId);
  const insertIndex = Math.min(to, remaining.length);
  const afterId = insertIndex === 0 ? null : (remaining[insertIndex - 1]?.id ?? null);

  return isSameBoardPlacement(boards, boardId, afterId) ? null : { afterId };
}

export function boardMovePlacement(
  boards: Board[],
  boardId: string,
  direction: "left" | "right",
): { afterId: string | null } | null {
  const index = boards.findIndex((board) => board.id === boardId);
  if (index < 0) return null;

  if (direction === "left") {
    if (index === 0) return null;
    return { afterId: index === 1 ? null : (boards[index - 2]?.id ?? null) };
  }

  if (index >= boards.length - 1) return null;
  return { afterId: boards[index + 1]?.id ?? null };
}

export function applyBoardMove(boards: Board[], boardId: string, afterId: string | null): Board[] {
  const board = boards.find((item) => item.id === boardId);
  if (!board || isSameBoardPlacement(boards, boardId, afterId)) return boards;

  const remaining = boards.filter((item) => item.id !== boardId);
  const insertIndex = afterId === null ? 0 : remaining.findIndex((item) => item.id === afterId) + 1;
  if (afterId !== null && insertIndex === 0) return boards;

  return [...remaining.slice(0, insertIndex), board, ...remaining.slice(insertIndex)];
}

export function dragAnnouncement(
  phase: "start" | "over" | "end" | "cancel",
  active: DragName,
  over: DragName | null,
): string {
  const dropped = `Dropped ${active.kind} "${active.name}"`;

  switch (phase) {
    case "start":
      return `Picked up ${active.kind} "${active.name}".`;
    case "over":
      return over ? `Over ${over.kind} "${over.name}".` : "Not over a drop target.";
    case "end":
      return over ? `${dropped} over ${over.kind} "${over.name}".` : `${dropped}.`;
    case "cancel":
      return `Dragging ${active.kind} "${active.name}" was cancelled.`;
  }
}
