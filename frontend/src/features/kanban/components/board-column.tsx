import { useDroppable } from "@dnd-kit/core";
import { rectSortingStrategy, SortableContext, useSortable } from "@dnd-kit/sortable";
import { useEffect, useRef, useState } from "react";

import { ConfirmButton } from "@/components/confirm-button";
import { CheckIcon, GripIcon, MoreIcon } from "@/components/icons";

import { KanbanApiError } from "../api";
import { useRequiredKanbanMoves } from "../move-controller";
import { boardMovePlacement, type MovePlacement } from "../move-logic";
import { matchesFilter, tagsOf, type CardTag, type NoteFilter } from "../card-tags";
import { DEFAULT_TYPE_KEY, findType, type CardTypeInfo } from "../card-types";
import { useCreateCard, useDeleteBoard, useRenameBoard, useSetBoardDone } from "../queries";
import type { Person } from "../people";
import type { Board } from "../schema";
import { NameForm } from "./name-form";
import { NewNote } from "./new-note";
import { StickyNote, type Erasing } from "./note";

export function columnDropId(boardId: string) {
  return `column:${boardId}`;
}

// Hand-drawn lines: each column gets its own slight wobble.
const UNDERLINES = [
  "M3 6C50 3 110 8 197 4",
  "M4 4C70 7 140 2 196 6",
  "M3 5C60 7 120 3 197 6",
  "M5 6C80 3 130 7 195 4",
];

export function BoardColumn({
  board,
  boards,
  index,
  filter,
  types,
  tags,
  pinsFor,
  landing,
  dragging,
  reducedMotion,
  onOpenCard,
  onAdded,
  erasing,
}: {
  board: Board;
  boards: Board[];
  index: number;
  filter: NoteFilter | null;
  types: CardTypeInfo[];
  tags: CardTag[];
  pinsFor: (ids: string[]) => Person[];
  landing: MovePlacement | null;
  dragging: boolean;
  reducedMotion: boolean;
  onOpenCard: (cardId: string) => void;
  onAdded: () => void;
  /** The card that was dropped on the eraser, if it is still waiting for an answer. */
  erasing: (Erasing & { cardId: string }) | null;
}) {
  const moves = useRequiredKanbanMoves();
  const createCard = useCreateCard();
  const [editing, setEditing] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const renameBoard = useRenameBoard();
  const setBoardDone = useSetBoardDone();
  const deleteBoard = useDeleteBoard();
  const {
    setNodeRef,
    setActivatorNodeRef,
    attributes,
    listeners,
    transform,
    transition,
    isDragging,
  } = useSortable({
    id: board.id,
    data: { type: "board" },
    disabled: { draggable: moves.pendingBoardIds.has(board.id) },
  });
  const { setNodeRef: setBodyRef, isOver } = useDroppable({
    id: columnDropId(board.id),
    data: { type: "column", boardId: board.id },
  });

  const boardPending = moves.pendingBoardIds.has(board.id);
  const cards = filter ? board.cards.filter((card) => matchesFilter(card, filter)) : board.cards;
  const filterName = !filter
    ? ""
    : filter.kind === "type"
      ? findType(types, filter.key).name
      : (tags.find((tag) => tag.key === filter.key)?.name ?? "");
  // The card to land after can be hidden by the filter. Draw the line at the one before it.
  const landingIndex = board.cards.findIndex((card) => card.id === landing?.afterId);
  const landingAfterId = cards.findLast((card) => board.cards.indexOf(card) <= landingIndex)?.id;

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
      ref={setNodeRef}
      aria-label={board.board_name}
      style={
        isDragging || !transform
          ? undefined
          : {
              transform: `translate3d(${transform.x}px, ${transform.y}px, 0)`,
              transition: reducedMotion ? undefined : transition,
            }
      }
      className={`relative flex h-full min-h-0 w-[78vw] shrink-0 snap-start flex-col sm:w-80 xl:w-auto xl:min-w-80 xl:flex-1 ${
        isDragging ? "opacity-40" : ""
      }`}
    >
      {/* The marker line between two columns. */}
      {index > 0 ? (
        <span
          aria-hidden="true"
          className="absolute top-2 bottom-2 -left-px w-0.5 rotate-[0.2deg] rounded-full bg-[var(--ink-line)]"
        />
      ) : null}
      <header className="relative px-2 pt-2">
        {editing ? (
          <div className="py-1 pr-2 pl-12">
            <NameForm
              label="Board name"
              submitLabel="Save name"
              initialValue={board.board_name}
              className="text-xl"
              onDismiss={() => setEditing(false)}
              onSave={async (name) => {
                await renameBoard.mutateAsync({ id: board.id, name });
                setEditing(false);
              }}
            />
          </div>
        ) : (
          <div className="flex items-center gap-1">
            <button
              type="button"
              ref={setActivatorNodeRef}
              {...attributes}
              {...listeners}
              aria-label={`Drag board "${board.board_name}"`}
              disabled={boardPending}
              className="btn btn-icon touch-none cursor-grab text-muted"
            >
              <GripIcon />
            </button>
            <div className="flex min-w-0 flex-1 items-baseline gap-2">
              <h2 className="truncate text-xl">{board.board_name}</h2>
              <span className="font-marker text-muted">
                {filter ? `${cards.length} of ${board.cards.length}` : board.cards.length}
              </span>
              {(setBoardDone.isPending ? setBoardDone.variables.done : board.is_done_column) ? (
                <span title="Done column" className="self-center text-marker">
                  <CheckIcon />
                  <span className="sr-only">Done column</span>
                </span>
              ) : null}
            </div>
            <ColumnOptions
              board={board}
              boards={boards}
              pending={boardPending}
              done={setBoardDone.isPending ? setBoardDone.variables.done : board.is_done_column}
              donePending={setBoardDone.isPending}
              deletePending={deleteBoard.isPending}
              onRename={() => setEditing(true)}
              onDone={async (done) => {
                setFailure(null);
                try {
                  await setBoardDone.mutateAsync({ id: board.id, done });
                } catch {
                  setFailure("Could not change the done column. Try again.");
                }
              }}
              onDelete={() => void handleDelete()}
            />
          </div>
        )}
        <svg
          aria-hidden="true"
          viewBox="0 0 200 10"
          preserveAspectRatio="none"
          className="h-2 w-full"
        >
          <path
            d={UNDERLINES[index % UNDERLINES.length]}
            fill="none"
            stroke="var(--ink-line)"
            strokeWidth="2.5"
            strokeLinecap="round"
          />
        </svg>
        {failure ? (
          <p role="alert" className="text-sm text-danger">
            {failure}
          </p>
        ) : null}
      </header>
      <div ref={setBodyRef} className="flex min-h-0 flex-1 flex-col">
        <div
          className={`min-h-0 shrink overflow-y-auto px-3 pt-7 ${
            isOver && dragging ? "bg-marker/10" : ""
          }`}
        >
          <div className="notes">
            {board.cards.length === 0 ? (
              <div className="relative w-full">
                {landing ? (
                  <span aria-hidden="true" className="landing -top-3 h-[3px] w-full" />
                ) : null}
                <p className="text-center text-sm text-muted">No cards yet.</p>
              </div>
            ) : cards.length === 0 && filter ? (
              <p className="w-full text-center text-sm text-muted">
                No {filterName.toLowerCase()} notes here.
              </p>
            ) : (
              <SortableContext items={cards.map((card) => card.id)} strategy={rectSortingStrategy}>
                <ul aria-label="Cards" className="contents">
                  {cards.map((card, position) => (
                    <StickyNote
                      key={card.id}
                      card={card}
                      type={findType(types, card.card_type)}
                      tags={tagsOf(tags, card.tag_ids)}
                      people={pinsFor(card.worker_ids)}
                      landing={
                        landing === null
                          ? null
                          : landingAfterId === card.id
                            ? "after"
                            : !landingAfterId && position === 0
                              ? "before"
                              : null
                      }
                      pending={moves.pendingCardIds.has(card.id)}
                      reducedMotion={reducedMotion}
                      onOpenCard={onOpenCard}
                      erasing={erasing?.cardId === card.id ? erasing : null}
                    />
                  ))}
                </ul>
              </SortableContext>
            )}
          </div>
        </div>
        <NewNote
          boardId={board.id}
          paper={findType(types, DEFAULT_TYPE_KEY).paper}
          onCreate={async (name) => {
            await createCard.mutateAsync({ boardId: board.id, name });
            onAdded();
          }}
        />
      </div>
    </section>
  );
}

function ColumnOptions({
  board,
  boards,
  pending,
  done,
  donePending,
  deletePending,
  onRename,
  onDone,
  onDelete,
}: {
  board: Board;
  boards: Board[];
  pending: boolean;
  done: boolean;
  donePending: boolean;
  deletePending: boolean;
  onRename: () => void;
  onDone: (done: boolean) => void;
  onDelete: () => void;
}) {
  const moves = useRequiredKanbanMoves();
  const [open, setOpen] = useState(false);
  const container = useRef<HTMLDivElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const left = boardMovePlacement(boards, board.id, "left");
  const right = boardMovePlacement(boards, board.id, "right");

  useEffect(() => {
    if (!open) return;
    function onPointerDown(event: PointerEvent) {
      if (event.target instanceof Node && !container.current?.contains(event.target)) {
        setOpen(false);
      }
    }
    function onKeyDown(event: KeyboardEvent) {
      if (event.key !== "Escape") return;
      setOpen(false);
      trigger.current?.focus();
    }
    document.addEventListener("pointerdown", onPointerDown);
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown);
      document.removeEventListener("keydown", onKeyDown);
    };
  }, [open]);

  function moveBoard(afterId: string | null) {
    setOpen(false);
    // The pressed button goes away with the menu.
    trigger.current?.focus();
    void moves.moveBoard(board.id, afterId);
  }

  return (
    <div ref={container}>
      <button
        type="button"
        ref={trigger}
        aria-label={`Options for ${board.board_name}`}
        aria-expanded={open}
        onClick={() => setOpen((value) => !value)}
        className="btn btn-icon"
      >
        <MoreIcon />
      </button>
      {open ? (
        <div className="sheet absolute top-full right-2 z-30 flex w-56 flex-col items-stretch gap-2 p-3">
          <div className="flex gap-2">
            <button
              type="button"
              className="btn flex-1"
              aria-label={`Move "${board.board_name}" left`}
              disabled={!left || pending}
              onClick={() => {
                if (left) moveBoard(left.afterId);
              }}
            >
              Left
            </button>
            <button
              type="button"
              className="btn flex-1"
              aria-label={`Move "${board.board_name}" right`}
              disabled={!right || pending}
              onClick={() => {
                if (right) moveBoard(right.afterId);
              }}
            >
              Right
            </button>
          </div>
          <button
            type="button"
            className="btn"
            onClick={() => {
              setOpen(false);
              onRename();
            }}
          >
            Rename
          </button>
          <label className="flex min-h-11 items-center gap-2 text-sm font-bold">
            <input
              type="checkbox"
              className="h-5 w-5 accent-[var(--marker-blue)]"
              checked={done}
              onChange={(event) => onDone(event.target.checked)}
              disabled={donePending}
              aria-label={`Done column for ${board.board_name}`}
            />
            Done column
          </label>
          <ConfirmButton
            label="Delete"
            question={`Delete "${board.board_name}"?`}
            confirmLabel="Delete board"
            pending={deletePending}
            onConfirm={onDelete}
          />
        </div>
      ) : null}
    </div>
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
