"use client";

import { useQuery } from "@tanstack/react-query";
import { useEffect, useId, useRef, useState, type FormEvent, type ReactNode } from "react";
import { z } from "zod";

import { ConfirmButton } from "@/components/confirm-button";
import { LocalTime } from "@/components/local-time";
import { ListSkeleton } from "@/components/skeleton";

import { KanbanApiError } from "../api";
import { describeCardEvent } from "../events";
import { isSameCardPlacement } from "../move-logic";
import { useKanbanMovesContext } from "../move-controller";
import { TYPE_LABEL } from "../note-facts";
import { cardHistoryQuery, kanbanDetailQuery, useDeleteCard, useUpdateCard } from "../queries";
import {
  CARD_TYPES,
  descriptionSchema,
  nameSchema,
  type Board,
  type Card,
  type KanbanDetail,
} from "../schema";

function findCard(kanban: KanbanDetail | null, cardId: string): Card | null {
  if (!kanban) return null;
  for (const board of kanban.boards) {
    const card = board.cards.find((item) => item.id === cardId);
    if (card) return card;
  }
  return null;
}

export function CardDrawer({
  kanbanId,
  cardId,
  onClose,
}: {
  kanbanId: string;
  cardId: string;
  onClose: () => void;
}) {
  const id = useId();
  const titleId = `${id}-title`;
  const dialogRef = useRef<HTMLDialogElement>(null);
  const moves = useKanbanMovesContext();
  const boardQuery = useQuery(kanbanDetailQuery(kanbanId));
  const validCardId = z.uuid().safeParse(cardId).success;
  const card = validCardId ? findCard(boardQuery.data ?? null, cardId) : null;

  useEffect(() => {
    const dialog = dialogRef.current;
    if (dialog && !dialog.open) dialog.showModal();
  }, []);

  async function loadSavedCard(): Promise<Card | null> {
    const result = await boardQuery.refetch();
    return result.data ? findCard(result.data, cardId) : null;
  }

  let content: ReactNode;
  if (!validCardId) {
    content = <CardNotFound />;
  } else if (boardQuery.isPending) {
    content = <ListSkeleton rows={4} />;
  } else if (boardQuery.isError && boardQuery.data === undefined) {
    content = (
      <div className="flex flex-col items-start gap-2">
        <p role="alert" className="alert-strip">
          Could not load this card.
        </p>
        <button type="button" className="btn" onClick={() => void boardQuery.refetch()}>
          Retry
        </button>
      </div>
    );
  } else if (!card) {
    content = <CardNotFound />;
  } else {
    // A failed refresh keeps the form, so typed text is not lost.
    content = (
      <>
        {boardQuery.isError ? (
          <p role="alert" className="alert-strip mb-4">
            Could not refresh this card.
          </p>
        ) : null}
        <CardDetails
          key={card.id}
          card={card}
          boards={boardQuery.data?.boards ?? []}
          onClose={onClose}
          onLoadSaved={loadSavedCard}
        />
      </>
    );
  }

  return (
    <dialog
      ref={dialogRef}
      aria-labelledby={titleId}
      onClose={onClose}
      className={`turn card-back paper paper-${card?.card_type ?? "task"} m-auto max-h-[calc(100dvh-1.5rem)] w-[min(34rem,calc(100vw-1rem))] max-w-none overflow-hidden rounded-sm border-0 p-0 text-left text-ink backdrop:bg-[rgb(29_35_42/0.55)]`}
    >
      <div className="flex max-h-[calc(100dvh-1.5rem)] flex-col">
        <header className="flex items-center justify-between gap-3 border-b-2 border-ink px-4 py-2">
          <h2 id={titleId} className="text-2xl">
            Card
          </h2>
          <button
            type="button"
            aria-label="Close card"
            className="btn"
            onClick={() => dialogRef.current?.close()}
          >
            Close
          </button>
        </header>
        <div className="min-h-0 flex-1 overflow-y-auto p-4">
          {/* The board is inert behind this modal, so a move problem shows here. */}
          {moves?.notice ? (
            <p role="alert" className="alert-strip mb-4">
              {moves.notice}
            </p>
          ) : null}
          {content}
        </div>
      </div>
    </dialog>
  );
}

function CardNotFound() {
  return (
    <div className="flex flex-col gap-2">
      <h3 className="font-marker text-lg font-bold">Card not found.</h3>
      <p className="text-sm text-muted">This card does not exist or was deleted.</p>
    </div>
  );
}

function CardDetails({
  card,
  boards,
  onClose,
  onLoadSaved,
}: {
  card: Card;
  boards: Board[];
  onClose: () => void;
  onLoadSaved: () => Promise<Card | null>;
}) {
  const id = useId();
  const nameId = `${id}-name`;
  const nameErrorId = `${id}-name-error`;
  const descriptionId = `${id}-description`;
  const descriptionErrorId = `${id}-description-error`;
  const historyId = `${id}-history`;

  const history = useQuery(cardHistoryQuery(card.id));
  const updateCard = useUpdateCard();
  const deleteCard = useDeleteCard();

  const [name, setName] = useState(card.card_name);
  const [description, setDescription] = useState(card.description);
  const [type, setType] = useState(card.card_type);
  // The server state that the typed text started from. Its version goes with the save.
  const [base, setBase] = useState(card);
  const [nameError, setNameError] = useState<string | null>(null);
  const [descriptionError, setDescriptionError] = useState<string | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  const [conflict, setConflict] = useState(false);
  const [saved, setSaved] = useState(false);
  const [loadingSaved, setLoadingSaved] = useState(false);
  // Follow a newer server version only while nothing is typed. Else the save must conflict.
  const untouched =
    name === base.card_name && description === base.description && type === base.card_type;
  if (card.version > base.version && untouched) {
    setBase(card);
    setName(card.card_name);
    setDescription(card.description);
    setType(card.card_type);
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const parsedName = nameSchema.safeParse(name);
    const parsedDescription = descriptionSchema.safeParse(description);

    setNameError(
      parsedName.success ? null : (parsedName.error.issues[0]?.message ?? "Enter a name."),
    );
    setDescriptionError(
      parsedDescription.success
        ? null
        : (parsedDescription.error.issues[0]?.message ?? "Use 10000 characters or fewer."),
    );
    if (!parsedName.success || !parsedDescription.success) return;

    setFailure(null);
    setConflict(false);
    setSaved(false);
    try {
      const newVersion = await updateCard.mutateAsync({
        id: card.id,
        version: base.version,
        name: parsedName.data,
        description: parsedDescription.data,
        // The database keeps the type when none is sent.
        cardType: type === base.card_type ? undefined : type,
      });
      setBase({
        ...base,
        card_name: parsedName.data,
        description: parsedDescription.data,
        card_type: type,
        version: newVersion,
      });
      // Text typed while the save ran stays.
      setName((current) => (current === name ? parsedName.data : current));
      setSaved(true);
    } catch (error) {
      if (error instanceof KanbanApiError && error.code === "SB003") {
        setConflict(true);
        setFailure("This card changed elsewhere, so your edit was not saved.");
        // The user now knows about the other change, so saving again may replace it.
        const refreshed = await onLoadSaved();
        if (refreshed) setBase(refreshed);
      } else if (error instanceof KanbanApiError && error.code === "SB001") {
        setFailure("This card is no longer there.");
      } else {
        setFailure("Could not save the card. Try again.");
      }
    }
  }

  async function handleDelete() {
    setFailure(null);
    try {
      await deleteCard.mutateAsync(card.id);
      onClose();
    } catch (error) {
      if (error instanceof KanbanApiError && error.code === "SB001") {
        setFailure("This card is no longer there.");
      } else {
        setFailure("Could not delete the card. Try again.");
      }
    }
  }

  async function handleLoadSaved() {
    setLoadingSaved(true);
    try {
      const refreshed = await onLoadSaved();
      if (!refreshed) {
        setFailure("This card is no longer there.");
        return;
      }
      setName(refreshed.card_name);
      setDescription(refreshed.description);
      setType(refreshed.card_type);
      setBase(refreshed);
      setConflict(false);
      setFailure(null);
      setSaved(false);
      await history.refetch();
    } finally {
      setLoadingSaved(false);
    }
  }

  return (
    <form onSubmit={handleSubmit} className="flex flex-col gap-4">
      <div className="flex flex-col gap-1">
        <label htmlFor={nameId} className="text-sm font-medium">
          Card name
        </label>
        <input
          id={nameId}
          name="card_name"
          value={name}
          onChange={(event) => {
            setName(event.target.value);
            setNameError(null);
            setSaved(false);
          }}
          aria-invalid={nameError ? true : undefined}
          aria-describedby={nameError ? nameErrorId : undefined}
          className="field font-marker text-lg font-semibold"
        />
        {nameError ? (
          <p id={nameErrorId} role="alert" className="alert-strip">
            {nameError}
          </p>
        ) : null}
      </div>

      <fieldset className="flex flex-wrap gap-2">
        <legend className="mb-1 text-sm font-bold">Type</legend>
        {CARD_TYPES.map((option) => (
          <label
            key={option}
            className={`paper-${option} flex min-h-11 cursor-pointer items-center gap-2 rounded-md border-[1.5px] border-ink bg-white px-3 text-sm font-bold has-checked:outline-3 has-checked:outline-ink`}
          >
            <input
              type="radio"
              name="card_type"
              value={option}
              checked={type === option}
              onChange={() => {
                setType(option);
                setSaved(false);
              }}
              className="accent-[var(--ink)]"
            />
            <span aria-hidden="true" className="h-4 w-4 border border-ink bg-[var(--paper)]" />
            {TYPE_LABEL[option]}
          </label>
        ))}
      </fieldset>

      <div className="flex flex-col gap-1">
        <label htmlFor={descriptionId} className="text-sm font-medium">
          Description
        </label>
        <textarea
          id={descriptionId}
          name="description"
          rows={8}
          value={description}
          onChange={(event) => {
            setDescription(event.target.value);
            setDescriptionError(null);
            setSaved(false);
          }}
          aria-invalid={descriptionError ? true : undefined}
          aria-describedby={descriptionError ? descriptionErrorId : undefined}
          className="field"
        />
        {descriptionError ? (
          <p id={descriptionErrorId} role="alert" className="alert-strip">
            {descriptionError}
          </p>
        ) : null}
      </div>

      {failure ? (
        <p role="alert" className="alert-strip">
          {failure}
        </p>
      ) : null}

      {conflict ? (
        <button
          type="button"
          className="link self-start"
          disabled={loadingSaved}
          onClick={() => void handleLoadSaved()}
        >
          Load saved version
        </button>
      ) : null}

      <div className="flex flex-wrap items-center gap-2">
        <button type="submit" disabled={updateCard.isPending} className="btn btn-primary">
          Save card
        </button>
        <ConfirmButton
          label="Delete"
          question={`Delete "${card.card_name}"?`}
          confirmLabel="Delete card"
          pending={deleteCard.isPending}
          onConfirm={() => {
            void handleDelete();
          }}
        />
      </div>

      {saved ? (
        <p role="status" className="text-sm text-muted">
          Saved.
        </p>
      ) : null}

      <MoveCardSection
        card={card}
        boards={boards}
        onMoved={(version, boardId) => {
          // Only if the form was current. Else the next save must still conflict.
          setBase((current) =>
            current.version === version - 1 ? { ...current, version, board_id: boardId } : current,
          );
        }}
      />

      <section aria-labelledby={historyId} className="flex flex-col gap-2 border-t border-ink pt-4">
        <h3 id={historyId} className="font-marker text-lg font-bold">
          Where it has been
        </h3>
        {history.isPending ? (
          <p role="status" aria-label="Loading history" className="text-sm text-muted">
            Loading history…
          </p>
        ) : null}
        {history.isError ? (
          <div className="flex flex-col items-start gap-2">
            <p role="alert" className="alert-strip">
              Could not load the history.
            </p>
            <button type="button" className="btn" onClick={() => void history.refetch()}>
              Retry history
            </button>
          </div>
        ) : null}
        {history.isSuccess ? (
          history.data.length === 0 ? (
            <p className="text-sm text-muted">No history yet.</p>
          ) : (
            <ol
              aria-label="Card history"
              className="ml-1.5 flex flex-col gap-3 border-l-2 border-ink pl-4"
            >
              {history.data.map((event) => (
                <li key={event.id} className="relative flex flex-col gap-1 text-sm">
                  <span
                    aria-hidden="true"
                    className="absolute top-1.5 -left-[22px] h-2.5 w-2.5 rounded-full bg-ink"
                  />
                  <span>{describeCardEvent(event)}</span>
                  <LocalTime iso={event.created_at} />
                </li>
              ))}
            </ol>
          )
        ) : null}
      </section>
    </form>
  );
}

function MoveCardSection({
  card,
  boards,
  onMoved,
}: {
  card: Card;
  boards: Board[];
  onMoved: (version: number, boardId: string) => void;
}) {
  const id = useId();
  const boardSelectId = `${id}-board`;
  const placeSelectId = `${id}-place`;
  const titleId = `${id}-move`;
  const moves = useKanbanMovesContext();
  const [boardId, setBoardId] = useState(card.board_id);
  const [afterId, setAfterId] = useState("");

  if (!moves || boards.length === 0) return null;

  const selectedBoardId = boards.some((board) => board.id === boardId) ? boardId : card.board_id;
  const targetBoard = boards.find((board) => board.id === selectedBoardId) ?? boards[0];
  if (!targetBoard) return null;

  const places = targetBoard.cards.filter((item) => item.id !== card.id);
  const selectedAfterId = places.some((item) => item.id === afterId) ? afterId : "";
  const targetBoardId = targetBoard.id;
  const pending = moves.pendingCardIds.has(card.id);
  const unchanged = isSameCardPlacement(
    boards,
    card.id,
    targetBoardId,
    selectedAfterId === "" ? null : selectedAfterId,
  );

  async function handleMove() {
    const moved = await moves?.moveCard(
      card.id,
      targetBoardId,
      selectedAfterId === "" ? null : selectedAfterId,
    );
    if (moved) {
      setBoardId(targetBoardId);
      setAfterId("");
      onMoved(moved.version, moved.boardId);
    }
  }

  return (
    <section aria-labelledby={titleId} className="flex flex-col gap-2 border-t border-ink pt-4">
      <h3 id={titleId} className="font-marker text-lg font-bold">
        Move card
      </h3>
      <div className="flex flex-col gap-1">
        <label htmlFor={boardSelectId} className="text-sm font-medium">
          Move to board
        </label>
        <select
          id={boardSelectId}
          value={targetBoard.id}
          onChange={(event) => {
            setBoardId(event.target.value);
            setAfterId("");
          }}
          disabled={pending}
          className="field"
        >
          {boards.map((board) => (
            <option key={board.id} value={board.id}>
              {board.board_name}
            </option>
          ))}
        </select>
      </div>
      <div className="flex flex-col gap-1">
        <label htmlFor={placeSelectId} className="text-sm font-medium">
          Place after
        </label>
        <select
          id={placeSelectId}
          value={selectedAfterId}
          onChange={(event) => setAfterId(event.target.value)}
          disabled={pending}
          className="field"
        >
          <option value="">First</option>
          {places.map((item) => (
            <option key={item.id} value={item.id}>
              {`After "${item.card_name}"`}
            </option>
          ))}
        </select>
      </div>
      <button
        type="button"
        className="btn self-start"
        disabled={pending || unchanged}
        onClick={() => void handleMove()}
      >
        {pending ? "Moving…" : "Move card"}
      </button>
    </section>
  );
}
