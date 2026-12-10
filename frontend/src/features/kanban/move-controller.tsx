"use client";

import { useQueryClient } from "@tanstack/react-query";
import { createContext, useContext, useRef, useState, type ReactNode } from "react";

import { KanbanApiError, moveBoard as moveBoardRequest, moveCard as moveCardRequest } from "./api";
import { applyBoardMove, applyCardMove, findCard, isSameCardPlacement } from "./move-logic";
import { cardKeys, kanbanDetailQuery, kanbanKeys } from "./queries";
import type { KanbanDetail } from "./schema";

export type CardMoveResult = { version: number; boardId: string };

export type KanbanMoves = {
  notice: string | null;
  pendingCardIds: ReadonlySet<string>;
  pendingBoardIds: ReadonlySet<string>;
  moveCard: (
    cardId: string,
    boardId: string,
    afterId: string | null,
  ) => Promise<CardMoveResult | null>;
  moveBoard: (boardId: string, afterId: string | null) => Promise<boolean>;
};

function cardFailure(error: unknown, name: string): string {
  if (error instanceof KanbanApiError && error.code === "SB003") {
    return `"${name}" changed elsewhere, so it was not moved.`;
  }
  if (error instanceof KanbanApiError && error.code === "SB001") {
    return `"${name}" is no longer there.`;
  }
  return `Could not move "${name}". Try again.`;
}

function boardFailure(error: unknown, name: string): string {
  if (error instanceof KanbanApiError && error.code === "SB001") {
    return `"${name}" is no longer there.`;
  }
  return `Could not move "${name}". Try again.`;
}

export function useKanbanMoves(kanbanId: string): KanbanMoves {
  const queryClient = useQueryClient();
  const detailKey = kanbanDetailQuery(kanbanId).queryKey;
  const [notice, setNotice] = useState<string | null>(null);
  const [pendingCardIds, setPendingCardIds] = useState<ReadonlySet<string>>(new Set());
  const [pendingBoardIds, setPendingBoardIds] = useState<ReadonlySet<string>>(new Set());
  const cardRequests = useRef(new Set<string>());
  const boardRequests = useRef(new Set<string>());
  const pendingCount = useRef(0);
  const historyIds = useRef(new Set<string>());

  function markCard(cardId: string, pending: boolean) {
    setPendingCardIds((current) => {
      const next = new Set(current);
      if (pending) next.add(cardId);
      else next.delete(cardId);
      return next;
    });
  }

  function markBoard(boardId: string, pending: boolean) {
    setPendingBoardIds((current) => {
      const next = new Set(current);
      if (pending) next.add(boardId);
      else next.delete(boardId);
      return next;
    });
  }

  function readDetail(): KanbanDetail | null {
    return queryClient.getQueryData<KanbanDetail | null>(detailKey) ?? null;
  }

  async function moveCard(
    cardId: string,
    boardId: string,
    afterId: string | null,
  ): Promise<CardMoveResult | null> {
    if (cardRequests.current.has(cardId)) return null;

    const detail = readDetail();
    if (!detail) return null;
    const card = findCard(detail.boards, cardId);
    if (!card || isSameCardPlacement(detail.boards, cardId, boardId, afterId)) return null;

    const version = card.version;
    setNotice(null);
    cardRequests.current.add(cardId);
    pendingCount.current += 1;
    markCard(cardId, true);
    await queryClient.cancelQueries({ queryKey: detailKey });
    queryClient.setQueryData<KanbanDetail | null>(detailKey, (current) =>
      current
        ? { ...current, boards: applyCardMove(current.boards, cardId, { boardId, afterId }) }
        : current,
    );

    try {
      const newVersion = await moveCardRequest({ id: cardId, version, boardId, afterId });
      // Keep the cache usable for a second move before the refetch lands.
      queryClient.setQueryData<KanbanDetail | null>(detailKey, (current) =>
        current
          ? {
              ...current,
              boards: current.boards.map((board) => ({
                ...board,
                cards: board.cards.map((item) =>
                  item.id === cardId ? { ...item, version: newVersion } : item,
                ),
              })),
            }
          : current,
      );
      return { version: newVersion, boardId };
    } catch (error) {
      // Never put the old snapshot back: the server state is the truth.
      setNotice(cardFailure(error, card.card_name));
      return null;
    } finally {
      historyIds.current.add(cardId);
      cardRequests.current.delete(cardId);
      pendingCount.current -= 1;
      markCard(cardId, false);
      if (pendingCount.current === 0) {
        const ids = [...historyIds.current];
        historyIds.current.clear();
        void queryClient.invalidateQueries({ queryKey: kanbanKeys.detail(kanbanId) });
        for (const id of ids) {
          void queryClient.invalidateQueries({ queryKey: cardKeys.history(id) });
        }
      }
    }
  }

  async function moveBoard(boardId: string, afterId: string | null): Promise<boolean> {
    if (boardRequests.current.has(boardId)) return false;

    const detail = readDetail();
    if (!detail) return false;
    const board = detail.boards.find((item) => item.id === boardId);
    if (!board) return false;

    setNotice(null);
    boardRequests.current.add(boardId);
    pendingCount.current += 1;
    markBoard(boardId, true);
    await queryClient.cancelQueries({ queryKey: detailKey });
    queryClient.setQueryData<KanbanDetail | null>(detailKey, (current) =>
      current ? { ...current, boards: applyBoardMove(current.boards, boardId, afterId) } : current,
    );

    try {
      await moveBoardRequest(boardId, afterId);
      return true;
    } catch (error) {
      setNotice(boardFailure(error, board.board_name));
      return false;
    } finally {
      boardRequests.current.delete(boardId);
      pendingCount.current -= 1;
      markBoard(boardId, false);
      if (pendingCount.current === 0) {
        void queryClient.invalidateQueries({ queryKey: kanbanKeys.detail(kanbanId) });
      }
    }
  }

  return { notice, pendingCardIds, pendingBoardIds, moveCard, moveBoard };
}

const KanbanMovesContext = createContext<KanbanMoves | null>(null);

export function KanbanMovesProvider({
  kanbanId,
  children,
}: {
  kanbanId: string;
  children: ReactNode;
}) {
  const moves = useKanbanMoves(kanbanId);
  return <KanbanMovesContext value={moves}>{children}</KanbanMovesContext>;
}

export function useKanbanMovesContext(): KanbanMoves | null {
  return useContext(KanbanMovesContext);
}

export function useRequiredKanbanMoves(): KanbanMoves {
  const moves = useContext(KanbanMovesContext);
  if (!moves) throw new Error("Wrap the board in KanbanMovesProvider.");
  return moves;
}
