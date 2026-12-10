"use client";

import {
  closestCorners,
  DndContext,
  DragOverlay,
  KeyboardSensor,
  MouseSensor,
  TouchSensor,
  useDroppable,
  useSensor,
  useSensors,
  type Announcements,
  type CollisionDetection,
  type Data,
  type DragEndEvent,
  type DragMoveEvent,
  type DragStartEvent,
  type Over,
  type UniqueIdentifier,
} from "@dnd-kit/core";
import {
  horizontalListSortingStrategy,
  SortableContext,
  sortableKeyboardCoordinates,
  useSortable,
  verticalListSortingStrategy,
} from "@dnd-kit/sortable";
import { useQuery } from "@tanstack/react-query";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";

import { ConfirmButton } from "@/components/confirm-button";
import { BoardSkeleton } from "@/components/skeleton";

import { KanbanApiError } from "../api";
import {
  boardMovePlacement,
  dragAnnouncement,
  planBoardDrop,
  planCardDrop,
  type CardDropTarget,
  type DragName,
  type MovePlacement,
} from "../move-logic";
import { KanbanMovesProvider, useRequiredKanbanMoves } from "../move-controller";
import {
  kanbanDetailQuery,
  useCreateBoard,
  useCreateCard,
  useDeleteBoard,
  useRenameBoard,
  useSetBoardDone,
} from "../queries";
import type { Board, Card, KanbanDetail } from "../schema";
import { CardDrawer } from "./card-drawer";
import { KanbanNotFound } from "./kanban-not-found";
import { NameForm } from "./name-form";

const button = "rounded-md border px-3 py-2 text-sm disabled:opacity-50";

type DragState = DragName & { id: string };

function cardElementId(cardId: string) {
  return `card-${cardId}`;
}

function columnDropId(boardId: string) {
  return `column:${boardId}`;
}

function dragType(data: unknown): "card" | "board" | "column" | null {
  if (typeof data !== "object" || data === null || !("type" in data)) return null;
  const type = data.type;
  return type === "card" || type === "board" || type === "column" ? type : null;
}

function readField(data: Data | undefined, key: string): unknown {
  return typeof data === "object" && data !== null ? data[key] : undefined;
}

function draggedName(
  active: { id: UniqueIdentifier; data: { current?: Data } },
  cardNames: ReadonlyMap<string, string>,
  boardNames: ReadonlyMap<string, string>,
): DragName | null {
  const type = dragType(active.data.current);
  if (type === "card") {
    const name = cardNames.get(String(active.id));
    return name === undefined ? null : { kind: "card", name };
  }
  if (type === "board") {
    const name = boardNames.get(String(active.id));
    return name === undefined ? null : { kind: "board", name };
  }
  return null;
}

function overName(
  over: Over | null,
  cardNames: ReadonlyMap<string, string>,
  boardNames: ReadonlyMap<string, string>,
): DragName | null {
  if (!over) return null;
  const type = dragType(over.data.current);
  if (type === "card") {
    const name = cardNames.get(String(over.id));
    return name === undefined ? null : { kind: "card", name };
  }
  if (type === "board") {
    const name = boardNames.get(String(over.id));
    return name === undefined ? null : { kind: "board", name };
  }
  if (type === "column") {
    const boardId = readField(over.data.current, "boardId");
    if (typeof boardId !== "string") return null;
    const name = boardNames.get(boardId);
    return name === undefined ? null : { kind: "board", name };
  }
  return null;
}

function cardDropTarget(over: Over, active: DragEndEvent["active"]): CardDropTarget | null {
  const type = dragType(over.data.current);
  if (type === "card") {
    const dragged = active.rect.current.translated;
    const after =
      dragged !== null && dragged.top + dragged.height / 2 > over.rect.top + over.rect.height / 2;
    return { kind: "card", id: String(over.id), after };
  }
  if (type === "column") {
    const boardId = readField(over.data.current, "boardId");
    return typeof boardId === "string" ? { kind: "column", boardId } : null;
  }
  return null;
}

function subscribeReducedMotion(onChange: () => void) {
  if (typeof window.matchMedia !== "function") return () => {};
  const query = window.matchMedia("(prefers-reduced-motion: reduce)");
  query.addEventListener("change", onChange);
  return () => query.removeEventListener("change", onChange);
}

function prefersReducedMotion() {
  return (
    typeof window.matchMedia === "function" &&
    window.matchMedia("(prefers-reduced-motion: reduce)").matches
  );
}

function usePrefersReducedMotion() {
  return useSyncExternalStore(subscribeReducedMotion, prefersReducedMotion, () => false);
}

function transformStyle(
  transform: { x: number; y: number } | null,
  transition: string | null | undefined,
  reducedMotion: boolean,
) {
  if (!transform) return undefined;
  return {
    transform: `translate3d(${transform.x}px, ${transform.y}px, 0)`,
    transition: reducedMotion ? undefined : (transition ?? undefined),
  };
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
      <KanbanMovesProvider kanbanId={kanbanId}>
        {query.data ? (
          <BoardColumns kanban={query.data} cardOpen={cardId !== null} onOpenCard={openCard} />
        ) : null}
        {cardId ? <CardDrawer kanbanId={kanbanId} cardId={cardId} onClose={closeCard} /> : null}
      </KanbanMovesProvider>
    </main>
  );
}

function BoardColumns({
  kanban,
  cardOpen,
  onOpenCard,
}: {
  kanban: KanbanDetail;
  cardOpen: boolean;
  onOpenCard: (cardId: string) => void;
}) {
  const moves = useRequiredKanbanMoves();
  const reducedMotion = usePrefersReducedMotion();
  const [dragging, setDragging] = useState(false);
  const [activeDrag, setActiveDrag] = useState<DragState | null>(null);
  // Where a card from another board will land. Inside one board the list itself shows it.
  const [landing, setLanding] = useState<MovePlacement | null>(null);

  const sensors = useSensors(
    useSensor(MouseSensor, { activationConstraint: { distance: 6 } }),
    useSensor(TouchSensor, { activationConstraint: { delay: 250, tolerance: 5 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  );

  const cardNames = new Map<string, string>();
  const boardNames = new Map<string, string>();
  for (const board of kanban.boards) {
    boardNames.set(board.id, board.board_name);
    for (const card of board.cards) cardNames.set(card.id, card.card_name);
  }

  const announcements: Announcements = {
    onDragStart({ active }) {
      const name = draggedName(active, cardNames, boardNames);
      return name ? dragAnnouncement("start", name, null) : undefined;
    },
    onDragOver({ active, over }) {
      const name = draggedName(active, cardNames, boardNames);
      if (!name) return undefined;
      return dragAnnouncement("over", name, overName(over, cardNames, boardNames));
    },
    onDragEnd({ active, over }) {
      const name = draggedName(active, cardNames, boardNames);
      if (!name) return undefined;
      return dragAnnouncement("end", name, overName(over, cardNames, boardNames));
    },
    onDragCancel({ active }) {
      const name = draggedName(active, cardNames, boardNames);
      return name ? dragAnnouncement("cancel", name, null) : undefined;
    },
  };

  const collisionDetection: CollisionDetection = (args) => {
    const activeType = dragType(args.active.data.current);
    const containers = args.droppableContainers.filter((container) => {
      const type = dragType(container.data.current);
      return activeType === "board" ? type === "board" : type === "card" || type === "column";
    });
    return closestCorners({ ...args, droppableContainers: containers });
  };

  function handleDragStart(event: DragStartEvent) {
    const id = String(event.active.id);
    const type = dragType(event.active.data.current);
    setDragging(true);
    if (type === "card") {
      const name = cardNames.get(id);
      if (name !== undefined) setActiveDrag({ id, kind: "card", name });
    } else if (type === "board") {
      const name = boardNames.get(id);
      if (name !== undefined) setActiveDrag({ id, kind: "board", name });
    }
  }

  function handleDragMove({ active, over }: DragMoveEvent) {
    let next: MovePlacement | null = null;
    if (over && dragType(active.data.current) === "card") {
      const target = cardDropTarget(over, active);
      const placement = target ? planCardDrop(kanban.boards, String(active.id), target) : null;
      if (placement && placement.boardId !== readField(active.data.current, "boardId")) {
        next = placement;
      }
    }
    setLanding((current) =>
      current?.boardId === next?.boardId && current?.afterId === next?.afterId ? current : next,
    );
  }

  function handleDragEnd(event: DragEndEvent) {
    setDragging(false);
    setActiveDrag(null);
    setLanding(null);
    const type = dragType(event.active.data.current);
    const activeId = String(event.active.id);
    const { over } = event;
    if (!over) return;

    if (type === "card") {
      const target = cardDropTarget(over, event.active);
      if (!target) return;
      const placement = planCardDrop(kanban.boards, activeId, target);
      if (placement) void moves.moveCard(activeId, placement.boardId, placement.afterId);
    } else if (type === "board" && dragType(over.data.current) === "board") {
      const placement = planBoardDrop(kanban.boards, activeId, String(over.id));
      if (placement) void moves.moveBoard(activeId, placement.afterId);
    }
  }

  function handleDragCancel() {
    setDragging(false);
    setActiveDrag(null);
    setLanding(null);
  }

  return (
    <div className="flex min-h-0 flex-1 flex-col">
      {/* The open card shows its own copy. */}
      {moves.notice && !cardOpen ? (
        <p role="alert" className="border-b px-4 py-2 text-sm text-danger">
          {moves.notice}
        </p>
      ) : null}
      <DndContext
        sensors={sensors}
        collisionDetection={collisionDetection}
        // The default speed passes a whole column on a phone before a person can react.
        autoScroll={{ acceleration: 3 }}
        accessibility={{ announcements }}
        onDragStart={handleDragStart}
        onDragMove={handleDragMove}
        onDragEnd={handleDragEnd}
        onDragCancel={handleDragCancel}
        onDragAbort={handleDragCancel}
      >
        <div
          className={`flex min-h-0 flex-1 gap-4 overflow-x-auto p-4 ${
            dragging
              ? "snap-none"
              : "snap-x snap-mandatory scroll-px-4 xl:snap-none xl:overflow-y-hidden"
          }`}
        >
          <SortableContext
            items={kanban.boards.map((board) => board.id)}
            strategy={horizontalListSortingStrategy}
          >
            {kanban.boards.map((board) => (
              <BoardColumn
                key={board.id}
                board={board}
                boards={kanban.boards}
                landing={landing?.boardId === board.id ? landing : null}
                onOpenCard={onOpenCard}
              />
            ))}
          </SortableContext>
          <NewBoardColumn kanbanId={kanban.id} />
        </div>
        <DragOverlay dropAnimation={reducedMotion ? null : undefined}>
          {activeDrag ? <DragPreview drag={activeDrag} /> : null}
        </DragOverlay>
      </DndContext>
    </div>
  );
}

function BoardColumn({
  board,
  boards,
  landing,
  onOpenCard,
}: {
  board: Board;
  boards: Board[];
  landing: MovePlacement | null;
  onOpenCard: (cardId: string) => void;
}) {
  const moves = useRequiredKanbanMoves();
  const reducedMotion = usePrefersReducedMotion();
  const [editing, setEditing] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const renameBoard = useRenameBoard();
  const setBoardDone = useSetBoardDone();
  const deleteBoard = useDeleteBoard();
  const {
    setNodeRef: setBoardNodeRef,
    setActivatorNodeRef: setBoardHandleRef,
    attributes: boardAttributes,
    listeners: boardListeners,
    transform: boardTransform,
    transition: boardTransition,
    isDragging: boardDragging,
  } = useSortable({
    id: board.id,
    data: { type: "board" },
    disabled: { draggable: moves.pendingBoardIds.has(board.id) },
  });
  const { setNodeRef: setColumnRef } = useDroppable({
    id: columnDropId(board.id),
    data: { type: "column", boardId: board.id },
  });

  const left = boardMovePlacement(boards, board.id, "left");
  const right = boardMovePlacement(boards, board.id, "right");
  const boardPending = moves.pendingBoardIds.has(board.id);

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
      ref={setBoardNodeRef}
      aria-label={board.board_name}
      style={
        boardDragging ? undefined : transformStyle(boardTransform, boardTransition, reducedMotion)
      }
      className={`flex h-full min-h-0 w-[85vw] shrink-0 snap-start flex-col overflow-hidden rounded-md border xl:w-80 ${
        boardDragging ? "opacity-40" : ""
      }`}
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
            <div className="flex items-start justify-between gap-2">
              <h2 className="break-words font-medium">{board.board_name}</h2>
              <button
                type="button"
                ref={setBoardHandleRef}
                {...boardAttributes}
                {...boardListeners}
                aria-label={`Drag board "${board.board_name}"`}
                disabled={boardPending}
                className="flex h-11 w-11 shrink-0 touch-none items-center justify-center rounded-md border text-muted disabled:opacity-50"
              >
                <GripIcon />
              </button>
            </div>
            <div className="flex flex-wrap items-center gap-3">
              <button
                type="button"
                className="py-1 text-sm underline disabled:opacity-50"
                aria-label={`Move "${board.board_name}" left`}
                disabled={!left || boardPending}
                onClick={() => {
                  if (left) void moves.moveBoard(board.id, left.afterId);
                }}
              >
                Left
              </button>
              <button
                type="button"
                className="py-1 text-sm underline disabled:opacity-50"
                aria-label={`Move "${board.board_name}" right`}
                disabled={!right || boardPending}
                onClick={() => {
                  if (right) void moves.moveBoard(board.id, right.afterId);
                }}
              >
                Right
              </button>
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
      <div ref={setColumnRef} className="min-h-0 flex-1 overflow-y-auto p-3">
        {board.cards.length === 0 ? (
          <>
            {landing ? <LandingLine className="mb-2" /> : null}
            <p className="text-sm text-muted">No cards yet.</p>
          </>
        ) : (
          <SortableContext
            items={board.cards.map((card) => card.id)}
            strategy={verticalListSortingStrategy}
          >
            <ul aria-label="Cards" className="flex flex-col gap-2">
              {board.cards.map((card, index) => (
                <SortableCard
                  key={card.id}
                  card={card}
                  line={
                    landing === null
                      ? null
                      : landing.afterId === card.id
                        ? "below"
                        : landing.afterId === null && index === 0
                          ? "above"
                          : null
                  }
                  onOpenCard={onOpenCard}
                />
              ))}
            </ul>
          </SortableContext>
        )}
      </div>
      <div className="border-t p-3">
        <AddCardForm boardId={board.id} />
      </div>
    </section>
  );
}

/** Sits in the gap between cards, so no card shifts while the pointer is over it. */
function LandingLine({ className }: { className: string }) {
  return <span aria-hidden="true" className={`block h-0.5 rounded-full bg-current ${className}`} />;
}

function SortableCard({
  card,
  line,
  onOpenCard,
}: {
  card: Card;
  line: "above" | "below" | null;
  onOpenCard: (cardId: string) => void;
}) {
  const moves = useRequiredKanbanMoves();
  const reducedMotion = usePrefersReducedMotion();
  const pending = moves.pendingCardIds.has(card.id);
  const {
    setNodeRef: setCardNodeRef,
    setActivatorNodeRef: setCardHandleRef,
    attributes: cardAttributes,
    listeners: cardListeners,
    transform: cardTransform,
    transition: cardTransition,
    isDragging: cardDragging,
  } = useSortable({
    id: card.id,
    data: { type: "card", boardId: card.board_id },
    disabled: { draggable: pending },
  });

  return (
    <li
      ref={setCardNodeRef}
      style={
        cardDragging ? undefined : transformStyle(cardTransform, cardTransition, reducedMotion)
      }
      className={`relative flex items-stretch gap-1 ${cardDragging ? "opacity-40" : ""}`}
    >
      {line ? (
        <LandingLine
          className={`absolute inset-x-0 ${line === "above" ? "-top-[5px]" : "-bottom-[5px]"}`}
        />
      ) : null}
      <button
        type="button"
        id={cardElementId(card.id)}
        onClick={() => onOpenCard(card.id)}
        className="min-w-0 flex-1 rounded-md border px-3 py-2 text-left text-sm break-words hover:bg-neutral-100 dark:hover:bg-neutral-800"
      >
        {card.card_name}
      </button>
      <button
        type="button"
        ref={setCardHandleRef}
        {...cardAttributes}
        {...cardListeners}
        aria-label={`Drag card "${card.card_name}"`}
        disabled={pending}
        className="flex h-11 w-11 shrink-0 touch-none items-center justify-center rounded-md border text-muted disabled:opacity-50"
      >
        <GripIcon />
      </button>
    </li>
  );
}

function DragPreview({ drag }: { drag: DragState }) {
  if (drag.kind === "board") {
    return (
      <div className="w-72 rounded-md border bg-white p-3 text-sm shadow dark:bg-neutral-950">
        {drag.name}
      </div>
    );
  }
  return (
    <div className="w-72 rounded-md border bg-white px-3 py-2 text-sm break-words shadow dark:bg-neutral-950">
      {drag.name}
    </div>
  );
}

function GripIcon() {
  return (
    <svg aria-hidden="true" viewBox="0 0 16 16" className="h-4 w-4" fill="currentColor">
      <circle cx="5" cy="4" r="1.3" />
      <circle cx="11" cy="4" r="1.3" />
      <circle cx="5" cy="8" r="1.3" />
      <circle cx="11" cy="8" r="1.3" />
      <circle cx="5" cy="12" r="1.3" />
      <circle cx="11" cy="12" r="1.3" />
    </svg>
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
