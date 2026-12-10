"use client";

import { useQuery } from "@tanstack/react-query";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useEffect, useRef, useState } from "react";

import { ConfirmButton } from "@/components/confirm-button";
import { BoardSkeleton } from "@/components/skeleton";

import { KanbanApiError } from "../api";
import {
  kanbanDetailQuery,
  useCreateBoard,
  useCreateCard,
  useDeleteBoard,
  useRenameBoard,
  useSetBoardDone,
} from "../queries";
import type { Board, KanbanDetail } from "../schema";
import { CardDrawer } from "./card-drawer";
import { KanbanNotFound } from "./kanban-not-found";
import { NameForm } from "./name-form";

const button = "rounded-md border px-3 py-2 text-sm disabled:opacity-50";

function cardElementId(cardId: string) {
  return `card-${cardId}`;
}

export function KanbanBoard({ kanbanId }: { kanbanId: string }) {
  const query = useQuery(kanbanDetailQuery(kanbanId));
  const kanban = query.data ?? null;
  const cardId = useSearchParams().get("card");
  const openCardId = useRef<string | null>(null);
  const openedHere = useRef(false);

  useEffect(() => {
    if (cardId) {
      openCardId.current = cardId;
      return;
    }
    const lastOpen = openCardId.current;
    if (!lastOpen) return;
    openCardId.current = null;
    const element = document.getElementById(cardElementId(lastOpen));
    if (element instanceof HTMLElement) element.focus();
  }, [cardId]);

  // The History API changes the URL without a server request.
  function openCard(id: string) {
    openedHere.current = true;
    window.history.pushState(null, "", `/kanbans/${kanbanId}?card=${id}`);
  }

  function closeCard() {
    if (openedHere.current) {
      openedHere.current = false;
      window.history.back();
    } else {
      window.history.replaceState(null, "", `/kanbans/${kanbanId}`);
    }
  }

  return (
    <main className="flex h-dvh flex-col">
      <header className="flex flex-wrap items-center gap-3 border-b px-4 py-3">
        <Link href="/kanbans" className="py-1 text-sm underline">
          All kanbans
        </Link>
        <h1 className="text-xl font-semibold">{kanban?.kanban_name ?? "Kanban"}</h1>
      </header>

      {query.isPending ? <BoardSkeleton /> : null}

      {query.isError ? (
        <div role="alert" className="flex flex-col items-start gap-2 p-4">
          <p>Could not load this kanban.</p>
          <button type="button" className={button} onClick={() => void query.refetch()}>
            Retry
          </button>
        </div>
      ) : null}

      {query.data === null ? <KanbanNotFound /> : null}
      {/* A failed refresh keeps the loaded board, so typed text is not lost. */}
      {query.data ? <BoardColumns kanban={query.data} onOpenCard={openCard} /> : null}

      {cardId ? <CardDrawer kanbanId={kanbanId} cardId={cardId} onClose={closeCard} /> : null}
    </main>
  );
}

function BoardColumns({
  kanban,
  onOpenCard,
}: {
  kanban: KanbanDetail;
  onOpenCard: (cardId: string) => void;
}) {
  return (
    <div className="flex min-h-0 flex-1 snap-x snap-mandatory scroll-px-4 gap-4 overflow-x-auto p-4 xl:snap-none xl:overflow-y-hidden">
      {kanban.boards.map((board) => (
        <BoardColumn key={board.id} board={board} onOpenCard={onOpenCard} />
      ))}
      <NewBoardColumn kanbanId={kanban.id} />
    </div>
  );
}

function BoardColumn({
  board,
  onOpenCard,
}: {
  board: Board;
  onOpenCard: (cardId: string) => void;
}) {
  const [editing, setEditing] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const renameBoard = useRenameBoard();
  const setBoardDone = useSetBoardDone();
  const deleteBoard = useDeleteBoard();

  async function handleDone(checked: boolean) {
    setFailure(null);
    try {
      await setBoardDone.mutateAsync({ id: board.id, done: checked });
    } catch {
      setFailure("Could not change the done column. Try again.");
    }
  }

  async function handleDelete() {
    setFailure(null);
    try {
      await deleteBoard.mutateAsync(board.id);
    } catch (error) {
      setFailure(deleteBoardMessage(error));
    }
  }

  return (
    <section
      aria-label={board.board_name}
      className="flex h-full min-h-0 w-[85vw] shrink-0 snap-start flex-col overflow-hidden rounded-md border xl:w-80"
    >
      <header className="flex flex-col gap-3 border-b p-3">
        {editing ? (
          <NameForm
            label="Board name"
            submitLabel="Save name"
            initialValue={board.board_name}
            onCancel={() => setEditing(false)}
            onSave={async (name) => {
              await renameBoard.mutateAsync({ id: board.id, name });
              setEditing(false);
            }}
          />
        ) : (
          <>
            <h2 className="break-words font-medium">{board.board_name}</h2>
            <div className="flex flex-wrap items-center gap-3">
              <button
                type="button"
                className="py-1 text-sm underline"
                onClick={() => setEditing(true)}
              >
                Rename
              </button>
              <label className="flex items-center gap-1 py-1 text-sm">
                <input
                  type="checkbox"
                  checked={
                    setBoardDone.isPending ? setBoardDone.variables.done : board.is_done_column
                  }
                  onChange={(event) => {
                    void handleDone(event.target.checked);
                  }}
                  disabled={setBoardDone.isPending}
                  aria-label={`Done column for ${board.board_name}`}
                />
                Done column
              </label>
              <ConfirmButton
                label="Delete"
                question={`Delete "${board.board_name}"?`}
                confirmLabel="Delete board"
                pending={deleteBoard.isPending}
                onConfirm={() => {
                  void handleDelete();
                }}
              />
            </div>
          </>
        )}
        {failure ? (
          <p role="alert" className="text-sm text-danger">
            {failure}
          </p>
        ) : null}
      </header>
      <div className="min-h-0 flex-1 overflow-y-auto p-3">
        {board.cards.length === 0 ? (
          <p className="text-sm text-muted">No cards yet.</p>
        ) : (
          <ul aria-label="Cards" className="flex flex-col gap-2">
            {board.cards.map((card) => (
              <li key={card.id}>
                <button
                  type="button"
                  id={cardElementId(card.id)}
                  onClick={() => onOpenCard(card.id)}
                  className="w-full rounded-md border px-3 py-2 text-left text-sm break-words hover:bg-neutral-100 dark:hover:bg-neutral-800"
                >
                  {card.card_name}
                </button>
              </li>
            ))}
          </ul>
        )}
      </div>
      <div className="border-t p-3">
        <AddCardForm boardId={board.id} />
      </div>
    </section>
  );
}

function AddCardForm({ boardId }: { boardId: string }) {
  const createCard = useCreateCard();
  return (
    <NameForm
      label="New card name"
      submitLabel="Add card"
      resetOnSave
      onSave={async (name) => {
        await createCard.mutateAsync({ boardId, name });
      }}
    />
  );
}

function NewBoardColumn({ kanbanId }: { kanbanId: string }) {
  const createBoard = useCreateBoard();
  return (
    <section
      aria-label="New board"
      className="flex h-full min-h-0 w-[85vw] shrink-0 snap-start flex-col overflow-y-auto rounded-md border p-3 xl:w-80"
    >
      <h2 className="mb-3 font-medium">New board</h2>
      <NameForm
        label="New board name"
        submitLabel="Add board"
        resetOnSave
        onSave={async (name) => {
          await createBoard.mutateAsync({ kanbanId, name });
        }}
      />
    </section>
  );
}

function deleteBoardMessage(error: unknown): string {
  if (error instanceof KanbanApiError && error.code === "SB002") {
    return "This board still has cards, so it was not deleted.";
  }
  if (error instanceof KanbanApiError && error.code === "SB001") {
    return "This board is no longer there.";
  }
  return "Could not delete the board. Try again.";
}
