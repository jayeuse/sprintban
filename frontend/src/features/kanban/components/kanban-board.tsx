"use client";

import {
  closestCorners,
  DndContext,
  DragOverlay,
  KeyboardSensor,
  MouseSensor,
  pointerWithin,
  TouchSensor,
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
} from "@dnd-kit/sortable";
import { useQuery } from "@tanstack/react-query";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useEffect, useRef, useState, useSyncExternalStore, type ReactNode } from "react";

import { BackIcon, PlusIcon } from "@/components/icons";
import { BoardSkeleton } from "@/components/skeleton";
import { Frame } from "@/components/whiteboard";

import { KanbanApiError } from "../api";
import { tagsOf, type CardTag, type NoteFilter } from "../card-tags";
import { DEFAULT_TYPE_KEY, findType, type CardTypeInfo } from "../card-types";
import { KanbanMovesProvider, useRequiredKanbanMoves } from "../move-controller";
import {
  dragAnnouncement,
  planBoardDrop,
  planCardDrop,
  type CardDropTarget,
  type DragName,
  type MovePlacement,
} from "../move-logic";
import { daysSince } from "../note-facts";
import type { Person } from "../people";
import { kanbanDetailQuery, useCreateBoard, useDeleteCard, usePins } from "../queries";
import type { Card, KanbanDetail } from "../schema";
import { BoardColumn } from "./board-column";
import { CardDrawer } from "./card-drawer";
import { KanbanNotFound } from "./kanban-not-found";
import { NameForm } from "./name-form";
import { newCardButtonId, newCardInputId } from "./new-note";
import { cardElementId, NoteFace, Pins, TagTabs } from "./note";
import { ERASER_ID, ToolLedge } from "./tool-ledge";

type DragState = DragName & { id: string };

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
    // Notes wrap in rows, so "after" means further right in the row, or in a lower row.
    const after =
      dragged !== null &&
      (dragged.left + dragged.width / 2 - (over.rect.left + over.rect.width / 2)) /
        over.rect.width +
        (dragged.top + dragged.height / 2 - (over.rect.top + over.rect.height / 2)) /
          over.rect.height >
        0;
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

  const top = (
    <>
      <header className="flex flex-wrap items-center gap-x-5 px-4 pt-2">
        <Link href="/kanbans" className="link text-sm">
          <BackIcon />
          All kanbans
        </Link>
        <h1 className="text-2xl break-words sm:text-3xl">{kanban?.kanban_name ?? "Kanban"}</h1>
      </header>
      {query.isError ? (
        <div role="alert" className="flex flex-col items-start gap-2 p-4">
          <p className="text-danger">Could not load this kanban.</p>
          <button type="button" className="btn" onClick={() => void query.refetch()}>
            Retry
          </button>
        </div>
      ) : null}
    </>
  );

  return (
    <main className="flex h-dvh flex-col p-1.5 sm:p-3">
      {/* A failed refresh keeps the loaded board, so typed text is not lost. */}
      <KanbanMovesProvider kanbanId={kanbanId}>
        {query.data ? (
          <BoardColumns
            top={top}
            kanban={query.data}
            cardOpen={cardId !== null}
            onOpenCard={openCard}
          />
        ) : (
          <Frame>
            {top}
            {query.isPending ? <BoardSkeleton /> : null}
            {query.data === null ? <KanbanNotFound /> : null}
          </Frame>
        )}
        {cardId ? <CardDrawer kanbanId={kanbanId} cardId={cardId} onClose={closeCard} /> : null}
      </KanbanMovesProvider>
    </main>
  );
}

function BoardColumns({
  top,
  kanban,
  cardOpen,
  onOpenCard,
}: {
  top: ReactNode;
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

  const [chosenFilter, setFilter] = useState<NoteFilter | null>(null);
  const types = kanban.card_types;
  const tags = kanban.card_tags;
  // A removed type or tag cannot stay as the filter.
  const filter =
    chosenFilter &&
    (chosenFilter.kind === "type" ? types : tags).some((label) => label.key === chosenFilter.key)
      ? chosenFilter
      : null;
  const [erasing, setErasing] = useState<Card | null>(null);
  const [eraseFailure, setEraseFailure] = useState<string | null>(null);
  const deleteCard = useDeleteCard();
  const pinsFor = usePins(
    kanban.boards.flatMap((board) => board.cards.flatMap((card) => card.worker_ids)),
  );

  const sensors = useSensors(
    useSensor(MouseSensor, { activationConstraint: { distance: 6 } }),
    useSensor(TouchSensor, { activationConstraint: { delay: 250, tolerance: 5 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  );

  const cards = new Map<string, Card>();
  const cardNames = new Map<string, string>();
  const boardNames = new Map<string, string>();
  for (const board of kanban.boards) {
    boardNames.set(board.id, board.board_name);
    for (const card of board.cards) {
      cards.set(card.id, card);
      cardNames.set(card.id, card.card_name);
    }
  }

  const announcements: Announcements = {
    onDragStart({ active }) {
      const name = draggedName(active, cardNames, boardNames);
      return name ? dragAnnouncement("start", name, null) : undefined;
    },
    onDragOver({ active, over }) {
      const name = draggedName(active, cardNames, boardNames);
      if (!name) return undefined;
      if (over?.id === ERASER_ID) return `Over the eraser. Drop to delete "${name.name}".`;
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
    // The eraser takes a note only when the pointer is on it.
    if (activeType === "card") {
      const eraser = args.droppableContainers.filter((container) => container.id === ERASER_ID);
      const hit = pointerWithin({ ...args, droppableContainers: eraser });
      if (hit.length > 0) return hit;
    }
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

    if (type === "card" && over.id === ERASER_ID) {
      setEraseFailure(null);
      setErasing(cards.get(activeId) ?? null);
    } else if (type === "card") {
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

  async function confirmErase() {
    if (!erasing) return;
    try {
      await deleteCard.mutateAsync(erasing.id);
    } catch (error) {
      setEraseFailure(
        error instanceof KanbanApiError && error.code === "SB001"
          ? "This card is no longer there."
          : "Could not delete the card. Try again.",
      );
    }
    setErasing(null);
  }

  function startNewCard() {
    const first = kanban.boards[0];
    if (!first) return;
    setFilter(null);
    // Open the first column's blank note. If it is open already, put the pen on it.
    document.getElementById(newCardButtonId(first.id))?.click();
    const input = document.getElementById(newCardInputId(first.id));
    input?.focus();
    input?.scrollIntoView?.({ block: "nearest", inline: "nearest" });
  }

  const draggedCard = activeDrag?.kind === "card" ? cards.get(activeDrag.id) : undefined;

  return (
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
      <Frame>
        {top}
        {eraseFailure ? (
          <p role="alert" className="px-4 py-2 text-sm font-bold text-danger">
            {eraseFailure}
          </p>
        ) : null}
        {/* The open card shows its own copy. */}
        {moves.notice && !cardOpen ? (
          <p role="alert" className="px-4 py-2 text-sm font-bold text-danger">
            {moves.notice}
          </p>
        ) : null}
        <div
          className={`flex min-h-0 flex-1 overflow-x-auto px-2 pb-1 ${
            dragging ? "snap-none" : "snap-x snap-mandatory scroll-px-2 xl:snap-none"
          }`}
        >
          <SortableContext
            items={kanban.boards.map((board) => board.id)}
            strategy={horizontalListSortingStrategy}
          >
            {kanban.boards.map((board, index) => (
              <BoardColumn
                key={board.id}
                board={board}
                boards={kanban.boards}
                index={index}
                filter={filter}
                types={types}
                tags={tags}
                pinsFor={pinsFor}
                landing={landing?.boardId === board.id ? landing : null}
                dragging={dragging}
                reducedMotion={reducedMotion}
                onOpenCard={onOpenCard}
                // A new note is a task. A filter for another type would hide it.
                onAdded={() =>
                  setFilter((current) =>
                    current?.kind === "type" && current.key === DEFAULT_TYPE_KEY ? current : null,
                  )
                }
                erasing={
                  erasing
                    ? {
                        cardId: erasing.id,
                        pending: deleteCard.isPending,
                        onConfirm: () => void confirmErase(),
                        onCancel: () => setErasing(null),
                      }
                    : null
                }
              />
            ))}
          </SortableContext>
          <NewBoardColumn kanbanId={kanban.id} empty={kanban.boards.length === 0} />
        </div>
      </Frame>
      <ToolLedge
        kanbanId={kanban.id}
        types={types}
        tags={tags}
        canAdd={kanban.boards.length > 0}
        canErase={cards.size > 0 && !erasing}
        filter={filter}
        onNewCard={startNewCard}
        onFilter={setFilter}
      />
      <DragOverlay dropAnimation={reducedMotion ? null : undefined}>
        {activeDrag ? (
          <DragPreview
            drag={activeDrag}
            card={draggedCard}
            types={types}
            tags={tags}
            people={draggedCard ? pinsFor(draggedCard.worker_ids) : []}
          />
        ) : null}
      </DragOverlay>
    </DndContext>
  );
}

function DragPreview({
  drag,
  card,
  types,
  tags,
  people,
}: {
  drag: DragState;
  card: Card | undefined;
  types: CardTypeInfo[];
  tags: CardTag[];
  people: Person[];
}) {
  if (drag.kind === "board" || !card) {
    return <div className="sheet font-marker w-56 p-3 text-xl font-bold">{drag.name}</div>;
  }
  const type = findType(types, card.card_type);
  const cardTags = tagsOf(tags, card.tag_ids);
  return (
    <div className="note note-lifted" data-tags={cardTags.length}>
      <div className={`note-face paper paper-${type.paper}`}>
        <NoteFace card={card} typeName={type.name} days={daysSince(card.entered_at)} />
      </div>
      <TagTabs tags={cardTags} />
      <Pins people={people} />
    </div>
  );
}

function NewBoardColumn({ kanbanId, empty }: { kanbanId: string; empty: boolean }) {
  const createBoard = useCreateBoard();
  const [writing, setWriting] = useState(false);
  return (
    <section
      aria-label="New board"
      className="relative flex h-full min-h-0 w-[78vw] shrink-0 snap-start flex-col overflow-y-auto px-3 pt-4 sm:w-60"
    >
      {empty ? null : (
        <span
          aria-hidden="true"
          className="absolute top-2 bottom-2 left-0 border-l-2 border-dashed border-[#a9b2ba]"
        />
      )}
      <h2 className="text-xl">
        <button type="button" className="add-column" onClick={() => setWriting(true)}>
          <PlusIcon />
          New board
        </button>
      </h2>
      {writing || empty ? (
        <NameForm
          label="New board name"
          submitLabel="Add board"
          placeholder="Name the column…"
          className="text-xl"
          resetOnSave
          onDismiss={empty ? undefined : () => setWriting(false)}
          onSave={async (name) => {
            await createBoard.mutateAsync({ kanbanId, name });
          }}
        />
      ) : null}
    </section>
  );
}
